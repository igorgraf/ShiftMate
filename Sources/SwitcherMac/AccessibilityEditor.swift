import AppKit
import ApplicationServices
import Carbon
import IOKit
import SwitcherCore

public enum EditOutcome {
    case completed(caret: Int)
    case noChange
    case uncertain
    case partial
}

public struct TextSnapshot {
    public let pid: pid_t
    public let element: AXUIElement
    public let value: String
    public let selection: CFRange
    public let bundleID: String
    public let isWebContent: Bool
}

/// What the field shows right before the caret, compared with what was just typed.
public enum CaretProbe: Equatable {
    /// The typed word is there.
    case matches
    /// The typed word is there and macOS made its first letter a capital.
    case capitalized
    /// The field has not caught up with the keys yet (browsers answer from a cached copy).
    case behind
    /// Something else is there: the app changed the word or the caret moved.
    case mismatch
    /// The field cannot be read at all.
    case unavailable
    /// A password field.
    case secure
    /// The keyboard focus is on a list, a button or another control where Backspace is a command, not editing.
    case notText

    /// Pure comparison, separated from Accessibility so it can be tested.
    public static func compare(beforeCaret text: String, typed: String, spaceMayFollow: Bool) -> CaretProbe {
        if text.hasSuffix(typed) || (spaceMayFollow && text.hasSuffix(typed + " ")) { return .matches }
        let sentence = capitalizingFirst(typed)
        if sentence != typed, text.hasSuffix(sentence) || (spaceMayFollow && text.hasSuffix(sentence + " ")) { return .capitalized }
        if text.isEmpty { return .behind }
        let characters = Array(typed)
        for length in stride(from: characters.count - 1, through: 1, by: -1) where text.hasSuffix(String(characters[..<length])) {
            return .behind
        }
        return .mismatch
    }

    public static func capitalizingFirst(_ word: String) -> String {
        word.prefix(1).uppercased() + word.dropFirst()
    }
}

public final class AccessibilityEditor {
    public init() {}

    /// Controls where Backspace deletes an item (a message, a file, a layer) instead of a character.
    private static let commandRoles: Set<String> = [
        "AXTable", "AXOutline", "AXList", "AXRow", "AXCell", "AXGrid", "AXBrowser", "AXColumn", "AXCollection",
        "AXButton", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXMenuButton", "AXMenu", "AXMenuItem", "AXMenuBar",
        "AXImage", "AXSlider", "AXTabGroup", "AXToolbar", "AXLayoutArea", "AXScrollArea", "AXSplitGroup", "AXCanvas"
    ]
    private var wokenApps: Set<pid_t> = []

    /// Electron apps build their accessibility tree only when asked. Without it their
    /// text fields cannot be read, so ask once per app; other apps ignore the request.
    public func wakeAccessibility(of app: NSRunningApplication) {
        let pid = app.processIdentifier
        guard isTrusted, !wokenApps.contains(pid) else { return }
        wokenApps.insert(pid)
        if wokenApps.count > 256 { wokenApps = [pid] }
        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(element, 0.05)
        AXUIElementSetAttributeValue(element, "AXManualAccessibility" as CFString, kCFBooleanTrue)
    }

