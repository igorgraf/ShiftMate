#if TYPING_TEST
import AppKit
import os

/// Test builds only (`-D TYPING_TEST`): presses real keys so the whole path can be checked in other apps.
/// The message is "bundle.id|keys"; nothing is pressed unless that app is in front. `^` is a double Shift.
enum TypingTest {
    private static let log = Logger(subsystem: "life.igorgraf.ShiftMate", category: "test")
    private static let codes: [Character: CGKeyCode] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13, "e": 14,
        "r": 15, "y": 16, "t": 17, "o": 31, "u": 32, "i": 34, "p": 35, "l": 37, "j": 38, "k": 40, "n": 45, "m": 46,
        ";": 41, "'": 39, ",": 43, ".": 47, "[": 33, "]": 30, "`": 50, " ": 49, "<": 51
    ]

    static func listen() {
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("life.igorgraf.ShiftMate.typingTest"),
                                                            object: nil, queue: .main) { note in
            guard let parts = (note.object as? String)?.split(separator: "|", maxSplits: 1).map(String.init), parts.count == 2 else { return }
            if parts[1] == "?" { inspect(bundle: parts[0]); return }
            Thread.detachNewThread { run(bundle: parts[0], keys: parts[1]) }
        }
    }

    /// Logs what an app answers about its focused field: roles and error codes, never text.
    private static func inspect(bundle: String) {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first else { return }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 1)
        let manual = AXUIElementSetAttributeValue(root, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        var raw: CFTypeRef?
        let focus = AXUIElementCopyAttributeValue(root, kAXFocusedUIElementAttribute as CFString, &raw)
        var role: CFTypeRef?, range: CFTypeRef?, value: CFTypeRef?, names: CFArray?
        var codes = "none"
        if let raw {
            let element = raw as! AXUIElement
            let started = ProcessInfo.processInfo.systemUptime
            AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role)
            let r = AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &range)
            let v = AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &value)
            AXUIElementCopyAttributeNames(element, &names)
            let took = Int((ProcessInfo.processInfo.systemUptime - started) * 1000)
            codes = "role=\(role as? String ?? "?") range=\(r.rawValue) value=\(v.rawValue) valueLength=\((value as? String)?.count ?? -1) \(took)ms"
        }
        log.notice("inspect \(bundle, privacy: .public): manual=\(manual.rawValue) focus=\(focus.rawValue) \(codes, privacy: .public)")
    }

    private static func run(bundle: String, keys: String) {
        let deadline = Date().addingTimeInterval(12)
        func front() -> Bool { DispatchQueue.main.sync { NSWorkspace.shared.frontmostApplication?.bundleIdentifier == bundle } }
        while !front() { if Date() > deadline { log.notice("test: app never came to the front"); return }; usleep(20_000) }
        usleep(150_000)
        let source = CGEventSource(stateID: .hidSystemState)
        var pressed = 0
        for key in keys {
            guard front() else { log.notice("test: app left the front after \(pressed) keys"); return }
            if key == "^" {
                usleep(250_000)
                for _ in 0..<2 {
                    for down in [true, false] {
                        let event = CGEvent(keyboardEventSource: source, virtualKey: 56, keyDown: down)
                        event?.type = .flagsChanged
                        event?.flags = down ? .maskShift : []
                        event?.post(tap: .cghidEventTap)
                        usleep(50_000)
                    }
                }
                usleep(350_000)
            } else if let code = codes[key] {
                for down in [true, false] {
                    let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)
                    event?.flags = []
                    event?.post(tap: .cghidEventTap)
                    usleep(12_000)
                }
                usleep(key == " " ? 250_000 : 30_000)
            }
            pressed += 1
        }
        log.notice("test: pressed \(pressed) keys")
    }
}
#endif
