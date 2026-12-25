import Accelerate
import CoreGraphics
import CoreVideo
import EditCore
import Foundation
import ImageIO
import Metal
import os
import simd
import UniformTypeIdentifiers

/// Draws frames of a project. Each user of it (the viewer, an export, thumbnails, an agent's preview) makes its own,
/// so they don't wait for each other; compiled shaders are shared.
public final class RenderEngine: @unchecked Sendable {
    public let gpu = GPU.shared
    private(set) var queue: MTLCommandQueue
    let pool: TexturePool
    /// Where pictures, sound levels and cutouts come from.
    public var media: MediaSource?
    public var sound: SoundSource?
    public var subjects: SubjectSource?
    /// Where each clip with a subject was in the frame before.
    var subjectTimes: [String: Double] = [:]
    /// How many seconds a frame waits at most for what can take long to find out: how the camera moved in footage that is to be steadied. What was
    /// found before is there within one. With `hurry` it doesn't wait.
    public var patience = 1.0
    /// An export, or single pictures: what the last ones didn't use isn't needed again.
    public var passes = false { didSet { pictures.passes = passes; pool.passes = passes } }
    /// What the steadied clips of each composition ask for, for one state of the project.
    var steady: (project: Int, wishes: [ID: [ID: Steadying.Wish]]) = (0, [:])

    let memory = FeedbackMemory()
    let pictures = PictureCache()
    let luts = LUTStore()
    let ways = WayMemory()
    var curveCache: [Int: Tex] = [:]
    var maskCache: [Int: Tex] = [:]
    var lineCache: [Int: Tex] = [:]
    private var glyphCache: [String: MTLTexture] = [:]
    /// One clear pixel, and a LUT that changes nothing: what empty slots are filled with.
    var clear: MTLTexture { Blank.clear }
    var noLUT: MTLTexture { Blank.lut }
    /// What effects that follow the sound get when there is none.
    var silence: MTLTexture { Blank.silence }
    private let turn = NSRecursiveLock()
    /// The graphics processor gave up on something, and nobody waited for it.
    let failed = OSAllocatedUnfairLock(initialState: false)
    /// The project seen last, with a number that stands for it.
    var known: (project: Project, number: Int)?
    /// The project whose shaders are being compiled ahead.
    private var planned: [Comp] = []

    public init(media: MediaSource? = nil, sound: SoundSource? = nil, subjects: SubjectSource? = nil) {
        self.media = media
        self.sound = sound
        self.subjects = subjects
        // (It takes 40 ms the first time: the first frame that needs it doesn't have to wait then.)
        DispatchQueue.global(qos: .utility).async { _ = BlueNoise.tile }
        Blank.make()
        queue = gpu.device.makeCommandQueue() ?? Blank.queue
        pool = TexturePool(gpu.device)
    }

    /// What all engines share. It is made once, with the first of them: later the graphics processor may have nothing left to give.
    private enum Blank {
        /// (Each of them would only be made when somebody asks for it.)
        static func make() { _ = (queue, clear, silence, lut) }
        static let queue = GPU.shared.device.makeCommandQueue()!
        static let clear = picture(.rgba8Unorm, 1, 1, [UInt8](repeating: 0, count: 4))
        static let silence = picture(.r32Float, 64, 2, [Float](repeating: 0, count: 64) + [Float](repeating: 0.5, count: 64))
        static let lut = LUTStore.texture(size: 2, [SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(0, 1, 0), SIMD3(1, 1, 0), SIMD3(0, 0, 1), SIMD3(1, 0, 1), SIMD3(0, 1, 1), SIMD3(1, 1, 1)])!

