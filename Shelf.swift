import AppKit

enum ShelfSide: String { case left, bottom, right }

@MainActor
final class ActionButton: NSButton {
    var invoke: (ActionButton) -> Void = { _ in }
    var onHover: (() -> Void)?
    var representedApp: ShelfItem?
    private var press: NSPoint?
    private var crossedThreshold = false
    var context: (() -> NSMenu)?
    private var area: NSTrackingArea?
    let label: String
    let handle: Bool

    init(label: String, icon: NSImage? = nil, frame: NSRect = .zero, handle: Bool = false) {
        self.label = label
        self.handle = handle
        super.init(frame: frame)
        title = ""
        target = self
        action = #selector(performAction)
        isBordered = false
        imagePosition = .imageOnly
        imageScaling = .scaleProportionallyUpOrDown
        image = icon
        setAccessibilityLabel(label)
        cell?.setAccessibilityLabel(label)
        identifier = NSUserInterfaceItemIdentifier(label)
        focusRingType = .exterior
    }
    required init?(coder: NSCoder) { fatalError() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        // A flipped button can exclude its last row. Include the physical bottom edge.
        if handle && frame.contains(point) { return self }
        return super.hitTest(point)
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        // AppKit can ask for a Control-click menu before dispatching mouseDown.
        if event.modifierFlags.contains(.control), openTabs(event) { return nil }
        return context?() ?? super.menu(for: event)
    }
    @objc private func performAction() { invoke(self) }

    private func openTabs(_ event: NSEvent) -> Bool {
        guard let app = representedApp, let shelf = superview as? ShelfView else { return false }
        return shelf.onBrowserMenu?(app, self, event) ?? false
    }

    override func rightMouseDown(with event: NSEvent) {
        if !openTabs(event) { super.rightMouseDown(with: event) }
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control), openTabs(event) { return }
        let shelf = superview as? ShelfView
        if let shelf, let item = representedApp, item.id != AppCatalog.finderID,
           !event.modifierFlags.contains(.control) {
            shelf.beginPress(self)
            press = event.locationInWindow
            crossedThreshold = false
            isHighlighted = true
            needsDisplay = true
            return
        }
        shelf?.freeze()
        defer { shelf?.resume() }
        if !handle && !bounds.contains(convert(event.locationInWindow, from: nil)) {
            // Include the few points between the icon and the screen edge.
            if let up = window?.nextEvent(matching: .leftMouseUp, until: .distantFuture,
                                          inMode: .eventTracking, dequeue: true),
               let shelf, shelf.button(at: shelf.convert(up.locationInWindow, from: nil)) === self {
                invoke(self)
            }
        } else { super.mouseDown(with: event) }
    }

    private func moved(_ event: NSEvent) -> Bool {
        guard let press else { return false }
        let point = event.locationInWindow
        return hypot(point.x-press.x,point.y-press.y) >= 5
    }

    override func mouseDragged(with event: NSEvent) {
        guard press != nil, let shelf = superview as? ShelfView else { return }
        if moved(event) { crossedThreshold = true }
        guard crossedThreshold else { return }
        isHighlighted = false
        alphaValue = 0.32
        shelf.previewDrag(self, at: shelf.convert(event.locationInWindow, from: nil))
    }

    override func mouseUp(with event: NSEvent) {
        guard press != nil, let shelf = superview as? ShelfView else { return }
        let dragged = crossedThreshold || moved(event)
        let release = shelf.convert(event.locationInWindow, from: nil)
        let target = dragged ? shelf.dropTarget(for:self, at:release) : nil
        let click = !dragged && shelf.button(at:release) === self
        resetPress()
        shelf.endPress()
        if let target, let item = representedApp {
            shelf.onDrop?(item, target)
        } else if click {
            invoke(self)
        }
    }

    func resetPress() {
        press = nil
        crossedThreshold = false
        alphaValue = 1
        isHighlighted = false
        needsDisplay = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard handle else { return }
        if let area { removeTrackingArea(area) }
        let a = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeAlways, .mouseEnteredAndExited],
                               owner: self, userInfo: nil)
        addTrackingArea(a)
        area = a
    }
    override func mouseEntered(with event: NSEvent) { onHover?() }
    override func draw(_ dirtyRect: NSRect) {
        if handle {
            // A fine edge target, with no extra always-visible launcher button.
            NSColor.labelColor.withAlphaComponent(0.025).setFill()
            bounds.fill()
        } else {
            image?.draw(in: bounds, from: .zero, operation: .sourceOver,
                        fraction: isHighlighted ? 0.55 : 1, respectFlipped: true,
                        hints: [.interpolation: NSImageInterpolation.high.rawValue])
        }
    }
}

