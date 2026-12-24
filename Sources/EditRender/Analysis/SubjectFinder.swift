import Accelerate
import Compression
import CoreVideo
import EditCore
import Foundation
import Metal
import Vision

/// Finds the person or main subject of a picture with Vision: a mask with soft edges that stays steady from frame to frame.
/// A new frame takes about 20 ms, one it was told to expect a tenth of that, and one it has seen nearly nothing: it keeps the masks of about
/// a minute, so that a part that is played again and again, or changed in other ways, is looked at once. Safe from every thread.
public final class SubjectFinder: SubjectSource, @unchecked Sendable {
    private struct Key: Hashable {
        let identity: Int, width: Int, height: Int
        init(_ f: SourceFrame) { identity = f.identity; width = f.width; height = f.height }
    }

    /// What a frame shows by itself. This takes nearly all of the time, and several can be looked at side by side.
    private struct Sight {
        let look: [UInt8], small: MTLTexture, width: Int, height: Int
        /// The things in it with where they are, and those of them that are the subject unless the frame before says something else.
        var things: (found: VNInstanceMaskObservation, handler: VNImageRequestHandler)?, main = IndexSet()
        var mask: MTLTexture?
    }

    /// A frame somebody will ask for. Whoever comes first looks at it, the other waits.
    private final class Coming: @unchecked Sendable {
        let key: Key
        private let lock = NSLock()
        private var sight: Sight?
        init(_ k: Key) { key = k }
        func sight(_ look: () throws -> Sight) rethrows -> Sight {
            lock.lock(); defer { lock.unlock() }
            if let sight { return sight }
            let s = try look()
            sight = s
            return s
        }
    }

    /// The last frame of a clip: what is still in the same place keeps its mask.
    private struct Past {
        var look: [UInt8], picture: MTLTexture, mask: MTLTexture
        /// Where the subject was, as a small map.
        var place: [Bool]
        /// So many frames without a subject.
        var missing = 0
    }

    /// What is known of a frame: its mask, or neither when it has no subject. The last few masks are ready to use, the others are packed: most
    /// of a mask is all white or all black, so little is left of it.
    private struct Known {
        var ready: MTLTexture?, packed: Packed?
        var bytes: Int { 100 + (ready.map { $0.width * $0.height } ?? 0) + (packed?.data.count ?? 0) }
    }

    /// Longest side of the picture that is looked at, and of the mask.
    private static let longest = 1920
    private static let memory = 96_000_000, ready = 16

    /// `lock` for what is known; `work` for the masks, one frame after the other because each helps the next.
    private let lock = NSLock(), work = NSLock()
    /// Three at a time are twice as fast as one after the other, more bring nothing.
    private let ahead: OperationQueue = { let q = OperationQueue(); q.name = "chimeraedit.subjects"; q.maxConcurrentOperationCount = 3; q.qualityOfService = .userInitiated; return q }()
    private var coming: [Coming] = []
    /// `order`: the oldest first. `fresh`: those that are ready to use.
    private var known: [Key: Known] = [:], order: [Key] = [], fresh: [Key] = [], bytes = 0
    private let packer = DispatchQueue(label: "chimeraedit.subjects.pack", qos: .utility)
    private var past: [Past] = []
    private var tools: Tools?

    public init() {}

    public func subject(of frame: SourceFrame, device: MTLDevice) throws -> MTLTexture? {
        let key = Key(frame)
        if let m = remembered(key, device) { return m }
        work.lock()
        defer { work.unlock() }
        if let m = remembered(key, device) { return m }
        let m = try autoreleasepool {
            let t = try tools(device), c = take(key) ?? Coming(key)
            return try mask(c.sight { try look(frame, t) }, t)
        }
        remember(m, key)
        return m
    }