        private static func picture<T>(_ f: MTLPixelFormat, _ w: Int, _ h: Int, _ data: [T]) -> MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: w, height: h, mipmapped: false)
            d.usage = .shaderRead
            d.storageMode = .shared
            let t = GPU.shared.device.makeTexture(descriptor: d)!
            data.withUnsafeBytes { t.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: w * 4) }
            return t
        }
    }

    // MARK: Drawing frames

    public struct Output {
        public let texture: MTLTexture
        /// What went wrong, by clip or effect id: missing files, broken expressions.
        public let problems: [ID: String]
        /// What isn't wrong and still surprises, by effect id.
        public let notes: [ID: String]
        /// It was drawn in a hurry, with a look that isn't ready, or before it was known how the camera moved. `ChimeraFX.ready` tells when to draw it again.
        public let unfinished: Bool
        public let commands: MTLCommandBuffer
        /// Everything that was sent for the frame; `commands` are the last of them.
        let sent: [MTLCommandBuffer]
    }

    /// Draws a composition at a time.
    /// - Parameters:
    ///   - scale: pixels per composition pixel; 0.5 is a half-size preview.
    ///   - target: the texture to draw into; when nil an 8-bit BGRA one is made.
    ///   - transparent: leaves out the background color.
    ///   - hurry: somebody waits for this frame. See `Output.unfinished`.
    ///   - wait: returns once the picture is finished. Without it, wait for `commands` before reading the texture on the CPU.
    @discardableResult
    public func render(_ project: Project, comp: ID? = nil, at t: Double, scale: Double = 1, draft: Bool = false, hurry: Bool = false, into target: MTLTexture? = nil, transparent: Bool = false, wait: Bool = true) throws -> Output {
        guard let c = project.comp(comp ?? project.main) else { throw CommandError("There is no composition “\(comp ?? "")”.") }
        defer { (media as? MediaPool)?.settle() }
        return try LostFrame.again { try frame(project, scale, draft, hurry) { ctx in
            // It plays or is played with: other clips come up soon.
            if draft, planned != project.comps { planned = project.comps; gpu.prepare(project) }
            let pic = try ctx.compose(c, at: t, scale: scale)
            let out = target ?? RenderEngine.target(gpu.device, pic.width, pic.height)
            ctx.output(pic.tex, into: out, background: transparent ? .clear : c.background, frame: c.rate.frame(at: t))
            var problems = ctx.problems
            for (k, m) in ctx.expressionErrors { problems[k] = "expression: \(m)" }
            let b = ctx.flush(wait: wait)
            if pool.ranOut() { throw CommandError("There is not enough memory for this frame.") }
            if wait, let l = ctx.lost { throw l }
            return Output(texture: out, problems: problems, notes: ctx.notes, unfinished: ctx.unfinished, commands: b, sent: ctx.sent)
        } }
    }

    /// Runs drawing code of your own with this engine: thumbnails of effects, analysis.
    public func draw<R>(_ project: Project, scale: Double = 1, draft: Bool = false, _ work: (FrameContext) throws -> R) throws -> R {
        try LostFrame.again { try frame(project, scale, draft) { ctx in
            let r = try work(ctx)
            ctx.flush(wait: true)
            if let l = ctx.lost { throw l }
            return r
        } }
    }

    private func frame<R>(_ project: Project, _ scale: Double, _ draft: Bool, _ hurry: Bool = false, _ work: (FrameContext) throws -> R) rethrows -> R {
        turn.lock(); defer { turn.unlock() }
        if failed.withLock({ f in defer { f = false }; return f }) { forget() }
        return try autoreleasepool {
            pictures.tick(); memory.tick(); ways.tick(); pool.tick()
            // Pictures are kept while they are only planned. When a frame is given up, some of them will never be drawn.
            do { return try work(FrameContext(self, project: project, scale: scale, draft: draft, hurry: hurry)) } catch { forget(); throw error }
        }
    }

    static func target(_ d: MTLDevice, _ w: Int, _ h: Int, _ format: MTLPixelFormat = .bgra8Unorm) -> MTLTexture {
        let t = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: max(1, w), height: max(1, h), mipmapped: false)
        t.usage = [.renderTarget, .shaderRead]
        t.storageMode = .shared
        return d.makeTexture(descriptor: t)!
    }

    /// A frame as an image.
    public func image(_ project: Project, comp: ID? = nil, at t: Double, scale: Double = 1, transparent: Bool = false) throws -> (image: CGImage, problems: [ID: String]) {
        let o = try render(project, comp: comp, at: t, scale: scale, transparent: transparent)
        guard let i = RenderEngine.image(o.texture) else { throw CommandError("The frame could not be read back.") }
        return (i, o.problems)
    }

    /// The pixels of a finished 8-bit BGRA texture.
    public static func image(_ t: MTLTexture) -> CGImage? {
        let row = t.width * 4
        var data = Data(count: row * t.height)
        data.withUnsafeMutableBytes { t.getBytes($0.baseAddress!, bytesPerRow: row, from: MTLRegionMake2D(0, 0, t.width, t.height), mipmapLevel: 0) }
        guard let p = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(width: t.width, height: t.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: row, space: colorSpace,
                       bitmapInfo: CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue), provider: p, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// What the numbers in our pictures mean: HD video, the way QuickTime shows it. (With the space called ITU-R 709 the system shows still pictures
    /// darker and Metal layers lighter than that. The name is written out because the constant asks for macOS 15.)
    public static let colorSpace = CGColorSpace(name: "kCGColorSpaceCoreMedia709" as CFString) ?? CGColorSpace(name: CGColorSpace.itur_709)!

    /// Writes an image file: PNG, or JPEG when the name says so.
    public static func write(_ image: CGImage, to url: URL, quality: Double = 0.9) throws {
        let jpeg = ["jpg", "jpeg"].contains(url.pathExtension.lowercased())
        guard let d = CGImageDestinationCreateWithURL(url as CFURL, (jpeg ? UTType.jpeg : UTType.png).identifier as CFString, 1, nil) else { throw CommandError("Can't write \(url.path).") }
        CGImageDestinationAddImage(d, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(d) else { throw CommandError("Can't write \(url.path).") }
    }

    /// Lets go of everything that can be made again.
    public func forget() {
        turn.lock(); defer { turn.unlock() }
        memory.clear(); pictures.clear(); ways.clear(); curveCache = [:]; maskCache = [:]; lineCache = [:]
        pool.drain()
        // (See `GPUQueue`. What is still under way in the old one keeps its own textures.)
        queue = gpu.device.makeCommandQueue() ?? queue
    }

    /// Lets go of finished pictures only. (What effects remember of the frames before can take half a second to make again.)
    public func calm() {
        turn.lock(); defer { turn.unlock() }
        pictures.clear()
        pool.drain()
    }

    // MARK: Effects drawn by Swift code

    nonisolated(unsafe) private static var customs: [String: CustomEffect] = [Steadying.effect: { try FrameContext.steady($0) }]
    private static let customLock = NSLock()

    /// Adds the drawing of an effect whose definition says `custom: true`.
    public static func register(_ id: String, _ run: @escaping CustomEffect) { customLock.lock(); customs[id] = run; customLock.unlock() }
    static func custom(_ id: String) -> CustomEffect? { customLock.lock(); defer { customLock.unlock() }; return customs[id] }

    // MARK: Things effects draw with

    private(set) lazy var blueNoise: MTLTexture = {
        let n = 128
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r32Float, width: n, height: n, mipmapped: false)
        d.usage = .shaderRead
        d.storageMode = .shared
        let t = gpu.device.makeTexture(descriptor: d)!
        BlueNoise.tile.withUnsafeBytes { t.replace(region: MTLRegionMake2D(0, 0, n, n), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: n * 4) }
        return t
    }()

    /// Letters in a row of square cells, white on clear.
    func glyphs(_ letters: String, font: String) -> MTLTexture? {
        let key = font + "\u{1}" + letters
        if let t = glyphCache[key] { return t }
        let t = Drawing.glyphs(letters, font: font).flatMap { Drawing.texture($0, gpu.device) }
        if glyphCache.count > 64 { glyphCache = [:] }
        glyphCache[key] = t
        return t
    }
}

