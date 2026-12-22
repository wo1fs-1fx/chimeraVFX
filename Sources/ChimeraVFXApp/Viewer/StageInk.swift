import AppKit
import Metal
import QuartzCore
import simd
import VFXRender

/// What lies over the picture, as a list: outlines, handles, guides, words. It takes points of the view and turns them into device
/// pixels: lines that run straight across or down fall exactly on them, and every light line has a thin dark rim, so it reads on
/// bright pictures too.
struct StageInk {
    /// Red, green, blue, alpha.
    typealias Color = SIMD4<Float>
    static func color(_ c: NSColor, _ alpha: Double = 1) -> Color {
        let s = c.usingColorSpace(.sRGB) ?? .white
        return Color(Float(s.redComponent), Float(s.greenComponent), Float(s.blueComponent), Float(s.alphaComponent) * Float(alpha))
    }
    // The clip is purple, masks are rose, points of effects amber.
    static let accent = color(Theme.accent), bright = color(Theme.accentBright), deep = color(Theme.accentDeep), faint = color(Theme.accent, 0.45)
    static let rose = color(Theme.rose), roseDeep = color(Theme.hex(0x9A4C70)), amber = color(Theme.warn), amberDeep = color(Theme.hex(0x7A5A24))
    static let white = color(.white), dark = color(Theme.void), gray = color(Theme.text2), none = Color(0, 0, 0, 0)

    /// Pixels per point.
    let k: Double
    /// The view, in points.
    let size: CGSize

    fileprivate struct Mark { var box, turn, fill, edge, rim, dash: SIMD4<Float> }
    fileprivate struct Corner { var at: SIMD2<Float>; var color: Color }
    fileprivate struct Word { let text: String; let style: Style; let font: NSFont; let size: CGSize; let x: Double, y: Double }
    fileprivate struct Sheet { let pixels: [UInt8]; let side: Int; let center: ViewPoint; let radius: Double }
    fileprivate struct Level { var fills: [Corner] = [], marks: [Mark] = [], sheets: [Sheet] = [], words: [Word] = [] }
    fileprivate var levels = [Level()]

    init(k: Double, size: CGSize) { self.k = k; self.size = size }

    /// Everything after this lies over everything before.
    mutating func raise() { levels.append(Level()) }

    // MARK: Lines

    enum Ends { case flat, square, round }

    /// Puts a coordinate where a line of `w` pixels covers whole pixels.
    private func crisp(_ v: Double, _ w: Double) -> Double { Int(w) % 2 == 0 ? v.rounded() : v.rounded(.down) + 0.5 }

    mutating func line(_ a: ViewPoint, _ b: ViewPoint, _ c: Color, width: Double = 1, rim: Double = 0.55, dash: (on: Double, off: Double)? = nil, phase: Double = 0, ends: Ends = .flat) {
        var p = a * k, q = b * k
        let w = max(1, (width * k).rounded())
        if abs(p.x - q.x) < 0.05 || abs(p.y - q.y) < 0.05 {
            p = ViewPoint(crisp(p.x, w), crisp(p.y, w)); q = ViewPoint(crisp(q.x, w), crisp(q.y, w))
        }
        let d = q - p, l = d.length, u = l > 1e-6 ? d.unit : ViewPoint(1, 0), m = (p + q) * 0.5
        let reach = l / 2 + (ends == .flat ? 0 : w / 2)
        add(m, reach, w / 2, u, round: ends == .round ? w / 2 : 0, border: 0, c, c, rim: rim, dash: dash.map { ($0.on * k, ($0.on + $0.off) * k, phase * k) })
    }

    /// A line through many points.
    mutating func path(_ p: [ViewPoint], closed: Bool = false, _ c: Color, width: Double = 1, rim: Double = 0.55, dash: (on: Double, off: Double)? = nil, ends: Ends = .round) {
        guard p.count > 1 else { return }
        var run = 0.0
        for i in 0..<(closed ? p.count : p.count - 1) {
            let a = p[i], b = p[(i + 1) % p.count]
            line(a, b, c, width: width, rim: rim, dash: dash, phase: run, ends: dash == nil ? ends : .flat)
            run += (b - a).length
        }
    }

    // MARK: Handles

