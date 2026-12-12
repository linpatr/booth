import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        @Bindable var library = model.library
        @Bindable var camera = model.camera
        Form {
            Section {
                Toggle("Larger stills when the camera has them", isOn: $model.highResolutionStills)
                Toggle("Mirror", isOn: $camera.isMirrored)
                Toggle("Sounds", isOn: $model.soundsEnabled)
            } header: {
                Text("Capture")
            } footer: {
                Text("A photo is the frame the preview is showing, so it is exactly what you saw. Some cameras can take a still larger than their live picture, and Booth uses that instead when the first switch is on. An iPhone used as a Continuity Camera has no larger still, so it is not affected. Mirror flips the preview and what is saved, the way a mirror would.")
            }

            Section {
                Picker("Four-shot layout", selection: $model.stripLayout) {
                    ForEach(StripLayout.allCases) { layout in
                        Text("\(layout.name), \(layout.dimensions)").tag(layout)
                    }
                }
            } header: {
                Text("Strip")
            }

            Section {
                Toggle("Keep shots in Photos", isOn: $library.keepsShotsInPhotos)
                    .disabled(!library.photosAvailable)
                LabeledContent("Shots are in") {
                    Text(library.storage == .photos ? "Photos › Booth album" : "Pictures › Booth")
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Library")
            } footer: {
                Text("With Photos connected, the Booth album is the only copy of your shots, and the filmstrip shows that album. Without it, shots are files in Pictures › Booth.")
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
    }
}