/// What feedback effects (trails, video feedback) made last: each frame of theirs builds on the one before.
final class FeedbackMemory: @unchecked Sendable {
    struct State {
        let frame: Int
        /// Seconds into the clip.
        let t: Double
        /// What the effect made, and from what.
        let picture: Picture, input: Picture
        /// The time of the state it went on from.
        let from: Double?
        /// Stands for the project and the effect as they were.
        let mark: Int
        /// Drawn quickly, or with pictures only near the right ones: good enough to go on with while playing.
        let rough: Bool
        var used = 0
        var bytes: Int { picture.tex.bytes + input.tex.bytes }
    }
    private var list: [String: [State]] = [:]
    private var clock = 0
    private let limit = max(384, min(1024, Int(ProcessInfo.processInfo.physicalMemory / 1_048_576 / 32))) * 1_048_576

    /// Called for every frame. What wasn't needed for some seconds is let go.
    func tick() {
        clock += 1
        if clock % 30 == 0 { drop { self.clock - $0.used > 120 } }
    }

    /// The newest state that fits; among those of the same frame, the one nearest to `t`.
    func find(_ key: String, near t: Double, _ fits: (State) -> Bool) -> State? {
        guard let l = list[key], let i = l.indices.filter({ fits(l[$0]) }).max(by: { (l[$0].frame, -abs(l[$0].t - t)) < (l[$1].frame, -abs(l[$1].t - t)) }) else { return nil }
        list[key]![i].used = clock
        return l[i]
    }

