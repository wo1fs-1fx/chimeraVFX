import AppKit
import CoreVideo
import EditCore
import EditRender
import Metal
import QuartzCore

/// Draws frames for the viewer on a thread of its own and puts them on the display. While playing, a few frames are drawn ahead
/// and shown by a display link, so a busy window or one slow frame doesn't make the picture stutter.
final class Screen: @unchecked Sendable {
    /// A frame to draw.
    struct Shot {
        var project: Project
        var comp: ID
        var revision: Int
        var time: Double
        /// Pixels per composition pixel.
        var scale: Double
        var draft: Bool
        var asked = CACurrentMediaTime()
    }

    /// What playback needs to know.
    struct Plan {
        var project: Project
        var comp: ID
        var revision: Int
        var rate: FrameRate
        /// 1 forward, 2 double speed, -1 backwards.
        var speed: Double
        var range: ClosedRange<Double>
        var loop: Bool
        var scale: Double
        /// Lowers the resolution when the Mac can't keep up. (When that isn't enough, frames are left out in any case.)
        var adapts: Bool
        /// The moment that is heard now.
        var clock: @Sendable () -> Double
    }

    /// `failed`: it couldn't be drawn, and what is in it is an older frame. `turn`: which draw it was, to use the oldest next.
    private final class Slot { var texture: MTLTexture?; var frame = Int.min; var revision = -1; var ready = false, failed = false; var time = 0.0, turn = 0, project = "", comp = "" }

    let layer = CAMetalLayer()
    let engine: RenderEngine
    /// Called on the main thread after a still frame: what couldn't be drawn, and what effects looked for and didn't find, by clip or effect.
    var onReport: (@MainActor @Sendable (_ problems: [ID: String], _ notes: [ID: String]) -> Void)?
    /// Called for each refresh of the display while playing, on the display's thread.
    var onTick: (@Sendable (Double) -> Void)?
    /// Called on the main thread when playback reaches the end.
    var onEnd: (@MainActor @Sendable () -> Void)?
    /// Share of the asked resolution that playback manages right now.
    private(set) var ease = 1.0
    /// Every which frame is drawn: 2 when there is only time for half of them.
    private(set) var pace = 1
    /// Frames a second it manages while playing, when that isn't all of them.
    var fewer: Double? { lock.lock(); defer { lock.unlock() }; return pace > 1 ? plan.map { $0.rate.value / Double(pace) } : nil }
    /// How the last playback went: frames shown, frames that were due but never seen, how long one takes to draw, how long the first one
    /// was waited for, the lowest share of the resolution and the largest pace.
    struct Stats: Sendable {
        var shown = 0, skipped = 0, drawn = 0, pace = 1
        var seconds = 0.0, worst = 0.0, first = 0.0, lowest = 1.0
        var average: Double { drawn > 0 ? seconds / Double(drawn) : 0 }
    }
    private(set) var stats = Stats()
    private var lastShown: Int?, began = 0.0
    /// Still frames, and how long each took from being asked for to being on its way to the display.
    struct Stills: Sendable { var shown = 0; var seconds = 0.0, worst = 0.0 }
    private var stills = Stills()
    func takeStills() -> Stills { lock.lock(); defer { stills = Stills(); lock.unlock() }; return stills }

    private let work = DispatchQueue(label: "chimeraedit.screen", qos: .userInteractive)
    private let lock = NSLock()
    /// Held while something is put on the display.
    private let glass = NSLock()
    private var slots = (0..<6).map { _ in Slot() }
    private var turns = 0
    private var shown: Slot?
    private var wanted: Shot?
    private var busy = false
    /// The still frame on screen, when one of its looks isn't ready yet.
    private var unfinished: Shot?
    private var watch: NSObjectProtocol?
    private var plan: Plan?
    private var filling = false
    private var link: CVDisplayLink?
    private var refresh = 1.0 / 60
    private var frame = CGRect.zero
    private var pixelated = false
    private var seeThrough = false
    private var visible = true
    private let queue = GPUQueue()
    private let quad: MTLRenderPipelineState