/// A single close control follows the hovered running app. A press must end
/// on the same button. It never turns into an app launch or drag.
@MainActor
final class QuitButton: NSButton {
    weak var anchor: ActionButton?
    private(set) var application: NSRunningApplication?
    private(set) var pressed = false
    var hot = false { didSet { if oldValue != hot { needsDisplay = true } } }
    var onQuit: ((NSRunningApplication) -> Void)?

    init() {
        super.init(frame: .zero)
        isBordered = false
        title = ""
        target = self
        action = #selector(choose)
        isHidden = true
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(on button: ActionButton, app: NSRunningApplication) {
        guard !pressed else { return }
        anchor = button
        application = app
        let label = "Quit \(button.label)"
        setAccessibilityLabel(label)
        cell?.setAccessibilityLabel(label)
        let icon = button.frame
        let size = min(21, max(14, round(icon.width * 0.30)), floor(icon.width * 0.55))
        frame = NSRect(x: round(icon.minX), y: round(icon.maxY) - size, width: size, height: size)
        isHidden = false
    }

    func hide() {
        anchor = nil
        application = nil
        hot = false
        pressed = false
        isHighlighted = false
        isHidden = true
    }

    func contains(_ point: NSPoint) -> Bool {
        !isHidden && hypot(point.x - frame.midX, point.y - frame.midY) <= frame.width / 2
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        guard !isHidden, !event.modifierFlags.contains(.control) else { return }
        pressed = true
        isHighlighted = true
        needsDisplay = true
    }
    override func mouseDragged(with event: NSEvent) {
        guard pressed, let parent = superview else { return }
        isHighlighted = contains(parent.convert(event.locationInWindow, from: nil))
        needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        guard pressed, let parent = superview as? ShelfView else { return }
        let point = parent.convert(event.locationInWindow, from: nil)
        let hit = contains(point)
        pressed = false
        isHighlighted = false
        needsDisplay = true
        if hit { choose() }
        parent.finishQuitPress(at: point)
    }
    override func rightMouseDown(with event: NSEvent) { anchor?.rightMouseDown(with: event) }

    @objc private func choose() {
        guard !isHidden, let app = application, AppCatalog.canQuit(app),
              anchor?.representedApp?.id == app.bundleIdentifier else { return }
        onQuit?(app)
    }

    override func draw(_ dirtyRect: NSRect) {
        let circle = NSBezierPath(ovalIn: bounds.insetBy(dx: 0.8, dy: 0.8))
        let fill = hot || isHighlighted ? NSColor.systemRed : NSColor(white: 0.13, alpha: 0.94)
        (isHighlighted ? fill.shadow(withLevel: 0.25) ?? fill : fill).setFill()
        circle.fill()
        NSColor.white.withAlphaComponent(0.88).setStroke()
        circle.lineWidth = 1.25
        circle.stroke()
        let s = bounds.width * 0.16
        let x = bounds.midX, y = bounds.midY
        let cross = NSBezierPath()
        cross.move(to: NSPoint(x: x-s, y: y-s))
        cross.line(to: NSPoint(x: x+s, y: y+s))
        cross.move(to: NSPoint(x: x-s, y: y+s))
        cross.line(to: NSPoint(x: x+s, y: y-s))
        cross.lineWidth = max(1.4, bounds.width * 0.105)
        cross.lineCapStyle = .round
        NSColor.white.setStroke()
        cross.stroke()
    }
}

@MainActor
private final class Plate: NSView {
    private var glass: NSView?
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        #if HAS_GLASS
        if #available(macOS 26.0, *), window != nil, glass == nil,
           !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
            let surface = NSGlassEffectView(frame: bounds)
            surface.style = .regular
            surface.cornerRadius = 19
            surface.autoresizingMask = [.width, .height]
            surface.contentView = NSView(frame: bounds)
            addSubview(surface)
            glass = surface
        }
        #endif
    }
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 19, yRadius: 19)
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let tint = NSColor(srgbRed: dark ? 0.20 : 0.89, green: dark ? 0.20 : 0.89,
                           blue: dark ? 0.21 : 0.90, alpha: glass == nil ? 1 : 0.22)
        tint.setFill()
        path.fill()
        NSColor.labelColor.withAlphaComponent(0.17).setStroke()
        path.stroke()
    }
}

