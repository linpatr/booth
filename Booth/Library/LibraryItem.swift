import CoreTransferable
import Foundation
import UniformTypeIdentifiers

/// One shot in the filmstrip. It lives either in the Photos library or as a file in Pictures › Booth.
struct LibraryItem: Identifiable, Hashable {
    enum Kind {
        case photo
        case video
    }

    enum Source: Hashable {
        case photos(localIdentifier: String)
        case file(URL)
    }

    let id: String
    let source: Source
    let kind: Kind
    let date: Date
    var isFavorite: Bool
    var duration: TimeInterval
    /// Width over height, or nil when it is not known until the file is opened.
    var aspectRatio: CGFloat?
    /// Changes when the shot is edited, so cached pictures of it are thrown away.
    var version: Date

    var isInPhotos: Bool {
        if case .photos = source { return true }
        return false
    }

    var fileURL: URL? {
        if case .file(let url) = source { return url }
        return nil
    }

    /// Identifies this exact version of the shot, for caches and for views that load it.
    var cacheKey: String { "\(id)#\(version.timeIntervalSinceReferenceDate)" }
}

/// A shot handed to the share sheet or dragged out of the window. The file is exported only when it is asked for.
struct ShotFile: Transferable {
    let item: LibraryItem
    let library: Library

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .image) { shot in
            SentTransferredFile(try await shot.library.exportURL(for: shot.item))
        }
        .exportingCondition { $0.item.kind == .photo }

        FileRepresentation(exportedContentType: .movie) { shot in
            SentTransferredFile(try await shot.library.exportURL(for: shot.item))
        }
        .exportingCondition { $0.item.kind == .video }
    }
}
