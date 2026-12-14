import SwiftUI

/// The window: the picture in the middle, a live blurred copy of it behind everything, and glass controls on top.
struct RootView: View {
    @Environment(AppModel.self) private var model
    @State private var showingCameraPicker = false
    @State private var showingSync = false

    var body: some View {
        ZStack {
            Backdrop()
                .ignoresSafeArea()

            if model.showsGrid {
                // The grid stays in place under a shot opened from it, so coming back finds it where it was.
                ShotGrid()
                    .id(model.gridOpenings)
                    .opacity(model.isViewing ? 0 : 1)
                    .allowsHitTesting(!model.isViewing)
                    .accessibilityHidden(model.isViewing)
                    .transition(.opacity)
            }

            if model.isBrowsing {
                // Shots scroll up under the toolbar, which has no background of its own. This shade, fading
                // out downward, keeps the toolbar readable over them.
                VStack(spacing: 0) {
                    LinearGradient(
                        stops: [
                            .init(color: .black.opacity(0.62), location: 0),
                            .init(color: .black.opacity(0.4), location: 0.5),
                            .init(color: .black.opacity(0), location: 1),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 100)
                    Spacer(minLength: 0)
                }
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .transition(.opacity)
            }

            VStack(spacing: 0) {
                // While the grid is on screen the stage is only hidden, not removed, so the camera's
                // picture does not have to be set up again on the way back.
                StageView()
                    .padding(.horizontal, 20)
                    .padding(.top, 4)
                    .padding(.bottom, 16)
                    .opacity(model.isBrowsing ? 0 : 1)
                    .allowsHitTesting(!model.isBrowsing)
                    .accessibilityHidden(model.isBrowsing)
                DockView()
                    .padding(.horizontal, 14)
                    .padding(.bottom, 14)
            }
        }
        .overlay(alignment: .top) {
            if let toast = model.toast {
                ToastView(toast: toast)
                    .padding(.top, 10)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .id(toast.id)
            }
        }
        // Escape is caught here, in the window. A menu command with Escape as its key never fires.
        // 1, 2 and 3 pick the mode, in the order of the mode switch.
        .background(KeyCatcher { key in
            if key.code == KeyCode.escape { return model.escape() }
            // Space is a second shutter key. With Full Keyboard Access on, Space belongs to the control
            // that has the keyboard focus, so it is left alone.
            if key.code == KeyCode.space, !NSApp.isFullKeyboardAccessEnabled {
                model.space()
                return true
            }
            if let mode = AppModel.Mode.allCases.first(where: { String($0.key) == key.characters }) {
                model.switchMode(to: mode)
                return true
            }
            // F favorites the shot being looked at. The period key does too, because that is the key in Photos.
            // Lowercased so that Caps Lock does not turn the key off.
            if key.characters.lowercased() == "f" || key.characters == "." { return model.favoriteKey() }
            // G opens the grid of all shots, and closes it.
            if key.characters.lowercased() == "g" { return model.toggleGrid() }
            // C turns the photo coach on and off, and P shows a pose idea, the next one each time.
            if key.characters.lowercased() == "c" {
                model.coach.isOn.toggle()
                return true
            }
            if key.characters.lowercased() == "p", model.coach.isOn {
                model.coach.nextPose()
                return true
            }
            // On the live picture, = and - zoom in and out a step, and 0 goes back to 1×.
            if model.canZoom {
                switch key.characters {
                // "+" is the plus key of a number pad. Shift and = is left alone, like every key with Shift held.
                case "=", "+": return model.zoomStep(1)
                case "-": return model.zoomStep(-1)
                case "0":
                    model.zoom(to: 1)
                    return true
                default: break
                }
            }
            // In the grid, up and down move the ring a row. Left and right are menu keys (see BoothCommands).
            if model.isBrowsing, key.code == KeyCode.upArrow || key.code == KeyCode.downArrow {
                model.moveGridCursor(rows: key.code == KeyCode.upArrow ? -1 : 1)
                return true
            }
            return false
        })
        .toolbar { toolbar }
        .toolbar(removing: .title)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Button {
                showingCameraPicker.toggle()
            } label: {
                CameraPickerLabel()
            }
            .help("Choose a camera")
            .popover(isPresented: $showingCameraPicker, arrowEdge: .bottom) {
                CameraPicker()
                    .environment(model)
            }
        }

        if model.isBrowsing, !model.gridTitle.isEmpty {
            // The dates of the shots on screen, where a window's title goes.
            ToolbarItem(placement: .principal) {
                Text(model.gridTitle)
                    .font(.headline)
                    .lineLimit(1)
                    .shadow(color: .black.opacity(0.5), radius: 6)
            }
            .sharedBackgroundVisibility(.hidden)
        }

        ToolbarSpacer(.flexible)

        if let item = model.targetItem {
            ToolbarItemGroup(placement: .primaryAction) {
                if model.library.canFavorite(item) {
                    Button {
                        model.toggleFavorite(item)
                    } label: {
                        Label("Favorite", systemImage: item.isFavorite ? "heart.fill" : "heart")
                    }
                    .help(item.isFavorite ? "Remove from Favorites" : (item.isInPhotos ? "Favorite. It shows in Photos too." : "Favorite"))
                }

                ShareLink(item: ShotFile(item: item, library: model.library), preview: SharePreview(item.kind == .video ? "Video" : "Photo")) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .help("Share")

                Button {
                    model.reveal(item)
                } label: {
                    Label(item.isInPhotos ? "Show in Photos" : "Show in Finder", systemImage: item.isInPhotos ? "photo.on.rectangle.angled" : "folder")
                }
                .help(item.isInPhotos ? "Show in Photos" : "Show in Finder")

                Button {
                    model.delete(item)
                } label: {
                    Label("Delete", systemImage: "trash")
                }
                .help(item.isInPhotos ? "Delete. Photos keeps it in Recently Deleted." : "Move to the Trash")
            }

            ToolbarSpacer(.fixed, placement: .primaryAction)
        }

        ToolbarItem(placement: .primaryAction) {
            Toggle(isOn: Binding(get: { model.coach.isOn }, set: { model.coach.isOn = $0 })) {
                Label("Photo Coach", systemImage: "person.fill.viewfinder")
            }
            .help(model.coach.isOn ? "Turn off the photo coach (C)" : "Photo coach: tips on light, angle and framing, and pose ideas (C)")
        }

        ToolbarItem(placement: .primaryAction) {
            Toggle(isOn: Binding(get: { model.isBrowsing }, set: { _ in model.toggleGrid() })) {
                Label("All Shots", systemImage: "square.grid.3x3")
            }
            .help(model.isBrowsing ? "Back to the camera (G)" : "See all your shots (G)")
            .disabled(model.isBusy)
        }

        ToolbarItem(placement: .primaryAction) {
            Button {
                showingSync.toggle()
            } label: {
                Label("Photos", systemImage: syncSymbol)
            }
            .help(syncHelp)
            .popover(isPresented: $showingSync, arrowEdge: .bottom) {
                SyncPanel()
                    .environment(model)
            }
        }
    }

