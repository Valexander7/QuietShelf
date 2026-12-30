import AppKit
import ServiceManagement

@main
enum InterfaceTest {
    @MainActor
    static func checkDockBounce() {
        let defaults = EphemeralDefaults()
        let base: [String: Any] = ["orientation": "bottom", "autohide": false, "tilesize": 48]
        var dock = base
        var writes = 0
        var failNext = false
        func makeMode() -> DockMode {
            DockMode(isolated: defaults, read: { dock }, write: { desired, managed in
                writes += 1
                for key in managed.keys { dock[key] = desired[key] }
                if failNext { failNext = false; return false }
                return true
            })
        }
        let mode = makeMode()
        let install = InstallPlan.Action.install.launchArguments
        precondition(install.contains("--welcome") && install.contains("--quiet-dock"))
        precondition(!InstallPlan.Action.open.launchArguments.contains("--quiet-dock"))
        precondition(mode.prepareBounce(installing: false) && writes == 0)
        precondition(mode.prepareBounce(installing: install.contains("--quiet-dock")))
        precondition(!mode.enabled && mode.managesBounce && writes == 1)
        precondition(dock["no-bouncing"] as? Bool == true && dock["launchanim"] as? Bool == false)
        precondition(dock["orientation"] as? String == "bottom" && dock["autohide"] as? Bool == false)
        precondition(makeMode().prepareBounce(installing: true) && writes == 1)
        precondition(mode.restoreBounce() && dock as NSDictionary == base as NSDictionary)

        // Preserve explicit choices, including settings that were already quiet.
        for launch in [true, false] {
            for quiet in [true, false] {
                dock["launchanim"] = launch
                dock["no-bouncing"] = quiet
                let original = dock
                precondition(mode.prepareBounce(installing: true))
                precondition(mode.enable() && mode.enabled)
                precondition(makeMode().restore() && dock as NSDictionary == original as NSDictionary)
            }
        }
        dock = base
        let before = writes
        precondition(mode.enable() && writes == before + 1)
        precondition(dock["no-bouncing"] as? Bool == true && dock["orientation"] as? String == "right")
        dock["launchanim"] = true
        precondition(mode.restore() && dock["launchanim"] as? Bool == true && dock["no-bouncing"] == nil)

        // A pre-1.5.5 backup has no bounce values. Capture them once on upgrade.
        dock = DockSettings.hidden
        dock["orientation"] = "left"
        dock["no-bouncing"] = true
        defaults.set(["original": ["orientation": "bottom"]], forKey: "QuietShelf.savedDock.v1")
        precondition(mode.prepareBounce(installing: false))
        precondition(dock["orientation"] as? String == "left" && dock["launchanim"] as? Bool == false)
        dock["launchanim"] = true
        precondition(makeMode().prepareBounce(installing: false))
        precondition(dock["launchanim"] as? Bool == true)
        precondition(mode.restore() && dock["no-bouncing"] as? Bool == true)
        precondition(dock["launchanim"] as? Bool == true && dock["orientation"] as? String == "left")
        precondition(!mode.managesBounce && !mode.enabled)

        dock = base
        failNext = true
        precondition(!mode.prepareBounce(installing: true) && !mode.managesBounce)
        precondition(dock as NSDictionary == base as NSDictionary)
        precondition(mode.prepareBounce(installing: true))
        failNext = true
        precondition(!mode.enable() && !mode.enabled && mode.managesBounce)
        precondition(mode.restoreBounce() && dock as NSDictionary == base as NSDictionary)
        print("Dock bouncing OK. Install, standalone, replacement, upgrade, manual edits and rollback.")
    }