    func put(_ key: String, _ s: State) {
        var s = s, l = list[key, default: []]
        s.used = clock
        // Two of each row are enough: the last one for the next frame, the one before for the same frame again.
        let old = s.from.flatMap { f in l.first { $0.t == f }?.from }
        l.removeAll { $0.mark != s.mark || $0.t == s.t || $0.t == old }
        l.append(s)
        list[key] = l
        var total = list.values.reduce(0) { $0 + $1.reduce(0) { $0 + $1.bytes } }
        // What the frame before used is needed for this one.
        while total > limit, let least = list.values.flatMap({ $0 }).filter({ $0.used < clock - 1 }).map(\.used).min() {
            drop { $0.used == least }
            total = list.values.reduce(0) { $0 + $1.reduce(0) { $0 + $1.bytes } }
        }
    }

    private func drop(_ over: (State) -> Bool) {
        for k in list.keys { list[k]!.removeAll(where: over); if list[k]!.isEmpty { list[k] = nil } }
    }

    func clear() { list = [:] }

    /// For tests.
    var bytes: Int { list.values.reduce(0) { $0 + $1.reduce(0) { $0 + $1.bytes } } }
}

/// The last finished picture of each clip, so what doesn't change isn't drawn again.
final class PictureCache: @unchecked Sendable {
    struct Entry {
        let key: Int
        let picture: Picture
        /// What went wrong while it was drawn, and what surprises.
        let problems: [ID: String], notes: [ID: String]
        /// Drawn quickly: not good enough for a still frame.
        let draft: Bool
        var used = 0
    }
    private var list: [String: Entry] = [:]
    private var clock = 0
    private(set) var bytes = 0
    /// See `RenderEngine.passes`.
    var passes = false
    private let limit = max(256, min(1536, Int(ProcessInfo.processInfo.physicalMemory / 1_048_576 / 24))) * 1_048_576

    /// Called for every frame.
    func tick() {
        clock += 1
        if passes || clock % 30 == 0 { for (k, e) in list where clock - e.used > (passes ? 2 : 600) { drop(k) } }
    }

    func get(_ slot: String, _ key: Int, draft: Bool) -> Entry? {
        guard let e = list[slot], e.key == key, draft || !e.draft else { return nil }
        list[slot]!.used = clock
        return e
    }

    func put(_ slot: String, _ e: Entry) {
        drop(slot)
        list[slot] = e
        list[slot]!.used = clock
        bytes += e.picture.tex.bytes
        while bytes > limit, list.count > 1, let old = list.min(by: { $0.value.used < $1.value.used })?.key { drop(old) }
    }

    private func drop(_ slot: String) { if let e = list.removeValue(forKey: slot) { bytes -= e.picture.tex.bytes } }
    func clear() { list = [:]; bytes = 0 }
}

/// .cube files as 3D textures. (The text of one does it, too.)
final class LUTStore: @unchecked Sendable {
    private var list: [String: (mark: FileMark?, texture: MTLTexture?, problem: String?)] = [:]
    private var order: [String] = []

    /// Tells whether the file is still the same one.
    func mark(_ path: String) -> FileMark? { path.isEmpty ? nil : FileMark(URL(fileURLWithPath: (path as NSString).expandingTildeInPath)) }

