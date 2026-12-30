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
        precondition(first.item(withTitle: "Add to Favorites") != nil)
        precondition(first.item(withTitle: "Window 1 · 2 tabs") != nil)
        precondition(first.item(withTitle: "Window 2 · 3 tabs") != nil)
        let duplicates = first.items.filter { $0.title == "Same title" }
        precondition(duplicates.count == 2 && duplicates[0].state == .on && duplicates[1].state == .off)
        precondition(first.item(withTitle: "One two")?.state == .on)
        precondition(first.item(withTitle: "Untitled tab") != nil)
        precondition(first.items.contains { $0.title.count == 64 && $0.toolTip?.count == 100 })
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
        precondition(menu!.item(withTitle: "Remove from Favorites") != nil)
        precondition(menu!.item(withTitle: "Open Google Chrome") != nil)
        precondition(menu!.items.filter { $0.title == "Same title" }.count == 2)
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
        print("Browser menus OK. Right-click, Control-click, pinned, folder, window groups, duplicate titles, selection by ID, no access, empty list and left-click.")
    }
}