@MainActor
private final class Marks: NSView {
    var dots: [NSPoint] = []
    var divider = NSRect.zero
    override func draw(_ dirtyRect: NSRect) {
        NSColor.labelColor.withAlphaComponent(0.27).setFill()
        divider.fill()
        NSColor.labelColor.withAlphaComponent(0.68).setFill()
        for p in dots {
            NSBezierPath(ovalIn: NSRect(x: p.x - 1.75, y: p.y - 1.75, width: 3.5, height: 3.5)).fill()
        }
    }
}

@MainActor
final class ShelfView: NSView {
    private let plate = Plate()
    private let marks = Marks()
    private let theme: DockAppearance
    private let limit: CGFloat
    private var favoriteCount: Int
    private weak var pressedButton: ActionButton?
    private let guide = DragGuide()
    var trackingApp: Bool { pressedButton != nil || quitButton.pressed }
    var onDrop: ((ShelfItem, DropTarget) -> Void)?
    private var pendingRefresh: [ShelfItem]?
    private let onOpen: (ShelfItem) -> Void
    private let onMenu: (ShelfItem) -> NSMenu
    private var identities: [String] = []
    private var running: Set<String> = []
    static let folderHoverDelay: TimeInterval = 5
    private var folderTimer: Timer?
    private var quitTargets: [String: NSRunningApplication] = [:]
    let quitButton = QuitButton()
    private var tracking: NSTrackingArea?
    private var current: DockLayout
    private var destination: DockLayout?
    private var ticker: Timer?
    private var lastTick: TimeInterval = 0
    private var finishTime: TimeInterval = 0
    private var duration: TimeInterval = 0.09
    private var pointer: CGFloat?
    private var pointerDepth: CGFloat = 0
    private var frozen = false
    private var resizing = false
    private var opening = false
    private var index: Int?
    private(set) var buttons: [ActionButton] = []
    private(set) var folderOpen = false
    let folderButton: ActionButton
    var side: ShelfSide = .bottom { didSet { apply(current) } }
    var onBrowserMenu: ((ShelfItem, ActionButton, NSEvent) -> Bool)?
    var enter: (() -> Void)?
    var leave: (() -> Void)?
    var resize: ((NSSize, CGFloat) -> Void)?
    var showName: ((String?, NSRect) -> Void)?

    init(pins: [ShelfItem], length: CGFloat, theme: DockAppearance = DockAppearance(),
         open: @escaping (ShelfItem) -> Void, menu: @escaping (ShelfItem) -> NSMenu) {
        self.theme = theme
        limit = length
        favoriteCount = pins.count
        onOpen = open
        onMenu = menu
        folderButton = ActionButton(label: "Other Apps", icon: Self.folderIcon())
        folderButton.cell?.setAccessibilityHelp("Click or hover for five seconds to show other running apps.")
        current = DockLayout.make(count: pins.count+1, folder: pins.count, available: length,
                                  normal: theme.normal, large: theme.large)
        super.init(frame: .zero)
        setAccessibilityRole(.group)
        setAccessibilityLabel("QuietShelf")
        addSubview(plate)
        addSubview(marks)
        for item in pins { append(item) }
        buttons.append(folderButton)
        identities.append("")
        addSubview(folderButton)
        refreshDots()
        apply(current)
    }

    required init?(coder: NSCoder) { fatalError() }
    private func append(_ item: ShelfItem) {
        let b = ActionButton(label: item.name, icon: item.icon)
        b.representedApp = item
        if item.id != AppCatalog.finderID {
            let pinned = buttons.count < favoriteCount
            let help = pinned ? "Drag to reorder, or drop on the blue folder to remove from Favorites."
                              : "Drag to the main row to add to Favorites."
            b.setAccessibilityHelp(help)
            b.cell?.setAccessibilityHelp(help)
        }
        b.invoke = { [weak self] _ in self?.onOpen(item) }
        b.context = { [weak self] in self?.onMenu(item) ?? NSMenu() }
        buttons.append(b)
        identities.append(item.id)
        addSubview(b)
    }

