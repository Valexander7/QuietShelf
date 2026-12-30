import AppKit

// Only a release over QuietShelf can change a favorite. No files or URLs are
// exchanged with other apps during this local drag.
enum DropTarget: Equatable {
    case main(Int)   // Insertion boundary in the displayed row, before removal.
    case otherApps
}

@MainActor
final class DragGuide: NSView {
    private var marker = NSRect.zero
    private var folder = NSRect.zero
    private var image: NSImage?
    private var cursor = NSPoint.zero
    private var sourceIconSize: CGFloat = 0
    private var target: DropTarget?

    func present(icon: NSImage?, at point: NSPoint, size: CGFloat, target: DropTarget?,
                 marker: NSRect, folder: NSRect) {
        self.image = icon
        self.cursor = point
        self.sourceIconSize = min(48, max(26, size))
        self.marker = marker
        self.folder = folder
        self.target = target
        needsDisplay = true
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        let accent = NSColor.controlAccentColor
        if target == .otherApps {
            let highlight = NSBezierPath(roundedRect:folder.insetBy(dx:-2,dy:-2), xRadius:11, yRadius:11)
            accent.withAlphaComponent(0.22).setFill()
            highlight.fill()
            accent.setStroke()
            highlight.lineWidth = 2.5
            highlight.stroke()
        }
        let edge = sourceIconSize
        let x = min(bounds.maxX - edge, max(0,cursor.x - edge/2))
        let y = min(bounds.maxY - edge, max(0,cursor.y - edge/2))
        let box = NSRect(x:x, y:y, width:edge, height:edge)
        image?.draw(in:box, from:.zero, operation:.sourceOver,
                    fraction:target == nil ? 0.4 : 0.85, respectFlipped:true,
                    hints:[.interpolation: NSImageInterpolation.high.rawValue])
        if case .main = target {
            let line = NSBezierPath(roundedRect:marker, xRadius:1.5, yRadius:1.5)
            NSColor.windowBackgroundColor.setStroke()
            line.lineWidth = 2
            line.stroke()
            accent.setFill()
            line.fill()
        }
    }
}

@MainActor
extension ShelfView {
    /// Use the frozen icon centers so the insertion boundary doesn't jump as
    /// the pointer passes over the magnified neighbors.
    func dropTarget(for source: ActionButton, at point: NSPoint) -> DropTarget? {
        guard bounds.contains(point), let from = buttons.firstIndex(where: { $0 === source }),
              from > 0, let folder = buttons.firstIndex(where: { $0 === folderButton }),
              from != folder, folder > 0 else { return nil }
        let horizontal = side == .bottom
        let along = horizontal ? point.x : -point.y
        let folderStart = horizontal ? folderButton.frame.minX : -folderButton.frame.maxY
        if along >= folderStart {
            return from < folder ? .otherApps : nil
        }
        let before = buttons.prefix(folder).prefix { b in
            (horizontal ? b.frame.midX : -b.frame.midY) < along
        }.count
        let slot = max(1,before)
        if from < folder && (slot == from || slot == from+1) { return nil }
        return .main(slot)
    }

    func marker(for target: DropTarget?) -> NSRect {
        guard case let .main(slot) = target, slot > 0, slot < buttons.count else { return .zero }
        let a = buttons[slot-1].frame
        let b = buttons[slot].frame
        if side == .bottom {
            return NSRect(x: (a.maxX+b.minX)/2 - 1.5, y:7, width:3, height:max(5,bounds.height-14))
        }
        return NSRect(x:7, y:(a.minY+b.maxY)/2-1.5, width:max(5,bounds.width-14), height:3)
    }
}
