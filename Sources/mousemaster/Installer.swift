import Foundation

/// Installs mousemaster as a background app bundle (no Dock icon) started by a LaunchAgent.
/// A bundle with a stable identifier, signed with the user's Apple Development identity when
/// available, keeps its privacy permission across rebuilds.
enum Installer {
    static let label = "com.themrsung.mousemaster"
    static let home = FileManager.default.homeDirectoryForCurrentUser
    static let app = home.appendingPathComponent("Applications/mousemaster.app")
    static let executable = app.appendingPathComponent("Contents/MacOS/mousemaster")
    static let plist = home.appendingPathComponent("Library/LaunchAgents/\(label).plist")
    static let logFile = home.appendingPathComponent("Library/Logs/mousemaster.log")
    static let legacyBinary = home.appendingPathComponent(".local/bin/mousemaster")

    static func install() {
        let fm = FileManager.default
        let me = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        let uid = getuid()
        sh("/bin/launchctl", "bootout", "gui/\(uid)/\(label)")
        do {
            let staging = fm.temporaryDirectory.appendingPathComponent("mousemaster-\(UUID().uuidString).app")
            let macos = staging.appendingPathComponent("Contents/MacOS")
            try fm.createDirectory(at: macos, withIntermediateDirectories: true)
            try fm.copyItem(at: me, to: macos.appendingPathComponent("mousemaster"))
            let info: [String: Any] = [
                "CFBundleIdentifier": label,
                "CFBundleName": "mousemaster",
                "CFBundleDisplayName": "mousemaster",
                "CFBundleExecutable": "mousemaster",
                "CFBundlePackageType": "APPL",
                "CFBundleShortVersionString": "0.1",
                "CFBundleVersion": "1",
                "LSUIElement": true,
                "LSMinimumSystemVersion": "14.0",
            ]
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
                .write(to: staging.appendingPathComponent("Contents/Info.plist"))

            let identity = signingIdentity()
            if sh("/usr/bin/codesign", "--force", "--sign", identity ?? "-", "--identifier", label, staging.path) != 0 {
                print("codesign failed"); exit(1)
            }

            try fm.createDirectory(at: app.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? fm.removeItem(at: app)
            try fm.moveItem(at: staging, to: app)
            try? fm.removeItem(at: legacyBinary)

            try fm.createDirectory(at: plist.deletingLastPathComponent(), withIntermediateDirectories: true)
            let agent: [String: Any] = [
                "Label": label,
                "ProgramArguments": [executable.path],
                "AssociatedBundleIdentifiers": [label],
                "RunAtLoad": true,
                "KeepAlive": true,
                "ProcessType": "Interactive",
                "StandardErrorPath": logFile.path,
                "StandardOutPath": logFile.path,
            ]
            try PropertyListSerialization.data(fromPropertyList: agent, format: .xml, options: 0).write(to: plist)
            print("installed \(app.path) (signed: \(identity ?? "ad-hoc"))")
        } catch {
            print("install failed: \(error)"); exit(1)
        }
        sh("/bin/launchctl", "bootstrap", "gui/\(uid)", plist.path)
        print("""
        LaunchAgent loaded; log at \(logFile.path)
        If the cursor doesn't move, allow "mousemaster" in System Settings › Privacy & Security
        (Accessibility / Device Control). It restarts itself once allowed.
        """)
    }

    static func uninstall() {
        sh("/bin/launchctl", "bootout", "gui/\(getuid())/\(label)")
        for url in [plist, app, legacyBinary] { try? FileManager.default.removeItem(at: url) }
        print("uninstalled")
    }

    /// First "Apple Development" (or "Developer ID Application") identity in the keychain, if any.
    static func signingIdentity() -> String? {
        let out = capture("/usr/bin/security", "find-identity", "-v", "-p", "codesigning")
        for prefix in ["Developer ID Application", "Apple Development"] {
            for line in out.split(separator: "\n") where line.contains("\"\(prefix)") {
                let parts = line.split(separator: " ", omittingEmptySubsequences: true)
                if parts.count > 1 { return String(parts[1]) }  // SHA-1 hash
            }
        }
        return nil
    }

    @discardableResult
    static func sh(_ args: String...) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: args[0])
        p.arguments = Array(args.dropFirst())
        p.standardError = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        try? p.run(); p.waitUntilExit()
        return p.terminationStatus
    }

    static func capture(_ args: String...) -> String {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: args[0])
        p.arguments = Array(args.dropFirst())
        p.standardOutput = pipe
        try? p.run(); p.waitUntilExit()
        return String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    }
}
