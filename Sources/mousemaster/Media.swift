import AppKit

/// System media keys (the same events the F7–F9 / play-pause keys send).
enum Media {
    static let playPause: Int32 = 16  // NX_KEYTYPE_PLAY

    static func key(_ code: Int32, down: Bool) {
        let flags = NSEvent.ModifierFlags(rawValue: down ? 0xA00 : 0xB00)
        let data1 = Int((code << 16) | ((down ? 0xA : 0xB) << 8))
        guard let ev = NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: flags,
                                          timestamp: 0, windowNumber: 0, context: nil,
                                          subtype: 8, data1: data1, data2: -1) else { return }
        ev.cgEvent?.post(tap: .cghidEventTap)
    }
}
