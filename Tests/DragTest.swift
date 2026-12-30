import AppKit

@main
@MainActor
enum DragTest {
    static func center(_ button: ActionButton) -> NSPoint {
        NSPoint(x: button.frame.midX, y: button.frame.midY)
    }

    static func gap(_ bar: ShelfView, after index: Int) -> NSPoint {
        let first = bar.buttons[index].frame
        let next = bar.buttons[index + 1].frame
        if bar.side == .bottom {
            return NSPoint(x: (first.maxX + next.minX) / 2, y: first.midY)
        }
        return NSPoint(x: first.midX, y: (first.minY + next.maxY) / 2)
    }

    // Deliver to this private panel, never to the system or the app queue.
    // An unordered deferred window has number -1, so AppKit skips event routing.
    static func gesture(_ bar: ShelfView, from source: ActionButton, to target: NSPoint) {
        let panel = bar.window!
        precondition(!panel.isVisible && source.window === panel)
        let origin = panel.frame.origin
        panel.alphaValue = 0
        panel.setFrameOrigin(NSPoint(x:-20000,y:-20000))
        panel.orderFrontRegardless()
        defer {
            panel.orderOut(nil)
            panel.setFrameOrigin(origin)
        }
        precondition(!panel.isKeyWindow && panel.windowNumber > 0)
        let start = bar.convert(center(source), to: nil)
        precondition(bar.hitTest(center(source)) === source)
        let end = bar.convert(target, to: nil)
        func event(_ type: NSEvent.EventType, at point: NSPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                               timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: panel.windowNumber, context: nil, eventNumber: 0,
                               clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)!
        }
        panel.sendEvent(event(.leftMouseDown, at: start))
        precondition(bar.trackingApp)
        let halfway = NSPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
        panel.sendEvent(event(.leftMouseDragged, at: halfway))
        panel.sendEvent(event(.leftMouseDragged, at: end))
        if hypot(start.x-end.x,start.y-end.y) >= 5 {
            precondition(bar.subviews.last is DragGuide && source.alphaValue < 1)
            if bar.side == .bottom && bar.dropTarget(for: source, at: target) == .main(1) {
                let r = bar.bitmapImageRepForCachingDisplay(in:bar.bounds)!
                bar.cacheDisplay(in:bar.bounds,to:r)
                try! r.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"build/drop-preview.png"))
            }
        }
        panel.sendEvent(event(.leftMouseUp, at: end))
        precondition(!bar.trackingApp && !(bar.subviews.last is DragGuide) && source.alphaValue == 1)
    }

    static func exercise(_ side: ShelfSide) {
        let defaults = EphemeralDefaults()
        defaults.set(side.rawValue, forKey: "QuietShelf.side")
        // Seed a private list so this test does not import or edit anyone's Dock.
        let fixtures = ["Calculator", "TextEdit"].map { name -> [String: String] in
            let url = URL(fileURLWithPath: "/System/Applications/\(name).app", isDirectory: true)
            return ["id": Bundle(url: url)!.bundleIdentifier!, "url": url.absoluteString]
        }
        defaults.set(fixtures, forKey: "QuietShelf.favorites.v1")
        let controller = Controller(defaults: defaults, readDock: { [:] })
        var launches: [String] = []
        controller.testOpen = { launches.append($0.id) }
        controller.setupEdges(visible: false)
        defer { controller.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification)) }
        let edge = controller.edges.first!
        let catalog = controller.catalog
        let original = catalog.pins.map(\.id)
        precondition(original == [AppCatalog.finderID] + fixtures.map { $0["id"]! })
        edge.expand()
        var bar = edge.panel.contentView as! ShelfView
        bar.settle()
        bar.folderButton.performClick(nil)
        bar.settle()
        let extras = Array(catalog.others.prefix(2))
        precondition(!extras.isEmpty, "DragTest needs one running app outside the test favorites.")

        func currentBar(_ expected: [String], _ step: String) -> ShelfView {
            precondition(catalog.pins.map(\.id) == expected, "\(step): wrong order after drop")
            RunLoop.current.run(until: Date().addingTimeInterval(0.03))
            precondition(edge.expanded && !edge.panel.isVisible && !edge.panel.isKeyWindow)
            let current = edge.panel.contentView as! ShelfView
            current.settle()
            precondition(current.side == side && current.folderOpen, "\(step): folder closed")
            let labels = catalog.pins.map(\.name) + ["Other Apps"] + catalog.others.map(\.name)
            precondition(current.buttons.map { $0.cell?.accessibilityLabel() ?? "" } == labels)
            precondition(catalog.pins.map(\.id) == expected)
            precondition(AppCatalog(defaults: defaults).pins.map(\.id) == expected, "\(step): not saved")
            precondition(Set(expected).isDisjoint(with: catalog.others.map(\.id)))
            precondition(launches.isEmpty, "\(step): drag launched an app")
            return current
        }

        var expected = original
        for item in extras {
            let i = catalog.others.firstIndex { $0.id == item.id }!
            let source = bar.buttons[expected.count + 1 + i]
            gesture(bar, from: source, to: gap(bar, after: 0))
            expected.insert(item.id, at: 1)
            bar = currentBar(expected, "Insert after Finder")
        }

        // Move the first favorite past the next one, then cancel a drag off the strip.
        gesture(bar, from: bar.buttons[1], to: gap(bar, after: 2))
        expected.swapAt(1, 2)
        bar = currentBar(expected, "Reorder")
        let outside = NSPoint(x: bar.bounds.maxX + 160, y: bar.bounds.maxY + 160)
        gesture(bar, from: bar.buttons[2], to: outside)
        bar = currentBar(expected, "Cancel outside")

        for item in extras {
            let i = expected.firstIndex(of: item.id)!
            gesture(bar, from: bar.buttons[i], to: center(bar.folderButton))
            expected.remove(at: i)
            bar = currentBar(expected, "Return to Other Apps")
            precondition(catalog.others.filter { $0.id == item.id }.count == 1)
        }
        precondition(expected == original)
        let source = bar.buttons[1]
        let point = center(source)
        gesture(bar, from: source, to: NSPoint(x: point.x + 2, y: point.y + 2))
        RunLoop.current.run(until: Date().addingTimeInterval(0.03))
        precondition(launches == [original[1]], "Slight pointer motion must produce one click")
        precondition(AppCatalog(defaults: defaults).pins.map(\.id) == original)
        print("Drag OK. \(side.rawValue), \(extras.count) app moves, reorder, cancellation, persistence and click.")
    }

    static func main() {
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        for side in [ShelfSide.bottom, .left, .right] { exercise(side) }
        precondition(NSWorkspace.shared.frontmostApplication?.processIdentifier == front)
    }
}
