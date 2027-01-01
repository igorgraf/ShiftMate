import AppKit
import os
import Carbon
import ServiceManagement
import SwitcherCore

public final class SwitcherPreferences {
    private let defaults = UserDefaults.standard
    public init() {}

    private func flag(_ key: String, default fallback: Bool) -> Bool {
        defaults.object(forKey: key) == nil ? fallback : defaults.bool(forKey: key)
    }
    private func strings(_ key: String) -> Set<String> { Set(defaults.stringArray(forKey: key) ?? []) }
    private func store(_ value: Set<String>, _ key: String) { defaults.set(Array(value).sorted(), forKey: key) }

    public var paused: Bool {
        get { defaults.bool(forKey: "paused") }
        set { defaults.set(newValue, forKey: "paused") }
    }
    /// Fix wrong-layout words while typing, in every app that is not switched off below.
    public var autoEnabled: Bool {
        get { flag("autoGlobal", default: true) }
        set { defaults.set(newValue, forKey: "autoGlobal") }
    }
    public var colorIcon: Bool {
        get { flag("colorIcon", default: true) }
        set { defaults.set(newValue, forKey: "colorIcon") }
    }
    public var soundEnabled: Bool {
        get { flag("sound", default: false) }
        set { defaults.set(newValue, forKey: "sound") }
    }
    /// ShiftMate does nothing at all in these apps.
    public var excludedApps: Set<String> {
        get { strings("excludedApps") }
        set { store(newValue, "excludedApps") }
    }
    public var autoOffApps: Set<String> {
        get { strings("autoOffApps") }
        set { store(newValue, "autoOffApps") }
    }
    public var autoOnApps: Set<String> {
        get { strings("autoOnApps") }
        set { store(newValue, "autoOnApps") }
    }
    /// Words whose automatic fix the person undid. The only typed text ShiftMate ever stores.
    public var learnedExceptions: [String] {
        get { defaults.stringArray(forKey: "learnedExceptions") ?? [] }
        set { defaults.set(Array(newValue.suffix(300)), forKey: "learnedExceptions") }
    }

    /// Terminals, code editors, password managers, remote screens and canvas editors, where Backspace deletes objects: a wrong guess there costs more than it saves.
    public static let builtinAutoOff = [
        "com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.", "net.kovidgoyal.kitty", "com.github.wez.wezterm",
        "co.zeit.hyper", "org.alacritty", "com.mitchellh.ghostty",
        "com.microsoft.VSCode", "com.apple.dt.Xcode", "com.jetbrains.", "com.sublimetext.", "dev.zed.Zed",
        "com.todesktop.230313mzl4w4u92", "com.google.android.studio",
        "com.1password.", "com.agilebits.", "com.bitwarden.desktop", "com.apple.Passwords", "com.apple.keychainaccess",
        "com.apple.RemoteDesktop", "com.microsoft.rdc.macos", "com.teamviewer.", "com.parallels.", "com.vmware.fusion",
        "org.virtualbox.app.VirtualBoxVM", "com.utmapp.UTM",
        "com.figma.", "com.bohemiancoding.sketch3", "com.adobe.", "com.blackmagic-design.", "com.apple.FinalCut",
        "org.blenderfoundation.blender", "com.ableton.", "com.valvesoftware."
    ]

    public func isBuiltinAutoOff(_ bundle: String) -> Bool {
        Self.builtinAutoOff.contains { bundle == $0 || ($0.hasSuffix(".") && bundle.hasPrefix($0)) }
    }

    public func autoAllowed(in bundle: String) -> Bool {
        guard autoEnabled, !excludedApps.contains(bundle) else { return false }
        if autoOnApps.contains(bundle) { return true }
        return !autoOffApps.contains(bundle) && !isBuiltinAutoOff(bundle)
    }
}

public final class SystemSpellChecker: WordLexicon {
    private let checker = NSSpellChecker.shared
    private let tag = NSSpellChecker.uniqueSpellDocumentTag()
    private var languages: [ScriptLanguage: String] = [:]
    public private(set) var healthy = false

