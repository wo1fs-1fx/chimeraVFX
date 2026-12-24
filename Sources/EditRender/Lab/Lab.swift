import CoreGraphics
import CoreText
import EditCore
import Foundation
import ImageIO

/// The `fxlab` tool: checks effects, draws them side by side and measures them.
public enum Lab {
    static let help = """
    fxlab check [effects]                 compiles shaders and looks for mistakes
    fxlab sheet [effects] --out a.png     every effect in one picture
        --presets       also every preset        --width 480     width of each picture
        --columns 4     pictures side by side    --time 1.5      moment shown (seconds)
        --image p.jpg   on a picture of yours    --bare          without the original
        --poster        as the library shows them (their own moment and settings)
    fxlab view <effect> --out a.png       one effect, large
        --width 1920  --height 1080  --time 1  --progress 0.5  --preset name  --set id=value (as often as needed)  --image p.jpg
        --crop x,y,w,h  only this part, in percent, enlarged
        --small         on a clip smaller than the frame: does light around it end softly?
        --on picture    what it is shown on: picture, moments, walking, cutout, edge, dark (a cutout in the dark), title, greenScreen, close, face, noisy or flickering, whatever the effect asks for
    fxlab strip <effect> --out a.png      one effect at several moments (a transition: from 0 to 1)
        --steps 8  --from 0  --to 2
    fxlab time [effects]                  milliseconds on the GPU at 1920×1080 and 3840×2160 (--preset, --set, --small and --on work here too)
    fxlab audit [effects]                 every setting at both ends, every preset, two sizes: lists what does nothing, breaks, depends on the size or is slow
        --all           also the effects nothing stands out about
    fxlab find <words>                    what people and agents get who search for that ("old camcorder")
    fxlab list                            ids, names and settings

    [effects] is ids, categories (color, retro…) or "all", separated by spaces.
    """

    public static func main(_ args: [String]) -> Int32 {
        do { return try run(args) } catch { print("error: \(error)"); return 1 }
    }

    private struct Options {
        var words: [String] = [], flags: [String: [String]] = [:]
        init(_ a: [String]) {
            var i = 0
            while i < a.count {
                if a[i].hasPrefix("--") {
                    let k = String(a[i].dropFirst(2))
                    if ["presets", "bare", "small", "poster", "all"].contains(k) { flags[k] = ["1"] } else if i + 1 < a.count { flags[k, default: []].append(a[i + 1]); i += 1 }
                } else { words.append(a[i]) }
                i += 1
            }
        }
        subscript(_ k: String) -> String? { flags[k]?.last }
        func number(_ k: String, _ d: Double) -> Double { flags[k]?.last.flatMap(Double.init) ?? d }
    }

    private static func effects(_ words: [String]) throws -> [EffectDef] {
        let all = EffectRegistry.shared.all
        if words.isEmpty || words == ["all"] { return all }
        return try words.flatMap { w -> [EffectDef] in
            if let c = EffectCategory(rawValue: w) { return all.filter { $0.category == c } }
            guard let d = EffectRegistry.shared.find(w) else { throw CommandError("no effect “\(w)”") }
            return [d]
        }
    }

