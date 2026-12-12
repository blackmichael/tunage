import AppKit
import QuartzCore

@MainActor
final class MarqueeText: NSView {
    private let line = CATextLayer()
    private let font: NSFont
    private let color: NSColor
    private let lineHeight: CGFloat
    private var text = ""
    private var textWidth: CGFloat = 0
    private var laidOutSize: NSSize?

    init(font: NSFont, color: NSColor = .labelColor) {
        self.font = font
        self.color = color
        lineHeight = ceil(font.ascender - font.descender + font.leading)
        super.init(frame: .zero)

        // Render the whole line in its own layer. Only the viewport clips it.
        clipsToBounds = true
        wantsLayer = true
        line.font = font
        line.fontSize = font.pointSize
        line.truncationMode = .end
        layer?.addSublayer(line)
        updateColor()

        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(displayOptionsChanged(_:)),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Not supported") }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: lineHeight)
    }

    func show(_ text: String) {
        guard self.text != text else { return }
        self.text = text
        textWidth = ceil((text as NSString).size(withAttributes: [.font: font]).width)
        setAccessibilityValue(text)
        toolTip = text.isEmpty ? nil : text
        invalidateLayout()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateScale()
        if window == nil { line.removeAnimation(forKey: "marquee") }
        invalidateLayout()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateScale()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColor()
    }

    override func layout() {
        super.layout()
        guard laidOutSize != bounds.size else { return }
        laidOutSize = bounds.size

        let overflow = textWidth - bounds.width
        let scroll = window != nil && bounds.width > 0 && overflow > 0
            && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        line.removeAnimation(forKey: "marquee")
        line.frame = NSRect(x: 0, y: (bounds.height - lineHeight) / 2,
                            width: scroll ? textWidth : bounds.width, height: lineHeight)
        line.string = text
        if scroll {
            let hold = 1.0
            let travel = overflow / 36
            let animation = CAKeyframeAnimation(keyPath: "transform.translation.x")
            animation.duration = 2 * hold + travel
            animation.keyTimes = [0, NSNumber(value: hold / animation.duration),
                                  NSNumber(value: (hold + travel) / animation.duration), 1]
            animation.values = [0, 0, -overflow, -overflow]
            animation.repeatCount = .infinity
            line.add(animation, forKey: "marquee")
        }
        CATransaction.commit()
    }

    @objc private func displayOptionsChanged(_ notification: Notification) { invalidateLayout() }

    private func invalidateLayout() {
        laidOutSize = nil
        needsLayout = true
    }

    private func updateScale() {
        line.contentsScale = window?.backingScaleFactor ?? 1
    }

    private func updateColor() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            line.foregroundColor = color.cgColor
        }
    }
}
