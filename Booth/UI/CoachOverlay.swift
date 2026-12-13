import SwiftUI

/// The photo coach over the live picture: a card with a grade for the light, the angle and the framing and the
/// one tip worth acting on, marks around the face, and a line for the eyes when the framing is off.
struct CoachOverlay: View {
    @Environment(AppModel.self) private var model

    private var coach: CoachModel { model.coach }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if coach.hasFace, let box = coach.faceBox {
                FaceMarks(box: box)
                    .transition(.opacity)
            }
            if coach.tip == .headAtTop || coach.tip == .tooMuchHeadroom {
                EyeLineGuide()
                    .transition(.opacity)
            }
            CoachCard()
                .padding(14)
        }
        // Fills the picture, so the card stays in its corner with no face marks to fill it.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .animation(.smooth(duration: 0.3), value: coach.hasFace)
        .animation(.smooth(duration: 0.3), value: coach.tip)
    }
}

/// The card in the top left corner of the live picture.
private struct CoachCard: View {
    @Environment(AppModel.self) private var model

    private var coach: CoachModel { model.coach }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 12) {
                ForEach(PhotoCoach.Area.allCases, id: \.self) { area in
                    GradeLabel(area: area, grade: coach.hasFace ? coach.grades[area] : nil)
                }
                Spacer(minLength: 8)
                Button {
                    coach.nextPose()
                } label: {
                    Image(systemName: "figure.wave")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: 26, height: 22)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help(coach.poseIdea == nil ? "Give me a pose idea (P)" : "Another pose idea (P)")
                .accessibilityLabel("Pose Idea")
            }

            tipLine
                .id(coach.hasFace ? coach.tip?.rawValue ?? "good" : "none")
                .transition(.opacity)

            // During a strip, the pose idea is shown by the countdown instead.
            if let idea = coach.poseIdea, !(model.mode == .strip && model.isBusy) {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Image(systemName: "figure.wave")
                        .foregroundStyle(.cyan)
                    Text("Try: \(idea)")
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Button {
                        coach.hidePose()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 16, height: 16)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .help("Hide the pose idea")
                    .accessibilityLabel("Hide Pose Idea")
                }
                .font(.callout)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 11)
        .frame(width: 292, alignment: .leading)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        // Dark, as camera overlays are, so the card reads the same over a bright or a dark picture.
        .environment(\.colorScheme, .dark)
        .animation(.smooth(duration: 0.25), value: coach.poseIdea)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Photo Coach")
    }

    @ViewBuilder
    private var tipLine: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            if !coach.hasFace {
                Image(systemName: "face.dashed")
                    .foregroundStyle(.secondary)
                Text("Looking for a face")
                    .foregroundStyle(.secondary)
            } else if let tip = coach.tip {
                Image(systemName: tip.symbol)
                    .foregroundStyle(tip.grade == .poor ? Color.red : Color.yellow)
                Text(tip.message)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Text("Looking good")
            }
        }
        .font(.callout.weight(.medium))
    }
}

/// A mark and a word for how one area is doing: a green check, a yellow "!" or a red warning sign, and a gray
/// dashed ring with no face to judge. Each grade has its own shape, so it reads without the colors, which the
/// glass mixes with the picture behind it.
private struct GradeLabel: View {
    let area: PhotoCoach.Area
    let grade: PhotoCoach.Grade?

    private var symbol: String {
        switch grade {
        case .good: "checkmark.circle.fill"
        case .fair: "exclamationmark.circle.fill"
        case .poor: "exclamationmark.triangle.fill"
        case nil: "circle.dashed"
        }
    }

    private var color: Color {
        switch grade {
        case .good: .green
        case .fair: .yellow
        case .poor: .red
        case nil: .secondary
        }
    }

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(color)
                .contentTransition(.symbolEffect(.replace))
            Text(area.title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .animation(.smooth(duration: 0.3), value: grade)
        .accessibilityElement(children: .combine)
        .accessibilityValue(gradeName)
    }

    private var gradeName: String {
        switch grade {
        case .good: "Good"
        case .fair: "Could be better"
        case .poor: "Needs fixing"
        case nil: "No face"
        }
    }
}

/// Four corner marks around the face, so it is clear what the coach is looking at.
private struct FaceMarks: View {
    let box: CGRect

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let rect = CGRect(x: box.minX * size.width, y: box.minY * size.height,
                              width: box.width * size.width, height: box.height * size.height)
            CornerMarks(rect: rect)
                .stroke(.white.opacity(0.8), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                .shadow(color: .black.opacity(0.35), radius: 2)
                .animation(.smooth(duration: 0.25), value: box)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct CornerMarks: Shape {
    var rect: CGRect

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, CGFloat>> {
        get { AnimatablePair(AnimatablePair(rect.minX, rect.minY), AnimatablePair(rect.width, rect.height)) }
        set { rect = CGRect(x: newValue.first.first, y: newValue.first.second, width: newValue.second.first, height: newValue.second.second) }
    }

    func path(in _: CGRect) -> Path {
        let arm = min(rect.width, rect.height) * 0.2
        var path = Path()
        for corner in [(rect.minX, rect.minY, 1.0, 1.0), (rect.maxX, rect.minY, -1.0, 1.0),
                       (rect.minX, rect.maxY, 1.0, -1.0), (rect.maxX, rect.maxY, -1.0, -1.0)] {
            let (x, y, dx, dy) = corner
            path.move(to: CGPoint(x: x + arm * dx, y: y))
            path.addLine(to: CGPoint(x: x, y: y))
            path.addLine(to: CGPoint(x: x, y: y + arm * dy))
        }
        return path
    }
}

/// A dashed line a third of the way down the picture, where the eyes sit in a classic portrait.
private struct EyeLineGuide: View {
    var body: some View {
        GeometryReader { geometry in
            let y = geometry.size.height / 3
            let inset = geometry.size.width * 0.12
            Path { path in
                path.move(to: CGPoint(x: inset, y: y))
                path.addLine(to: CGPoint(x: geometry.size.width - inset, y: y))
            }
            .stroke(.white.opacity(0.7), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
            Text("Eyes about here")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white.opacity(0.85))
                .shadow(color: .black.opacity(0.5), radius: 2)
                .position(x: geometry.size.width - inset - 52, y: y - 11)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
