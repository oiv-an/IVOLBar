import AppKit

/// "Move to Applications" on launch from Downloads / a disk image (same as VideoLog).
/// macOS 27 menu bar hiding, the LaunchAgent and the updater all need the app in /Applications.
enum AppMover {
    /// true = relaunching from the new place, the caller must stop.
    @MainActor
    static func moveIfNeeded() -> Bool {
        let bundle = Bundle.main.bundleURL.resolvingSymlinksInPath()
        guard bundle.pathExtension == "app" else { return false }
        let path = bundle.path
        if path.hasPrefix("/Applications/") || path.hasPrefix(NSHomeDirectory() + "/Applications/") { return false }
        // Local development builds (build/…) are started on purpose; don't nag.
        if path.contains("/build/") { return false }
        let a = NSAlert()
        a.messageText = "Переместить IVOL Bar в «Программы»?"
        a.informativeText = "Сейчас приложение запущено не из папки «Программы». Так не будут работать автозапуск и обновления."
        a.addButton(withTitle: "Переместить")
        a.addButton(withTitle: "Не сейчас")
        NSApp.activate(ignoringOtherApps: true)
        guard a.runModal() == .alertFirstButtonReturn else { return false }

        let fm = FileManager.default
        let dest = URL(fileURLWithPath: "/Applications").appendingPathComponent(bundle.lastPathComponent)
        do {
            if fm.fileExists(atPath: dest.path) { try fm.trashItem(at: dest, resultingItemURL: nil) }
            try fm.copyItem(at: bundle, to: dest)
        } catch {
            let e = NSAlert()
            e.messageText = "Не удалось переместить"
            e.informativeText = error.localizedDescription + "\n\nПеретащите IVOL Bar в «Программы» вручную."
            e.runModal()
            return false
        }
        Autostart.run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", dest.path])
        let cmd = "sleep 1; /usr/bin/open \(q(dest.path))"
        Autostart.run("/bin/sh", ["-c", "nohup /bin/sh -c \(q(cmd)) >/dev/null 2>&1 &"])
        if path.hasPrefix("/Volumes/") {
            let vol = "/Volumes/" + (path.dropFirst("/Volumes/".count).split(separator: "/").first ?? "")
            Autostart.run("/bin/sh", ["-c", "nohup /bin/sh -c \(q("sleep 3; /usr/bin/hdiutil detach \(q(vol)) -quiet")) >/dev/null 2>&1 &"])
        }
        return true
    }

    private static func q(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
}
