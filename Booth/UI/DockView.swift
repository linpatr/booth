import SwiftUI

/// The glass at the bottom of the window: a shelf of shots or effects, and under it the shutter and its options.
struct DockView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        GlassEffectContainer(spacing: 10) {
            VStack(spacing: 10) {
                // The grid shows every shot already, so the shelf steps aside for it.
                if !model.isBrowsing {
                    Group {
                        switch model.shelf {
                        case .filmstrip:
                            Filmstrip()
                                .transition(.blurReplace)
                        case .effects:
                            EffectsTray()
                                .transition(.blurReplace)
                        }
                    }
                    .frame(height: Metrics.shelfHeight)
                    .transition(.blurReplace)
                }

                ControlRow()
            }
        }
    }
}

/// Mode on the left, shutter dead center, options on the right.
struct ControlRow: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ZStack {
            HStack(spacing: 10) {
                ModePicker()
                    .disabled(model.isBusy)
                    .opacity(model.isBusy ? 0.55 : 1)
                Spacer(minLength: 100)
                options
            }
            ShutterButton()
        }
        .frame(height: Metrics.controlHeight)
        // The click that brings Booth's window forward also presses the button or opens the menu under it.
        // Without this, that first click only brings the window forward, so coming from another app a menu
        // seemed not to open.
        .allowsWindowActivationEvents(true)
        .animation(.snappy, value: model.isBusy)
    }

    private var options: some View {
        @Bindable var model = model
        return HStack(spacing: 10) {
            if model.isBrowsing {
                if model.library.supportsFavorites {
                    FavoritesOnlyButton()
                        .transition(.blurReplace)
                }
                GridSizeControl()
                    .transition(.blurReplace)
            } else {
                if model.mode == .strip {
                    Menu {
                        Picker("Layout", selection: $model.stripLayout) {
                            ForEach(StripLayout.allCases) { layout in
                                Text("\(layout.name)   \(layout.dimensions)").tag(layout)
                            }
                        }
                        .pickerStyle(.inline)
                    } label: {
                        StripLayoutGlyph(layout: model.stripLayout)
                            .foregroundStyle(.primary)
                            .frame(width: Metrics.iconButton, height: Metrics.iconButton)
                            .contentShape(.circle)
                            .glassEffect(.regular.interactive(), in: .circle)
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("How the four shots are laid out on the sheet")
                    .accessibilityLabel("Strip Layout")
                    .accessibilityValue("\(model.stripLayout.name), \(model.stripLayout.dimensions)")
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
                }

                if model.mode == .photo {
                    Menu {
                        Picker("Burst", selection: $model.burstCount) {
                            ForEach(Burst.choices, id: \.self) { count in
                                Text(Burst.title(count)).tag(count)
                            }
                        }
                        .pickerStyle(.inline)
                    } label: {
                        GlassIconLabel(
                            symbol: "square.stack.3d.down.right.fill",
                            isOn: Burst.isOn(model.burstCount),
                            badge: Burst.isOn(model.burstCount) ? "\(model.burstCount)" : nil
                        )
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .disabled(model.isBusy)
                    .opacity(model.isBusy ? 0.55 : 1)
                    .help(Burst.isOn(model.burstCount)
                        ? "Burst is on. One press takes \(model.burstCount) photos in a row, each kept as its own shot."
                        : "Burst: take several photos in a row with one press")
                    .accessibilityLabel("Burst")
                    .accessibilityValue(Burst.title(model.burstCount))
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
                }

                // Yellow when the shape cuts something off the camera's picture, like the other options that are on.
                Menu {
                    Picker("Aspect Ratio", selection: Binding(get: { model.camera.ratioInForce }, set: { model.setShotRatio($0) })) {
                        ForEach(model.camera.ratioChoices) { ratio in
                            Text(ratio.menuTitle(for: model.camera.sourceSize)).tag(ratio)
                        }
                    }
                    .pickerStyle(.inline)
                } label: {
                    GlassTextLabel(
                        text: model.camera.ratioInForce.shortTitle(for: model.camera.sourceSize),
                        isOn: model.camera.ratioInForce != .full
                    )
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .disabled(model.isBusy)
                .opacity(model.isBusy ? 0.55 : 1)
                .help("The shape of your photos, strips and videos")
                .accessibilityLabel("Aspect Ratio")
                .accessibilityValue(model.camera.ratioInForce.menuTitle(for: model.camera.sourceSize))

                Menu {
                    Picker("Timer", selection: $model.timerSeconds) {
                        ForEach(AppModel.timerChoices, id: \.self) { seconds in
                            Text(seconds == 0 ? "Off" : "\(seconds) Seconds").tag(seconds)
                        }
                    }
                    .pickerStyle(.inline)
                } label: {
                    GlassIconLabel(symbol: "timer", isOn: model.timerSeconds > 0, badge: model.timerSeconds > 0 ? "\(model.timerSeconds)" : nil)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Countdown before the shot")
                .accessibilityLabel("Timer")
                .accessibilityValue(model.timerSeconds == 0 ? "Off" : "\(model.timerSeconds) seconds")

                Button {
                    model.flashEnabled.toggle()
                } label: {
                    GlassIconLabel(symbol: model.flashEnabled ? "bolt.fill" : "bolt.slash.fill", isOn: model.flashEnabled)
                }
                .buttonStyle(.plain)
                .help(model.flashEnabled ? "Screen flash is on. The display lights you for each photo." : "Screen flash is off")
                .accessibilityLabel("Screen Flash")
                .accessibilityValue(model.flashEnabled ? "On" : "Off")

                Button {
                    withAnimation(.smooth(duration: 0.35)) {
                        model.shelf = model.shelf == .effects ? .filmstrip : .effects
                    }
                } label: {
                    GlassIconLabel(symbol: "camera.filters", isOn: model.shelf == .effects || model.camera.effect != .none)
                }
                .buttonStyle(.plain)
                .help(model.shelf == .effects ? "Show your shots" : "Effects")
                .accessibilityLabel("Effects")
                .accessibilityValue(model.camera.effect.name)
            }
        }
        .animation(.snappy, value: model.timerSeconds)
        .animation(.snappy, value: model.burstCount)
        .animation(.snappy, value: model.mode)
        .animation(.snappy, value: model.stripLayout)
    }
}

/// Photo, Strip or Video, as one glass capsule with a highlight that slides to the choice.
struct ModePicker: View {
    @Environment(AppModel.self) private var model
    @Namespace private var highlight

    var body: some View {
        HStack(spacing: 2) {
            ForEach(AppModel.Mode.allCases) { mode in
                let isSelected = model.mode == mode
                Button {
                    model.switchMode(to: mode)
                } label: {
                    Label(mode.title, systemImage: mode.symbol)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                        .padding(.horizontal, 14)
                        .frame(height: Metrics.iconButton - 8)
                        .background {
                            if isSelected {
                                Capsule()
                                    .fill(.white.opacity(0.2))
                                    .matchedGeometryEffect(id: "selection", in: highlight)
                            }
                        }
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .help(help(for: mode))
            }
        }
        .padding(4)
        .glassEffect(.regular.interactive(), in: .capsule)
    }

    private func help(for mode: AppModel.Mode) -> String {
        switch mode {
        case .photo: "A photo, or a burst of them (\(mode.key))"
        case .strip: "Four shots on one sheet (\(mode.key))"
        case .video: "A video with sound (\(mode.key))"
        }
    }
}

/// The big round button. Its middle shows what pressing it will do.
struct ShutterButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Button {
            model.shutter()
        } label: {
            ZStack {
                Circle()
                    .strokeBorder(.white.opacity(0.92), lineWidth: 3)
                    .padding(5)
                core
            }
            .frame(width: Metrics.controlHeight, height: Metrics.controlHeight)
            .contentShape(.circle)
            .glassEffect(.regular.interactive(), in: .circle)
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.5 : 1)
        .help(help)
        .accessibilityLabel(help)
        .animation(.snappy(duration: 0.25), value: model.phase)
        .animation(.snappy(duration: 0.25), value: model.mode)
        .animation(.snappy(duration: 0.25), value: model.isLive)
    }

    @ViewBuilder
    private var core: some View {
        if !model.isLive {
            Image(systemName: "camera.fill")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(.white)
                .transition(.scale.combined(with: .opacity))
        } else {
            switch model.phase {
            case .countdown(let remaining):
                Text("\(remaining)")
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .contentTransition(.numericText(countsDown: true))
            case .recording:
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(.red)
                    .frame(width: 26, height: 26)
            case .capturing, .finishing:
                Circle()
                    .fill(.white.opacity(0.6))
                    .padding(16)
            case .idle:
                Circle()
                    .fill(model.mode == .video ? Color.red : Color.white)
                    .padding(10)
            }
        }
    }

    private var isDisabled: Bool {
        if !model.isLive { return false }
        switch model.phase {
        case .capturing, .finishing: return true
        case .idle: return !model.camera.hasFrames
        case .countdown, .recording: return false
        }
    }

    private var help: String {
        if !model.isLive { return "Back to the camera" }
        switch model.phase {
        case .countdown: return "Cancel"
        case .recording: return "Stop recording"
        default:
            switch model.mode {
            case .photo:
                return model.takesBurst ? "Take \(model.burstCount) photos (Space or Return)" : "Take a photo (Space or Return)"
            case .strip: return "Take four shots (Space or Return)"
            case .video: return "Record a video (Space or Return)"
            }
        }
    }
}
