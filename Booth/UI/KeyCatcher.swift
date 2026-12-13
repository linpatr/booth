import AppKit
import SwiftUI

/// Catches keys pressed in the window it sits in, before the window or the menu bar see them.
///
/// Escape needs this. AppKit turns Escape into a cancel request and offers it to the views in the key window.
/// It does not ask the menu bar, so a menu command with Escape as its key never fires.
struct KeyCatcher: NSViewRepresentable {
    /// Called with each key pressed with no modifier held. Return true to use the key up.
    var onKey: (KeyPress) -> Bool

    func makeNSView(context: Context) -> CatcherView {
        let view = CatcherView()
        view.onKey = onKey
        return view
    }

    func updateNSView(_ view: CatcherView, context: Context) {
        view.onKey = onKey
    }

    static func dismantleNSView(_ view: CatcherView, coordinator: ()) {
        view.stopWatching()
    }

    final class CatcherView: NSView {
        var onKey: ((KeyPress) -> Bool)?
        private var monitor: Any?
        /// The key that was last used up, so that holding it down does not leak repeats to the system.
        private var usedKey: UInt16?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopWatching()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self else { return event }
                let used = self.uses(event)
                if event.keyCode == KeyCode.escape {
                    // Only Escape is logged, never what is typed.
                    let mine = event.window === self.window
                    let key = self.window?.isKeyWindow ?? false
                    Log.keys.notice("escape: for this window \(mine), event has a window \(event.window != nil), window is key \(key), used \(used)")
                }
                return used ? nil : event
            }
        }

        func stopWatching() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        private func uses(_ event: NSEvent) -> Bool {
            // Only keys meant for this window: a popover, a sheet or the Settings window keeps its own keys.
            guard let window, event.window === window, window.attachedSheet == nil else { return false }
            // Typing in a text field is left alone.
            if window.firstResponder is NSText { return false }
            let held = event.modifierFlags.intersection([.command, .option, .control, .shift])
            guard held.isEmpty else { return false }
            let press = KeyPress(code: event.keyCode, characters: event.charactersIgnoringModifiers ?? "")
            if event.isARepeat {
                guard event.keyCode == usedKey else { return false }
                // A held arrow key keeps moving. Any other held key is used up without acting again.
                if KeyCode.repeating.contains(event.keyCode) { _ = onKey?(press) }
                return true
            }
            let used = onKey?(press) ?? false
            usedKey = used ? event.keyCode : nil
            return used
        }
    }
}

/// One key press: where the key sits on the keyboard, and what it types.
struct KeyPress {
    let code: UInt16
    let characters: String
}

enum KeyCode {
    static let escape: UInt16 = 53
    static let space: UInt16 = 49
    static let downArrow: UInt16 = 125
    static let upArrow: UInt16 = 126
    /// Keys that act again and again while held down.
    static let repeating: Set<UInt16> = [downArrow, upArrow]
}
