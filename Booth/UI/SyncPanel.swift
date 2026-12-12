import Photos
import SwiftUI

/// Where shots are kept, and the link between Booth and the Photos app.
struct SyncPanel: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var library = model.library
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: statusSymbol)
                    .font(.system(size: 24))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(statusTint)
                    .frame(width: 34)
                VStack(alignment: .leading, spacing: 3) {
                    Text(statusTitle)
                        .font(.headline)
                    Text(statusText)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if library.photosAvailable {
                Toggle("Keep shots in Photos", isOn: $library.keepsShotsInPhotos)
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }

            if library.storage == .photos, library.strayFileCount > 0 {
                HStack {
                    Text(strayText)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    if library.isImporting {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Button("Move to Photos") {
                            Task { await library.importStrayFiles() }
                        }
                        .help("Copies them into the Booth album, then puts the files in the Trash")
                    }
                }
                .padding(10)
                .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            HStack {
                actionButton
                Spacer()
                if FileManager.default.fileExists(atPath: library.folder.path) {
                    Button("Show Folder") {
                        NSWorkspace.shared.activateFileViewerSelecting([library.folder])
                    }
                    .buttonStyle(.glass)
                    .help("Pictures › Booth, where shots go when Photos is not connected")
                }
            }
        }
        .padding(16)
        .frame(width: 350)
    }

    @ViewBuilder
    private var actionButton: some View {
        let library = model.library
        if library.storage == .photos {
            Button("Open Album in Photos") {
                PhotosBridge.openAlbum(identifier: library.albumIdentifier)
            }
            .buttonStyle(.glassProminent)
        } else if library.wantsPhotos, library.authorization == .notDetermined {
            Button("Connect Photos…") {
                Task { await library.connectPhotos() }
            }
            .buttonStyle(.glassProminent)
        } else if library.wantsPhotos {
            Button("Open Photos Settings") {
                PhotosBridge.openPrivacySettings(.photos)
            }
            .buttonStyle(.glassProminent)
        }
    }

    private var statusSymbol: String {
        model.library.storage == .photos ? "photo.badge.checkmark.fill" : "folder.fill"
    }

    private var statusTint: Color {
        model.library.storage == .photos ? .green : .secondary
    }

    private var statusTitle: String {
        let library = model.library
        if library.storage == .photos {
            let count = library.items.count
            return count == 1 ? "1 shot in Photos" : "\(count) shots in Photos"
        }
        if !library.photosAvailable { return "Shots are in a demo folder" }
        if !library.keepsShotsInPhotos { return "Shots are in Pictures › Booth" }
        return library.authorization == .notDetermined ? "Keep your shots in Photos" : "Photos isn't connected"
    }

    private var statusText: String {
        let library = model.library
        if library.storage == .photos {
            return "Booth saves into the Booth album and shows what is in it. Favorite, edit or delete a shot in either app and the other one follows."
        }
        if !library.photosAvailable {
            return "This is the demo. Nothing here touches your Photos library."
        }
        if !library.keepsShotsInPhotos {
            return "Shots are saved as files on this Mac. Turn this on to keep them in the Booth album in Photos."
        }
        if library.authorization == .notDetermined {
            return "Connect Photos and every shot goes into a Booth album, so it is on your other devices too. Until then shots are files in Pictures › Booth."
        }
        return "Booth isn't allowed to use Photos, so shots are files in Pictures › Booth. Allow it under Privacy & Security › Photos."
    }

    private var strayText: String {
        let count = model.library.strayFileCount
        return count == 1 ? "1 shot is still a file on this Mac." : "\(count) shots are still files on this Mac."
    }
}
