import Accelerate
import CoreVideo
import EditCore
import Foundation

/// One small frame of a video: enough to tell a cut from movement.
struct Glimpse {
    static let width = 160, height = 96
    static let across = 40, down = 24

    let time: Double
    /// Shares of the picture by color: 8 steps of brightness by 4 × 4 tints. A color between two steps counts for both, so that a little
    /// more light doesn't move it all at once.
    private(set) var colors = [Float](repeating: 0, count: 8 * 4 * 4)
    /// Brightness of 40 × 24 fields, 0…1.
    private(set) var light = [Float](repeating: 0, count: across * down)
    /// The same without the overall level and contrast: only what is where.
    private(set) var shape = [Float](repeating: 0, count: across * down)
    private(set) var mean: Float = 0, contrast: Float = 0

    /// For each value from 0 to 255: the lower of its two steps, and how much of it belongs to the upper one.
    private static func steps(_ count: Int, _ from: Float, _ to: Float) -> [(Int, Float)] {
        (0..<256).map { v in
            let x = min(Float(count - 1), max(0, (Float(v) - from) / (to - from) * Float(count) - 0.5)), i = min(count - 2, Int(x))
            return (i, x - Float(i))
        }
    }
    private static let bright = steps(8, 16, 235), tint = steps(4, 128 - 48, 128 + 48)

    init?(_ b: CVPixelBuffer, _ time: Double) {
        self.time = time
        CVPixelBufferLockBaseAddress(b, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        guard CVPixelBufferGetPlaneCount(b) == 2, CVPixelBufferGetWidth(b) == Glimpse.width, CVPixelBufferGetHeight(b) == Glimpse.height,
              let y = CVPixelBufferGetBaseAddressOfPlane(b, 0)?.assumingMemoryBound(to: UInt8.self), let c = CVPixelBufferGetBaseAddressOfPlane(b, 1)?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let yRow = CVPixelBufferGetBytesPerRowOfPlane(b, 0), cRow = CVPixelBufferGetBytesPerRowOfPlane(b, 1)

        colors.withUnsafeMutableBufferPointer { h in Glimpse.bright.withUnsafeBufferPointer { bright in Glimpse.tint.withUnsafeBufferPointer { tint in
            for j in stride(from: 0, to: Glimpse.height / 2, by: 2) {
                for i in 0..<Glimpse.width / 2 {
                    let l = bright[Int(y[j * 2 * yRow + i * 2])], u = tint[Int(c[j * cRow + i * 2])], v = tint[Int(c[j * cRow + i * 2 + 1])]
                    let at = l.0 * 16 + u.0 * 4 + v.0
                    let l1 = l.1, l0 = 1 - l1, u1 = u.1, u0 = 1 - u1, v1 = v.1, v0 = 1 - v1
                    h[at] += l0 * u0 * v0; h[at + 1] += l0 * u0 * v1; h[at + 4] += l0 * u1 * v0; h[at + 5] += l0 * u1 * v1
                    h[at + 16] += l1 * u0 * v0; h[at + 17] += l1 * u0 * v1; h[at + 20] += l1 * u1 * v0; h[at + 21] += l1 * u1 * v1
                }
            }
        } } }
        var share = 1 / Float(Glimpse.width / 2 * Glimpse.height / 4)
        vDSP_vsmul(colors, 1, &share, &colors, 1, vDSP_Length(colors.count))

        // Fields of 4 × 4 points: rows first, then columns.
        var line = [Float](repeating: 0, count: Glimpse.width), sum = line
        light.withUnsafeMutableBufferPointer { out in
            for j in 0..<Glimpse.down {
                vDSP_vclr(&sum, 1, vDSP_Length(Glimpse.width))
                for k in 0..<4 {
                    vDSP_vfltu8(y + (j * 4 + k) * yRow, 1, &line, 1, vDSP_Length(Glimpse.width))
                    vDSP_vadd(sum, 1, line, 1, &sum, 1, vDSP_Length(Glimpse.width))
                }
                for i in 0..<Glimpse.across { out[j * Glimpse.across + i] = ((sum[i * 4] + sum[i * 4 + 1] + sum[i * 4 + 2] + sum[i * 4 + 3]) / 16 - 16) / 219 }
            }
        }
        vDSP_normalize(light, 1, nil, 1, &mean, &contrast, vDSP_Length(light.count))
        var less = -mean, scale = 1 / (contrast + 0.02)
        vDSP_vsadd(light, 1, &less, &shape, 1, vDSP_Length(light.count))
        vDSP_vsmul(shape, 1, &scale, &shape, 1, vDSP_Length(light.count))
    }
}

/// Measures how different two glimpses are.
final class GlimpseComparer {
    private let across = Glimpse.across, down = Glimpse.down, reach = 4, row = Glimpse.across + 8
    private var padded: [Float], here: [Float], away: [Float], some: [Float], blocks: [Float], best: [Float], toBlocks: [Float], fromRows: [Float]

