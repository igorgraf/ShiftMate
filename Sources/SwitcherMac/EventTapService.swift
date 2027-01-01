import AppKit
import CoreGraphics
import SwitcherCore

public struct KeyObservation {
    public enum Kind { case shift(ShiftSide, Bool), keyDown, invalidate, scroll, pointer }
    public let kind: Kind
    public let keyCode: UInt16
    public let flags: CGEventFlags
    public let repeatKey: Bool
    public let time: Double
    public let revision: UInt64
}

public final class InputRevisionStore {
    private let lock = NSLock()
    private var number: UInt64 = 0
    public init() {}
    public func get() -> UInt64 { lock.lock(); defer { lock.unlock() }; return number }
    @discardableResult public func advance() -> UInt64 { lock.lock(); defer { lock.unlock() }; number &+= 1; return number }
}

public final class EventTapService {
    public var onObservation: ((KeyObservation) -> Void)?
    public var onTapFailure: (() -> Void)?
    public let revision = InputRevisionStore()
    private var tap: CFMachPort?
    private var runLoop: CFRunLoop?
    private var pressedShift: Set<UInt16> = []
    private var repeatedTimeouts = 0
    private let lifecycleLock = NSLock()
    private var starting = false

    public init() {}

    public var hasListenAccess: Bool { CGPreflightListenEventAccess() }

    public func requestListenAccess() -> Bool { CGRequestListenEventAccess() }

    public func start() {
        lifecycleLock.lock()
        let shouldStart = tap == nil && !starting
        if shouldStart { starting = true }
        lifecycleLock.unlock()
        guard shouldStart else { return }
        let thread = Thread { [weak self] in self?.runTap() }
        thread.name = "ShiftMate keyboard observer"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    public func stop() {
        guard let loop = runLoop else { return }
        CFRunLoopStop(loop)
        if let tap { CFMachPortInvalidate(tap) }
        tap = nil
        runLoop = nil
        pressedShift.removeAll()
        revision.advance()
    }

    private func runTap() {
        let types: [CGEventType] = [.flagsChanged, .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]
        let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        let pointer = Unmanaged.passUnretained(self).toOpaque()
        guard let created = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                              options: .listenOnly, eventsOfInterest: mask,
                                              callback: { _, type, event, info in
            guard let info else { return Unmanaged.passUnretained(event) }
            let service = Unmanaged<EventTapService>.fromOpaque(info).takeUnretainedValue()
            service.handle(type, event: event)
            return Unmanaged.passUnretained(event)
        }, userInfo: pointer) else {
            lifecycleLock.lock(); starting = false; lifecycleLock.unlock()
            DispatchQueue.main.async { [weak self] in self?.onTapFailure?() }
            return
        }
        lifecycleLock.lock(); tap = created; starting = false; lifecycleLock.unlock()
        runLoop = CFRunLoopGetCurrent()
        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, created, 0) else { return }
        CFRunLoopAddSource(runLoop, source, .commonModes)
        CGEvent.tapEnable(tap: created, enable: true)
        CFRunLoopRun()
        CFRunLoopRemoveSource(runLoop, source, .commonModes)
        CFMachPortInvalidate(created)
        lifecycleLock.lock(); tap = nil; lifecycleLock.unlock()
        runLoop = nil
    }

    private func handle(_ type: CGEventType, event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            revision.advance()
            pressedShift.removeAll()
            repeatedTimeouts += 1
            if repeatedTimeouts <= 3, let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            else { DispatchQueue.main.async { [weak self] in self?.onTapFailure?() } }
            return
        }
        repeatedTimeouts = 0
        if UnicodeTextInput.isOwnEvent(event) { return }
        let flags = event.flags
        let code = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
        let time = ProcessInfo.processInfo.systemUptime
        let repeated = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
        let kind: KeyObservation.Kind
        if type == .flagsChanged, code == 56 || code == 60 {
            let side: ShiftSide = code == 56 ? .left : .right
            if pressedShift.contains(code) {
                pressedShift.remove(code)
                kind = .shift(side, false)
            } else if flags.contains(.maskShift) {
                pressedShift.insert(code)
                kind = .shift(side, true)
            } else {
                revision.advance()
                kind = .invalidate
            }
        } else if type == .keyDown {
            revision.advance()
            kind = .keyDown
        } else if type == .scrollWheel {
            revision.advance()
            kind = .scroll
        } else if type == .leftMouseDown || type == .rightMouseDown || type == .otherMouseDown {
            revision.advance()
            kind = .pointer
        } else {
            revision.advance()
            kind = .invalidate
        }
        let observation = KeyObservation(kind: kind, keyCode: code, flags: flags,
                                         repeatKey: repeated, time: time, revision: revision.get())
        DispatchQueue.main.async { [weak self] in self?.onObservation?(observation) }
    }
}
