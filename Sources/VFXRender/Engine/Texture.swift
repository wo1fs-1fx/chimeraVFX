import Foundation
import Metal
import VFXCore

/// A texture from a pool; it goes back when the last reference is gone. Commands of one renderer run in
/// order on one queue, so it is safe to hand it out again right away.
public final class Tex: @unchecked Sendable {
    public let mtl: MTLTexture
    private weak var pool: TexturePool?
    private let key: Int

    init(_ t: MTLTexture, pool: TexturePool? = nil, key: Int = 0) { mtl = t; self.pool = pool; self.key = key }
    deinit { pool?.give(mtl, key) }

    public var width: Int { mtl.width }
    public var height: Int { mtl.height }
    var bytes: Int { mtl.width * mtl.height * (mtl.pixelFormat == .rgba16Float ? 8 : (mtl.pixelFormat == .r8Unorm ? 1 : (mtl.pixelFormat == .rgba32Float ? 16 : 4))) }
}

final class TexturePool: @unchecked Sendable {
    private let device: MTLDevice
    private let lock = NSLock()
    private var free: [Int: [(MTLTexture, Int)]] = [:]
    private var clock = 0

    init(_ d: MTLDevice) { device = d }

    func take(_ w: Int, _ h: Int, _ format: MTLPixelFormat = .rgba16Float, mips: Bool = false) -> Tex {
        let w = max(1, min(16384, w)), h = max(1, min(16384, h))
        var key = Hasher()
        key.combine(w); key.combine(h); key.combine(format.rawValue); key.combine(mips)
        let k = key.finalize()
        lock.lock()
        clock += 1
        if let t = free[k]?.popLast() { lock.unlock(); return Tex(t.0, pool: self, key: k) }
        lock.unlock()
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: w, height: h, mipmapped: mips)
        d.usage = [.renderTarget, .shaderRead, .shaderWrite]
        d.storageMode = .shared
        guard let t = device.makeTexture(descriptor: d) else { fatalError("out of memory for a \(w)×\(h) picture") }
        return Tex(t, pool: self, key: k)
    }

    fileprivate func give(_ t: MTLTexture, _ key: Int) {
        lock.lock(); defer { lock.unlock() }
        free[key, default: []].append((t, clock))
        // Sizes that haven't been asked for in a while are let go.
        if clock % 256 == 0 { for k in free.keys { free[k]?.removeAll { clock - $0.1 > 1500 }; if free[k]?.isEmpty == true { free[k] = nil } } }
    }

    func drain() { lock.lock(); free = [:]; lock.unlock() }
}

/// A clip's picture on its way through the engine: premultiplied, gamma-encoded color, with clear room around it when effects need it.
public struct Picture: @unchecked Sendable {
    public var tex: Tex
    /// The picture's own size in pixels, without the margin.
    public var width: Int
    public var height: Int
    /// Clear pixels on every side.
    public var margin: Int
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
