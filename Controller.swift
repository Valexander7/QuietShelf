import AppKit

@MainActor
final class Choice: NSMenuItem {
    private let handler: () -> Void
    init(_ title: String, image: NSImage? = nil, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(choose), keyEquivalent: "")
        target = self
        if let thumbnail = image?.copy() as? NSImage {
            thumbnail.size = NSSize(width: 19, height: 19)
            self.image = thumbnail
        }
    }
    required init(coder: NSCoder) { fatalError() }
    @objc func choose() { handler() }
}

@MainActor
final class Controller: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let catalog: AppCatalog
    private let prefs: UserDefaults
    private var status: NSStatusItem?
    private var welcome: NSPopover?
    private var updates: UpdateManager?
    private let mainMenu = NSMenu()
    private let sideKey = "QuietShelf.side"
    private let mode: DockMode
    private var side: ShelfSide {
        ShelfSide(rawValue: prefs.string(forKey: sideKey) ?? "") ?? .bottom
    }
    private let keepKey = "QuietShelf.keepOpen"
    private var keepOpen: Bool { prefs.bool(forKey: keepKey) }
    private(set) var edges: [EdgeShelf] = []
    private var menuDepth = 0
    private var waitingForTabs = false
    var tabSession: (String) -> TabSession? = TabSession.running
    var presentTabs: (NSMenu, NSPoint, NSView) -> Void = { menu, point, view in
        menu.popUp(positioning: nil, at: point, in: view)
    }
    var requestQuit: (NSRunningApplication) -> Bool = { $0.terminate() }
    var testOpen: ((ShelfItem) -> Void)?
    var backgroundCheck: (() -> Void)?

    private let readDock: () -> [String: Any]?
    init(defaults: UserDefaults = .standard, readDock: @escaping () -> [String: Any]? = {
        UserDefaults.standard.persistentDomain(forName: "com.apple.dock")
    }) {
        self.readDock = readDock
        prefs = defaults
        mode = DockMode(defaults: defaults)
        catalog = AppCatalog(defaults: defaults, readDock: readDock)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        updates = UpdateManager.installed(defaults: prefs) { [weak self] in
            guard let self, self.menuDepth == 0, !self.waitingForTabs, self.welcome?.isShown != true,
                  NSApp.modalWindow == nil, NSEvent.pressedMouseButtons == 0 else { return false }
            return !self.edges.contains { edge in
                if let bar = edge.panel.contentView as? ShelfView, bar.trackingApp || bar.folderOpen { return true }
                return edge.panel.isVisible && edge.panel.frame.contains(NSEvent.mouseLocation)
            }
        }
        if let check = backgroundCheck { check(); return }
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status?.button?.image = NSImage(systemSymbolName: "rectangle.bottomthird.inset.filled",
                                      accessibilityDescription: "QuietShelf")
            ?? NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: "QuietShelf")
        status?.button?.toolTip = "QuietShelf"
        mainMenu.delegate = self
        status?.menu = mainMenu
        rebuild()
        updates?.schedule()
        if CommandLine.arguments.contains("--welcome") {
            DispatchQueue.main.async { [weak self] in self?.showWelcome() }
        }
        if !edges.isEmpty {
            let arguments = CommandLine.arguments
            let applied = arguments.contains("--replace-dock")
                ? mode.enable()
                : mode.prepareBounce(installing: arguments.contains("--quiet-dock"))
            if !applied { showDockError() }
        }
        NotificationCenter.default.addObserver(self, selector: #selector(rebuild),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(rebuild),
            name: NSWorkspace.screensDidWakeNotification, object: nil)
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(runningAppsChanged),
                                                              name: name, object: nil)
        }
    }

    // A menu bar utility has no main window. Point out its menu once after
    // installation, without an extra confirmation.
    static func welcomeContent() -> NSViewController {
        let title = NSTextField(labelWithString: "QuietShelf is ready")
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        let body = NSTextField(wrappingLabelWithString:
            "Open this menu and choose “Use QuietShelf as My Dock” when you’re ready. The blue folder shows your other open apps.")
        body.font = .systemFont(ofSize: 13)
        body.preferredMaxLayoutWidth = 244
        let stack = NSStackView(views: [title, body])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 15, left: 17, bottom: 15, right: 17)
        body.widthAnchor.constraint(equalToConstant: 244).isActive = true
        stack.widthAnchor.constraint(equalToConstant: 278).isActive = true
        stack.setFrameSize(stack.fittingSize)
        let content = NSViewController()
        content.view = stack
        return content
    }

    private func showWelcome() {
        guard let button = status?.button, button.window != nil else { return }
        let tip = NSPopover()
        tip.behavior = .transient
        tip.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        tip.contentViewController = Self.welcomeContent()
        welcome = tip
        tip.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in
            self?.welcome?.close()
            self?.welcome = nil
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        updates?.stop()
        welcome?.close()
        welcome = nil
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        clearEdges()
        if let status { NSStatusBar.system.removeStatusItem(status) }
        status = nil
    }

    private func clearEdges() {
        edges.forEach { $0.close() }
        edges.removeAll()
    }

    @objc func rebuild() { setupEdges(visible: true) }
    func setupEdges(visible: Bool) {
        clearEdges()
        for screen in NSScreen.screens {
            let edge = EdgeShelf(screen: screen, side: side, showWindow: visible) { [unowned self] in self.bar(width: $0) }
            edge.keepOpen = keepOpen
            edge.trackingMenu = menuDepth > 0
            if keepOpen { edge.expand() }
            edges.append(edge)
        }
    }

    func bar(width: CGFloat) -> ShelfView {
        let theme = DockAppearance(prefs: readDock() ?? [:])
        let view = ShelfView(pins: catalog.pins, length: width, theme: theme, open: { [weak self] item in
            self?.launch(item)
        }, menu: { [weak self] item in
            guard let self else { return NSMenu() }
            let menu: NSMenu
            if self.catalog.pins.contains(where: { $0.id == item.id }) {
                menu = self.pinMenu(item)
            } else {
                menu = NSMenu()
                menu.delegate = self
                menu.addItem(Choice("Add to Favorites") { [weak self] in
                    self?.catalog.pin(item)
                    self?.updateViews()
                })
            }
            if let app = NSRunningApplication.runningApplications(withBundleIdentifier: item.id)
                .first(where: AppCatalog.canQuit) {
                let quit = Choice("Quit \(item.name)") { [weak self] in self?.quit(app) }
                // Only this contextual menu handles X. No global keystroke monitor.
                quit.keyEquivalent = "x"
                quit.keyEquivalentModifierMask = []
                menu.addItem(.separator())
                menu.addItem(quit)
            }
            return menu
        })
        view.side = side
        view.quitButton.onQuit = { [weak self] in self?.quit($0) }
        view.onBrowserMenu = { [weak self] app, button, _ in
            self?.showTabs(app, from: button) ?? false
        }
        view.onDrop = { [weak self] app, target in
            guard let self else { return }
            switch target {
            case .main(let slot): self.catalog.place(app, at:slot)
            case .otherApps: self.catalog.unpin(app)
            }
            // Reuse the open row so several apps can be sorted in one go.
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                for edge in self.edges {
                    guard let bar = edge.panel.contentView as? ShelfView else { continue }
                    bar.reloadFavorites(self.catalog.pins, others:self.catalog.others)
                    edge.scheduleCollapse(after:0.75)
                }
            }
        }
        view.folderButton.invoke = { [weak self, weak view] _ in
            if let view { self?.toggleFolder(view) }
        }
        view.folderButton.context = { [weak self] in
            let menu = NSMenu()
            menu.delegate = self
            self?.addSettings(to: menu)
            return menu
        }
        return view
    }

    private func quit(_ app: NSRunningApplication) {
        guard AppCatalog.canQuit(app) else { return }
        // The app handles saving and cancellation. Workspace notifications
        // update the row only after an actual exit. Leave favorites alone.
        if !requestQuit(app) && !app.isTerminated { NSSound.beep() }
    }

    private func toggleFolder(_ bar: ShelfView) {
        // A second click starts a fresh interaction. Do not let an earlier
        // mouse-exit delay hide the strip while it is still folding.
        edges.first(where: { $0.panel.contentView === bar })?.cancel()
        if !bar.folderOpen { catalog.refresh() }
        bar.setFolder(!bar.folderOpen, items: catalog.others)
    }

    @objc private func runningAppsChanged() {
        let active = edges.compactMap { $0.panel.contentView as? ShelfView }
        guard !active.isEmpty else { return }
        catalog.refresh()
        for bar in active {
            bar.refreshDots()
            if bar.folderOpen && menuDepth == 0 { bar.setFolder(true, items: catalog.others) }
        }
    }

    private func dismissShelf() {
        for edge in edges where edge.expanded {
            if !keepOpen { edge.collapse() }
            else if let bar = edge.panel.contentView as? ShelfView, bar.folderOpen {
                bar.setFolder(false, items: [])
            }
        }
    }

    private func launch(_ app: ShelfItem) {
        if let testOpen { testOpen(app); return }
        dismissShelf()
        catalog.open(app) { reason in
            let alert = NSAlert()
            alert.messageText = "Couldn’t open \(app.name)"
            alert.informativeText = reason
            alert.runModal()
        }
    }

    private func launchMenu(_ items: [ShelfItem]) -> NSMenu {
        let menu = NSMenu()
        menu.delegate = self
        for app in items {
            menu.addItem(Choice(app.name, image: app.icon) { [weak self] in self?.launch(app) })
        }
        return menu
    }

    private func submenu(_ title: String, _ menu: NSMenu, to parent: NSMenu) {
        let button = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        button.submenu = menu
        parent.addItem(button)
    }

    private func updateViews() {
        // Defer resizing until the menu has released its anchor view.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            for edge in self.edges {
                let wasOpen = edge.expanded
                edge.keepOpen = self.keepOpen
                edge.collapse()
                if wasOpen || edge.keepOpen { edge.expand() }
            }
        }
    }

    private func pinMenu(_ app: ShelfItem) -> NSMenu {
        let menu = launchMenu([app])
        menu.items.first?.title = "Open \(app.name)"
        guard let i = catalog.pins.firstIndex(where: { $0.id == app.id }), i > 0 else { return menu }
        menu.addItem(.separator())
        func addMove(_ label: String, _ delta: Int) {
            menu.addItem(Choice(label) { [weak self] in
                self?.catalog.move(app, by: delta)
                self?.updateViews()
            })
        }
        if i > 1 { addMove(side == .bottom ? "Move Left" : "Move Up", -1) }
        if i + 1 < catalog.pins.count { addMove(side == .bottom ? "Move Right" : "Move Down", 1) }
        menu.addItem(Choice("Remove from Favorites") { [weak self] in
            self?.catalog.unpin(app)
            self?.updateViews()
        })
        return menu
    }

    func otherMenu() -> NSMenu {
        catalog.refresh()
        let menu = launchMenu(catalog.others)
        if catalog.others.isEmpty {
            let empty = NSMenuItem(title: "No other apps open", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        } else {
            menu.addItem(.separator())
            let add = NSMenu()
            for item in catalog.others {
                add.addItem(Choice(item.name, image: item.icon) { [weak self] in
                    self?.catalog.pin(item)
                    self?.updateViews()
                })
            }
            submenu("Add to Favorites", add, to: menu)
        }
        return menu
    }

    func fillStatusMenu(_ menu: NSMenu) {
        menu.removeAllItems()
        for app in catalog.pins {
            menu.addItem(Choice(app.name, image: app.icon) { [weak self] in self?.launch(app) })
        }
        submenu("Other Apps", otherMenu(), to: menu)
        menu.addItem(.separator())
        addSettings(to: menu)
    }

    private func addSettings(to menu: NSMenu) {
        let positions = NSMenu()
        for position in [ShelfSide.left, ShelfSide.bottom, ShelfSide.right] {
            let choice = Choice(position.rawValue.capitalized) { [weak self] in
                guard let self, self.side != position else { return }
                self.prefs.set(position.rawValue, forKey: self.sideKey)
                let wasLive = self.edges.first?.panel.isVisible ?? false
                DispatchQueue.main.async { [weak self] in self?.setupEdges(visible: wasLive) }
            }
            choice.state = position == side ? .on : .off
            positions.addItem(choice)
        }
        submenu("Shelf Position", positions, to: menu)
        let keep = Choice("Keep Shelf Visible") { [weak self] in
            guard let self else { return }
            self.prefs.set(!self.keepOpen, forKey: self.keepKey)
            self.updateViews()
        }
        keep.state = keepOpen ? .on : .off
        menu.addItem(keep)
        let manage = NSMenu()
        for item in catalog.pins.dropFirst() { submenu(item.name, pinMenu(item), to: manage) }
        if manage.items.count > 0 { manage.addItem(.separator()) }
        manage.addItem(Choice("Reload Favorites from Apple Dock") { [weak self] in
            self?.catalog.reset()
            self?.updateViews()
        })
        submenu("Manage Favorites", manage, to: menu)
        if let updates { submenu("Updates", updates.menu(), to: menu) }
        menu.addItem(.separator())
        if mode.enabled {
            let label = mode.loginEnabled ? "Starts at Login" : "Login Item Inactive"
            menu.addItem(NSMenuItem(title: label, action: nil, keyEquivalent: ""))
            menu.addItem(Choice("Restore Apple Dock and Quit") { [weak self] in
                guard let self else { return }
                if self.mode.restore() { NSApp.terminate(nil) }
                else { self.showDockError() }
            })
        } else {
            menu.addItem(Choice("Use QuietShelf as My Dock") { [weak self] in
                guard let self else { return }
                if !self.mode.enable() { self.showDockError() }
            })
            if mode.managesBounce {
                menu.addItem(Choice("Restore Dock Bouncing and Quit") { [weak self] in
                    guard let self else { return }
                    if self.mode.restoreBounce() { NSApp.terminate(nil) }
                    else { self.showDockError() }
                })
            } else {
                menu.addItem(Choice("Quit QuietShelf") { NSApp.terminate(nil) })
            }
        }
    }

    private func showDockError() {
        let warning = NSAlert()
        warning.messageText = "Couldn’t update the Dock"
        warning.informativeText = "QuietShelf is still running. Check Desktop & Dock in System Settings."
        warning.runModal()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === mainMenu { fillStatusMenu(menu) }
    }
    func menuWillOpen(_ menu: NSMenu) { beginMenu() }
    func menuDidClose(_ menu: NSMenu) { endMenu() }

    private func beginMenu() {
        menuDepth += 1
        for edge in edges { edge.trackingMenu = true; edge.cancel() }
    }
    private func endMenu() {
        menuDepth = max(0, menuDepth - 1)
        if menuDepth == 0 {
            for edge in edges { edge.trackingMenu = false; edge.scheduleCollapse() }
        }
    }
}