    public init() {
        let available = checker.availableLanguages
        languages[.english] = available.first { $0.lowercased().hasPrefix("en") }
        languages[.russian] = available.first { $0.lowercased().hasPrefix("ru") }
        guard languages[.english] != nil, languages[.russian] != nil else { return }
        healthy = check("hello", language: .english) == .accepted &&
                  check("привет", language: .russian) == .accepted &&
                  check("qzxjkvvqqq", language: .english) == .rejected &&
                  check("ыщфйццъъъ", language: .russian) == .rejected
    }

    deinit { checker.closeSpellDocument(withTag: tag) }

    public func verdict(_ word: String, language: ScriptLanguage) -> WordVerdict {
        healthy ? check(word, language: language) : .unavailable
    }

    private func check(_ word: String, language: ScriptLanguage) -> WordVerdict {
        guard let identifier = languages[language] else { return .unavailable }
        let range = checker.checkSpelling(of: word, startingAt: 0, language: identifier,
                                          wrap: false, inSpellDocumentWithTag: tag, wordCount: nil)
        if range.location == NSNotFound { return .accepted }
        return range.location >= 0 && range.location < (word as NSString).length ? .rejected : .unavailable
    }
}

private struct LastCorrection {
    let id: UUID
    let original: TextSnapshot
    let wordRange: NSRange
    let originalWord: String
    let correctedWord: String
    let correctedValue: String
    let caret: Int
    let sourceBefore: String
    let revision: UInt64
    let expiresAt: Double
}

/// A fix made by retyping the word. Enough to put the original back on a second double Shift.
private struct KeystrokeCorrection {
    let typed: String
    let replacement: String
    let trailingSpace: Bool
    let sourceBefore: String
    let revision: UInt64
    let expiresAt: Double
    let automatic: Bool
}

private struct ManualTypingContext {
    var word = RecentTypedWord()
    let pid: pid_t
    let element: AXUIElement

    func matches(_ snapshot: TextSnapshot) -> Bool {
        pid == snapshot.pid && CFEqual(element, snapshot.element)
    }
}

public final class RuntimeController {
    public enum Health: Equatable {
        case starting, working, manualOnly, paused, needsAccessibility, needsInputMonitoring, secureInput, noLayouts, tapFailed
    }

    public var onStatusChange: ((String) -> Void)?
    /// Called after a word was fixed; the flag tells whether it happened without a double Shift.
    public var onCorrection: ((Bool) -> Void)?
    public let preferences = SwitcherPreferences()
    public let sources = InputSourceService()
    public let editor = AccessibilityEditor()
    public let tap = EventTapService()
    public let lexicon = SystemSpellChecker()
    public private(set) var health: Health = .starting
    public private(set) var statusText = "Запуск…" { didSet { onStatusChange?(statusText) } }
    public private(set) var fieldDiagnostic = "Пока нет проверки поля"
    public private(set) var gestureDiagnostic = "Двойной Shift ещё не проверялся"
    public private(set) var lastExternalApp: NSRunningApplication?

    private var detector = DoubleShiftDetector()
    private var busy = false
    private var lastCorrection: LastCorrection?
    private var lastKeystroke: KeystrokeCorrection?
    private var buffer = KeystrokeBuffer()
    private var bufferPID: pid_t?
    private var validSourceStreak = 0
    private var suppressAutoUntil: Double = 0
    private var manualTyping: ManualTypingContext?
    private var tapFailed = false
    private lazy var exceptions = Set(preferences.learnedExceptions)
    /// Decisions only, never typed text: `log show --predicate 'subsystem == "life.igorgraf.ShiftMate"'`.
    private static let log = Logger(subsystem: "life.igorgraf.ShiftMate", category: "fix")

    public init() {
        tap.onObservation = { [weak self] observation in self?.receive(observation) }
        tap.onTapFailure = { [weak self] in
            self?.tapFailed = true
            self?.gestureDiagnostic = "Наблюдатель клавиатуры остановлен"
            self?.refreshStatus()
        }
    }

