import Foundation

/// Always-on: user LaunchAgent (start at login + restart after crash, KeepAlive).
/// Same scheme as VideoLog (pro.ivol.videodiary).
enum Autostart {
    static let label = "pro.ivol.bar"
    static var plistURL: URL {
        URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }
    static var domain: String { "gui/\(getuid())" }

    static func plist(executable: String) -> String {
        let log = NSHomeDirectory() + "/Library/Logs/IVOLBar.stdout.log"
        return """
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
            <plist version="1.0">
            <dict>
                <key>Label</key><string>\(label)</string>
                <key>ProgramArguments</key>
                <array><string>\(executable)</string></array>
                <key>RunAtLoad</key><true/>
                <key>KeepAlive</key>
                <dict><key>SuccessfulExit</key><false/></dict>
                <key>ThrottleInterval</key><integer>10</integer>
                <key>LimitLoadToSessionType</key><string>Aqua</string>
                <key>ProcessType</key><string>Interactive</string>
                <key>StandardOutPath</key><string>\(log)</string>
                <key>StandardErrorPath</key><string>\(log)</string>
            </dict>
            </plist>

            """
    }

    static func installedProgram() -> String? {
        guard let d = NSDictionary(contentsOf: plistURL), let args = d["ProgramArguments"] as? [String] else { return nil }
        return args.first
    }

    static var isLoaded: Bool { run("/bin/launchctl", ["print", "\(domain)/\(label)"]) == 0 }

    /// Bring the agent in line with the setting. Never boots out the running job
    /// (that would kill this process): disabling only removes the plist.
    static func apply(enabled: Bool) {
        guard Bundle.main.bundleURL.pathExtension == "app", let exe = Bundle.main.executablePath else { return }
        let fm = FileManager.default
        if !enabled {
            if installedProgram() == exe { try? fm.removeItem(at: plistURL) }
            return
        }
        let want = plist(executable: exe)
        if (try? String(contentsOf: plistURL, encoding: .utf8)) != want {
            try? fm.createDirectory(at: plistURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? want.write(to: plistURL, atomically: true, encoding: .utf8)
        }
        if !isLoaded {
            // RunAtLoad starts a second copy; it sees us and exits 0 (single instance).
            _ = run("/bin/launchctl", ["bootstrap", domain, plistURL.path])
        }
    }

    @discardableResult
    static func run(_ tool: String, _ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
    }
}
