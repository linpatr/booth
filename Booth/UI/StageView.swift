import AVKit
import SwiftUI

/// The picture itself: the live preview, or the shot being looked at, with the countdown and status drawn over it.
struct StageView: View {
    @Environment(AppModel.self) private var model

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Metrics.stageRadius, style: .continuous)
    }

    /// The stage takes the shape of what it shows, so nothing is ever cropped or hidden under the controls.
    private var aspectRatio: CGFloat {
        if let item = model.selectedItem { return item.aspectRatio ?? 16.0 / 9.0 }
        return model.camera.aspectRatio
    }

    var body: some View {
        ZStack {
            card
                .aspectRatio(aspectRatio, contentMode: .fit)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.smooth(duration: 0.35), value: aspectRatio)
    }

    private var card: some View {
        ZStack {
            FrameSurface(
                hub: model.camera.engine.hub,
                role: .stage,
                cornerRadius: Metrics.stageRadius,
                isActive: model.isLive
            )
            .opacity(model.camera.hasFrames && !model.isViewing ? 1 : 0)

            if !model.camera.hasFrames, !model.isViewing {
                CameraStatusCard()
                    .transition(.opacity)
            }

            if let item = model.selectedItem {
                ViewerView(item: item)
                    .id(item.id)
                    .transition(.opacity)
            } else {
                LiveOverlay()
            }
        }
        .clipShape(shape)
        .overlay { shape.strokeBorder(.white.opacity(0.14), lineWidth: 1) }
        .background {
            shape
                .fill(.black.opacity(0.25))
                .shadow(color: .black.opacity(0.45), radius: 30, y: 16)
        }
        .animation(.smooth(duration: 0.4), value: model.camera.hasFrames)
    }
}

/// What is drawn over the live preview: the zoom steps, and the countdown and status while a shot is being taken.
private struct LiveOverlay: View {
    @Environment(AppModel.self) private var model
    @State private var pinchStart: CGFloat?

    var body: some View {
        ZStack {
            // A pinch on the trackpad zooms the picture, as it does in the iPhone's camera.
            // Only over a live picture: with no picture, the card underneath has buttons that must stay reachable.
            if model.camera.hasFrames {
                Color.clear
                    .contentShape(.rect)
                    .gesture(
                        MagnifyGesture()
                            .onChanged { value in
                                let start = pinchStart ?? model.camera.zoom
                                pinchStart = start
                                model.setZoom(start * value.magnification)
                            }
                            .onEnded { _ in pinchStart = nil }
                    )
            }

            if model.coach.isOn, model.camera.hasFrames, showsCoach {
                CoachOverlay()
                    .transition(.opacity)
            }

            if case .countdown(let remaining) = model.phase {
                Text("\(remaining)")
                    .font(.system(size: 190, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.94))
                    .shadow(color: .black.opacity(0.35), radius: 26, y: 8)
                    .id(remaining)
                    .transition(.asymmetric(
                        insertion: .scale(scale: 1.45).combined(with: .opacity),
                        removal: .scale(scale: 0.7).combined(with: .opacity)
                    ))
            }

            // The shutter blink. With the screen flash on, the whole display is already white.
            Color.white
                .opacity(model.stageFlash ? (model.flashEnabled ? 1 : 0.55) : 0)
                .allowsHitTesting(false)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .top) {
            badges
                .padding(.top, 14)
        }
        .overlay(alignment: .topLeading) {
            // The sizes, and under them the coach's card, which share the corner.
            VStack(alignment: .leading, spacing: 8) {
                if model.showsSizes, model.camera.hasFrames, !model.isBusy {
                    SizeLabel()
                        .transition(.opacity)
                }
                if model.coach.isOn, model.camera.hasFrames, showsCoach {
                    CoachCard()
                        .transition(.opacity)
                }
            }
            .padding(14)
        }
        .animation(.snappy, value: model.isBusy)
        .overlay(alignment: .bottom) {
            VStack(spacing: 10) {
                if let notice = model.camera.standInNotice {
                    StageBadge {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.yellow)
                        Text(notice)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 14)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                // In a strip, each shot's pose idea is shown big, by the countdown, where the eyes are.
                if model.mode == .strip, model.isBusy, let idea = model.coach.poseIdea {
                    StageBadge {
                        Image(systemName: "figure.wave")
                            .foregroundStyle(.cyan)
                        Text(idea)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 14)
                    .id(idea)
                    .transition(.scale(scale: 0.9).combined(with: .opacity))
                }
                if model.camera.hasFrames {
                    ZoomControl()
                        .transition(.opacity)
                }
            }
            .padding(.bottom, 14)
            .animation(.smooth(duration: 0.3), value: model.coach.poseIdea)
        }
        .animation(.smooth(duration: 0.3), value: model.coach.isOn)
        .animation(.smooth(duration: 0.3), value: showsCoach)
    }

    /// The coach is up while there is time to act on it: before a shot and during its countdown.
    private var showsCoach: Bool {
        switch model.phase {
        case .idle, .countdown: true
        default: false
        }
    }

