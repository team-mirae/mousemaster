import AppKit
import CoreGraphics

/// Turns stick deflection into pointing-stick-style cursor velocity and posts mouse events.
final class Pointer {
    private let cfg: Config
    private let source = CGEventSource(stateID: .hidSystemState)
    private var timer: DispatchSourceTimer?
    private var lastTick: UInt64 = 0
    private var vx = 0.0, vy = 0.0          // current velocity in points/s
    private var accX = 0.0, accY = 0.0      // sub-point remainder

    private var leftDown = false, rightDown = false
    private var clickState: Int64 = 0
    private var lastLeftDown = (time: 0.0, point: CGPoint.zero)

    init(config: Config) { self.cfg = config }

    // MARK: Motion

    func setDeflection(_ x: Double, _ y: Double) {
        let r = hypot(x, y)
        if r <= cfg.threshold {
            vx = 0; vy = 0
            stopTimer()
            return
        }
        let speed = Pointer.speed(r, cfg)
        vx = speed * x / r * (cfg.invertX ? -1 : 1)
        vy = speed * y / r * (cfg.invertY ? -1 : 1)
        startTimer()
    }

    /// Speed (points/s) for radial deflection r (0–1). Zero at the threshold edge, maxSpeed at saturation.
    static func speed(_ r: Double, _ c: Config) -> Double {
        guard r > c.threshold else { return 0 }
        let fine = { (r: Double) in c.fineSpeed * pow(min(1, (r - c.threshold) / (1 - c.threshold)), c.fineCurve) }
        let k = min(1, (r - c.threshold) / (c.saturation - c.threshold))
        let boost = max(0, c.maxSpeed - fine(c.saturation)) * pow(k, c.boostCurve)
        return min(c.maxSpeed, fine(r) + boost)
    }

    private func startTimer() {
        guard timer == nil else { return }
        lastTick = DispatchTime.now().uptimeNanoseconds
        accX = 0; accY = 0
        let t = DispatchSource.makeTimerSource(queue: .main)
        let interval = 1.0 / cfg.rate
        t.schedule(deadline: .now(), repeating: interval, leeway: .microseconds(500))
        t.setEventHandler { [weak self] in self?.tick() }
        t.resume()
        timer = t
    }

    private func stopTimer() {
        timer?.cancel()
        timer = nil
    }

    private func tick() {
        let now = DispatchTime.now().uptimeNanoseconds
        let dt = min(0.05, Double(now &- lastTick) / 1e9)
        lastTick = now
        let k = scrolling ? cfg.scrollScale : 1
        accX += vx * dt * k
        accY += vy * dt * k
        let dx = accX.rounded(.towardZero), dy = accY.rounded(.towardZero)
        guard dx != 0 || dy != 0 else { return }
        accX -= dx; accY -= dy
        if scrolling { scrollBy(dx, dy) } else { moveBy(dx, dy) }
    }

    // MARK: Scroll layer (momentary)

    private var scrolling = false

    func setScrollLayer(_ on: Bool) {
        guard on != scrolling else { return }
        scrolling = on
        accX = 0; accY = 0
    }