    private static func run(_ args: [String]) throws -> Int32 {
        guard let verb = args.first else { print(help); return 0 }
        let o = Options(Array(args.dropFirst()))
        // (Somebody is looked for in a picture of yours only: the sample scene knows who is in it.)
        let picture = try o["image"].map(load), preview = EffectPreview(engine: RenderEngine(subjects: picture == nil ? nil : SubjectFinder()), picture: picture)
        let t = o.number("time", 1.5)
        Fonts.register(Places.resources)
        preview.small = o["small"] != nil
        if let s = o["on"] {
            let stages: [String: EffectDef.Stage] = ["picture": .picture, "moments": .moments, "walking": .walking, "cutout": .cutout, "edge": .edge, "dark": .dark, "title": .title, "greenScreen": .greenScreen, "close": .close, "face": .face, "noisy": .noisy, "flickering": .flickering, "shaky": .shaky]
            guard let on = stages[s] else { throw CommandError("--on is picture, moments, walking, cutout, edge, dark, title, greenScreen, close, face, noisy, flickering or shaky") }
            preview.stage = on
        }
        switch verb {
        case "list":
            for d in EffectRegistry.shared.all { print("\(d.id)  “\(d.name)”  [\(d.category.rawValue)]  \(d.params.map { "\($0.id)=\($0.describe($0.def))" }.joined(separator: " "))") }
            return 0
        case "find":
            let found = EffectRegistry.shared.search(o.words.joined(separator: " "))
            for d in found.prefix(10) { print("\(d.id)  “\(d.name)”  [\(d.category.rawValue)]  \(d.about)") }
            if found.isEmpty { print("nothing") } else if found.count > 10 { print("… and \(found.count - 10) more") }
            return 0
        case "check":
            var bad = 0
            for d in try effects(o.words) { for p in problems(d) { print("\(d.id): \(p)"); bad += 1 } }
            let n = try effects(o.words).count
            print(bad == 0 ? "\(n) effect\(n == 1 ? " is" : "s are") fine." : "\(bad) problem\(bad == 1 ? "" : "s").")
            return bad == 0 ? 0 : 1
        case "time":
            for d in try effects(o.words) where d.kind != .audio {
                var line = d.id.padding(toLength: 28, withPad: " ", startingAt: 0)
                let v = try settings(d, o)
                for (w, h) in [(1920, 1080), (3840, 2160)] {
                    let target = RenderEngine.target(GPU.shared.device, w, h)
                    var best = Double.infinity
                    preview.measures = true
                    for i in 0..<4 { try preview.draw(d, values: v, into: target, at: t + Double(i) / 30, progress: 0.5); best = min(best, preview.cost) }
                    line += String(format: "%4dp %7.2f ms   ", h, best)
                }
                print(line)
            }
            return 0
        case "audit":
            let audit = Audit(preview: preview)
            for d in try effects(o.words) where d.kind != .audio && !d.custom {
                do {
                    let r = try audit.run(d)
                    if r.notes.isEmpty, o["all"] == nil { continue }
                    print(d.id.padding(toLength: 22, withPad: " ", startingAt: 0) + String(format: "%5.1f %%  %4.1f ms", r.strength, r.cost) + (r.notes.isEmpty ? "" : "\n    " + r.notes.joined(separator: "\n    ")))
                } catch { print("\(d.id): \(error)") }
            }
            return 0
        case "view":
            guard let d = try effects(o.words).first, let out = o["out"] else { print(help); return 1 }
            let w = Int(o.number("width", 1920)), h = Int(o.number("height", Double(w * 9 / 16)))
            let i = try preview.image(d, values: try settings(d, o), width: w, height: h, at: t, progress: o["progress"].flatMap(Double.init))
            try save(try crop(i, o["crop"]), out)
            print(out)
            return 0
        case "strip":
            guard let d = try effects(o.words).first, let out = o["out"] else { print(help); return 1 }
            let n = max(2, Int(o.number("steps", 8))), w = Int(o.number("width", 480)), a = o.number("from", 0), b = o.number("to", d.kind == .transition ? 1 : 2)
            let v = try settings(d, o), h = Int(o.number("height", Double(w * 9 / 16)))
            let cells = try (0..<n).map { i -> (String, CGImage) in
                let x = a + (b - a) * Double(i) / Double(n - 1)
                return (d.kind == .transition ? "\(Int((x * 100).rounded())) %" : "\(x.short) s", try preview.image(d, values: v, width: w, height: h, at: d.kind == .transition ? t + x : x, progress: d.kind == .transition ? x : nil))
            }
            try save(try sheet(cells, columns: Int(o.number("columns", 4))), out)
            print(out)
            return 0
        case "sheet":
            guard let out = o["out"] else { print(help); return 1 }
            let w = Int(o.number("width", 480)), h = Int(o.number("height", Double(w * 9 / 16)))
            var cells: [(String, CGImage)] = []
            if o["bare"] == nil {
                let target = RenderEngine.target(GPU.shared.device, w, h)
                try preview.draw(nil, into: target, at: t)
                if let i = RenderEngine.image(target) { cells.append(("(original)", i)) }
            }
            for d in try effects(o.words) where d.kind != .audio {
                do {
                    cells.append((d.id, o["poster"] != nil ? try preview.poster(d, width: w, height: h) : try preview.image(d, width: w, height: h, at: t, progress: 0.5)))
                    if o["presets"] != nil { for p in d.presets { cells.append(("\(d.id): \(p.name)", try preview.image(d, values: p.values, width: w, height: h, at: t, progress: 0.5))) } }
                } catch { print("\(d.id): \(error)") }
            }
            try save(try sheet(cells, columns: Int(o.number("columns", 4))), out)
            print("\(out)  \(cells.count) pictures")
            return 0
        default:
            print(help)
            return 1
        }
    }

