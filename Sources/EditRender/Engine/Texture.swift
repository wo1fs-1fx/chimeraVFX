import EditCore
import Foundation
import Metal

/// A texture from a pool; it goes back when the last reference is gone. Commands of one renderer run in
/// order on one queue, so it is safe to hand it out again right away.
public final class Tex: @unchecked Sendable {
    public let mtl: MTLTexture
    private weak var pool: TexturePool?
    private let key: Int

    init(_ t: MTLTexture, pool: TexturePool? = nil, key: Int = 0) { mtl = t; self.pool = pool; self.key = key }
    deinit { pool?.give(mtl, key, bytes) }

    public var width: Int { mtl.width }
    public var height: Int { mtl.height }
    var bytes: Int { mtl.width * mtl.height * (mtl.pixelFormat == .rgba16Float ? 8 : (mtl.pixelFormat == .r8Unorm ? 1 : (mtl.pixelFormat == .rgba32Float ? 16 : 4))) * (mtl.mipmapLevelCount > 1 ? 4 : 3) / 3 }
}

/// Textures to use again. Their sizes change while a window is resized or something grows, so what isn't needed any more is let go.
final class TexturePool: @unchecked Sendable {
    private struct Free { let texture: MTLTexture, key: Int, bytes: Int, frame: Int }
    private let device: MTLDevice
    private let lock = NSLock()
    /// What nobody uses now, the longest unused first.
    private var free: [Free] = []
    private var bytes = 0
    private var frame = 0
    private var watched = false
    /// See `RenderEngine.passes`.
    var passes = false
    private var short = false
    /// For tests: there is no memory for pictures of a size it says yes to.
    var isFull: ((_ width: Int, _ height: Int) -> Bool)?
    /// For tests: every picture is a new one then and gets something in it here, as what is used again has. Nothing may show it.
    var dirt: ((MTLTexture) -> Void)?
    /// How much may lie around besides what the last frames used.
    private let limit = max(128, min(768, Int(ProcessInfo.processInfo.physicalMemory / 1_048_576 / 48))) * 1_048_576

    init(_ d: MTLDevice) { device = d }

    func take(_ w: Int, _ h: Int, _ format: MTLPixelFormat = .rgba16Float, mips: Bool = false) -> Tex {
        let w = max(1, min(16384, w)), h = max(1, min(16384, h))
        if let dirt, let t = make(w, h, format, mips) { dirt(t); return Tex(t) }
        var key = Hasher()
        key.combine(w); key.combine(h); key.combine(format.rawValue); key.combine(mips)
        let k = key.finalize()
        lock.lock()
        if let i = free.lastIndex(where: { $0.key == k }) {
            let f = free.remove(at: i)
            bytes -= f.bytes
            lock.unlock()
            return Tex(f.texture, pool: self, key: k)
        }
        lock.unlock()
        if let t = make(w, h, format, mips) { return Tex(t, pool: self, key: k) }
        // Out of memory: once more without what lies around. If that doesn't help either, the frame is given up.
        drain()
        if let t = make(w, h, format, mips) { return Tex(t, pool: self, key: k) }
        lock.lock(); short = true; lock.unlock()
        guard let t = make(1, 1, format, false) else { fatalError("out of memory for a \(w)×\(h) picture") }
        return Tex(t)
    }

    private func make(_ w: Int, _ h: Int, _ format: MTLPixelFormat, _ mips: Bool) -> MTLTexture? {
        if isFull?(w, h) ?? false { return nil }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: w, height: h, mipmapped: mips)
        d.usage = [.renderTarget, .shaderRead, .shaderWrite]
        d.storageMode = .shared
        return device.makeTexture(descriptor: d)
    }

    /// Memory for numbers. nil when there is none: the frame is given up then, too.
    func numbers(_ length: Int, _ options: MTLResourceOptions) -> MTLBuffer? {
        if !(isFull?(length, 1) ?? false), let b = device.makeBuffer(length: length, options: options) { return b }
        lock.lock(); short = true; lock.unlock()
        return nil
    }

    fileprivate func give(_ t: MTLTexture, _ key: Int, _ size: Int) {
        lock.lock(); defer { lock.unlock() }
        free.append(Free(texture: t, key: key, bytes: size, frame: frame))
        bytes += size
        trim()
    }

    /// Called for every frame. A few seconds after the last one, everything that lies around is let go.
    func tick() {
        lock.lock(); defer { lock.unlock() }
        frame += 1
        trim()
        if !watched { watched = true; watch(frame) }
    }

    private func watch(_ last: Int) {
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 4) { [weak self] in
            guard let self else { return }
            lock.lock(); defer { lock.unlock() }
            if frame != last { return watch(frame) }
            watched = false
            free = []; bytes = 0
        }
    }

    /// With the lock held.
    private func trim() {
        while let f = free.first, frame - f.frame > (passes ? 4 : 60) || (bytes > limit && frame - f.frame > 2) { bytes -= f.bytes; free.removeFirst() }
    }

    func drain() { lock.lock(); free = []; bytes = 0; lock.unlock() }

    /// A step couldn't be sent to the graphics processor. What it should have drawn on still shows something old, so the frame is given up.
    func miss() { lock.lock(); short = true; lock.unlock() }

    /// Whether there wasn't enough memory for a picture since this was asked last.
    func ranOut() -> Bool { lock.lock(); defer { short = false; lock.unlock() }; return short }

    /// Bytes nobody uses now, for tests.
    var idle: Int { lock.lock(); defer { lock.unlock() }; return bytes }
}

/// A clip's picture on its way through the engine: premultiplied, gamma-encoded color, with clear room around it when effects need it.
public struct Picture: @unchecked Sendable {
    public var tex: Tex
    /// The picture's own size in pixels, without the margin.
    public var width: Int
    public var height: Int
    /// Clear pixels on every side.
    public var margin: Int
    /// How many of them, on the outside, are only there to make a round number: nothing reaches into them.
    var slack = 0
    /// Pixels of this render per composition pixel.
    public var scale: Double

    public init(tex: Tex, width: Int, height: Int, margin: Int = 0, scale: Double = 1) {
        self.tex = tex; self.width = width; self.height = height; self.margin = margin; self.scale = scale
    }

    /// Where the picture lies in its texture: origin and size, 0…1.
    var pad: SIMD4<Float> {
        let w = Float(width + 2 * margin), h = Float(height + 2 * margin), m = Float(margin)
        return SIMD4(m / w, m / h, Float(width) / w, Float(height) / h)
    }
}