    /// A square, a pill or a round handle: `size` across, turned by `angle` (radians).
    mutating func handle(_ c: ViewPoint, _ width: Double, _ height: Double, round: Double = 0, angle: Double = 0, fill: Color, edge: Color = StageInk.none, border: Double = 0, rim: Double = 0.55) {
        let w = (width * k).rounded(), h = (height * k).rounded()
        var m = c * k
        if angle == 0 { m = ViewPoint(crisp(m.x, w), crisp(m.y, h)) }
        add(m, w / 2, h / 2, ViewPoint(cos(angle), sin(angle)), round: min(round * k, min(w, h) / 2), border: (border * k).rounded(), fill, edge, rim: rim, dash: nil)
    }

    mutating func dot(_ c: ViewPoint, _ across: Double, _ fill: Color, edge: Color = StageInk.none, border: Double = 0, rim: Double = 0.55) {
        let r = across * k / 2
        add(c * k, r, r, ViewPoint(1, 0), round: r, border: border * k, fill, edge, rim: rim, dash: nil)
    }

    private mutating func add(_ m: ViewPoint, _ a: Double, _ b: Double, _ u: ViewPoint, round: Double, border: Double, _ fill: Color, _ edge: Color, rim: Double, dash: (Double, Double, Double)?) {
        // Far outside, or nowhere at all.
        guard m.x.isFinite, m.y.isFinite, a.isFinite, a < 1e5 else { return }
        func over(_ c: Color) -> Color { Color(c.x * c.w, c.y * c.w, c.z * c.w, c.w) }
        levels[levels.count - 1].marks.append(Mark(
            box: SIMD4(Float(m.x), Float(m.y), Float(a), Float(b)), turn: SIMD4(Float(u.x), Float(u.y), Float(round), Float(border)), fill: over(fill), edge: over(edge),
            rim: SIMD4(rim > 0 ? Float(max(1, k * 0.5)) : 0, Float(rim), 0, 0), dash: dash.map { SIMD4(Float($0.0), Float($0.1), Float($0.2), 0) } ?? .zero))
    }

    // MARK: Areas

    /// A filled area with straight sides that bulge nowhere.
    mutating func area(_ p: [ViewPoint], _ c: Color) {
        guard p.count > 2 else { return }
        let q = p.map { SIMD2(Float($0.x * k), Float($0.y * k)) }, over = Color(c.x * c.w, c.y * c.w, c.z * c.w, c.w)
        for i in 1..<(q.count - 1) { for v in [q[0], q[i], q[i + 1]] { levels[levels.count - 1].fills.append(Corner(at: v, color: over)) } }
    }

    /// Enlarged pixels (BGRA, `side` × `side`) in a circle.
    mutating func lens(_ pixels: [UInt8], side: Int, at c: ViewPoint, radius: Double) {
        guard side > 0, pixels.count >= side * side * 4 else { return }
        levels[levels.count - 1].sheets.append(Sheet(pixels: pixels, side: side, center: c, radius: radius))
    }

    // MARK: Words

    enum Style: Int {
        /// Values by the pointer.
        case value
        /// What a guide stuck to; distances.
        case guide
        /// Names of points of effects, of masks.
        case name
        /// What a drop will do.
        case action

        var font: NSFont { self == .value ? Theme.digits(11, .medium) : (self == .guide ? Theme.digits(10, .medium) : Theme.font(self == .action ? 11 : 10.5, 600)) }
        var ink: NSColor { self == .guide ? Theme.accentBright : (self == .action ? Theme.accentInk : (self == .name ? Theme.warn : Theme.text)) }
        var ground: NSColor { self == .action ? Theme.accent : Theme.void.withAlphaComponent(self == .guide ? 0.78 : 0.86) }
        var pad: CGSize { self == .guide || self == .name ? CGSize(width: 4, height: 2) : CGSize(width: 7, height: 4) }
    }

    /// How large a word is with its background, in points.
    static func measure(_ text: String, _ s: Style) -> CGSize {
        let key = "\(s.rawValue)\(text)"
        if let m = measured[key] { return m }
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: s.font]))
        var up: CGFloat = 0, down: CGFloat = 0
        let w = CTLineGetTypographicBounds(line, &up, &down, nil)
        let m = CGSize(width: (CGFloat(w) + 2 * s.pad.width).rounded(.up), height: ((up + down).rounded(.up) + 2 * s.pad.height).rounded(.up))
        if measured.count > 400 { measured = [:] }
        measured[key] = m
        return m
    }
    nonisolated(unsafe) private static var measured: [String: CGSize] = [:]

    /// A word on a small dark plate. `hang` says which part of the plate lies at the point: 0 its left or top, 1 its right or bottom.
    /// It is kept inside the view.
    mutating func word(_ text: String, _ s: Style, at p: ViewPoint, hang: (Double, Double) = (0.5, 0.5)) {
        let m = StageInk.measure(text, s), w = Double(m.width), h = Double(m.height)
        let x = (p.x - w * hang.0).clamped(4, max(4, Double(size.width) - w - 4)), y = (p.y - h * hang.1).clamped(4, max(4, Double(size.height) - h - 4))
        levels[levels.count - 1].words.append(Word(text: text, style: s, font: s.font, size: m, x: (x * k).rounded(), y: (y * k).rounded()))
    }

    var isEmpty: Bool { levels.allSatisfy { $0.fills.isEmpty && $0.marks.isEmpty && $0.sheets.isEmpty && $0.words.isEmpty } }
    /// For checks: the words that show.
    var words: [String] { levels.flatMap { $0.words.map(\.text) } }
}

