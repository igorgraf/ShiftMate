import AppKit
import SwitcherMac

/// The menu bar mark: the letter Ы whose second stroke is a text cursor.
/// The letter never changes; the cursor tells the state by shape first and by colour second,
/// so the states stay distinguishable in a monochrome menu bar.
/// Geometry follows the logo kit on a 20 × 16 pt grid with y pointing down.
enum StatusIcon {
    static let brand = NSColor(srgbRed: 1.0, green: 0.353, blue: 0.235, alpha: 1)
    static let done = NSColor(srgbRed: 0.169, green: 0.714, blue: 0.451, alpha: 1)
    static let warning = NSColor(srgbRed: 1.0, green: 0.624, blue: 0.039, alpha: 1)

    enum Cursor { case solid, outline, pause, exclamation, lock, check }

    static func image(for health: RuntimeController.Health, colored: Bool, justFixed: Bool) -> NSImage {
        let cursor: Cursor
        let tint: NSColor?
        switch health {
        case _ where justFixed:
            cursor = colored ? .solid : .check; tint = done
        case .working:
            cursor = .solid; tint = brand
        case .manualOnly, .starting:
            cursor = .outline; tint = nil
        case .paused:
            cursor = .pause; tint = nil
        case .secureInput:
            cursor = .lock; tint = warning
        case .needsAccessibility, .needsInputMonitoring, .noLayouts, .tapFailed:
            cursor = .exclamation; tint = warning
        }
        let accent = colored ? tint : nil
        let image = NSImage(size: NSSize(width: 20, height: 16), flipped: true) { _ in
            // A template image is recoloured by macOS. A two-colour one is not, so its letter
            // follows the menu bar's appearance each time it is drawn.
            let dark = NSAppearance.currentDrawing().bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let ink: NSColor = accent != nil && dark ? .white : .black
            ink.setFill()
            letter().fill()
            draw(cursor, color: accent ?? ink)
            return true
        }
        image.isTemplate = accent == nil
        image.accessibilityDescription = "ShiftMate"
        return image
    }

    /// The soft sign half of Ы: a 3 pt stem and a bowl with a real hole.
    private static func letter() -> NSBezierPath {
        let path = NSBezierPath()
        path.windingRule = .evenOdd
        path.move(to: NSPoint(x: 2, y: 2))
        path.line(to: NSPoint(x: 5, y: 2))
        path.line(to: NSPoint(x: 5, y: 6))
        path.line(to: NSPoint(x: 9, y: 6))
        path.appendArc(withCenter: NSPoint(x: 9, y: 10), radius: 4, startAngle: -90, endAngle: 90)
        path.line(to: NSPoint(x: 2, y: 14))
        path.close()
        path.move(to: NSPoint(x: 5, y: 8.5))
        path.line(to: NSPoint(x: 9, y: 8.5))
        path.appendArc(withCenter: NSPoint(x: 9, y: 10), radius: 1.5, startAngle: -90, endAngle: 90)
        path.line(to: NSPoint(x: 5, y: 11.5))
        path.close()
        return path
    }

    private static func draw(_ cursor: Cursor, color: NSColor) {
        color.set()
        func bar(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) {
            NSBezierPath(rect: NSRect(x: x, y: y, width: width, height: height)).fill()
        }
        let path = NSBezierPath()
        switch cursor {
        case .solid:
            bar(15, 0.5, 2.5, 15)
        case .outline:
            path.appendRect(NSRect(x: 15.5, y: 1, width: 2, height: 14))
            path.lineWidth = 1
            path.stroke()
        case .pause:
            bar(14.5, 4, 1.5, 8)
            bar(17.5, 4, 1.5, 8)
        case .exclamation:
            bar(15, 1, 2.5, 9)
            bar(15, 12, 2.5, 2.5)
        case .lock:
            NSBezierPath(roundedRect: NSRect(x: 14.5, y: 8, width: 5.5, height: 6), xRadius: 1, yRadius: 1).fill()
            path.move(to: NSPoint(x: 15.5, y: 8))
            path.line(to: NSPoint(x: 15.5, y: 6.25))
            path.appendArc(withCenter: NSPoint(x: 17.25, y: 6.25), radius: 1.75, startAngle: 180, endAngle: 360)
            path.line(to: NSPoint(x: 19, y: 8))
            path.lineWidth = 1.3
            path.stroke()
        case .check:
            path.move(to: NSPoint(x: 14.25, y: 8.5))
            path.line(to: NSPoint(x: 16, y: 10.5))
            path.line(to: NSPoint(x: 19.25, y: 5.5))
            path.lineWidth = 1.6
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            path.stroke()
        }
    }
}
