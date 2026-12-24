import AppKit
import EditCore
import Metal

/// Picking a color: the pointer is a round glass with enlarged pixels, the one in the middle framed, its value below.
@MainActor
final class Loupe: StageHandles {
    private unowned let view: ViewerView
    private var model: AppModel { view.model }
    init(_ view: ViewerView) { self.view = view }
    private static let side = 11

    /// Escape gives up wherever the focus is: picking often starts in a small window of its own.
    private var keys: Any?
    func follow() {
        if model.viewer.picking, keys == nil {
            keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
                let used = e.keyCode == 53 && MainActor.assumeIsolated { self?.model.viewer.picking ?? false }
                if used { MainActor.assumeIsolated { self?.model.viewer.endPick(nil) } }
                return used ? nil : e
            }
        } else if !model.viewer.picking, let k = keys { NSEvent.removeMonitor(k); keys = nil }
    }

    /// The pixels around a point, as they show (BGRA), and the color in the middle.
    private func look(_ p: ViewPoint, _ s: StageScene) -> (pixels: [UInt8], color: RGBA)? {
        guard let t = model.player.screen.picture, t.storageMode == .shared, t.pixelFormat == .bgra8Unorm || t.pixelFormat == .bgra8Unorm_srgb, s.map.frame.contains(p.cg) else { return nil }
        let n = Loupe.side, f = s.map.frame
        let x = Int((p.x - Double(f.minX)) / Double(f.width) * Double(t.width)), y = Int((p.y - Double(f.minY)) / Double(f.height) * Double(t.height))
        var out = [UInt8](repeating: 0, count: n * n * 4)
        // Beyond the edge of the picture it is black.
        for i in 0..<n * n { out[i * 4 + 3] = 255 }
        let x0 = max(0, x - n / 2), x1 = min(t.width, x + n / 2 + 1), y0 = max(0, y - n / 2), y1 = min(t.height, y + n / 2 + 1)
        guard x1 > x0, y1 > y0 else { return nil }
        let row = n * 4, skip = (y0 - (y - n / 2)) * row + (x0 - (x - n / 2)) * 4
        out.withUnsafeMutableBytes { b in if let base = b.baseAddress { t.getBytes(base + skip, bytesPerRow: row, from: MTLRegionMake2D(x0, y0, x1 - x0, y1 - y0), mipmapLevel: 0) } }
        let m = (n / 2) * row + (n / 2) * 4
        return (out, RGBA(Double(out[m + 2]) / 255, Double(out[m + 1]) / 255, Double(out[m]) / 255, 1))
    }

    func draw(_ ink: inout StageInk, _ s: StageScene) {
        guard let p = view.pointer, let l = look(p, s) else { return }
        let r = 52.0, cell = 2 * r / Double(Loupe.side)
        ink.raise()
        ink.lens(l.pixels, side: Loupe.side, at: p, radius: r)
        ink.raise()
        ink.dot(p, 2 * r + 8, StageInk.none, edge: StageInk.color(NSColor(srgbRed: CGFloat(l.color.r), green: CGFloat(l.color.g), blue: CGFloat(l.color.b), alpha: 1)), border: 5)
        ink.dot(p, 2 * r + 10, StageInk.none, edge: StageInk.white, border: 1)
        // The pixel that counts, framed so it shows on white as well.
        ink.handle(p, cell + 3, cell + 3, fill: StageInk.none, edge: StageInk.color(.black, 0.7), border: 1)
        ink.handle(p, cell + 1, cell + 1, fill: StageInk.none, edge: StageInk.white, border: 1)
        ink.word(l.color.hex.uppercased(), .value, at: p + ViewPoint(0, r + 12), hang: (0.5, 0))
    }

    func grip(at p: ViewPoint, _ flags: NSEvent.ModifierFlags, _ s: StageScene) -> StageGrip? {
        StageGrip(id: "loupe", cursor: look(p, s) == nil ? .arrow : StageCursor.none, follows: true, click: { [weak self] q in
            guard let self else { return }
            // A click beside the picture gives up.
            self.model.viewer.endPick(self.look(q.point, s)?.color)
        })
    }
}