    func beginPress(_ b: ActionButton) {
        pressedButton?.resetPress()
        pressedButton = b
        enter?()
        freeze()
    }

    func previewDrag(_ source: ActionButton, at point: NSPoint) {
        guard pressedButton === source else { return }
        let target = dropTarget(for:source, at:point)
        if guide.superview == nil {
            guide.frame = bounds
            addSubview(guide, positioned: .above, relativeTo: nil)
        }
        guide.present(icon:source.image, at:point, size:source.frame.width,
                      target:target, marker:marker(for:target), folder:folderButton.frame)
        let message: String?
        switch target {
        case .main:
            message = buttons.prefix(favoriteCount).contains(where: { $0 === source }) ? "Move favorite" : "Add to Favorites"
        case .otherApps:
            message = "Remove from Favorites"
        case nil:
            message = nil
        }
        let box = side == .bottom ? NSRect(x:point.x-1,y:0,width:2,height:bounds.height)
                                  : NSRect(x:0,y:point.y-1,width:bounds.width,height:2)
        showName?(message, box)
    }

    func endPress() {
        guide.removeFromSuperview()
        pressedButton = nil
        showName?(nil,.zero)
        pointer = nil
        index = nil
        destination = nil
        opening = false
        resume()
        if let items = pendingRefresh {
            pendingRefresh = nil
            setFolder(folderOpen,items:items)
        } else if window?.isVisible == true {
            sample()
            if pointer == nil { animate(to:geometry(),duration:0.12) }
        }
    }

    func reloadFavorites(_ pins: [ShelfItem], others: [ShelfItem]) {
        guard !trackingApp else { return }
        settle()
        buttons.forEach { $0.removeFromSuperview() }
        buttons.removeAll()
        identities.removeAll()
        favoriteCount = pins.count
        for item in pins { append(item) }
        buttons.append(folderButton)
        identities.append("")
        addSubview(folderButton)
        setFolder(folderOpen, items:others)
    }

    func refreshDots() {
        let apps = NSWorkspace.shared.runningApplications
        running = Set(apps.compactMap(\.bundleIdentifier))
        quitTargets.removeAll(keepingCapacity: true)
        for app in apps where AppCatalog.canQuit(app) {
            if let id = app.bundleIdentifier, quitTargets[id] == nil { quitTargets[id] = app }
        }
        updateMarks()
        updateQuitButton()
    }

    func setFolder(_ open: Bool, items: [ShelfItem]) {
        if trackingApp { pendingRefresh = items; return }
        settle()
        cancelFolderHover()
        quitButton.hide()
        showName?(nil, .zero)
        index = nil
        pointer = nil
        folderOpen = open
        for b in buttons.dropFirst(favoriteCount+1) { b.removeFromSuperview() }
        buttons = Array(buttons.prefix(favoriteCount+1))
        identities = Array(identities.prefix(favoriteCount+1))
        if open { items.forEach { append($0) } }
        folderButton.cell?.setAccessibilityHelp(open ? "Collapse other apps" : "Click or hover for five seconds to show other running apps.")
        folderButton.setAccessibilityHelp(open ? "Collapse other apps" : "Click or hover for five seconds to show other running apps.")
        refreshDots()
        opening = true
        animate(to: geometry(), duration: 0.19)
    }