    func texture(_ path: String, problems: inout [ID: String], id: ID) -> MTLTexture? {
        guard !path.isEmpty else { return nil }
        let p = (path as NSString).expandingTildeInPath, now = mark(path)
        order.removeAll { $0 == p }
        order.append(p)
        if let e = list[p], e.mark == now {
            if let m = e.problem { problems[id] = m }
            return e.texture
        }
        if list[p] != nil { Outside.changed() }
        var t: MTLTexture?, problem: String?
        do {
            let c = try p.hasPrefix("LUT_3D_SIZE") ? CubeFile(p) : CubeFile(contentsOf: URL(fileURLWithPath: p))
            t = LUTStore.texture(size: c.size, c.colors)
        } catch { problem = "\(error)"; problems[id] = problem }
        list[p] = (now, t, problem)
        if order.count > 24 { list[order.removeFirst()] = nil }
        return t
    }

    static func texture(size n: Int, _ colors: [SIMD3<Float>]) -> MTLTexture? {
        guard n >= 2, colors.count == n * n * n else { return nil }
        let d = MTLTextureDescriptor()
        d.textureType = .type3D
        d.pixelFormat = .rgba16Float
        d.width = n; d.height = n; d.depth = n
        d.usage = .shaderRead
        d.storageMode = .shared
        guard let t = GPU.shared.device.makeTexture(descriptor: d) else { return nil }
        let half = colors.map { SIMD4<Float16>(Float16($0.x), Float16($0.y), Float16($0.z), 1) }
        half.withUnsafeBytes { t.replace(region: MTLRegionMake3D(0, 0, 0, n, n, n), mipmapLevel: 0, slice: 0, withBytes: $0.baseAddress!, bytesPerRow: n * 8, bytesPerImage: n * n * 8) }
        return t
    }
}

/// A color table in the .cube format (red changes fastest).
public struct CubeFile: Sendable {
    public let size: Int
    public let colors: [SIMD3<Float>]
    public let title: String?

    public init(contentsOf url: URL) throws {
        try self.init(Places.text(url), name: url.lastPathComponent)
    }

    public init(_ text: String, name: String = "LUT") throws {
        var n3 = 0, n1 = 0, rows: [SIMD3<Float>] = [], title: String?
        var lo = SIMD3<Float>(repeating: 0), hi = SIMD3<Float>(repeating: 1)
        for line in text.split(whereSeparator: \.isNewline) {
            let l = line.trimmingCharacters(in: .whitespaces)
            if l.isEmpty || l.hasPrefix("#") { continue }
            let w = l.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            switch w[0].uppercased() {
            case "TITLE": title = l.dropFirst(5).trimmingCharacters(in: CharacterSet(charactersIn: " \""))
            case "LUT_3D_SIZE":
                n3 = w.count > 1 ? Int(w[1]) ?? 0 : 0
                guard n3 <= 129 else { throw CommandError("\(name) has \(n3) steps a side. 129 is the most, and 33 or 65 are plenty.") }
            case "LUT_1D_SIZE": n1 = w.count > 1 ? Int(w[1]) ?? 0 : 0
            case "DOMAIN_MIN": let v = w.dropFirst().compactMap { Float($0) }; if v.count == 3 { lo = SIMD3(v[0], v[1], v[2]) }
            case "DOMAIN_MAX": let v = w.dropFirst().compactMap { Float($0) }; if v.count == 3 { hi = SIMD3(v[0], v[1], v[2]) }
            default:
                let v = w.compactMap { Float($0) }
                if v.count >= 3, v.count == w.count { rows.append(SIMD3(v[0], v[1], v[2])) }
            }
        }
        self.title = title
        if n3 >= 2, n3 <= 129, rows.count == n3 * n3 * n3 {
            size = n3
            // Tables made for another input range are read back to 0…1.
            if lo == SIMD3(repeating: 0) && hi == SIMD3(repeating: 1) { colors = rows; return }
            let r = rows, n = n3, a = lo, b = hi
            colors = CubeFile.build(n) { c in
                let x = CubeFile.place(c, a, b, n)
                let i = SIMD3<Int>(Int(x.x), Int(x.y), Int(x.z)), f = x - SIMD3(Float(i.x), Float(i.y), Float(i.z))
                func at(_ x: Int, _ y: Int, _ z: Int) -> SIMD3<Float> { r[min(x, n - 1) + min(y, n - 1) * n + min(z, n - 1) * n * n] }
                func row(_ y: Int, _ z: Int) -> SIMD3<Float> { at(i.x, y, z) * (1 - f.x) + at(i.x + 1, y, z) * f.x }
                let p = row(i.y, i.z) * (1 - f.y) + row(i.y + 1, i.z) * f.y
                let q = row(i.y, i.z + 1) * (1 - f.y) + row(i.y + 1, i.z + 1) * f.y
                return p * (1 - f.z) + q * f.z
            }
            return
        }
        if n1 >= 2, rows.count == n1 {
            size = 33
            let r = rows, a = lo, b = hi
            colors = CubeFile.build(33) { c in
                let x = CubeFile.place(c, a, b, n1)
                func ch(_ v: Float, _ k: Int) -> Float { let i = min(Int(v), n1 - 1), j = min(i + 1, n1 - 1); return r[i][k] + (r[j][k] - r[i][k]) * (v - Float(i)) }
                return SIMD3(ch(x.x, 0), ch(x.y, 1), ch(x.z, 2))
            }
            return
        }
        throw CommandError("\(name) is not a complete .cube LUT: it announces \(n3 > 0 ? "\(n3)×\(n3)×\(n3)" : "\(n1)") colors and has \(rows.count).")
    }