    public func start() {
        tap.start()
        let center = DistributedNotificationCenter.default()
        center.addObserver(forName: Notification.Name("com.apple.Carbon.TISNotifyEnabledKeyboardInputSourcesChanged"),
                           object: nil, queue: .main) { [weak self] _ in
            self?.sources.refresh()
            self?.resetTransient()
            self?.refreshStatus()
        }
        center.addObserver(forName: Notification.Name("com.apple.Carbon.TISNotifySelectedKeyboardInputSourceChanged"),
                           object: nil, queue: .main) { [weak self] _ in
            self?.validSourceStreak = 0
        }
        refreshStatus()
    }

    public func refreshStatus() {
        if sources.english == nil || sources.russian == nil { sources.refresh() }
        if tapFailed, tap.hasListenAccess, editor.isTrusted {
            tapFailed = false
            tap.start()
        }
        let state = currentHealth()
        if state.0 != health { Self.log.notice("state: \(String(describing: state.0), privacy: .public)") }
        health = state.0
        statusText = state.1
    }

    private func currentHealth() -> (Health, String) {
        if preferences.paused { return (.paused, "Приостановлено") }
        if !editor.isTrusted { return (.needsAccessibility, "Нужен Универсальный доступ") }
        if !tap.hasListenAccess { return (.needsInputMonitoring, "Нужен Мониторинг ввода") }
        if tapFailed { return (.tapFailed, "Нет доступа к событиям клавиатуры") }
        if sources.english == nil || sources.russian == nil { return (.noLayouts, "Добавьте английскую и русскую раскладки") }
        if editor.secureInput {
            let owner = editor.secureInputOwner()
            return (.secureInput, owner.map { "Ввод закрыт программой «\($0)»" } ?? "Включён защищённый ввод macOS")
        }
        if !preferences.autoEnabled { return (.manualOnly, "Работает по двойному Shift") }
        return (.working, lexicon.healthy ? "Работает" : "Работает; словарь macOS недоступен")
    }

    public func togglePause() {
        preferences.paused.toggle()
        resetTransient()
        refreshStatus()
    }

    public func resetTransient() {
        detector.cancel()
        lastCorrection = nil
        lastKeystroke = nil
        buffer.reset(boundaryKnown: true)
        validSourceStreak = 0
        manualTyping = nil
        tap.revision.advance()
    }

    /// The person moved to another app: start clean and make its text fields readable.
    public func appActivated(_ app: NSRunningApplication) {
        resetTransient()
        if app.bundleIdentifier != Bundle.main.bundleIdentifier { editor.wakeAccessibility(of: app) }
        refreshStatus()
    }

    public func requestPermissions() {
        if !tap.hasListenAccess { _ = tap.requestListenAccess() }
        if !editor.isTrusted {
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
        } else if !CGPreflightPostEventAccess() {
            _ = CGRequestPostEventAccess()
        }
        refreshStatus()
    }

    public func activeExternalBundle() -> String? {
        lastExternalApp?.bundleIdentifier
    }

    public func toggleGlobalAuto() {
        preferences.autoEnabled.toggle()
        resetTransient()
        refreshStatus()
    }

    public func autoAllowedForExternalApp() -> Bool {
        activeExternalBundle().map(preferences.autoAllowed(in:)) ?? false
    }

    public func toggleAutoForExternalApp() {
        guard let bundle = activeExternalBundle() else { return }
        var on = preferences.autoOnApps
        var off = preferences.autoOffApps
        if preferences.autoAllowed(in: bundle) {
            on.remove(bundle); off.insert(bundle)
        } else {
            off.remove(bundle); on.insert(bundle)
            var excluded = preferences.excludedApps
            excluded.remove(bundle)
            preferences.excludedApps = excluded
            preferences.autoEnabled = true
        }
        preferences.autoOnApps = on
        preferences.autoOffApps = off
        resetTransient()
        refreshStatus()
    }

