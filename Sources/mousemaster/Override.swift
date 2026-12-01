import AppKit
import Darwin

/// Stick override protocol ("mousemaster-stick", version 1).
///
/// An app that wants the raw stick (a flight sim, say) connects to the Unix socket at
/// `OverrideServer.socketPath` and exchanges newline-delimited JSON:
///
///   app → mousemaster  {"type":"hello","protocol":1,"app":"<name>","override":true,"whileFrontmost":true}
///   mousemaster → app  {"type":"welcome","protocol":1,"server":"mousemaster","version":"0.2"}
///   mousemaster → app  {"type":"state","seq":1,"connected":true,"active":true,
///                       "x":0.0,"y":0.0,"buttons":[1,4],"hat":null}
///   app → mousemaster  {"type":"claim"} / {"type":"release"}   (pause or resume the override)
///
/// While a client's override is active, mousemaster stops turning the stick into mouse and
/// key events and only streams state. With `whileFrontmost` (the default) the override only
/// applies while that app is frontmost, so switching away gives the cursor back. Closing the
/// connection ends the override.
///
/// State: `x`, `y` are −1…1 (+x right, +y toward the user, i.e. stick pulled back), `buttons`
/// lists the HID button numbers held, `hat` is 0 (up) clockwise to 7, or null when centred.
/// A state message is sent on every change and once right after the welcome.
final class OverrideServer {
    static let protocolVersion = 1
    static let socketPath = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/mousemaster/stick.sock").path

    /// Called when the override switches on or off.
    var onActiveChange: ((Bool) -> Void)?
    private(set) var isActive = false

    private var listenFD: Int32 = -1
    private var listenSource: DispatchSourceRead?
    private var clients: [ObjectIdentifier: Client] = [:]
    private var frontmostPID: pid_t = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0
    private var observer: NSObjectProtocol?

    // Latest stick state.
    private var x = 0.0, y = 0.0
    private var buttons = Set<Int>()
    private var hat: Int?
    private var connected = false
    private var seq: UInt64 = 0

    final class Client {
        let fd: Int32
        let pid: pid_t
        var source: DispatchSourceRead?
        var writeSource: DispatchSourceWrite?
        var inbox = Data()
        var outbox = Data()
        var helloed = false
        var app = "?"
        var wantsOverride = false
        var whileFrontmost = true
        init(fd: Int32, pid: pid_t) { self.fd = fd; self.pid = pid }
    }

