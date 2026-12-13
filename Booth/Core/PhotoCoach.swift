import CoreGraphics
import Foundation

/// The photo coach: it watches the live picture and says the one thing that would most improve the shot.
///
/// It judges four things: the light on the face, the face's angle to the camera, the camera's height, and the
/// framing. This file is the judgment, from numbers to a tip. The numbers are measured by `CoachAnalyzer`, on
/// the Mac, from a small copy of the live picture. Nothing is saved or sent anywhere.
enum PhotoCoach {

    // MARK: What is measured

    /// What was measured on one frame, for the largest face in it.
    struct Reading: Equatable, Sendable {
        /// The face's box, in fractions of the picture's size, with the origin at the top left.
        var faceBox: CGRect
        /// How far down the picture the eyes are, as a fraction of its height. Nil when the eyes were not found.
        var eyeLine: CGFloat?
        /// Degrees. Roll is a tilt toward a shoulder, and yaw a turn to the side. Pitch is positive with the
        /// head nodded down, as when the camera is above the eyes, and negative with the chin up, as when the
        /// camera is below the face. Nil when the camera's picture did not give them.
        var roll: Double?
        var yaw: Double?
        var pitch: Double?
        /// Brightness from 0 to 1, as the picture is encoded: the middle of the face, its two halves as seen,
        /// and the picture around the face.
        var faceBrightness: Double
        var leftBrightness: Double
        var rightBrightness: Double
        var backgroundBrightness: Double
        /// The share of the face that is pure white, where the light has burned out all detail.
        var clipped: Double
        /// The boxes of any other faces, for a group shot.
        var otherFaces: [CGRect] = []
    }

    // MARK: What is said

    /// The three things the coach grades, each shown as a dot.
    enum Area: String, CaseIterable, Sendable {
        case light, angle, framing

        var title: String {
            switch self {
            case .light: "Light"
            case .angle: "Angle"
            case .framing: "Framing"
            }
        }
    }

    /// How an area is doing. Fair is worth fixing, poor spoils the shot.
    enum Grade: Int, Comparable, Sendable {
        case good, fair, poor
        static func < (a: Grade, b: Grade) -> Bool { a.rawValue < b.rawValue }
    }

    /// One thing to fix. They are listed in the order they are said: light first, because it is what makes
    /// or spoils a portrait and the hardest thing to fix afterward, then the camera's angle, then the framing.
    enum Tip: String, CaseIterable, Sendable {
        case backlit, tooDark, washedOut, unevenLight
        case cameraBelow, lookingDown, turnedAway, headTilted
        case headAtTop, tooClose, tooFar, tooMuchHeadroom, offCenter, someoneCutOff

        var area: Area {
            switch self {
            case .backlit, .tooDark, .washedOut, .unevenLight: .light
            case .cameraBelow, .lookingDown, .turnedAway, .headTilted: .angle
            case .headAtTop, .tooClose, .tooFar, .tooMuchHeadroom, .offCenter, .someoneCutOff: .framing
            }
        }

        var grade: Grade {
            switch self {
            case .backlit, .tooDark, .washedOut, .cameraBelow, .headAtTop: .poor
            default: .fair
            }
        }

        var message: String {
            switch self {
            case .backlit: "The light is behind you. Turn to face it."
            case .tooDark: "Your face is dark. Face a lamp or a window, or turn on Screen Flash."
            case .washedOut: "Your face is too bright. Move back from the light."
            case .unevenLight: "Half your face is in shadow. Turn toward the light."
            case .cameraBelow: "The camera is below your face. Raise it to eye level."
            case .lookingDown: "Look up at the camera."
            case .turnedAway: "Turn your face toward the camera."
            case .headTilted: "Your head is tilted. Straighten up, unless you mean it."
            case .headAtTop: "Your head is cut off at the top. Move down, or tilt the camera up."
            case .tooClose: "Move back a little."
            case .tooFar: "Move closer to the camera."
            case .tooMuchHeadroom: "There's a lot of space over your head. Sit up, or tilt the camera down."
            case .offCenter: "Move toward the middle."
            case .someoneCutOff: "Someone is cut off at the edge. Squeeze in."
            }
        }

        var symbol: String {
            switch area {
            case .light: "sun.max.fill"
            case .angle: "camera.fill"
            case .framing: "viewfinder"
            }
        }
    }

    /// The tips for one reading, most important first, and a grade for each area.
    struct Verdict: Equatable, Sendable {
        var tips: [Tip]
        var grades: [Area: Grade]