    private var syncSymbol: String {
        model.library.storage == .photos ? "photo.badge.checkmark" : "photo.badge.exclamationmark"
    }

    private var syncHelp: String {
        model.library.storage == .photos ? "Shots are kept in Photos" : "Shots are kept in Pictures › Booth"
    }
}

/// What sits behind the glass: a dark warm gradient, then the camera feed or the shot being viewed, blurred.
struct Backdrop: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ZStack {
            MeshGradient(
                width: 3,
                height: 3,
                points: [
                    [0, 0], [0.5, 0], [1, 0],
                    [0, 0.5], [0.55, 0.45], [1, 0.5],
                    [0, 1], [0.5, 1], [1, 1],
                ],
                colors: [
                    Color(red: 0.16, green: 0.05, blue: 0.10), Color(red: 0.34, green: 0.08, blue: 0.14), Color(red: 0.10, green: 0.05, blue: 0.16),
                    Color(red: 0.24, green: 0.06, blue: 0.20), Color(red: 0.52, green: 0.14, blue: 0.24), Color(red: 0.14, green: 0.08, blue: 0.26),
                    Color(red: 0.06, green: 0.04, blue: 0.10), Color(red: 0.22, green: 0.07, blue: 0.14), Color(red: 0.07, green: 0.04, blue: 0.10),
                ]
            )

            FrameSurface(hub: model.camera.engine.hub, role: .backdrop, isActive: model.isLive)
                .opacity(model.camera.hasFrames && model.isLive ? 1 : 0)

            if let item = model.selectedItem {
                ShotBackdrop(item: item)
                    .id(item.id)
                    .transition(.opacity)
            }

            // Keeps the controls readable whatever the picture is doing. Behind the grid it is darker still,
            // so the shots stand out.
            Color.black.opacity(model.isBrowsing ? 0.55 : 0.32)
        }
        .animation(.smooth(duration: 0.5), value: model.camera.hasFrames)
        .animation(.smooth(duration: 0.4), value: model.selectedID)
        .animation(.smooth(duration: 0.4), value: model.showsGrid)
    }
}

/// The shot being viewed, blown up and blurred to fill the window.
private struct ShotBackdrop: View {
    @Environment(AppModel.self) private var model
    let item: LibraryItem
    @State private var image: NSImage?

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .blur(radius: 60, opaque: true)
                        .saturation(1.4)
                        .clipped()
                }
            }
        }
        .task(id: item.cacheKey) {
            image = await model.library.thumbnail(for: item, size: Metrics.thumbnailPixels)
        }
    }
}
