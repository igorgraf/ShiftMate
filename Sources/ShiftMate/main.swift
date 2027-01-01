import AppKit
import SwitcherMac

final class ShiftMateDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let runtime = RuntimeController()
    private var item: NSStatusItem!
    private let menu = NSMenu()
    private var settingsWindow: NSWindow?
    private var statusLabel: NSTextField?
    private var learnedButton: NSButton?
    private var flashUntil = Date.distantPast
    private var timer: Timer?
    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }
    /// Earlier personal builds used this identifier; two copies would both fix the same word.
    private var shownLook = ""
    private let legacyBundleID = "local.igor.shiftmate"

    func applicationDidFinishLaunching(_ notification: Notification) {
        let own = Bundle.main.bundleIdentifier ?? legacyBundleID
        let others = Set([own, legacyBundleID]).flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0) }
            .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
        if !others.isEmpty {
            let alert = NSAlert()
            alert.messageText = "ShiftMate уже запущен"
            alert.informativeText = "Завершите предыдущую копию через её меню, затем откройте эту версию снова."
            alert.addButton(withTitle: "Закрыть новую копию")
            alert.runModal()
            NSApp.terminate(nil)
            return
        }
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.toolTip = "ShiftMate"
        menu.delegate = self
        item.menu = menu
        runtime.onStatusChange = { [weak self] _ in self?.refreshIcon() }
        runtime.onCorrection = { [weak self] _ in self?.flash() }
        runtime.start()
        refreshIcon()
        #if TYPING_TEST
        TypingTest.listen()
        #endif
        // A menu bar app has no window to explain itself, so the first launch asks for what it needs.
        // Later launches stay quiet: the mark shows "!" and the menu has the same request.
        if !UserDefaults.standard.bool(forKey: "askedForPermissions") {
            UserDefaults.standard.set(true, forKey: "askedForPermissions")
            runtime.requestPermissions()
        }
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(activated), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        center.addObserver(self, selector: #selector(resetContext), name: NSWorkspace.willSleepNotification, object: nil)
        // Permissions and Secure Input change outside the app; keep the mark truthful.
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.runtime.refreshStatus() }
    }

    @objc private func activated(_ note: Notification) {
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
            runtime.resetTransient(); return
        }
        runtime.appActivated(app)
    }

    @objc private func resetContext(_ note: Notification) { runtime.resetTransient() }

    private func refreshIcon() {
        // The timer asks every few seconds; touch the menu bar only when something changed.
        let fixed = Date() < flashUntil
        let look = "\(runtime.health) \(runtime.preferences.colorIcon) \(fixed) \(runtime.statusText)"
        guard look != shownLook else { return }
        shownLook = look
        item.button?.image = StatusIcon.image(for: runtime.health, colored: runtime.preferences.colorIcon,
                                              justFixed: fixed)
        item.button?.toolTip = "ShiftMate — \(runtime.statusText)"
        statusLabel?.stringValue = "Состояние: \(runtime.statusText)"
    }

    private func flash() {
        flashUntil = Date().addingTimeInterval(0.7)
        refreshIcon()
        if runtime.preferences.soundEnabled { NSSound(named: "Tink")?.play() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.75) { [weak self] in self?.refreshIcon() }
    }

    func menuWillOpen(_ menu: NSMenu) {
        runtime.refreshStatus()
        refreshMenu()
    }

    private func refreshMenu() {
        menu.removeAllItems()
        let title = NSMenuItem(title: "ShiftMate \(version) — \(runtime.statusText)", action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)
        menu.addItem(.separator())

        let auto = NSMenuItem(title: "Исправлять автоматически", action: #selector(toggleGlobalAuto), keyEquivalent: "")
        auto.state = runtime.preferences.autoEnabled ? .on : .off
        menu.addItem(auto)

        let appName = runtime.lastExternalApp?.localizedName
        let bundle = runtime.activeExternalBundle()
        let perApp = NSMenuItem(title: "…в программе «\(appName ?? "текущей")»", action: #selector(toggleAuto), keyEquivalent: "")
        perApp.state = runtime.autoAllowedForExternalApp() ? .on : .off
        perApp.isEnabled = bundle != nil
        perApp.indentationLevel = 1
        menu.addItem(perApp)

        let excluded = NSMenuItem(title: "Полностью выключить в «\(appName ?? "текущей")»", action: #selector(toggleExclusion), keyEquivalent: "")
        excluded.state = bundle.map { runtime.preferences.excludedApps.contains($0) } == true ? .on : .off
        excluded.isEnabled = bundle != nil
        menu.addItem(excluded)

        menu.addItem(NSMenuItem(title: runtime.preferences.paused ? "Возобновить" : "Приостановить", action: #selector(togglePause), keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Настройки…", action: #selector(openSettings), keyEquivalent: ","))
        menu.addItem(NSMenuItem(title: "Почему не сработало…", action: #selector(showFieldDiagnostic), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Проверить разрешения", action: #selector(checkPermissions), keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Завершить ShiftMate", action: #selector(quit), keyEquivalent: "q"))
        for entry in menu.items where entry.action != nil { entry.target = self }
    }

    @objc private func togglePause() { runtime.togglePause() }
    @objc private func toggleGlobalAuto() { runtime.toggleGlobalAuto() }
    @objc private func toggleAuto() { runtime.toggleAutoForExternalApp() }
    @objc private func toggleExclusion() { runtime.toggleExclusionForExternalApp() }
    @objc private func checkPermissions() { runtime.requestPermissions(); runtime.tap.start(); runtime.refreshStatus() }
    @objc private func showFieldDiagnostic() {
        let alert = NSAlert()
        alert.messageText = "Последняя проверка"
        alert.informativeText = "Версия \(version)\n" + runtime.gestureDiagnostic + "\n\n" + runtime.fieldDiagnostic +
            "\n\nТекст, который вы набирали, здесь не сохраняется и не показывается."
        alert.addButton(withTitle: "Закрыть")
        alert.runModal()
    }
    @objc private func quit() { NSApp.terminate(nil) }

    // MARK: - Settings

    @objc private func openSettings() {
        if let existing = settingsWindow {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 470),
                              styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "ShiftMate — настройки"
        window.isReleasedWhenClosed = false
        window.center()
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 24, left: 24, bottom: 24, right: 24)
        stack.translatesAutoresizingMaskIntoConstraints = false

        func label(_ text: String, secondary: Bool = false) -> NSTextField {
            let field = NSTextField(wrappingLabelWithString: text)
            field.preferredMaxLayoutWidth = 500
            if secondary { field.textColor = .secondaryLabelColor; field.font = .systemFont(ofSize: NSFont.smallSystemFontSize) }
            return field
        }
        func toggle(_ title: String, on: Bool, action: Selector) -> NSButton {
            let button = NSButton(checkboxWithTitle: title, target: self, action: action)
            button.state = on ? .on : .off
            return button
        }

        let status = label("Состояние: \(runtime.statusText)")
        statusLabel = status
        stack.addArrangedSubview(status)
        stack.addArrangedSubview(label("Раскладки: \(runtime.sources.english?.name ?? "английская не найдена") и \(runtime.sources.russian?.name ?? "русская не найдена")", secondary: true))

        stack.addArrangedSubview(toggle("Исправлять слово само, когда оно набрано не в той раскладке", on: runtime.preferences.autoEnabled, action: #selector(settingAuto)))
        stack.addArrangedSubview(label("Срабатывает после пробела. В терминалах, редакторах кода и менеджерах паролей выключено; для любой программы это меняется в меню значка. В полях паролей ShiftMate не работает никогда.", secondary: true))
        stack.addArrangedSubview(label("Двойной Shift исправляет последнее слово или выделенный текст. Ещё раз двойной Shift сразу после исправления возвращает как было; если исправление было автоматическим, ShiftMate запомнит слово и больше его не тронет."))

        let learned = NSButton(title: "", target: self, action: #selector(forgetLearned))
        learnedButton = learned
        refreshLearnedButton()
        stack.addArrangedSubview(learned)

        stack.addArrangedSubview(toggle("Цветной значок в строке меню", on: runtime.preferences.colorIcon, action: #selector(settingColor)))
        stack.addArrangedSubview(toggle("Звук при исправлении", on: runtime.preferences.soundEnabled, action: #selector(settingSound)))
        let login = toggle("Запускать при входе в macOS", on: runtime.loginItemStatus == .enabled, action: #selector(toggleLogin))
        stack.addArrangedSubview(login)

        stack.addArrangedSubview(label("Нужны два разрешения macOS: «Мониторинг ввода» и «Универсальный доступ». Набранный текст никуда не отправляется и не записывается.", secondary: true))
        stack.addArrangedSubview(NSButton(title: "Запросить разрешения", target: self, action: #selector(checkPermissions)))

        let content = NSView(frame: window.contentLayoutRect)
        content.addSubview(stack)
        window.contentView = content
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor)
        ])
        settingsWindow = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func refreshLearnedButton() {
        let count = runtime.learnedCount
        learnedButton?.title = count == 0 ? "Запомненных слов нет" : "Забыть запомненные слова (\(count))"
        learnedButton?.isEnabled = count > 0
    }

    @objc private func settingAuto(_ sender: NSButton) {
        if runtime.preferences.autoEnabled != (sender.state == .on) { runtime.toggleGlobalAuto() }
    }
    @objc private func settingColor(_ sender: NSButton) {
        runtime.preferences.colorIcon = sender.state == .on
        refreshIcon()
    }
    @objc private func settingSound(_ sender: NSButton) { runtime.preferences.soundEnabled = sender.state == .on }
    @objc private func forgetLearned() {
        runtime.forgetLearned()
        refreshLearnedButton()
    }
    @objc private func toggleLogin(_ sender: NSButton) {
        do { try runtime.toggleLoginItem() }
        catch { sender.toolTip = "macOS отклонила автозапуск. Проверьте «Объекты входа» в системных настройках." }
        sender.state = runtime.loginItemStatus == .enabled ? .on : .off
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = ShiftMateDelegate()
app.delegate = delegate
app.run()
