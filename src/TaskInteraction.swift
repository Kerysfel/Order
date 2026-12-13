import AppKit
import SwiftUI

struct TaskDrag {
    let ids: Set<String>
    let scope: String
    let title: String
    let schedulableCount: Int
}

struct TaskDropDestination {
    let title: String
    var requiresSchedule = false
    let perform: (TaskDrag) -> Void

    func accepts(_ drag: TaskDrag) -> Bool {
        !requiresSchedule || drag.schedulableCount > 0
    }

    func hint(for drag: TaskDrag) -> String {
        if requiresSchedule, drag.schedulableCount < drag.ids.count {
            return "\(title) · \(drag.schedulableCount) из \(drag.ids.count)"
        }
        return title
    }
}

struct TaskInsertionNeighbors {
    struct Row: Hashable {
        let scope: String
        let id: String
    }

    let id: String
    let scope: String
    let above: String?
    let below: String?

    var row: Row { Row(scope: scope, id: id) }

    func gap(after: Bool) -> (upper: Row?, lower: Row?) {
        if after { return (row, below.map { Row(scope: scope, id: $0) }) }
        return (above.map { Row(scope: scope, id: $0) }, row)
    }
}

enum TaskMenuItem {
    case command(String, icon: String, destructive: Bool = false, perform: () -> Void)
    case submenu(String, icon: String, items: [Self])
    case divider

    static func native(_ items: [Self]) -> NSMenu {
        let menu = NSMenu()
        for item in items {
            switch item {
            case let .command(title, icon, _, perform):
                let entry = NativeTaskMenuCommand(title: title, icon: icon, perform: perform)
                menu.addItem(entry)
            case let .submenu(title, icon, entries):
                let entry = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                entry.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
                menu.addItem(entry)
                menu.setSubmenu(native(entries), for: entry)
            case .divider: menu.addItem(.separator())
            }
        }
        return menu
    }
}

private final class NativeTaskMenuCommand: NSMenuItem {
    private let perform: () -> Void

    init(title: String, icon: String, perform: @escaping () -> Void) {
        self.perform = perform
        super.init(title: title, action: #selector(activate), keyEquivalent: "")
        target = self
        image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
    }

    required init(coder: NSCoder) { fatalError("Task menus are built in code.") }

    @objc private func activate() { perform() }
}

struct TaskMenuContent: View {
    let items: [TaskMenuItem]

    var body: some View {
        ForEach(Array(items.enumerated()), id: \.offset) { _, item in
            switch item {
            case let .command(title, icon, destructive, perform):
                Button(role: destructive ? .destructive : nil, action: perform) {
                    Label(title, systemImage: icon)
                }
            case let .submenu(title, icon, entries):
                Menu {
                    TaskMenuContent(items: entries)
                } label: {
                    Label(title, systemImage: icon)
                }
            case .divider: Divider()
            }
        }
    }
}

struct TaskRowInput: NSViewRepresentable {
    let palette: PlannerPalette
    let activate: (Int, NSEvent.ModifierFlags) -> Void
    let context: () -> [TaskMenuItem]
    let drag: () -> TaskDrag?
    let keyboard: (NSEvent) -> Bool
    var leadingClick: (() -> Void)? = nil

    static let leadingWidth: CGFloat = 43

    func makeNSView(context: Context) -> InputView { InputView(input: self) }
    func updateNSView(_ view: InputView, context: Context) { view.input = self }

    final class InputView: NSView {
        var input: TaskRowInput
        private var down: NSPoint?
        private var startedOnLeadingControl = false

        init(input: TaskRowInput) {
            self.input = input
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }
        override var acceptsFirstResponder: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            window?.makeFirstResponder(self)
            if event.modifierFlags.contains(.control) {
                rightMouseDown(with: event)
                return
            }
            down = event.locationInWindow
            startedOnLeadingControl = convert(event.locationInWindow, from: nil).x < TaskRowInput.leadingWidth
        }