    /// Where a color falls in a table of `n` steps that covers `a` to `b`.
    private static func place(_ c: SIMD3<Float>, _ a: SIMD3<Float>, _ b: SIMD3<Float>, _ n: Int) -> SIMD3<Float> {
        let x: SIMD3<Float> = (c - a) / (b - a)
        return x.clamped(lowerBound: SIMD3(repeating: 0), upperBound: SIMD3(repeating: 1)) * Float(n - 1)
    }

    private static func build(_ n: Int, _ f: (SIMD3<Float>) -> SIMD3<Float>) -> [SIMD3<Float>] {
        var out: [SIMD3<Float>] = []
        out.reserveCapacity(n * n * n)
        let k = Float(n - 1)
        for b in 0..<n { for g in 0..<n { for r in 0..<n { out.append(f(SIMD3(Float(r) / k, Float(g) / k, Float(b) / k))) } } }
        return out
    }
}

/// An even-looking random tile: white noise, pushed apart again and again until neighbors differ.
enum BlueNoise {
    static let tile: [Float] = {
        let n = 128, count = n * n, r = 4
        var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
        func next() -> Float { seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17; return Float(seed >> 40) / Float(1 << 24) }
        var x = (0..<count).map { _ in next() }
        let bell: [Float] = (-r...r).map { exp(-Float($0 * $0) / (2 * 1.9 * 1.9)) }
        let weights = vDSP.divide(bell, vDSP.sum(bell))
        for _ in 0..<14 {
            // Blurred along its rows, turned over, and the same again. Its edges meet.
            var soft = x
            for _ in 0..<2 {
                var rows = soft
                for j in 0..<n {
                    let row = soft[(j * n)..<((j + 1) * n)], wide = Array(row.suffix(r) + row + row.prefix(r))
                    rows.withUnsafeMutableBufferPointer { vDSP_conv(wide, 1, weights, 1, $0.baseAddress! + j * n, 1, vDSP_Length(n), vDSP_Length(weights.count)) }
                }
                vDSP_mtrans(rows, 1, &soft, 1, vDSP_Length(n), vDSP_Length(n))
            }
            // What stands out most from its surroundings becomes the brightest.
            var order = (0..<count).map { vDSP_Length($0) }
            vDSP_vsorti(vDSP.subtract(x, soft), &order, nil, vDSP_Length(count), 1)
            for (rank, i) in order.enumerated() { x[Int(i)] = (Float(rank) + 0.5) / Float(count) }
        }
        return x
    }()
}