/// The layer over the picture. What it shows is put together on the main thread and drawn on a thread of its own, so a display
/// that is busy never holds up the pointer.
final class StageGlass: @unchecked Sendable {
    let layer = CAMetalLayer()
    private let device = GPU.shared.device
    private let queue: MTLCommandQueue?
    private let work = DispatchQueue(label: "vfx.glass", qos: .userInteractive)
    private let lock = NSLock()
    private var wanted: StageInk?
    private var busy = false
    private var spent = 0.0
    // Only used on `work`.
    private var pipes: Pipes?
    private var plates: [String: MTLTexture] = [:]
    private var empty = false
    private var failed = 0

    init() {
        queue = device.makeCommandQueue()
        layer.device = device
        layer.pixelFormat = .bgra8Unorm
        layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        layer.framebufferOnly = true
        layer.isOpaque = false
        layer.maximumDrawableCount = 2
        // While the window is resized what is there stays in its place instead of being stretched.
        layer.contentsGravity = .topLeft
    }

    /// Shows this instead of what was there. When asked faster than the display, only the newest is drawn.
    func show(_ ink: StageInk) {
        lock.lock()
        wanted = ink
        let start = !busy
        busy = true
        lock.unlock()
        if start { work.async { self.drain() } }
    }

    /// The longest it took to draw since the last time this was asked, in seconds.
    func takeCost() -> Double { lock.lock(); defer { spent = 0; lock.unlock() }; return spent }

    private func drain() {
        while true {
            lock.lock()
            guard let ink = wanted else { busy = false; lock.unlock(); return }
            wanted = nil
            lock.unlock()
            if autoreleasepool(invoking: { draw(ink) }) { failed = 0 } else { later(ink) }
        }
    }

    /// The display had no room for it, as happens on a very busy Mac: once more in a moment, if nothing newer has come by then.
    private func later(_ ink: StageInk) {
        failed += 1
        guard failed < 20 else { failed = 0; return }
        work.asyncAfter(deadline: .now() + 0.1) { [self] in
            lock.lock()
            let newer = busy || wanted != nil
            if !newer { wanted = ink; busy = true }
            lock.unlock()
            if !newer { drain() }
        }
    }

    // MARK: Drawing

    private struct Pipes {
        let rim, mark, fill, word, lens: MTLRenderPipelineState

        init?(_ d: MTLDevice) {
            guard let lib = try? d.makeLibrary(source: Pipes.source, options: nil) else { return nil }
            func make(_ v: String, _ f: String, darkest: Bool = false) -> MTLRenderPipelineState? {
                let p = MTLRenderPipelineDescriptor()
                p.vertexFunction = lib.makeFunction(name: v)
                p.fragmentFunction = lib.makeFunction(name: f)
                guard let c = p.colorAttachments[0] else { return nil }
                c.pixelFormat = .bgra8Unorm
                c.isBlendingEnabled = true
                // Rims only darken what is still empty: they never lie over a light line, and don't add up where they cross.
                if darkest { c.rgbBlendOperation = .max; c.alphaBlendOperation = .max }
                c.sourceRGBBlendFactor = .one; c.sourceAlphaBlendFactor = .one
                c.destinationRGBBlendFactor = darkest ? .one : .oneMinusSourceAlpha; c.destinationAlphaBlendFactor = darkest ? .one : .oneMinusSourceAlpha
                return try? d.makeRenderPipelineState(descriptor: p)
            }
            guard let a = make("mark_v", "rim_f", darkest: true), let b = make("mark_v", "mark_f"), let c = make("fill_v", "fill_f"), let e = make("quad_v", "word_f"), let f = make("quad_v", "lens_f") else { return nil }
            rim = a; mark = b; fill = c; word = e; lens = f
        }