        override func mouseUp(with event: NSEvent) {
            guard let down else { return }
            self.down = nil
            let point = event.locationInWindow
            guard hypot(point.x - down.x, point.y - down.y) < 5,
                  bounds.contains(convert(point, from: nil)) else { return }

            if startedOnLeadingControl, let leadingClick = input.leadingClick,
               event.modifierFlags.intersection([.command, .shift, .option]).isEmpty {
                if event.clickCount == 1 { leadingClick() }
            } else {
                input.activate(event.clickCount, event.modifierFlags)
            }
        }

        override func mouseDragged(with event: NSEvent) {
            guard let down else { return }
            let point = event.locationInWindow
            guard hypot(point.x - down.x, point.y - down.y) >= 5 else { return }
            self.down = nil
            guard let window, let payload = input.drag() else { return }
            TaskDropRegistry.shared.begin(payload, at: point, in: window, scrollView: enclosingScrollView,
                                          palette: input.palette)
        }

        override func rightMouseDown(with event: NSEvent) {
            window?.makeFirstResponder(self)
            let actions = input.context()
            guard !actions.isEmpty else { return }
            NSMenu.popUpContextMenu(TaskMenuItem.native(actions), with: event, for: self)
        }

        override func keyDown(with event: NSEvent) {
            if !input.keyboard(event) { super.keyDown(with: event) }
        }

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            if event.modifierFlags.contains(.command), input.keyboard(event) { return true }
            return super.performKeyEquivalent(with: event)
        }
    }
}

@MainActor
private final class TaskDropRegistry {
    static let shared = TaskDropRegistry()

    private final class Session {
        let payload: TaskDrag
        let preview: TaskDragPreview?
        let marker: TaskInsertionMarker?
        weak var window: NSWindow?
        weak var scrollView: NSScrollView?
        var point: NSPoint?
        var ending = false

        init(payload: TaskDrag, window: NSWindow, scrollView: NSScrollView?, point: NSPoint,
             preview: TaskDragPreview?, marker: TaskInsertionMarker?) {
            self.payload = payload
            self.window = window
            self.scrollView = scrollView
            self.point = point
            self.preview = preview
            self.marker = marker
        }
    }

    private struct TargetFrame {
        weak var view: TaskDropProbe.Probe?
        let rectangle: NSRect
        let rowBounds: NSRect
        let midpoint: CGFloat
    }

    private let targets = NSHashTable<TaskDropProbe.Probe>.weakObjects()
    private let overlays = NSHashTable<TaskDragOverlay.HostView>.weakObjects()
    private var frames: [TargetFrame] = []
    private var rowFrames: [TaskInsertionNeighbors.Row: TargetFrame] = [:]
    private var headingFrames: [String: NSRect] = [:]
    private var geometryDirty = true
    private var session: Session?
    private var pendingFrame: DispatchWorkItem?
    private var inputMonitor: Any?
    private var closeObserver: NSObjectProtocol?
    private weak var active: TaskDropProbe.Probe?
    private var insertionAfter: Bool?
    private weak var displacedUpper: TaskDropProbe.Probe?
    private weak var displacedLower: TaskDropProbe.Probe?
    private let rowDisplacement: CGFloat = 5

    func register(_ target: TaskDropProbe.Probe) {
        targets.add(target)
        geometryDirty = true
    }

    func unregister(_ target: TaskDropProbe.Probe) {
        targets.remove(target)
        geometryDirty = true
    }

    func register(_ overlay: TaskDragOverlay.HostView) {
        overlays.add(overlay)
    }

    func unregister(_ overlay: TaskDragOverlay.HostView) {
        overlays.remove(overlay)
    }