    @ViewBuilder
    private var badges: some View {
        if model.phase == .recording, let started = model.recordingStarted {
            StageBadge {
                PulsingDot()
                TimelineView(.periodic(from: started, by: 0.5)) { context in
                    Text(context.date.timeIntervalSince(started).clockText)
                        .monospacedDigit()
                }
            }
            .transition(.scale(scale: 0.8).combined(with: .opacity))
        } else if model.takesBurst, model.phase == .capturing || model.phase == .finishing {
            StageBadge {
                if model.phase == .finishing {
                    ProgressView()
                        .controlSize(.small)
                    Text("Saving \(model.burstCount) photos")
                } else {
                    ForEach(0..<model.burstCount, id: \.self) { index in
                        Circle()
                            .fill(index < model.burstShotsTaken ? Color.white : Color.white.opacity(0.28))
                            .frame(width: 9, height: 9)
                    }
                }
            }
            .transition(.scale(scale: 0.8).combined(with: .opacity))
        } else if model.mode == .strip, model.isBusy {
            StageBadge {
                if model.phase == .finishing {
                    ProgressView()
                        .controlSize(.small)
                    Text("Putting the strip together")
                } else {
                    ForEach(0..<AppModel.shotsPerStrip, id: \.self) { index in
                        Circle()
                            .fill(index < model.stripShotsTaken ? Color.white : Color.white.opacity(0.28))
                            .frame(width: 9, height: 9)
                    }
                }
            }
            .transition(.scale(scale: 0.8).combined(with: .opacity))
        } else if model.mode == .video, model.phase == .finishing {
            StageBadge {
                ProgressView()
                    .controlSize(.small)
                Text("Saving the video")
            }
            .transition(.scale(scale: 0.8).combined(with: .opacity))
        }
    }
}

/// The size of the live picture and of the next shot, so it is plain what Portrait, a zoom or a burst costs.
/// The tooltip says where each comes from.
private struct SizeLabel: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let sizes = model.shotSizes
        let settings = model.pictureSettings
        var first = [InfoLabel.Part(sizes.liveText, secondary: true), InfoLabel.Part(sizes.shotText)]
        if let note = sizes.note {
            first.append(InfoLabel.Part(note.prefix(1).uppercased() + note.dropFirst(), secondary: true))
        }
        return InfoLabel(first: first, second: settings.items.map { InfoLabel.Part($0) },
                         help: [sizes.help, settings.help].filter { !$0.isEmpty }.joined(separator: "\n\n"))
    }
}

/// Short facts on glass in the corner of the stage, split by thin lines. One line where it fits, and the second
/// group on a line of its own where it does not.
struct InfoLabel: View {
    struct Part: Hashable {
        var text: String
        var secondary = false

        init(_ text: some StringProtocol, secondary: Bool = false) {
            self.text = String(text)
            self.secondary = secondary
        }
    }

    let first: [Part]
    var second: [Part] = []
    var help: String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            capsule(first + second)
            VStack(alignment: .leading, spacing: 6) {
                capsule(first)
                if !second.isEmpty { capsule(second) }
            }
        }
        .font(.system(size: 11, weight: .semibold, design: .rounded))
        .monospacedDigit()
        .contentTransition(.numericText())
        .animation(.snappy, value: first)
        .animation(.snappy, value: second)
        .help(help)
        .accessibilityElement(children: .combine)
    }

    private func capsule(_ parts: [Part]) -> some View {
        HStack(spacing: 8) {
            ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                if index > 0 {
                    Capsule()
                        .fill(.secondary.opacity(0.5))
                        .frame(width: 1, height: 12)
                }
                Text(part.text)
                    .foregroundStyle(part.secondary ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                    .lineLimit(1)
            }
        }
        .fixedSize()
        .padding(.horizontal, 11)
        .frame(height: 26)
        .glassEffect(.regular, in: .capsule)
    }
}

