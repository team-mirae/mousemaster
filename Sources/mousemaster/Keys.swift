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

    /// Hat position → arrows held (diagonals hold two). Sends only the changes.
    private static var hatHeld: Set<CGKeyCode> = []
    static func hat(_ position: Int?) {
        let map: [[CGKeyCode]] = [[up], [up, right], [right], [down, right], [down], [down, left], [left], [up, left]]
        let want = Set(position.map { map[$0] } ?? [])
        for k in hatHeld.subtracting(want) { arrow(k, down: false) }
        for k in want.subtracting(hatHeld) { arrow(k, down: true) }
        hatHeld = want
    }
}