    /// dx/dy are stick-space pixels: +x right, +y toward the user.
    private func scrollBy(_ dx: Double, _ dy: Double) {
        // Wheel convention: wheel1 > 0 scrolls up, wheel2 > 0 scrolls left.
        let w1 = Int32(-dy * (cfg.scrollInvertY ? -1 : 1))
        let w2 = Int32(-dx * (cfg.scrollInvertX ? -1 : 1))
        guard w1 != 0 || w2 != 0,
              let e = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2,
                              wheel1: w1, wheel2: w2, wheel3: 0) else { return }
        e.post(tap: .cghidEventTap)
    }

    private func moveBy(_ dx: Double, _ dy: Double) {
        let cur = currentLocation()
        let target = clampToScreens(from: cur, to: CGPoint(x: cur.x + dx, y: cur.y + dy))
        let type: CGEventType = leftDown ? .leftMouseDragged : rightDown ? .rightMouseDragged : .mouseMoved
        let button: CGMouseButton = leftDown ? .left : rightDown ? .right : .left
        guard let e = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: target, mouseButton: button) else { return }
        e.setIntegerValueField(.mouseEventDeltaX, value: Int64(dx))
        e.setIntegerValueField(.mouseEventDeltaY, value: Int64(dy))
        if leftDown || rightDown { e.setIntegerValueField(.mouseEventClickState, value: clickState) }
        e.post(tap: .cghidEventTap)
    }

    // MARK: Nudge (4-way key)

    enum Direction { case up, right, down, left }
    private var nudgeHeld: Set<Direction> = []
    private var nudgeTimer: DispatchSourceTimer?

    func nudge(_ dir: Direction, _ down: Bool) {
        if down {
            nudgeHeld.insert(dir)
            nudgeStepOnce(only: dir)
            if nudgeTimer == nil {
                let t = DispatchSource.makeTimerSource(queue: .main)
                t.schedule(deadline: .now() + cfg.nudgeRepeatDelay, repeating: 1 / cfg.nudgeRepeatRate)
                t.setEventHandler { [weak self] in self?.nudgeStepOnce(only: nil) }
                t.resume()
                nudgeTimer = t
            }
        } else {
            nudgeHeld.remove(dir)
            if nudgeHeld.isEmpty { nudgeTimer?.cancel(); nudgeTimer = nil }
        }
    }

    private func nudgeStepOnce(only: Direction?) {
        let dirs = only.map { [$0] } ?? Array(nudgeHeld)
        var dx = 0.0, dy = 0.0
        for d in dirs {
            switch d {
            case .up: dy -= cfg.nudgeStep
            case .down: dy += cfg.nudgeStep
            case .left: dx -= cfg.nudgeStep
            case .right: dx += cfg.nudgeStep
            }
        }
        if dx != 0 || dy != 0 { moveBy(dx, dy) }
    }

    private func currentLocation() -> CGPoint {
        CGEvent(source: nil)?.location ?? .zero
    }

    /// Keep the cursor on some display; slide along edges instead of sticking.
    private func clampToScreens(from cur: CGPoint, to p: CGPoint) -> CGPoint {
        func onScreen(_ q: CGPoint) -> Bool {
            var count: UInt32 = 0
            CGGetDisplaysWithPoint(q, 0, nil, &count)
            return count > 0
        }
        if onScreen(p) { return p }
        // Clamp into the display the cursor is currently on.
        var id = CGDirectDisplayID()
        var count: UInt32 = 0
        CGGetDisplaysWithPoint(cur, 1, &id, &count)
        guard count > 0 else { return cur }
        let b = CGDisplayBounds(id)
        return CGPoint(x: min(max(p.x, b.minX), b.maxX - 1), y: min(max(p.y, b.minY), b.maxY - 1))
    }

    // MARK: Buttons

    /// Light trigger: plain left button.
    func light(_ down: Bool) {
        if down {
            leftPress()
        } else if leftDown {
            post(.leftMouseUp, .left)
            leftDown = false
        }
    }

    /// Deep trigger: turns the press in progress into a double click.
    func deep(_ down: Bool) {
        if down {
            if leftDown {
                post(.leftMouseUp, .left)  // finish click 1 (light stage)
                leftDown = false
            } else {
                leftPress()                 // deep without light (shouldn't happen physically)
                post(.leftMouseUp, .left)
                leftDown = false
            }
            leftPress(forceFollowUp: true)  // click 2, held while the trigger stays deep
        } else if leftDown {
            post(.leftMouseUp, .left)
            leftDown = false
        }
    }

    /// Missile button: right button.
    func missile(_ down: Bool) {
        guard down != rightDown else { return }
        rightDown = down
        post(down ? .rightMouseDown : .rightMouseUp, .right, clickState: 1)
    }

    /// Extra buttons: CG button number 2 = middle, 3 = mouse 4 (back), 4 = mouse 5 (forward).
    private var otherDown: Set<Int64> = []
    func other(_ number: Int64, _ down: Bool) {
        guard down != otherDown.contains(number) else { return }
        if down { otherDown.insert(number) } else { otherDown.remove(number) }
        guard let e = CGEvent(mouseEventSource: source, mouseType: down ? .otherMouseDown : .otherMouseUp,
                              mouseCursorPosition: currentLocation(), mouseButton: .center) else { return }
        e.setIntegerValueField(.mouseEventButtonNumber, value: number)
        e.setIntegerValueField(.mouseEventClickState, value: 1)
        e.post(tap: .cghidEventTap)
    }

    func releaseAll() {
        for n in otherDown { other(n, false) }
        if leftDown { post(.leftMouseUp, .left); leftDown = false }
        if rightDown { post(.rightMouseUp, .right, clickState: 1); rightDown = false }
        vx = 0; vy = 0
        stopTimer()
        nudgeHeld.removeAll(); nudgeTimer?.cancel(); nudgeTimer = nil
    }

    private func leftPress(forceFollowUp: Bool = false) {
        guard !leftDown else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let p = currentLocation()
        let near = abs(p.x - lastLeftDown.point.x) <= 4 && abs(p.y - lastLeftDown.point.y) <= 4
        if forceFollowUp || (now - lastLeftDown.time <= NSEvent.doubleClickInterval && near) {
            clickState += 1
        } else {
            clickState = 1
        }
        lastLeftDown = (now, p)
        leftDown = true
        post(.leftMouseDown, .left)
    }

    private func post(_ type: CGEventType, _ button: CGMouseButton, clickState cs: Int64? = nil) {
        guard let e = CGEvent(mouseEventSource: source, mouseType: type,
                              mouseCursorPosition: currentLocation(), mouseButton: button) else { return }
        e.setIntegerValueField(.mouseEventClickState, value: cs ?? clickState)
        e.post(tap: .cghidEventTap)
    }
}
