import AppKit

@MainActor @main
enum HoverTest {
    static func center(_ view: NSView) -> NSPoint {
        NSPoint(x: view.frame.midX, y: view.frame.midY)
    }

    static func panel(_ bar: ShelfView) -> NSPanel {
        let panel = NSPanel(contentRect: bar.frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: true)
        panel.contentView = bar
        panel.alphaValue = 0
        panel.setFrameOrigin(NSPoint(x:-20000, y:-20000))
        bar.resize = { [weak panel] size, _ in panel?.setContentSize(size) }
        bar.settle()
        return panel
    }

    static func exerciseHover(_ controller: Controller) {
        precondition(ShelfView.folderHoverDelay == 2)
        let delay = ShelfView.folderHoverDelay
        let bars = (0..<7).map { _ in controller.bar(width: 1350) }
        let panels = bars.map(panel)
        defer { for b in bars { b.stop() }; for p in panels { p.orderOut(nil) } }
        bars[1].side = .left
        bars[2].side = .right
        let start = ProcessInfo.processInfo.systemUptime
        for b in bars {
            b.hover(at: center(b.folderButton))
            b.settle()
            precondition(!b.folderOpen && b.quitButton.isHidden)
        }
        bars[3].hover(at: nil)
        bars[4].freeze()
        bars[5].stop()
        bars[6].folderButton.performClick(nil)
        bars[6].settle()
        precondition(bars[6].folderOpen)
        bars[6].folderButton.performClick(nil)
        bars[6].settle()
        precondition(!bars[6].folderOpen)
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        // Small movement inside the folder cannot restart the timer.
        let b = bars[0]
        let p = center(b.folderButton)
        b.hover(at: NSPoint(x: p.x+1, y: p.y+1))
        b.settle()
        bars[3].hover(at: center(bars[3].folderButton))
        bars[3].settle()
        bars[4].resume()
        let elapsed = { ProcessInfo.processInfo.systemUptime - start }
        while elapsed() < delay - 0.10 {
            precondition(bars.allSatisfy { !$0.folderOpen })
            RunLoop.current.run(until: Date().addingTimeInterval(0.015))
        }
        while elapsed() < delay + 0.55 && !bars.prefix(3).allSatisfy({ $0.folderOpen }) {
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        precondition(elapsed() >= delay - 0.01 && bars.prefix(3).allSatisfy { $0.folderOpen })
        precondition(bars.dropFirst(3).allSatisfy { !$0.folderOpen })
        for bar in bars.prefix(3) {
            bar.settle()
            precondition(bar.buttons.count == controller.catalog.pins.count + controller.catalog.others.count + 1)
        }
        print("Folder opened in", String(format: "%.2f",elapsed()),"seconds on all three edges. Leaving, a menu, teardown and an immediate click canceled earlier timers.")
    }

    static func clickCross(_ bar: ShelfView, cancel: Bool) {
        let window = bar.window!
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        precondition(window.alphaValue == 0 && !window.isKeyWindow)
        let start = center(bar.quitButton)
        let end = cancel ? NSPoint(x: -100, y: -100) : start
        func send(_ type: NSEvent.EventType, _ point: NSPoint) {
            let event = NSEvent.mouseEvent(with:type,location:bar.convert(point,to:nil),modifierFlags:[],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                eventNumber:0, clickCount:1, pressure:type == .leftMouseUp ? 0 : 1)!
            window.sendEvent(event)
        }
        send(.leftMouseDown, start)
        precondition(bar.quitButton.pressed)
        if cancel { send(.leftMouseDragged, end) }
        send(.leftMouseUp, end)
        precondition(!bar.quitButton.pressed)
    }

    static func main() throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let controller = Controller(defaults: EphemeralDefaults(), readDock: { ["persistent-apps": []] })
        var opened = 0
        var requests: [String] = []
        controller.testOpen = { _ in opened += 1 }
        // Never terminate a real user app in the test suite.
        controller.requestQuit = { app in requests.append(app.bundleIdentifier!); return true }
        exerciseHover(controller)
        guard let item = controller.catalog.others.first else { fatalError("Open a regular Mac app for this test.") }
        let bar = controller.bar(width: 1800)
        let host = panel(bar)
        defer { bar.stop(); host.orderOut(nil) }
        bar.setFolder(true, items:[item])
        bar.settle()
        let icon = bar.buttons.last!
        func show(_ button: ActionButton) {
            bar.hover(at: center(button))
            bar.settle()
            precondition(!bar.quitButton.isHidden && bar.quitButton.anchor === button)
            precondition(bar.quitButton.accessibilityLabel() == "Quit " + item.name)
            precondition(bar.hitTest(center(button)) === button)
            let target = center(bar.quitButton)
            let start = center(button)
            for i in 1...8 {
                let r = CGFloat(i)/8
                bar.hover(at: NSPoint(x:start.x+(target.x-start.x)*r, y:start.y+(target.y-start.y)*r))
                bar.settle()
            }
            precondition(bar.quitButton.hot && target == center(bar.quitButton))
            precondition(bar.hitTest(target) === bar.quitButton)
        }
        show(icon)
        let image = bar.bitmapImageRepForCachingDisplay(in: bar.bounds)!
        bar.cacheDisplay(in:bar.bounds, to:image)
        try image.representation(using: .png, properties:[:])!.write(to:URL(fileURLWithPath:"build/quit-preview.png"))
        clickCross(bar, cancel:true)
        precondition(requests.isEmpty && opened == 0)
        show(icon)
        clickCross(bar, cancel:false)
        precondition(requests == [item.id] && opened == 0 && bar.folderOpen)
        bar.hover(at:nil)
        bar.settle()
        precondition(bar.quitButton.isHidden)
        controller.catalog.pin(item)
        bar.reloadFavorites(controller.catalog.pins, others: [])
        bar.settle()
        let pin = bar.buttons[1]
        show(pin)
        bar.quitButton.performClick(nil)
        precondition(requests == [item.id, item.id] && opened == 0)
        precondition(controller.catalog.pins[1].id == item.id)
        let options = pin.context!()
        let quit = options.item(withTitle:"Quit " + item.name)!
        precondition(quit.keyEquivalent == "x" && quit.keyEquivalentModifierMask.isEmpty)
        let key = NSEvent.keyEvent(with:.keyDown, location:.zero, modifierFlags:[], timestamp:0,
            windowNumber:0, context:nil, characters:"x", charactersIgnoringModifiers:"x", isARepeat:false, keyCode:7)!
        options.update()
        precondition(options.performKeyEquivalent(with:key))
        precondition(requests.count == 3 && requests.last == item.id)
        bar.hover(at:nil)
        bar.settle()
        for side in [ShelfSide.left, .right, .bottom] {
            bar.side = side
            show(pin)
            precondition(bar.bounds.contains(bar.quitButton.frame))
            bar.hover(at:nil)
            bar.settle()
        }
        show(pin)
        bar.freeze()
        precondition(bar.quitButton.isHidden)
        bar.resume()
        bar.hover(at:nil)
        bar.settle()
        for button in [bar.buttons[0],bar.folderButton] {
            bar.hover(at:center(button))
            bar.settle()
            precondition(bar.quitButton.isHidden)
            bar.hover(at:nil)
            bar.settle()
        }
        let closed = ShelfItem(id:"org.quietshelf.notrunning",name:"Closed",url:URL(fileURLWithPath:"/Closed.app"),icon:item.icon)
        bar.setFolder(true,items:[closed])
        bar.settle()
        bar.hover(at:center(bar.buttons.last!))
        bar.settle()
        precondition(bar.quitButton.isHidden)
        precondition(bar.buttons.last!.context?().item(withTitle:"Quit Closed") == nil)
        precondition(bar.buttons[0].context?().item(withTitle:"Quit Finder") == nil)
        print("Hover and Quit OK. Cancel, exact target, pinned app, expanded app, menu X, Finder and closed apps.")
    }
}
