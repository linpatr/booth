import SwiftUI

/// The toolbar button that opens the camera picker. It names the camera that is live.
struct CameraPickerLabel: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: model.camera.activeCamera?.symbol ?? "video.slash")
                .font(.system(size: 13, weight: .medium))
            Text(model.camera.activeCamera?.name ?? "No Camera")
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)
            Image(systemName: "chevron.down")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 4)
    }
}

/// Everything about where the picture and sound come from, in one popover.
struct CameraPicker: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var camera = model.camera
        VStack(alignment: .leading, spacing: 0) {
            header("Camera")

            VStack(spacing: 2) {
                CameraRow(
                    symbol: "sparkles",
                    title: "Automatic",
                    detail: automaticDetail,
                    isChosen: camera.choice == .automatic,
                    isLive: false
                ) {
                    camera.choice = .automatic
                }

                ForEach(camera.cameras) { device in
                    CameraRow(
                        symbol: device.symbol,
                        title: device.name,
                        detail: device.detail,
                        isChosen: camera.isSelected(device),
                        isLive: camera.activeCameraID == device.id
                    ) {
                        camera.choice = .device(device.id)
                    }
                }
            }
            .padding(.horizontal, 8)

            if !camera.cameras.contains(where: { $0.kind == .continuity }) {
                Label {
                    Text("To use your iPhone, bring it close to this Mac, locked and on its side.")
                } icon: {
                    Image(systemName: "iphone.radiowaves.left.and.right")
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 18)
                .padding(.top, 10)
            }

            Divider()
                .padding(.vertical, 12)
                .padding(.horizontal, 16)

            VStack(alignment: .leading, spacing: 10) {
                optionRow("Microphone", symbol: "mic.fill") {
                    Picker("Microphone", selection: $camera.microphoneID) {
                        Text("Automatic").tag(String?.none)
                        if !camera.microphones.isEmpty { Divider() }
                        ForEach(camera.microphones) { microphone in
                            Text(microphone.name).tag(String?.some(microphone.id))
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }

                optionRow("Mirror", symbol: "arrow.left.and.right.righttriangle.left.righttriangle.right.fill") {
                    Toggle("Mirror", isOn: $camera.isMirrored)
                        .labelsHidden()
                        .disabled(camera.activeCamera?.facesUser == false)
                }

                if camera.systemEffects.centerStageSupported {
                    optionRow("Center Stage", symbol: "person.crop.rectangle.fill") {
                        Toggle("Center Stage", isOn: Binding(get: { camera.systemEffects.centerStage }, set: { camera.setCenterStage($0) }))
                            .labelsHidden()
                    }
                }
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .padding(.horizontal, 18)

            Divider()
                .padding(.vertical, 12)
                .padding(.horizontal, 16)

            HStack(spacing: 8) {
                if camera.systemEffects.portrait { effectChip("Portrait", symbol: "person.crop.square.fill") }
                if camera.systemEffects.studioLight { effectChip("Studio Light", symbol: "light.max") }
                Spacer(minLength: 0)
                Button("Video Effects…") {
                    camera.showSystemEffectsPanel()
                }
                .buttonStyle(.glass)
                .help("Portrait, Studio Light and more, from macOS")
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 14)
        }
        .frame(width: 340)
        .padding(.top, 14)
    }

    private var automaticDetail: String {
        if let name = model.camera.automaticCamera?.name {
            return "Your iPhone when it's close. Right now, \(name)."
        }
        return "Your iPhone when it's close, or whatever is connected."
    }

    private func optionRow<Control: View>(_ title: String, symbol: String, @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing: 12) {
            Label(title, systemImage: symbol)
            Spacer(minLength: 12)
            control()
        }
    }

    private func header(_ title: String) -> some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 18)
            .padding(.bottom, 8)
    }

    private func effectChip(_ title: String, symbol: String) -> some View {
        Label(title, systemImage: symbol)
            .font(.caption.weight(.medium))
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(.quaternary, in: .capsule)
            .help("\(title) is on, from macOS Video Effects")
    }
}

/// One camera in the picker.
private struct CameraRow: View {
    let symbol: String
    let title: String
    let detail: String
    let isChosen: Bool
    let isLive: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                Image(systemName: symbol)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(isChosen ? Color.white : Color.primary)
                    .frame(width: 34, height: 34)
                    .background(isChosen ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.quaternary), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.body.weight(.medium))
                        .lineLimit(1)
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 6)

                if isLive {
                    HStack(spacing: 5) {
                        PulsingDot(color: .green)
                        Text("Live")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                Image(systemName: "checkmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.tint)
                    .opacity(isChosen ? 1 : 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(isHovering ? AnyShapeStyle(.quaternary.opacity(0.7)) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}
