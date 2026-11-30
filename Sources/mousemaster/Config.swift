import Foundation

/// Tunables. Loaded from ~/.config/mousemaster/config.json (all keys optional).
struct Config: Codable {
    /// Radial dead zone as a fraction of full deflection (0–1). Anything inside is ignored,
    /// and speed ramps from zero at its edge, so there is no jump when crossing it.
    var threshold: Double = 0.06
    /// Low-end ("fine") term: fineSpeed·mᶠⁱⁿᵉᶜᵘʳᵛᵉ, m = deflection past threshold (0–1).
    var fineSpeed: Double = 2000
    var fineCurve: Double = 2.2
    /// Top speed in points/s, reached at `saturation` deflection and held beyond it.
    var maxSpeed: Double = 8000
    var saturation: Double = 0.75
    /// Steepness of the boost that fills the gap from the fine term up to maxSpeed.
    /// Higher keeps low deflections closer to the pure fine term.
    var boostCurve: Double = 5
    /// Scroll speed as a fraction of cursor speed (same threshold and curve), in pixels/s.
    var scrollScale: Double = 0.4
    /// Flip scroll direction. Default (true) matches macOS natural scrolling: stick forward pushes content up.
    var scrollInvertY: Bool = true
    var scrollInvertX: Bool = true
    /// Motion update rate in Hz.
    var rate: Double = 1000
    var invertX: Bool = false
    var invertY: Bool = false

    /// HID button numbers (usage page 9) on the AVA Base with the F/A-18C Hornet grip.
    /// Other grips may report different numbers.
    var buttonLightTrigger: Int = 1
    var buttonDeepTrigger: Int = 6
    var buttonMissile: Int = 2
    var buttonScrollLayer: Int = 4  // hold: stick scrolls instead of moving the cursor
    var buttonPlayPause: Int = 5    // media play/pause
    var buttonBack: Int = 13     // → mouse 4
    var buttonForward: Int = 11  // → mouse 5
    var buttonArrowUp: Int = 7
    var buttonArrowRight: Int = 8
    var buttonArrowDown: Int = 9
    var buttonArrowLeft: Int = 10
    var buttonMiddle: Int = 14     // second 4-way pressed in → middle click
    var buttonNudgeUp: Int = 15
    var buttonNudgeRight: Int = 16
    var buttonNudgeDown: Int = 17
    var buttonNudgeLeft: Int = 18

    /// 4-way key: points moved per nudge; holding repeats after a delay.
    var nudgeStep: Double = 5
    var nudgeRepeatDelay: Double = 0.3
    var nudgeRepeatRate: Double = 30

    static let path = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".config/mousemaster/config.json")

    static func load() -> Config {
        guard let data = try? Data(contentsOf: path) else { return Config() }
        do {
            // Merge file over defaults so partial files work.
            let defaults = try JSONSerialization.jsonObject(with: JSONEncoder().encode(Config())) as! [String: Any]
            let user = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
            let merged = defaults.merging(user) { _, new in new }
            return try JSONDecoder().decode(Config.self, from: JSONSerialization.data(withJSONObject: merged))
        } catch {
            log("config: \(path.path) is invalid (\(error)); using defaults")
            return Config()
        }
    }
}

func log(_ s: String) {
    let ts = ISO8601DateFormatter().string(from: Date())
    FileHandle.standardError.write("\(ts) \(s)\n".data(using: .utf8)!)
}