extension Controller {
    // Only a right-click (or Control-click) on a running browser reaches here.
    // Keep the anchor visible while the browser replies or macOS asks for consent.
    private func showTabs(_ app: ShelfItem, from button: ActionButton) -> Bool {
        guard BrowserTabs.supported(app.id), let session = tabSession(app.id) else { return false }
        guard !waitingForTabs else { return true }
        waitingForTabs = true
        beginMenu()
        Task { @MainActor [weak self, weak button] in
            let result = await Task.detached(priority: .userInitiated) {
                Result { try session.read() }
            }.value
            guard let self else { return }
            self.waitingForTabs = false
            defer { self.endMenu() }
            guard let button, let panel = button.window, let controls = button.context?() else { return }
            let menu = self.tabMenu(result, controls: controls, session: session, name: app.name)
            let icon = panel.convertToScreen(button.convert(button.bounds, to: nil))
            let frame = Self.menuFrame(size: menu.size, icon: icon, shelf: panel.frame, side: self.side,
                                       screen: panel.screen?.visibleFrame ?? panel.frame)
            let x = button.userInterfaceLayoutDirection == .rightToLeft ? frame.maxX : frame.minX
            let top = panel.convertPoint(fromScreen: NSPoint(x: x, y: frame.maxY))
            self.presentTabs(menu, button.convert(top, from: nil), button)
        }
        return true
    }

