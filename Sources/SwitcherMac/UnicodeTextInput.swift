import AppKit
import CoreGraphics

enum UnicodeTextInput {
    // Shared by the writer and the passive observer, unique to this process run.
    static let marker = Int64.random(in: 1...Int64.max)

    static func isOwnEvent(_ event: CGEvent) -> Bool {
        event.getIntegerValueField(.eventSourceUserData) == marker
    }

    static func events(for text: String) -> [CGEvent]? {
        let units = Array(text.utf16)
        guard !units.isEmpty, units.count <= 512,
              !text.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              let source = CGEventSource(stateID: .privateState) else { return nil }
        source.localEventsSuppressionInterval = 0
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false) else { return nil }
        for event in [down, up] {
            event.flags = []
            event.setIntegerValueField(.eventSourceUserData, value: marker)
            event.setIntegerValueField(.keyboardEventAutorepeat, value: 0)
            event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
        }
        return [down, up]
    }

    @MainActor
    static func send(_ text: String, to pid: pid_t, stillValid: () -> Bool) -> Bool {
        let held = CGEventSource.flagsState(.hidSystemState)
        let modifiers: CGEventFlags = [.maskShift, .maskControl, .maskAlternate, .maskCommand, .maskSecondaryFn]
        guard CGPreflightPostEventAccess(), held.intersection(modifiers).isEmpty,
              let events = events(for: text),
              NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
              stillValid() else { return false }
        // One Unicode insertion replaces the verified selection. No clipboard,
        // deletion keys, Enter, or retry. Route both halves to the original PID.
        for event in events { event.postToPid(pid) }
        return true
    }
}