    public func toggleExclusionForExternalApp() {
        guard let bundle = activeExternalBundle() else { return }
        var set = preferences.excludedApps
        if set.contains(bundle) { set.remove(bundle) } else { set.insert(bundle) }
        preferences.excludedApps = set
        resetTransient()
    }

    public var learnedCount: Int { exceptions.count }

    public func forgetLearned() {
        preferences.learnedExceptions = []
        exceptions = []
    }

    private func learn(_ typed: String) {
        let word = typed.lowercased()
        guard !exceptions.contains(word) else { return }
        exceptions.insert(word)
        preferences.learnedExceptions = preferences.learnedExceptions + [word]
    }

    public var loginItemStatus: SMAppService.Status { SMAppService.mainApp.status }
    public func toggleLoginItem() throws {
        if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
        else { try SMAppService.mainApp.register() }
    }

    private func receive(_ event: KeyObservation) {
        if let app = NSWorkspace.shared.frontmostApplication,
           app.bundleIdentifier != Bundle.main.bundleIdentifier {
            lastExternalApp = app
        }
        guard !preferences.paused else { resetTransient(); return }
        switch event.kind {
        case .shift(let side, let isDown):
            if detector.shift(side, isDown: isDown, at: event.time) {
                gestureDiagnostic = "Двойной Shift распознан; проверка поля…"
                // Let editors finish their own Shift handling (some select a word on this gesture).
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.030) { [weak self] in
                    Task { @MainActor in await self?.manualCorrection(expectedRevision: event.revision) }
                }
            } else if !isDown {
                gestureDiagnostic = "Shift виден; второй короткий Shift пока не распознан"
            }
        case .keyDown:
            detector.cancel()
            lastCorrection = nil
            lastKeystroke = nil
            trackManualTyping(event)
            feedBuffer(event)
        case .scroll:
            detector.cancel()
            lastCorrection = nil
            manualTyping = nil
        case .pointer:
            detector.cancel()
            lastCorrection = nil
            lastKeystroke = nil
            manualTyping = nil
            buffer.reset(boundaryKnown: true)
            validSourceStreak = 0
        case .invalidate:
            detector.cancel()
            lastCorrection = nil
            lastKeystroke = nil
            manualTyping = nil
            buffer.reset(boundaryKnown: false)
        }
    }

    // MARK: - Typing memory and automatic fixes

    private func feedBuffer(_ event: KeyObservation) {
        guard !editor.secureInput, let app = NSWorkspace.shared.frontmostApplication else {
            buffer.reset(boundaryKnown: false); return
        }
        if bufferPID != app.processIdentifier {
            buffer.reset(boundaryKnown: true)
            validSourceStreak = 0
            bufferPID = app.processIdentifier
        }
        let flags = event.flags
        guard !flags.contains(.maskCommand), !flags.contains(.maskControl), !flags.contains(.maskAlternate),
              !event.repeatKey else {
            buffer.reset(boundaryKnown: false); return
        }
        switch event.keyCode {
        case 49: // Space ends a word.
            guard let token = buffer.space(at: event.time) else { return }
            considerAuto(token, bundle: app.bundleIdentifier, revision: event.revision)
        case 36, 76: // Return and Enter: a new line or a sent message.
            buffer.reset(boundaryKnown: true)
        case 48, 53: // Tab and Escape usually move to another field.
            buffer.reset(boundaryKnown: true)
            validSourceStreak = 0
        case 51:
            buffer.backspace()
        default:
            let shifted = flags.contains(.maskShift)
            let capsLocked = flags.contains(.maskAlphaShift)
            guard let source = sources.language(ofID: sources.currentID()),
                  sources.character(keyCode: event.keyCode, shifted: shifted, capsLocked: capsLocked, source: source) != nil else {
                buffer.reset(boundaryKnown: false); return
            }
            buffer.type(KeyStroke(keyCode: event.keyCode, shifted: shifted, capsLocked: capsLocked), source: source, at: event.time)
        }
    }

    private func considerAuto(_ token: TypedToken, bundle: String?, revision: UInt64) {
        let target: ScriptLanguage = token.source == .english ? .russian : .english
        guard let typed = sources.mapping.text(for: token.strokes, in: token.source),
              let converted = sources.mapping.text(for: token.strokes, in: target) else {
            validSourceStreak = 0; return
        }
        Self.log.info("word: \(token.strokes.count) keys, boundary=\(token.boundaryKnown), app=\(bundle ?? "?", privacy: .public)")
        let allowed = token.boundaryKnown && eventNow() > suppressAutoUntil && bundle.map(preferences.autoAllowed(in:)) == true
        if allowed, AutoSwitchPolicy.shouldConvert(typed: typed, converted: converted, source: token.source, lexicon: lexicon,
                                                   validSourceStreak: validSourceStreak, exceptions: exceptions) {
            let blind = bundle.map(preferences.autoOnApps.contains) == true
                || AutoSwitchPolicy.certainWithoutReading(converted: converted, target: target, lexicon: lexicon)
            Task { @MainActor [weak self] in
                _ = await self?.keystrokeCorrection(typed: typed, replacement: converted, target: target, trailingSpace: true,
                                                    revision: revision, automatic: true, blindAllowed: blind, alreadyBusy: false)
            }
            return
        }
        if let letters = AutoSwitchPolicy.letters(of: typed, language: token.source), letters.count >= 2,
           lexicon.verdict(letters.lowercased(), language: token.source) == .accepted {
            validSourceStreak += 1
        } else {
            validSourceStreak = 0
        }
    }

    /// Retypes the word in the other layout. `blindAllowed` lets it act where the field cannot be read;
    /// a double Shift always may, an automatic fix only for a certain word or in apps the person switched it on for.
    @MainActor
    private func keystrokeCorrection(typed: String, replacement: String, target: ScriptLanguage, trailingSpace: Bool,
                                     revision: UInt64, automatic: Bool, blindAllowed: Bool, alreadyBusy: Bool) async -> Bool {
        guard alreadyBusy || !busy, availableForCorrection(), tap.revision.get() == revision,
              let sourceBefore = sources.currentID() else { return false }
        if !alreadyBusy { busy = true }
        defer { if !alreadyBusy { busy = false } }

        var probe = editor.probe(expecting: typed, spaceMayFollow: trailingSpace)
        if probe == .mismatch {
            // A browser may still be showing the text from a moment ago: look once more.
            try? await Task.sleep(nanoseconds: 50_000_000)
            guard tap.revision.get() == revision else { return false }
            probe = editor.probe(expecting: typed, spaceMayFollow: trailingSpace)
        }
        Self.log.notice("fix: automatic=\(automatic) probe=\(String(describing: probe), privacy: .public)")
        var typed = typed, replacement = replacement
        switch probe {
        case .matches, .behind:
            break
        case .capitalized:
            typed = CaretProbe.capitalizingFirst(typed)
            replacement = CaretProbe.capitalizingFirst(replacement)
        case .unavailable:
            guard blindAllowed else {
                if automatic { fieldDiagnostic = "Автозамена пропущена: программа не показывает текст поля, а слово слишком короткое или его нет в словаре. Нажми Shift дважды." }
                return false
            }
        case .mismatch:
            if !automatic { fieldDiagnostic = "В поле не то слово, которое было набрано" }
            return false
        case .secure, .notText:
            return false
        }

        let suffix = trailingSpace ? " " : ""
        let posted = KeystrokeWriter.replace(deleting: typed.count + suffix.count, typing: replacement + suffix) { [weak self] in
            guard let self else { return false }
            return !self.preferences.paused && !self.editor.secureInput && self.tap.revision.get() == revision
        }
        Self.log.notice("fix: posted=\(posted)")
        guard posted else {
            if !automatic { statusText = "macOS не дала напечатать исправление" }
            return false
        }
        let switched = sources.select(target)
        lastCorrection = nil
        lastKeystroke = KeystrokeCorrection(typed: typed, replacement: replacement, trailingSpace: trailingSpace,
                                            sourceBefore: sourceBefore, revision: revision,
                                            expiresAt: eventNow() + 10, automatic: automatic)
        buffer.reset(boundaryKnown: trailingSpace)
        validSourceStreak = 0
        manualTyping = nil
        fieldDiagnostic = "Способ: набор клавишами\nПроверка поля: \(probe)"
        gestureDiagnostic = automatic ? "Автозамена сработала" : "Двойной Shift распознан; слово набрано заново"
        statusText = !switched ? "Слово исправлено, раскладка не переключилась"
            : (automatic ? "Автоматически исправлено" : "Слово исправлено")
        onCorrection?(automatic)
        return true
    }

    /// Double Shift in a field that cannot be read or refuses a safe replacement.
    @MainActor
    private func keystrokeFallback(expectedRevision: UInt64, mustMatch: String? = nil) async -> Bool {
        guard let token = buffer.current(at: eventNow(), maxAge: 30) else { return false }
        let target: ScriptLanguage = token.source == .english ? .russian : .english
        guard let typed = sources.mapping.text(for: token.strokes, in: token.source),
              let converted = sources.mapping.text(for: token.strokes, in: target),
              typed != converted, mustMatch == nil || mustMatch == typed else { return false }
        return await keystrokeCorrection(typed: typed, replacement: converted, target: target,
                                         trailingSpace: token.followedBySpace, revision: expectedRevision,
                                         automatic: false, blindAllowed: true, alreadyBusy: true)
    }

    // MARK: - Double Shift

    @MainActor
    private func manualCorrection(expectedRevision: UInt64) async {
        guard !busy else { gestureDiagnostic = "Двойной Shift распознан; предыдущая проверка ещё идёт"; return }
        guard availableForCorrection() else { gestureDiagnostic = "Двойной Shift распознан; доступ или раскладка недоступны"; return }
        guard tap.revision.get() == expectedRevision else {
            gestureDiagnostic = "Двойной Shift распознан; после него изменился ввод"; return
        }
        if let bundle = NSWorkspace.shared.frontmostApplication?.bundleIdentifier, preferences.excludedApps.contains(bundle) {
            gestureDiagnostic = "Двойной Shift распознан; ShiftMate выключен в этой программе"; return
        }
        busy = true
        defer { busy = false }

        if let prior = lastKeystroke {
            lastKeystroke = nil
            if eventNow() <= prior.expiresAt, prior.revision == expectedRevision {
                let suffix = prior.trailingSpace ? " " : ""
                let posted = KeystrokeWriter.replace(deleting: prior.replacement.count + suffix.count,
                                                     typing: prior.typed + suffix) { [weak self] in
                    guard let self else { return false }
                    return !self.preferences.paused && !self.editor.secureInput && self.tap.revision.get() == expectedRevision
                }
                if posted {
                    _ = sources.selectID(prior.sourceBefore)
                    if prior.automatic { learn(prior.typed) }
                    buffer.reset(boundaryKnown: prior.trailingSpace)
                    validSourceStreak = 0
                    suppressAutoUntil = eventNow() + 3
                    statusText = prior.automatic ? "Отменено; это слово больше не трогаю" : "Исправление отменено"
                } else {
                    statusText = "Не удалось отменить"
                }
                return
            }
        }

        fieldDiagnostic = "Проверяется текущее поле"
        guard let snapshot = editor.snapshot(requireCaret: false) else {
            if await keystrokeFallback(expectedRevision: expectedRevision) { return }
            fieldDiagnostic = editor.diagnosticSummary()
            gestureDiagnostic = "Двойной Shift распознан; поле не читается, а набранное слово уже неизвестно"
            statusText = "Наберите слово и сразу нажмите двойной Shift"; return
        }
        if let prior = lastCorrection {
            lastCorrection = nil
            if eventNow() <= prior.expiresAt, prior.revision == expectedRevision,
               editor.stillMatches(prior.original, expectedText: prior.correctedValue, caret: prior.caret) {
                let undoRange = NSRange(location: prior.wordRange.location, length: (prior.correctedWord as NSString).length)
                let started = eventNow()
                let outcome = await editor.replace(snapshot, range: undoRange, with: prior.originalWord,
                                             stillValid: { [weak self] in
                    guard let self else { return false }
                    return !self.preferences.paused && self.tap.revision.get() == expectedRevision && self.eventNow() - started < 0.900
                })
                fieldDiagnostic = "Способ: \(editor.lastWriter)\nРезультат: \(editor.lastEditFailure)"
                if case .completed = outcome {
                    if tap.revision.get() == expectedRevision, editor.stillMatches(snapshot, expectedText: prior.original.value, caret: prior.original.selection.length > 0 ? NSMaxRange(prior.wordRange) : prior.original.selection.location) {
                        _ = sources.selectID(prior.sourceBefore)
                    }
                    statusText = "Исправление отменено"
                } else { statusText = "Не удалось безопасно отменить" }
                return
            }
            // An existing undo record that no longer matches must never target a different word.
            statusText = "Контекст отмены изменился"
            return
        }
        let candidate: WordCandidate?
        if snapshot.selection.length > 0 {
            candidate = CandidateScanner.scanSelection(
                value: snapshot.value,
                range: NSRange(location: snapshot.selection.location, length: snapshot.selection.length),
                mapping: sources.mapping)
        } else {
            let visible = CandidateScanner.scan(value: snapshot.value, caretUTF16: snapshot.selection.location, mapping: sources.mapping)
            if let visible, let history = manualTyping, history.matches(snapshot) {
                candidate = history.word.recoveredCandidate(visible: visible, value: snapshot.value,
                    caret: snapshot.selection.location, mapping: sources.mapping, at: eventNow()) ?? visible
            } else {
                candidate = visible
            }
        }
        guard let candidate,
              let originalSource = sources.currentID() else {
            if snapshot.selection.length == 0, await keystrokeFallback(expectedRevision: expectedRevision) { return }
            fieldDiagnostic = editor.diagnosticSummary()
            gestureDiagnostic = "Двойной Shift распознан; выбранный текст не распознан"
            statusText = "Выделение или слово не подходит для преобразования"; return
        }
        gestureDiagnostic = "Двойной Shift распознан; текст и раскладка определены"
        let outcome = await perform(snapshot: snapshot, candidate: candidate, originalSource: originalSource,
                                    expectedRevision: expectedRevision)
        if case .noChange = outcome, snapshot.selection.length == 0,
           await keystrokeFallback(expectedRevision: expectedRevision, mustMatch: candidate.original) { return }
    }

    @MainActor
    private func perform(snapshot: TextSnapshot, candidate: WordCandidate, originalSource: String,
                         expectedRevision: UInt64) async -> EditOutcome {
        let started = eventNow()
        let outcome = await editor.replace(snapshot, range: candidate.range, with: candidate.replacement,
                                     stillValid: { [weak self] in
                                         guard let self else { return false }
                                         return !self.preferences.paused && !self.preferences.excludedApps.contains(snapshot.bundleID) &&
                                             self.tap.revision.get() == expectedRevision && self.eventNow() - started < 0.900 &&
                                             self.sources.currentID() == originalSource
                                     })
        fieldDiagnostic = "Способ: \(editor.lastWriter)\nРезультат: \(editor.lastEditFailure)\n" + editor.diagnosticSummary()
        switch outcome {
        case .completed(let caret):
            gestureDiagnostic = "Двойной Shift распознан; текст заменён"
            buffer.reset(boundaryKnown: candidate.trailingSpace)
            validSourceStreak = 0
            let corrected = (snapshot.value as NSString).replacingCharacters(in: candidate.range, with: candidate.replacement)
            guard tap.revision.get() == expectedRevision, !preferences.paused,
                  editor.stillMatches(snapshot, expectedText: corrected, caret: caret) else {
                lastCorrection = nil
                statusText = "Текст исправлен; ввод уже продолжен"
                onCorrection?(false)
                return outcome
            }
            let correctionID = UUID()
            lastCorrection = LastCorrection(id: correctionID, original: snapshot, wordRange: candidate.range,
                                            originalWord: candidate.original, correctedWord: candidate.replacement,
                                            correctedValue: corrected, caret: caret, sourceBefore: originalSource,
                                            revision: expectedRevision, expiresAt: eventNow() + 10)
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
                if self?.lastCorrection?.id == correctionID { self?.lastCorrection = nil }
            }
            statusText = sources.select(candidate.target) ? "Слово исправлено" : "Слово исправлено, раскладка не переключилась"
            manualTyping = nil
            onCorrection?(false)
        case .noChange:
            gestureDiagnostic = "Двойной Shift распознан; поле отказало в безопасной замене"
            statusText = "Это поле не поддерживает безопасную замену"
        case .uncertain:
            gestureDiagnostic = "Двойной Shift распознан; результат поля неизвестен"
            lastCorrection = nil
            statusText = "Не удалось проверить результат; проверьте слово"
        case .partial:
            gestureDiagnostic = "Двойной Shift распознан; текст изменён, курсор не подтверждён"
            lastCorrection = nil
            statusText = "Слово изменено; проверьте курсор"
        }
        return outcome
    }

    private func trackManualTyping(_ event: KeyObservation) {
        guard !editor.secureInput, !event.repeatKey,
              !event.flags.contains(.maskCommand), !event.flags.contains(.maskAlternate),
              !event.flags.contains(.maskControl),
              let snapshot = editor.snapshot(classifyWebContent: false),
              !preferences.excludedApps.contains(snapshot.bundleID),
              snapshot.selection.length == 0 else { manualTyping = nil; return }
        let source: ScriptLanguage
        let inputID = sources.currentID()
        if inputID == sources.english?.id { source = .english }
        else if inputID == sources.russian?.id { source = .russian }
        else { manualTyping = nil; return }

        if var history = manualTyping {
            guard history.matches(snapshot) else { manualTyping = nil; return }
            history.word.observe(value: snapshot.value, caret: snapshot.selection.location)
            if event.keyCode == 49 {
                history.word.space(at: event.time)
                manualTyping = history
                return
            }
            guard let character = sources.character(keyCode: event.keyCode,
                shifted: event.flags.contains(.maskShift),
                capsLocked: event.flags.contains(.maskAlphaShift), source: source),
                  history.word.append(character, source: source, at: event.time) else {
                manualTyping = nil; return
            }
            history.word.observe(value: snapshot.value, caret: snapshot.selection.location)
            manualTyping = history
            scheduleManualObservation(revision: event.revision)
        } else {
            guard let character = sources.character(keyCode: event.keyCode,
                shifted: event.flags.contains(.maskShift),
                capsLocked: event.flags.contains(.maskAlphaShift), source: source),
                  source == .english ? character.isBasicLatinLetter : character.isRussianLetter else { return }
            var history = ManualTypingContext(pid: snapshot.pid, element: snapshot.element)
            guard history.word.append(character, source: source, at: event.time) else { return }
            history.word.observe(value: snapshot.value, caret: snapshot.selection.location)
            manualTyping = history
            scheduleManualObservation(revision: event.revision)
        }
    }

    private func scheduleManualObservation(revision: UInt64) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.030) { [weak self] in
            guard let self, self.tap.revision.get() == revision,
                  var history = self.manualTyping,
                  let snapshot = self.editor.snapshot(classifyWebContent: false),
                  history.matches(snapshot), snapshot.selection.length == 0 else { return }
            history.word.observe(value: snapshot.value, caret: snapshot.selection.location)
            self.manualTyping = history
        }
    }

    private func availableForCorrection() -> Bool {
        !preferences.paused && editor.isTrusted && !editor.secureInput && sources.english != nil && sources.russian != nil
    }

    private func eventNow() -> Double { ProcessInfo.processInfo.systemUptime }
}