    @MainActor
    static func checkEdge(_ screen: NSScreen, side: ShelfSide, controller: Controller) {
        let edge = EdgeShelf(screen: screen, side: side, showWindow: false) {
            controller.bar(width: $0)
        }
        defer { edge.close() }
        let tab = edge.panel.contentView as! ActionButton
        let hidden = edge.panel.frame
        let display = screen.frame
        let point: NSPoint
        precondition(edge.side == side && hidden.width > 0 && hidden.height > 0)
        if side == .bottom {
            point = NSPoint(x: display.midX, y: display.minY)
            precondition(hidden.size == NSSize(width: 308, height: 2))
            precondition(hidden.minY == display.minY && abs(hidden.midX - display.midX) <= 0.5)
        } else {
            let x = side == .left ? display.minX : display.maxX - 1 / screen.backingScaleFactor
            point = NSPoint(x: x, y: display.midY)
            precondition(side == .left ? hidden.minX == display.minX : hidden.maxX == display.maxX)
            precondition(abs(hidden.midY - display.midY) <= 0.5)
        }
        precondition(hidden.contains(point))
        precondition(tab.hitTest(edge.panel.convertPoint(fromScreen: point)) === tab)
        if side == .bottom {
            let lastPixel = NSPoint(x: point.x, y: point.y + 1/screen.backingScaleFactor)
            precondition(tab.hitTest(edge.panel.convertPoint(fromScreen: lastPixel)) === tab)
        }
        precondition(tab.cell?.accessibilityLabel() == "Show QuietShelf")
        edge.expand()
        let panel = edge.panel
        let bar = panel.contentView as! ShelfView
        bar.settle()
        let labels = controller.catalog.pins.map(\.name) + ["Other Apps"]
        checkLayout(bar, labels: labels)
        checkPanel(edge, bar: bar, panel: panel)
        precondition(panel.frame.contains(point))
        magnify(bar, index: bar.buttons.count / 2, labels: labels)
        checkPanel(edge, bar: bar, panel: panel)
        bar.hover(at: nil)
        bar.settle()
        bar.folderButton.performClick(nil)
        bar.settle()
        checkLayout(bar, labels: labels + controller.catalog.others.map(\.name))
        checkPanel(edge, bar: bar, panel: panel)
        edge.collapse()
        precondition(edge.panel.frame == hidden)
    }

    @MainActor
    static func checkPanel(_ edge: EdgeShelf, bar: ShelfView, panel: NSPanel) {
        precondition(edge.panel === panel && panel.contentView === bar && bar.window === panel)
        precondition(!panel.isVisible && !panel.isKeyWindow)
        let display = edge.screen.frame
        precondition(display.contains(panel.frame))
        precondition(bar.side == edge.side)
        switch edge.side {
        case .left: precondition(panel.frame.minX == display.minX)
        case .bottom: precondition(panel.frame.minY == display.minY)
        case .right: precondition(panel.frame.maxX == display.maxX)
        }
    }

    @MainActor
    static func checkLayout(_ bar: ShelfView, labels: [String]) {
        precondition(bar.buttons.count == labels.count)
        for (index, button) in bar.buttons.enumerated() {
            precondition(button.isDescendant(of: bar) && !button.isHidden)
            precondition(button.image != nil && button.cell?.accessibilityRole() == .button)
            precondition(button.cell?.accessibilityLabel() == labels[index])
            precondition(button.frame.width > 0 && button.frame.width == button.frame.height)
            precondition(bar.bounds.contains(button.frame))
            if index > 0 {
                let previous = bar.buttons[index - 1].frame
                if bar.side == .bottom {
                    precondition(previous.maxX <= button.frame.minX)
                    precondition(previous.maxY > button.frame.minY && previous.minY < button.frame.maxY)
                } else {
                    precondition(previous.minY >= button.frame.maxY)
                    precondition(previous.maxX > button.frame.minX && previous.minX < button.frame.maxX)
                }
            }
        }
    }

    @MainActor
    static func magnify(_ bar: ShelfView, index: Int, labels: [String], exact: Bool = false) {
        let panel = bar.window!
        let frame = bar.buttons[index].frame
        let point = NSPoint(x: frame.midX, y: frame.midY)
        let stationary = panel.convertPoint(toScreen: bar.convert(point, to: nil))
        bar.hover(at: point)
        bar.settle()
        checkLayout(bar, labels: labels)
        let enlarged = bar.buttons[index].frame
        if exact {
            precondition(frame.size == NSSize(width: 42, height: 42))
            precondition(enlarged.size == NSSize(width: 70, height: 70))
        }
        precondition(enlarged.width > frame.width)
        for i in [index - 1, index + 1] where bar.buttons.indices.contains(i) {
            let adjacent = bar.buttons[i].frame.width
            precondition(adjacent > frame.width && adjacent < enlarged.width)
        }
        // Compare in screen coordinates because both the panel and its contents can move.
        let local = bar.convert(panel.convertPoint(fromScreen: stationary), from: nil)
        precondition(enlarged.contains(local))
    }

