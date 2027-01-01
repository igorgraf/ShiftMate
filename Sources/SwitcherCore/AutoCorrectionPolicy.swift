import Foundation

public enum WordVerdict: Sendable { case accepted, rejected, unavailable }

public protocol WordLexicon {
    func verdict(_ word: String, language: ScriptLanguage) -> WordVerdict
}

public enum AutoCorrectionPolicy {
    public static func shouldCorrect(original: String, replacement: String, source: ScriptLanguage, lexicon: WordLexicon) -> Bool {
        let length = original.unicodeScalars.count
        guard (4...32).contains(length), original.allSatisfy({ source == .english ? $0.isBasicLatinLetter : $0.isRussianLetter }) else { return false }
        let target: ScriptLanguage = source == .english ? .russian : .english
        guard replacement.allSatisfy({ target == .english ? $0.isBasicLatinLetter : $0.isRussianLetter }) else { return false }
        let letters = Array(original)
        guard letters.enumerated().allSatisfy({ index, letter in
            if index == 0 { return true }
            return String(letter) == String(letter).lowercased()
        }) else { return false }
        let originalVerdict = lexicon.verdict(original.lowercased(), language: source)
        guard originalVerdict == .rejected else { return false }
        let replacementVerdict = lexicon.verdict(replacement.lowercased(), language: target)
        return replacementVerdict == .accepted
    }
}

/// Decides whether a word that has just been finished with a space was typed in the wrong layout.
public enum AutoSwitchPolicy {
    /// A word scoring below this in its own language does not look like a word.
    static let plausibleFloor: Double = -37

    private static let leading: Set<Character> = ["(", "\"", "«", "[", "'"]
    private static let trailing: Set<Character> = [".", ",", "!", "?", ";", ":", ")", "\"", "»", "…", "]"]

    /// - Parameters:
    ///   - typed: what the keys produced in the active layout.
    ///   - converted: what the same keys produce in the other layout.
    ///   - validSourceStreak: how many words in a row were real words of the active layout.
    ///   - exceptions: lowercased words the user has told ShiftMate to leave alone.
    public static func shouldConvert(typed: String, converted: String, source: ScriptLanguage,
                                     lexicon: WordLexicon, validSourceStreak: Int,
                                     exceptions: Set<String>) -> Bool {
        let typedCharacters = Array(typed)
        let convertedCharacters = Array(converted)
        guard typedCharacters.count == convertedCharacters.count, (2...32).contains(typedCharacters.count),
              !exceptions.contains(typed.lowercased()) else { return false }
        let target: ScriptLanguage = source == .english ? .russian : .english
        func isLetter(_ character: Character, _ language: ScriptLanguage) -> Bool {
            language == .english ? character.isBasicLatinLetter : character.isRussianLetter
        }
        guard let first = convertedCharacters.firstIndex(where: { isLetter($0, target) }),
              let last = convertedCharacters.lastIndex(where: { isLetter($0, target) }) else { return false }
        let core = convertedCharacters[first...last]
        guard core.allSatisfy({ isLetter($0, target) }),
              first <= 1, convertedCharacters.count - 1 - last <= 3,
              convertedCharacters[..<first].allSatisfy(leading.contains),
              convertedCharacters[(last + 1)...].allSatisfy(trailing.contains) else { return false }

        let word = String(core)
        let lower = word.lowercased()
        // Lowercase or Capitalised only: ABBREVIATIONS and camelCase are left alone.
        guard word == lower || String(word.dropFirst()) == String(lower.dropFirst()) else { return false }

        let typedCore = String(typedCharacters[first...last])
        let typedIsWord = typedCore.allSatisfy { isLetter($0, source) }
        let sourceVerdict: WordVerdict = typedIsWord ? lexicon.verdict(typedCore.lowercased(), language: source) : .rejected
        guard sourceVerdict != .accepted else { return false }
        let dictionaryWorks = sourceVerdict != .unavailable

        if core.count <= 3 {
            return dictionaryWorks && validSourceStreak == 0 && ShortWords.contains(lower, language: target)
        }

        let targetScore = BigramModel.model(for: target).score(lower)
        let sourceScore = typedIsWord ? BigramModel.model(for: source).score(typedCore.lowercased()) : nil
        if dictionaryWorks, lexicon.verdict(lower, language: target) == .accepted {
            // An unknown but natural-looking word (a name, slang) whose conversion happens to be
            // a real word: keep what was typed unless the conversion is clearly better.
            if let sourceScore, let targetScore, sourceScore >= plausibleFloor, targetScore - sourceScore < 8 { return false }
            return true
        }

        // The dictionary does not know the conversion either: fall back to letter statistics.
        guard core.count >= 5, let targetScore, targetScore >= plausibleFloor else { return false }
        guard let sourceScore else { return core.count >= 6 }   // typed with punctuation keys: not a word at all
        var needed: Double = core.count >= 6 ? 12 : 16
        if !dictionaryWorks { needed += 4 }
        if validSourceStreak >= 2 { needed += 6 }
        return targetScore - sourceScore >= needed
    }

    /// Whether a word is certain enough to retype where the field cannot be read (ChatGPT and other
    /// Chromium-based apps): a real word of the other language, not a guess from letter statistics.
    public static func certainWithoutReading(converted: String, target: ScriptLanguage, lexicon: WordLexicon) -> Bool {
        guard let word = letters(of: converted, language: target), word.count >= 3 else { return false }
        return lexicon.verdict(word.lowercased(), language: target) == .accepted
    }

    /// The letters of a typed word without surrounding punctuation, for the "real word" streak.
    public static func letters(of typed: String, language: ScriptLanguage) -> String? {
        let characters = Array(typed)
        func isLetter(_ character: Character) -> Bool {
            language == .english ? character.isBasicLatinLetter : character.isRussianLetter
        }
        guard let first = characters.firstIndex(where: isLetter), let last = characters.lastIndex(where: isLetter),
              characters[first...last].allSatisfy(isLetter) else { return nil }
        return String(characters[first...last])
    }
}