    func start() {
        let dir = (Self.socketPath as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        unlink(Self.socketPath)

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { log("override: socket() failed: \(errno)"); return }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let path = Array(Self.socketPath.utf8CString)
        guard path.count <= MemoryLayout.size(ofValue: addr.sun_path) else {
            log("override: socket path too long"); close(fd); return
        }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            path.withUnsafeBytes { raw.copyMemory(from: $0) }
        }
        let size = socklen_t(MemoryLayout<sockaddr_un>.size)
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, size) }
        }
        guard bound == 0, listen(fd, 8) == 0 else {
            log("override: bind/listen failed: \(errno)"); close(fd); return
        }
        chmod(Self.socketPath, 0o600)
        setNonBlocking(fd)
        listenFD = fd

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        source.setEventHandler { [weak self] in self?.accept() }
        source.resume()
        listenSource = source

        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            self?.frontmostPID = app?.processIdentifier ?? 0
            self?.updateActive()
        }
        log("override: listening on \(Self.socketPath)")
    }

    func stop() {
        for client in clients.values { drop(client, reason: nil) }
        listenSource?.cancel()
        if listenFD >= 0 { close(listenFD); unlink(Self.socketPath) }
    }

    // MARK: Stick input (from main.swift)

    func setAxes(_ x: Double, _ y: Double) { self.x = x; self.y = y; broadcast() }
    func setButton(_ n: Int, _ down: Bool) {
        if down { buttons.insert(n) } else { buttons.remove(n) }
        broadcast()
    }
    func setHat(_ value: Int?) { hat = value; broadcast() }
    func setConnected(_ value: Bool) {
        connected = value
        if !value { x = 0; y = 0; buttons.removeAll(); hat = nil }
        broadcast()
    }

    // MARK: Connections

    private func accept() {
        while true {
            let fd = Darwin.accept(listenFD, nil, nil)
            guard fd >= 0 else { return }
            setNonBlocking(fd)
            var nosigpipe: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &nosigpipe, socklen_t(MemoryLayout<Int32>.size))
            var pid: pid_t = 0
            var len = socklen_t(MemoryLayout<pid_t>.size)
            getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &len)

            let client = Client(fd: fd, pid: pid)
            let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
            source.setEventHandler { [weak self, weak client] in
                guard let self, let client else { return }
                self.read(client)
            }
            source.resume()
            client.source = source
            clients[ObjectIdentifier(client)] = client
        }
    }

    private func read(_ client: Client) {
        var buffer = [UInt8](repeating: 0, count: 4096)
        let n = Darwin.read(client.fd, &buffer, buffer.count)
        if n <= 0 {
            if n < 0 && (errno == EAGAIN || errno == EINTR) { return }
            drop(client, reason: "closed")
            return
        }
        client.inbox.append(contentsOf: buffer[0..<n])
        if client.inbox.count > 65536 { drop(client, reason: "message too long"); return }
        while let newline = client.inbox.firstIndex(of: 0x0A) {
            let line = client.inbox[client.inbox.startIndex..<newline]
            client.inbox.removeSubrange(client.inbox.startIndex...newline)
            handle(line, from: client)
            if clients[ObjectIdentifier(client)] == nil { return }
        }
    }

    private func handle(_ line: Data, from client: Client) {
        guard let message = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let type = message["type"] as? String else {
            send(["type": "error", "message": "expected a JSON object with a \"type\""], to: client)
            return
        }
        switch type {
        case "hello":
            guard (message["protocol"] as? Int) == Self.protocolVersion else {
                send(["type": "error", "message": "unsupported protocol; this server speaks \(Self.protocolVersion)"],
                     to: client)
                drop(client, reason: "bad protocol")
                return
            }
            client.helloed = true
            client.app = message["app"] as? String ?? "?"
            client.wantsOverride = message["override"] as? Bool ?? true
            client.whileFrontmost = message["whileFrontmost"] as? Bool ?? true
            log("override: \(client.app) (pid \(client.pid)) connected, override=\(client.wantsOverride)")
            send(["type": "welcome", "protocol": Self.protocolVersion, "server": "mousemaster", "version": "0.2"],
                 to: client)
            // A change in override state broadcasts on its own; otherwise send the current state.
            if !updateActive() { send(stateMessage(), to: client) }
        case "claim" where client.helloed:
            client.wantsOverride = true
            updateActive()
        case "release" where client.helloed:
            client.wantsOverride = false
            updateActive()
        default:
            send(["type": "error", "message": "unknown or out-of-order message \"\(type)\""], to: client)
        }
    }

    private func drop(_ client: Client, reason: String?) {
        guard clients.removeValue(forKey: ObjectIdentifier(client)) != nil else { return }
        client.source?.cancel()
        client.writeSource?.cancel()
        close(client.fd)
        if let reason, client.helloed { log("override: \(client.app) disconnected (\(reason))") }
        updateActive()
    }

    // MARK: Override state

    private func overrides(_ client: Client) -> Bool {
        client.helloed && client.wantsOverride && (!client.whileFrontmost || client.pid == frontmostPID)
    }

    @discardableResult
    private func updateActive() -> Bool {
        let active = clients.values.contains(where: overrides)
        guard active != isActive else { return false }
        isActive = active
        log("override: \(active ? "on" : "off")")
        onActiveChange?(active)
        broadcast()
        return true
    }

    // MARK: Output

    private func stateMessage() -> [String: Any] {
        seq += 1
        return ["type": "state", "seq": seq, "connected": connected, "active": isActive,
                "x": (x * 1e5).rounded() / 1e5, "y": (y * 1e5).rounded() / 1e5,
                "buttons": buttons.sorted(), "hat": hat.map { $0 as Any } ?? NSNull()]
    }

    private func broadcast() {
        let targets = clients.values.filter(\.helloed)
        guard !targets.isEmpty else { return }
        let message = stateMessage()
        for client in targets { send(message, to: client) }
    }

    private func send(_ message: [String: Any], to client: Client) {
        guard var data = try? JSONSerialization.data(withJSONObject: message) else { return }
        data.append(0x0A)
        client.outbox.append(data)
        // A client that stops reading is dropped rather than buffering forever.
        if client.outbox.count > 1 << 20 { drop(client, reason: "not reading"); return }
        flush(client)
    }

    private func flush(_ client: Client) {
        while !client.outbox.isEmpty {
            let n = client.outbox.withUnsafeBytes { Darwin.write(client.fd, $0.baseAddress, $0.count) }
            if n > 0 {
                client.outbox.removeSubrange(0..<n)
            } else if n < 0 && errno == EAGAIN {
                if client.writeSource == nil {
                    let source = DispatchSource.makeWriteSource(fileDescriptor: client.fd, queue: .main)
                    source.setEventHandler { [weak self, weak client] in
                        guard let self, let client else { return }
                        self.flush(client)
                    }
                    source.resume()
                    client.writeSource = source
                }
                return
            } else {
                drop(client, reason: "write failed")
                return
            }
        }
        client.writeSource?.cancel()
        client.writeSource = nil
    }

    private func setNonBlocking(_ fd: Int32) {
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
    }
}
