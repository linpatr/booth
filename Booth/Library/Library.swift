import AppKit
import AVFoundation
import Observation
import Photos
import QuickLookThumbnailing

/// Booth's shots, and where they are kept.
///
/// With Photos connected, the Booth album in the Photos library is the one copy of every shot: Booth saves into it
/// and lists what is in it, so a favorite, an edit or a delete made in either app shows in the other.
/// Without Photos, shots are files in Pictures › Booth.
@MainActor
@Observable
final class Library {
    enum Storage: Equatable {
        case photos
        case folder
    }

    static let albumTitle = "Booth"

    private(set) var items: [LibraryItem] = []
    private(set) var storage: Storage = .folder
    private(set) var authorization: PHAuthorizationStatus = .notDetermined
    /// Files still in the folder while Photos is connected, waiting to be moved over.
    private(set) var strayFileCount = 0
    private(set) var isImporting = false
    /// The newest shot Booth added, so the filmstrip can animate it in.
    private(set) var lastAddedID: LibraryItem.ID?

    /// The user's choice to keep shots in Photos. On by default.
    var keepsShotsInPhotos: Bool {
        didSet {
            guard keepsShotsInPhotos != oldValue else { return }
            defaults.set(keepsShotsInPhotos, forKey: Keys.keepInPhotos)
            Task { await refreshStorage() }
        }
    }

    let folder: URL
    /// False when Booth must not touch Photos at all, as in the demo and in tests.
    let photosAvailable: Bool
    /// Whether files can be favorites, with the marks kept in Booth's settings by file name. Only the demo does
    /// this, so favorites can be tried without Photos. Booth itself keeps favorites only in Photos, where both
    /// apps see them.
    let keepsFileFavorites: Bool

    private let defaults: UserDefaults
    private let imageManager = PHCachingImageManager()
    private let thumbnailCache = NSCache<NSString, NSImage>()
    private var album: PHAssetCollection?
    private var fetchResult: PHFetchResult<PHAsset>?
    private var changeRelay: PhotoChangeRelay?
    private var folderMonitor: DispatchSourceFileSystemObject?
    /// Length and shape of video files, by cache key. Reading them means opening the file, so it is done once.
    private var videoDetails: [String: (duration: TimeInterval, aspectRatio: CGFloat?)] = [:]
    @ObservationIgnored private var shotDetails: [String: ShotDetails] = [:]

    private enum Keys {
        static let keepInPhotos = "keepShotsInPhotos"
        static let albumID = "boothAlbumIdentifier"
        static let fileFavorites = "fileFavorites"
    }

