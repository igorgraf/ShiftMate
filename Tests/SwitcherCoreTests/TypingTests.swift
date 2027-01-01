import XCTest
@testable import SwitcherCore

final class TypingTests: XCTestCase {
    private func key(_ code: UInt16, shifted: Bool = false) -> KeyStroke {
        KeyStroke(keyCode: code, shifted: shifted, capsLocked: false)
    }

    /// q w e r t y on a real keyboard are not needed here: any distinct codes do.
    private var mapping: LayoutMapping {
        let latin = Array("ghbdtnrf,jkpymelo")
        let russian = Array("приветкаболзньудщ")
        return LayoutMapping(pairs: zip(latin, russian).enumerated().map { index, pair in
            KeyPair(stroke: key(UInt16(index)), english: pair.0, russian: pair.1)
        })
    }

    private struct FakeLexicon: WordLexicon {
        var english: Set<String> = []
        var russian: Set<String> = []
        func verdict(_ word: String, language: ScriptLanguage) -> WordVerdict {
            (language == .english ? english : russian).contains(word) ? .accepted : .rejected
        }
    }

    func testOnlyRealWordsAreRetypedWhereTheFieldCannotBeRead() {
        let lexicon = FakeLexicon(english: ["hello"], russian: ["браузере", "не"])
        XCTAssertTrue(AutoSwitchPolicy.certainWithoutReading(converted: "браузере,", target: .russian, lexicon: lexicon))
        XCTAssertTrue(AutoSwitchPolicy.certainWithoutReading(converted: "Hello", target: .english, lexicon: lexicon))
        XCTAssertFalse(AutoSwitchPolicy.certainWithoutReading(converted: "не", target: .russian, lexicon: lexicon))
        XCTAssertFalse(AutoSwitchPolicy.certainWithoutReading(converted: "приветик", target: .russian, lexicon: lexicon))
    }

    private func decide(_ typed: String, _ converted: String, source: ScriptLanguage = .english,
                        lexicon: WordLexicon, streak: Int = 0, exceptions: Set<String> = []) -> Bool {
        AutoSwitchPolicy.shouldConvert(typed: typed, converted: converted, source: source, lexicon: lexicon,
                                       validSourceStreak: streak, exceptions: exceptions)
    }

    // MARK: Buffer

    func testBufferReturnsWordOnSingleSpaceAndTextInBothLayouts() {
        var buffer = KeystrokeBuffer()
        for code in 0..<6 { buffer.type(key(UInt16(code)), source: .english, at: Double(code)) }
        let token = buffer.space(at: 7)
        XCTAssertEqual(token?.strokes.count, 6)
        XCTAssertEqual(token?.followedBySpace, true)
        XCTAssertEqual(token?.boundaryKnown, true)
        XCTAssertEqual(mapping.text(for: token!.strokes, in: .english), "ghbdtn")
        XCTAssertEqual(mapping.text(for: token!.strokes, in: .russian), "привет")
        XCTAssertNil(buffer.space(at: 8), "a second space must not offer the same word again")
        XCTAssertNil(buffer.current(at: 8, maxAge: 30))
    }

    func testBackspaceEditsTheWordAndReopensItAfterSpace() {
        var buffer = KeystrokeBuffer()
        for code in [0, 1, 2, 9] { buffer.type(key(UInt16(code)), source: .english, at: 1) }
        buffer.backspace()
        XCTAssertEqual(buffer.current(at: 1, maxAge: 30)?.strokes.count, 3)
        _ = buffer.space(at: 2)
        buffer.backspace()                                   // removes the space
        buffer.type(key(3), source: .english, at: 3)
        let token = buffer.current(at: 3, maxAge: 30)
        XCTAssertEqual(token?.strokes.count, 4)
        XCTAssertEqual(token?.followedBySpace, false)
    }

    func testBackspacePastTheStartAndLayoutChangeLoseTheBoundary() {
        var buffer = KeystrokeBuffer()
        buffer.type(key(0), source: .english, at: 1)
        buffer.backspace()
        buffer.backspace()                                   // now deleting text typed earlier
        buffer.type(key(1), source: .english, at: 2)
        XCTAssertEqual(buffer.current(at: 2, maxAge: 30)?.boundaryKnown, false)

        var second = KeystrokeBuffer()
        second.type(key(0), source: .english, at: 1)
        second.type(key(1), source: .russian, at: 2)        // layout switched in the middle of a word
        let token = second.current(at: 2, maxAge: 30)
        XCTAssertEqual(token?.strokes.count, 1)
        XCTAssertEqual(token?.boundaryKnown, false)
    }

    func testOverlongWordAndStaleWordAreNotOffered() {
        var buffer = KeystrokeBuffer()
        for _ in 0...KeystrokeBuffer.capacity { buffer.type(key(0), source: .english, at: 1) }
        XCTAssertNil(buffer.current(at: 1, maxAge: 30))
        XCTAssertNil(buffer.space(at: 2))
        buffer.type(key(0), source: .english, at: 3)        // the next word is tracked again
        XCTAssertEqual(buffer.current(at: 3, maxAge: 30)?.strokes.count, 1)
        XCTAssertNil(buffer.current(at: 40, maxAge: 30))
    }