    public func expect(_ frame: SourceFrame, device: MTLDevice) {
        let c = Coming(Key(frame))
        lock.lock()
        let isNew = known[c.key] == nil && coming.count < 12 && !coming.contains { $0.key == c.key }
        if isNew { coming.append(c) }
        lock.unlock()
        guard isNew else { return }
        ahead.addOperation { [self] in
            lock.lock()
            let isWanted = coming.contains { $0 === c }
            lock.unlock()
            if isWanted { autoreleasepool { _ = try? c.sight { try look(frame, tools(device)) } } }
        }
        // Nobody comes for it when playing stops or jumps, and it holds a large picture.
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 3) { [weak self] in _ = self?.take(c.key) }
    }

    private let heads = FaceFinder()
    public func faces(of frame: SourceFrame, film: FilmPictures?, quick: Bool, device: MTLDevice) throws -> (list: [FacePlace], isSure: Bool) {
        try heads.faces(of: frame, film: film, quick: quick) { [self] f in
            let (w, h) = Self.size(f), (pixels, small) = try tools(device).upright(f, w, h)
            return (pixels, Self.small(small))
        }
    }

    /// The one that was expected, which nobody else gets then.
    private func take(_ k: Key) -> Coming? { lock.lock(); defer { lock.unlock() }; return coming.firstIndex { $0.key == k }.map { coming.remove(at: $0) } }

    private func tools(_ device: MTLDevice) throws -> Tools {
        lock.lock(); defer { lock.unlock() }
        if let tools, tools.device === device { return tools }
        let t = try Tools(device)
        tools = t
        return t
    }

    /// True when the answer for this frame is known, so that asking for it takes no time.
    public func knows(_ frame: SourceFrame) -> Bool { lock.lock(); defer { lock.unlock() }; return known[Key(frame)] != nil }

    /// Nil when it is new, a mask or nil in it when it isn't.
    private func remembered(_ k: Key, _ device: MTLDevice) -> MTLTexture?? {
        lock.lock()
        let there = known[k]
        lock.unlock()
        guard let there else { return nil }
        guard there.ready == nil, let p = there.packed else { return .some(there.ready) }
        guard let t = p.texture(device) else { return nil }
        remember(t, k)
        return t
    }

    private func remember(_ m: MTLTexture?, _ k: Key) {
        lock.lock()
        defer { lock.unlock() }
        if known[k] == nil { order.append(k) }
        change(k) { $0.ready = m }
        if m != nil {
            fresh.append(k)
            if fresh.count > Self.ready { pack(fresh.removeFirst()) }
        }
        while bytes > Self.memory || order.count > 20_000, let old = order.first, old != k {
            order.removeFirst()
            if let gone = known.removeValue(forKey: old) { bytes -= gone.bytes }
        }
    }

    /// (With the lock, like `pack`.)
    private func change(_ k: Key, _ edit: (inout Known) -> Void) {
        var n = known[k] ?? Known()
        bytes -= known[k]?.bytes ?? 0
        edit(&n)
        known[k] = n
        bytes += n.bytes
    }

    private func pack(_ k: Key) {
        guard let t = known[k]?.ready else { return }
        guard known[k]?.packed == nil else { return change(k) { $0.ready = nil } }
        packer.async { [weak self] in
            guard let self, let p = Packed(t) else { return }
            self.lock.lock()
            if self.known[k] != nil { self.change(k) { $0.packed = p; if !self.fresh.contains(k) { $0.ready = nil } } }
            self.lock.unlock()
        }
    }

    private struct Packed {
        let data: Data, width: Int, height: Int

        init?(_ t: MTLTexture) {
            width = t.width; height = t.height
            let n = width * height, room = n + n / 100 + 4096
            let from = UnsafeMutablePointer<UInt8>.allocate(capacity: n), to = UnsafeMutablePointer<UInt8>.allocate(capacity: room)
            defer { from.deallocate(); to.deallocate() }
            t.getBytes(from, bytesPerRow: width, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
            let made = compression_encode_buffer(to, room, from, n, nil, COMPRESSION_LZ4)
            guard made > 0 else { return nil }
            data = Data(bytes: to, count: made)
        }

        func texture(_ device: MTLDevice) -> MTLTexture? {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: width, height: height, mipmapped: false), n = width * height
            d.usage = [.shaderRead, .shaderWrite]
            d.storageMode = .shared
            guard let t = device.makeTexture(descriptor: d) else { return nil }
            let to = UnsafeMutablePointer<UInt8>.allocate(capacity: n)
            defer { to.deallocate() }
            guard data.withUnsafeBytes({ compression_decode_buffer(to, n, $0.bindMemory(to: UInt8.self).baseAddress!, data.count, nil, COMPRESSION_LZ4) }) == n else { return nil }
            t.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: to, bytesPerRow: width)
            return t
        }
    }

    // MARK: Finding

    /// How large a frame is looked at.
    private static func size(_ f: SourceFrame) -> (Int, Int) {
        let shrink = min(1, Double(longest) / Double(max(f.uprightWidth, f.uprightHeight, 1)))
        return (max(16, Int((Double(f.uprightWidth) * shrink).rounded())), max(16, Int((Double(f.uprightHeight) * shrink).rounded())))
    }

    private func look(_ frame: SourceFrame, _ t: Tools) throws -> Sight {
        let (w, h) = Self.size(frame), (pixels, small) = try t.upright(frame, w, h)
        var s = Sight(look: Self.look(small), small: small, width: w, height: h)
        let handler = VNImageRequestHandler(cvPixelBuffer: pixels), things = VNGenerateForegroundInstanceMaskRequest()
        try handler.perform([things])
        if let found = things.results?.first, !found.allInstances.isEmpty {
            s.things = (found, handler)
            s.main = Self.main(found, nil).0
            s.mask = try t.texture(try found.generateScaledMaskForImage(forInstances: s.main, from: handler))
        } else { s.mask = try people(handler, t) }
        return s
    }

    /// The mask of a frame, steadied with the one before.
    private func mask(_ s: Sight, _ t: Tools) throws -> MTLTexture? {
        past.removeAll { $0.mask.device !== t.device }
        // The same shot as before, if a frame looks about the same.
        var before: Past?
        if let (i, d) = past.enumerated().map({ ($0.offset, Self.difference($0.element.look, s.look)) }).min(by: { $0.1 < $1.1 }), d < 15 { before = past.remove(at: i) }
        var raw = s.mask, place = [Bool](repeating: false, count: Self.grid * Self.grid)
        if let (found, handler) = s.things {
            let main: IndexSet
            (main, place) = Self.main(found, before?.place)
            if main != s.main { raw = try t.texture(try found.generateScaledMaskForImage(forInstances: main, from: handler)) }
        }
        // It can be missed for a moment: where nothing changed the mask then goes away softly, or not at all.
        let missing = raw == nil ? (before?.missing ?? 99) + 1 : 0
        guard missing < 6 else { return nil }
        let mask = try t.steady(raw, s.small, before.map { ($0.picture, $0.mask) }, s.width, s.height)
        past.append(Past(look: s.look, picture: s.small, mask: mask, place: raw == nil ? before?.place ?? place : place, missing: missing))
        if past.count > 6 { past.removeFirst() }
        return mask
    }

    /// People who don't stand out as things, in a crowd or far away.
    private func people(_ handler: VNImageRequestHandler, _ t: Tools) throws -> MTLTexture? {
        let r = VNGeneratePersonSegmentationRequest()
        r.outputPixelFormat = kCVPixelFormatType_OneComponent8
        r.qualityLevel = .balanced
        try handler.perform([r])
        guard let quick = r.results?.first?.pixelBuffer, Self.share(quick) > 0.004 else { return nil }
        r.qualityLevel = .accurate
        try handler.perform([r])
        return try (r.results?.first?.pixelBuffer).map(t.texture)
    }

    private static func share(_ b: CVPixelBuffer) -> Double {
        CVPixelBufferLockBaseAddress(b, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        guard let p = CVPixelBufferGetBaseAddress(b)?.assumingMemoryBound(to: UInt8.self) else { return 0 }
        let w = CVPixelBufferGetWidth(b), h = CVPixelBufferGetHeight(b), row = CVPixelBufferGetBytesPerRow(b)
        var n = 0
        for y in stride(from: 0, to: h, by: 4) { for x in stride(from: 0, to: w, by: 4) where p[y * row + x] > 127 { n += 1 } }
        return Double(n * 16) / Double(w * h)
    }

    private static let grid = 128

    /// Which of the things found are the subject: the large ones near the middle. What was part of it before stays longer.
    private static func main(_ o: VNInstanceMaskObservation, _ before: [Bool]?) -> (IndexSet, [Bool]) {
        let b = o.instanceMask
        CVPixelBufferLockBaseAddress(b, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        guard let p = CVPixelBufferGetBaseAddress(b)?.assumingMemoryBound(to: UInt8.self) else { return (o.allInstances, before ?? []) }
        let w = CVPixelBufferGetWidth(b), h = CVPixelBufferGetHeight(b), row = CVPixelBufferGetBytesPerRow(b)
        var labels = [Int](repeating: 0, count: grid * grid), count = [Double](repeating: 0, count: 256), sumX = count, sumY = count, same = count
        for y in 0..<grid { for x in 0..<grid {
            let l = Int(p[(y * h / grid) * row + x * w / grid]), i = y * grid + x
            labels[i] = l
            count[l] += 1; sumX[l] += Double(x); sumY[l] += Double(y)
            if let before, before[i] { same[l] += 1 }
        } }
        func worth(_ l: Int) -> Double {
            guard l > 0, l < 256, count[l] > 0 else { return 0 }
            let half = Double(grid) / 2, dx: Double = sumX[l] / count[l] / half - 1, dy: Double = sumY[l] / count[l] / half - 1
            return count[l] * (1 - 0.4 * min(1, (dx * dx + dy * dy).squareRoot()))
        }
        let best = o.allInstances.map(worth).max() ?? 0
        guard best > 0 else { return (o.allInstances, labels.map { $0 > 0 }) }
        let main = o.allInstances.filteredIndexSet { l in worth(l) >= best * (same[l] > count[l] / 2 ? 0.04 : 0.12) }
        return (main, labels.map { $0 > 0 && main.contains($0) })
    }

    private static func bytes(_ t: MTLTexture) -> [UInt8] {
        var all = [UInt8](repeating: 0, count: t.width * t.height * 4)
        t.getBytes(&all, bytesPerRow: t.width * 4, from: MTLRegionMake2D(0, 0, t.width, t.height), mipmapLevel: 0)
        return all
    }

    private static func small(_ t: MTLTexture) -> SmallPicture {
        var all = bytes(t), gray = [UInt8](repeating: 0, count: t.width * t.height)
        let points = look(t, all), size = (h: vImagePixelCount(t.height), w: vImagePixelCount(t.width))
        all.withUnsafeMutableBytes { a in gray.withUnsafeMutableBytes { g in
            var from = vImage_Buffer(data: a.baseAddress, height: size.h, width: size.w, rowBytes: t.width * 4), to = vImage_Buffer(data: g.baseAddress, height: size.h, width: size.w, rowBytes: t.width)
            _ = vImageMatrixMultiply_ARGB8888ToPlanar8(&from, &to, [54, 183, 19, 0], 256, nil, 0, vImage_Flags(kvImageNoFlags))
        } }
        return SmallPicture(width: t.width, height: t.height, gray: gray, points: points)
    }

    /// The colors of a frame in a few hundred places, to tell shots apart. Averages: of single pixels hardly one stays the same when a camera
    /// shakes in front of leaves or windows, and that is no other shot.
    private static func look(_ t: MTLTexture, _ all: [UInt8]? = nil) -> [UInt8] {
        let w = t.width, h = t.height, all = all ?? bytes(t)
        // (Whole rows at once: one pixel after the other takes a quarter of a second in a build for testing.)
        var row = [Float](repeating: 0, count: w), lines = [Float](repeating: 0, count: 18 * 3 * w), high = [Int](repeating: 0, count: 18)
        all.withUnsafeBufferPointer { a in lines.withUnsafeMutableBufferPointer { l in
            for y in 0..<h {
                let r = y * 18 / h
                high[r] += 1
                for k in 0..<3 {
                    let line = l.baseAddress! + (r * 3 + k) * w
                    vDSP_vfltu8(a.baseAddress! + (y * w * 4 + k), 4, &row, 1, vDSP_Length(w))
                    vDSP_vadd(line, 1, row, 1, line, 1, vDSP_Length(w))
                }
            }
        } }
        return (0..<18 * 32 * 3).map { i in
            let x = i / 3 % 32, r = i / 96, from = (x * w + 31) / 32, to = ((x + 1) * w + 31) / 32, line = (r * 3 + i % 3) * w
            return to > from && high[r] > 0 ? UInt8(Int(vDSP.sum(lines[(line + from)..<(line + to)])) / ((to - from) * high[r])) : 0
        }
    }

    /// 0…255
    static func difference(_ a: [UInt8], _ b: [UInt8]) -> Double {
        var d = 0
        for i in 0..<min(a.count, b.count) { d += abs(Int(a[i]) - Int(b[i])) }
        return Double(d) / Double(max(1, a.count))
    }
}

/// The parts of finding a subject that run on the GPU. Safe from every thread.
private final class Tools: @unchecked Sendable {
    let device: MTLDevice
    private let lock = NSLock()
    private let queue = GPUQueue()
    private let upright, shrink, steady: MTLComputePipelineState
    private var buffers: (width: Int, height: Int, pool: CVPixelBufferPool)?

    private struct Look { var turn = SIMD4<Float>(1, 0, 0, 1), shift = SIMD4<Float>.zero, red = SIMD4<Float>.zero, green = SIMD4<Float>.zero, blue = SIMD4<Float>.zero, form = SIMD4<Int32>.zero }

    init(_ d: MTLDevice) throws {
        let l = try d.makeLibrary(source: Tools.source, options: nil)
        func pipeline(_ n: String) throws -> MTLComputePipelineState {
            guard let f = l.makeFunction(name: n) else { throw CommandError("The shader “\(n)” is missing.") }
            return try d.makeComputePipelineState(function: f)
        }
        device = d
        upright = try pipeline("upright"); shrink = try pipeline("shrink"); steady = try pipeline("steady")
    }

    private func make(_ f: MTLPixelFormat, _ w: Int, _ h: Int) throws -> MTLTexture {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: w, height: h, mipmapped: false)
        d.usage = [.shaderRead, .shaderWrite]
        d.storageMode = .shared
        guard let t = device.makeTexture(descriptor: d) else { throw CommandError("There is no video memory left.") }
        return t
    }

    private func run(_ work: (MTLComputeCommandEncoder) throws -> Void) throws {
        try LostFrame.again {
            guard let c = queue.commands(), let e = c.makeComputeCommandEncoder() else { throw CommandError("The GPU can't be used.") }
            do { try work(e) } catch { e.endEncoding(); throw error }
            e.endEncoding()
            c.commit()
            c.waitUntilCompleted()
            if let l = LostFrame([c], "finding the subject") { throw l }
        }
    }

    private func go(_ e: MTLComputeCommandEncoder, _ p: MTLComputePipelineState, _ t: MTLTexture) {
        e.setComputePipelineState(p)
        e.dispatchThreads(MTLSize(width: t.width, height: t.height, depth: 1), threadsPerThreadgroup: MTLSize(width: p.threadExecutionWidth, height: max(1, p.maxTotalThreadsPerThreadgroup / p.threadExecutionWidth), depth: 1))
    }

    /// The picture as Vision wants it, upright, and a small copy of it.
    func upright(_ f: SourceFrame, _ w: Int, _ h: Int) throws -> (CVPixelBuffer, MTLTexture) {
        lock.lock()
        if buffers?.width != w || buffers?.height != h {
            var p: CVPixelBufferPool?
            CVPixelBufferPoolCreate(nil, nil, [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey: w, kCVPixelBufferHeightKey: h, kCVPixelBufferIOSurfacePropertiesKey: [:], kCVPixelBufferMetalCompatibilityKey: true] as CFDictionary, &p)
            buffers = p.map { (w, h, $0) }
        }
        let pool = buffers?.pool
        lock.unlock()
        var made: CVPixelBuffer?
        if let pool { CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made) }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        d.usage = [.shaderRead, .shaderWrite]
        guard let b = made, let s = CVPixelBufferGetIOSurface(b)?.takeUnretainedValue(), let out = device.makeTexture(descriptor: d, iosurface: s, plane: 0) else { throw CommandError("There is no memory left for a picture.") }
        let small = try make(.rgba8Unorm, max(1, w / 4), max(1, h / 4))

        var u = Look()
        switch ((f.turns % 4) + 4) % 4 {
        case 1: u.turn = SIMD4(0, 1, -1, 0); u.shift = SIMD4(0, 1, 0, 0)
        case 2: u.turn = SIMD4(-1, 0, 0, -1); u.shift = SIMD4(1, 1, 0, 0)
        case 3: u.turn = SIMD4(0, -1, 1, 0); u.shift = SIMD4(1, 0, 0, 0)
        default: break
        }
        if f.mirrored { u.shift.x += u.turn.x; u.shift.y += u.turn.z; u.turn.x = -u.turn.x; u.turn.z = -u.turn.z }
        let first: MTLTexture, second: MTLTexture
        switch f.planes {
        case .rgba(let t): first = t; second = t
        case .yuv(let y, let c):
            first = y; second = c
            u.form.x = 1
            let kr: Float, kb: Float
            switch f.matrix { case .bt601: (kr, kb) = (0.299, 0.114); case .bt709: (kr, kb) = (0.2126, 0.0722); case .bt2020: (kr, kb) = (0.2627, 0.0593) }
            let kg = 1 - kr - kb, a: Float = f.fullRange ? 1 : 255.0 / 219, c: Float = f.fullRange ? 1 : 255.0 / 224
            let low: Float = f.fullRange ? 0 : -16.0 / 219, middle: Float = -128.0 / 255 * c
            let rv: Float = 2 * (1 - kr), bu: Float = 2 * (1 - kb), gu: Float = -bu * kb / kg, gv: Float = -rv * kr / kg
            u.red = SIMD4(a, 0, rv * c, low + rv * middle)
            u.green = SIMD4(a, gu * c, gv * c, low + (gu + gv) * middle)
            u.blue = SIMD4(a, bu * c, 0, low + bu * middle)
        }
        u.form.y = Int32(f.transfer.rawValue)
        u.form.z = Int32(max(1, min(8, (Double(f.uprightWidth) / Double(w) / 2).rounded(.up))))
        try run { e in
            e.setTexture(first, index: 0); e.setTexture(second, index: 1); e.setTexture(out, index: 2)
            e.setBytes(&u, length: MemoryLayout<Look>.stride, index: 0)
            go(e, upright, out)
            e.setTexture(out, index: 0); e.setTexture(small, index: 2)
            go(e, shrink, small)
        }
        return (b, small)
    }

    /// A mask of Vision as a texture. It lies on a buffer that the mask is written to directly: putting it into an ordinary texture takes 4 ms.
    func texture(_ b: CVPixelBuffer) throws -> MTLTexture {
        CVPixelBufferLockBaseAddress(b, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        let w = CVPixelBufferGetWidth(b), h = CVPixelBufferGetHeight(b), row = CVPixelBufferGetBytesPerRow(b)
        guard let p = CVPixelBufferGetBaseAddress(b) else { throw CommandError("The mask can't be read.") }
        let step = max(1, device.minimumLinearTextureAlignment(for: .r8Unorm)), wide = (w + step - 1) / step * step
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: w, height: h, mipmapped: false)
        d.usage = .shaderRead
        d.storageMode = .shared
        guard let memory = device.makeBuffer(length: wide * h, options: .storageModeShared), let t = memory.makeTexture(descriptor: d, offset: 0, bytesPerRow: wide) else { throw CommandError("There is no video memory left.") }
        var from = vImage_Buffer(data: p, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: row)
        var to = vImage_Buffer(data: memory.contents(), height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: wide)
        if CVPixelBufferGetPixelFormatType(b) == kCVPixelFormatType_OneComponent8 { vImageCopyBuffer(&from, &to, 1, vImage_Flags(kvImageNoFlags)) } else {
            vImageConvert_PlanarFtoPlanar8(&from, &to, 1, 0, vImage_Flags(kvImageNoFlags))
        }
        return t
    }

    /// The finished mask: where the picture is as it was in the frame before, most of its mask stays.
    func steady(_ mask: MTLTexture?, _ now: MTLTexture, _ before: (picture: MTLTexture, mask: MTLTexture)?, _ w: Int, _ h: Int) throws -> MTLTexture {
        let out = try make(.r8Unorm, w, h)
        var u = SIMD2<Float>(mask == nil ? 0 : 1, before == nil ? 0 : 0.6)
        try run { e in
            e.setTexture(mask ?? now, index: 0); e.setTexture(now, index: 1); e.setTexture(before?.picture ?? now, index: 2); e.setTexture(before?.mask ?? now, index: 3); e.setTexture(out, index: 4)
            e.setBytes(&u, length: MemoryLayout<SIMD2<Float>>.stride, index: 0)
            go(e, steady, out)
        }
        return out
    }

    private static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct Look { float4 turn, shift, red, green, blue; int4 form; };
    constexpr sampler soft(filter::linear, address::clamp_to_edge);

    kernel void upright(texture2d<float> a [[texture(0)]], texture2d<float> b [[texture(1)]], texture2d<float, access::write> out [[texture(2)]],
                        constant Look& u [[buffer(0)]], uint2 at [[thread_position_in_grid]]) {
        float2 size = float2(out.get_width(), out.get_height());
        int n = u.form.z;
        float3 sum = 0;
        for (int j = 0; j < n; j++) for (int i = 0; i < n; i++) {
            float2 p = (float2(at) + (float2(i, j) + 0.5) / n) / size;
            float2 q = float2(dot(p, u.turn.xy), dot(p, u.turn.zw)) + u.shift.xy;
            if (u.form.x == 1) {
                float4 c = float4(a.sample(soft, q).r, b.sample(soft, q).rg, 1);
                sum += float3(dot(c, u.red), dot(c, u.green), dot(c, u.blue));
            } else sum += a.sample(soft, q).rgb;
        }
        float3 c = saturate(sum / (n * n));
        if (u.form.y == 2) {
            // PQ would look almost black: 250 nits are white here.
            float3 e = pow(c, 1 / 78.84375);
            c = pow(saturate(pow(max(e - 0.8359375, 0) / (18.8515625 - 18.6875 * e), 1 / 0.1593017578125) * 40), 1 / 2.2);
        }
        out.write(float4(c, 1), at);
    }

    kernel void shrink(texture2d<float> a [[texture(0)]], texture2d<float, access::write> out [[texture(2)]], uint2 at [[thread_position_in_grid]]) {
        float2 size = float2(out.get_width(), out.get_height()), p = (float2(at) + 0.5) / size, d = 0.25 / size;
        out.write((a.sample(soft, p - d) + a.sample(soft, p + d) + a.sample(soft, p + float2(d.x, -d.y)) + a.sample(soft, p + float2(-d.x, d.y))) / 4, at);
    }

    kernel void steady(texture2d<float> mask [[texture(0)]], texture2d<float> now [[texture(1)]], texture2d<float> before [[texture(2)]], texture2d<float> beforeMask [[texture(3)]],
                       texture2d<float, access::write> out [[texture(4)]], constant float2& u [[buffer(0)]], uint2 at [[thread_position_in_grid]]) {
        float2 p = (float2(at) + 0.5) / float2(out.get_width(), out.get_height());
        float m = u.x > 0 ? mask.sample(soft, p).r : 0;
        if (u.y > 0) {
            float3 d = abs(now.sample(soft, p).rgb - before.sample(soft, p).rgb);
            float far = max3(d.r, d.g, d.b) / 0.012;
            m = mix(m, beforeMask.sample(soft, p).r, u.y * exp(-far * far));
        }
        out.write(float4(m), at);
    }
    """
}
