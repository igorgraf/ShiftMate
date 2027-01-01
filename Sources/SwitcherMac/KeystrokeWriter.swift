import AppKit
import CoreGraphics

/// Replaces the word that was just typed by pressing Backspace and typing the new text,
/// the way a person would. Works in any window that accepts ordinary typing, including
/// those that do not expose their text to Accessibility. Never uses the clipboard.
enum KeystrokeWriter {
    static let backspace: CGKeyCode = 51

    static func events(deleting count: Int, typing text: String) -> [CGEvent]? {
        let units = Array(text.utf16)
        guard (1...64).contains(count), !units.isEmpty, units.count <= 96,
              !text.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              let source = CGEventSource(stateID: .privateState) else { return nil }
        source.localEventsSuppressionInterval = 0
        var events: [CGEvent] = []
        for _ in 0..<count {
            for down in [true, false] {
                guard let event = CGEvent(keyboardEventSource: source, virtualKey: backspace, keyDown: down) else { return nil }
                events.append(event)
            }
        }
        var start = 0
        while start < units.count {
            let chunk = Array(units[start..<min(start + 16, units.count)])
            for down in [true, false] {
                guard let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down) else { return nil }
                event.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: chunk)
                events.append(event)
            }
            start += 16
        }
        for event in events {
            event.flags = []
            event.setIntegerValueField(.eventSourceUserData, value: UnicodeTextInput.marker)
            event.setIntegerValueField(.keyboardEventAutorepeat, value: 0)
        }
        return events
    }

    /// Posts to wherever the keyboard focus is, so the keys land in the same field as the
    /// person's own typing (a Spotlight-style panel included).
    @MainActor
    static func replace(deleting count: Int, typing text: String, stillValid: () -> Bool) -> Bool {
        let held = CGEventSource.flagsState(.hidSystemState)
        let blocking: CGEventFlags = [.maskControl, .maskAlternate, .maskCommand]
        guard CGPreflightPostEventAccess(), held.intersection(blocking).isEmpty,
              let events = events(deleting: count, typing: text), stillValid() else { return false }
        for event in events {
            event.post(tap: .cgSessionEventTap)
            usleep(700)
        }
        return true
    }
}
