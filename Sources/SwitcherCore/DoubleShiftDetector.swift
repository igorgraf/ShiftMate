import Foundation

public enum ShiftSide: Equatable, Sendable { case left, right }

public struct DoubleShiftDetector: Sendable {
    private enum State: Sendable {
        case idle
        case firstDown(ShiftSide, Double)
        case between(ShiftSide, Double)
        case secondDown(ShiftSide, Double)
    }

    private var state: State = .idle
    public init() {}

    public mutating func cancel() { state = .idle }

    /// Returns true only on the release completing a second isolated tap.
    public mutating func shift(_ side: ShiftSide, isDown: Bool, at time: Double) -> Bool {
        switch (state, isDown) {
        case (.idle, true):
            state = .firstDown(side, time)
        case let (.firstDown(previous, start), false) where previous == side:
            state = time >= start && time - start <= 0.250 ? .between(side, time) : .idle
        case let (.between(previous, firstUp), true) where previous == side:
            if time >= firstUp && time - firstUp <= 0.350 {
                state = .secondDown(side, time)
            } else {
                state = .firstDown(side, time)
            }
        case let (.secondDown(previous, start), false) where previous == side:
            let valid = time >= start && time - start <= 0.250
            state = .idle
            return valid
        default:
            state = .idle
        }
        return false
    }
}
