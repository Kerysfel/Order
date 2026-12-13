import AppKit

final class TaskDragPreview: NSView {
    private static let width: CGFloat = 306
    private static let compactHeight: CGFloat = 38
    private static let expandedHeight: CGFloat = 61
    private let destination = NSTextField(labelWithString: "")
    private let accent: NSColor
    private var currentHint: String?

    init(payload: TaskDrag, palette: PlannerPalette) {
        accent = NSColor(palette.accent)
        super.init(frame: NSRect(x: 0, y: 0, width: Self.width, height: Self.compactHeight))
        wantsLayer = true
        layer?.backgroundColor = NSColor(palette.surface).cgColor
        layer?.borderColor = NSColor(palette.border).cgColor
        layer?.borderWidth = 1
        layer?.cornerRadius = 11
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = palette.dark ? 0.45 : 0.17
        layer?.shadowRadius = 8
        layer?.shadowOffset = CGSize(width: 0, height: -3)

        let glyph = NSImageView(frame: NSRect(x: 12, y: 12, width: 23, height: 21))
        glyph.image = NSImage(systemSymbolName: "arrow.up.and.down", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .semibold))
        glyph.contentTintColor = accent
        glyph.setAccessibilityElement(false)
        addSubview(glyph)

        let title = NSTextField(labelWithString: payload.title.components(separatedBy: .newlines).joined(separator: " "))
        title.textColor = NSColor(palette.text)
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        title.lineBreakMode = .byTruncatingTail
        let countWidth: CGFloat = payload.ids.count > 1 ? 44 : 0
        title.frame = NSRect(x: 39, y: 9, width: bounds.width - 51 - countWidth, height: 20)
        addSubview(title)

        if payload.ids.count > 1 {
            let count = NSTextField(labelWithString: "×\(payload.ids.count)")
            count.frame = NSRect(x: bounds.width - 47, y: 10, width: 35, height: 18)
            count.alignment = .center
            count.font = .monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
            count.textColor = accent
            count.drawsBackground = true
            count.backgroundColor = NSColor(palette.accentSoft)
            count.wantsLayer = true
            count.layer?.cornerRadius = 5
            count.layer?.masksToBounds = true
            count.setAccessibilityLabel("Выбрано задач: \(payload.ids.count)")
            addSubview(count)
        }

        destination.font = .systemFont(ofSize: 11, weight: .medium)
        destination.lineBreakMode = .byTruncatingTail
        destination.frame = NSRect(x: 39, y: 33, width: bounds.width - 51, height: 17)
        destination.isHidden = true
        destination.textColor = accent
        addSubview(destination)
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func follow(_ windowPoint: NSPoint, inside container: NSView) {
        let pointer = container.convert(windowPoint, from: nil)
        let margin: CGFloat = 12
        let offset: CGFloat = 17
        let area = container.bounds.insetBy(dx: margin, dy: margin)

        let right = pointer.x + offset
        let left = pointer.x - offset - frame.width
        let horizontal = right + frame.width <= area.maxX ? right : left
        let below = container.isFlipped ? pointer.y + offset : pointer.y - offset - frame.height
        let above = container.isFlipped ? pointer.y - offset - frame.height : pointer.y + offset
        let vertical = below >= area.minY && below + frame.height <= area.maxY ? below : above
        let next = NSPoint(x: max(area.minX, min(horizontal, area.maxX - frame.width)),
                           y: max(area.minY, min(vertical, area.maxY - frame.height)))
        if frame.origin != next { setFrameOrigin(next) }
    }

    func showDestination(_ hint: String?) {
        guard currentHint != hint else { return }
        currentHint = hint
        destination.stringValue = hint ?? ""
        destination.isHidden = hint == nil
        setFrameSize(NSSize(width: Self.width, height: hint == nil ? Self.compactHeight : Self.expandedHeight))
    }
}

final class TaskInsertionMarker: NSView {
    private let color: NSColor

    init(color: NSColor) {
        self.color = color
        super.init(frame: .zero)
        isHidden = true
        wantsLayer = true
    }

    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func containsWindowPoint(_ point: NSPoint) -> Bool {
        !isHidden && bounds.contains(convert(point, from: nil))
    }

    func show(_ rectangle: NSRect?) {
        guard let rectangle else {
            if !isHidden { isHidden = true }
            return
        }
        if frame != rectangle {
            frame = rectangle
            needsDisplay = true
        }
        if isHidden { isHidden = false }
    }

    override func draw(_ dirtyRect: NSRect) {
        let inset = bounds.insetBy(dx: 0.75, dy: 0.75)
        guard !inset.isEmpty else { return }
        let path = NSBezierPath(roundedRect: inset, xRadius: 4, yRadius: 4)
        color.withAlphaComponent(0.10).setFill()
        path.fill()
        color.withAlphaComponent(0.62).setStroke()
        path.lineWidth = 1
        path.setLineDash([4, 3], count: 2, phase: 0)
        path.stroke()
    }
}
