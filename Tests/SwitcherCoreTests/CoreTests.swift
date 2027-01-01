import XCTest
@testable import SwitcherCore

final class CoreTests: XCTestCase {
    private var mapping: LayoutMapping {
        let latin = Array("ghbdtnelo")
        let russian = Array("приветудщ")
        return LayoutMapping(pairs: zip(latin, russian).enumerated().map { index, pair in
            KeyPair(stroke: KeyStroke(keyCode: UInt16(index), shifted: false, capsLocked: false), english: pair.0, russian: pair.1)
        })
    }

    func testDoubleShiftRequiresTwoCompletedTaps() {
        var detector = DoubleShiftDetector()
        XCTAssertFalse(detector.shift(.left, isDown: true, at: 0))
        XCTAssertFalse(detector.shift(.left, isDown: false, at: 0.1))
        XCTAssertFalse(detector.shift(.left, isDown: true, at: 0.2))
        XCTAssertTrue(detector.shift(.left, isDown: false, at: 0.3))
        XCTAssertFalse(detector.shift(.left, isDown: true, at: 0.4))
    }

    func testDoubleShiftRejectsChordsAndLateTap() {
        var detector = DoubleShiftDetector()
        _ = detector.shift(.left, isDown: true, at: 0)
        detector.cancel()
        XCTAssertFalse(detector.shift(.left, isDown: false, at: 0.1))
        _ = detector.shift(.left, isDown: true, at: 1)
        _ = detector.shift(.left, isDown: false, at: 1.1)
        _ = detector.shift(.left, isDown: true, at: 1.5)
        XCTAssertFalse(detector.shift(.left, isDown: false, at: 1.6))
    }

    func testDoubleShiftBoundaryAndOppositeSide() {
        var exact = DoubleShiftDetector()
        _ = exact.shift(.right, isDown: true, at: 0)
        _ = exact.shift(.right, isDown: false, at: 0.250)
        _ = exact.shift(.right, isDown: true, at: 0.600)
        XCTAssertTrue(exact.shift(.right, isDown: false, at: 0.850))

        var switched = DoubleShiftDetector()
        _ = switched.shift(.left, isDown: true, at: 0)
        _ = switched.shift(.left, isDown: false, at: 0.1)
        XCTAssertFalse(switched.shift(.right, isDown: true, at: 0.2))
        XCTAssertFalse(switched.shift(.right, isDown: false, at: 0.3))

        var longHold = DoubleShiftDetector()
        _ = longHold.shift(.left, isDown: true, at: 0)
        _ = longHold.shift(.left, isDown: false, at: 0.251)
        _ = longHold.shift(.left, isDown: true, at: 0.3)
        XCTAssertFalse(longHold.shift(.left, isDown: false, at: 0.4))
    }

    func testTripleTapEmitsOnlyOneTrigger() {
        var detector = DoubleShiftDetector()
        let sequence: [(Bool, Double)] = [(true,0),(false,0.05),(true,0.1),(false,0.15),(true,0.2),(false,0.25)]
        let triggers = sequence.filter { detector.shift(.left, isDown: $0.0, at: $0.1) }
        XCTAssertEqual(triggers.count, 1)
    }

    func testMappingAndScannerPreserveSpaceAndUTF16Position() {
        XCTAssertEqual(mapping.convert("ghbdtn", from: .english), "привет")
        XCTAssertEqual(mapping.convert("руддщ", from: .russian), "hello")
        let text = "🙂 ghbdtn "
        let candidate = CandidateScanner.scan(value: text, caretUTF16: (text as NSString).length, mapping: mapping)
        XCTAssertEqual(candidate?.original, "ghbdtn")
        XCTAssertEqual(candidate?.replacement, "привет")
        XCTAssertEqual(candidate?.range, NSRange(location: 3, length: 6))
        XCTAssertEqual(candidate?.trailingSpace, true)
    }

    func testScannerRejectsTwoSpacesAndMixedScript() {
        let two = "ghbdtn  "
        XCTAssertNil(CandidateScanner.scan(value: two, caretUTF16: (two as NSString).length, mapping: mapping))
        let mixed = "gрbdtn"
        XCTAssertNil(CandidateScanner.scan(value: mixed, caretUTF16: (mixed as NSString).length, mapping: mapping))
    }

    func testScannerRejectsURLsAndUnknownPunctuation() {
        for text in ["https://ghbdtn", "name@ghbdtn", "foo_ghbdtn", "ghbdtn!", "ghbdtn\n"] {
            XCTAssertNil(CandidateScanner.scan(value: text, caretUTF16: (text as NSString).length, mapping: mapping), text)
        }
    }

