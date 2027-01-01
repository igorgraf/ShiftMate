import AppKit

final class FixtureDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow!

    func applicationDidFinishLaunching(_ notification: Notification) {
        let rect = NSRect(x: 0, y: 0, width: 650, height: 520)
        window = NSWindow(contentRect: rect, styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "ShiftMate — тестовые поля"
        window.center()
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 24, left: 24, bottom: 24, right: 24)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let intro = NSTextField(labelWithString: "Проверяйте здесь только вымышленные слова. Сообщения никуда не отправляются.")
        stack.addArrangedSubview(intro)
        let label1 = NSTextField(labelWithString: "Обычное поле")
        stack.addArrangedSubview(label1)
        let single = NSTextField(string: "")
        single.placeholderString = "Например: ghbdtn"
        single.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(single)
        single.widthAnchor.constraint(equalToConstant: 560).isActive = true

        let label2 = NSTextField(labelWithString: "Многострочное поле")
        stack.addArrangedSubview(label2)
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let multi = NSTextView(frame: NSRect(x: 0, y: 0, width: 560, height: 210))
        multi.isEditable = true
        scroll.documentView = multi
        scroll.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(scroll)
        scroll.widthAnchor.constraint(equalToConstant: 560).isActive = true
        scroll.heightAnchor.constraint(equalToConstant: 210).isActive = true

        stack.addArrangedSubview(NSTextField(labelWithString: "Защищённое поле: содержимое нельзя читать или менять"))
        let password = NSSecureTextField(string: "")
        password.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(password)
        password.widthAnchor.constraint(equalToConstant: 560).isActive = true

        stack.addArrangedSubview(NSTextField(labelWithString: "Только чтение"))
        let readonly = NSTextField(string: "ghbdtn")
        readonly.isEditable = false
        readonly.isSelectable = true
        stack.addArrangedSubview(readonly)
        readonly.widthAnchor.constraint(equalToConstant: 560).isActive = true

        window.contentView = NSView(frame: rect)
        window.contentView?.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: window.contentView!.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: window.contentView!.trailingAnchor),
            stack.topAnchor.constraint(equalTo: window.contentView!.topAnchor),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: window.contentView!.bottomAnchor)
        ])
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let delegate = FixtureDelegate()
app.delegate = delegate
app.run()
