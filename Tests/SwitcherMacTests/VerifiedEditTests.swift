import XCTest
import AppKit
@testable import SwitcherMac

@MainActor
private final class DelayedField {
    var value = "🙂 ghbdtn "
    var selection = NSRange(location: 10, length: 0)
    var valid = true
    var readable = true
    var clock = 0.0
    var selectionDelay = 0.045
    var writeDelay = 0.060
    var ignoreWrite = false
    var writes = 0
    var selections: [NSRange] = []
    var pending: [(Double, () -> Void)] = []
    var onPause: (() -> Void)?

    func read() -> VerifiedFieldState? {
        guard readable else { return nil }
        return VerifiedFieldState(value: value, selection: selection,
                                  selectedText: (value as NSString).substring(with: selection))
    }

    var transaction: VerifiedEditTransaction {
        VerifiedEditTransaction(read: { self.read() }, select: { range in
            self.selections.append(range)
            self.pending.append((self.clock + self.selectionDelay, { self.selection = range }))
            return true
        }, write: { text in
            self.writes += 1
            if !self.ignoreWrite {
                let range = self.selection
                self.pending.append((self.clock + self.writeDelay, {
                    self.value = (self.value as NSString).replacingCharacters(in: range, with: text)
                    self.selection = NSRange(location: range.location + text.utf16.count, length: 0)
                }))
            }
            return true
        }, valid: { self.valid }, now: { self.clock }, pause: {
            self.clock += 0.015
            let ready = self.pending.filter { $0.0 <= self.clock }
            self.pending.removeAll { $0.0 <= self.clock }
            for item in ready { item.1() }
            self.onPause?()
        })
    }

    func run(canSelect: Bool = true) async -> VerifiedEditResult {
        await transaction.run(original: read()!, range: NSRange(location: 3, length: 6),
                              replacement: "привет", caret: 10, canSelect: canSelect)
    }
}

@MainActor
final class VerifiedEditTests: XCTestCase {
    func testDelayedSelectionWriteAndCaretAreAwaitedWithoutRepeatingText() async {
        let field = DelayedField()
        let result = await field.run()
        guard case .completed(let caret) = result.outcome else { return XCTFail(result.detail) }
        XCTAssertEqual(caret, 10)
        XCTAssertEqual(field.value, "🙂 привет ")
        XCTAssertEqual(field.selection, NSRange(location: 10, length: 0))
        XCTAssertEqual(field.writes, 1)
        XCTAssertEqual(field.selections, [NSRange(location: 3, length: 6), NSRange(location: 10, length: 0)])
    }

    func testPreselectedPhraseNeedsNoSelectionSetter() async {
        let field = DelayedField()
        field.value = "ghbdtn vbh"
        field.selection = NSRange(location: 0, length: 10)
        let result = await field.transaction.run(original: field.read()!, range: field.selection,
                                                 replacement: "привет мир", caret: 10, canSelect: false)
        guard case .completed = result.outcome else { return XCTFail(result.detail) }
        XCTAssertEqual(field.value, "привет мир")
        XCTAssertEqual(field.writes, 1)
        XCTAssertTrue(field.selections.isEmpty)
    }

    func testContinuedTypingDuringSelectionCancelsWrite() async {
        let field = DelayedField()
        field.onPause = { field.valid = false }
        let result = await field.run()
        guard case .noChange = result.outcome else { return XCTFail(result.detail) }
        XCTAssertEqual(field.writes, 0)
        XCTAssertEqual(field.selections.count, 1) // no stale caret restoration
    }

    func testFocusLossDuringSelectionCancelsWrite() async {
        let field = DelayedField()
        field.onPause = { field.readable = false }
        let result = await field.run()
        guard case .noChange = result.outcome else { return XCTFail(result.detail) }
        XCTAssertEqual(field.writes, 0)
    }

    func testUnconfirmedSelectionNeverWritesOrReselects() async {
        let field = DelayedField()
        field.selectionDelay = 1
        let result = await field.run()
        guard case .noChange = result.outcome else { return XCTFail(result.detail) }
        XCTAssertEqual(field.writes, 0)
        XCTAssertEqual(field.selections.count, 1)
    }

