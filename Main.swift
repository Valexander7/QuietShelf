import AppKit

@main
enum QuietShelf {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        let check = CommandLine.arguments.contains("--check")
        if CommandLine.arguments.contains("--dock-status") {
            let mode = DockMode(defaults: .standard)
            let side = UserDefaults.standard.string(forKey: "QuietShelf.side") ?? "bottom"
            print("Mode=\(mode.enabled) Login=\(mode.loginEnabled) status=\(mode.loginCode) Shelf=\(side) Dock=\(DockSettings.current())")
            return
        }
        // Read-only smoke check in the actual bundle. No visible windows or preference writes.
        app.setActivationPolicy(.accessory)
        if !check, let id = Bundle.main.bundleIdentifier,
           !UpdateHandoff.canStart(NSRunningApplication.runningApplications(withBundleIdentifier: id)) {
            return
        }
        let controller = Controller(defaults: check ? EphemeralDefaults() : .standard)
        if check {
            controller.backgroundCheck = { [unowned controller] in
                let before = NSWorkspace.shared.frontmostApplication?.processIdentifier
                controller.setupEdges(visible: false)
                let items = controller.catalog
                guard !controller.edges.isEmpty, items.pins.first?.id == AppCatalog.finderID else {
                    fputs("No active Mac desktop or Finder.\n", stderr)
                    exit(2)
                }
                for edge in controller.edges {
                    guard !edge.panel.isVisible, !edge.expanded, !edge.panel.isKeyWindow,
                          edge.panel.styleMask.contains(.nonactivatingPanel) else { exit(3) }
                    let tab = edge.panel.contentView as! ActionButton
                    tab.onHover?()
                    let bar = edge.panel.contentView as! ShelfView
                    guard !edge.panel.isVisible, edge.expanded,
                          bar.buttons.last?.accessibilityLabel() == "Other Apps",
                          edge.screen.frame.contains(edge.panel.frame),
                          (edge.side == .bottom ? edge.panel.frame.width > edge.panel.frame.height : edge.panel.frame.height > edge.panel.frame.width) else { exit(4) }
                    let folder = bar.buttons.last!
                    folder.invoke(folder)
                    bar.settle()
                    let extra = bar.buttons.dropFirst(items.pins.count + 1)
                    guard bar.folderOpen, edge.panel.contentView === bar,
                          extra.map({ $0.cell?.accessibilityLabel() }) == items.others.map({ $0.name }),
                          extra.allSatisfy({ $0.image != nil && bar.bounds.contains($0.frame) }) else { exit(6) }
                    let icon = bar.buttons[1]
                    let base = icon.frame.width
                    bar.hover(at: NSPoint(x:icon.frame.midX, y:icon.frame.midY))
                    bar.settle()
                    // Equal normal and peak sizes are a valid Dock preference.
                    let peak = DockAppearance().large
                    guard icon.frame.width >= base, (base >= peak || icon.frame.width > base),
                          edge.screen.frame.contains(edge.panel.frame) else { exit(7) }
                    folder.invoke(folder)
                    bar.settle()
                    guard !bar.folderOpen, bar.buttons.count == items.pins.count+1 else {exit(8)}
                    edge.collapse()
                }
                if Bundle.main.object(forInfoDictionaryKey: Release.keyName) != nil {
                    let status = NSMenu()
                    controller.fillStatusMenu(status)
                    guard let updates = status.item(withTitle: "Updates")?.submenu,
                          updates.item(withTitle: "Check for Updates…")?.action != nil,
                          updates.item(withTitle: "Update Automatically")?.state == .on else { exit(9) }
                    print("Release update controls OK. No network request.")
                }
                let menu = controller.otherMenu()
                let ids = items.others.map(\.id)
                let names = items.others.map(\.name)
                guard menu.items.prefix(names.count).map(\.title) == names,
                      Set(ids).isDisjoint(with: items.pins.map(\.id)),
                      NSWorkspace.shared.frontmostApplication?.processIdentifier == before,
                      !NSApp.isActive else { exit(5) }
                print("QuietShelf OK. \(controller.edges.count) displays, \(items.pins.count) favorites including Finder, \(ids.count) unpinned apps. No focus change.")
                NSApp.terminate(nil)
            }
        }
        app.delegate = controller
        withExtendedLifetime(controller) { app.run() }
    }
}
