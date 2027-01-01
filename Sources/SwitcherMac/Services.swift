import AppKit
import Carbon
import SwitcherCore

public final class InputSourceService {
    public struct Layout {
        public let id: String
        public let name: String
        public let source: TISInputSource
        public let data: CFData
    }

    public private(set) var english: Layout?
    public private(set) var russian: Layout?
    public private(set) var mapping = LayoutMapping(pairs: [])

    private static let englishMarkers = ["ABC", "USExtended", "USInternational", "British", "Australian", "Canadian", "Irish"]

    public init() { refresh() }

    public func language(ofID id: String?) -> ScriptLanguage? {
        guard let id else { return nil }
        if id == english?.id { return .english }
        if id == russian?.id { return .russian }
        return nil
    }

    public func refresh() {
        english = nil
        russian = nil
        guard let array = TISCreateInputSourceList(nil, false)?.takeRetainedValue() else { return }
        let count = CFArrayGetCount(array)
        for index in 0..<count {
            let source = unsafeBitCast(CFArrayGetValueAtIndex(array, index), to: TISInputSource.self)
            guard boolean(source, kTISPropertyInputSourceIsEnabled), boolean(source, kTISPropertyInputSourceIsSelectCapable),
                  let id = string(source, kTISPropertyInputSourceID),
                  let name = string(source, kTISPropertyLocalizedName),
                  let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { continue }
            let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue()
            let layout = Layout(id: id, name: name, source: source, data: data)
            if english == nil, Self.englishMarkers.contains(where: id.contains) || id.hasSuffix(".US") { english = layout }
            if russian == nil, id.contains("Russian") { russian = layout }
        }
        buildMapping()
    }

    public func currentID() -> String? {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else { return nil }
        return string(source, kTISPropertyInputSourceID)
    }

    public func select(_ target: ScriptLanguage) -> Bool {
        guard let layout = target == .english ? english : russian else { return false }
        guard TISSelectInputSource(layout.source) == noErr else { return false }
        return currentID() == layout.id
    }

    public func selectID(_ id: String) -> Bool {
        guard let layout = [english, russian].compactMap({ $0 }).first(where: { $0.id == id }) else { return false }
        return TISSelectInputSource(layout.source) == noErr && currentID() == id
    }

    public func character(keyCode: UInt16, shifted: Bool, capsLocked: Bool, source: ScriptLanguage) -> Character? {
        guard let layout = source == .english ? english : russian else { return nil }
        return translate(keyCode: keyCode, shifted: shifted, capsLocked: capsLocked, data: layout.data)
    }

    private func boolean(_ source: TISInputSource, _ key: CFString) -> Bool {
        guard let raw = TISGetInputSourceProperty(source, key) else { return false }
        return Unmanaged<CFBoolean>.fromOpaque(raw).takeUnretainedValue() == kCFBooleanTrue
    }

    private func string(_ source: TISInputSource, _ key: CFString) -> String? {
        guard let raw = TISGetInputSourceProperty(source, key) else { return nil }
        return Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String
    }

    private func buildMapping() {
        guard let english, let russian else { mapping = LayoutMapping(pairs: []); return }
        var pairs: [KeyPair] = []
        for key in UInt16(0)..<UInt16(128) {
            for shifted in [false, true] {
                for caps in [false, true] {
                    guard let en = translate(keyCode: key, shifted: shifted, capsLocked: caps, data: english.data),
                          let ru = translate(keyCode: key, shifted: shifted, capsLocked: caps, data: russian.data) else { continue }
                    pairs.append(KeyPair(stroke: KeyStroke(keyCode: key, shifted: shifted, capsLocked: caps), english: en, russian: ru))
                }
            }
        }
        mapping = LayoutMapping(pairs: pairs)
    }

    private func translate(keyCode: UInt16, shifted: Bool, capsLocked: Bool, data: CFData) -> Character? {
        guard let bytes = CFDataGetBytePtr(data) else { return nil }
        let modifiers = UInt32((shifted ? shiftKey : 0) | (capsLocked ? alphaLock : 0)) >> 8
        var dead: UInt32 = 0
        var length: Int = 0
        var output = [UniChar](repeating: 0, count: 4)
        let status: OSStatus = output.withUnsafeMutableBufferPointer { buffer in
            bytes.withMemoryRebound(to: UCKeyboardLayout.self, capacity: 1) { layout in
                UCKeyTranslate(layout, keyCode, UInt16(kUCKeyActionDown), modifiers,
                               UInt32(LMGetKbdType()), 0, &dead, buffer.count, &length, buffer.baseAddress!)
            }
        }
        guard status == noErr, dead == 0, length == 1 else { return nil }
        let scalar = output[0]
        guard scalar >= 32, scalar != 127, !(0xD800...0xDFFF).contains(Int(scalar)), let unicode = UnicodeScalar(scalar) else { return nil }
        return Character(unicode)
    }
}
