import AppKit
import ApplicationServices

let usage = """
mousemaster — AVA Base as a pointing stick

  mousemaster            run the driver (foreground)
  mousemaster -v         run, logging every HID value
  mousemaster install    install binary + LaunchAgent (starts at login)
  mousemaster uninstall  remove the LaunchAgent and binary
  mousemaster config     print the effective config

Config: \(Config.path.path)
"""

var signalSources: [DispatchSourceSignal] = []
let args = Array(CommandLine.arguments.dropFirst())
switch args.first {
case "install": Installer.install(); exit(0)
case "uninstall": Installer.uninstall(); exit(0)
case "config":
    let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
    print(String(data: try! enc.encode(Config.load()), encoding: .utf8)!)
    exit(0)
case "-h", "--help", "help": print(usage); exit(0)
case nil, "-v", "run": break
default: print(usage); exit(64)
}

// Posting synthetic mouse events needs Accessibility permission.
let trusted = CGPreflightPostEventAccess() || CGRequestPostEventAccess()
if !trusted {
    log("Accessibility permission missing: allow \"mousemaster\" in System Settings › Privacy & Security (Accessibility / Device Control)")
    // Once granted, exit so launchd (KeepAlive) restarts us with the permission in effect.
    Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
        if CGPreflightPostEventAccess() { log("Accessibility granted; restarting"); exit(0) }
    }
}

let config = Config.load()
log("threshold=\(config.threshold) fine=\(config.fineSpeed)^\(config.fineCurve) max=\(config.maxSpeed)@\(config.saturation) boost^\(config.boostCurve)")
let pointer = Pointer(config: config)
let stick = Stick()
stick.verbose = args.contains("-v")

// Apps can take the stick over via the override protocol (Override.swift). While an
// override is active the stick only streams to that app; nothing is mapped to mouse or keys.
let overrides = OverrideServer()
var axes = (x: 0.0, y: 0.0)
overrides.onActiveChange = { active in
    if active {
        // Let go of anything the stick is holding so nothing stays stuck down.
        pointer.releaseAll()
        for key in [Keys.up, Keys.right, Keys.down, Keys.left] { Keys.arrow(key, down: false) }
    } else {
        pointer.setDeflection(axes.x, axes.y)
    }
}
overrides.start()

stick.onAxes = { x, y in
    axes = (x, y)
    overrides.setAxes(x, y)
    if !overrides.isActive { pointer.setDeflection(x, y) }
}
stick.onButton = { n, down in
    overrides.setButton(n, down)
    if overrides.isActive { return }
    switch n {
    case config.buttonLightTrigger: pointer.light(down)
    case config.buttonDeepTrigger: pointer.deep(down)
    case config.buttonMissile: pointer.missile(down)
    case config.buttonScrollLayer: pointer.setScrollLayer(down)
    case config.buttonPlayPause: Media.key(Media.playPause, down: down)
    case config.buttonArrowUp: Keys.arrow(Keys.up, down: down)
    case config.buttonArrowRight: Keys.arrow(Keys.right, down: down)
    case config.buttonArrowDown: Keys.arrow(Keys.down, down: down)
    case config.buttonArrowLeft: Keys.arrow(Keys.left, down: down)
    case config.buttonMiddle: pointer.other(2, down)
    case config.buttonBack: pointer.other(3, down)
    case config.buttonForward: pointer.other(4, down)
    case config.buttonNudgeUp: pointer.nudge(.up, down)
    case config.buttonNudgeRight: pointer.nudge(.right, down)
    case config.buttonNudgeDown: pointer.nudge(.down, down)
    case config.buttonNudgeLeft: pointer.nudge(.left, down)
    default: break
    }
}
let hat = Hat()  // unmapped for now; bind hat.onPress / hat.onRelease here later
if stick.verbose {
    hat.onPress = { log("hat press \($0)") }
    hat.onRelease = { log("hat release \($0)") }
}
stick.onHat = { value in
    overrides.setHat(value)
    hat.set(overrides.isActive ? nil : value)
}
stick.onConnect = { overrides.setConnected(true) }
stick.onDisconnect = { pointer.releaseAll(); hat.set(nil); overrides.setConnected(false) }
stick.start()

for sig in [SIGINT, SIGTERM] {
    signal(sig, SIG_IGN)
    let s = DispatchSource.makeSignalSource(signal: sig, queue: .main)
    s.setEventHandler { pointer.releaseAll(); overrides.stop(); exit(0) }
    s.resume()
    signalSources.append(s)
}

CFRunLoopRun()