    func testIgnoredWriteIsUncertainAndNeverReplayed() async {
        let field = DelayedField()
        field.ignoreWrite = true
        let result = await field.run()
        guard case .uncertain = result.outcome else { return XCTFail(result.detail) }
        XCTAssertEqual(field.writes, 1)
        XCTAssertEqual(field.value, "🙂 ghbdtn ")
        XCTAssertTrue(result.detail.contains("новый текст"))
    }

    func testInputAfterWriteNeverTriggersRollbackOrSecondWrite() async {
        let field = DelayedField()
        field.onPause = { if field.writes > 0 { field.valid = false } }
        let result = await field.run()
        guard case .uncertain = result.outcome else { return XCTFail(result.detail) }
        XCTAssertEqual(field.writes, 1)
        XCTAssertEqual(field.selections.count, 1)
    }

    func testUnknownSelectedTextCannotBeReplaced() async {
        let field = DelayedField()
        field.selection = NSRange(location: 3, length: 6)
        var transaction = field.transaction
        transaction = VerifiedEditTransaction(read: {
            VerifiedFieldState(value: field.value, selection: field.selection, selectedText: nil)
        }, select: transaction.select, write: transaction.write, valid: transaction.valid,
           now: transaction.now, pause: transaction.pause)
        let initial = VerifiedFieldState(value: field.value, selection: field.selection, selectedText: nil)
        let result = await transaction.run(original: initial, range: field.selection, replacement: "привет", caret: 9, canSelect: true)
        guard case .noChange = result.outcome else { return XCTFail(result.detail) }
        XCTAssertEqual(field.writes, 0)
    }

    func testMissingSelectionCapabilityDoesNotWrite() async {
        let field = DelayedField()
        let result = await field.run(canSelect: false)
        guard case .noChange = result.outcome else { return XCTFail(result.detail) }
        XCTAssertEqual(field.writes, 0)
        XCTAssertTrue(field.selections.isEmpty)
    }

    func testChangedValueBeforeOperationDoesNotWrite() async {
        let field = DelayedField()
        let initial = field.read()!
        field.value = "🙂 changed"
        field.selection = NSRange(location: 10, length: 0)
        let result = await field.transaction.run(original: initial, range: NSRange(location: 3, length: 6),
                                                 replacement: "привет", caret: 10, canSelect: true)
        guard case .noChange = result.outcome else { return XCTFail(result.detail) }
        XCTAssertEqual(field.writes, 0)
    }

    func testUnicodeEventPairPreservesWholePhraseAndIsTagged() throws {
        let text = String(repeating: "привет 🙂 ", count: 30)
        let events = try XCTUnwrap(UnicodeTextInput.events(for: text))
        XCTAssertEqual(events.map(\.type), [.keyDown, .keyUp])
        for event in events {
            XCTAssertTrue(UnicodeTextInput.isOwnEvent(event))
            var count = 0
            var units = [UniChar](repeating: 0, count: 512)
            event.keyboardGetUnicodeString(maxStringLength: units.count, actualStringLength: &count, unicodeString: &units)
            XCTAssertEqual(String(utf16CodeUnits: units, count: count), text)
            // Cocoa translates keyUp.characters from the physical key even when
            // the CGEvent has Unicode data. Only keyDown dispatches insertText.
            if event.type == .keyDown { XCTAssertEqual(NSEvent(cgEvent: event)?.characters, text) }
            XCTAssertTrue(event.flags.isEmpty)
            XCTAssertNotEqual(event.getIntegerValueField(.keyboardEventKeycode), 36) // Return
            XCTAssertNotEqual(event.getIntegerValueField(.keyboardEventKeycode), 51) // Delete
        }
        XCTAssertFalse(UnicodeTextInput.isOwnEvent(try XCTUnwrap(CGEvent(source: nil))))
    }

    func testUnicodeRejectsControlCharactersAndOversizedInput() {
        for text in ["", "hello\n", "hello\t", "hello\r", String(repeating: "a", count: 513)] {
            XCTAssertNil(UnicodeTextInput.events(for: text))
        }
    }
}
