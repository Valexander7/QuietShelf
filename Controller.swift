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
        if let check = backgroundCheck { check(); return }
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status?.button?.image = NSImage(systemSymbolName: "rectangle.bottomthird.inset.filled",
                                      accessibilityDescription: "QuietShelf")
            ?? NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: "QuietShelf")
        status?.button?.toolTip = "QuietShelf"
        mainMenu.delegate = self
        status?.menu = mainMenu
        rebuild()
        if CommandLine.arguments.contains("--replace-dock"), !edges.isEmpty {
            if !mode.enable() { NSLog("Apple Dock change was not applied") }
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

    func applicationWillTerminate(_ notification: Notification) {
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
            if self.catalog.pins.contains(where: { $0.id == item.id }) {
                return self.pinMenu(item)
            }
            let menu = NSMenu()
            menu.delegate = self
            menu.addItem(Choice("Add to Favorites") { [weak self] in
                self?.catalog.pin(item)
                self?.updateViews()
            })
            return menu
        })
        view.side = side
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

    private func launch(_ app: ShelfItem) {
        if let testOpen { testOpen(app); return }
        for edge in edges where edge.expanded {
            if !keepOpen { edge.collapse() }
            else if let bar = edge.panel.contentView as? ShelfView, bar.folderOpen {
                bar.setFolder(false, items: [])
            }
        }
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
            menu.addItem(Choice("Quit QuietShelf") { NSApp.terminate(nil) })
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
    func menuWillOpen(_ menu: NSMenu) {
        menuDepth += 1
        for edge in edges { edge.trackingMenu = true; edge.cancel() }
    }
    func menuDidClose(_ menu: NSMenu) {
        menuDepth = max(0, menuDepth - 1)
        if menuDepth == 0 {
            for edge in edges { edge.trackingMenu = false; edge.scheduleCollapse() }
        }
    }
}