        /// The one tip to show, or nil when the shot looks good.
        var first: Tip? { tips.first }
    }

    /// Where each judgment draws its line. The light limits are on encoded brightness, where middle gray is
    /// about 0.46 and a well lit face is about 0.45 to 0.75.
    enum Limits {
        /// A face is dark when it is very dark, or dim in a dim room. Skin itself can be dark, so a dim face in
        /// a bright room is not called dark: the room says whether the light is short.
        static let darkFace = 0.22
        static let dimFace = 0.33
        static let dimRoom = 0.36
        static let brightFace = 0.82
        static let clippedShare = 0.15
        /// Backlit: the picture around the face is this much brighter than the face, and bright itself.
        static let backlightGap = 0.22
        static let backlightBackground = 0.55
        /// One half of the face this many times as bright as the other.
        static let unevenRatio = 1.3
        /// Degrees. A camera slightly above the eyes is flattering, so looking down is allowed more than up.
        static let chinUp = -12.0
        static let lookingDown = 25.0
        static let turned = 25.0
        static let tilted = 15.0
        /// The face's height as a share of the picture's height.
        static let smallFace = 0.12
        static let largeFace = 0.60
        /// The eye line, as a share of the picture's height from the top. A third of the way down is classic.
        static let eyesHigh = 0.16
        static let eyesLow = 0.55
        /// The face's middle, as a share of the picture's width from the left.
        static let offCenter = 0.22
        /// A box this close to an edge is cut off by it.
        static let edge = 0.01
    }

    static func verdict(for r: Reading) -> Verdict {
        var tips: [Tip] = []

        // Light. Backlight is said before darkness, because it is the cause and turning around fixes both.
        let isBacklit = r.backgroundBrightness - r.faceBrightness > Limits.backlightGap
            && r.backgroundBrightness > Limits.backlightBackground
        if isBacklit {
            tips.append(.backlit)
        } else if r.faceBrightness < Limits.darkFace
                    || (r.faceBrightness < Limits.dimFace && r.backgroundBrightness < Limits.dimRoom) {
            tips.append(.tooDark)
        }
        if r.faceBrightness > Limits.brightFace || r.clipped > Limits.clippedShare {
            tips.append(.washedOut)
        }
        let darker = max(min(r.leftBrightness, r.rightBrightness), 0.03)
        let brighter = max(r.leftBrightness, r.rightBrightness)
        if brighter / darker > Limits.unevenRatio, !tips.contains(.tooDark) {
            tips.append(.unevenLight)
        }

        // Angle and camera height.
        if let pitch = r.pitch {
            if pitch < Limits.chinUp { tips.append(.cameraBelow) }
            if pitch > Limits.lookingDown { tips.append(.lookingDown) }
        }
        if let yaw = r.yaw, abs(yaw) > Limits.turned { tips.append(.turnedAway) }
        if let roll = r.roll, abs(roll) > Limits.tilted { tips.append(.headTilted) }

        // Framing.
        let box = r.faceBox
        let eyes = r.eyeLine ?? (box.minY + box.height * 0.4)
        if eyes < Limits.eyesHigh || box.minY < Limits.edge { tips.append(.headAtTop) }
        if box.height > Limits.largeFace {
            tips.append(.tooClose)
        } else if box.height < Limits.smallFace {
            tips.append(.tooFar)
        } else if eyes > Limits.eyesLow {
            tips.append(.tooMuchHeadroom)
        }
        if box.midX < Limits.offCenter || box.midX > 1 - Limits.offCenter { tips.append(.offCenter) }
        if r.otherFaces.contains(where: touchesEdge) { tips.append(.someoneCutOff) }

        tips.sort { Tip.allCases.firstIndex(of: $0)! < Tip.allCases.firstIndex(of: $1)! }
        var grades: [Area: Grade] = [:]
        for area in Area.allCases {
            grades[area] = tips.filter { $0.area == area }.map(\.grade).max() ?? .good
        }
        return Verdict(tips: tips, grades: grades)
    }

    private static func touchesEdge(_ box: CGRect) -> Bool {
        box.minX < Limits.edge || box.minY < Limits.edge || box.maxX > 1 - Limits.edge || box.maxY > 1 - Limits.edge
    }

    // MARK: Steadiness