    func testResetAfterNavigationMarksUnknownBoundary() {
        var buffer = KeystrokeBuffer()
        buffer.reset(boundaryKnown: false)
        buffer.type(key(0), source: .russian, at: 1)
        XCTAssertEqual(buffer.space(at: 2)?.boundaryKnown, false)
        buffer.type(key(1), source: .russian, at: 3)        // after a space the boundary is known again
        XCTAssertEqual(buffer.space(at: 4)?.boundaryKnown, true)
    }

    // MARK: Policy

    func testDictionaryPairConvertsBothDirectionsAndKeepsRealWords() {
        let lexicon = FakeLexicon(english: ["hello", "test"], russian: ["привет", "еуые"])
        XCTAssertTrue(decide("ghbdtn", "привет", lexicon: lexicon))
        XCTAssertTrue(decide("Ghbdtn", "Привет", lexicon: lexicon))
        XCTAssertTrue(decide("руддщ", "hello", source: .russian, lexicon: lexicon))
        XCTAssertFalse(decide("hello", "руддщ", lexicon: lexicon))
        XCTAssertFalse(decide("test", "еуые", lexicon: lexicon), "a real word stays even when its conversion is a word too")
        XCTAssertFalse(decide("GHBDTN", "ПРИВЕТ", lexicon: lexicon))
        XCTAssertFalse(decide("ghbdtn1", "привет1", lexicon: lexicon))
        XCTAssertFalse(decide("ghbdtn", "привет", lexicon: lexicon, exceptions: ["ghbdtn"]))
    }

    func testPunctuationKeysThatAreRussianLettersAndTrailingPunctuation() {
        let lexicon = FakeLexicon(english: ["hello"], russian: ["болезнь", "привет"])
        XCTAssertTrue(decide(",jktpym", "болезнь", lexicon: lexicon), "the comma key is the letter б")
        XCTAssertTrue(decide("ghbdtn?", "привет,", lexicon: lexicon))
        XCTAssertTrue(decide("руддщб", "hello,", source: .russian, lexicon: lexicon))
        XCTAssertFalse(decide("ghbdtn2", "привет2", lexicon: lexicon), "digits are not sentence punctuation")
        XCTAssertFalse(decide("a/b/c", "ф.и.с", lexicon: lexicon))
    }

    func testShortWordsOnlyFromTheListAndOnlyAtPhraseStart() {
        let lexicon = FakeLexicon(english: ["he"], russian: [])
        XCTAssertTrue(decide("yt", "не", lexicon: lexicon))
        XCTAssertFalse(decide("yt", "не", lexicon: lexicon, streak: 1), "after real English words a short token is left alone")
        XCTAssertFalse(decide("he", "ру", lexicon: lexicon))
        XCTAssertFalse(decide("kb", "ли", lexicon: lexicon), "not in the list: too easy to confuse with kb")
        XCTAssertFalse(decide("z", "я", lexicon: lexicon))
        XCTAssertTrue(decide("еру", "the", source: .russian, lexicon: lexicon))
    }

    func testUnknownWordsUseLetterStatistics() {
        let lexicon = FakeLexicon()
        XCTAssertTrue(decide("ghbdtnbr", "приветик", lexicon: lexicon), "not in the dictionary, clearly Russian")
        XCTAssertTrue(decide("ыгзфифыу", "supabase", source: .russian, lexicon: lexicon))
        XCTAssertFalse(decide("github", "пшерги", lexicon: lexicon), "a name typed correctly")
        XCTAssertFalse(decide("supabase", "ыгзфифыу", lexicon: lexicon))
        XCTAssertFalse(decide("фриман", "ahbvfy", source: .russian, lexicon: lexicon))
        XCTAssertFalse(decide("ghbd", "прив", lexicon: lexicon), "four letters need the dictionary")
    }

    func testWithoutDictionaryOnlyLongClearWords() {
        struct Unavailable: WordLexicon {
            func verdict(_ word: String, language: ScriptLanguage) -> WordVerdict { .unavailable }
        }
        XCTAssertTrue(decide("ghbdtncndbt", "приветствие", lexicon: Unavailable()))
        XCTAssertFalse(decide("yt", "не", lexicon: Unavailable()))
        XCTAssertFalse(decide("hello", "руддщ", lexicon: Unavailable()))
    }

    func testBigramModelSeparatesWordsFromGibberish() throws {
        let word = try XCTUnwrap(BigramModel.russian.score("приветствие"))
        let noise = try XCTUnwrap(BigramModel.english.score("ghbdtncndbt"))
        XCTAssertGreaterThan(word, AutoSwitchPolicy.plausibleFloor)
        XCTAssertLessThan(noise, -45)
        XCTAssertNil(BigramModel.english.score("при"))
        XCTAssertEqual(BigramModel.russian.score("ёлка"), BigramModel.russian.score("елка"))
    }

    func testLettersHelperStripsSurroundingPunctuation() {
        XCTAssertEqual(AutoSwitchPolicy.letters(of: "(hello),", language: .english), "hello")
        XCTAssertNil(AutoSwitchPolicy.letters(of: "it's", language: .english))
        XCTAssertNil(AutoSwitchPolicy.letters(of: "123", language: .english))
    }
}
