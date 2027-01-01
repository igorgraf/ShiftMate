import Foundation

/// Short-lived, in-memory evidence for a word that the user physically typed.
/// The caller is responsible for keeping this state tied to one focused AX element.
public struct RecentTypedWord {
    public private(set) var raw = ""
    public private(set) var source: ScriptLanguage?
    public private(set) var lastKeyAt: Double = 0
    private var verified: (value: String, range: NSRange)?
    private var endedWithSpace = false

    public init() {}

    public mutating func append(_ character: Character, source newSource: ScriptLanguage, at time: Double) -> Bool {
        guard !endedWithSpace, raw.count < 64,
              source == nil || source == newSource,
              time - lastKeyAt < 10 || raw.isEmpty,
              newSource == .english ? character.isBasicLatinLetter : character.isRussianLetter else {
            self = Self(); return false
        }
        raw.append(character)
        source = newSource
        lastKeyAt = time
        verified = nil
        return true
    }

    public mutating func space(at time: Double) {
        guard !raw.isEmpty, time - lastKeyAt < 10 else { self = Self(); return }
        endedWithSpace = true
        lastKeyAt = time
    }

    /// Accept evidence only when AX exposed this exact word at the caret.
    public mutating func observe(value: String, caret: Int) {
        guard raw.count >= 2, (value as NSString).length <= 4096,
              caret >= 0, caret <= (value as NSString).length else { return }
        let ns = value as NSString
        let end = caret > 0 && ns.substring(with: NSRange(location: caret - 1, length: 1)) == " " ? caret - 1 : caret
        let length = (raw as NSString).length
        guard end >= length, ns.substring(with: NSRange(location: end - length, length: length)) == raw,
              end == length || Character(ns.substring(with: NSRange(location: end - length - 1, length: 1))).isWhitespace else { return }
        verified = (value, NSRange(location: end - length, length: length))
    }

    public func recoveredCandidate(visible: WordCandidate, value: String, caret: Int,
                                   mapping: LayoutMapping, at time: Double) -> WordCandidate? {
        guard let source, let verified, time - lastKeyAt <= 10,
              visible.original != raw, visible.range.location == verified.range.location,
              caret == NSMaxRange(visible.range) + (visible.trailingSpace ? 1 : 0),
              let replacement = mapping.convert(raw, from: source), replacement != visible.original else { return nil }
        let expected = (verified.value as NSString).replacingCharacters(in: verified.range, with: visible.original)
        if value != expected {
            guard endedWithSpace, !verified.value.hasSuffix(" "), visible.trailingSpace else { return nil }
            let insertion = NSMaxRange(visible.range)
            guard value == (expected as NSString).replacingCharacters(in: NSRange(location: insertion, length: 0), with: " ") else { return nil }
        }
        return WordCandidate(original: visible.original, replacement: replacement,
                             range: visible.range, target: source == .english ? .russian : .english,
                             trailingSpace: visible.trailingSpace)
    }
}