    init(defaults: UserDefaults = .standard, folder: URL? = nil, photosAvailable: Bool = true, keepsFileFavorites: Bool = false) {
        self.defaults = defaults
        self.photosAvailable = photosAvailable
        self.keepsFileFavorites = keepsFileFavorites
        self.folder = folder ?? FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0].appendingPathComponent("Booth", isDirectory: true)
        keepsShotsInPhotos = defaults.object(forKey: Keys.keepInPhotos) as? Bool ?? true
        // The grid asks for pictures far larger than the filmstrip's, so the cache is held to a size in bytes.
        thumbnailCache.countLimit = 2000
        thumbnailCache.totalCostLimit = 256 * 1024 * 1024
    }

    // MARK: Storage

    var wantsPhotos: Bool { photosAvailable && keepsShotsInPhotos }

    var canUsePhotos: Bool { authorization == .authorized || authorization == .limited }

    /// Whether shots can be marked as favorites where they are kept now.
    var supportsFavorites: Bool { storage == .photos || keepsFileFavorites }

    /// Whether this shot can be marked as a favorite.
    func canFavorite(_ item: LibraryItem) -> Bool {
        item.isInPhotos || keepsFileFavorites
    }

    /// Works out where shots live right now and loads them.
    func refreshStorage() async {
        if photosAvailable {
            authorization = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        }
        if wantsPhotos, canUsePhotos {
            storage = .photos
            if changeRelay == nil {
                let relay = PhotoChangeRelay { [weak self] change in
                    Task { @MainActor in self?.photoLibraryChanged(change) }
                }
                PHPhotoLibrary.shared().register(relay)
                changeRelay = relay
            }
            stopFolderMonitor()
            album = findAlbum()
            reloadFromPhotos()
            strayFileCount = folderFiles().count
        } else {
            storage = .folder
            fetchResult = nil
            startFolderMonitor()
            reloadFromFolder()
            strayFileCount = 0
        }
    }

    /// Shows the system's request for Photos access, if it has not been answered yet.
    func connectPhotos() async {
        guard photosAvailable else { return }
        if PHPhotoLibrary.authorizationStatus(for: .readWrite) == .notDetermined {
            _ = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        }
        await refreshStorage()
    }

    // MARK: Adding

    /// Takes ownership of a finished file and files it in Photos, or in the folder if Photos is not available.
    @discardableResult
    func add(fileAt url: URL, kind: LibraryItem.Kind) async -> LibraryItem.ID? {
        if wantsPhotos, authorization == .notDetermined {
            // The first shot is the moment the question makes sense.
            await connectPhotos()
        }
        if storage == .photos, let id = await addToPhotos(url, kind: kind, moving: true) {
            lastAddedID = id
            return id
        }
        // Either the folder is where shots go, or Photos refused, and the shot must not be lost.
        guard let destination = moveIntoFolder(url) else { return nil }
        if storage == .photos {
            strayFileCount = folderFiles().count
            return nil
        }
        reloadFromFolder()
        let id = Self.fileID(destination)
        lastAddedID = id
        return id
    }

    private func addToPhotos(_ url: URL, kind: LibraryItem.Kind, moving: Bool) async -> String? {
        if album == nil { album = await findOrCreateAlbum() }
        let album = album
        let creationDate = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()
        let placeholderID = Box<String?>(nil)
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                let options = PHAssetResourceCreationOptions()
                options.shouldMoveFile = moving
                options.originalFilename = url.lastPathComponent
                request.addResource(with: kind == .video ? .video : .photo, fileURL: url, options: options)
                request.creationDate = creationDate
                placeholderID.value = request.placeholderForCreatedAsset?.localIdentifier
                if let album, let placeholder = request.placeholderForCreatedAsset,
                   let albumRequest = PHAssetCollectionChangeRequest(for: album) {
                    albumRequest.addAssets([placeholder] as NSArray)
                }
            }
            return placeholderID.value
        } catch {
            NSLog("Booth: saving to Photos failed: \(error.localizedDescription)")
            return nil
        }
    }

    private func moveIntoFolder(_ url: URL) -> URL? {
        let manager = FileManager.default
        do {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            let destination = ShotName.uniqueURL(in: folder, name: url.lastPathComponent)
            try manager.moveItem(at: url, to: destination)
            if storage == .folder { startFolderMonitor() }
            return destination
        } catch {
            NSLog("Booth: saving to the folder failed: \(error.localizedDescription)")
            return nil
        }
    }

    // MARK: Changing

    /// Flips a shot's favorite mark in Photos. Returns the new state, or nil when Photos did not make the change.
    @discardableResult
    func toggleFavorite(_ item: LibraryItem) async -> Bool? {
        if case .file(let url) = item.source {
            guard keepsFileFavorites else { return nil }
            var names = fileFavoriteNames
            let name = url.lastPathComponent
            let newValue = !names.contains(name)
            if newValue { names.insert(name) } else { names.remove(name) }
            defaults.set(names.sorted(), forKey: Keys.fileFavorites)
            reloadFromFolder()
            return newValue
        }
        guard let asset = asset(for: item) else { return nil }
        let newValue = !asset.isFavorite
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest(for: asset).isFavorite = newValue
            }
            return newValue
        } catch {
            return nil
        }
    }

    /// Removes a shot. Photos asks first and keeps it in Recently Deleted. A file goes to the Trash.
    /// Returns whether the shot is gone.
    @discardableResult
    func delete(_ item: LibraryItem) async -> Bool {
        switch item.source {
        case .photos:
            guard let asset = asset(for: item) else { return false }
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetChangeRequest.deleteAssets([asset] as NSArray)
                }
                return true
            } catch {
                return false
            }
        case .file(let url):
            do {
                try FileManager.default.trashItem(at: url, resultingItemURL: nil)
                reloadFromFolder()
                return true
            } catch {
                return false
            }
        }
    }

    /// Copies the files left in the folder into the Booth album, then moves each copied file to the Trash.
    func importStrayFiles() async {
        guard storage == .photos, !isImporting else { return }
        isImporting = true
        defer { isImporting = false }
        for url in folderFiles() {
            let kind: LibraryItem.Kind = Self.videoExtensions.contains(url.pathExtension.lowercased()) ? .video : .photo
            if await addToPhotos(url, kind: kind, moving: false) != nil {
                try? FileManager.default.trashItem(at: url, resultingItemURL: nil)
            }
        }
        strayFileCount = folderFiles().count
    }

    // MARK: Photos

    private func findAlbum() -> PHAssetCollection? {
        if let id = defaults.string(forKey: Keys.albumID),
           let found = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [id], options: nil).firstObject {
            return found
        }
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "title = %@", Self.albumTitle)
        let found = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: options).firstObject
        if let found { defaults.set(found.localIdentifier, forKey: Keys.albumID) }
        return found
    }

    private func findOrCreateAlbum() async -> PHAssetCollection? {
        if let existing = findAlbum() { return existing }
        let box = Box<String?>(nil)
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: Self.albumTitle)
                box.value = request.placeholderForCreatedAssetCollection.localIdentifier
            }
        } catch {
            return nil
        }
        guard let placeholderID = box.value else { return nil }
        defaults.set(placeholderID, forKey: Keys.albumID)
        let created = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [placeholderID], options: nil).firstObject
        if created != nil { reloadFromPhotos(album: created) }
        return created
    }

    private func reloadFromPhotos(album newAlbum: PHAssetCollection? = nil) {
        if let newAlbum { album = newAlbum }
        guard let album else {
            fetchResult = nil
            items = []
            return
        }
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        let result = PHAsset.fetchAssets(in: album, options: options)
        fetchResult = result
        items = Self.items(from: result)
    }

    private static func items(from result: PHFetchResult<PHAsset>) -> [LibraryItem] {
        var items: [LibraryItem] = []
        items.reserveCapacity(result.count)
        var sizes: [String] = []
        result.enumerateObjects { asset, _, _ in
            let date = asset.creationDate ?? .distantPast
            if sizes.count < 12 { sizes.append("\(asset.pixelWidth)x\(asset.pixelHeight)") }
            items.append(LibraryItem(
                id: asset.localIdentifier,
                source: .photos(localIdentifier: asset.localIdentifier),
                kind: asset.mediaType == .video ? .video : .photo,
                date: date,
                isFavorite: asset.isFavorite,
                duration: asset.duration,
                aspectRatio: asset.pixelHeight > 0 ? CGFloat(asset.pixelWidth) / CGFloat(asset.pixelHeight) : nil,
                version: asset.modificationDate ?? date
            ))
        }
        Log.capture.notice("album: \(result.count) shots, sizes in album order: \(sizes.joined(separator: " "), privacy: .public)")
        return items
    }

    private func photoLibraryChanged(_ change: PHChange) {
        guard storage == .photos else { return }
        if let album, let details = change.changeDetails(for: album) {
            if details.objectWasDeleted {
                // The album was deleted in Photos. Booth makes a new one with the next shot.
                self.album = nil
                defaults.removeObject(forKey: Keys.albumID)
                fetchResult = nil
                items = []
                return
            }
            if let after = details.objectAfterChanges { self.album = after }
        }
        if album == nil {
            album = findAlbum()
            reloadFromPhotos()
            return
        }
        if let fetchResult, let details = change.changeDetails(for: fetchResult) {
            let after = details.fetchResultAfterChanges
            self.fetchResult = after
            items = Self.items(from: after)
        }
    }

    private func asset(for item: LibraryItem) -> PHAsset? {
        guard case .photos(let id) = item.source else { return nil }
        return PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject
    }

    var albumIdentifier: String? { album?.localIdentifier }

    // MARK: Folder

    private static let photoExtensions: Set<String> = ["heic", "heif", "jpg", "jpeg", "png"]
    private static let videoExtensions: Set<String> = ["mov", "mp4", "m4v"]

    private static func fileID(_ url: URL) -> String { "file:" + url.standardizedFileURL.path }

    private func folderFiles() -> [URL] {
        let keys: [URLResourceKey] = [.creationDateKey, .contentModificationDateKey, .isRegularFileKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])) ?? []
        return urls.filter {
            let ext = $0.pathExtension.lowercased()
            return Self.photoExtensions.contains(ext) || Self.videoExtensions.contains(ext)
        }
    }

    /// The names of the files marked as favorites, when files can be favorites.
    private var fileFavoriteNames: Set<String> {
        Set(defaults.stringArray(forKey: Keys.fileFavorites) ?? [])
    }

    private func reloadFromFolder() {
        guard storage == .folder else { return }
        let favorites = keepsFileFavorites ? fileFavoriteNames : []
        items = folderFiles().map { url in
            let values = try? url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
            let date = values?.creationDate ?? .distantPast
            let isVideo = Self.videoExtensions.contains(url.pathExtension.lowercased())
            return LibraryItem(
                id: Self.fileID(url),
                source: .file(url),
                kind: isVideo ? .video : .photo,
                date: date,
                isFavorite: favorites.contains(url.lastPathComponent),
                duration: 0,
                aspectRatio: isVideo ? nil : Self.imageAspectRatio(at: url),
                version: values?.contentModificationDate ?? date
            )
        }
        .sorted { $0.date > $1.date }
        .map { item in
            guard let details = videoDetails[item.cacheKey] else { return item }
            var item = item
            item.duration = details.duration
            item.aspectRatio = details.aspectRatio
            return item
        }
        readVideoDetails()
    }

    private func readVideoDetails() {
        let pending = items.filter { $0.kind == .video && videoDetails[$0.cacheKey] == nil }
        guard !pending.isEmpty else { return }
        Task {
            for item in pending {
                guard let url = item.fileURL else { continue }
                let asset = AVURLAsset(url: url)
                guard let duration = try? await asset.load(.duration), duration.seconds.isFinite else { continue }
                var aspectRatio: CGFloat?
                if let track = try? await asset.loadTracks(withMediaType: .video).first,
                   let size = try? await track.load(.naturalSize), size.height > 0 {
                    aspectRatio = size.width / size.height
                }
                videoDetails[item.cacheKey] = (duration.seconds, aspectRatio)
                if let index = items.firstIndex(where: { $0.id == item.id }) {
                    items[index].duration = duration.seconds
                    items[index].aspectRatio = aspectRatio
                }
            }
        }
    }

    private static func imageAspectRatio(at url: URL) -> CGFloat? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? CGFloat,
              let height = properties[kCGImagePropertyPixelHeight] as? CGFloat, height > 0 else { return nil }
        let orientation = properties[kCGImagePropertyOrientation] as? UInt32 ?? 1
        // Orientations 5 to 8 are stored on their side.
        return orientation >= 5 ? height / width : width / height
    }

    private func startFolderMonitor() {
        // The folder is made with the first shot saved to it, so there is nothing to watch before that.
        guard folderMonitor == nil, FileManager.default.fileExists(atPath: folder.path) else { return }
        let descriptor = open(folder.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write, .rename, .delete], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.reloadFromFolder() }
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        folderMonitor = source
    }

    private func stopFolderMonitor() {
        folderMonitor?.cancel()
        folderMonitor = nil
    }

    // MARK: Pictures

    private static func thumbnailKey(_ item: LibraryItem, _ size: CGSize) -> NSString {
        "\(item.cacheKey)@\(Int(size.width))x\(Int(size.height))" as NSString
    }

    /// The small picture of the shot if it has already been made. A view that comes back on screen uses this
    /// to show its picture at once, with no empty frame first.
    func cachedThumbnail(for item: LibraryItem, size: CGSize) -> NSImage? {
        thumbnailCache.object(forKey: Self.thumbnailKey(item, size))
    }

    /// A small picture of the shot, cropped to fill `size` (in pixels).
    func thumbnail(for item: LibraryItem, size: CGSize) async -> NSImage? {
        let key = Self.thumbnailKey(item, size)
        if let cached = thumbnailCache.object(forKey: key) { return cached }
        let image: NSImage?
        switch item.source {
        case .photos:
            image = await requestImage(for: item, size: size, contentMode: .aspectFill, fast: true)
        case .file(let url):
            let request = QLThumbnailGenerator.Request(fileAt: url, size: size, scale: 1, representationTypes: .thumbnail)
            image = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
        }
        if let image {
            // Four bytes a pixel. The picture's own pixel size is used, since it can differ from the size asked for.
            let counted = image.representations.first.map { $0.pixelsWide * $0.pixelsHigh } ?? 0
            let pixels = counted > 0 ? counted : Int(size.width * size.height)
            thumbnailCache.setObject(image, forKey: key, cost: max(pixels, 1) * 4)
        }
        return image
    }

    /// The shot at a size that fills the viewer.
    func fullImage(for item: LibraryItem, maxPixelSize: CGFloat) async -> NSImage? {
        switch item.source {
        case .photos:
            return await requestImage(for: item, size: CGSize(width: maxPixelSize, height: maxPixelSize), contentMode: .aspectFit, fast: false)
        case .file(let url):
            return await Task.detached(priority: .userInitiated) { () -> NSImage? in
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
                ]
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                      let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
                return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
            }.value
        }
    }

    /// The shot's size, and how it was taken if its file says, for the viewer's label.
    func details(for item: LibraryItem) async -> ShotDetails? {
        if let known = shotDetails[item.cacheKey] { return known }
        let details: ShotDetails?
        switch (item.source, item.kind) {
        case (.file(let url), .photo):
            details = await Task.detached(priority: .utility) {
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
                return Self.photoDetails(source, pixels: nil)
            }.value
        case (.file(let url), .video):
            details = await Self.videoDetails(AVURLAsset(url: url))
        case (.photos, let kind):
            guard let asset = asset(for: item) else { return nil }
            let pixels = CGSize(width: asset.pixelWidth, height: asset.pixelHeight)
            if kind == .video {
                details = ShotDetails(isVideo: true, pixels: pixels)
            } else {
                // The note is in the original file. Its size is the one Photos shows, which an edit can change.
                let data = await originalData(of: asset)
                let source = data.flatMap { CGImageSourceCreateWithData($0 as CFData, nil) }
                details = source.flatMap { Self.photoDetails($0, pixels: pixels) } ?? ShotDetails(pixels: pixels)
            }
        }
        if let details { shotDetails[item.cacheKey] = details }
        return details
    }

    nonisolated private static func photoDetails(_ source: CGImageSource, pixels: CGSize?) -> ShotDetails? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] else { return nil }
        let note = ShotNote.read(from: properties)
        if let pixels { return ShotDetails(pixels: pixels, note: note) }
        guard let width = properties[kCGImagePropertyPixelWidth as String] as? CGFloat,
              let height = properties[kCGImagePropertyPixelHeight as String] as? CGFloat else { return nil }
        let orientation = properties[kCGImagePropertyOrientation as String] as? UInt32 ?? 1
        // Orientations 5 to 8 are stored on their side.
        let upright = orientation >= 5 ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
        return ShotDetails(pixels: upright, note: note)
    }

    private static func videoDetails(_ asset: AVURLAsset) async -> ShotDetails? {
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let (size, transform) = try? await track.load(.naturalSize, .preferredTransform) else { return nil }
        let turned = size.applying(transform)
        return ShotDetails(isVideo: true, pixels: CGSize(width: abs(turned.width), height: abs(turned.height)))
    }

    private func originalData(of asset: PHAsset) async -> Data? {
        let options = PHImageRequestOptions()
        options.version = .original
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = true
        return await withCheckedContinuation { continuation in
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, _, _, _ in
                continuation.resume(returning: data)
            }
        }
    }

    private func requestImage(for item: LibraryItem, size: CGSize, contentMode: PHImageContentMode, fast: Bool) async -> NSImage? {
        guard let asset = asset(for: item) else { return nil }
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.resizeMode = fast ? .fast : .exact
        options.isNetworkAccessAllowed = true
        let manager = imageManager
        return await withCheckedContinuation { continuation in
            let resumed = Box(false)
            manager.requestImage(for: asset, targetSize: size, contentMode: contentMode, options: options) { image, info in
                let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                guard !resumed.value, !degraded else { return }
                resumed.value = true
                continuation.resume(returning: image)
            }
        }
    }

    /// Something to play for a video shot.
    func playerItem(for item: LibraryItem) async -> AVPlayerItem? {
        switch item.source {
        case .file(let url):
            return AVPlayerItem(url: url)
        case .photos:
            guard let asset = asset(for: item) else { return nil }
            let options = PHVideoRequestOptions()
            options.isNetworkAccessAllowed = true
            options.deliveryMode = .automatic
            return await withCheckedContinuation { continuation in
                PHImageManager.default().requestPlayerItem(forVideo: asset, options: options) { playerItem, _ in
                    continuation.resume(returning: playerItem)
                }
            }
        }
    }

    // MARK: Export

    /// A file for the shot that other apps can read. Photos shots are copied out to a temporary folder first.
    func exportURL(for item: LibraryItem) async throws -> URL {
        switch item.source {
        case .file(let url):
            return url
        case .photos:
            guard let asset = asset(for: item) else { throw ExportError.missing }
            let resources = PHAssetResource.assetResources(for: asset)
            // An edited shot has a rendered version, which is what people expect to send.
            let preferred: [PHAssetResourceType] = item.kind == .video ? [.fullSizeVideo, .video] : [.fullSizePhoto, .photo]
            guard let resource = preferred.lazy.compactMap({ type in resources.first { $0.type == type } }).first ?? resources.first else {
                throw ExportError.missing
            }
            let directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("Booth Exports", isDirectory: true)
                .appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var name = resource.originalFilename
            if resource.type == .fullSizePhoto || resource.type == .fullSizeVideo {
                // Rendered versions are all named "FullSizeRender", so borrow the original's name.
                let original = resources.first { $0.type == .photo || $0.type == .video }?.originalFilename ?? "Booth"
                name = (original as NSString).deletingPathExtension + "." + (resource.originalFilename as NSString).pathExtension
            }
            let destination = directory.appendingPathComponent(name)
            let options = PHAssetResourceRequestOptions()
            options.isNetworkAccessAllowed = true
            try await PHAssetResourceManager.default().writeData(for: resource, toFile: destination, options: options)
            return destination
        }
    }

    enum ExportError: LocalizedError {
        case missing

        var errorDescription: String? { "That shot is no longer in the library." }
    }
}

/// Photos reports changes on a background queue to an object, so this hands them on as a closure.
private final class PhotoChangeRelay: NSObject, PHPhotoLibraryChangeObserver {
    private let handler: @Sendable (PHChange) -> Void

    init(handler: @escaping @Sendable (PHChange) -> Void) {
        self.handler = handler
    }

    func photoLibraryDidChange(_ changeInstance: PHChange) {
        handler(changeInstance)
    }
}

/// A mutable value shared with a callback that Swift cannot prove runs once and in order.
final class Box<Value>: @unchecked Sendable {
    var value: Value

    init(_ value: Value) {
        self.value = value
    }
}