    // Keep the pointer relative to the display, not to moving icon frames.
    private func geometry() -> DockLayout {
        DockLayout.make(count: buttons.count, folder: favoriteCount, available: limit,
                        normal: theme.normal, large: theme.large, pointer: pointer)
    }
    private func apply(_ layout: DockLayout) {
        current = layout
        resizing = true
        defer { resizing = false }
        // The wave runs along one axis. For a bottom Dock, project it from left
        // to right and keep the icon images upright as they grow upward.
        let horizontal = side == .bottom
        let size = horizontal ? NSSize(width: ceil(layout.height), height: ceil(layout.width))
                              : NSSize(width: ceil(layout.width), height: ceil(layout.height))
        if let resize { resize(size, horizontal ? -layout.top : layout.bottom) }
        if frame.size != size { setFrameSize(size) }
        let left = side == .left
        plate.frame = horizontal
            ? NSRect(x: 0, y: 0, width: size.width, height: layout.plate)
            : NSRect(x: left ? 0 : size.width-layout.plate, y: 0, width: layout.plate, height: size.height)
        marks.frame = bounds
        for (b, var rect) in zip(buttons, layout.frames) {
            if horizontal {
                rect.origin = NSPoint(x: layout.height - rect.maxY, y: rect.minX)
            } else if !left { rect.origin.x = size.width - rect.maxX }
            b.frame = rect
            b.needsDisplay = true
        }
        updateMarks()
        if let pointer, !frozen {
            let local = horizontal
                ? NSPoint(x: pointer-layout.top, y: pointerDepth)
                : NSPoint(x: left ? pointerDepth : bounds.width-pointerDepth, y: layout.bottom-pointer)
            index = button(at: local).flatMap { hovered in buttons.firstIndex(where: { $0 === hovered }) }
            if index == nil { showName?(nil, .zero) }
        }
        if let index, index < buttons.count, !frozen {
            let b = buttons[index]
            let name = b === folderButton && folderOpen ? (buttons.count == favoriteCount+1 ? "No other apps open" : "Collapse") : b.label
            showName?(name, b.frame)
        }
        trackFolder(index.flatMap { buttons.indices.contains($0) ? buttons[$0] : nil })
        updateQuitButton()
    }

    private func updateMarks() {
        guard buttons.count > favoriteCount, favoriteCount > 0 else { return }
        let last = buttons[favoriteCount-1].frame
        if side == .bottom {
            let split = (last.maxX + folderButton.frame.minX)/2
            marks.divider = NSRect(x: round(split), y: 11, width: 1, height: max(0, plate.frame.height-22))
        } else {
            let split = (last.minY + folderButton.frame.maxY)/2
            marks.divider = NSRect(x: plate.frame.minX+11, y: round(split), width: max(0, plate.frame.width-22), height: 1)
        }
        let x = side == .left ? 5 : bounds.width-5
        marks.dots = theme.indicators ? buttons.indices.compactMap { i in
            guard running.contains(identities[i]), buttons[i].frame.width >= 8 else { return nil }
            if side == .bottom { return NSPoint(x: buttons[i].frame.midX, y: 5) }
            return NSPoint(x: x, y: buttons[i].frame.midY)
        } : []
        marks.needsDisplay = true
    }

    private func animate(to goal: DockLayout, duration: Double) {
        destination = goal
        guard window != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            settle()
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        self.duration = duration
        finishTime = now + duration
        // A stream of fast mouse events changes the goal, never the refresh cadence.
        guard ticker == nil else { return }
        lastTick = now
        let timer = Timer(timeInterval: 1.0/90, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, let end = self.destination else { timer.invalidate(); return }
                let time = ProcessInfo.processInfo.systemUptime
                if time >= self.finishTime { self.settle(); return }
                let elapsed = max(0, time - self.lastTick)
                self.lastTick = time
                let f = 1 - exp(-4.8 * elapsed / self.duration)
                self.apply(self.current.interpolated(to: end, fraction: f))
            }
        }
        ticker = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func settle() {
        ticker?.invalidate()
        ticker = nil
        if let end = destination {
            destination = nil
            apply(end)
        }
        let wasOpening = opening
        opening = false
        if wasOpening && window?.isVisible == true { sample() }
    }

    private func cancelFolderHover() {
        folderTimer?.invalidate()
        folderTimer = nil
    }