    /// Evens out the numbers from frame to frame, so one odd frame does not change the advice.
    ///
    /// Each reading moves the average part of the way toward it. A face that has been gone for a while
    /// starts a new average when it comes back, so the old one does not drag on the new.
    struct Smoother: Sendable {
        /// How far each reading moves the average, from 0 (not at all) to 1 (all the way).
        var weight = 0.35
        /// How long, in seconds, a face may be missing before the average is dropped.
        var forget: TimeInterval = 1.0

        private(set) var average: Reading?
        private var lastSeen: TimeInterval = -.infinity

        init() {}

        /// Adds one frame's reading, or nil for a frame with no face, and returns the average, or nil when
        /// there has been no face for a while.
        mutating func add(_ reading: Reading?, at time: TimeInterval) -> Reading? {
            guard let reading else {
                if time - lastSeen > forget { average = nil }
                return average
            }
            lastSeen = time
            guard let old = average else {
                average = reading
                return reading
            }
            func mix(_ a: Double, _ b: Double) -> Double { a + (b - a) * weight }
            func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * CGFloat(weight) }
            func mix(_ a: Double?, _ b: Double?) -> Double? {
                guard let b else { return nil }
                guard let a else { return b }
                return mix(a, b)
            }
            func mix(_ a: CGFloat?, _ b: CGFloat?) -> CGFloat? {
                guard let b else { return nil }
                guard let a else { return b }
                return mix(a, b)
            }
            average = Reading(
                faceBox: CGRect(
                    x: mix(old.faceBox.minX, reading.faceBox.minX),
                    y: mix(old.faceBox.minY, reading.faceBox.minY),
                    width: mix(old.faceBox.width, reading.faceBox.width),
                    height: mix(old.faceBox.height, reading.faceBox.height)
                ),
                eyeLine: mix(old.eyeLine, reading.eyeLine),
                roll: mix(old.roll, reading.roll),
                yaw: mix(old.yaw, reading.yaw),
                pitch: mix(old.pitch, reading.pitch),
                faceBrightness: mix(old.faceBrightness, reading.faceBrightness),
                leftBrightness: mix(old.leftBrightness, reading.leftBrightness),
                rightBrightness: mix(old.rightBrightness, reading.rightBrightness),
                backgroundBrightness: mix(old.backgroundBrightness, reading.backgroundBrightness),
                clipped: mix(old.clipped, reading.clipped),
                otherFaces: reading.otherFaces
            )
            return average
        }
    }

    /// Keeps the shown tip from flickering. A new tip, or "looking good" (nil), must hold for a moment before
    /// it is shown, and a tip once shown stays up long enough to be read.
    struct TipHolder: Sendable {
        /// Seconds a new tip must hold before it replaces the shown one.
        var settle: TimeInterval = 0.8
        /// Seconds a shown tip stays up at least.
        var hold: TimeInterval = 2.0

        private(set) var shown: Tip?
        private(set) var hasShown = false
        private var shownSince: TimeInterval = -.infinity
        private var pending: Tip?
        private var pendingSince: TimeInterval = 0
        private var hasPending = false

        init() {}

        /// Takes the tip the latest verdict leads with, and returns the tip to show.
        mutating func update(_ candidate: Tip?, at time: TimeInterval) -> Tip? {
            if hasShown, candidate == shown {
                hasPending = false
                return shown
            }
            if !hasPending || pending != candidate {
                pending = candidate
                pendingSince = time
                hasPending = true
            }
            let settled = time - pendingSince >= settle || !hasShown
            if settled, time - shownSince >= hold || !hasShown {
                shown = candidate
                shownSince = time
                hasShown = true
                hasPending = false
            }
            return shown
        }

        mutating func reset() {
            self = TipHolder()
        }
    }

    // MARK: Poses

    /// Ideas for a pose, one at a time. A strip gets a new one for each of its shots.
    static let poseIdeas = [
        "Chin forward and a little down.",
        "Turn your shoulders away, keep your face to the camera.",
        "Big laugh.",
        "Look away, then back at the lens.",
        "Rest your chin on your hand.",
        "Tilt your head a little.",
        "Lean in toward the camera.",
        "Serious face.",
        "Look over your shoulder.",
        "Surprised face.",
        "Eyes to the side, half a smile.",
        "Squeeze in close together.",
    ]

    /// The pose idea after the one at `index`, going round.
    static func poseIdea(after index: Int?) -> Int {
        guard let index else { return 0 }
        return (index + 1) % poseIdeas.count
    }
}