    @MainActor
    static func render(_ view: NSView, appearance: NSAppearance.Name, name: String) throws {
        view.appearance = NSAppearance(named: appearance)
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width * 2),
            pixelsHigh: Int(view.bounds.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        image.size = view.bounds.size
        view.cacheDisplay(in: view.bounds, to: image)
        let file = URL(fileURLWithPath: "build/\(name).png")
        try image.representation(using: .png, properties: [:])!.write(to: file)
    }

    @MainActor
    static func main() throws {
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let apple = UserDefaults.standard.persistentDomain(forName: "com.apple.dock")
        let original = apple?["persistent-apps"] as? NSArray
        let _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let welcome = Controller.welcomeContent().view as! NSStackView
        welcome.layoutSubtreeIfNeeded()
        let labels = welcome.arrangedSubviews.compactMap { $0 as? NSTextField }
        precondition(labels.count == 2 && labels[0].stringValue == "QuietShelf is ready")
        precondition(labels[1].stringValue.contains("Use QuietShelf as My Dock"))
        precondition(labels.allSatisfy { welcome.bounds.contains($0.frame) && $0.frame.height > 10 })
        precondition(welcome.frame.width >= 244 && welcome.frame.width < 340)
        try render(welcome, appearance: .aqua, name: "welcome")
        let defaults = EphemeralDefaults()
        // Fix the icon sizes and pinned list without changing the Mac's preferences.
        let tiles = ["com.apple.TextEdit", "com.apple.calculator"].map {
            ["tile-data": ["bundle-identifier": $0]]
        }
        let controller = Controller(defaults: defaults, readDock: {
            ["tilesize": 42, "largesize": 70, "persistent-apps": tiles]
        })
        var launched: [String] = []
        controller.testOpen = { launched.append($0.id) }
        controller.setupEdges(visible: false)
        precondition(!controller.edges.isEmpty)
        let catalog = controller.catalog
        let pins = catalog.pins.map(\.id)
        for screen in NSScreen.screens {
            checkEdge(screen, side: .left, controller: controller)
            checkEdge(screen, side: .bottom, controller: controller)
            checkEdge(screen, side: .right, controller: controller)
        }
        let running = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && !$0.isTerminated && $0.bundleURL != nil &&
            $0.processIdentifier != ProcessInfo.processInfo.processIdentifier
        }
        precondition(Set(running.compactMap(\.bundleIdentifier)).subtracting(pins) == Set(catalog.others.map(\.id)))
        precondition(controller.edges.allSatisfy { $0.side == .bottom })
        let edge = controller.edges.first!
        let hidden = edge.panel.frame
        let tab = edge.panel.contentView as! ActionButton
        precondition(tab.cell?.accessibilityLabel() == "Show QuietShelf")
        try render(tab, appearance: .aqua, name: "tab")
        try render(tab, appearance: .darkAqua, name: "tab-dark")
        edge.expand()
        let panel = edge.panel
        let bar = panel.contentView as! ShelfView
        bar.settle()
        let expected = catalog.pins.map(\.name) + ["Other Apps"]
        precondition(bar.side == .bottom && panel.frame.height == 56)
        let initialFrames = bar.buttons.map(\.frame)
        precondition(!bar.folderOpen && bar.buttons.last === bar.folderButton)
        checkLayout(bar, labels: expected)
        checkPanel(edge, bar: bar, panel: panel)
        for button in bar.buttons.prefix(pins.count) { button.performClick(nil) }
        precondition(launched == pins)
        // Exercise the real timer with fast pointer samples on this offscreen panel.
        let mid = bar.buttons.count / 2
        let anchor = bar.buttons[mid].frame
        let screenPoint = panel.convertPoint(toScreen: NSPoint(x:anchor.midX, y:anchor.midY))
        var changedDuringSweep = false
        for i in 0..<24 {
            let sample = NSPoint(x: screenPoint.x + CGFloat(i % 3) - 1, y: screenPoint.y)
            bar.hover(at: panel.convertPoint(fromScreen: sample))
            RunLoop.current.run(until: Date().addingTimeInterval(0.005))
            if bar.buttons[mid].frame.width > anchor.width + 5 { changedDuringSweep = true }
        }
        precondition(changedDuringSweep)
        RunLoop.current.run(until: Date().addingTimeInterval(0.13))
        precondition(bar.buttons[mid].frame.contains(panel.convertPoint(fromScreen:screenPoint)))
        bar.hover(at:nil)
        bar.settle()
        for i in bar.buttons.indices {
            let b = bar.buttons[i]
            let point = NSPoint(x:b.frame.midX, y:b.frame.midY)
            let originalScreenPoint = panel.convertPoint(toScreen: point)
            bar.hover(at:point)
            bar.settle()
            let under = panel.convertPoint(fromScreen:originalScreenPoint)
            precondition(bar.button(at:under) === b)
            checkLayout(bar,labels:expected)
            checkPanel(edge, bar:bar, panel:panel)
            bar.hover(at:nil)
            bar.settle()
        }
        try render(bar, appearance: .aqua, name: "light")
        try render(bar, appearance: .darkAqua, name: "dark")
        magnify(bar, index: bar.buttons.count / 2, labels: expected, exact: true)
        checkPanel(edge, bar: bar, panel: panel)
        precondition(panel.frame.height == 84)
        try render(bar, appearance: .aqua, name: "magnified")
        bar.hover(at: nil)
        bar.settle()
        precondition(initialFrames == bar.buttons.map(\.frame))