    /// The app that keeps macOS Secure Input on, which hides all typing from ShiftMate.
    public func secureInputOwner() -> String? {
        let root = IORegistryGetRootEntry(kIOMainPortDefault)
        defer { IOObjectRelease(root) }
        guard let users = IORegistryEntryCreateCFProperty(root, "IOConsoleUsers" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? [[String: Any]] else { return nil }
        for user in users {
            guard let pid = user["kCGSSessionSecureInputPID"] as? Int else { continue }
            return NSRunningApplication(processIdentifier: pid_t(pid))?.localizedName ?? "процесс \(pid)"
        }
        return nil
    }

    /// Reads only the few characters before the caret, never the whole field.
    public func probe(expecting typed: String, spaceMayFollow: Bool) -> CaretProbe {
        if secureInput { return .secure }
        guard isTrusted else { return .unavailable }
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.04)
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &raw) == .success,
              let raw, CFGetTypeID(raw) == AXUIElementGetTypeID() else { return .unavailable }
        let element = unsafeBitCast(raw, to: AXUIElement.self)
        AXUIElementSetMessagingTimeout(element, 0.04)
        if string(element, kAXSubroleAttribute as CFString) == (kAXSecureTextFieldSubrole as String) { return .secure }
        if let role = string(element, kAXRoleAttribute as CFString), Self.commandRoles.contains(role) { return .notText }
        guard let selection = rangeValue(element), selection.location >= 0 else { return .unavailable }
        guard selection.length == 0 else { return .mismatch }
        let wanted = (typed as NSString).length + (spaceMayFollow ? 1 : 0)
        let start = max(0, selection.location - wanted)
        let length = selection.location - start
        guard length > 0 else { return .behind }
        var cfRange = CFRange(location: start, length: length)
        var text: String?
        if let parameter = AXValueCreate(.cfRange, &cfRange) {
            var result: CFTypeRef?
            if AXUIElementCopyParameterizedAttributeValue(element, kAXStringForRangeParameterizedAttribute as CFString,
                                                          parameter, &result) == .success,
               let result, CFGetTypeID(result) == CFStringGetTypeID() {
                text = result as? String
            }
        }
        if text == nil, let value = string(element, kAXValueAttribute as CFString),
           (value as NSString).length <= 4096, selection.location <= (value as NSString).length {
            text = (value as NSString).substring(with: NSRange(location: start, length: length))
        }
        guard let text else { return .unavailable }
        return CaretProbe.compare(beforeCaret: text, typed: typed, spaceMayFollow: spaceMayFollow)
    }
    public private(set) var lastEditFailure = "Нет данных о последнем отказе"
    public private(set) var lastWriter = "Не выбран"

    public var isTrusted: Bool { AXIsProcessTrusted() }
    public var secureInput: Bool { IsSecureEventInputEnabled() }

    /// Metadata only. Never includes AXValue, selected text, or user-entered content.
    public func diagnosticSummary() -> String {
        guard isTrusted else { return "Универсальный доступ: нет" }
        guard !secureInput else { return "Защищённый ввод macOS: включён" }
        guard let app = NSWorkspace.shared.frontmostApplication else { return "Нет активного приложения" }
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.05)
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &raw) == .success,
              let raw, CFGetTypeID(raw) == AXUIElementGetTypeID() else { return "Активное текстовое поле недоступно" }
        let element = unsafeBitCast(raw, to: AXUIElement.self)
        AXUIElementSetMessagingTimeout(element, 0.05)
        var elementPID: pid_t = 0
        guard AXUIElementGetPid(element, &elementPID) == .success,
              elementPID == app.processIdentifier else { return "Фокус принадлежит другому приложению" }
        var attributeNames: CFArray?
        let attributes = AXUIElementCopyAttributeNames(element, &attributeNames) == .success
            ? (attributeNames as? [String] ?? []) : []
        let selected = rangeValue(element)
        let role = string(element, kAXRoleAttribute as CFString) ?? "неизвестен"
        let subrole = string(element, kAXSubroleAttribute as CFString) ?? "—"
        let valueAvailable = attributes.contains(kAXValueAttribute as String)
        let selectedTextWritable = canSet(element, kAXSelectedTextAttribute as CFString)
        let rangeWritable = canSet(element, kAXSelectedTextRangeAttribute as CFString)
        let selectionDescription = selected.map { "\($0.length) символов" } ?? "недоступно"
        let yes: (Bool) -> String = { $0 ? "да" : "нет" }
        return "Приложение: \(app.localizedName ?? app.bundleIdentifier ?? "неизвестно")\n" +
               "Тип поля: \(role) / \(subrole)\n" +
               "Выделение: \(selectionDescription)\n" +
               "Текст поля доступен: \(yes(valueAvailable))\n" +
               "Замена выделения разрешена: \(yes(selectedTextWritable))\n" +
               "Изменение диапазона разрешено: \(yes(rangeWritable))"
    }

    public func snapshot(requireCaret: Bool = true, classifyWebContent: Bool = true) -> TextSnapshot? {
        guard isTrusted, !secureInput, let app = NSWorkspace.shared.frontmostApplication,
              let bundle = app.bundleIdentifier, bundle != Bundle.main.bundleIdentifier else { return nil }
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.05)
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &raw) == .success,
              let raw, CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        let element = unsafeBitCast(raw, to: AXUIElement.self)
        AXUIElementSetMessagingTimeout(element, 0.05)
        var elementPID: pid_t = 0
        guard AXUIElementGetPid(element, &elementPID) == .success, elementPID == app.processIdentifier else { return nil }
        guard let role = string(element, kAXRoleAttribute as CFString),
              string(element, kAXSubroleAttribute as CFString) != (kAXSecureTextFieldSubrole as String),
              [kAXTextFieldRole as String, kAXTextAreaRole as String, kAXComboBoxRole as String].contains(role) else { return nil }
        guard let selection = range(element), (!requireCaret || selection.length == 0),
              let value = string(element, kAXValueAttribute as CFString),
              (value as NSString).length <= 4096,
              selection.location >= 0, selection.length >= 0,
              selection.location <= (value as NSString).length,
              selection.length <= (value as NSString).length - selection.location else { return nil }
        return TextSnapshot(pid: elementPID, element: element, value: value, selection: selection, bundleID: bundle,
                            isWebContent: classifyWebContent && hasWebAncestor(element))
    }

    @MainActor
    public func replace(_ original: TextSnapshot, range replacementRange: NSRange,
                        with replacement: String, stillValid: @escaping () -> Bool) async -> EditOutcome {
        lastEditFailure = "Нет отказа"
        lastWriter = original.isWebContent ? "Веб-поле: проверенное выделение + текстовый ввод" : "Системная замена выделенного текста"
        guard stillValid(), isTrusted, !secureInput else {
            lastEditFailure = "Контекст устарел или включён защищённый ввод"; return .noChange
        }
        let length = (original.value as NSString).length
        guard replacementRange.location >= 0, replacementRange.length > 0,
              replacementRange.location <= length,
              replacementRange.length <= length - replacementRange.location else {
            lastEditFailure = "Диапазон не совпадает с текстом поля"; return .noChange
        }
        // Web engines can expose editable Value but not a functional SelectedText
        // setter. Use capabilities only as an editability guard; never write Value.
        guard canEditText(original) else {
            lastEditFailure = "Поле не разрешает замену выделенного текста"; return .noChange
        }
        if original.isWebContent {
            guard CGPreflightPostEventAccess() else {
                lastEditFailure = "Нет разрешения macOS на текстовый ввод"; return .noChange
            }
            guard UnicodeTextInput.events(for: replacement) != nil else {
                lastEditFailure = "Для веб-ввода нужен фрагмент без перевода строки, до 512 символов UTF-16"; return .noChange
            }
        }
        let caret = original.selection.length > 0
            ? replacementRange.location + (replacement as NSString).length
            : original.selection.location + (replacement as NSString).length - replacementRange.length
        let initial = VerifiedFieldState(value: original.value,
                                        selection: NSRange(location: original.selection.location, length: original.selection.length),
                                        selectedText: string(original.element, kAXSelectedTextAttribute as CFString))
        var writeCode: AXError?
        let transaction = VerifiedEditTransaction(
            read: { [self] in
                guard let current = snapshot(requireCaret: false, classifyWebContent: false), sameTarget(original, current) else { return nil }
                return VerifiedFieldState(value: current.value,
                                          selection: NSRange(location: current.selection.location, length: current.selection.length),
                                          selectedText: string(current.element, kAXSelectedTextAttribute as CFString))
            },
            select: { [self] range in
                guard stillValid(), isTrusted, !secureInput, focusedElementMatches(original) else { return false }
                var cfRange = CFRange(location: range.location, length: range.length)
                guard let value = AXValueCreate(.cfRange, &cfRange) else { return false }
                return AXUIElementSetAttributeValue(original.element, kAXSelectedTextRangeAttribute as CFString, value) == .success
            },
            write: { [self] text in
                guard stillValid(), isTrusted, !secureInput, focusedElementMatches(original),
                      canEditText(original) else { return false }
                if original.isWebContent {
                    return UnicodeTextInput.send(text, to: original.pid, stillValid: {
                        stillValid() && !self.secureInput && self.focusedElementMatches(original)
                    })
                }
                writeCode = AXUIElementSetAttributeValue(original.element, kAXSelectedTextAttribute as CFString, text as CFString)
                return true // Even an AX error can represent a submitted write. Verify, never replay.
            },
            valid: { [self] in stillValid() && isTrusted && !secureInput }
        )
        let report = await transaction.run(original: initial, range: replacementRange, replacement: replacement,
                                           caret: caret, canSelect: canSet(original.element, kAXSelectedTextRangeAttribute as CFString))
        lastEditFailure = report.detail
        if let writeCode { lastEditFailure += " (AX: \(writeCode.rawValue))" }
        return report.outcome
    }

    public func stillMatches(_ original: TextSnapshot, expectedText: String, caret: Int) -> Bool {
        guard let now = snapshot(classifyWebContent: false), sameTarget(original, now) else { return false }
        return now.value == expectedText && now.selection.location == caret && now.selection.length == 0
    }

    private func sameTarget(_ a: TextSnapshot, _ b: TextSnapshot) -> Bool {
        a.pid == b.pid && CFEqual(a.element, b.element)
    }

    private func focusedElementMatches(_ original: TextSnapshot) -> Bool {
        guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier == original.pid else { return false }
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.05)
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &raw) == .success,
              let raw, CFGetTypeID(raw) == AXUIElementGetTypeID() else { return false }
        return CFEqual(original.element, unsafeBitCast(raw, to: AXUIElement.self))
    }

    private func hasWebAncestor(_ element: AXUIElement) -> Bool {
        var current = element
        var visited: [AXUIElement] = []
        for _ in 0..<24 {
            if string(current, kAXRoleAttribute as CFString) == "AXWebArea" { return true }
            visited.append(current)
            var raw: CFTypeRef?
            guard AXUIElementCopyAttributeValue(current, kAXParentAttribute as CFString, &raw) == .success,
                  let raw, CFGetTypeID(raw) == AXUIElementGetTypeID() else { return false }
            let parent = unsafeBitCast(raw, to: AXUIElement.self)
            guard !visited.contains(where: { CFEqual($0, parent) }) else { return false }
            current = parent
            AXUIElementSetMessagingTimeout(current, 0.05)
        }
        return false
    }

    private func canSet(_ element: AXUIElement, _ name: CFString) -> Bool {
        var value: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(element, name, &value) == .success && value.boolValue
    }

    private func canEditText(_ snapshot: TextSnapshot) -> Bool {
        var enabled: CFTypeRef?
        if AXUIElementCopyAttributeValue(snapshot.element, kAXEnabledAttribute as CFString, &enabled) == .success,
           let enabled, CFGetTypeID(enabled) == CFBooleanGetTypeID(), CFEqual(enabled, kCFBooleanFalse) {
            return false
        }
        return canSet(snapshot.element, kAXSelectedTextAttribute as CFString) ||
            (snapshot.isWebContent && canSet(snapshot.element, kAXValueAttribute as CFString))
    }

    private func string(_ element: AXUIElement, _ name: CFString) -> String? {
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name, &raw) == .success,
              let raw, CFGetTypeID(raw) == CFStringGetTypeID() else { return nil }
        return raw as? String
    }

    private func range(_ element: AXUIElement) -> CFRange? {
        rangeValue(element)
    }

    private func rangeValue(_ element: AXUIElement) -> CFRange? {
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &raw) == .success,
              let raw, CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
        let value = unsafeBitCast(raw, to: AXValue.self)
        guard AXValueGetType(value) == .cfRange else { return nil }
        var result = CFRange(location: 0, length: 0)
        return AXValueGetValue(value, .cfRange, &result) ? result : nil
    }
}
