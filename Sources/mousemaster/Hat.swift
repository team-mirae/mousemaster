/// The 8-way hat on the AVA Base, treated as its own digital stick.
/// HID usage 0x39: 0 = up, clockwise to 7 = up-left; 15 (out of range) = centered.
/// Currently unmapped: `onPress`/`onRelease` fire per direction, ready to bind later.
final class Hat {
    enum Direction: Int, CaseIterable, CustomStringConvertible {
        case up, upRight, right, downRight, down, downLeft, left, upLeft
        var description: String {
            ["up", "upRight", "right", "downRight", "down", "downLeft", "left", "upLeft"][rawValue]
        }
        /// Cardinal components, e.g. upRight → [up, right].
        var components: [Direction] {
            switch self {
            case .upRight: [.up, .right]
            case .downRight: [.down, .right]
            case .downLeft: [.down, .left]
            case .upLeft: [.up, .left]
            default: [self]
            }
        }
    }

    private(set) var current: Direction?
    var onPress: ((Direction) -> Void)?
    var onRelease: ((Direction) -> Void)?

    func set(_ raw: Int?) {
        let next = raw.flatMap(Direction.init(rawValue:))
        guard next != current else { return }
        if let old = current { onRelease?(old) }
        current = next
        if let new = next { onPress?(new) }
    }
}
