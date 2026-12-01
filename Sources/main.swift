import AppKit
import ApplicationServices

struct AppRecord {
    let pid: pid_t
    let id: String
    let name: String
    let path: String
}
struct Scan {
    var hidden = Set<String>()
    var allowed = Set<String>()
    var lines: [String] = []
    // Kept apps running outside /Applications: macOS 27 hides them anyway.
    var outsideApplications: [String] = []
}

func axValue(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var result: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success else { return nil }
    return result
}
func frames(_ pid: pid_t) -> [CGRect]? {
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 0.6)
    guard let value = axValue(app, "AXExtrasMenuBar"), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
    let bar = value as! AXUIElement
    guard let children = axValue(bar, kAXChildrenAttribute) as? [AXUIElement] else { return nil }
    var result: [CGRect] = []
    for child in children {
        guard let p = axValue(child, kAXPositionAttribute), let s = axValue(child, kAXSizeAttribute),
              CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &point), AXValueGetValue(s as! AXValue, .cgSize, &size),
              size.width > 0, size.height > 0 else { return nil }
        result.append(CGRect(origin: point, size: size))
    }
    return result
}

final class Controller: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let defaults = UserDefaults.standard
    var divider: NSStatusItem!
    var arrow: NSStatusItem!
    var assertion: Any?
    var knownBundleIDs = Set<String>()
    var trackedOwners = Set<AppInstance>()
    var busy = false
    var generation = 0
    var autoHide = false
    var deadline = Date.distantFuture
    var retryAfter = Date.distantPast
    var timer: Timer?
    var menuOpen = false
    var lastError = ""
    var locationWarning = ""
    let logURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/IVOLBar.log")
    var observers: [NSObjectProtocol] = []
    var configuringGroup = false {
        didSet { defaults.set(configuringGroup, forKey: "configuringGroup") }
    }
    var displaySettlesAfter = Date.distantPast
    var recoveryPending = false
    var displaysSleeping = false
    var recoveryDeadline: TimeInterval = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        let duplicates = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "pro.ivol.bar")
        guard duplicates.count <= 1 else { NSApp.terminate(nil); return }
        if MainActor.assumeIsolated({ AppMover.moveIfNeeded() }) { exit(0) }
        defaults.register(defaults: ["autoHide": false, "delay": 5.0, "launchAtLogin": true])
        autoHide = defaults.bool(forKey: "autoHide")
        configuringGroup = defaults.bool(forKey: "configuringGroup")
        createStatusItems()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.tick() }
        installObservers()
        log("Запуск \(Bundle.main.bundlePath); AX=\(AXIsProcessTrusted()); native=\(IVVisibilityAvailable())")
        if !defaults.bool(forKey: "introduced") {
            defaults.set(true, forKey: "introduced")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.instructions() }
        }
        displaySettlesAfter = Date().addingTimeInterval(5)
        resetDeadline()
        Autostart.apply(enabled: defaults.bool(forKey: "launchAtLogin"))
        MainActor.assumeIsolated {
            let updater = Updater.shared
            updater.log = { [weak self] in self?.log($0) }
            updater.beforeExit = { [weak self] in
                if let a = self?.assertion { IVReleaseVisibility(a) }
            }
            updater.start()
        }
    }

    /// macOS 27 remembers a status item's place by its autosave name and ignores a written
    /// position for a name it already knows. A reset therefore has to use fresh names.
    var itemGeneration: Int { defaults.integer(forKey: "itemGeneration") }
    var arrowName: String { itemGeneration == 0 ? "IVOLBar.arrow" : "IVOLBar.arrow.\(itemGeneration)" }
    var dividerName: String { itemGeneration == 0 ? "IVOLBar.divider" : "IVOLBar.divider.\(itemGeneration)" }

    func createStatusItems() {
        arrow = NSStatusBar.system.statusItem(withLength: 26)
        arrow.autosaveName = arrowName
        divider = NSStatusBar.system.statusItem(withLength: 18)
        divider.autosaveName = dividerName
        divider.button?.title = "│"
        divider.button?.toolTip = zoneRule + " Перемещение с ⌘."
        arrow.button?.toolTip = "Скрыть или раскрыть выбранные значки. Правая кнопка — настройки."
        for item in [divider!, arrow!] {
            item.button?.target = self
            item.button?.action = #selector(clicked(_:))
            item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        updateArrow()
    }

    func installObservers() {
        let center = NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(forName: NSWorkspace.didLaunchApplicationNotification,
                                            object: nil, queue: .main) { [weak self] notification in
            guard let self, self.assertion != nil || self.busy,
                  let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.bundleURL?.pathExtension == "app", let id = app.bundleIdentifier,
                  let instance = AppInstance(app) else { return }
            let replacingOwner = self.trackedOwners.contains { $0.bundleID == id && $0 != instance }
            guard replacingOwner || !self.knownBundleIDs.contains(id) else { return }
            // Known helpers with no hosted icon must not repeatedly reveal the bar.
            self.log("Запуск экземпляра: \(id) pid=\(instance.pid); замена владельца=\(replacingOwner)")
            self.expand()
        })
        observers.append(center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification,
                                            object: nil, queue: .main) { [weak self] notification in
            guard let self, self.assertion != nil || self.busy,
                  let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  self.trackedOwners.contains(where: { $0.pid == app.processIdentifier && $0.bundleID == app.bundleIdentifier }) else { return }
            self.log("Владелец значка завершён: pid=\(app.processIdentifier); удаление старых привязок")
            self.expand()
        })
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.displaysSleeping = true
                self?.displayChanged()
            })
        }
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.displaysSleeping = false
                self?.displayChanged()
            })
        }
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                               object: nil, queue: .main) { [weak self] _ in self?.displayChanged() })
    }

    func log(_ text: String) {
        let data = Data("\(ISO8601DateFormatter().string(from: Date())) \(text)\n".utf8)
        try? FileManager.default.createDirectory(at: logURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: logURL.path) { FileManager.default.createFile(atPath: logURL.path, contents: nil) }
        if let handle = try? FileHandle(forWritingTo: logURL) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        }
        rotateLogIfNeeded()
    }
    /// A per-scan diagnostic log grows by megabytes a day (90 MB by 2026-12-01).
    /// Keep one previous file and start fresh instead of filling the disk.
    private func rotateLogIfNeeded() {
        guard let size = try? FileManager.default.attributesOfItem(atPath: logURL.path)[.size] as? Int,
              size > 8 * 1024 * 1024 else { return }
        let previous = logURL.appendingPathExtension("1")
        try? FileManager.default.removeItem(at: previous)
        try? FileManager.default.moveItem(at: logURL, to: previous)
        FileManager.default.createFile(atPath: logURL.path, contents: nil)
    }
    func updateArrow() { arrow.button?.title = busy ? "…" : (assertion == nil ? "‹" : "›") }
    func resetDeadline() { deadline = Date().addingTimeInterval(max(2, defaults.double(forKey: "delay"))) }
    func pointerInMenuBar() -> Bool {
        let p = NSEvent.mouseLocation
        return NSScreen.screens.contains { screen in
            let height = max(28, screen.frame.maxY - screen.visibleFrame.maxY)
            return p.x >= screen.frame.minX && p.x <= screen.frame.maxX && p.y >= screen.frame.maxY - height && p.y <= screen.frame.maxY
        }
    }
    func tick() {
        if recoveryPending || displaysSleeping {
            resetDeadline()
            guard !displaysSleeping, ProcessInfo.processInfo.systemUptime >= recoveryDeadline,
                  !NSScreen.screens.isEmpty, !configuringGroup, !menuOpen,
                  !pointerInMenuBar(), NSEvent.pressedMouseButtons == 0,
                  !NSEvent.modifierFlags.contains(.command) else { return }
            rebuildStatusItems()
            return
        }
        if configuringGroup || Date() < displaySettlesAfter || pointerInMenuBar() || menuOpen || NSEvent.pressedMouseButtons != 0 || NSEvent.modifierFlags.contains(.command) {
            resetDeadline(); return
        }
        if autoHide && assertion == nil && !busy && Date() >= deadline && Date() >= retryAfter { collapse(manual: false) }
    }
    @objc func clicked(_ sender: NSStatusBarButton) {
        if NSApp.currentEvent?.type == .rightMouseUp || sender === divider.button { showMenu(); return }
        if assertion != nil || busy { expand() } else { collapse(manual: true) }
    }
    func displayChanged() {
        // Debounce display reconnection; never rebuild while the displays sleep.
        recoveryPending = true
        recoveryDeadline = ProcessInfo.processInfo.systemUptime + 10
        displaySettlesAfter = Date().addingTimeInterval(10)
        expand()
        log("Экран изменился: восстановление элементов после 10 секунд стабильности; сон=\(displaysSleeping)")
    }
    func rebuildStatusItems() {
        recoveryPending = false
        expand()
        // Removing/recreating one item can overwrite the other's saved position.
        // Snapshot both before touching either, then restore before assigning names.
        let positionKeys = ["NSStatusItem Preferred Position \(arrowName)",
                            "NSStatusItem Preferred Position \(dividerName)"]
        let positions = positionKeys.compactMap { key in defaults.object(forKey: key).map { (key, $0) } }
        for item in [arrow!, divider!] {
            item.autosaveName = nil
            NSStatusBar.system.removeStatusItem(item)
        }
        arrow = nil
        divider = nil
        for (key, value) in positions { defaults.set(value, forKey: key) }
        createStatusItems()
        displaySettlesAfter = Date().addingTimeInterval(2)
        resetDeadline()
        log("Элементы IVOL Bar пересозданы после стабилизации экранов; группа и настройки сохранены")
    }
    func expand() {
        generation += 1
        if let a = assertion { IVReleaseVisibility(a) }
        assertion = nil
        knownBundleIDs.removeAll()
        trackedOwners.removeAll()
        busy = false
        retryAfter = .distantPast
        updateArrow()
        resetDeadline()
        log("Раскрыто")
    }
    func fail(_ message: String, manual: Bool) {
        expand()
        lastError = message
        // Back off without silently changing the user's auto-hide preference.
        retryAfter = Date().addingTimeInterval(30)
        log("ОТКАЗ: \(message)")
        if manual { alert(message) }
    }
    func collapse(manual: Bool, captureGroup: Bool = false) {
        guard assertion == nil && !busy else { return }
        guard !recoveryPending, !displaysSleeping, Date() >= displaySettlesAfter else { return }
        if configuringGroup && !captureGroup {
            if manual { alert("Выберите «Закончить расстановку» в меню.") }
            return
        }
        guard AXIsProcessTrusted() else {
            fail("Нет разрешения «Универсальный доступ». Откройте его в меню IVOL Bar.", manual: false)
            if manual { requestAccessibility() }
            return
        }
        guard IVVisibilityAvailable() else {
            fail("Механизм скрытия недоступен.", manual: manual); return
        }
        let records = NSWorkspace.shared.runningApplications.compactMap { app -> AppRecord? in
            guard let id = app.bundleIdentifier else { return nil }
            return AppRecord(pid: app.processIdentifier, id: id, name: app.localizedName ?? id, path: app.bundleURL?.path ?? "")
        }
        let own = Bundle.main.bundleIdentifier ?? "pro.ivol.bar"
        knownBundleIDs = Set(records.map(\.id))
        // Never apply historical membership outside the visible boundaries.
        // Display recovery is debounced above; scan only while expanded.
        busy = true
        generation += 1
        let token = generation
        updateArrow()
        DispatchQueue.global(qos: .userInitiated).async {
            let beforeHosted = hostedItems()
            let ownItems = (beforeHosted ?? []).filter { $0.owner == own }
            // AppKit status-item windows can refer to the inactive/notched display.
            // Both items have different fixed widths (divider 18, arrow 26 + host padding).
            let pairs = Dictionary(grouping: ownItems, by: \.display).compactMap { display, items -> (Int, CGRect, CGRect)? in
                guard items.count == 2 else { return nil }
                let sorted = items.sorted { $0.frame.width < $1.frame.width }
                let divider = sorted[0].frame, arrow = sorted[1].frame
                guard arrow.width - divider.width > 4 else { return nil }
                return (display, divider, arrow)
            }
            guard let pair = pairs.max(by: { a, b in
                (beforeHosted ?? []).filter { $0.display == a.0 }.count <
                (beforeHosted ?? []).filter { $0.display == b.0 }.count
            }) else {
                DispatchQueue.main.async {
                    guard self.generation == token else { return }
                    self.fail("Не удалось определить полоску │ и стрелку в строке меню. Скрытие отменено; повторите после стабилизации экрана.", manual: manual)
                }
                return
            }
            let (display, divider, arrow) = pair
            // Both markers are boundaries. Either marker may be the left one.
            // hideInsideZone == false (default): what fits between them stays visible.
            // hideInsideZone == true: the zone is the collapsible group instead.
            let hideInside = self.hideInsideZone
            let zoneStart = min(divider.minX, arrow.minX) - 2
            let zoneEnd = max(divider.maxX, arrow.maxX) + 2
            let activeItems = (beforeHosted ?? []).filter { $0.display == display }
            var scan = Scan()
            var outside = Set<String>()
            for app in records {
                scan.allowed.insert(app.id)
                guard app.id != own, !app.id.hasPrefix("com.apple."), app.path.hasSuffix(".app") else { continue }
                let positions = activeItems.filter { $0.owner == app.id && $0.instance.pid == app.pid }.map(\.frame)
                guard !positions.isEmpty else {
                    outside.insert(app.id)
                    scan.lines.append("UNKNOWN keep \(app.id) \(app.path)")
                    continue
                }
                // Boundaries and items now come from the same host window/display.
                // One icon on the kept side keeps the whole application allowed.
                let inside = positions.contains { $0.minX >= zoneStart && $0.maxX <= zoneEnd }
                let keep = hideInside ? !inside : inside
                if keep {
                    outside.insert(app.id)
                    if !app.path.hasPrefix("/Applications/") { scan.outsideApplications.append(app.name) }
                } else {
                    scan.hidden.insert(app.id)
                }
                scan.lines.append("\(keep ? "KEEP" : "HIDE") \(app.id) pid=\(app.pid) path=\(app.path) \(positions)")
            }
            scan.hidden.subtract(outside)
            // Use one coherent menu bar. Inactive/notched displays can retain
            // stale or clipped frames and must not veto this display's selection.
            scan.allowed.subtract(scan.hidden)
            scan.allowed.insert(own)
            let result = scan
            DispatchQueue.main.async {
                guard self.generation == token else { return }
                self.log("Экран host=\(display); полоска \(divider); стрелка \(arrow); зона \(zoneStart)…\(zoneEnd) — \(hideInside ? "скрываемая" : "видимая")\n" + result.lines.joined(separator: "\n"))
                let names = Array(Set(result.outsideApplications)).sorted()
                self.locationWarning = names.isEmpty ? "" : "Запущены не из /Applications, macOS скроет их всё равно: " + names.joined(separator: ", ")
                if !names.isEmpty { self.log("ПРЕДУПРЕЖДЕНИЕ: \(self.locationWarning)") }
                self.activate(result, beforeHosted: beforeHosted, token: token, manual: manual, captureGroup: captureGroup)
            }
        }
    }
    func activate(_ result: Scan, beforeHosted: [HostedItem]?, token: Int, manual: Bool, captureGroup: Bool = false) {
        guard generation == token else { return }
        guard let beforeHosted else {
            self.fail("Не удалось прочитать системную строку меню для проверки результата. Скрытие отменено.", manual: manual)
            return
        }
        let owners = Set(beforeHosted.map(\.instance))
        guard owners.allSatisfy({ $0.isCurrent }) else {
            fail("Владелец значка сменился во время чтения. Повторите скрытие после запуска приложения.", manual: manual)
            return
        }
        trackedOwners = owners
        let protectedOwners = Set(beforeHosted.map(\.owner)).subtracting(result.hidden)
        guard !result.hidden.isEmpty else {
            busy = false
            if captureGroup { configuringGroup = false }
            retryAfter = Date().addingTimeInterval(5)
            updateArrow()
            log("Нет подтверждённых кандидатов на скрытие: правило не применяется")
            if manual { alert("Приложения с определяемым положением на скрываемой стороне не найдены.\n\n\(zoneRule)\n\n\(zoneAdvice) Для расчёта используется экран с наибольшим числом обнаруженных элементов.") }
            return
        }
        // Include owners hosted by MenuBarAgent even if Workspace omitted them.
        let allowed = result.allowed.union(protectedOwners)
        IVActivateVisibility(Array(allowed).sorted()) { a, error in
            guard self.generation == token else { if let a { IVReleaseVisibility(a) }; return }
            guard let a, error == nil else { self.fail(error ?? "Ошибка скрытия", manual: manual); return }
            guard owners.allSatisfy({ $0.isCurrent }) else {
                IVReleaseVisibility(a)
                self.expand()
                self.log("Смена владельца во время применения: устаревшее ограничение снято")
                return
            }
            self.assertion = a
            self.busy = false
            self.lastError = ""
            self.retryAfter = .distantPast
            self.updateArrow()
            if captureGroup {
                self.configuringGroup = false
                self.log("Расстановка завершена: \(result.hidden.sorted())")
            }
            self.log("Запрос принят macOS (\(manual ? "ручное скрытие" : "автоскрытие")): скрыть=\(result.hidden.sorted()); оставить=\(protectedOwners.sorted()). AX не доказывает видимость — нужна проверка изображения.")
            if ProcessInfo.processInfo.environment["IVOLBAR_DIAGNOSTIC"] == "1" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                    guard self.generation == token else { return }
                    self.log("Диагностический таймер: восстановление через 5 секунд")
                    self.expand()
                }
                return
            }
            // Hidden host nodes retain stale frames on macOS 27. Do not use
            // their presence as evidence that the native restriction failed.
        }
    }
    @objc func beginGroupConfiguration() {
        configuringGroup = true
        expand()
        alert("Автоскрытие временно приостановлено. \(zoneRule)\n\n\(zoneAdvice) Сами │ и стрелку тоже можно перемещать. Затем выберите «Закончить расстановку».")
    }
    @objc func saveGroupConfiguration() { collapse(manual: true, captureGroup: true) }
    @objc func cancelGroupConfiguration() {
        configuringGroup = false
        resetDeadline()
    }
    @objc func resetSettings() {
        NSApp.activate(ignoringOtherApps: true)
        let confirmation = NSAlert()
        confirmation.alertStyle = .warning
        confirmation.messageText = "Сбросить IVOL Bar?"
        confirmation.informativeText = "Будут удалены настройки IVOL Bar. Все значки раскроются, а полоска │ и стрелка встанут заново в левой части своей области строки меню, как при первом запуске.\n\nПоложения значков других приложений и разрешения macOS не меняются: их расстановкой управляет сама система. После сброса ничего не скрывается — перетащите с ⌘ полоску │ правее тех значков, которые нужно скрывать, и выберите «Закончить расстановку». До этого автоскрытие приостановлено, в том числе после перезапуска. Затем задержка составит 5 секунд."
        confirmation.addButton(withTitle: "Отмена")
        confirmation.addButton(withTitle: "Сбросить")
        menuOpen = true
        let response = confirmation.runModal()
        menuOpen = false
        resetDeadline()
        guard response == .alertSecondButtonReturn else { return }

        configuringGroup = true
        expand() // Invalidates pending callbacks and releases the native restriction.
        for item in [arrow!, divider!] {
            item.autosaveName = nil
            NSStatusBar.system.removeStatusItem(item)
        }
        arrow = nil
        divider = nil
        // Clear after removal: AppKit can write positions while removing an item.
        let generation = itemGeneration + 1
        defaults.removePersistentDomain(forName: Bundle.main.bundleIdentifier ?? "pro.ivol.bar")
        defaults.set(generation, forKey: "itemGeneration")
        defaults.set(true, forKey: "autoHide")
        defaults.set(5.0, forKey: "delay")
        defaults.set(true, forKey: "introduced")
        // A preferred position counts points from the right edge, so a large value means
        // "as far left as the system allows". Unused names accept it; known names do not.
        defaults.set(9000.0, forKey: "NSStatusItem Preferred Position \(dividerName)")
        defaults.set(8800.0, forKey: "NSStatusItem Preferred Position \(arrowName)")
        configuringGroup = true
        autoHide = true
        lastError = ""
        createStatusItems()
        displaySettlesAfter = Date().addingTimeInterval(2)
        resetDeadline()
        log("Сброс: новые элементы \(dividerName)/\(arrowName) в левой части области; ожидание новой расстановки")
        alert("Сброс выполнен. Полоска │ и стрелка встали заново в левой части своей области. Сейчас ничего не скрывается.\n\n\(zoneRule)\n\n\(zoneAdvice) Затем выберите «Закончить расстановку».")
    }
    /// One explicit dialog with a direct link to the settings pane instead of the
    /// repeating system prompt, which macOS shows again after every denied attempt.
    @objc func requestAccessibility() {
        if AXIsProcessTrusted() {
            alert("Разрешение «Универсальный доступ» уже выдано. Нажмите стрелку, чтобы скрыть значки.")
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = "IVOL Bar нужен «Универсальный доступ»"
        a.informativeText = "Настройки → Конфиденциальность и безопасность → Универсальный доступ.\n\nЕсли IVOL Bar уже есть в списке, удалите строку кнопкой «−» и добавьте заново кнопкой «+»: приложение подписано новым сертификатом, и старое разрешение больше не действует. Путь: /Applications/IVOL Bar.app\n\nПосле включения выберите в меню «Перезапустить IVOL Bar»."
        a.addButton(withTitle: "Открыть настройки")
        a.addButton(withTitle: "Позже")
        menuOpen = true
        let response = a.runModal()
        menuOpen = false
        resetDeadline()
        guard response == .alertFirstButtonReturn else { return }
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: false] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
    /// Restart through launchd when our agent is loaded, otherwise relaunch the bundle.
    @objc func restart() {
        expand()
        log("Перезапуск по запросу пользователя")
        let path = Bundle.main.bundlePath
        let command = Autostart.isLoaded
            ? "/bin/launchctl kickstart -k gui/$(id -u)/\(Autostart.label)"
            : "sleep 1; /usr/bin/open '\(path.replacingOccurrences(of: "'", with: "'\\''"))'"
        Autostart.run("/bin/sh", ["-c", "nohup /bin/sh -c \"\(command)\" >/dev/null 2>&1 &"])
        NSApp.terminate(nil)
    }
    func alert(_ message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "IVOL Bar"
        alert.informativeText = message
        alert.addButton(withTitle: "Понятно")
        menuOpen = true
        alert.runModal()
        menuOpen = false
        resetDeadline()
    }
    /// Short description of the current zone rule, reused by every explanatory text.
    var zoneRule: String {
        hideInsideZone
            ? "Значки между полоской │ и стрелкой скрываются, всё за пределами этой зоны остаётся видимым."
            : "Значки между полоской │ и стрелкой остаются видимыми, всё за пределами этой зоны скрывается."
    }
    var zoneAdvice: String {
        hideInsideZone
            ? "С ⌘ соберите между │ и стрелкой значки, которые нужно скрывать; нужные постоянно вынесите за пределы зоны."
            : "С ⌘ соберите между │ и стрелкой значки, которые должны оставаться видимыми; остальные вынесите за пределы зоны."
    }
    @objc func instructions() {
        alert("\(zoneRule)\n\nРаскройте всё стрелкой. \(zoneAdvice) Нажмите стрелку — скрываемая часть свернётся. Полоску и стрелку тоже можно перемещать, порядок между ними не важен. Список отдельно сохранять не нужно.\n\nРежим меняется в меню: «Между │ и стрелкой» → «Оставлять видимыми» или «Скрывать».\n\nДля расстановки без таймера выберите «Настроить группу по расположению…», затем «Закончить расстановку». Системные значки и IVOL Bar остаются доступными. Решение принимается для приложения целиком: достаточно одного его значка на видимой стороне. При неизвестном положении скрытие этого приложения не применяется.")
    }
    @objc func toggleAuto() {
        autoHide.toggle()
        defaults.set(autoHide, forKey: "autoHide")
        resetDeadline()
        log("Автоскрытие=\(autoHide)")
    }
    @objc func setDelay(_ sender: NSMenuItem) { defaults.set(Double(sender.tag), forKey: "delay"); resetDeadline() }
    /// false (default): keep what is between the markers. true: hide what is between them.
    var hideInsideZone: Bool { defaults.bool(forKey: "hideInsideZone") }
    @objc func setZoneMode(_ sender: NSMenuItem) {
        let hideInside = sender.tag == 1
        guard hideInside != hideInsideZone else { return }
        defaults.set(hideInside, forKey: "hideInsideZone")
        divider.button?.toolTip = zoneRule + " Перемещение с ⌘."
        expand()  // The previous selection no longer matches the new rule.
        log("Режим зоны: \(hideInside ? "скрывать то, что между метками" : "оставлять то, что между метками")")
    }
    @objc func toggleLaunchAtLogin() {
        let enabled = !defaults.bool(forKey: "launchAtLogin")
        defaults.set(enabled, forKey: "launchAtLogin")
        Autostart.apply(enabled: enabled)
        log("Запуск при входе=\(enabled)")
    }
    @objc func checkUpdates() { MainActor.assumeIsolated { Updater.shared.openAvailable() } }
    @objc func reveal() { expand() }
    @objc func openLog() { NSWorkspace.shared.open(logURL) }
    @objc func quit() { expand(); NSApp.terminate(nil) }
    func menuWillOpen(_ menu: NSMenu) { menuOpen = true }
    func menuDidClose(_ menu: NSMenu) { menuOpen = false; resetDeadline() }
    func showMenu() {
        let menu = NSMenu()
        menu.delegate = self
        func add(_ title: String, _ selector: Selector) -> NSMenuItem {
            let item = menu.addItem(withTitle: title, action: selector, keyEquivalent: "")
            item.target = self
            return item
        }
        _ = add("Показать всё", #selector(reveal))
        if configuringGroup {
            _ = add("Закончить расстановку", #selector(saveGroupConfiguration))
            _ = add("Отменить настройку группы", #selector(cancelGroupConfiguration))
        } else {
            _ = add("Настроить группу по расположению…", #selector(beginGroupConfiguration))
        }
        let auto = add("Автоскрытие после ухода мыши", #selector(toggleAuto))
        auto.state = autoHide ? .on : .off
        let delay = NSMenuItem(title: "Задержка", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for seconds in [3, 5, 10, 30] {
            let item = sub.addItem(withTitle: "\(seconds) секунд", action: #selector(setDelay(_:)), keyEquivalent: "")
            item.tag = seconds; item.target = self
            item.state = defaults.integer(forKey: "delay") == seconds ? .on : .off
        }
        delay.submenu = sub; menu.addItem(delay)
        let zone = NSMenuItem(title: "Между │ и стрелкой", action: nil, keyEquivalent: "")
        let zoneMenu = NSMenu()
        for (title, tag) in [("Оставлять видимыми", 0), ("Скрывать", 1)] {
            let item = zoneMenu.addItem(withTitle: title, action: #selector(setZoneMode(_:)), keyEquivalent: "")
            item.tag = tag
            item.target = self
            item.state = (hideInsideZone ? 1 : 0) == tag ? .on : .off
        }
        zone.submenu = zoneMenu; menu.addItem(zone)
        let login = add("Запускать при входе", #selector(toggleLaunchAtLogin))
        login.state = defaults.bool(forKey: "launchAtLogin") ? .on : .off
        menu.addItem(.separator())
        let newVersion = MainActor.assumeIsolated { Updater.shared.available?.version }
        _ = add(newVersion.map { "Обновить до \($0)…" } ?? "Проверить обновления… (версия \(Updater.currentVersion))", #selector(checkUpdates))
        if !AXIsProcessTrusted() {
            _ = add("Разрешить управление интерфейсом…", #selector(requestAccessibility))
        }
        _ = add("Как пользоваться", #selector(instructions))
        _ = add("Открыть диагностику", #selector(openLog))
        _ = add("Перезапустить IVOL Bar", #selector(restart))
        _ = add("Сбросить настройки и расстановку IVOL Bar…", #selector(resetSettings))
        if !lastError.isEmpty { let item = NSMenuItem(title: "Последняя ошибка: \(lastError)", action: nil, keyEquivalent: ""); menu.addItem(item) }
        if !locationWarning.isEmpty { menu.addItem(NSMenuItem(title: locationWarning, action: nil, keyEquivalent: "")) }
        _ = add("Завершить IVOL Bar", #selector(quit))
        if let button = arrow.button { menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.minY), in: button) }
    }
    func applicationWillTerminate(_ notification: Notification) {
        if let a = assertion { IVReleaseVisibility(a) }
        timer?.invalidate()
    }
}

let application = NSApplication.shared
application.setActivationPolicy(.accessory)
let controller = Controller()
application.delegate = controller
application.run()