    func begin(_ payload: TaskDrag, at point: NSPoint, in window: NSWindow, scrollView: NSScrollView?,
               palette: PlannerPalette) {
        cancel()
        let content = overlays.allObjects.first { $0.window === window }
        let marker = content.map { content in
            let marker = TaskInsertionMarker(color: NSColor(palette.accent))
            content.addSubview(marker)
            return marker
        }
        let preview = content.map { content in
            let preview = TaskDragPreview(payload: payload, palette: palette)
            preview.follow(point, inside: content)
            content.addSubview(preview, positioned: .above, relativeTo: nil)
            return preview
        }
        session = Session(payload: payload, window: window, scrollView: scrollView, point: point,
                          preview: preview, marker: marker)
        geometryDirty = true
        NSCursor.closedHand.set()
        inputMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp, .keyDown]) { [weak self] event in
            guard let self else { return event }
            return self.handle(event)
        }
        closeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: window, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.requestEnd(at: nil) }
        }
        scheduleFrame()
    }

    private func handle(_ event: NSEvent) -> NSEvent? {
        guard let session else { return event }
        switch event.type {
        case .leftMouseDragged:
            guard !session.ending else { return nil }
            session.point = event.window === session.window ? event.locationInWindow : nil
            scheduleFrame()
            return nil
        case .leftMouseUp:
            requestEnd(at: event.window === session.window ? event.locationInWindow : nil)
            return nil
        case .keyDown where event.keyCode == 53:
            requestEnd(at: nil)
            return nil
        default:
            return event
        }
    }

    private func scheduleFrame() {
        guard let session, !session.ending, pendingFrame == nil else { return }
        let work = DispatchWorkItem { [weak self, weak session] in
            guard let self, let session, self.session === session, !session.ending else { return }
            self.updateFrame(session)
        }
        pendingFrame = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(16), execute: work)
    }

    private func updateFrame(_ session: Session) {
        pendingFrame = nil
        guard let window = session.window else { cancel(); return }
        guard let point = session.point else {
            updateHover(nil, in: session)
            session.preview?.isHidden = true
            return
        }
        if geometryDirty { measureTargets(in: window) }
        let scrolled = !isAboveHeading(point, scope: session.payload.scope) && scrollIfNeeded(session, point: point)
        if scrolled { measureTargets(in: window) }
        let placement = dropPlacement(at: point, in: session, usesPreview: !scrolled)
        updateHover(placement, in: session)
        if let preview = session.preview, let content = preview.superview {
            preview.isHidden = false
            preview.follow(point, inside: content)
        }
        if scrolled { scheduleFrame() }
    }

    private func updateHover(_ placement: (target: TargetFrame, after: Bool)?, in session: Session) {
        if active !== placement?.target.view {
            active?.highlight(false)
            active = placement?.target.view
            active?.highlight(true)
            session.preview?.showDestination(active?.input.hint(session.payload))
        }
        updateInsertion(at: placement, session: session)
    }

    private func measureTargets(in window: NSWindow) {
        var measured: [TargetFrame] = []
        var rows: [TaskInsertionNeighbors.Row: TargetFrame] = [:]
        var headings: [String: NSRect] = [:]
        for target in targets.allObjects where target.window === window && !target.isHiddenOrHasHiddenAncestor {
            let dropBounds = target.input.style == .insertion ? target.bounds.insetBy(dx: 0, dy: -4) : target.bounds
            let visible = dropBounds.intersection(target.visibleRect)
            guard !visible.isNull, !visible.isEmpty else { continue }
            let rectangle = target.convert(visible, to: nil)
            if let scope = target.input.headingScope {
                headings[scope] = rectangle
                continue
            }
            let bounds = target.convert(target.bounds, to: nil)
            let frame = TargetFrame(view: target, rectangle: rectangle,
                                    rowBounds: bounds, midpoint: bounds.midY)
            if let row = target.input.neighbors?.row { rows[row] = frame }
            measured.append(frame)
        }
        frames = measured
        rowFrames = rows
        headingFrames = headings
        geometryDirty = false
    }

    private func isAboveHeading(_ point: NSPoint, scope: String) -> Bool {
        guard let heading = headingFrames[scope], (heading.minX...heading.maxX).contains(point.x) else {
            return false
        }
        return point.y >= heading.minY
    }

    private func hitTarget(at point: NSPoint, payload: TaskDrag) -> TargetFrame? {
        frames.first { frame in
            frame.rectangle.contains(point) && frame.view?.input.accepts(payload) == true
        }
    }

    private func dropPlacement(at point: NSPoint, in session: Session,
                               usesPreview: Bool) -> (target: TargetFrame, after: Bool)? {
        let hit = hitTarget(at: point, payload: session.payload)
        if let hit, hit.view?.input.style == .outline { return (hit, false) }
        guard !isAboveHeading(point, scope: session.payload.scope) else { return nil }
        if usesPreview, let after = insertionAfter, session.marker?.containsWindowPoint(point) == true,
           let row = active?.input.neighbors?.row, let target = rowFrames[row],
           target.view?.input.accepts(session.payload) == true {
            return (target, after)
        }
        guard let target = hit else { return nil }
        return (target, point.y <= target.midpoint)
    }

    private func updateInsertion(at placement: (target: TargetFrame, after: Bool)?, session: Session) {
        guard let placement, let neighbors = placement.target.view?.input.neighbors else {
            insertionAfter = nil
            displace(upper: nil, lower: nil)
            session.marker?.show(nil)
            return
        }
        insertionAfter = placement.after
        let hit = placement.target
        let gap = neighbors.gap(after: placement.after)
        let upper = gap.upper.flatMap { rowFrames[$0] }
        let lower = gap.lower.flatMap { rowFrames[$0] }
        displace(upper: upper?.view, lower: lower?.view)

        guard let marker = session.marker, let overlay = marker.superview else { return }
        let spacing: CGFloat = 7
        let gapTop = upper.map { $0.rowBounds.minY + rowDisplacement } ?? (hit.rowBounds.maxY + spacing)
        let top = min(gapTop, headingFrames[neighbors.scope]?.minY ?? gapTop)
        let bottom = lower.map { $0.rowBounds.maxY - rowDisplacement } ?? (hit.rowBounds.minY - spacing)
        let x = hit.rowBounds.minX + 6
        let width = max(0, hit.rowBounds.width - 12)
        var space = NSRect(x: x, y: bottom + 1, width: width, height: max(0, top - bottom - 2))
        if let clip = session.scrollView?.contentView {
            space = space.intersection(clip.convert(clip.bounds, to: nil))
        }
        marker.show(space.isEmpty || space.isNull ? nil : overlay.convert(space, from: nil))
    }

    private func displace(upper: TaskDropProbe.Probe?, lower: TaskDropProbe.Probe?) {
        guard displacedUpper !== upper || displacedLower !== lower else { return }
        if displacedUpper !== upper && displacedUpper !== lower { displacedUpper?.displace(0) }
        if displacedLower !== upper && displacedLower !== lower { displacedLower?.displace(0) }
        displacedUpper = upper
        displacedLower = lower
        upper?.displace(-rowDisplacement)
        lower?.displace(rowDisplacement)
    }

    private func scrollIfNeeded(_ session: Session, point: NSPoint) -> Bool {
        guard let scroll = session.scrollView else { return false }
        let clip = scroll.contentView
        let viewport = clip.convert(clip.bounds, to: nil)
        guard viewport.contains(point) else { return false }
        let margin = min(36, viewport.height / 4)
        guard margin > 0 else { return false }
        let top = viewport.maxY - point.y
        let bottom = point.y - viewport.minY
        let distance = min(top, bottom)
        guard distance < margin else { return false }

        let speed = max(2, 22 * (1 - distance / margin))
        let step = (bottom < top ? speed : -speed) * (clip.isFlipped ? 1 : -1)
        let before = clip.bounds.origin
        let desired = clip.bounds.offsetBy(dx: 0, dy: step)
        let origin = clip.constrainBoundsRect(desired).origin
        guard abs(origin.y - before.y) >= 0.5 else { return false }
        clip.scroll(to: origin)
        scroll.reflectScrolledClipView(clip)
        return true
    }

    private func requestEnd(at point: NSPoint?) {
        guard let ending = session, !ending.ending else { return }
        ending.ending = true
        pendingFrame?.cancel()
        pendingFrame = nil
        DispatchQueue.main.async { [weak self, weak ending] in
            guard let self, let ending, self.session === ending else { return }
            var placement: (target: TargetFrame, after: Bool)?
            if let point, let window = ending.window {
                self.measureTargets(in: window)
                placement = self.dropPlacement(at: point, in: ending, usesPreview: true)
            }
            let receive = placement?.target.view?.input.receive
            let after = placement?.after ?? false
            self.cancel()
            receive?(ending.payload, after)
        }
    }

    private func cancel() {
        pendingFrame?.cancel()
        pendingFrame = nil
        let monitor = inputMonitor
        let observer = closeObserver
        inputMonitor = nil
        closeObserver = nil
        let ending = session
        session = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        if let observer { NotificationCenter.default.removeObserver(observer) }
        if ending != nil { NSCursor.arrow.set() }
        ending?.preview?.removeFromSuperview()
        ending?.marker?.removeFromSuperview()
        active?.highlight(false)
        active = nil
        insertionAfter = nil
        displace(upper: nil, lower: nil)
        frames.removeAll(keepingCapacity: true)
        rowFrames.removeAll(keepingCapacity: true)
        headingFrames.removeAll(keepingCapacity: true)
    }
}