    init(engine: RenderEngine) {
        self.engine = engine
        let d = engine.gpu.device
        let source = """
        #include <metal_stdlib>
        using namespace metal;
        struct V { float4 p [[position]]; float2 uv; };
        vertex V vs(uint i [[vertex_id]], constant float4 &r [[buffer(0)]]) {
            float2 c = float2(i & 1, i >> 1);
            return { float4(r.x + c.x * r.z, r.y - c.y * r.w, 0, 1), c };
        }
        fragment float4 fs(V in [[stage_in]], texture2d<float> t [[texture(0)]], constant bool &blocky [[buffer(0)]], constant float &squares [[buffer(1)]]) {
            constexpr sampler smooth(filter::linear, address::clamp_to_edge), blocks(filter::nearest, address::clamp_to_edge);
            float4 c = blocky ? t.sample(blocks, in.uv) : t.sample(smooth, in.uv);
            if (squares <= 0) return float4(c.rgb, 1);
            int2 q = int2(floor(in.p.xy / squares));
            return float4(c.rgb + (1 - c.a) * ((q.x + q.y) % 2 == 0 ? 0.42 : 0.52), 1);
        }
        """
        let lib = try! d.makeLibrary(source: source, options: nil)
        let p = MTLRenderPipelineDescriptor()
        p.vertexFunction = lib.makeFunction(name: "vs")
        p.fragmentFunction = lib.makeFunction(name: "fs")
        p.colorAttachments[0].pixelFormat = .bgra8Unorm
        quad = try! d.makeRenderPipelineState(descriptor: p)
        layer.device = d
        layer.pixelFormat = .bgra8Unorm
        layer.colorspace = RenderEngine.colorSpace
        layer.framebufferOnly = true
        layer.isOpaque = true
        layer.maximumDrawableCount = 3
        watch = NotificationCenter.default.addObserver(forName: ChimeraFX.ready, object: nil, queue: nil) { [weak self] _ in self?.finish() }
    }

    deinit { if let watch { NotificationCenter.default.removeObserver(watch) } }

    // MARK: The view

    /// Where the picture lies in the layer, in pixels from its top left corner.
    func place(_ r: CGRect, in size: CGSize, pixelated blocky: Bool) {
        lock.lock()
        let changed = frame != r || layer.drawableSize != size || pixelated != blocky
        frame = r; pixelated = blocky
        if layer.drawableSize != size, size.width >= 1, size.height >= 1 { layer.drawableSize = size }
        let s = shown
        lock.unlock()
        if changed { present(s) }
    }

    /// Whether squares show where the picture is transparent. The next frame that is drawn has it.
    var checker: Bool { get { lock.lock(); defer { lock.unlock() }; return seeThrough } set { lock.lock(); seeThrough = newValue; lock.unlock() } }

    /// A hidden window has no drawables to give: nothing is presented while it is, and playing goes on without drawing.
    func setVisible(_ v: Bool) {
        lock.lock()
        visible = v
        if v { looks += 1 }
        let start = v && wanted != nil && plan == nil && !busy
        // (Agents have opened another project meanwhile: for a moment nothing shows, and not the one from before.)
        let other = v && (wanted.map { !shows($0, shown) } ?? false)
        if other { shown = nil }
        if start { busy = true }
        let s = shown
        lock.unlock()
        if v { MediaPool.sparing = false }
        if start { work.async { self.drain() } }
        if v { present(s, blank: other); wake() } else { restLater() }
    }

    /// Whether this is a picture of what is wished for, of an earlier moment at most: the same composition, in the shape that it has now. (Lock held.)
    private func shows(_ w: Shot, _ s: Slot?) -> Bool {
        guard let s, let t = s.texture, let c = w.project.comp(w.comp), s.project == w.project.id, s.comp == w.comp else { return false }
        return abs(t.width * c.height - t.height * c.width) <= max(c.width, c.height)
    }