    /// NSMenu takes a top corner. Keep the menu clear of the magnified icon.
    static func menuFrame(size: NSSize, icon: NSRect, shelf: NSRect,
                          side: ShelfSide, screen: NSRect) -> NSRect {
        let gap: CGFloat = 8
        var x = icon.midX - size.width / 2
        var y = icon.midY - size.height / 2
        switch side {
        case .bottom: y = shelf.maxY + gap
        case .left: x = shelf.maxX + gap
        case .right: x = shelf.minX - gap - size.width
        }
        let safe = screen.insetBy(dx: gap, dy: gap)
        x = max(safe.minX, min(x, safe.maxX - size.width))
        y = max(safe.minY, min(y, safe.maxY - size.height))
        return NSRect(x: round(x), y: round(y), width: size.width, height: size.height)
    }

    private func tabMenu(_ result: Result<[TabWindow], Error>, controls: NSMenu,
                         session: TabSession, name: String) -> NSMenu {
        let menu = NSMenu()
        menu.delegate = self
        func note(_ text: String) {
            let row = NSMenuItem(title: text, action: nil, keyEquivalent: "")
            row.isEnabled = false
            menu.addItem(row)
        }
        switch result {
        case .success(let windows):
            // Chrome reports windows front to back. All windows have a selected
            // tab, but only the front window's selection gets a checkmark.
            var tabs = windows.flatMap(\.tabs)
            let current = windows.first?.tabs.first(where: \.active)?.id
            if let current, let index = tabs.firstIndex(where: { $0.id == current }), index != 0 {
                let selected = tabs.remove(at: index)
                tabs.insert(selected, at: 0)
            }
            if tabs.isEmpty { note("No regular tabs open") }
            let more = NSMenu()
            for (index, tab) in tabs.enumerated() {
                let id = tab.id
                let choice = Choice(tab.label(font: menu.font ?? NSFont.menuFont(ofSize: 0))) { [weak self] in
                    self?.switchTab(id, in: session, name: name)
                }
                choice.toolTip = tab.title
                choice.state = id == current ? .on : .off
                (index < 8 ? menu : more).addItem(choice)
            }
            if !more.items.isEmpty { submenu("More Tabs", more, to: menu) }
            if !tabs.isEmpty {
                menu.addItem(.separator())
                submenu("Options", controls, to: menu)
                return menu
            }
        case .failure(TabIssue.permission):
            note("Tab access is off")
            menu.addItem(Choice("How to allow tabs…") { [weak self] in
                self?.tabNotice("Allow access to \(name)",
                    "Go to System Settings → Privacy & Security → Automation. Under QuietShelf, allow \(name), then right-click its icon again.")
            })
        case .failure:
            note("Couldn’t load tabs. Right-click to retry.")
        }
        menu.addItem(.separator())
        for item in controls.items {
            controls.removeItem(item)
            menu.addItem(item)
        }
        return menu
    }

    private func switchTab(_ id: String, in session: TabSession, name: String) {
        dismissShelf()
        Task { @MainActor [weak self] in
            do {
                try await Task.detached(priority: .userInitiated) { try session.choose(id) }.value
                session.activate()
            } catch {
                self?.tabNotice("Couldn’t switch tabs", "Right-click \(name) again to see the latest open tabs.")
            }
        }
    }

    private func tabNotice(_ title: String, _ body: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = body
        alert.runModal()
    }
}
