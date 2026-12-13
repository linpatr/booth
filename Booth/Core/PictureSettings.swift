import Foundation

/// What shapes the live picture besides its size: which of an iPhone's cameras makes it, and the macOS video
/// effects. The size label shows them after the sizes, so what each one costs is plain to see.
struct PictureSettings: Equatable {
    enum Lens: Equatable {
        /// The camera has one lens, or Booth cannot tell which is in use.
        case unknown
        /// The phone's main camera. Past 1× the phone uses the middle of its picture.
        case main(zoom: CGFloat)
        /// The phone's separate, wider camera.
        case ultraWide(zoom: CGFloat)
    }

    var lens: Lens = .unknown
    var effects = SystemEffects()
    /// True for an iPhone, whose Center Stage frames with its ultra wide camera.
    var isPhone = false

    private var centerStage: Bool { effects.centerStage || effects.centerStageActive }

    /// The short words in the label, in order.
    var items: [String] {
        var items: [String] = []
        if isPhone, centerStage {
            items.append("Ultra Wide")
        } else {
            switch lens {
            case .unknown: break
            case .main(let zoom): items.append("Main \(ShotZoom.number(zoom))×")
            case .ultraWide(let zoom): items.append("Ultra Wide \(ShotZoom.number(zoom))×")
            }
        }
        if centerStage { items.append("Center Stage") }
        if effects.portrait {
            items.append(effects.portraitAperture.map { "Portrait f/\(ShotZoom.number(CGFloat($0)))" } ?? "Portrait")
        }
        if effects.studioLight {
            items.append(effects.studioLightIntensity.map { "Studio Light \(Int(($0 * 100).rounded()))%" } ?? "Studio Light")
        }
        if effects.background { items.append("Background") }
        if effects.edgeLight { items.append("Edge Light") }
        return items
    }

    /// The longer explanation of each item, for the label's tooltip.
    var help: String {
        var lines: [String] = []
        if isPhone, centerStage {
            lines.append("Ultra Wide: Center Stage uses the iPhone's ultra wide camera, whose pictures are softer than the main camera's.")
        } else {
            switch lens {
            case .unknown:
                break
            case .main(let zoom) where zoom > 1.05:
                let number = ShotZoom.number(zoom)
                lines.append("Main \(number)×: the middle of the iPhone's main camera, \(number) times narrower and \(number) times shorter than its whole picture.")
            case .main:
                lines.append("Main 1×: the iPhone's main camera, its whole picture.")
            case .ultraWide:
                lines.append("Ultra Wide: the iPhone's separate, wider camera. Its pictures are softer than the main camera's.")
            }
        }
        if centerStage {
            lines.append("Center Stage: the picture is cropped to follow you around the room.")
        }
        if effects.portrait {
            let value = effects.portraitAperture.map { " f/\(ShotZoom.number(CGFloat($0)))" } ?? ""
            lines.append("Portrait\(value): macOS blurs the room behind you. The slider under Portrait in the video menu sets how much.")
        }
        if effects.studioLight {
            let value = effects.studioLightIntensity.map { " \(Int(($0 * 100).rounded()))%" } ?? ""
            lines.append("Studio Light\(value): macOS brightens your face and darkens the room. The slider under Studio Light in the video menu sets how much.")
        }
        if effects.background {
            lines.append("Background: macOS puts a picture in place of the room.")
        }
        if effects.edgeLight {
            lines.append("Edge Light: the edge of the screen glows to light your face. It is real light, so photos have it too.")
        }
        return lines.joined(separator: "\n")
    }
}