    /// How many seconds nobody has seen the window before what can be made again is let go. Who only looks at something else for a moment finds everything as it was.
    static let restsAfter = 10.0

    /// How often the window came into sight.
    private var looks = 0

    private func restLater() {
        lock.lock(); defer { lock.unlock() }
        guard !visible else { return }
        let mine = looks
        work.asyncAfter(deadline: .now() + Screen.restsAfter) { [weak self] in self?.rest(mine) }
    }

    /// That time is over. The picture that shows stays, and is there at once when the window is.
    private func rest(_ mine: Int) {
        lock.lock()
        let hidden = !visible && mine == looks, idle = plan == nil && !busy
        if hidden, idle { for s in slots where s !== shown { s.texture = nil; s.ready = false; s.frame = .min } }
        lock.unlock()
        guard hidden else { return }
        // (While it plays, somebody listens.)
        guard idle else { return restLater() }
        engine.forget()
        MediaPool.sparing = true
        MediaPool.closeFiles()
        // (Somebody may have come back this very moment.)
        lock.lock(); let isBack = visible; lock.unlock()
        if isBack { MediaPool.sparing = false }
    }

    /// The same picture has shown for so many seconds: then the finished pictures of all other clips are let go, up to 1.5 GB. The decoded ones they were made
    /// from are gone by that time.
    static let calmsAfter = 120.0
    private var drew = 0.0, willCalm = false

    /// (With the lock held.)
    private func calmLater() {
        guard !willCalm else { return }
        willCalm = true
        work.asyncAfter(deadline: .now() + Screen.calmsAfter) { [weak self] in
            guard let self else { return }
            lock.lock()
            willCalm = false
            let isStill = plan == nil && !busy && CACurrentMediaTime() - drew > Screen.calmsAfter - 1
            if !isStill { calmLater() }
            lock.unlock()
            if isStill { engine.calm() }
        }
    }

    /// How many pictures of the viewer's size it keeps.
    var held: Int { lock.lock(); defer { lock.unlock() }; return slots.filter { $0.texture != nil }.count }

    /// The picture on screen, for the color picker and for saving a frame.
    var picture: MTLTexture? { lock.lock(); defer { lock.unlock() }; return shown?.texture }

    // MARK: Stills

    /// Draws a frame and shows it. When asked faster than it can draw, only the newest is drawn.
    func show(_ s: Shot) {
        lock.lock()
        wanted = s
        // (While nobody sees the window only the last wish is kept.)
        let start = !busy && visible
        if start { busy = true }
        lock.unlock()
        if start { work.async { self.drain() } }
    }

    /// A look is ready: the still frame that didn't have it is drawn again.
    private func finish() {
        lock.lock()
        let s = plan == nil && wanted == nil ? unfinished : nil
        lock.unlock()
        if var s { s.asked = CACurrentMediaTime(); show(s) }
    }

    private func drain() {
        while true {
            lock.lock()
            guard let s = wanted, plan == nil, visible else { busy = false; drew = CACurrentMediaTime(); calmLater(); lock.unlock(); return }
            wanted = nil
            unfinished = nil
            let slot = slots.first { $0 !== shown }!
            slot.ready = false
            lock.unlock()
            let report = draw(s, into: slot)
            lock.lock()
            slot.ready = true
            slot.revision = s.revision
            slot.frame = .min
            let late = plan != nil, good = !slot.failed
            if !late, good { shown = slot }
            lock.unlock()
            if late { continue }
            if good {
                present(slot)
                let took = CACurrentMediaTime() - s.asked
                lock.lock(); stills.shown += 1; stills.seconds += took; stills.worst = max(stills.worst, took); lock.unlock()
            }
            if let f = onReport { DispatchQueue.main.async { MainActor.assumeIsolated { f(report.problems, report.notes) } } }
        }
    }

