import AppKit

/// Menu row that can draw a full-width pressure tint behind its text.
final class MemoryMenuItemView: NSView {

    private static let rowHeight: CGFloat = 22
    private static let horizontalPadding: CGFloat = 10
    private static let font = NSFont.menuFont(ofSize: 0)

    private let label = NSTextField(labelWithString: "Memory: --")
    private var shadingColor: NSColor?

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        // NSMenu stretches custom views to the row width only when the view
        // opts into flexible-width autoresizing. Without this the tint stops
        // at the text width instead of covering the whole menu row.
        autoresizingMask = [.width]
        label.font = Self.font
        label.textColor = .disabledControlTextColor
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor,
                                           constant: Self.horizontalPadding),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor,
                                            constant: -Self.horizontalPadding),
            label.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        frame.size = NSSize(width: Self.width(for: label.stringValue),
                            height: Self.rowHeight)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(text: String, shading: NSColor?) {
        label.stringValue = text
        shadingColor = shading
        let width = Self.width(for: text)
        if frame.width < width {
            frame.size = NSSize(width: width, height: Self.rowHeight)
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let shadingColor else { return }
        shadingColor.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 0, dy: 1),
                     xRadius: 4, yRadius: 4).fill()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    private static func width(for text: String) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
            + horizontalPadding * 2
    }
}
