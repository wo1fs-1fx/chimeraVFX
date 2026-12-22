import CoreVideo
import Foundation
import ImageIO
import QuartzCore
import VFXCore

/// An image file: a photo, a graphic, or an animation (GIF, APNG, WebP, HEICS).
struct ImageFile: @unchecked Sendable {
    let source: CGImageSource
    /// What ImageIO calls the format, like "public.jpeg".
    let type: String
    /// Upright.
    let width: Int
    let height: Int
    let hasAlpha: Bool
    /// More than 8 bits per color.
    let isDeep: Bool
    /// How long each picture of an animation stays, in seconds. Empty for a still one.
    let delays: [Double]
    private let main: Int

    var isAnimated: Bool { delays.count > 1 }
    /// False when a part is missing.
    var isWhole: Bool { ![.statusUnexpectedEOF, .statusInvalidData, .statusReadingHeader].contains(CGImageSourceGetStatusAtIndex(source, main)) }
    var longSide: Int { max(width, height) }

    init?(_ url: URL) {
        guard let s = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary), let t = CGImageSourceGetType(s) as String?, CGImageSourceGetCount(s) > 0 else { return nil }
        let main = CGImageSourceGetPrimaryImageIndex(s)
        guard let p = CGImageSourceCopyPropertiesAtIndex(s, main, nil) as? [CFString: Any],
              let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int, w > 0, h > 0 else { return nil }
        source = s
        type = t
        self.main = main
        let lying = (p[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
        width = lying ? h : w
        height = lying ? w : h
        hasAlpha = p[kCGImagePropertyHasAlpha] as? Bool ?? false
        isDeep = (p[kCGImagePropertyDepth] as? Int ?? 8) > 8
        delays = ImageFile.delays(s, t)
    }

    private static let animations: [String: (CFString, CFString, CFString)] = [
        "com.compuserve.gif": (kCGImagePropertyGIFDictionary, kCGImagePropertyGIFUnclampedDelayTime, kCGImagePropertyGIFDelayTime),
        "public.png": (kCGImagePropertyPNGDictionary, kCGImagePropertyAPNGUnclampedDelayTime, kCGImagePropertyAPNGDelayTime),
        "org.webmproject.webp": (kCGImagePropertyWebPDictionary, kCGImagePropertyWebPUnclampedDelayTime, kCGImagePropertyWebPDelayTime),
        "public.heics": (kCGImagePropertyHEICSDictionary, kCGImagePropertyHEICSUnclampedDelayTime, kCGImagePropertyHEICSDelayTime),
    ]

    private static func delays(_ s: CGImageSource, _ type: String) -> [Double] {
        let count = CGImageSourceGetCount(s)
        guard count > 1, let (group, exact, rounded) = animations[type] else { return [] }
        return (0..<count).map { i in
            let p = (CGImageSourceCopyPropertiesAtIndex(s, i, nil) as? [CFString: Any])?[group] as? [CFString: Any]
            let d = p?[exact] as? Double ?? p?[rounded] as? Double ?? 0
            // Files that ask for the impossible are shown at 10 pictures a second everywhere.
            return d > 0.0105 ? d : 0.1
        }
    }

    // MARK: Decoding

    /// The size to decode at: steps, so that a picture that changes its size isn't decoded for every frame.
    func step(for wanted: Int) -> Int {
        let largest = min(longSide, 8192)
        return [512, 1024, 2048, 4096].first { $0 >= wanted && $0 < largest } ?? largest
    }

    /// The image with a long side of `size`: upright, in the renderer's colors.
    func picture(_ size: Int) -> CVPixelBuffer? {
        let how: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: size,
                                    kCGImageSourceShouldCache: false, kCGImageSourceShouldCacheImmediately: false]
        return CGImageSourceCreateThumbnailAtIndex(source, main, how as CFDictionary).flatMap { ImageFile.draw($0, isDeep: isDeep) }
    }

    /// One picture of an animation.
    func picture(at i: Int) -> CVPixelBuffer? { CGImageSourceCreateImageAtIndex(source, i, [kCGImageSourceShouldCache: false] as CFDictionary).flatMap { ImageFile.draw($0, isDeep: isDeep) } }

    /// A picture of a video that is stored as a whole image file. Its colors are taken as they are: they are meant like those of other videos.
    static func picture(from data: Data) -> CVPixelBuffer? {
        guard let s = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary), CGImageSourceGetCount(s) > 0,
              let image = CGImageSourceCreateImageAtIndex(s, 0, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return draw(image.colorSpace?.model == .rgb ? image.copy(colorSpace: RenderEngine.colorSpace) ?? image : image, isDeep: image.bitsPerComponent > 8)
    }

