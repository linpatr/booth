import SwiftUI

/// Sizes shared by the views, so the pieces line up.
enum Metrics {
    static let stageRadius: CGFloat = 22
    static let shelfHeight: CGFloat = 72
    static let shelfRadius: CGFloat = 20
    static let tileSize = CGSize(width: 77, height: 58)
    /// Thumbnails are asked for at one size everywhere, three times the tile, so each is made only once.
    static let thumbnailPixels = CGSize(width: 231, height: 174)
    static let tileRadius: CGFloat = 11
    static let tileSpacing: CGFloat = 6
    static let shelfPadding: CGFloat = 7
    static let controlHeight: CGFloat = 72
    static let iconButton: CGFloat = 46
    /// The grid of all shots: the gap between shots, the space at its sides, and the corners of a shot.
    static let gridSpacing: CGFloat = 4
    static let gridPadding: CGFloat = 14
    static let gridTileRadius: CGFloat = 7

    /// The width a shelf needs to show `count` tiles without scrolling.
    static func shelfWidth(tiles count: Int, extra: CGFloat = 0) -> CGFloat {
        let tiles = CGFloat(count) * tileSize.width + CGFloat(max(count - 1, 0)) * tileSpacing
        return tiles + shelfPadding * 2 + extra
    }
}

/// A round glass button holding one symbol, with an optional count on its corner.
struct GlassIconLabel: View {
    let symbol: String
    var isOn = false
    /// A count shown on the top right corner, such as the seconds of the timer. Nil shows none.
    var badge: String?

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(isOn ? Color.yellow : Color.primary)
            .frame(width: Metrics.iconButton, height: Metrics.iconButton)
            // The badge is part of the button's content, which is drawn over its glass. Laid over the button
            // from outside, it would be drawn under the glass, as the glass container lifts all glass above it.
            .overlay(alignment: .topTrailing) {
                if let badge {
                    CornerBadge(text: badge)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .contentShape(.circle)
            .glassEffect(isOn ? .regular.tint(.yellow.opacity(0.18)).interactive() : .regular.interactive(), in: .circle)
    }
}

/// A round glass button holding a few characters, such as "4:3".
struct GlassTextLabel: View {
    let text: String
    var isOn = false

    var body: some View {
        Text(text)
            .font(.system(size: 12.5, weight: .semibold, design: .rounded))
            .foregroundStyle(isOn ? Color.yellow : Color.primary)
            .frame(width: Metrics.iconButton, height: Metrics.iconButton)
            .contentShape(.circle)
            .glassEffect(isOn ? .regular.tint(.yellow.opacity(0.18)).interactive() : .regular.interactive(), in: .circle)
    }
}

/// A small drawing of a strip layout: four cells arranged the way the sheet will be.
struct StripLayoutGlyph: View {
    let layout: StripLayout

    private var size: CGSize {
        switch layout {
        case .strip: CGSize(width: 9, height: 21)
        case .row: CGSize(width: 22, height: 8)
        case .grid: CGSize(width: 17, height: 14)
        }
    }

    var body: some View {
        Grid(horizontalSpacing: 1.5, verticalSpacing: 1.5) {
            ForEach(0..<layout.rows, id: \.self) { _ in
                GridRow {
                    ForEach(0..<layout.columns, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 1.3, style: .continuous)
                    }
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .accessibilityHidden(true)
    }
}

/// A small yellow count on the corner of a glass button.
struct CornerBadge: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .bold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(.black)
            .padding(.horizontal, 5)
            .frame(minWidth: 18, minHeight: 18)
            .background(.yellow, in: .capsule)
            .offset(x: 4, y: -4)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// A short message that floats over the top of the window for a few seconds.
struct ToastView: View {
    let toast: AppModel.Toast

    var body: some View {
        Label(toast.text, systemImage: toast.symbol)
            .font(.callout.weight(.medium))
            .lineLimit(2)
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .glassEffect(.regular, in: .capsule)
            .frame(maxWidth: 460)
    }
}

/// A small glass capsule that sits on the stage: recording time, strip progress, a notice.
struct StageBadge<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 8) { content }
            .font(.callout.weight(.semibold))
            .padding(.horizontal, 14)
            .frame(height: 34)
            .glassEffect(.regular, in: .capsule)
    }
}

/// A dot that breathes, to say something is live.
struct PulsingDot: View {
    var color: Color = .red
    @State private var dimmed = false

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 9, height: 9)
            .opacity(dimmed ? 0.35 : 1)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { dimmed = true }
            }
    }
}

extension TimeInterval {
    /// "0:07" or "1:02:03".
    var clockText: String {
        let total = max(0, Int(self.rounded(.down)))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, seconds)
            : String(format: "%d:%02d", minutes, seconds)
    }
}
