import AppKit

@main @MainActor
enum BrowserMenuTest {
    static func wait(line: Int = #line, until ready: () -> Bool) {
        let limit = Date().addingTimeInterval(4)
        while !ready() && Date() < limit { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
        precondition(ready(), "Timeout waiting at line \(line)")
    }

    static func click(_ button: ActionButton, control: Bool = false) {
        let panel = button.window!
        precondition(!panel.isKeyWindow && panel.alphaValue == 0)
        let position = NSPoint(x: button.bounds.midX, y: button.bounds.midY)
        let point = button.convert(position, to: nil)
        let event = NSEvent.mouseEvent(with: control ? .leftMouseDown : .rightMouseDown, location: point,
            modifierFlags: control ? [.control] : [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        precondition(button.superview!.hitTest(button.superview!.convert(point, from:nil)) === button)
        panel.sendEvent(event)
    }

    static func main() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let controller = Controller(defaults: EphemeralDefaults(), readDock: { ["persistent-apps": []] })
        let chrome = ShelfItem(id: "com.google.Chrome", name: "Google Chrome",
            url: URL(fileURLWithPath: "/Applications/Google Chrome.app"), icon: NSImage(size: NSSize(width: 48, height: 48)))
        let windows = [
            TabWindow(id: "w1", tabs: [BrowserTab(id: "a", title: "Same title", active: true),
                                       BrowserTab(id: "b", title: "Same title", active: false)]),
            TabWindow(id: "w2", tabs: [BrowserTab(id: "c", title: "  One\n  two  ", active: true),
                                       BrowserTab(id: "d", title: "", active: false),
                                       BrowserTab(id: "e", title: String(repeating: "x", count: 100), active: false)])
        ]
        var menu: NSMenu?
        var activated = false
        var selected: String?
        var launches = 0
        controller.testOpen = { _ in launches += 1 }
        controller.presentTabs = { value, _, _ in menu = value }
        controller.tabSession = { id in
            precondition(id == chrome.id)
            return TabSession(read: { windows }, choose: { selected = $0 }, activate: { activated = true })
        }
        let panel = NSPanel(contentRect: NSRect(x:-20000, y:-20000, width:500, height:90),
            styleMask:[.borderless, .nonactivatingPanel], backing:.buffered, defer:true)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        defer { panel.orderOut(nil) }
        let bar = controller.bar(width: 1000)
        panel.contentView = bar
        bar.resize = { size, _ in panel.setContentSize(size) }
        bar.setFolder(true, items: [chrome])
        bar.settle()
        let icon = bar.buttons.last!
        click(icon)
        wait { menu != nil }
        let first = menu!
        let unpinnedOptions = first.item(withTitle: "Options")!.submenu!
        precondition(unpinnedOptions.item(withTitle: "Add to Favorites") != nil)
        precondition(first.item(withTitle: "More Tabs") == nil)
        precondition(first.items.count == 7 && first.items.filter { $0.state == .on }.count == 1)
        let duplicates = first.items.filter { $0.title == "Same title" }
        precondition(duplicates.count == 2 && duplicates[0].state == .on && duplicates[1].state == .off)
        precondition(first.item(withTitle: "One two")?.state == .off)
        precondition(first.item(withTitle: "Untitled tab") != nil)
        precondition(first.items.contains { $0.title.hasSuffix("…") && $0.toolTip?.count == 100 })
        (duplicates[1] as! Choice).choose()
        wait { activated }
        precondition(selected == "b" && launches == 0)
        controller.catalog.pin(chrome)
        bar.reloadFavorites(controller.catalog.pins, others: [])
        bar.settle()
        menu = nil
        let pin = bar.buttons[1]
        click(pin, control: true)
        wait { menu != nil }
        let options = menu!.item(withTitle: "Options")!.submenu!
        precondition(options.item(withTitle: "Remove from Favorites") != nil)
        precondition(options.item(withTitle: "Open Google Chrome") != nil)
        precondition(menu!.items.filter { $0.title == "Same title" }.count == 2)

        // Many windows used to produce one heading and one checkmark per
        // window. The compact root stays bounded while every tab still works.
        let longTitle = String(repeating: "Project 👋🏽 今日 ", count: 12)
        var many: [TabWindow] = []
        for number in 1...17 {
            var items = [BrowserTab(id: "w\(number)", title: number == 1 ? longTitle : "Project \(number)", active: true)]
            if number == 3 || number == 15 {
                items.append(BrowserTab(id: "extra\(number)", title: "Notes", active: false))
            }
            many.append(TabWindow(id: "window\(number)", tabs: items))
        }
        controller.tabSession = { _ in
            TabSession(read: { many }, choose: { selected = $0 }, activate: { activated = true })
        }
        menu = nil
        click(pin)
        wait { menu != nil }
        let compact = menu!
        let overflow = compact.item(withTitle: "More Tabs")!.submenu!
        let rootChoices = compact.items.compactMap { $0 as? Choice }
        let allChoices = rootChoices + overflow.items.compactMap { $0 as? Choice }
        precondition(rootChoices.count == 8 && overflow.items.count == 11 && compact.items.count == 11)
        precondition(compact.items.filter(\.isSeparatorItem).count == 1)
        precondition(allChoices.compactMap(\.toolTip) == many.flatMap(\.tabs).map(\.title))
        precondition(allChoices.filter { $0.state == .on }.count == 1 && rootChoices[0].state == .on)
        precondition(!compact.items.contains { $0.title.hasPrefix("Window ") })
        precondition(compact.size.width <= 355 && compact.size.height <= 325)
        for item in allChoices {
            let width = (item.title as NSString).size(withAttributes: [.font: compact.font ?? NSFont.menuFont(ofSize: 0)]).width
            precondition(width <= 265)
        }
        activated = false
        allChoices.last!.choose()
        wait { activated }
        precondition(selected == "w17" && launches == 0)

        // The current tab is always reachable directly, even when it was
        // initially far beyond the first eight entries.
        let dozen = (1...12).map { BrowserTab(id: String($0), title: "Title \($0)", active: $0 == 12) }
        controller.tabSession = { _ in
            TabSession(read: { [TabWindow(id:"x",tabs:dozen)] }, choose: { selected = $0 }, activate: { activated = true })
        }
        menu = nil
        click(pin)
        wait { menu != nil }
        precondition(menu!.items.first?.state == .on && menu!.items.first?.title == "Title 12")
        let more = menu!.item(withTitle: "More Tabs")!.submenu!
        precondition(more.items.count == 4 && more.items.last?.title == "Title 11")
        let screen = NSRect(x: -1366, y: 100, width: 1366, height: 740)
        for side in [ShelfSide.bottom, .left, .right] {
            let dock: NSRect
            switch side {
            case .bottom: dock = NSRect(x: -1050, y: 100, width: 750, height: 80)
            case .left: dock = NSRect(x: -1366, y: 200, width: 80, height: 490)
            case .right: dock = NSRect(x: -80, y: 200, width: 80, height: 490)
            }
            for fraction in [0.0, 0.5, 1.0] {
                let icon = NSRect(x: dock.minX + (dock.width-60)*fraction,
                                  y: dock.minY + (dock.height-60)*fraction, width: 60, height: 60)
                let frame = Controller.menuFrame(size: compact.size, icon: icon, shelf: dock,
                                                 side: side, screen: screen)
                precondition(screen.contains(frame) && !dock.intersects(frame))
                if side == .bottom { precondition(frame.minY == dock.maxY + 8) }
            }
        }
        menu = nil
        controller.tabSession = { _ in TabSession(read: { throw TabIssue.permission }, choose: { _ in }, activate: {}) }
        click(pin)
        wait { menu != nil }
        precondition(menu!.item(withTitle: "Tab access is off") != nil)
        precondition(menu!.item(withTitle: "Open Google Chrome") != nil)
        menu = nil
        controller.tabSession = { _ in TabSession(read: { [] }, choose: { _ in }, activate: {}) }
        click(pin)
        wait { menu != nil }
        precondition(menu!.item(withTitle: "No regular tabs open") != nil)
        pin.performClick(nil)
        precondition(launches == 1)
        precondition(BrowserTabs.supported("com.brave.Browser") && !BrowserTabs.supported("com.apple.finder"))
        print("Browser menus OK. Right-click, Control-click, pinned, folder, compact 19-tab layout, overflow selection, one checkmark, edge positions, duplicate titles, selection by ID, no access, empty list and left-click.")
    }
}