    func testSelectionConvertsPhraseOnlyAndPreservesSurroundings() {
        let text = "🙂 ghbdtn, elo! конец"
        let selected = "ghbdtn, elo!"
        let range = (text as NSString).range(of: selected)
        let candidate = CandidateScanner.scanSelection(value: text, range: range, mapping: mapping)
        XCTAssertEqual(candidate?.range, range)
        XCTAssertEqual(candidate?.original, selected)
        XCTAssertEqual(candidate?.replacement, "привет, удщ!")
        XCTAssertEqual(candidate?.target, .russian)
        XCTAssertEqual((text as NSString).replacingCharacters(in: range, with: candidate?.replacement ?? ""), "🙂 привет, удщ! конец")
    }

    func testSelectionRejectsMixedScriptsAndInvalidRanges() {
        let text = "ghbdtn привет"
        let fullRange = NSRange(location: 0, length: (text as NSString).length)
        XCTAssertNil(CandidateScanner.scanSelection(value: text, range: fullRange, mapping: mapping))
        XCTAssertNil(CandidateScanner.scanSelection(value: text, range: NSRange(location: 0, length: 0), mapping: mapping))
        XCTAssertNil(CandidateScanner.scanSelection(value: text, range: NSRange(location: 30, length: 2), mapping: mapping))
    }

    func testRecentTypedWordRecoversOriginalAfterHostAutocorrection() {
        var history = RecentTypedWord()
        for (index, letter) in "ghbdtn".enumerated() {
            XCTAssertTrue(history.append(letter, source: .english, at: Double(index)))
        }
        history.observe(value: "ghbdtn", caret: 6)
        history.space(at: 6.1)
        let visible = CandidateScanner.scan(value: "hello ", caretUTF16: 6, mapping: mapping)!
        let recovered = history.recoveredCandidate(visible: visible, value: "hello ", caret: 6,
                                                  mapping: mapping, at: 6.2)
        XCTAssertEqual(recovered?.original, "hello")
        XCTAssertEqual(recovered?.replacement, "привет")
        XCTAssertEqual(recovered?.range, NSRange(location: 0, length: 5))
    }

    func testRecentTypedWordRejectsUnverifiedAndChangedContext() {
        var history = RecentTypedWord()
        for (index, letter) in "ghbdtn".enumerated() {
            _ = history.append(letter, source: .english, at: Double(index))
        }
        let visible = CandidateScanner.scan(value: "hello ", caretUTF16: 6, mapping: mapping)!
        XCTAssertNil(history.recoveredCandidate(visible: visible, value: "hello ", caret: 6,
                                              mapping: mapping, at: 6.2))
        history.observe(value: "ghbdtn", caret: 6)
        history.space(at: 6.1)
        XCTAssertNil(history.recoveredCandidate(visible: visible, value: "hello !", caret: 6,
                                              mapping: mapping, at: 6.2))
        XCTAssertNil(history.recoveredCandidate(visible: visible, value: "hello ", caret: 6,
                                              mapping: mapping, at: 17))
    }

    private struct FakeLexicon: WordLexicon {
        let accepted: Set<String>
        func verdict(_ word: String, language: ScriptLanguage) -> WordVerdict {
            accepted.contains(word) ? .accepted : .rejected
        }
    }

    func testAutoOnlyWhenOriginalRejectedAndTargetAccepted() {
        let lexicon = FakeLexicon(accepted: ["привет", "hello"])
        XCTAssertTrue(AutoCorrectionPolicy.shouldCorrect(original: "ghbdtn", replacement: "привет", source: .english, lexicon: lexicon))
        XCTAssertFalse(AutoCorrectionPolicy.shouldCorrect(original: "hello", replacement: "руддщ", source: .english, lexicon: lexicon))
        XCTAssertFalse(AutoCorrectionPolicy.shouldCorrect(original: "he", replacement: "ру", source: .english, lexicon: lexicon))
    }

    func testAutoAmbiguityUnavailableAndCaseRules() {
        let both = FakeLexicon(accepted: ["test", "еуые"])
        XCTAssertFalse(AutoCorrectionPolicy.shouldCorrect(original: "test", replacement: "еуые", source: .english, lexicon: both))
        let russianOnly = FakeLexicon(accepted: ["привет"])
        XCTAssertFalse(AutoCorrectionPolicy.shouldCorrect(original: "GHBDTN", replacement: "ПРИВЕТ", source: .english, lexicon: russianOnly))
        XCTAssertFalse(AutoCorrectionPolicy.shouldCorrect(original: "ghbdtn1", replacement: "привет1", source: .english, lexicon: russianOnly))
        struct Unavailable: WordLexicon {
            func verdict(_ word: String, language: ScriptLanguage) -> WordVerdict { .unavailable }
        }
        XCTAssertFalse(AutoCorrectionPolicy.shouldCorrect(original: "ghbdtn", replacement: "привет", source: .english, lexicon: Unavailable()))
    }
}