    private func trackFolder(_ button: ActionButton?) {
        guard button === folderButton, !folderOpen, !frozen, !opening, !trackingApp,
              window != nil else { cancelFolderHover(); return }
        guard folderTimer == nil else { return }
        let timer = Timer(timeInterval: Self.folderHoverDelay, repeats: false) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, self.folderTimer === timer else { return }
                self.folderTimer = nil
                guard !self.folderOpen, !self.frozen, !self.trackingApp, !self.opening,
                      self.index == self.favoriteCount, let window = self.window else { return }
                // Recheck the actual cursor if the pointer moved during a layout change.
                if window.isVisible {
                    guard NSEvent.pressedMouseButtons == 0 else { return }
                    let here = self.convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
                    guard self.bounds.contains(here), self.button(at: here) === self.folderButton else { return }
                }
                self.folderButton.invoke(self.folderButton)
            }
        }
        folderTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func finishQuitPress(at point: NSPoint) {
        if let items = pendingRefresh {
            pendingRefresh = nil
            setFolder(folderOpen, items: items)
        }
        if bounds.contains(point) { hover(at: point) }
        else { hover(at: nil); leave?() }
    }

    private func updateQuitButton() {
        guard !quitButton.pressed else { return }
        guard !frozen, !opening, !trackingApp, let index, index < buttons.count,
              let app = quitTargets[identities[index]], AppCatalog.canQuit(app),
              buttons[index].frame.width >= 24 else { quitButton.hide(); return }
        let button = buttons[index]
        if quitButton.anchor !== button { quitButton.hide() }
        // Let a new icon finish magnifying before exposing its quit target.
        guard destination == nil || quitButton.anchor === button else { return }
        let firstAppearance = quitButton.anchor !== button
        if firstAppearance { addSubview(quitButton, positioned: .above, relativeTo: nil) }
        quitButton.show(on: button, app: app)
        // Never create a new Quit target directly underneath a stationary
        // pointer. A switch or a folder expansion can move a new icon there.
        if firstAppearance, let window, window.isVisible {
            let point = convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
            if quitButton.contains(point) { quitButton.hide() }
        }
    }

    private func holdQuitTarget(at point: NSPoint) -> Bool {
        guard !quitButton.isHidden, let button = quitButton.anchor else { return false }
        let hit = quitButton.contains(point)
        let icon = button.frame
        // Keep the upper-left corner still while the cursor travels from
        // the icon to the cross. Otherwise magnification moves it away.
        let approaching = icon.contains(point) && point.x <= icon.midX + 2 && point.y >= icon.midY - 2
        if hit || approaching {
            ticker?.invalidate()
            ticker = nil
            destination = nil
            quitButton.hot = hit
            showName?(hit ? "Quit \(button.label)" : button.label, icon)
            return true
        }
        if quitButton.hot {
            quitButton.hot = false
            showName?(button.label, icon)
        }
        return false
    }

    func hover(at point: NSPoint?) {
        guard !frozen, !resizing, !opening, !quitButton.pressed else { return }
        guard let point else {
            cancelFolderHover()
            quitButton.hide()
            guard pointer != nil || index != nil else { return }
            pointer = nil
            index = nil
            showName?(nil, .zero)
            animate(to: geometry(), duration: 0.13)
            return
        }
        if holdQuitTarget(at: point) { return }
        let hovered = button(at: point)
        trackFolder(hovered)
        if hovered !== quitButton.anchor { quitButton.hide() }
        if let button = hovered {
            index = buttons.firstIndex(where: { $0 === button })
        } else {
            index = nil
            showName?(nil, .zero)
        }
        let location: CGFloat
        if let window, window.isVisible, let screen = window.screen {
            let global = window.convertPoint(toScreen: point)
            location = side == .bottom ? global.x - screen.frame.midX : screen.frame.midY - global.y
        } else { location = side == .bottom ? current.top + point.x : current.bottom - point.y }
        let depth = distanceFromEdge(point)
        if let previous = pointer, abs(previous-location) < 0.3 && abs(depth-pointerDepth) < 0.3 { return }
        pointer = location
        pointerDepth = depth
        animate(to: geometry(), duration: 0.09)
    }

    private func distanceFromEdge(_ point: NSPoint) -> CGFloat {
        switch side {
        case .bottom: return point.y
        case .left: return point.x
        case .right: return bounds.width-point.x
        }
    }
    func button(at point: NSPoint) -> ActionButton? {
        let depth = distanceFromEdge(point)
        return buttons.first { b in
            guard depth >= 0 && depth <= b.frame.width+14 else { return false }
            if side == .bottom { return point.x >= b.frame.minX-1 && point.x < b.frame.maxX+1 }
            return point.y >= b.frame.minY-1 && point.y < b.frame.maxY+1
        }
    }
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard bounds.contains(point) else { return nil }
        if quitButton.contains(point) { return quitButton }
        return button(at: point) ?? self
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let a = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeAlways, .mouseEnteredAndExited, .mouseMoved],
                               owner: self, userInfo: nil)
        addTrackingArea(a)
        tracking = a
    }
    private func sample() {
        guard !frozen, !resizing, !opening, let window, window.isVisible else { return }
        let p = convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
        if bounds.contains(p) {
            enter?()
            hover(at: p)
        } else {
            hover(at: nil)
            leave?()
        }
    }
    override func mouseMoved(with event: NSEvent) { sample() }
    override func mouseEntered(with event: NSEvent) { sample() }
    override func mouseExited(with event: NSEvent) { sample() }
    func freeze() {
        cancelFolderHover()
        quitButton.hide()
        frozen = true
        ticker?.invalidate()
        ticker = nil
        showName?(nil,.zero)
    }
    func resume() {
        frozen = false
        if ticker == nil && destination != nil { settle() }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            cancelFolderHover()
            quitButton.hide()
        }
        super.viewWillMove(toWindow: newWindow)
    }

    func stop() {
        cancelFolderHover()
        quitButton.hide()
        pressedButton?.resetPress()
        pressedButton = nil
        guide.removeFromSuperview()
        ticker?.invalidate()
        ticker = nil
        destination = nil
        showName?(nil,.zero)
        resize = nil
        showName = nil
    }

    static func folderIcon() -> NSImage {
        NSImage(size: NSSize(width: 44, height: 44), flipped: false) { _ in
            func round(_ rect: NSRect, _ radius: CGFloat, _ color: NSColor) {
                color.setFill()
                NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            }
            let blue = NSColor(srgbRed: 0.21, green: 0.35, blue: 0.79, alpha: 1)
            round(NSRect(x: 3, y: 9, width: 38, height: 24), 5, blue)
            round(NSRect(x: 3, y: 24, width: 18, height: 13), 4, blue)
            round(NSRect(x: 6, y: 12, width: 32, height: 19), 3, .white)
            let face = NSBezierPath(roundedRect: NSRect(x: 3, y: 6, width: 38, height: 23),
                                    xRadius: 5, yRadius: 5)
            NSGradient(starting: NSColor(srgbRed: 0.24, green: 0.41, blue: 0.85, alpha: 1),
                       ending: NSColor(srgbRed: 0.41, green: 0.64, blue: 1, alpha: 1))?.draw(in: face, angle: 90)
            for x in [16.5, 23.0] {
                for y in [12.0, 18.5] {
                    round(NSRect(x: x, y: y, width: 4.5, height: 4.5), 1.2, .white)
                }
            }
            return true
        }
    }

}

