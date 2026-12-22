import AppKit
import ImageIO
import QuartzCore

/// How long drawing takes, by name: the test driver writes it into its state files ("draws"). Costs nothing in a release.
@MainActor
enum Meter {
    #if DEBUG
    private static var seen: [String: (count: Int, sum: Double, worst: Double)] = [:]
    static func measure<T>(_ name: String, _ work: () -> T) -> T {
        let from = CACurrentMediaTime(), r = work(), d = (CACurrentMediaTime() - from) * 1000, s = seen[name] ?? (0, 0, 0)
        seen[name] = (s.count + 1, s.sum + d, max(s.worst, d))
        return r
    }
    /// Times drawn, average and worst in milliseconds since the last call.
    static func take() -> [String: (count: Int, average: Double, worst: Double)] { defer { seen = [:] }; return seen.mapValues { ($0.count, $0.sum / Double(max(1, $0.count)), $0.worst) } }

    /// Looks for seams when CHIMERAVFX_SEAMS names a folder: a copy of a view gets the same drawings of parts as the view itself, and is
    /// compared with everything drawn anew each time. What looks different should have been drawn again and wasn't: that is printed, and
    /// both pictures go into the folder. (Pictures of a filmstrip may differ: they come in between.)
    static func look(for v: NSView, _ part: CGRect, _ draw: (CGContext, CGRect) -> Void) {
        guard let folder = seams else { return }
        let w = Int(v.bounds.width * 2), h = Int(v.bounds.height * 2)
        guard let new = canvas(w, h) else { return }
        draw(new, v.bounds)
        defer { copy = new }
        guard let old = copy, old.width == w, old.height == h, part != v.bounds else { return }
        old.saveGState()
        old.clip(to: part)
        draw(old, part)
        old.restoreGState()
        guard let s = seam(old, new) else { return }
        found += 1
        print("seam \(found): \(s); drawn was \(part.integral)")
        for (c, n) in [(old, "shown"), (new, "right")] {
            let u = URL(fileURLWithPath: "\(folder)/seam\(ProcessInfo.processInfo.processIdentifier)_\(found)_\(n).png")
            if let i = c.makeImage(), let d = CGImageDestinationCreateWithURL(u as CFURL, "public.png" as CFString, 1, nil) { CGImageDestinationAddImage(d, i, nil); CGImageDestinationFinalize(d) }
        }
    }
    private static let seams = ProcessInfo.processInfo.environment["CHIMERAVFX_SEAMS"]
    private static var copy: CGContext?, found = 0

    private static func canvas(_ w: Int, _ h: Int) -> CGContext? {
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        c?.translateBy(x: 0, y: CGFloat(h))
        c?.scaleBy(x: 2, y: -2)
        return c
    }

    /// Where two pictures differ, and by how much.
    private static func seam(_ a: CGContext, _ b: CGContext) -> String? {
        let w = a.width, size = w * a.height
        guard let p = a.data?.bindMemory(to: UInt32.self, capacity: size), let q = b.data?.bindMemory(to: UInt32.self, capacity: size) else { return nil }
        var count = 0, most = 0, left = Int.max, right = 0, top = Int.max, bottom = 0
        for y in 0..<a.height where memcmp(p + y * w, q + y * w, w * 4) != 0 {
            for x in 0..<w where p[y * w + x] != q[y * w + x] {
                let m = p[y * w + x], n = q[y * w + x]
                for s: UInt32 in [0, 8, 16] { most = max(most, abs(Int((m >> s) & 255) - Int((n >> s) & 255))) }
                count += 1
                left = min(left, x); right = max(right, x); top = min(top, y); bottom = y
            }
        }
        // By one to four of 255: rounding.
        return most < 5 ? nil : "\(count) pixels, x \(left / 2)-\(right / 2), y \(top / 2)-\(bottom / 2), by \(most)"
    }
    #else
    @inline(__always) static func look(for v: NSView, _ part: CGRect, _ draw: (CGContext, CGRect) -> Void) {}
    @inline(__always) static func measure<T>(_ name: String, _ work: () -> T) -> T { work() }
    #endif
}