        bar.folderButton.performClick(nil)
        bar.settle()
        let others = catalog.others
        let allLabels = expected + others.map(\.name)
        precondition(bar.folderOpen && bar.buttons[pins.count] === bar.folderButton)
        checkPanel(edge, bar: bar, panel: panel)
        checkLayout(bar, labels: allLabels)
        for button in bar.buttons.dropFirst(expected.count) {
            precondition(button.context!().item(withTitle: "Add to Favorites") is Choice)
        }
        for i in bar.buttons.indices {
            let b = bar.buttons[i]
            let point = NSPoint(x:b.frame.midX, y:b.frame.midY)
            let fixedPoint = panel.convertPoint(toScreen:point)
            bar.hover(at:point)
            bar.settle()
            precondition(bar.button(at:panel.convertPoint(fromScreen:fixedPoint)) === b)
            checkLayout(bar,labels:allLabels)
            checkPanel(edge, bar:bar, panel:panel)
            bar.hover(at:nil)
            bar.settle()
        }
        try render(bar, appearance: .aqua, name: "inline")
        try render(bar, appearance: .darkAqua, name: "inline-dark")
        if !others.isEmpty {
            magnify(bar, index: expected.count + others.count / 2, labels: allLabels)
            checkPanel(edge, bar: bar, panel: panel)
            try render(bar, appearance: .darkAqua, name: "inline-hover")
            bar.hover(at: nil)
            bar.settle()
        }
        bar.folderButton.performClick(nil)
        bar.settle()
        precondition(!bar.folderOpen && launched == pins)
        checkPanel(edge, bar: bar, panel: panel)
        checkLayout(bar, labels: expected)
        precondition(initialFrames == bar.buttons.map(\.frame))
        for i in others.indices.prefix(2) {
            let before = launched.count
            if !bar.folderOpen { bar.folderButton.performClick(nil) }
            bar.settle()
            bar.buttons[expected.count + i].performClick(nil)
            precondition(launched.count == before + 1 && launched.last == others[i].id)
        }
        if let item = others.first {
            if !bar.folderOpen { bar.folderButton.performClick(nil) }
            bar.settle()
            let optionsForIcon = bar.buttons[expected.count].context!()
            (optionsForIcon.item(withTitle: "Add to Favorites") as! Choice).choose()
            precondition(catalog.pins.last?.id == item.id)
            precondition(!catalog.others.contains { $0.id == item.id })
            precondition(AppCatalog(defaults: defaults).pins.last?.id == item.id)
            let bar2 = controller.bar(width: 1400)
            let options = bar2.buttons[bar2.buttons.count - 2].context!()
            (options.item(withTitle: "Remove from Favorites") as! Choice).choose()
            precondition(catalog.pins.map(\.id) == pins)
            precondition(catalog.others.contains { $0.id == item.id })
            let restoredBar = controller.bar(width: 1400)
            restoredBar.settle()
            checkLayout(restoredBar, labels: expected)
        }
        let status = NSMenu()
        controller.fillStatusMenu(status)
        precondition(status.items.last?.title == "Quit QuietShelf")
        let otherMenu = controller.otherMenu()
        precondition(otherMenu.items.prefix(others.count).map(\.title) == others.map(\.name))
        let position = status.item(withTitle: "Shelf Position")!.submenu!
        precondition(position.items.map(\.title) == ["Left", "Bottom", "Right"])
        precondition(position.items.map(\.state) == [.off, .on, .off])
        checkDockBounce()
        let originalDock: [String: Any] = ["orientation": "bottom", "autohide": true]
        let restored = DockSettings.restoring(originalDock, current: DockSettings.hidden)
        precondition(restored as NSDictionary == originalDock as NSDictionary)
        var manual = DockSettings.hidden
        manual["orientation"] = "left"
        manual["autohide-delay"] = 1.25
        let kept = DockSettings.restoring(originalDock, current: manual)
        precondition(kept as NSDictionary == manual as NSDictionary)
        precondition(DockMode.mayRegister(.notFound) && DockMode.mayRegister(.notRegistered))
        precondition(!DockMode.mayRegister(.requiresApproval) && !DockMode.mayRegister(.enabled))
        let isolated = DockMode(defaults: defaults)
        precondition(!isolated.prepareBounce(installing: true))
        precondition(!isolated.enable() && !isolated.enabled && !isolated.restore())
        let keep = status.item(withTitle: "Keep Shelf Visible") as! Choice
        keep.choose()
        precondition(defaults.bool(forKey: "QuietShelf.keepOpen"))
        keep.choose()
        precondition(!defaults.bool(forKey: "QuietShelf.keepOpen"))
        for width: CGFloat in [200, 320, 365, 366, 768] {
            let compact = controller.bar(width: width)
            compact.settle()
            precondition(compact.side == .bottom && compact.frame.width <= width)
            checkLayout(compact, labels: expected)
        }
        for i in 0..<50 {
            let fake = ShelfItem(id: "app.\(i)", name: "Long application name \(i)",
                url: URL(fileURLWithPath: "/Applications/Example\(i).app"), icon: NSImage(size: NSSize(width: 20, height: 20)))
            catalog.pin(fake)
        }
        let crowded = catalog.pins.map(\.name) + ["Other Apps"]
        for width: CGFloat in [768, 1366, 1920] {
            let compact = controller.bar(width: width)
            compact.settle()
            precondition(compact.side == .bottom && compact.frame.width <= width && compact.buttons[0].frame.width < 42)
            checkLayout(compact, labels: crowded)
            compact.folderButton.performClick(nil)
            compact.settle()
            precondition(compact.side == .bottom && compact.frame.width <= width)
            checkLayout(compact, labels: crowded + catalog.others.map(\.name))
        }
        // Simulate all running apps being pinned. The folder stays available.
        for item in catalog.others { catalog.pin(item) }
        let empty = controller.otherMenu()
        precondition(empty.items.count == 1 && empty.items[0].title == "No other apps open")
        catalog.reset()
        precondition(catalog.pins.map(\.id) == pins)
        edge.collapse()
        precondition(edge.panel.frame == hidden && !edge.expanded)
        for _ in 0..<50 { edge.expand(); edge.collapse() }
        precondition(edge.panel.frame == hidden && !edge.expanded)
        controller.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
        precondition(controller.edges.isEmpty && !edge.panel.isVisible)
        let after = UserDefaults.standard.persistentDomain(forName: "com.apple.dock")
        precondition(original == after?["persistent-apps"] as? NSArray)
        precondition(NSWorkspace.shared.frontmostApplication?.processIdentifier == front)
        print("Interface OK. \(pins.count) favorites, \(others.count) other apps. Bottom, left and right, magnification, inline expansion, pinning, compact sizing, labels, 50 cycles, focus and Apple Dock unchanged.")
    }
}