    init() {
        padded = [Float](repeating: 0, count: (Glimpse.across + 8) * (Glimpse.down + 8) + 16)
        here = [Float](repeating: 0, count: (Glimpse.across + 8) * Glimpse.down); away = here
        some = [Float](repeating: 0, count: Glimpse.down * 10); blocks = [Float](repeating: 0, count: 60); best = blocks
        // Matrices that add up 4 × 4 fields.
        toBlocks = [Float](repeating: 0, count: (Glimpse.across + 8) * 10); fromRows = [Float](repeating: 0, count: 6 * Glimpse.down)
        for x in 0..<Glimpse.across { toBlocks[x * 10 + x / 4] = 1 }
        for y in 0..<Glimpse.down { fromRows[y / 4 * Glimpse.down + y] = 1 }
    }

    /// 0…1: how much of the picture has other colors.
    func colors(_ a: Glimpse, _ b: Glimpse) -> Float {
        var d: Float = 0, diff = a.colors
        vDSP_vsub(b.colors, 1, a.colors, 1, &diff, 1, vDSP_Length(diff.count))
        vDSP_svemg(diff, 1, &d, vDSP_Length(diff.count))
        return d / 2
    }

    /// Colors and shapes together, 0…1.
    func all(_ a: Glimpse, _ b: Glimpse) -> Float {
        let d = 1 - (1 - shapes(a, b)) * (1 - colors(a, b))
        // Out of black, or into it, a picture that can hardly be seen yet is no other picture.
        return min(a.contrast, b.contrast) < 0.008 ? d * min(1, difference(a, b) / 0.06) : d
    }

    /// The mean difference in light.
    func difference(_ a: Glimpse, _ b: Glimpse) -> Float {
        var d = a.light, sum: Float = 0
        vDSP_vsub(b.light, 1, a.light, 1, &d, 1, vDSP_Length(d.count))
        vDSP_svemg(d, 1, &sum, vDSP_Length(d.count))
        return sum / Float(d.count)
    }

    /// The share of the picture that isn't as it was: little when only a title or a window appears.
    func area(_ a: Glimpse, _ b: Glimpse) -> Float {
        let least = 0.01 + 0.15 * (a.contrast + b.contrast) / 2
        return Float(zip(a.light, b.light).filter { abs($0 - $1) > least }.count) / Float(a.light.count)
    }

    /// How well a picture is explained as a mixture of two others: how much of the first is in it, and what remains unexplained (0…1).
    /// Nil when the two are too much alike to tell.
    func mixture(_ g: Glimpse, _ a: Glimpse, _ b: Glimpse) -> (part: Float, rest: Float)? {
        let n = vDSP_Length(g.light.count)
        var ab = g.light, gb = g.light, up: Float = 0, down: Float = 0
        vDSP_vsub(b.light, 1, a.light, 1, &ab, 1, n)
        vDSP_vsub(b.light, 1, g.light, 1, &gb, 1, n)
        vDSP_dotpr(ab, 1, gb, 1, &up, n)
        vDSP_svesq(ab, 1, &down, n)
        guard down / Float(g.light.count) > 0.002 else { return nil }
        var part = -up / down, rest: Float = 0
        vDSP_vsma(ab, 1, &part, gb, 1, &gb, 1, n)
        vDSP_svesq(gb, 1, &rest, n)
        return (-part, sqrtf(rest / down))
    }

