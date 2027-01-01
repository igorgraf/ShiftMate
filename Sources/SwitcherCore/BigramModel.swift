import Foundation

/// Letter-pair statistics of one language. Used to tell a plausible word from
/// wrong-layout gibberish when the dictionary does not know the word.
public struct BigramModel: Sendable {
    private let index: [Character: Int]
    private let table: [[Int]]

    init(alphabet: String, table: [[Int]]) {
        var index: [Character: Int] = [:]
        for (offset, letter) in alphabet.enumerated() { index[letter] = offset + 1 }
        self.index = index
        self.table = table
    }

    public static func model(for language: ScriptLanguage) -> BigramModel {
        language == .english ? english : russian
    }

    /// Mean log2 probability per letter transition, in 1/8-bit units (about -29 for an
    /// ordinary word, about -60 for gibberish). Nil when a character is outside the alphabet.
    public func score(_ word: String) -> Double? {
        var previous = 0
        var total = 0
        var count = 0
        for character in word.lowercased() {
            let letter: Character = character == "ё" ? "е" : character
            guard let current = index[letter] else { return nil }
            total += table[previous][current]
            previous = current
            count += 1
        }
        guard count > 0 else { return nil }
        total += table[previous][0]
        return Double(total) / Double(count + 1)
    }
}
