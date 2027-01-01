import Foundation

public enum ScriptLanguage: String, Sendable { case english, russian }

public struct KeyStroke: Hashable, Sendable {
    public let keyCode: UInt16
    public let shifted: Bool
    public let capsLocked: Bool
    public init(keyCode: UInt16, shifted: Bool, capsLocked: Bool) {
        self.keyCode = keyCode
        self.shifted = shifted
        self.capsLocked = capsLocked
    }
}

public struct KeyPair: Sendable {
    public let stroke: KeyStroke
    public let english: Character
    public let russian: Character
    public init(stroke: KeyStroke, english: Character, russian: Character) {
        self.stroke = stroke
        self.english = english
        self.russian = russian
    }
}

public struct LayoutMapping: Sendable {
    private let byStroke: [KeyStroke: KeyPair]
    private let enToRu: [Character: Character]
    private let ruToEn: [Character: Character]

    public init(pairs: [KeyPair]) {
        var strokes: [KeyStroke: KeyPair] = [:]
        var forward: [Character: Set<Character>] = [:]
        var reverse: [Character: Set<Character>] = [:]
        for pair in pairs {
            strokes[pair.stroke] = pair
            forward[pair.english, default: []].insert(pair.russian)
            reverse[pair.russian, default: []].insert(pair.english)
        }
        byStroke = strokes
        enToRu = forward.compactMapValues { $0.count == 1 ? $0.first : nil }
        ruToEn = reverse.compactMapValues { $0.count == 1 ? $0.first : nil }
    }

    public func output(for stroke: KeyStroke, target: ScriptLanguage) -> Character? {
        guard let pair = byStroke[stroke] else { return nil }
        return target == .russian ? pair.russian : pair.english
    }

    public func convert(_ text: String, from source: ScriptLanguage) -> String? {
        let table = source == .english ? enToRu : ruToEn
        var result = ""
        for character in text {
            guard let converted = table[character] else { return nil }
            result.append(converted)
        }
        return result.isEmpty ? nil : result
    }

    public func isWordKey(_ character: Character, source: ScriptLanguage) -> Bool {
        let target = source == .english ? enToRu[character] : ruToEn[character]
        return target != nil && (character.isBasicLatinLetter || character.isRussianLetter || target!.isBasicLatinLetter || target!.isRussianLetter)
    }
}

public extension Character {
    var isBasicLatinLetter: Bool {
        unicodeScalars.count == 1 && unicodeScalars.first.map { (65...90).contains($0.value) || (97...122).contains($0.value) } == true
    }
    var isRussianLetter: Bool {
        unicodeScalars.count == 1 && unicodeScalars.first.map {
            (0x410...0x44F).contains($0.value) || $0.value == 0x401 || $0.value == 0x451
        } == true
    }
}