        static let source = """
        #include <metal_stdlib>
        using namespace metal;
        struct M { float4 box, turn, fill, edge, rim, dash; };
        struct V { float4 at [[position]]; float2 p; uint i [[flat]]; };
        vertex V mark_v(uint v [[vertex_id]], uint i [[instance_id]], const device M *m [[buffer(0)]], constant float2 &size [[buffer(1)]]) {
            M k = m[i];
            float2 p = (float2(v & 1, v >> 1) * 2 - 1) * (k.box.zw + k.rim.x + 1.0);
            float2 q = k.box.xy + float2(p.x * k.turn.x - p.y * k.turn.y, p.x * k.turn.y + p.y * k.turn.x);
            return { float4(q.x / size.x * 2 - 1, 1 - q.y / size.y * 2, 0, 1), p, i };
        }
        // How far outside a box with round corners a point is.
        float away(float2 p, float2 h, float r) { float2 q = abs(p) - h + r; return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r; }
        float dashed(M k, float2 p) {
            if (k.dash.y <= 0) return 1;
            float s = fmod(p.x + k.box.z + k.dash.z, k.dash.y), on = k.dash.x;
            return saturate(on * 0.5 + 0.5 - abs(s - on * 0.5));
        }
        fragment float4 rim_f(V in [[stage_in]], const device M *m [[buffer(0)]]) {
            M k = m[in.i];
            float d = away(in.p, k.box.zw, k.turn.z);
            // A ring has a rim inside too.
            if (k.turn.w > 0 && k.fill.a < 0.01) d = max(d, -(d + k.turn.w));
            return float4(0, 0, 0, saturate(0.5 - (d - k.rim.x)) * k.rim.y * dashed(k, in.p) * max(k.fill.a, k.edge.a));
        }
        fragment float4 mark_f(V in [[stage_in]], const device M *m [[buffer(0)]]) {
            M k = m[in.i];
            float d = away(in.p, k.box.zw, k.turn.z);
            float4 c = k.turn.w > 0 ? mix(k.edge, k.fill, saturate(0.5 - (d + k.turn.w))) : k.fill;
            return c * saturate(0.5 - d) * dashed(k, in.p);
        }
        struct F { float4 at [[position]]; float4 color; };
        vertex F fill_v(uint v [[vertex_id]], const device float *c [[buffer(0)]], constant float2 &size [[buffer(1)]]) {
            const device float *p = c + v * 8;
            return { float4(p[0] / size.x * 2 - 1, 1 - p[1] / size.y * 2, 0, 1), float4(p[4], p[5], p[6], p[7]) };
        }
        fragment float4 fill_f(F in [[stage_in]]) { return in.color; }
        struct Q { float4 at [[position]]; float2 uv; float2 p; };
        vertex Q quad_v(uint v [[vertex_id]], constant float4 &r [[buffer(0)]], constant float2 &size [[buffer(1)]]) {
            float2 c = float2(v & 1, v >> 1), q = r.xy + c * r.zw;
            return { float4(q.x / size.x * 2 - 1, 1 - q.y / size.y * 2, 0, 1), c, (c * 2 - 1) * r.zw * 0.5 };
        }
        fragment float4 word_f(Q in [[stage_in]], texture2d<float> t [[texture(0)]]) {
            constexpr sampler s(filter::nearest);
            return t.sample(s, in.uv);
        }
        fragment float4 lens_f(Q in [[stage_in]], texture2d<float> t [[texture(0)]], constant float &radius [[buffer(0)]]) {
            constexpr sampler s(filter::nearest);
            return float4(t.sample(s, in.uv).rgb, 1) * saturate(0.5 - (length(in.p) - radius));
        }
        """
    }

