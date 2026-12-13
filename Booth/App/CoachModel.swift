import CoreImage
import Foundation
import Observation
import os

/// The photo coach as the window sees it: whether it is on, the tip to show, a grade for the light, the angle
/// and the framing, where the face is, and a pose idea. The judging is in `PhotoCoach`, and the measuring in
/// `CoachAnalyzer`.
@Observable
@MainActor
final class CoachModel {
    var isOn: Bool {
        didSet {
            guard isOn != oldValue else { return }
            defaults.set(isOn, forKey: Self.key)
            if isOn { start() } else { stop() }
        }
    }

    /// Whether a face is in view. Without one there is nothing to judge.
    private(set) var hasFace = false
    /// The tip to show. Nil, with a face in view, means the shot looks good.
    private(set) var tip: PhotoCoach.Tip?
    private(set) var grades: [PhotoCoach.Area: PhotoCoach.Grade] = [:]
    /// The face's box in the picture, in fractions from the top left.
    private(set) var faceBox: CGRect?
    /// The pose idea on show, as an index into `PhotoCoach.poseIdeas`. Nil shows none.
    private(set) var poseIndex: Int?

    var poseIdea: String? { poseIndex.map { PhotoCoach.poseIdeas[$0] } }

    /// Whether the live picture is there to be looked at: not while a shot is open, the grid is up, or a shot
    /// is being taken, when the flash would mislead the light reading.
    @ObservationIgnored var canLook: () -> Bool = { false }

    private static let key = "photoCoach"
    private static let log = Logger(subsystem: "com.pats.booth", category: "coach")
    /// How often the picture is measured. A few times a second is enough for advice a person acts on.
    private static let interval: Duration = .milliseconds(250)

    private let defaults: UserDefaults
    private let hub: FrameHub
    private let analyzer: CoachAnalyzer
    private var loop: Task<Void, Never>?
    private var smoother = PhotoCoach.Smoother()
    private var holder = PhotoCoach.TipHolder()
    private let clock = ContinuousClock()
    private let began = ContinuousClock.now

    init(defaults: UserDefaults, hub: FrameHub, context: CIContext) {
        self.defaults = defaults
        self.hub = hub
        analyzer = CoachAnalyzer(context: context)
        isOn = defaults.bool(forKey: Self.key)
        if isOn { start() }
    }

    /// Shows the next pose idea, or the first.
    func nextPose() {
        poseIndex = PhotoCoach.poseIdea(after: poseIndex)
    }

    /// Shows a new pose idea for each shot of a strip.
    func poseForStripShot() {
        guard isOn else { return }
        nextPose()
    }

    func hidePose() {
        poseIndex = nil
    }

    private func start() {
        loop?.cancel()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.look()
                try? await Task.sleep(for: Self.interval)
            }
        }
    }

    private func stop() {
        loop?.cancel()
        loop = nil
        smoother = PhotoCoach.Smoother()
        holder.reset()
        hasFace = false
        tip = nil
        grades = [:]
        faceBox = nil
        poseIndex = nil
    }

    private func look() async {
        guard canLook(), let frame = hub.snapshot().plain else { return }
        let reading = await analyzer.measure(frame)
        guard isOn, canLook() else { return }
        let now = (clock.now - began) / .seconds(1)
        guard let average = smoother.add(reading, at: now) else {
            if hasFace {
                Self.log.notice("coach: no face")
                hasFace = false
                faceBox = nil
                grades = [:]
                tip = nil
                holder.reset()
            }
            return
        }
        let verdict = PhotoCoach.verdict(for: average)
        let shown = holder.update(verdict.first, at: now)
        if !hasFace || shown != tip {
            Self.log.notice("""
                coach: \(shown?.rawValue ?? "looking good", privacy: .public); \
                face \(average.faceBrightness, format: .fixed(precision: 2)) around \(average.backgroundBrightness, format: .fixed(precision: 2)) \
                halves \(average.leftBrightness, format: .fixed(precision: 2))/\(average.rightBrightness, format: .fixed(precision: 2)) \
                white \(average.clipped, format: .fixed(precision: 2)); \
                pitch \(average.pitch ?? .nan, format: .fixed(precision: 0)) yaw \(average.yaw ?? .nan, format: .fixed(precision: 0)) \
                roll \(average.roll ?? .nan, format: .fixed(precision: 0)); \
                face height \(Double(average.faceBox.height), format: .fixed(precision: 2)) eyes \(Double(average.eyeLine ?? -1), format: .fixed(precision: 2)) \
                middle \(Double(average.faceBox.midX), format: .fixed(precision: 2)) others \(average.otherFaces.count)
                """)
        }
        hasFace = true
        faceBox = average.faceBox
        grades = verdict.grades
        tip = shown
    }
}
