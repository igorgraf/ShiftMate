import Foundation

public struct WordCandidate: Sendable {
    public let original: String
    public let replacement: String
    public let range: NSRange
    public let target: ScriptLanguage
    public let trailingSpace: Bool
}

public enum CandidateScanner {
    /// Converts an explicitly selected word or phrase. Surrounding document text is never included.
    public static func scanSelection(value: String, range: NSRange, mapping: LayoutMapping) -> WordCandidate? {
        let ns = value as NSString
        guard range.location >= 0, range.length > 0, range.length <= 512,
              NSMaxRange(range) <= ns.length,
              value.utf16.count <= 4096,
              let swiftRange = Range(range, in: value) else { return nil }
        let selected = String(value[swiftRange])
        let hasEnglish = selected.contains { $0.isBasicLatinLetter }
        let hasRussian = selected.contains { $0.isRussianLetter }
        guard hasEnglish != hasRussian else { return nil }
        let source: ScriptLanguage = hasEnglish ? .english : .russian
        let target: ScriptLanguage = hasEnglish ? .russian : .english
        let characters = Array(selected)
        var result = ""
        var convertedCount = 0
        for (index, character) in characters.enumerated() {
            if character.isBasicLatinLetter || character.isRussianLetter {
                guard source == .english ? character.isBasicLatinLetter : character.isRussianLetter,
                      let mapped = mapping.convert(String(character), from: source) else { return nil }
                result.append(mapped)
                convertedCount += 1
            } else if index > 0, index + 1 < characters.count,
                      (source == .english ? characters[index - 1].isBasicLatinLetter : characters[index - 1].isRussianLetter),
                      (source == .english ? characters[index + 1].isBasicLatinLetter : characters[index + 1].isRussianLetter),
                      let mapped = mapping.convert(String(character), from: source),
                      mapped.allSatisfy({ target == .english ? $0.isBasicLatinLetter : $0.isRussianLetter }) {
                result.append(mapped)
                convertedCount += 1
            } else if character.isWhitespace || character.isNumber || character.isPunctuation || character.isSymbol {
                result.append(character)
            } else { return nil }
        }
        guard convertedCount > 0, result != selected else { return nil }
        return WordCandidate(original: selected, replacement: result, range: range, target: target, trailingSpace: false)
    }

    public static func scan(value: String, caretUTF16: Int, mapping: LayoutMapping) -> WordCandidate? {
        let ns = value as NSString
        guard caretUTF16 >= 0, caretUTF16 <= ns.length else { return nil }
        let preceding = ns.substring(to: caretUTF16)
        guard preceding.utf16.count <= 4096 else { return nil }
        var visible = preceding
        var trailingSpace = false
        if visible.hasSuffix(" ") {
            visible.removeLast()
            trailingSpace = true
            guard !visible.hasSuffix(" ") else { return nil }
        }
        guard let last = visible.last, !last.isWhitespace, last != "\n", last != "\t" else { return nil }

        // The direction is determined by actual letters, not the active input source.
        var suffix: [Character] = []
        for ch in visible.reversed() {
            if ch.isWhitespace { break }
            suffix.append(ch)
            if suffix.count > 64 { return nil }
        }
        let nonspace = String(suffix.reversed())
        guard !nonspace.isEmpty else { return nil }
        let latin = nonspace.contains { $0.isBasicLatinLetter }
        let russian = nonspace.contains { $0.isRussianLetter }
        guard latin != russian else { return nil }
        let source: ScriptLanguage = latin ? .english : .russian
        guard nonspace.allSatisfy({ mapping.isWordKey($0, source: source) }) else { return nil }
        guard let replacement = mapping.convert(nonspace, from: source) else { return nil }
        let beforeWord = String(visible.dropLast(nonspace.count))
        if let precedingKey = beforeWord.last, "@_/:\\".contains(precedingKey) { return nil }
        let start = visible.utf16.count - nonspace.utf16.count
        guard start >= 0 else { return nil }
        let range = NSRange(location: start, length: nonspace.utf16.count)
        return WordCandidate(original: nonspace, replacement: replacement, range: range, target: source == .english ? .russian : .english, trailingSpace: trailingSpace)
    }
}
