import XCTest
import AppKit
import SwitcherCore
@testable import SwitcherMac

final class KeystrokeTests: XCTestCase {
    func testCaretProbeAcceptsTheTypedWordWithOrWithoutItsSpace() {
        XCTAssertEqual(CaretProbe.compare(beforeCaret: "Ghbdtn ", typed: "ghbdtn", spaceMayFollow: true), .capitalized)
        XCTAssertEqual(CaretProbe.compare(beforeCaret: "GHBDTN ", typed: "ghbdtn", spaceMayFollow: true), .mismatch)
        XCTAssertEqual(CaretProbe.compare(beforeCaret: "ghbdtn ", typed: "ghbdtn", spaceMayFollow: true), .matches)
        XCTAssertEqual(CaretProbe.compare(beforeCaret: " ghbdtn", typed: "ghbdtn", spaceMayFollow: true), .matches)
        XCTAssertEqual(CaretProbe.compare(beforeCaret: "ghbdtn", typed: "ghbdtn", spaceMayFollow: false), .matches)
    }

    func testCaretProbeTellsALaggingFieldFromChangedText() {
        XCTAssertEqual(CaretProbe.compare(beforeCaret: "o ghbdt", typed: "ghbdtn", spaceMayFollow: true), .behind)
        XCTAssertEqual(CaretProbe.compare(beforeCaret: "", typed: "ghbdtn", spaceMayFollow: true), .behind)
        XCTAssertEqual(CaretProbe.compare(beforeCaret: "ghosted ", typed: "ghbdtn", spaceMayFollow: true), .mismatch,
                       "the app autocorrected the word: retyping would delete the wrong characters")
        XCTAssertEqual(CaretProbe.compare(beforeCaret: "ghbdtn ", typed: "ghbdtn", spaceMayFollow: false), .mismatch)
    }

    func testReplacementIsBackspacesThenTextAndIsTaggedAsOurs() throws {
        let events = try XCTUnwrap(KeystrokeWriter.events(deleting: 7, typing: "привет "))
        XCTAssertEqual(events.count, 7 * 2 + 2)
        for event in events.prefix(14) {
            XCTAssertEqual(event.getIntegerValueField(.keyboardEventKeycode), Int64(KeystrokeWriter.backspace))
        }
        for event in events {
            XCTAssertTrue(UnicodeTextInput.isOwnEvent(event))
            XCTAssertTrue(event.flags.intersection([.maskShift, .maskCommand, .maskControl, .maskAlternate]).isEmpty)
        }
        var length = 0
        var units = [UniChar](repeating: 0, count: 32)
        events[14].keyboardGetUnicodeString(maxStringLength: 32, actualStringLength: &length, unicodeString: &units)
        XCTAssertEqual(String(utf16CodeUnits: units, count: length), "привет ")
    }

    func testLongTextIsSplitAndUnsafeRequestsAreRefused() throws {
        let text = String(repeating: "я", count: 40)
        let events = try XCTUnwrap(KeystrokeWriter.events(deleting: 1, typing: text))
        XCTAssertEqual(events.count, 2 + 3 * 2)
        XCTAssertNil(KeystrokeWriter.events(deleting: 0, typing: "a"))
        XCTAssertNil(KeystrokeWriter.events(deleting: 65, typing: "a"))
        XCTAssertNil(KeystrokeWriter.events(deleting: 1, typing: "a\nb"))
        XCTAssertNil(KeystrokeWriter.events(deleting: 1, typing: ""))
    }

    func testBuiltInAutoOffListCoversTerminalsEditorsAndPasswordManagers() {
        let preferences = SwitcherPreferences()
        for bundle in ["com.apple.Terminal", "com.jetbrains.intellij", "com.1password.1password", "com.microsoft.VSCode"] {
            XCTAssertTrue(preferences.isBuiltinAutoOff(bundle), bundle)
        }
        for bundle in ["ru.keepcoder.Telegram", "com.apple.Notes", "com.google.Chrome", "com.apple.TerminalX"] {
            XCTAssertFalse(preferences.isBuiltinAutoOff(bundle), bundle)
        }
    }
}

