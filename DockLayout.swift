import AppKit

/// Positions are measured from the display midpoint, increasing downwards.
/// Pointer distance is always measured against the unmodified icon slots.
struct DockLayout {
    struct Tile {
        var center: CGFloat
        var size: CGFloat
    }
    var tiles: [Tile]
    var top: CGFloat
    var bottom: CGFloat
    var plate: CGFloat
    var width: CGFloat
    var height: CGFloat { bottom - top }
    var frames: [NSRect] { tiles.map { NSRect(x: 8, y: bottom - $0.center - $0.size / 2,
                                               width: $0.size, height: $0.size) } }

    static func make(count: Int, folder: Int, available: CGFloat,
                     normal: CGFloat, large: CGFloat, pointer: CGFloat? = nil) -> DockLayout {
        let n = CGFloat(count)
        let divider: CGFloat = 9
        let pad: CGFloat = 6
        let room = max(60, available - divider - 2 * pad)
        // Preserve hover room, even on smaller displays with many open apps.
        let pitch = min(normal + 2, max(1, (room - min(0.20 * room, 2.45 * (large - normal))) / n))
        let base = min(normal, max(1, pitch - min(2, pitch * 0.10)))
        let length = pitch * n + divider + 2 * pad
        let centers = (0..<count).map { i in
            -length/2 + pad + (CGFloat(i) + 0.5) * pitch + (i >= folder ? divider : 0)
        }
        var gains = Array(repeating: CGFloat.zero, count: count)
        var above: CGFloat = 0
        if let pointer {
            let cursor = min(centers[count-1], max(centers[0], pointer))
            let radius = pitch * 2.32
            for i in gains.indices {
                let distance = abs(centers[i] - cursor)
                if distance < radius {
                    gains[i] = (large - base) * 0.5 * (1 + cos(.pi * distance / radius))
                }
            }
            let total = gains.reduce(0, +)
            if total > 0 {
                let scale = min(1, max(0, available - length) / total)
                for i in gains.indices {
                    gains[i] *= scale
                    above += gains[i] * min(1, max(0, 0.5 + (cursor - centers[i]) / pitch))
                }
            }
        }
        let grow = gains.reduce(0, +)
        let h = length + grow
        // Anchor the wave at the cursor, then clamp only at display boundaries.
        let top = min(available / 2 - h, max(-available / 2, -length / 2 - above))
        var bonus: CGFloat = 0
        var tiles: [Tile] = []
        for i in centers.indices {
            let center = centers[i] + top + length/2 + bonus + gains[i]/2
            tiles.append(Tile(center: center, size: base + gains[i]))
            bonus += gains[i]
        }
        return DockLayout(tiles: tiles, top: top, bottom: top+h,
                          plate: base+14, width: base+14+(gains.max() ?? 0))
    }

    func interpolated(to end: DockLayout, fraction f: CGFloat) -> DockLayout {
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b-a)*f }
        var values: [Tile] = []
        for (i, target) in end.tiles.enumerated() {
            let start = i < tiles.count ? tiles[i] : Tile(center: bottom-5, size: 0.5)
            values.append(Tile(center: mix(start.center, target.center), size: mix(start.size, target.size)))
        }
        return DockLayout(tiles: values, top: mix(top,end.top), bottom: mix(bottom,end.bottom),
                          plate: mix(plate,end.plate), width: mix(width,end.width))
    }
}

struct DockAppearance {
    let normal: CGFloat
    let large: CGFloat
    let indicators: Bool
    init(prefs: [String: Any] = UserDefaults.standard.persistentDomain(forName: "com.apple.dock") ?? [:]) {
        let size = (prefs["tilesize"] as? NSNumber)?.doubleValue ?? 42
        let peak = (prefs["largesize"] as? NSNumber)?.doubleValue ?? 70
        normal = min(128,max(16,size))
        large = min(160,max(normal, peak))
        indicators = prefs["show-process-indicators"] as? Bool ?? true
    }
}
