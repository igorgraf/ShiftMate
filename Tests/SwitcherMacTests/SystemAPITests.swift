import XCTest
import SwitcherMac
import SwitcherCore

final class SystemAPITests: XCTestCase {
    func testInstalledKeyboardPairAndLiveMapping() throws {
        let sources = InputSourceService()
        guard let english = sources.english, let russian = sources.russian else {
            throw XCTSkip("An English and a Russian layout are not enabled on this Mac")
        }
        XCTAssertFalse(english.id.isEmpty)
        XCTAssertFalse(russian.id.isEmpty)
        XCTAssertEqual(sources.mapping.convert("ghbdtn", from: .english), "привет")
        XCTAssertEqual(sources.mapping.convert("руддщ", from: .russian), "hello")
        XCTAssertEqual(sources.mapping.convert("Ghbdtn", from: .english), "Привет")
        XCTAssertEqual(sources.mapping.convert("GHBDTN", from: .english), "ПРИВЕТ")
    }

    func testSystemSpellCheckerHealthIsExplicit() {
        let checker = SystemSpellChecker()
        print("Local Russian/English spell checker ready: \(checker.healthy)")
        if checker.healthy {
            XCTAssertEqual(checker.verdict("hello", language: .english), .accepted)
            XCTAssertEqual(checker.verdict("привет", language: .russian), .accepted)
        } else {
            XCTAssertEqual(checker.verdict("hello", language: .english), .unavailable)
        }
    }
}
