import Foundation

struct VerifiedFieldState: Equatable {
    let value: String
    let selection: NSRange
    let selectedText: String?
}

struct VerifiedEditResult {
    let outcome: EditOutcome
    let detail: String
}

/// One selection request, one text write, then read-only verification. Browser AX
/// getters read a cached renderer tree: a successful setter is not a commit barrier.
/// Dependencies are injectable so delayed IPC and user-input races can be tested.
@MainActor
struct VerifiedEditTransaction {
    let read: () -> VerifiedFieldState?
    let select: (NSRange) -> Bool
    /// False means no text-write request was submitted. Never retry a submitted write.
    let write: (String) -> Bool
    let valid: () -> Bool
    var now: () -> Double = { ProcessInfo.processInfo.systemUptime }
    var pause: () async -> Void = { try? await Task.sleep(nanoseconds: 15_000_000) }
    var phaseTimeout: Double = 0.250

    func run(original: VerifiedFieldState, range: NSRange, replacement: String,
             caret: Int, canSelect: Bool) async -> VerifiedEditResult {
        func result(_ outcome: EditOutcome, _ detail: String) -> VerifiedEditResult {
            VerifiedEditResult(outcome: outcome, detail: detail)
        }
        let length = (original.value as NSString).length
        guard range.location >= 0, range.length > 0, range.location <= length,
              range.length <= length - range.location,
              valid(), let before = read(), before.value == original.value,
              before.selection == original.selection else {
            return result(.noChange, "Поле или ввод изменились до выделения")
        }
        let oldText = (original.value as NSString).substring(with: range)
        let expected = (original.value as NSString).replacingCharacters(in: range, with: replacement)
        guard caret >= 0, caret <= (expected as NSString).length else {
            return result(.noChange, "Позиция курсора вне текста")
        }
        if before.selection != range {
            guard canSelect, valid(), select(range) else {
                return result(.noChange, "Поле отказало в установке выделения")
            }
        }
        let selectionDeadline = now() + phaseTimeout
        while true {
            guard valid(), let state = read(), state.value == original.value else {
                return result(.noChange, "Поле или ввод изменились во время выделения")
            }
            if state.selection == range && state.selectedText == oldText { break }
            // Only the old selection and the requested selection can belong to us.
            guard state.selection == original.selection || state.selection == range else {
                return result(.noChange, "Выделение изменилось во время проверки")
            }
            guard now() < selectionDeadline else {
                return result(.noChange, "Поле не подтвердило выбранный диапазон и текст")
            }
            await pause()
        }
        // Fresh validation immediately before dispatching text, including user input
        // observed on the independent event-tap thread while AX reads were in flight.
        guard valid(), let selected = read(), selected.value == original.value,
              selected.selection == range, selected.selectedText == oldText, valid() else {
            return result(.noChange, "Контекст изменился перед записью")
        }
        guard write(replacement) else {
            return result(.noChange, "Текстовый ввод не был отправлен; проверьте доступ и отпустите модификаторы")
        }
        let writeDeadline = now() + phaseTimeout
        while true {
            guard valid(), let after = read() else {
                return result(.uncertain, "Запись отправлена; контекст изменился до подтверждения результата")
            }
            if after.value == expected { break }
            guard after.value == original.value, now() < writeDeadline else {
                return result(.uncertain, "Запись отправлена; поле не подтвердило новый текст")
            }
            await pause()
        }
        guard valid(), let committed = read(), committed.value == expected else {
            return result(.partial, "Текст изменён; контекст сменился до проверки курсора")
        }
        let caretRange = NSRange(location: caret, length: 0)
        if committed.selection == caretRange { return result(.completed(caret: caret), "Текст и курсор подтверждены") }
        guard canSelect, valid(), select(caretRange) else {
            return result(.partial, "Текст изменён; поле не приняло позицию курсора")
        }
        let caretDeadline = now() + phaseTimeout
        while true {
            guard valid(), let after = read(), after.value == expected else {
                return result(.partial, "Текст изменён; контекст сменился при проверке курсора")
            }
            if after.selection == caretRange { return result(.completed(caret: caret), "Текст и курсор подтверждены") }
            guard now() < caretDeadline else {
                return result(.partial, "Текст изменён; позиция курсора не подтверждена")
            }
            await pause()
        }
    }
}