/// Measures the automatic fix on everyday words with the real macOS dictionary and the
/// keyboard layouts of this Mac. Prints the numbers; fails when ordinary text would be damaged.
final class AutoSwitchEvaluationTests: XCTestCase {
    private let russianWords = """
    привет спасибо пожалуйста сегодня завтра вчера хорошо плохо можно нужно будет было сейчас потом когда почему \
    потому очень просто только всегда никогда человек время работа деньги вопрос ответ начало конец город страна \
    жизнь слово место дело день ночь утро вечер неделя месяц проект задача клиент встреча звонок письмо договор \
    оплата счёт цена скидка продажа покупка заказ доставка товар услуга компания команда сайт страница ссылка \
    кнопка форма текст фото видео пост канал группа чат сообщение ответить написать сделать посмотреть проверить \
    отправить получить купить продать открыть закрыть начать закончить понять знать думать хотеть мочь говорить \
    сказать давай смотри слушай короче кстати например конечно наверное возможно точно именно вообще совсем \
    почти уже ещё тоже также если чтобы который какой такой этот другой новый старый большой маленький первый \
    последний главный важный нужный готовый быстрый медленный дорогой дешёвый бесплатный платный лучший \
    любимый жена муж сын дочь мама папа друг подруга брат сестра семья дети ребёнок любовь здоровье болезнь \
    объяснение предложение приложение обновление настройка раскладка клавиатура программа компьютер телефон
    """.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init)

    private let englishWords = """
    hello thanks please today tomorrow yesterday good better best about after again always because before \
    between business change check client company could create customer delivery design email every first great \
    happy have help here home important know later learn letter like link little make meeting message money month \
    more need never next night number offer open order other people phone plan price problem product project \
    question quick ready really right sales same send service should simple site some soon start still team text \
    than that their there these thing think this time update video want website week what when where which with \
    without work world would write year your account button browser computer keyboard language layout password \
    screen search settings software support system window answer morning evening family friend health number
    """.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init)

    /// Things people type on purpose that no dictionary knows.
    private let englishNames = ["github", "supabase", "rebizion", "wearefree", "lovable", "claude", "nginx", "kubectl",
                                "tsconfig", "iphone", "macbook", "telegram", "instagram", "tiktok", "youtube", "openai",
                                "chatgpt", "figma", "notion", "stripe", "webhook", "frontend", "backend", "localhost"]
    private let russianNames = ["фриман", "геротека", "продюсера", "альянс", "приветик", "спасибки", "норм", "ахаха",
                                "пжлст", "щас", "чё", "оки", "инста", "телега", "ютуб", "нейросеть", "промпт", "лендинг"]

    private func rate(_ hits: Int, _ total: Int) -> String {
        total == 0 ? "—" : String(format: "%d из %d (%.1f%%)", hits, total, 100 * Double(hits) / Double(total))
    }

    func testEverydayWordsWithRealDictionaryAndLayouts() throws {
        let sources = InputSourceService()
        let lexicon = SystemSpellChecker()
        guard sources.english != nil, sources.russian != nil else { throw XCTSkip("An English and a Russian layout are not both enabled") }
        guard lexicon.healthy else { throw XCTSkip("The macOS spell checker has no Russian or English dictionary") }
        let mapping = sources.mapping

        func evaluate(_ words: [String], language: ScriptLanguage, streak: Int) -> (caught: Int, damaged: [String], total: Int) {
            let other: ScriptLanguage = language == .english ? .russian : .english
            var caught = 0, total = 0
            var damaged: [String] = []
            for word in words {
                guard let wrong = mapping.convert(word, from: language) else { continue }
                total += 1
                // Typed in the wrong layout: the keys give `wrong`, the person meant `word`.
                if AutoSwitchPolicy.shouldConvert(typed: wrong, converted: word, source: other, lexicon: lexicon,
                                                  validSourceStreak: streak, exceptions: []) { caught += 1 }
                // Typed correctly: nothing may change.
                if AutoSwitchPolicy.shouldConvert(typed: word, converted: wrong, source: language, lexicon: lexicon,
                                                  validSourceStreak: streak, exceptions: []) { damaged.append(word) }
            }
            return (caught, damaged, total)
        }

        var report = ["ShiftMate automatic fix, measured on this Mac:"]
        for (name, words, language) in [("Russian words", russianWords, ScriptLanguage.russian),
                                        ("English words", englishWords, ScriptLanguage.english)] {
            let long = words.filter { $0.count >= 4 }
            let short = words.filter { $0.count < 4 }
            let start = evaluate(long, language: language, streak: 0)
            let middle = evaluate(long, language: language, streak: 3)
            let shortStart = evaluate(short, language: language, streak: 0)
            report.append("\(name), 4+ letters, typed in the wrong layout: fixed \(rate(start.caught, start.total)) at a phrase start, \(rate(middle.caught, middle.total)) mid-text")
            report.append("\(name), 2-3 letters at a phrase start: fixed \(rate(shortStart.caught, shortStart.total))")
            let damaged = start.damaged + middle.damaged + shortStart.damaged
            report.append("\(name) typed correctly and changed anyway: \(damaged.isEmpty ? "none" : damaged.joined(separator: ", "))")
            XCTAssertTrue(damaged.isEmpty, "ordinary \(name) were changed: \(damaged)")
            XCTAssertGreaterThanOrEqual(Double(start.caught), 0.9 * Double(start.total), name)
        }
        for (name, words, language) in [("English names and terms", englishNames, ScriptLanguage.english),
                                        ("Russian slang and names", russianNames, ScriptLanguage.russian)] {
            let result = evaluate(words, language: language, streak: 0)
            report.append("\(name) typed correctly and changed anyway: \(rate(result.damaged.count, result.total)) \(result.damaged.joined(separator: ", "))")
            report.append("\(name) typed in the wrong layout: fixed \(rate(result.caught, result.total))")
            XCTAssertLessThanOrEqual(result.damaged.count, 1, "\(name) damaged: \(result.damaged)")
        }
        let shortRussian = "не на что он как то все она так его но да ты же вы за бы по мне вот от нет из уже или ни мы до вас нас это их чем мой кто там тут где при для был раз дом год два три наш без под над про"
        let shortEnglish = "the and for are but not you all can had her was one our out day get has him his how new now see two way who did let put say she too use is in it to on at as be by he we do if my up so no me am an or go ok hi of us"
        for (name, line, language) in [("Russian", shortRussian, ScriptLanguage.russian), ("English", shortEnglish, ScriptLanguage.english)] {
            let words = line.split(separator: " ").map(String.init)
            let other: ScriptLanguage = language == .english ? .russian : .english
            let missed = words.filter { word in
                guard let wrong = mapping.convert(word, from: language) else { return true }
                return !AutoSwitchPolicy.shouldConvert(typed: wrong, converted: word, source: other, lexicon: lexicon,
                                                       validSourceStreak: 0, exceptions: [])
            }
            let damaged = evaluate(words, language: language, streak: 0).damaged
            report.append("\(name) short words at a phrase start: fixed \(rate(words.count - missed.count, words.count)); missed: \(missed.joined(separator: " "))")
            XCTAssertTrue(damaged.isEmpty, "short \(name) words were changed: \(damaged)")
        }
        let abbreviations = "vs kb mb gb tv pc ai ui ux qa pm hr ceo cto seo geo api url css html sql ssh git npm js ts py pdf png jpg usa llc crm dm pr id ip vpn usb gpt mcp".split(separator: " ").map(String.init)
        let touched = evaluate(abbreviations, language: .english, streak: 0).damaged
        report.append("English abbreviations typed correctly and changed anyway: \(rate(touched.count, abbreviations.count)) \(touched.joined(separator: ", "))")
        XCTAssertTrue(touched.isEmpty, "abbreviations were changed: \(touched)")
        print(report.joined(separator: "\n"))
    }
}
