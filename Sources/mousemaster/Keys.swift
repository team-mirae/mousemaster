import CoreGraphics

/// Keyboard keys posted as if typed. No auto-repeat: one keystroke per press.
enum Keys {
    static let left: CGKeyCode = 123, right: CGKeyCode = 124, down: CGKeyCode = 125, up: CGKeyCode = 126

    static func arrow(_ code: CGKeyCode, down: Bool) {
        guard let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down) else { return }
        // Keep modifiers held on the real keyboard (Shift-select, ⌘-jump, …); arrows carry fn + numpad flags.
        let held = CGEventSource.flagsState(.combinedSessionState)
            .intersection([.maskShift, .maskControl, .maskAlternate, .maskCommand])
        e.flags = held.union([.maskNumericPad, .maskSecondaryFn])
        e.post(tap: .cghidEventTap)
    }
}