@MainActor
private final class HoverName {
    private let panel: NSPanel
    private let label = NSTextField(labelWithString:"")
    private let backing = NSVisualEffectView()
    init() {
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: true)
        panel.isReleasedWhenClosed = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.level = .popUpMenu
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        backing.material = .toolTip
        backing.blendingMode = .behindWindow
        backing.state = .active
        backing.wantsLayer = true
        backing.layer?.cornerRadius = 12
        backing.layer?.masksToBounds = true
        backing.layer?.borderColor = NSColor.separatorColor.cgColor
        backing.layer?.borderWidth = 0.7
        label.font = NSFont.systemFont(ofSize: 13)
        label.alignment = .center
        label.lineBreakMode = .byTruncatingTail
        backing.addSubview(label)
        panel.contentView = backing
    }
    func show(_ name: String, icon: NSRect, side: ShelfSide, screen: NSScreen) {
        if label.stringValue != name { label.stringValue = name }
        let w = min(330, ceil(label.intrinsicContentSize.width)+20)
        let work = screen.visibleFrame
        let anchor = side == .bottom ? icon.midX - w/2 : (side == .left ? icon.maxX+10 : icon.minX-10-w)
        let x = min(work.maxX-w-4, max(work.minX+4, anchor))
        let y = min(work.maxY-30, max(work.minY, side == .bottom ? icon.maxY+10 : icon.midY-14))
        let frame = NSRect(x: round(x), y: round(y), width: w, height: 28)
        if panel.frame != frame { panel.setFrame(frame, display: false) }
        label.frame = NSRect(x: 7, y: 6, width: w-14, height: 17)
        if !panel.isVisible { panel.orderFrontRegardless() }
    }
    func hide() { if panel.isVisible { panel.orderOut(nil) } }
}

