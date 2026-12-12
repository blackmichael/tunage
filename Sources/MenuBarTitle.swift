import AppKit

@MainActor
final class MenuBarTitle: NSView {
    private let icon = NSImageView(image: NSImage(systemSymbolName: "music.note", accessibilityDescription: nil)!)
    private let title = MarqueeText(font: .menuBarFont(ofSize: 0))

    init() {
        super.init(frame: .zero)
        icon.contentTintColor = .labelColor
        icon.imageScaling = .scaleProportionallyDown
        title.setAccessibilityElement(false)
        addSubview(icon)
        addSubview(title)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Not supported") }

    func show(_ text: String) { title.show(text) }

    // The status button, not its decorative title, handles clicks.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        let height = bounds.height
        let inset: CGFloat = 4
        icon.frame = NSRect(x: inset, y: (height - 16) / 2, width: 16, height: 16)
        let textStart = icon.frame.maxX + 6
        title.frame = NSRect(x: textStart, y: 0, width: max(0, bounds.width - textStart - inset), height: height)
    }
}
