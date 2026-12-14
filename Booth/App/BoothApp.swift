import SwiftUI

@main
struct BoothApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel()

    var body: some Scene {
        Window("Booth", id: "main") {
            RootView()
                .environment(model)
                .frame(minWidth: 760, minHeight: 580)
                .preferredColorScheme(.dark)
                .task { await model.start() }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    Task { await model.becameActive() }
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    model.shutDown()
                }
        }
        .defaultSize(width: 1040, height: 800)
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands { BoothCommands(model: model) }

        Settings {
            SettingsView()
                .environment(model)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// Keeps a quit from stalling.
    ///
    /// Dragging a shot out of the strip leaves a promise of its file on the drag pasteboard. When the app quits,
    /// AppKit asks for every promised file and waits for it. For a shot kept in Photos that wait ran for minutes,
    /// with the app still open. Nothing can be dropped after a quit, so the promise is dropped before AppKit asks.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let drag = NSPasteboard(name: .drag)
        if drag.types?.contains(where: { $0.rawValue == "com.apple.pasteboard.promised-file-content-type" }) == true {
            drag.clearContents()
        }
        // A backstop for any other wait on the way out, such as a promised copy made from the share sheet.
        DispatchQueue.global().asyncAfter(deadline: .now() + 3) { _exit(0) }
        return .terminateNow
    }
}