    private func draw(_ s: Shot, into slot: Slot) -> (problems: [ID: String], notes: [ID: String]) {
        guard let c = s.project.comp(s.comp) else { return ([:], [:]) }
        let w = max(1, Int((Double(c.width) * s.scale).rounded())), h = max(1, Int((Double(c.height) * s.scale).rounded()))
        if slot.texture?.width != w || slot.texture?.height != h {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
            d.usage = [.renderTarget, .shaderRead]
            d.storageMode = .shared
            slot.texture = engine.gpu.device.makeTexture(descriptor: d)
        }
        slot.time = s.time
        slot.project = s.project.id; slot.comp = s.comp
        slot.failed = false
        do {
            let out = try engine.render(s.project, comp: s.comp, at: s.time, scale: s.scale, draft: s.draft, hurry: true, into: slot.texture, transparent: checker)
            if out.unfinished { lock.lock(); unfinished = s; lock.unlock() }
            return (out.problems, out.notes)
        } catch { slot.failed = true; return ([s.comp: "\(error)"], [:]) }
    }

    /// - Parameter blank: nothing instead, when there is no picture.
    private func present(_ slot: Slot?, again: Bool = true, blank: Bool = false) {
        glass.lock(); defer { glass.unlock() }
        lock.lock()
        let r = frame, size = layer.drawableSize, on = visible, tex = slot?.texture
        var blocky = pixelated, squares: Float = seeThrough ? Float(8 * layer.contentsScale) : 0
        lock.unlock()
        guard on, tex != nil || blank, r.width > 0, size.width >= 1, let d = layer.nextDrawable(), let b = queue.commands() else { return }
        let p = MTLRenderPassDescriptor()
        p.colorAttachments[0].texture = d.texture
        p.colorAttachments[0].loadAction = .clear
        p.colorAttachments[0].storeAction = .store
        p.colorAttachments[0].clearColor = MTLClearColor(red: 0.059, green: 0.055, blue: 0.075, alpha: 1)
        guard let e = b.makeRenderCommandEncoder(descriptor: p) else { return }
        var q = SIMD4<Float>(Float(r.minX / size.width * 2 - 1), Float(1 - r.minY / size.height * 2), Float(r.width / size.width * 2), Float(r.height / size.height * 2))
        e.setRenderPipelineState(quad)
        e.setVertexBytes(&q, length: 16, index: 0)
        e.setFragmentBytes(&blocky, length: 1, index: 0)
        e.setFragmentBytes(&squares, length: 4, index: 1)
        if let tex {
            e.setFragmentTexture(tex, index: 0)
            e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
        e.endEncoding()
        b.present(d)
        // Lost on the way to the display. Nothing else may come for a long time when it stands still.
        if again { b.addCompletedHandler { [weak self] in if $0.error != nil, let self, lock.withLock({ slot === self.shown }) { present(slot, again: false) } } }
        b.commit()
    }

    // MARK: Playing

    func play(_ p: Plan) {
        lock.lock()
        plan = p
        wanted = nil
        average = 0; before = 0; steady = 0; patience = Screen.patience; higher = nil
        if !p.adapts { ease = 1 }
        pace = 1
        stats = Stats()
        stats.lowest = ease
        lastShown = nil
        began = CACurrentMediaTime()
        for s in slots where s !== shown { s.ready = false; s.frame = .min }
        lock.unlock()
        startLink()
        wake()
    }

    /// An edited project, or another size, while playing.
    func change(_ edit: (inout Plan) -> Void) {
        lock.lock()
        if plan != nil { edit(&plan!) }
        lock.unlock()
        wake()
    }

    func stop() {
        lock.lock(); plan = nil; lock.unlock()
        if let l = link, CVDisplayLinkIsRunning(l) { CVDisplayLinkStop(l) }
    }

    private func startLink() {
        if link == nil {
            CVDisplayLinkCreateWithActiveCGDisplays(&link)
            guard let l = link else { return }
            CVDisplayLinkSetOutputHandler(l) { [weak self] _, _, _, _, _ in self?.tick(); return kCVReturnSuccess }
        }
        guard let l = link else { return }
        let t = CVDisplayLinkGetNominalOutputVideoRefreshPeriod(l)
        if t.timeScale > 0, t.timeValue > 0 { refresh = Double(t.timeValue) / Double(t.timeScale) }
        if !CVDisplayLinkIsRunning(l) { CVDisplayLinkStart(l) }
    }

    /// Follows the window to another display.
    func moved(to display: CGDirectDisplayID) { if let l = link { CVDisplayLinkSetCurrentCGDisplay(l, display) } }

    private func tick() {
        lock.lock()
        guard let p = plan else { lock.unlock(); return }
        let t = p.clock(), f = frame(p, at: t)
        let ready = slots.filter { $0.ready && !$0.failed && $0.revision == p.revision && $0.frame != .min }
        var pick = ready.first { $0.frame == f }
        if pick == nil {
            // Late: the nearest frame that has just passed is better than none.
            let far = 12 * grid(p), past = ready.filter { p.speed >= 0 ? $0.frame < f && $0.frame > f - far : $0.frame > f && $0.frame < f + far }
            pick = past.min { abs($0.frame - f) < abs($1.frame - f) }
            if let s = shown, let q = pick, s.revision == p.revision, s.frame != .min, abs(s.frame - f) <= abs(q.frame - f) { pick = nil }
        } else if let s = shown, let q = pick, s.revision == p.revision, s.frame != .min, (1..<grid(p)).contains((s.frame - q.frame) * (p.speed < 0 ? -1 : 1)) {
            // (The pace has just changed, and a later frame shows already.)
            pick = nil
        }
        let new = pick !== shown && pick != nil
        if new, let s = pick {
            shown = s
            stats.shown += 1
            if stats.shown == 1 { stats.first = CACurrentMediaTime() - began }
            // Frames between the last one and this one that were due (more are due than shown when playing faster than the display).
            if let l = lastShown, (s.frame - l) * (p.speed < 0 ? -1 : 1) > 1 { stats.skipped += max(0, abs(s.frame - l) - Int(max(1, (abs(p.speed) * p.rate.value * refresh - 0.02).rounded(.up)))) }
            lastShown = s.frame
        }
        lock.unlock()
        if new { present(pick) }
        onTick?(t)
        let over = p.speed >= 0 ? t >= p.range.upperBound - 1e-4 : t <= p.range.lowerBound + 1e-4
        if over, !p.loop {
            lock.lock(); let still = plan != nil; plan = nil; lock.unlock()
            if still, let done = onEnd { DispatchQueue.main.async { MainActor.assumeIsolated { done() } } }
            return
        }
        wake()
    }

    private func wake() {
        lock.lock()
        let start = plan != nil && !filling
        if start { filling = true }
        lock.unlock()
        if start { work.async { self.fill() } }
    }

    /// Every which frame is shown: when it plays faster than the display can follow, or this Mac.
    private func grid(_ p: Plan) -> Int { pace * max(1, Int((abs(p.speed) * p.rate.value * refresh).rounded())) }

    /// The frame to show at a moment.
    private func frame(_ p: Plan, at t: Double) -> Int {
        let f = p.rate.frame(at: t), first = p.rate.frame(at: p.range.lowerBound)
        return f - max(0, f - first) % grid(p)
    }

    /// The frames that will be needed next, the nearest first.
    private func upcoming(_ p: Plan) -> [Int] {
        let now = p.clock(), len = p.range.upperBound - p.range.lowerBound
        let step = Double(grid(p)) / p.rate.value * (p.speed < 0 ? -1 : 1)
        var out: [Int] = []
        for k in 0..<(slots.count - 1) {
            var t = now + Double(k) * step
            if t >= p.range.upperBound - 1e-6 || t < p.range.lowerBound {
                guard p.loop, len > 0 else { break }
                t = p.range.lowerBound + (t - p.range.lowerBound).truncatingRemainder(dividingBy: len)
                if t < p.range.lowerBound { t += len }
            }
            let f = frame(p, at: t)
            if !out.contains(f) { out.append(f) }
        }
        return out
    }

    private func fill() {
        while true {
            lock.lock()
            guard let p = plan, visible else { filling = false; lock.unlock(); return }
            let need = upcoming(p)
            func has(_ s: Slot, _ f: Int) -> Bool { s.frame == f && s.revision == p.revision && s.ready }
            // (The one that was drawn longest ago: a frame that has just been finished, a little late, is still to be shown.)
            guard let f = need.first(where: { f in !slots.contains { has($0, f) } }),
                  let slot = slots.filter({ s in s !== shown && !need.contains { has(s, $0) } }).min(by: { $0.turn < $1.turn }) else { filling = false; lock.unlock(); return }
            slot.ready = false
            slot.frame = f
            turns += 1
            slot.turn = turns
            slot.revision = p.revision
            let scale = p.scale * (p.adapts ? ease : 1)
            lock.unlock()
            let start = CACurrentMediaTime(), t = p.rate.time(ofFrame: f)
            // Files that show within the next second are opened now, not at the cut.
            (engine.media as? MediaPool)?.prepare(p.project, comp: p.comp, at: t, ahead: p.speed)
            _ = draw(Shot(project: p.project, comp: p.comp, revision: p.revision, time: t, scale: scale, draft: true), into: slot)
            let took = CACurrentMediaTime() - start
            lock.lock()
            slot.ready = true
            stats.drawn += 1; stats.seconds += took; stats.worst = max(stats.worst, took)
            adapt(took, p.adapts, frame: Double(grid(p) / pace) / p.rate.value / max(0.05, abs(p.speed)))
            lock.unlock()
        }
    }

    private static let levels = [1, 0.75, 0.5, 0.34], patience = 45
    /// How long frames take, on average and the last one; how many were drawn since something changed, how many have to go well before
    /// more is tried, and whether more was tried the last time.
    private var average = 0.0, before = 0.0, steady = 0, patience = Screen.patience, risen = false
    /// The resolution before it went down, and how long a frame took with it.
    private var higher: (ease: Double, took: Double)?

    /// Finds what this Mac can play. One slow frame changes nothing: that is what the frames drawn ahead are for. After several the resolution
    /// goes down at once. Where that doesn't help, because it isn't the pixels that take the time, or isn't enough, only every second frame is
    /// drawn, or every third: evenly and on time. It goes up when there would be time for that, and tries it less often each time it was too
    /// much: the picture shouldn't keep changing.
    private func adapt(_ took: Double, _ lowers: Bool, frame: Double) {
        let budget = frame * Double(pace)
        if average == 0 { average = budget * 0.6 }
        average = average * 0.85 + min(took, budget * 2) * 0.15
        steady += 1
        func share(_ e: Double) -> Double { e / ease * (e / ease) }
        if average > budget * 0.92 {
            let least = min(took, before), helps = higher.map { least < $0.took * 0.85 } ?? true
            patience = risen && steady < 120 ? min(1800, patience * 3) : Screen.patience
            if lowers, helps, ease > Screen.levels.last! {
                higher = (ease, least)
                ease = Screen.levels.first { $0 < ease && least * share($0) < budget * 0.9 } ?? Screen.levels.last!
            } else {
                if !helps, let h = higher { ease = h.ease }
                pace = min(12, max(pace + 1, Int((least / (frame * 0.9)).rounded(.up))))
                higher = nil
            }
            risen = false
        } else if steady >= patience, pace > 1, average < frame * Double(pace - 1) * 0.75 {
            pace = max(1, min(pace - 1, Int((average / (frame * 0.75)).rounded(.up))))
            risen = true
        } else if steady >= patience, pace == 1, let up = Screen.levels.last(where: { $0 > ease }), average * share(up) < budget * 0.75 {
            ease = up
            higher = nil
            risen = true
        } else { before = took; return }
        stats.lowest = min(stats.lowest, ease)
        stats.pace = max(stats.pace, pace)
        average = 0; before = 0; steady = 0
    }
}
