import Foundation

/// What the size label on the stage says: how large the live picture is, and how large the next shot will be.
///
/// The live picture is the camera's video. A photo is either a frame of that video or, with an iPhone, the phone's
/// own full-size photo cut to the part the preview shows (see `StillMatch`). Zooming an iPhone past its lens's
/// own picture uses less of the sensor: at 2× the middle half of its width and height, so a quarter of the detail.
/// A shot is saved with the detail it has, never enlarged, so the label shows what zooming costs.
struct ShotSizes: Equatable {
    enum Kind: Equatable {
        case photo
        case burst(Int)
        case strip
        case video
    }

    /// What the camera's own full-size photo will be for the lens in use.
    enum FullSize: Equatable {
        /// Not used for the next photo. The phrase says why, when there could have been one: "Larger Stills is
        /// off in Settings".
        case off(String?)
        /// Used. `whole` is its size before the shape is cut and before any zoom of the lens: the lens's whole
        /// picture in the live picture's shape. `known` is true once a photo with this lens has shown it, and
        /// false while it is an estimate.
        case on(whole: CGSize, known: Bool)
        /// A photo with this lens did not show the preview's picture, so photos with it are frames of the video.
        case noMatch
        /// Not used because these effects are on. macOS applies them to the video only, so the camera's photo
        /// would not have them. The label shows the effects themselves, so it does not repeat them as a reason.
        case videoEffects([String])
    }

    /// The live picture, cut to the shape.
    var live: CGSize
    /// What the next shot is saved at.
    var shot: CGSize
    var kind: Kind
    /// True if the shot is the camera's own photo rather than a frame of the live video.
    var fromCamera = false
    /// True while `shot` is a guess, before a photo with this lens has been taken.
    var isEstimate = false
    /// Why the photo is a frame of the video when the camera has full-size photos.
    var reason: String?
    /// The video effects that make the photo a frame of the video, when the camera has full-size photos.
    var videoEffects: [String] = []
    /// How far the camera's lens zooms its video, 1 for its whole picture.
    var lensZoom: CGFloat = 1
    /// How far Booth enlarges the middle of the picture itself, 1 for not at all.
    var enlargement: CGFloat = 1

    init(kind: Kind, liveWhole: CGSize, ratio: ShotRatio, enlargement: CGFloat = 1, lensZoom: CGFloat = 1,
         fullSize: FullSize, stripLayout: StripLayout = .strip) {
        let live = ratio.cropRect(in: liveWhole).size
        self.live = live
        self.shot = live
        self.kind = kind
        self.lensZoom = max(lensZoom, 1)
        self.enlargement = max(enlargement, 1)
        switch kind {
        case .video:
            break
        case .strip:
            shot = StillProcessor.sheetSize(layout: stripLayout, shotAspect: live.width / max(live.height, 1))
        case .burst:
            if case .on = fullSize { reason = "bursts use the live video" }
        case .photo:
            switch fullSize {
            case .off(let why):
                reason = why
            case .noMatch:
                reason = "the photo at this zoom did not match the preview"
            case .videoEffects(let names):
                videoEffects = names
            case .on(let whole, let known):
                let detail = CGSize(width: (whole.width / self.lensZoom).rounded(), height: (whole.height / self.lensZoom).rounded())
                shot = ratio.cropRect(in: detail).size
                fromCamera = true
                isEstimate = !known
            }
        }
    }

    /// The size of an iPhone's full-size photo, before any is taken: its 12-megapixel sensor (4032 by 3024) in
    /// the live picture's shape, less the 1.5% at the edges that the video leaves out.
    static func phoneEstimate(liveAspect: CGFloat) -> CGSize {
        let sensor = CGRect(x: 0, y: 0, width: 4032, height: 3024)
        let part = CGRect.centred(aspect: liveAspect > 0 ? liveAspect : 16.0 / 9, in: sensor)
        return CGSize(width: (part.width * 0.985).rounded(), height: (part.height * 0.985).rounded())
    }

    static func megapixels(_ size: CGSize) -> String {
        let value = size.width * size.height / 1_000_000
        return value >= 10 ? "\(Int(value.rounded())) MP" : String(format: "%.1f MP", value)
    }

    static func pixels(_ size: CGSize) -> String { "\(Int(size.width))×\(Int(size.height))" }

    /// "A", "A and B", "A, B and C".
    static func list(_ names: [String]) -> String {
        guard names.count > 1 else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
    }

    // MARK: Text

    /// The short note after the sizes: why the photo is a frame of the video, or that Booth enlarges the picture.
    var note: String? {
        if let reason { return reason }
        if enlargement > 1.05 { return "enlarged \(ShotZoom.number(enlargement))× by Booth" }
        return nil
    }

    var liveText: String { "Live \(Self.megapixels(live))" }

    var shotText: String {
        let size = Self.megapixels(shot)
        switch kind {
        case .photo: return "Photo \(isEstimate ? "about " : "")\(size)"
        case .burst: return "Burst \(size) each"
        case .strip: return "Strip \(size)"
        case .video: return "Video \(Self.pixels(shot))"
        }
    }

    /// The longer explanation, for the label's tooltip.
    var help: String {
        var lines = ["Live: the camera's video, \(Self.pixels(live)). This is what the preview shows."]
        switch kind {
        case .photo where fromCamera:
            lines.append("Photo: the camera's own full-size photo, cut to the part the preview shows, \(Self.pixels(shot)).")
            if lensZoom > 1.05 {
                let zoom = ShotZoom.number(lensZoom)
                lines.append("At this zoom the camera uses only the middle of its picture, \(zoom) times narrower and \(zoom) times shorter, so a photo has that much less detail. It is saved with the detail it has, not enlarged.")
            }
            if isEstimate {
                lines.append("This size is a guess until one photo has been taken at this zoom.")
            }
        case .photo:
            lines.append("Photo: a frame of the live video, \(Self.pixels(shot)).")
            if let reason { lines.append("The camera's full-size photo is not used because \(reason).") }
            if !videoEffects.isEmpty {
                let one = videoEffects.count == 1
                lines.append("The camera's full-size photo is not used because \(Self.list(videoEffects)) \(one ? "is" : "are") on. macOS applies \(one ? "it" : "them") to the video only, so the photo would not have \(one ? "it" : "them").")
            }
        case .burst(let count):
            lines.append("Burst: \(count) frames of the live video, \(Self.pixels(shot)) each. A full-size photo takes about a second to arrive, too slow for a burst.")
        case .strip:
            lines.append("Strip: four frames of the live video on one sheet, \(Self.pixels(shot)). Each photo on it is 1200 pixels wide, which a frame of the video already fills.")
        case .video:
            lines.append("Video: the live video as it arrives, \(Self.pixels(shot)).")
        }
        if enlargement > 1.05 {
            let zoom = ShotZoom.number(enlargement)
            lines.append("Booth enlarges the middle of the picture \(zoom) times itself, so a shot holds less detail than its size says.")
        }
        return lines.joined(separator: "\n")
    }
}