/// The menu bar: everything the window can do, with keys for the things done often.
struct BoothCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) {}

        CommandMenu("Capture") {
            Button(shutterTitle) { model.shutter() }
                .keyboardShortcut(.return, modifiers: [])
            // The key shown here is for reading only. The window catches Escape itself (see KeyCatcher).
            Button("Back") { model.escape() }
                .keyboardShortcut(.escape, modifiers: [])

            Divider()

            // 1, 2 and 3. The window catches these keys itself when it is in front (see KeyCatcher).
            ForEach(AppModel.Mode.allCases) { mode in
                Toggle(mode.title, isOn: Binding(get: { model.mode == mode }, set: { if $0 { model.switchMode(to: mode) } }))
                    .keyboardShortcut(KeyEquivalent(mode.key), modifiers: [])
            }

            Divider()

            Picker("Timer", selection: Binding(get: { model.timerSeconds }, set: { model.timerSeconds = $0 })) {
                ForEach(AppModel.timerChoices, id: \.self) { seconds in
                    Text(seconds == 0 ? "Off" : "\(seconds) Seconds").tag(seconds)
                }
            }

            // For Photo mode: how many photos one press takes.
            Picker("Burst", selection: Binding(get: { model.burstCount }, set: { model.burstCount = $0 })) {
                ForEach(Burst.choices, id: \.self) { count in
                    Text(Burst.title(count)).tag(count)
                }
            }
            .disabled(model.isBusy)

            Picker("Strip Layout", selection: Binding(get: { model.stripLayout }, set: { model.stripLayout = $0 })) {
                ForEach(StripLayout.allCases) { layout in
                    Text("\(layout.name)   \(layout.dimensions)").tag(layout)
                }
            }

            // The shape the camera already has is listed once, as the whole picture.
            Picker("Aspect Ratio", selection: Binding(get: { model.camera.ratioInForce }, set: { model.setShotRatio($0) })) {
                ForEach(model.camera.ratioChoices) { ratio in
                    Text(ratio.menuTitle(for: model.camera.sourceSize)).tag(ratio)
                }
            }
            .disabled(model.isBusy)

            Toggle("Screen Flash", isOn: Binding(get: { model.flashEnabled }, set: { model.flashEnabled = $0 }))
                .keyboardShortcut("f", modifiers: [.command, .shift])
        }

        CommandMenu("Camera") {
            Picker("Camera", selection: Binding(get: { model.camera.choice }, set: { model.camera.choice = $0 })) {
                Text("Automatic").tag(CameraChoice.automatic)
                ForEach(model.camera.cameras) { camera in
                    Text(camera.name).tag(CameraChoice.device(camera.id))
                }
            }
            .pickerStyle(.inline)

            Toggle("Mirror", isOn: Binding(get: { model.camera.isMirrored }, set: { model.camera.isMirrored = $0 }))
            Toggle("Show Sizes", isOn: Binding(get: { model.showsSizes }, set: { model.showsSizes = $0 }))
                .keyboardShortcut("m", modifiers: [.command, .shift])

            // What quitting and reopening does to the camera. An iPhone that was turned upright can keep its
            // closer picture after it is turned back, and this brings the wide one back.
            Button("Restart Camera") { model.resetCamera() }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(model.isBusy || model.isDemo)

            Divider()

            // =, - and 0. The window catches these keys itself when it is in front (see KeyCatcher).
            Button("Zoom In") { model.zoomStep(1) }
                .keyboardShortcut("=", modifiers: [])
                .disabled(!model.canZoom || model.zoomTarget >= model.camera.zoomScale.range.upperBound)
            Button("Zoom Out") { model.zoomStep(-1) }
                .keyboardShortcut("-", modifiers: [])
                .disabled(!model.canZoom || model.zoomTarget <= model.camera.zoomScale.range.lowerBound)
            Button("Reset Zoom") { model.zoom(to: 1) }
                .keyboardShortcut("0", modifiers: [])
                .disabled(!model.canZoom || model.zoomTarget == 1)

            Divider()

            Button("Video Effects…") { model.camera.showSystemEffectsPanel() }

            Divider()

            // C and P. The window catches these keys itself when it is in front (see KeyCatcher).
            Toggle("Photo Coach", isOn: Binding(get: { model.coach.isOn }, set: { model.coach.isOn = $0 }))
                .keyboardShortcut("c", modifiers: [])
            Button("Pose Idea") { model.coach.nextPose() }
                .keyboardShortcut("p", modifiers: [])
                .disabled(!model.coach.isOn)

            Divider()

            Button(model.shelf == .effects ? "Hide Effects" : "Show Effects") {
                withAnimation(.smooth(duration: 0.35)) {
                    model.shelf = model.shelf == .effects ? .filmstrip : .effects
                }
            }
            .keyboardShortcut("e", modifiers: .command)
        }

        CommandMenu("Shots") {
            // G. The window catches this key itself when it is in front (see KeyCatcher).
            Toggle("All Shots", isOn: Binding(get: { model.isBrowsing }, set: { _ in model.toggleGrid() }))
                .keyboardShortcut("g", modifiers: [])
                .disabled(model.isBusy)
            // From the camera, this opens the grid showing only favorites.
            Toggle("Favorites Only", isOn: Binding(get: { model.gridShowsFavoritesOnly }, set: { _ in model.toggleFavoritesOnly() }))
                .disabled(model.isBusy || !model.library.supportsFavorites)
            Button("Larger Shots") { model.zoomGrid(by: 1.25) }
                .keyboardShortcut("+", modifiers: .command)
                .disabled(!model.isBrowsing)
            Button("Smaller Shots") { model.zoomGrid(by: 0.8) }
                .keyboardShortcut("-", modifiers: .command)
                .disabled(!model.isBrowsing)

            Divider()

            // The filmstrip has the newest shot on the left. The grid has it at the bottom right, so there the
            // two arrows trade names. In the grid they move the ring, and so do the up and down arrows.
            Button(model.isBrowsing ? "Older Shot" : "Newer Shot") { model.step(-1) }
                .keyboardShortcut(.leftArrow, modifiers: [])
            Button(model.isBrowsing ? "Newer Shot" : "Older Shot") { model.step(1) }
                .keyboardShortcut(.rightArrow, modifiers: [])

            Divider()

            // These act on the shot being looked at, or on the one marked in the grid. With neither, they do nothing.
            // F. The window catches this key itself when it is in front (see KeyCatcher).
            Button(model.targetItem?.isFavorite == true ? "Remove from Favorites" : "Favorite") {
                model.favoriteKey()
            }
            .keyboardShortcut("f", modifiers: [])

            Button("Copy") {
                if let item = model.targetItem { model.copy(item) }
            }
            .keyboardShortcut("c", modifiers: .command)

            Button("Show in Photos or Finder") {
                if let item = model.targetItem { model.reveal(item) }
            }
            .keyboardShortcut("r", modifiers: .command)

            // Photos asks before it deletes; a file goes straight to the Trash.
            Button(model.library.storage == .photos ? "Delete…" : "Move to Trash") {
                if let item = model.targetItem { model.delete(item) }
            }
            .keyboardShortcut(.delete, modifiers: [])

            Divider()

            Button("Open Booth Album in Photos") {
                PhotosBridge.openAlbum(identifier: model.library.albumIdentifier)
            }
        }
    }

    private var shutterTitle: String {
        if !model.isLive { return "Back to Camera" }
        switch model.phase {
        case .recording: return "Stop Recording"
        case .countdown: return "Cancel Countdown"
        default:
            switch model.mode {
            case .photo: return model.takesBurst ? "Take \(model.burstCount) Photos" : "Take Photo"
            case .strip: return "Take Four Shots"
            case .video: return "Record Video"
            }
        }
    }
}