struct TaskDragOverlay: NSViewRepresentable {
    func makeNSView(context: Context) -> HostView { HostView() }
    func updateNSView(_ view: HostView, context: Context) {}

    final class HostView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil { TaskDropRegistry.shared.unregister(self) }
            else { TaskDropRegistry.shared.register(self) }
        }
    }
}

private struct TaskDropProbe: NSViewRepresentable {
    enum Style { case outline, insertion, boundary }

    let color: NSColor
    let style: Style
    let accepts: (TaskDrag) -> Bool
    let hint: (TaskDrag) -> String?
    let receive: (TaskDrag, Bool) -> Void
    var neighbors: TaskInsertionNeighbors? = nil
    var shift: ((CGFloat) -> Void)? = nil
    var headingScope: String? = nil

    func makeNSView(context: Context) -> Probe { Probe(input: self) }
    func updateNSView(_ view: Probe, context: Context) { view.input = self }

    final class Probe: NSView {
        var input: TaskDropProbe
        private var highlighted = false
        private var displacement: CGFloat = 0

        init(input: TaskDropProbe) {
            self.input = input
            super.init(frame: .zero)
            if input.style == .outline { wantsLayer = true }
        }

        required init?(coder: NSCoder) { nil }
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil { TaskDropRegistry.shared.unregister(self) }
            else { TaskDropRegistry.shared.register(self) }
        }