    private static func settings(_ d: EffectDef, _ o: Options) throws -> [String: Value] {
        var v: [String: Value] = [:]
        if let p = o["preset"] {
            guard let q = d.presets.first(where: { Easing.key($0.name) == Easing.key(p) }) else { throw CommandError("no preset “\(p)”: \(d.presets.map(\.name).joined(separator: ", "))") }
            v = q.values
        }
        for s in o.flags["set"] ?? [] {
            let kv = s.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            guard kv.count == 2, let spec = d.param(kv[0]) else { throw CommandError("no setting “\(kv.first ?? s)”: \(d.params.map(\.id).joined(separator: ", "))") }
            guard let x = spec.coerce(.text(kv[1])) else { throw CommandError("\(kv[0]) can't be “\(kv[1])”") }
            v[kv[0]] = x
        }
        return v
    }

    /// Mistakes that are easy to make when writing an effect.
    public static func problems(_ d: EffectDef) -> [String] {
        var out: [String] = []
        if !d.custom, d.kind != .audio, !d.onlyHolds, let e = GPU.shared.check(d) { out.append(e) }
        if d.name.isEmpty || d.about.count < 20 || !d.about.hasSuffix(".") { out.append("“about” should be a full sentence that says what it does") }
        if d.id.contains(where: { !$0.isLetter && !$0.isNumber }) || d.id.first?.isLowercase != true { out.append("the id should be camelCase letters and digits") }
        if Set(d.params.map(\.id)).count != d.params.count { out.append("two settings share an id") }
        if d.params.contains(where: { $0.id == "mix" }) { out.append("“mix” is added by the engine; name the setting something else") }
        for p in d.params {
            if p.coerce(p.def) != p.def { out.append("the default of \(p.id) is outside its own range or options") }
            if let c = p.condition, d.param(c.param) == nil { out.append("\(p.id) depends on “\(c.param)”, which doesn't exist") }
            if p.kind == .choice, p.options.count < 2 { out.append("\(p.id) needs at least two options") }
        }
        for (k, v) in d.showcase where d.param(k)?.coerce(v) != v { out.append("the showcase sets \(k) to something it can't be") }
        for p in d.presets { for (k, v) in p.values {
            guard let s = d.param(k) else { out.append("preset \(p.name) sets “\(k)”, which doesn't exist"); continue }
            if s.coerce(v) != v { out.append("preset \(p.name): \(k) can't be \(v.text)") }
        } }
        if Set(d.presets.map(\.id)).count != d.presets.count { out.append("two presets share a name") }
        guard !d.custom, d.kind != .audio, !d.onlyHolds else { return out }
        // Settings nothing reads.
        let read = d.shader
        for p in d.params where ![.text, .font, .lut, .media, .look, .outline].contains(p.kind) {
            let name = "p." + EffectProgram.member(p.id)
            let used = read.ranges(of: name).contains { r in r.upperBound == read.endIndex || !(read[r.upperBound].isLetter || read[r.upperBound].isNumber || read[r.upperBound] == "_") }
            if !used && !usedByPasses(d, p) { out.append("nothing uses the setting “\(p.id)”") }
        }
        let clock = ["fx.time", "fx.frame", "fx.progress", "fx.beat", "fx.loud"].filter { read.contains($0) }
        if !clock.isEmpty, !d.animated, d.kind != .transition {
            var free = false
            if case .none = d.memory {} else { free = true }
            if !free { out.append("the shader reads \(clock.joined(separator: ", ")), so it needs animated: true") }
        }
        return out
    }