@MainActor
final class EdgeShelf {
    let screen: NSScreen
    let side: ShelfSide
    let panel: NSPanel
    private let makeBar: (CGFloat) -> ShelfView
    private var delayed: DispatchWorkItem?
    private(set) var expanded = false
    private let showWindow: Bool
    private var name: HoverName?
    var keepOpen = false
    var trackingMenu = false {
        didSet {
            guard let bar = panel.contentView as? ShelfView else { return }
            if trackingMenu { bar.freeze() } else { bar.resume() }
        }
    }
    private var maxLength: CGFloat {
        let work = screen.visibleFrame
        if side == .bottom {
            let center = screen.frame.midX
            return 2 * min(center-work.minX, work.maxX-center) - 16
        }
        let center = screen.frame.midY
        return 2 * min(center-work.minY, work.maxY-center) - 16
    }
    init(screen: NSScreen, side: ShelfSide = .bottom, showWindow: Bool = true,
         makeBar: @escaping (CGFloat) -> ShelfView) {
        self.screen = screen
        self.side = side
        self.makeBar = makeBar
        self.showWindow = showWindow
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: true)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.acceptsMouseMovedEvents = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        collapse()
    }

    private func resize(_ size: NSSize, offset: CGFloat) {
        let display = screen.frame
        let origin: NSPoint
        if side == .bottom {
            origin = NSPoint(x: round(display.midX-offset), y: display.minY)
        } else {
            let x = side == .left ? display.minX : display.maxX-size.width
            origin = NSPoint(x:x, y:round(display.midY-offset))
        }
        let frame = NSRect(origin: origin, size:size)
        if panel.frame != frame { panel.setFrame(frame,display:false) }
    }

    func expand() {
        cancel()
        if expanded { return }
        expanded = true
        let bar = makeBar(maxLength)
        bar.side = side
        bar.enter = { [weak self] in self?.cancel() }
        bar.leave = { [weak self] in self?.scheduleCollapse() }
        bar.resize = { [weak self] in self?.resize($0, offset:$1) }
        bar.showName = { [weak self] text, rect in
            guard let self, self.showWindow else { return }
            guard let text, !self.trackingMenu, self.panel.isVisible else { self.name?.hide(); return }
            if self.name == nil { self.name = HoverName() }
            self.name?.show(text, icon: self.panel.convertToScreen(rect), side: self.side, screen: self.screen)
        }
        panel.hasShadow = true
        resize(bar.frame.size, offset: (side == .bottom ? bar.frame.width : bar.frame.height)/2)
        panel.contentView = bar
        panel.invalidateShadow()
        if showWindow {
            panel.orderFrontRegardless()
            let location = NSEvent.mouseLocation
            if panel.frame.contains(location) {
                bar.hover(at: panel.convertPoint(fromScreen: location))
            }
        }
        scheduleCollapse(after:0.65)
    }

    func collapse() {
        cancel()
        (panel.contentView as? ShelfView)?.stop()
        name?.hide()
        expanded = false
        let length = min(maxLength, 308)
        let size = side == .bottom ? NSSize(width:length, height:2) : NSSize(width:2, height:length)
        let button = ActionButton(label: "Show QuietShelf",
                                  frame: NSRect(origin:.zero, size:size), handle:true)
        button.onHover = { [weak self] in self?.expand() }
        button.invoke = { [weak self] _ in self?.expand() }
        panel.hasShadow = false
        resize(size, offset: length/2)
        panel.contentView = button
        if showWindow { panel.orderFrontRegardless() }
    }

    func scheduleCollapse(after time: Double = 0.28) {
        cancel()
        guard !trackingMenu, expanded else { return }
        let task = DispatchWorkItem { [weak self] in
            guard let self, self.expanded, !self.trackingMenu,
                  (self.panel.contentView as? ShelfView)?.trackingApp != true,
                  !self.panel.frame.contains(NSEvent.mouseLocation) else { return }
            if self.keepOpen {
                guard let bar = self.panel.contentView as? ShelfView else {return}
                bar.hover(at:nil)
                if bar.folderOpen { bar.setFolder(false, items:[]) }
            } else { self.collapse() }
        }
        delayed = task
        DispatchQueue.main.asyncAfter(deadline: .now()+time, execute:task)
    }
    func cancel() { delayed?.cancel(); delayed = nil }
    func close() {
        cancel()
        (panel.contentView as? ShelfView)?.stop()
        name?.hide()
        panel.orderOut(nil)
        panel.contentView = nil
        panel.close()
    }
}