        func highlight(_ value: Bool) {
            guard input.style == .outline, highlighted != value else { return }
            highlighted = value
            needsDisplay = true
        }

        func displace(_ distance: CGFloat) {
            guard displacement != distance else { return }
            displacement = distance
            input.shift?(distance)
        }

        override func draw(_ dirtyRect: NSRect) {
            guard highlighted else { return }
            let panel = NSBezierPath(roundedRect: bounds.insetBy(dx: 1.25, dy: 1.25), xRadius: 7, yRadius: 7)
            input.color.withAlphaComponent(0.18).setFill()
            panel.fill()
            input.color.setStroke()
            panel.lineWidth = 2.5
            panel.stroke()
        }
    }
}

struct TaskDropSectionBoundary: ViewModifier {
    let scope: String

    func body(content: Content) -> some View {
        content.overlay {
            TaskDropProbe(color: .clear, style: .boundary, accepts: { _ in false },
                          hint: { _ in nil }, receive: { _, _ in }, headingScope: scope)
                .accessibilityHidden(true)
                .allowsHitTesting(false)
        }
    }
}

struct TaskDropHighlight: ViewModifier {
    let palette: PlannerPalette
    let destination: TaskDropDestination?

    @ViewBuilder func body(content: Content) -> some View {
        if let destination {
            content.overlay {
                TaskDropProbe(color: NSColor(palette.accent), style: .outline,
                              accepts: destination.accepts, hint: { destination.hint(for: $0) },
                              receive: { payload, _ in destination.perform(payload) })
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
            }
        } else {
            content
        }
    }
}

struct TaskRowDrop: ViewModifier {
    let palette: PlannerPalette
    let neighbors: TaskInsertionNeighbors
    let accepts: (TaskDrag) -> Bool
    let receive: ((TaskDrag, Bool) -> Void)?
    @PlannerState private var displacement: CGFloat = 0

    @ViewBuilder func body(content: Content) -> some View {
        if let receive {
            content
                .offset(y: displacement)
                .overlay {
                    TaskDropProbe(color: NSColor(palette.accent), style: .insertion, accepts: accepts, hint: { _ in nil },
                                  receive: receive, neighbors: neighbors, shift: { displacement = $0 })
                        .accessibilityHidden(true)
                        .allowsHitTesting(false)
                }
        } else {
            content
        }
    }
}