    /// True when a setting changes a step's radius or repeats, the margin, or what assets show.
    private static func usedByPasses(_ d: EffectDef, _ p: ParamSpec) -> Bool {
        let a = d.values()
        var tries: [Value] = []
        switch p.kind {
        case .number, .angle: tries = [.number(p.range?.lowerBound ?? 0), .number(p.range?.upperBound ?? 1)]
        case .toggle: tries = [.bool(true), .bool(false)]
        case .choice: tries = p.options.map { .text($0.id) }
        case .color: tries = [.color(RGBA(0.1, 0.2, 0.3)), .color(.white)]
        case .point: tries = [.point(Vec2(1, 2)), .point(Vec2(70, 80))]
        default: return false
        }
        for x in tries {
            var b = a
            b.values[p.id] = x
            for s in d.passes {
                if s.times(a) != s.times(b) { return true }
                if case .blur(let r, _) = s.work, r(a) != r(b) { return true }
            }
            if let m = d.margin, m(a) != m(b) { return true }
            for s in d.assets {
                var s = s
                while case .when(let needed, let inner) = s { if needed(a) != needed(b) { return true }; s = inner }
                let now = EffectAsset.Moment(time: 1, duration: 4, progress: 0.25, aspect: 16.0 / 9)
                switch s {
                case .lines(let f): if f(a, 1) != f(b, 1) { return true }
                case .linesAt(let f): if f(a, now) != f(b, now) { return true }
                case .glyphs(let f): if f(a) != f(b) { return true }
                default: break
                }
            }
            switch d.memory {
            case .held(let f): if f(a) != f(b) { return true }
            case .frames(let f): if f(a, 30, 1.234) != f(b, 30, 1.234) { return true }
            case .feedback(let f): if f(a) != f(b) { return true }
            default: break
            }
        }
        return false
    }

    // MARK: Pictures

    static func load(_ path: String) throws -> CGImage {
        guard let s = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let i = CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 3840, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary)
        else { throw CommandError("can't read \(path)") }
        return i
    }

    static func save(_ i: CGImage, _ path: String) throws { try RenderEngine.write(i, to: URL(fileURLWithPath: path)) }

    private static func crop(_ i: CGImage, _ s: String?) throws -> CGImage {
        guard let v = s?.split(separator: ",").compactMap({ Double($0) }), v.count == 4 else { return i }
        let r = CGRect(x: v[0] / 100 * Double(i.width), y: v[1] / 100 * Double(i.height), width: v[2] / 100 * Double(i.width), height: v[3] / 100 * Double(i.height)).integral
        guard let c = i.cropping(to: r) else { return i }
        let k = max(1, (1400 / r.width).rounded(.down))
        guard let g = CGContext(data: nil, width: Int(r.width * k), height: Int(r.height * k), bitsPerComponent: 8, bytesPerRow: 0, space: RenderEngine.colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return c }
        g.interpolationQuality = .none
        g.draw(c, in: CGRect(x: 0, y: 0, width: r.width * k, height: r.height * k))
        return g.makeImage() ?? c
    }

    /// Pictures with their names, in rows.
    public static func sheet(_ cells: [(String, CGImage)], columns: Int) throws -> CGImage {
        guard let first = cells.first?.1 else { throw CommandError("nothing to draw") }
        let n = max(1, min(columns, cells.count)), gap = 8, label = 22
        let w = first.width, h = first.height, rows = (cells.count + n - 1) / n
        guard let c = Drawing.canvas(n * (w + gap) + gap, rows * (h + label + gap) + gap) else { throw CommandError("the sheet is too large") }
        c.setFillColor(Drawing.color(RGBA(hex: 0x1B1E21)))
        c.fill(CGRect(x: 0, y: 0, width: c.width, height: c.height))
        let font = CTFontCreateWithName("Menlo" as CFString, 13, nil)
        for (i, cell) in cells.enumerated() {
            let x = gap + (i % n) * (w + gap), y = gap + (i / n) * (h + label + gap)
            c.saveGState()
            c.translateBy(x: CGFloat(x), y: CGFloat(y + h)); c.scaleBy(x: 1, y: -1)
            c.draw(cell.1, in: CGRect(x: 0, y: 0, width: w, height: h))
            c.restoreGState()
            c.textPosition = CGPoint(x: x + 2, y: y + h + 16)
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: cell.0, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font, NSAttributedString.Key(kCTForegroundColorAttributeName as String): Drawing.color(RGBA(hex: 0xDADDE0))])), c)
        }
        guard let i = c.makeImage() else { throw CommandError("the sheet could not be drawn") }
        return i
    }
}