    /// False when the display had no room for it.
    private func draw(_ ink: StageInk) -> Bool {
        // Nothing before and nothing now: the display has better things to do.
        if ink.isEmpty && empty { return true }
        let start = CACurrentMediaTime()
        if pipes == nil { pipes = Pipes(device) }
        let w = Double(ink.size.width) * ink.k, h = Double(ink.size.height) * ink.k
        guard let pipes, w >= 1, h >= 1 else { return true }
        let pixels = CGSize(width: w.rounded(), height: h.rounded())
        if layer.drawableSize != pixels { layer.drawableSize = pixels }
        let ready = CACurrentMediaTime()
        guard let d = layer.nextDrawable(), let b = queue?.makeCommandBuffer() else { return false }
        let waited = CACurrentMediaTime() - ready
        let p = MTLRenderPassDescriptor()
        p.colorAttachments[0].texture = d.texture
        p.colorAttachments[0].loadAction = .clear
        p.colorAttachments[0].storeAction = .store
        p.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        guard let e = b.makeRenderCommandEncoder(descriptor: p) else { return false }
        var size = SIMD2(Float(pixels.width), Float(pixels.height))
        e.setVertexBytes(&size, length: 8, index: 1)
        for l in ink.levels {
            if !l.fills.isEmpty, let v = device.makeBuffer(bytes: l.fills, length: MemoryLayout<StageInk.Corner>.stride * l.fills.count, options: .storageModeShared) {
                e.setRenderPipelineState(pipes.fill)
                e.setVertexBuffer(v, offset: 0, index: 0)
                e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: l.fills.count)
            }
            if !l.marks.isEmpty, let v = device.makeBuffer(bytes: l.marks, length: MemoryLayout<StageInk.Mark>.stride * l.marks.count, options: .storageModeShared) {
                e.setVertexBuffer(v, offset: 0, index: 0)
                e.setFragmentBuffer(v, offset: 0, index: 0)
                for s in [pipes.rim, pipes.mark] {
                    e.setRenderPipelineState(s)
                    e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: l.marks.count)
                }
            }
            for s in l.sheets {
                guard let t = texture(s.side, s.side, s.pixels) else { continue }
                var r = SIMD4(Float((s.center.x - s.radius) * ink.k), Float((s.center.y - s.radius) * ink.k), Float(2 * s.radius * ink.k), Float(2 * s.radius * ink.k)), radius = Float(s.radius * ink.k)
                e.setRenderPipelineState(pipes.lens)
                e.setVertexBytes(&r, length: 16, index: 0)
                e.setFragmentBytes(&radius, length: 4, index: 0)
                e.setFragmentTexture(t, index: 0)
                e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            }
            if !l.words.isEmpty { e.setRenderPipelineState(pipes.word) }
            for word in l.words {
                guard let t = plate(word, ink.k) else { continue }
                var r = SIMD4(Float(word.x), Float(word.y), Float(t.width), Float(t.height))
                e.setVertexBytes(&r, length: 16, index: 0)
                e.setFragmentTexture(t, index: 0)
                e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            }
        }
        e.endEncoding()
        b.present(d)
        b.commit()
        empty = ink.isEmpty
        let took = CACurrentMediaTime() - start - waited
        lock.lock(); spent = max(spent, took); lock.unlock()
        return true
    }

    private func texture(_ w: Int, _ h: Int, _ bytes: UnsafeRawPointer, row: Int? = nil) -> MTLTexture? {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        d.usage = .shaderRead
        d.storageMode = .shared
        guard let t = device.makeTexture(descriptor: d) else { return nil }
        t.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: bytes, bytesPerRow: row ?? w * 4)
        return t
    }

    /// A word on its plate, drawn once.
    private func plate(_ w: StageInk.Word, _ k: Double) -> MTLTexture? {
        let key = "\(w.style.rawValue)|\(k)|\(w.text)"
        if let t = plates[key] { return t }
        let size = w.size, wide = Int((Double(size.width) * k).rounded(.up)), high = Int((Double(size.height) * k).rounded(.up))
        guard let c = CGContext(data: nil, width: wide, height: high, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        c.scaleBy(x: CGFloat(k), y: CGFloat(k))
        let r = min(size.height / 2, w.style == .guide || w.style == .name ? 3 : 5)
        c.addPath(CGPath(roundedRect: CGRect(origin: .zero, size: size), cornerWidth: r, cornerHeight: r, transform: nil))
        c.setFillColor(w.style.ground.cgColor)
        c.fillPath()
        c.setAllowsFontSmoothing(false)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: w.text, attributes: [.font: w.font, NSAttributedString.Key(kCTForegroundColorAttributeName as String): w.style.ink.cgColor]))
        var up: CGFloat = 0, down: CGFloat = 0
        _ = CTLineGetTypographicBounds(line, &up, &down, nil)
        c.textPosition = CGPoint(x: w.style.pad.width, y: ((size.height - up - down) / 2 + down))
        CTLineDraw(line, c)
        guard let data = c.data, let t = texture(wide, high, data, row: c.bytesPerRow) else { return nil }
        if plates.count > 240 { plates = [:] }
        plates[key] = t
        return t
    }
}
