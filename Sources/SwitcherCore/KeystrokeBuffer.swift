import Foundation

/// The word being typed, as physical keys. Kept in memory only, never written anywhere.
public struct TypedToken: Sendable, Equatable {
    public let strokes: [KeyStroke]
    /// The layout that was active while the keys were pressed.
    public let source: ScriptLanguage
    public let followedBySpace: Bool
    /// False when the caret may have been moved into the middle of existing text.
    public let boundaryKnown: Bool
}

/// Remembers the keys of the current word so it can be retyped in the other layout
/// in apps that do not expose their text. Any event that may move the caret resets it.
public struct KeystrokeBuffer: Sendable {
    public static let capacity = 48

    private var strokes: [KeyStroke] = []
    private var source: ScriptLanguage?
    private var spaceTyped = false
    private var boundaryKnown = true
    private var overflowed = false
    private var lastKeyAt: Double = 0

    public init() {}

    public var isEmpty: Bool { strokes.isEmpty }

    public mutating func reset(boundaryKnown known: Bool) {
        strokes = []
        source = nil
        spaceTyped = false
        boundaryKnown = known
        overflowed = false
    }

    public mutating func type(_ stroke: KeyStroke, source newSource: ScriptLanguage, at time: Double) {
        if spaceTyped { reset(boundaryKnown: true) }
        if let source, source != newSource { reset(boundaryKnown: false) }
        guard !overflowed else { return }
        guard strokes.count < Self.capacity else {
            strokes = []
            overflowed = true
            return
        }
        strokes.append(stroke)
        source = newSource
        lastKeyAt = time
    }

    /// Returns the finished word when a single space ends it.
    public mutating func space(at time: Double) -> TypedToken? {
        guard !spaceTyped, !overflowed, !strokes.isEmpty, let source else {
            reset(boundaryKnown: true)
            return nil
        }
        spaceTyped = true
        lastKeyAt = time
        return TypedToken(strokes: strokes, source: source, followedBySpace: true, boundaryKnown: boundaryKnown)
    }

    public mutating func backspace() {
        if overflowed { reset(boundaryKnown: false); return }
        if spaceTyped { spaceTyped = false; return }
        if strokes.isEmpty { reset(boundaryKnown: false); return }
        strokes.removeLast()
        if strokes.isEmpty { source = nil }
    }

    /// The word under the caret, if it was typed recently and nothing moved the caret since.
    public func current(at time: Double, maxAge: Double) -> TypedToken? {
        guard !overflowed, !strokes.isEmpty, let source, time >= lastKeyAt, time - lastKeyAt <= maxAge else { return nil }
        return TypedToken(strokes: strokes, source: source, followedBySpace: spaceTyped, boundaryKnown: boundaryKnown)
    }
}

public extension LayoutMapping {
    /// What the keys produce in the given layout. Nil when a key has no single character there.
    func text(for strokes: [KeyStroke], in language: ScriptLanguage) -> String? {
        var result = ""
        for stroke in strokes {
            guard let character = output(for: stroke, target: language) else { return nil }
            result.append(character)
        }
        return result.isEmpty ? nil : result
    }
}