/// The zoom steps on the bottom edge of the live picture, as in the iPhone's camera: the step in use is
/// yellow and shows the zoom itself, which a pinch can leave between two steps.
private struct ZoomControl: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let zoom = model.zoomTarget
        let scale = model.camera.zoomScale
        let current = ShotZoom.preset(holding: zoom, in: scale)
        HStack(spacing: 3) {
            ForEach(scale.presets, id: \.self) { preset in
                let isCurrent = preset == current
                Button {
                    model.zoom(to: preset)
                } label: {
                    Text(isCurrent ? ShotZoom.label(zoom) : ShotZoom.number(preset))
                        .font(.system(size: isCurrent ? 12 : 11, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(isCurrent ? Color.yellow : Color.white)
                        .frame(width: isCurrent ? 40 : 30, height: 28)
                        .background(.black.opacity(isCurrent ? 0.42 : 0.24), in: .capsule)
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Zoom \(ShotZoom.label(preset))")
                .accessibilityAddTraits(isCurrent ? .isSelected : [])
            }
        }
        .padding(4)
        .glassEffect(.regular, in: .capsule)
        .animation(.snappy(duration: 0.2), value: current)
        .help(model.camera.usesLensZoom
            ? "Zoom with the camera's own lenses. The = and - keys step in and out, and 0 goes back to 1×."
            : "Zoom in on the middle of the picture. The = and - keys step in and out, and 0 shows the whole picture.")
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Zoom")
        .accessibilityValue(ShotZoom.label(zoom))
    }
}

/// Shown on the stage when there is no picture: what is wrong, and the one thing to do about it.
private struct CameraStatusCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 14) {
            switch model.camera.status {
            case .needsPermission:
                message(
                    symbol: "camera.fill",
                    title: "Allow the camera",
                    text: "macOS is asking whether Booth may use your camera. Choose Allow to see yourself here."
                )
            case .denied:
                message(
                    symbol: "camera.fill",
                    title: "Booth can't use the camera",
                    text: "Turn Booth on under Privacy & Security › Camera in System Settings, then come back."
                )
                Button("Open Camera Settings") { PhotosBridge.openPrivacySettings(.camera) }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
            case .noCamera:
                message(
                    symbol: "iphone.radiowaves.left.and.right",
                    title: "No camera yet",
                    text: "Bring your iPhone close to this Mac, locked and held steady on its side, and it becomes the camera. Any camera you plug in works too."
                )
                Text("Continuity Camera needs Wi-Fi and Bluetooth on, and the same Apple Account on both devices.")
                    .font(.footnote)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 380)
            case .starting, .running:
                ProgressView()
                    .controlSize(.large)
                Text(startingText)
                    .font(.title3.weight(.medium))
                    .foregroundStyle(.secondary)
            case .failed(let reason):
                message(symbol: "exclamationmark.triangle.fill", title: "The camera stopped", text: reason)
                Button("Try Again") { model.camera.restart() }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Metrics.stageRadius, style: .continuous))
    }

    private var startingText: String {
        guard let camera = model.camera.activeCamera else { return "Starting the camera" }
        return camera.kind == .continuity || camera.kind == .deskView ? "Waking \(camera.name)" : "Starting \(camera.name)"
    }

    @ViewBuilder
    private func message(symbol: String, title: String, text: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 44, weight: .regular))
            .foregroundStyle(.secondary)
            .symbolRenderingMode(.hierarchical)
            .padding(.bottom, 2)
        Text(title)
            .font(.title2.weight(.semibold))
        Text(text)
            .font(.body)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 400)
    }
}

/// One shot, shown large in place of the live preview.
struct ViewerView: View {
    @Environment(AppModel.self) private var model
    let item: LibraryItem
    @State private var image: NSImage?
    @State private var player: AVPlayer?
    @State private var details: ShotDetails?

    var body: some View {
        ZStack {
            Color.black
            if let player {
                PlayerSurface(player: player)
            } else if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                ProgressView()
                    .controlSize(.large)
            }
        }
        // The shot's own size, and how it was taken, as the live picture's label says it before.
        .overlay(alignment: .topLeading) {
            if model.showsSizes, let details {
                InfoLabel(first: [InfoLabel.Part(details.title)] + (details.sourceText.map { [InfoLabel.Part($0, secondary: true)] } ?? []),
                          second: (details.note?.settings ?? []).map { InfoLabel.Part($0) },
                          help: details.help)
                    .padding(14)
                    .transition(.opacity)
            }
        }
        .animation(.snappy, value: details)
        // Right-click the picture for the same menu its filmstrip tile has.
        .contextMenu { ShotMenu(item: item, model: model) }
        .task(id: item.cacheKey) {
            await load()
        }
        .task(id: item.cacheKey) {
            details = await model.library.details(for: item)
        }
        .onDisappear {
            player?.pause()
        }
    }

    private func load() async {
        // The small picture first, so there is something to see at once.
        if image == nil {
            image = await model.library.thumbnail(for: item, size: Metrics.thumbnailPixels)
        }
        switch item.kind {
        case .photo:
            let scale = NSScreen.main?.backingScaleFactor ?? 2
            let longest = max(NSScreen.main?.frame.width ?? 1600, 1600) * scale
            if let full = await model.library.fullImage(for: item, maxPixelSize: longest) {
                image = full
            }
        case .video:
            if let playerItem = await model.library.playerItem(for: item) {
                let player = AVPlayer(playerItem: playerItem)
                self.player = player
                model.viewerPlayer = player
            }
        }
    }
}

/// AVKit's player view, with its floating controls.
///
/// SwiftUI's own `VideoPlayer` is not used because it aborts at launch of the first video on this system:
/// it cannot find its AppKit superclass unless AVKit has already been loaded some other way.
private struct PlayerSurface: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .floating
        view.videoGravity = .resizeAspect
        view.showsFullScreenToggleButton = true
        view.allowsPictureInPicturePlayback = false
        view.player = player
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player { view.player = player }
    }

    static func dismantleNSView(_ view: AVPlayerView, coordinator: ()) {
        view.player?.pause()
        view.player = nil
    }
}
