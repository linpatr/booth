import Foundation

/// The system-wide video effects, from the video menu in the menu bar. Portrait, Studio Light, Background and
/// Edge Light can only be switched there. Center Stage can be switched there and in Booth, and it is one
/// setting: both switches show it.
struct SystemEffects: Equatable {
    var centerStageSupported = false
    /// The Center Stage setting itself. This is what a switch shows.
    var centerStage = false
    /// Whether Center Stage is framing this camera's picture right now. It follows the setting a moment
    /// later, so a switch that showed this would show the state from before the last change.
    var centerStageActive = false
    var portrait = false
    /// Portrait's slider: how much the room is blurred, as the aperture of a lens would blur it. Nil when
    /// Portrait is off or macOS does not say.
    var portraitAperture: Float?
    var studioLight = false
    /// Studio Light's slider, from 0 to 1. Nil when Studio Light is off or macOS does not say.
    var studioLightIntensity: Float?
    /// A picture in place of the room.
    var background = false
    /// The edge of the screen lit to light a face. It is real light, so the camera's photos have it too.
    var edgeLight = false

    /// The effects macOS applies to the video only. The camera's own full-size photo would not have them.
    var videoOnlyEffects: [String] {
        var names: [String] = []
        if centerStage || centerStageActive { names.append("Center Stage") }
        if portrait { names.append("Portrait") }
        if studioLight { names.append("Studio Light") }
        if background { names.append("Background") }
        return names
    }

    var anyActive: Bool { !videoOnlyEffects.isEmpty }
}