    /// A small, upright copy.
    func thumbnail(_ i: Int, height wanted: Int) -> CGImage? {
        let size = Double(longSide) * min(1, Double(wanted) / Double(height))
        let how: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: max(1, Int(size.rounded())), kCGImageSourceShouldCache: false]
        return CGImageSourceCreateThumbnailAtIndex(source, isAnimated ? i : main, how as CFDictionary)
    }

    private static func draw(_ image: CGImage, isDeep: Bool) -> CVPixelBuffer? {
        let w = image.width, h = image.height
        // Twice the memory for smooth gradients is worth it, up to a point.
        let deep = isDeep && max(w, h) <= 4096
        let wanted: [CFString: Any] = [kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any], kCVPixelBufferMetalCompatibilityKey: true]
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, w, h, deep ? kCVPixelFormatType_64RGBAHalf : kCVPixelFormatType_32BGRA, wanted as CFDictionary, &made)
        guard let b = made, CVPixelBufferLockBaseAddress(b, []) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(b, []) }
        let info = deep ? CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder16Little.rawValue
            : CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let c = CGContext(data: CVPixelBufferGetBaseAddress(b), width: w, height: h, bitsPerComponent: deep ? 16 : 8, bytesPerRow: CVPixelBufferGetBytesPerRow(b), space: RenderEngine.colorSpace, bitmapInfo: info) else { return nil }
        c.setBlendMode(.copy)
        c.interpolationQuality = .none
        c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return b
    }

    // MARK: Animations

    /// When each picture is shown.
    var table: FrameTable {
        let scale = 10_000.0
        var stamps: [Int64] = [], t = 0.0
        for d in delays { stamps.append(Int64((t * scale).rounded())); t += d }
        // Pictures build on the ones before, and ImageIO starts at the beginning whenever it doesn't go on where it was. Going back
        // in groups makes that rare.
        return FrameTable(stamps: stamps, scale: scale, starts: stride(from: 0, to: stamps.count, by: 16).map { Int32($0) }, edits: [.init(source: 0, length: t, start: 0)])
    }

    /// The animation as a moving picture, like a video.
    func footage(seed: Int) -> Footage? {
        let t = table
        guard t.count > 0 else { return nil }
        return Footage(table: t, colors: .ours, hasAlpha: hasAlpha, seed: seed) { footage, viewer, _ in AnimationDecoder(footage, viewer: viewer, file: self) }
    }
}

private final class AnimationDecoder: Decoder, @unchecked Sendable {
    private let file: ImageFile
    init(_ footage: Footage, viewer: ID, file: ImageFile) { self.file = file; super.init(footage, viewer: viewer) }
    override func feed(_ job: Job) { arrived(job, file.picture(at: job.sample)) }
}

/// An image in use, decoded about as large as it is needed.
final class Still: FrameOwner, @unchecked Sendable {
    private let file: ImageFile
    private let seed: Int
    private let store = FrameStore.shared
    private var id = 0
    /// Held while decoding: whoever needs the same picture waits for it instead of making it again.
    private let work = NSLock()
    // Only with the store's lock held:
    private var used = CACurrentMediaTime()
    private var unreadable = false, hasEnded = false
    private var isMaking = false

    init(_ file: ImageFile, seed: Int) {
        self.file = file
        self.seed = seed
        store.lock.lock()
        id = store.join(self)
        store.lock.unlock()
    }

    deinit { let store = store, id = id; DispatchQueue.global(qos: .utility).async { store.lock.lock(); store.leave(id); store.lock.unlock() } }

    func close() { store.lock.lock(); hasEnded = true; store.leave(id); store.lock.unlock() }
    var isClosed: Bool { store.lock.lock(); defer { store.lock.unlock() }; return hasEnded }

    /// The image with at least this many pixels along its long side, as far as it has them.
    /// - Parameter tell: given while scrubbing. A smaller one is fine then, and this is called when the right one is there.
    func frame(longSide: Int, tell: (@Sendable () -> Void)? = nil) -> SourceFrame? {
        let size = file.step(for: longSide)
        if let f = atHand(size) { return source(f) }
        if let tell, let small = atHand(1) {
            store.lock.lock(); defer { store.lock.unlock() }
            if !isMaking {
                isMaking = true
                DispatchQueue.global(qos: .userInitiated).async { [weak self] in self?.make(size); tell() }
            }
            var s = source(small)
            s?.isStandIn = true
            return s
        }
        return make(size).flatMap { source($0) }
    }

    /// Gets ready to show it soon, without waiting.
    func prepare(longSide: Int) {
        let size = file.step(for: longSide)
        guard atHand(size) == nil else { return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in self?.make(size) }
    }

    private func atHand(_ size: Int) -> (size: Int, frame: DecodedFrame)? {
        store.lock.lock(); defer { store.lock.unlock() }
        used = CACurrentMediaTime()
        return store.all(of: id).filter { $0.key >= size }.min { $0.key < $1.key }.map { ($0.key, $0.value) }
    }

    @discardableResult
    private func make(_ size: Int) -> (size: Int, frame: DecodedFrame)? {
        work.lock(); defer { work.unlock() }
        if let f = atHand(size) { return f }
        store.lock.lock()
        let skip = unreadable || hasEnded
        store.lock.unlock()
        let f = skip ? nil : file.picture(size).map { DecodedFrame($0) }
        store.lock.lock(); defer { store.lock.unlock() }
        isMaking = false
        guard let f else { unreadable = true; return nil }
        // A larger one does for all.
        for old in store.all(of: id).keys where old < size { store.remove(id, old) }
        store.put(id, size, f)
        return (size, f)
    }

    private func source(_ f: (size: Int, frame: DecodedFrame)) -> SourceFrame? {
        var h = Hasher()
        h.combine(seed); h.combine(f.size)
        var s = f.frame.source(.ours, identity: h.finalize())
        s?.hasAlpha = file.hasAlpha
        return s
    }

    func wait(for size: Int, now: Double) -> Double { now - used }
}