    /// 0…1: how much of the picture is found nowhere near in the other one. Things that only moved, up to a tenth of the picture, are found.
    func shapes(_ a: Glimpse, _ b: Glimpse) -> Float {
        for y in 0..<down + 8 { for x in stride(from: 0, to: row, by: 1) { padded[y * row + x] = b.shape[min(down - 1, max(0, y - 4)) * across + min(across - 1, max(0, x - 4))] } }
        for y in 0..<down { for x in 0..<across { here[y * row + x] = a.shape[y * across + x] } }
        var far: Float = 1e9
        vDSP_vfill(&far, &best, 1, vDSP_Length(best.count))
        padded.withUnsafeBufferPointer { p in
            guard let p = p.baseAddress else { return }
            for dy in 0...reach * 2 { for dx in 0...reach * 2 {
                vDSP_vsub(p + dy * row + dx, 1, here, 1, &away, 1, vDSP_Length(here.count))
                vDSP_vabs(away, 1, &away, 1, vDSP_Length(here.count))
                vDSP_mmul(away, 1, toBlocks, 1, &some, 1, vDSP_Length(down), 10, vDSP_Length(row))
                vDSP_mmul(fromRows, 1, some, 1, &blocks, 1, 6, 10, vDSP_Length(down))
                vDSP_vmin(blocks, 1, best, 1, &best, 1, vDSP_Length(best.count))
            } }
        }
        // Against how much there is in each block to be found. Even areas, like sky, are found everywhere and say nothing.
        var left: Float = 0, all: Float = 0
        for j in 0..<6 { for i in 0..<10 {
            var sum: Float = 0
            for y in 0..<4 { for x in 0..<4 { sum += here[(j * 4 + y) * row + i * 4 + x] } }
            let mean = sum / 16
            var own: Float = 0
            for y in 0..<4 { for x in 0..<4 { own += abs(here[(j * 4 + y) * row + i * 4 + x] - mean) } }
            left += best[j * 10 + i]; all += own + 1.6
        } }
        // The same picture with other light, as in a fade, is the same picture.
        var same: Float = 0, sa: Float = 0, sb: Float = 0
        let n = vDSP_Length(a.shape.count)
        vDSP_dotpr(a.shape, 1, b.shape, 1, &same, n); vDSP_svesq(a.shape, 1, &sa, n); vDSP_svesq(b.shape, 1, &sb, n)
        let alike = sa > 0 && sb > 0 ? same / sqrtf(sa * sb) : 0
        return min(1, left / all, max(0, 1 - alike) * 2)
    }
}

extension Analysis {
    /// Where a video goes over to another shot, as seconds into the file: the time of the first frame of each new shot, the middle of a
    /// dissolve or a fade through black. Flashes, fast movement and things passing in front don't count. `sensitivity` 0…1: more finds
    /// weaker changes too, like jumps within a scene.
    public static func scenes(_ item: MediaItem, project: ID, sensitivity: Double = 0.5) throws -> [Double] {
        let least = 0.7 - 0.6 * sensitivity.clamped(0, 1)
        return try changes(item, project: project).filter { $0.strength > least }.map(\.time)
    }

    /// Every place where the picture may change to another shot, with how clear it is, from 0.1 to 1.
    static func changes(_ item: MediaItem, project: ID) throws -> [CutFinder.Change] {
        let finder = CutFinder()
        try MediaReading.pictures(item, project: project, width: Glimpse.width, height: Glimpse.height) { b, t in
            if let g = Glimpse(b, t) { finder.add(g) }
            return true
        }
        return finder.finish()
    }
}

/// Finds the cuts in a row of glimpses. Keeps only the last two seconds of them, so a film can be as long as it likes.
final class CutFinder {
    struct Change { let time: Double, strength: Double }

    /// What is known of each frame: how different it is from the one before, its light, and after how many frames the picture before it is back.
    private struct Frame { var time: Double, change: Float, mean: Float, contrast: Float, back = 0 }
    private var frames: [Frame] = [], recent: [Glimpse] = [], first = 0, next = 0
    private var slow: [(from: Int, to: Int, at: Int, strength: Float)] = []
    /// The last glimpse with something to see before it got dark, and since when it is dark.
    private var lit: Glimpse?, dark: Int?
    private let compare = GlimpseComparer()

    func add(_ g: Glimpse) {
        // A frame that comes twice, or out of order, says nothing.
        if let l = frames.last, g.time <= l.time { return }
        frames.append(Frame(time: g.time, change: recent.last.map { compare.all($0, g) } ?? 0, mean: g.mean, contrast: g.contrast))
        recent.append(g)
        fades(g)
        while next < frames.count, frames[next].time + 1 <= g.time { look(at: next); next += 1 }
        while first < next, frames[first].time < frames[min(next, frames.count - 1)].time - 1.1 { recent.removeFirst(); first += 1 }
    }

    /// Different pictures on both sides of a black or white stretch that comes and goes slowly.
    private func fades(_ g: Glimpse) {
        let n = frames.count - 1
        if g.contrast < 0.015, g.mean < 0.04 || g.mean > 0.9 {
            if dark == nil { dark = n }
        } else if g.contrast > 0.04 {
            if let d = dark, let l = lit {
                let s = compare.shapes(l, g)
                if s > 0.6 { slow.append((d - 1, n, (d + n) / 2, s)) }
                dark = nil
            }
            lit = g
        }
    }

    private func glimpse(_ i: Int) -> Glimpse? { i >= first && i - first < recent.count ? recent[i - first] : nil }

