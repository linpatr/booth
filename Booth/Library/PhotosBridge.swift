import AppKit

/// The few things Booth asks of other apps: showing a shot in Photos, and opening System Settings.
@MainActor
enum PhotosBridge {
    /// Brings Photos forward with the shot selected. Photos has no link for this, so it is asked by AppleScript,
    /// which macOS confirms with the user the first time.
    static func reveal(assetIdentifier: String) {
        run("""
        tell application "Photos"
            activate
            spotlight media item id "\(escaped(assetIdentifier))"
        end tell
        """)
    }

    /// Brings Photos forward showing the Booth album, or just brings it forward if there is no album yet.
    static func openAlbum(identifier: String?) {
        guard let identifier else {
            openPhotos()
            return
        }
        run("""
        tell application "Photos"
            activate
            spotlight album id "\(escaped(identifier))"
        end tell
        """)
    }

    static func openPhotos() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Photos") {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    static func openPrivacySettings(_ pane: PrivacyPane) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane.rawValue)") {
            NSWorkspace.shared.open(url)
        }
    }

    enum PrivacyPane: String {
        case camera = "Privacy_Camera"
        case microphone = "Privacy_Microphone"
        case photos = "Privacy_Photos"
    }

    private static func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }

    private static func run(_ source: String) {
        // Waiting for the user's answer to the automation question would freeze the window, so it runs outside the app.
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", source]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { finished in
            // If Photos would not take the request, at least bring it forward.
            if finished.terminationStatus != 0 {
                Task { @MainActor in openPhotos() }
            }
        }
        try? process.run()
    }
}
