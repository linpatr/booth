import AppKit

/// The sounds Booth makes: a tick for each second of the countdown, the shutter, and the start and end of a recording.
@MainActor
final class SoundPlayer {
    enum Sound: CaseIterable {
        case tick
        case shutter
        case beginRecording
        case endRecording

        fileprivate var path: String {
            let system = "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/"
            switch self {
            case .tick: return "/System/Library/Sounds/Tink.aiff"
            case .shutter: return system + "Shutter.aif"
            case .beginRecording: return system + "begin_record.caf"
            case .endRecording: return system + "end_record.caf"
            }
        }
    }

    var isEnabled = true
    private var sounds: [Sound: NSSound] = [:]

    init() {
        for sound in Sound.allCases {
            sounds[sound] = NSSound(contentsOfFile: sound.path, byReference: true)
        }
    }

    func play(_ sound: Sound) {
        guard isEnabled, let player = sounds[sound] else { return }
        if player.isPlaying { player.stop() }
        player.play()
    }
}

/// Lights the whole display white for a moment, the way a flash would, so a face in a dark room is lit.
@MainActor
final class ScreenFlash {
    private var window: NSWindow?

    /// Turns the display white and waits for the camera's exposure to settle on the new light.
    func fire(on screen: NSScreen?) async {
        guard let screen = screen ?? NSScreen.main else { return }
        let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.level = .screenSaver
        window.backgroundColor = .white
        window.isOpaque = false
        window.ignoresMouseEvents = true
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        window.alphaValue = 0
        window.orderFrontRegardless()
        self.window = window
        await NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.06
            window.animator().alphaValue = 1
        }
        try? await Task.sleep(for: .milliseconds(180))
    }

    /// Fades the white away.
    func release() {
        guard let window else { return }
        self.window = nil
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.4
            window.animator().alphaValue = 0
        }, completionHandler: {
            window.orderOut(nil)
        })
    }
}