    /// Everything that needs the pictures around a frame, once they are all there.
    private func look(at i: Int) {
        guard let g = glimpse(i) else { return }
        // Is the picture from before back within a quarter of a second?
        if frames[i].change > 0.15, let before = glimpse(i - 1) {
            var k = i + 1
            while let after = glimpse(k), after.time < g.time + 0.27 {
                if compare.all(before, after) < frames[i].change * 0.5 { frames[i].back = k - i; break }
                k += 1
            }
        }
        // In the middle of a dissolve the picture is a mixture of the ones before and after.
        for reach in [0.2, 0.4, 0.8] {
            var a = i, b = i
            while let x = glimpse(a - 1), g.time - x.time < reach + 0.001 { a -= 1 }
            while let x = glimpse(b + 1), x.time - g.time < reach + 0.001 { b += 1 }
            guard b - i > 2, i - a > 2, let old = glimpse(a), let new = glimpse(b), g.time - old.time > reach * 0.9, new.time - g.time > reach * 0.9 else { continue }
            guard let m = compare.mixture(g, old, new), m.rest < 0.3, abs(m.part - 0.5) < 0.12 else { continue }
            // Out of black it is a fade, and with the same shapes only the light changes.
            guard min(old.contrast, new.contrast) > 0.02 else { continue }
            let different = compare.shapes(old, new)
            if different > 0.7, compare.area(old, new) > 0.6 { slow.append((a, b, i, different * (1 - m.rest))) }
        }
    }

    func finish() -> [Change] {
        while next < frames.count { look(at: next); next += 1 }
        let n = frames.count
        guard n > 2 else { return [] }
        func change(_ i: Int) -> Float { i > 0 && i < n ? frames[i].change : 0 }

        // A flash: brighter or darker for a moment, then the same picture again. It is no cut, and doesn't hide the cuts next to it.
        var i = 1
        while i < n {
            let k = frames[i].back, light = (i..<i + max(1, k)).map { frames[$0].mean - frames[i - 1].mean }
            if k > 0, light.allSatisfy({ $0 > 0.08 }) || light.allSatisfy({ $0 < -0.08 }) {
                for j in i...i + k { frames[j].change = 0 }
                i += k
            } else { i += 1 }
        }

        // A film that begins in the dark hasn't had a shot yet.
        let begins = frames.firstIndex { $0.contrast > 0.006 } ?? n
        // A cut stands out from what goes on around it. In fast movement everything changes all the time.
        var cuts: [(at: Int, strength: Float)] = [], a = 0, b = 0
        for i in 1..<n where frames[i].change > 0.1 {
            while frames[a].time < frames[i].time - 0.5 { a += 1 }
            while b + 1 < n, frames[b + 1].time < frames[i].time + 0.5 { b += 1 }
            let around = (a...b).filter { abs($0 - i) > 1 }.map(change).sorted(), usual = around.isEmpty ? 0 : around[min(around.count - 1, around.count * 7 / 10)]
            let beside = min(max(change(i - 1), change(i - 2)), max(change(i + 1), change(i + 2)))
            let s = frames[i].change - max(usual, beside)
            if s > 0.1, i > begins { cuts.append((i, s)) }
        }

        var kept: [(at: Int, strength: Float)] = []
        for c in cuts {
            if let l = kept.last {
                let gap = frames[c.at].time - frames[l.at].time, empty = (l.at..<c.at).allSatisfy { frames[$0].contrast < 0.04 }
                // White or black frames between two shots: the new one begins after them. A cut that is spread over two frames is one.
                if gap < 0.27 && empty { kept[kept.count - 1] = (c.at, max(c.strength, l.strength)); continue }
                if gap < 0.12 { if c.strength >= l.strength { kept[kept.count - 1] = c }; continue }
            }
            kept.append(c)
        }

        // A dissolve shows at many frames, evenly around its middle.
        var group: [(from: Int, to: Int, at: Int, strength: Float)] = []
        func close() {
            guard let l = group.map({ frames[$0.from].time }).min(), let r = group.map({ frames[$0.to].time }).max(), let s = group.map(\.strength).max() else { return }
            let middle = group.map { frames[$0.at].time }.reduce(0, +) / Double(group.count)
            func inside(_ i: Int) -> Bool { frames[i].time >= l && frames[i].time <= r }
            if !cuts.contains(where: { $0.strength > s * 0.4 && inside($0.at) }) {
                kept.removeAll { inside($0.at) }
                kept.append((group.min { abs(frames[$0.at].time - middle) < abs(frames[$1.at].time - middle) }?.at ?? 0, s))
            }
            group = []
        }
        for s in slow.sorted(by: { $0.at < $1.at }) {
            if let l = group.last, frames[s.at].time - frames[l.at].time > 0.35 { close() }
            group.append(s)
        }
        close()
        return kept.sorted { $0.at < $1.at }.map { Change(time: frames[$0.at].time, strength: Double($0.strength)) }
    }
}
