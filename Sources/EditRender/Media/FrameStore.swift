import CoreVideo
import EditCore
import Foundation
import Metal
import QuartzCore

/// A decoded picture, and the textures that look at its memory (nothing is copied).
final class DecodedFrame: @unchecked Sendable {
    let pixels: CVPixelBuffer
    let bytes: Int
    /// Decoded for somebody who wants single pictures, and when it was wanted last. (Only with the store's lock held.)
    var isSingle = false, turn = 0
    private let lock = NSLock()
    private var views: [CVMetalTexture] = []

    init(_ pixels: CVPixelBuffer) { self.pixels = pixels; bytes = CVPixelBufferGetDataSize(pixels) }

    var width: Int { CVPixelBufferGetWidth(pixels) }
    var height: Int { CVPixelBufferGetHeight(pixels) }

    /// How a pixel format is laid out for the GPU.
    struct Layout {
        var planes: [MTLPixelFormat]
        var tenBit = false
        var fullRange = false
    }

    static func layout(_ format: OSType) -> Layout? {
        let eight: [MTLPixelFormat] = [.r8Unorm, .rg8Unorm], sixteen: [MTLPixelFormat] = [.r16Unorm, .rg16Unorm]
        switch format {
        case kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_422YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_444YpCbCr8BiPlanarVideoRange: return Layout(planes: eight)
        case kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, kCVPixelFormatType_422YpCbCr8BiPlanarFullRange, kCVPixelFormatType_444YpCbCr8BiPlanarFullRange: return Layout(planes: eight, fullRange: true)
        // The 16-bit formats of ProRes read the same way: ten bits on top, finer steps below.
        case kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange, kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange, kCVPixelFormatType_444YpCbCr10BiPlanarVideoRange,
             kCVPixelFormatType_422YpCbCr16BiPlanarVideoRange, kCVPixelFormatType_444YpCbCr16BiPlanarVideoRange: return Layout(planes: sixteen, tenBit: true)
        case kCVPixelFormatType_420YpCbCr10BiPlanarFullRange, kCVPixelFormatType_422YpCbCr10BiPlanarFullRange, kCVPixelFormatType_444YpCbCr10BiPlanarFullRange: return Layout(planes: sixteen, tenBit: true, fullRange: true)
        case kCVPixelFormatType_32BGRA: return Layout(planes: [.bgra8Unorm])
        case kCVPixelFormatType_64RGBAHalf: return Layout(planes: [.rgba16Float])
        default: return nil
        }
    }

    private static let textures: CVMetalTextureCache? = {
        var c: CVMetalTextureCache?
        CVMetalTextureCacheCreate(nil, nil, GPU.shared.device, nil, &c)
        return c
    }()
    private static let textureLock = NSLock()

    /// Lets go of textures whose pictures are gone.
    static func flush() { textureLock.lock(); defer { textureLock.unlock() }; if let c = textures { CVMetalTextureCacheFlush(c, 0) } }

    /// Where a picture's color samples sit. Video that doesn't say has them at the left, as the standards want it.
    static func colorOffset(_ b: CVPixelBuffer) -> Vec2 {
        guard CVPixelBufferGetPlaneCount(b) == 2 else { return .zero }
        var at = Vec2(-0.5, 0)
        if let place = CVBufferCopyAttachment(b, kCVImageBufferChromaLocationTopFieldKey, nil) as? String {
            if [kCVImageBufferChromaLocation_Center, kCVImageBufferChromaLocation_Top, kCVImageBufferChromaLocation_Bottom].contains(place as CFString) { at.x = 0 }
            if [kCVImageBufferChromaLocation_TopLeft, kCVImageBufferChromaLocation_Top, kCVImageBufferChromaLocation_DV420].contains(place as CFString) { at.y = -0.5 }
            if [kCVImageBufferChromaLocation_BottomLeft, kCVImageBufferChromaLocation_Bottom].contains(place as CFString) { at.y = 0.5 }
        }
        if CVPixelBufferGetWidthOfPlane(b, 1) == CVPixelBufferGetWidthOfPlane(b, 0) { at.x = 0 }
        if CVPixelBufferGetHeightOfPlane(b, 1) == CVPixelBufferGetHeightOfPlane(b, 0) { at.y = 0 }
        return at
    }

    /// The picture for the renderer. nil when there is no memory for the textures.
    func source(_ colors: ColorInfo, identity: Int) -> SourceFrame? {
        guard let layout = DecodedFrame.layout(CVPixelBufferGetPixelFormatType(pixels)) else { return nil }
        lock.lock(); defer { lock.unlock() }
        if views.isEmpty {
            for (i, format) in layout.planes.enumerated() {
                let planar = layout.planes.count > 1
                let w = planar ? CVPixelBufferGetWidthOfPlane(pixels, i) : width, h = planar ? CVPixelBufferGetHeightOfPlane(pixels, i) : height
                var view: CVMetalTexture?
                DecodedFrame.textureLock.lock()
                if let cache = DecodedFrame.textures { CVMetalTextureCacheCreateTextureFromImage(nil, cache, pixels, nil, format, w, h, i, &view) }
                DecodedFrame.textureLock.unlock()
                guard let view else { views = []; return nil }
                views.append(view)
            }
        }
        let t = views.compactMap { CVMetalTextureGetTexture($0) }
        guard t.count == layout.planes.count else { return nil }
        var f = SourceFrame(planes: t.count == 1 ? .rgba(t[0]) : .yuv(luma: t[0], chroma: t[1]), width: width, height: height, identity: identity)
        f.matrix = colors.matrix
        f.primaries = colors.primaries
        f.transfer = colors.transfer
        f.fullRange = layout.fullRange
        f.tenBit = layout.tenBit
        f.colorOffset = DecodedFrame.colorOffset(pixels)
        f.isInterlaced = CVBufferCopyAttachment(pixels, kCVImageBufferFieldCountKey, nil) as? Int == 2
        f.owner = self
        f.pixels = pixels
        return f
    }
}

/// Something that keeps pictures in the store and knows how soon each is needed again.
protocol FrameOwner: AnyObject {
    /// Seconds until a picture is likely to be shown (again): the largest go first when memory is short.
    func wait(for index: Int, now: Double) -> Double
}

/// The decoded pictures of all open files, kept within a limit. Everybody in this process shares it.
final class FrameStore: @unchecked Sendable {
    static let shared = FrameStore()

    /// Guards the pictures, and everything decoders and those who wait for them share. Signalled when a picture arrives.
    let lock = NSCondition()
    // All below only with the lock held.
    private var frames: [Int: [Int: DecodedFrame]] = [:]
    private var owners: [Int: Weak] = [:]
    private var lastID = 0
    private(set) var bytes = 0
    /// How much may be kept, and how much of that while the Mac is short of memory.
    var most = FrameStore.usualLimit
    /// See `MediaPool.sparing`.
    private(set) var sparing = false
    /// Thrift has cost time: something was decoded again that would still be here with the usual limit. So that one counts until all decoders are done.
    private var isShort = false
    /// How much ever came in, in bytes, and how much it was when a picture was thrown out for want of room.
    private(set) var poured = 0
    private var thrown: [Int: [Int: Int]] = [:]
    private var squeeze = (share: 1.0, until: 0.0)
    private var pressure: DispatchSourceMemoryPressure?
    private var crowd = (count: 1, room: 0, at: 0.0)
    private var willTidy = false
    /// The Mac's video hardware didn't answer lately: new decoders do without it until then, and nobody tries it again before `nextTrial`.
    var hardwareRests = 0.0, nextTrial = 0.0

    /// Counts the single pictures that were finished.
    private(set) var turn = 0
    /// A single picture is finished: of what was decoded for such, only what this one shows stays, in case it is asked for again, and what the next may show.
    func settle() {
        lock.lock()
        for (owner, own) in frames {
            let film = owners[owner]?.it as? Footage
            for (i, f) in own where f.isSingle && f.turn < turn && film?.isRecalled(i) != true { remove(owner, i) }
        }
        // (And decoders that neither it nor the one before it needed: each holds up to 200 MB.)
        for f in footage { for d in f.decoders where d.single && d.asked.isEmpty && d.turn < turn - 1 { f.end(d) } }
        turn += 1
        lock.unlock()
        DecodedFrame.flush()
    }

    private struct Weak { weak var it: FrameOwner? }

    /// A thirtieth of the Mac's memory: 1.2 GB with 36 GB, about 550 MB with 16.
    static let usualLimit = min(2 << 30, max(256 << 20, Int(ProcessInfo.processInfo.physicalMemory / 32)))

    private init() {
        let p = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .global(qos: .utility))
        p.setEventHandler { [weak self] in self?.relieve(p.data.contains(.critical) ? 0.1 : 0.3) }
        p.activate()
        pressure = p
    }

    var limit: Int {
        let usual = CACurrentMediaTime() < squeeze.until ? Int(Double(most) * squeeze.share) : most
        guard sparing else { return usual }
        // (Decoders that are at work together need a few pictures each, or they decode the same ones again and again.)
        // In thrift that is as little as they can do with, also when the Mac is short of memory: they hold much more themselves, for as long as it takes.
        let least = min(most, max(256 << 20, working.room))
        return isShort ? max(least, usual) : least
    }

    /// The decoders make do with what they need. When that is more than there is, or wasn't enough, they share as if somebody watched.
    var isLean: Bool { sparing && !isShort && working.room <= most }

    /// This is decoded now. (An effect that shows a second of the past in every picture would have half of a film decoded for each, when there is no room for a second.)
    func decodes(_ owner: Int, _ index: Int) {
        guard sparing, !isShort, let then = thrown[owner]?[index], poured - then < most else { return }
        isShort = true
        thrown = [:]
    }
    private func throwOut(_ owner: Int, _ index: Int) {
        if sparing, !isShort { thrown[owner, default: [:]][index] = poured }
        remove(owner, index)
    }
    /// The next work begins in thrift again.
    private func calm() { if isShort || !thrown.isEmpty, decoderCount == 0 { isShort = false; thrown = [:] } }

    func join(_ owner: FrameOwner) -> Int { lastID += 1; owners[lastID] = Weak(it: owner); return lastID }

    func leave(_ owner: Int) {
        owners[owner] = nil
        thrown[owner] = nil
        if let gone = frames.removeValue(forKey: owner) { bytes -= gone.values.reduce(0) { $0 + $1.bytes } }
    }

    subscript(owner: Int, index: Int) -> DecodedFrame? { frames[owner]?[index] }
    func all(of owner: Int) -> [Int: DecodedFrame] { frames[owner] ?? [:] }

    func put(_ owner: Int, _ index: Int, _ f: DecodedFrame) {
        guard owners[owner] != nil, frames[owner]?[index] == nil else { return }
        frames[owner, default: [:]][index] = f
        bytes += f.bytes
        poured += f.bytes
        trim()
        tidyLater()
    }

    func remove(_ owner: Int, _ index: Int) { if let f = frames[owner]?.removeValue(forKey: index) { bytes -= f.bytes } }

    /// Makes room: what is needed last goes first, a little more than necessary so that this doesn't run for every picture.
    /// What is on screen stays, even when that is more than the limit.
    private func trim() {
        let limit = self.limit
        guard bytes > limit else { return }
        for e in waits() where e.wait > 0.05 {
            guard bytes > limit - limit / 16 else { break }
            throwOut(e.owner, e.index)
        }
    }

    /// All pictures, the one needed last first.
    private func waits() -> [(owner: Int, index: Int, wait: Double)] {
        let now = CACurrentMediaTime()
        var list: [(owner: Int, index: Int, wait: Double)] = []
        for (id, own) in frames {
            let o = owners[id]?.it
            for i in own.keys { list.append((id, i, o?.wait(for: i, now: now) ?? .infinity)) }
        }
        return list.sorted { $0.wait > $1.wait }
    }

    // MARK: Decoders

    private var footage: [Footage] { owners.values.compactMap { $0.it as? Footage } }

    /// Counts how often a decoder was asked for a picture, and how many samples decoders are done with.
    var looked = 0, arrivals = 0
    var decoderCount: Int { footage.reduce(0) { $0 + $1.decoders.count } }

    /// How many decoders are at work now, and the memory they need in all.
    private var working: (count: Int, room: Int) {
        let now = CACurrentMediaTime()
        if now - crowd.at > 0.1 {
            let all = footage.flatMap(\.decoders).filter { $0.isAtWork(now) }, room = all.reduce(0) { $0 + $1.room }, shared = footage.map(\.between), more = shared.reduce(0) { $0 + $1.bytes }
            // (Between clips that go equally fast a part of it is of no use: then each has to decode all of it by itself. For others it is worth all there is.)
            crowd = (max(1, all.count), room + more <= most || shared.contains { $0.bytes > 0 && !$0.isAll } ? room + more : room, now)
        }
        return (crowd.count, crowd.room)
    }

    /// One of them needs more than before, or less.
    func needsChanged() { crowd.at = 0 }

    /// The part of the memory that a decoder can count on. They share it evenly, or by what each needs when only that much is there.
    func share(of d: Decoder) -> Int { isLean ? Int(Double(limit) * Double(d.room) / Double(max(d.room, working.room))) : limit / working.count }

    /// Ends the decoder that has been idle longest, unless all are in use.
    @discardableResult
    func closeOldest(idle: Double = 0.5) -> Bool {
        let now = CACurrentMediaTime()
        let all = footage.flatMap { f in f.decoders.filter { $0.asked.isEmpty && now - $0.used > idle }.map { (f, $0) } }
        guard let oldest = all.min(by: { $0.1.used < $1.1.used }) else { return false }
        oldest.0.end(oldest.1)
        return true
    }

    /// (A command that shows no pictures doesn't wake up the graphics processor for this.)
    func spare(_ on: Bool) {
        lock.lock()
        let less = on && !sparing && holds
        sparing = on
        lock.unlock()
        if less { tidy() }
    }
    private var holds: Bool { bytes > 0 || footage.contains { !$0.decoders.isEmpty } }

    /// Ends the decoders of clips that are over.
    func end(_ viewers: Set<ID>) {
        lock.lock(); defer { lock.unlock() }
        for f in footage { f.end(viewers) }
        needsChanged()
        calm()
    }

    /// Each decoder holds memory of its own (up to 200 MB for 4K), so there shouldn't be more than are useful.
    func makeRoomForDecoder() {
        var count = decoderCount
        while count >= 12, closeOldest(idle: count >= 32 ? 0 : 1) { count -= 1 }
    }

    // MARK: Memory is given back

    /// Makes do with less for a while.
    func relieve(_ share: Double) {
        lock.lock()
        squeeze = (share, CACurrentMediaTime() + 30)
        while closeOldest() {}
        trim()
        lock.unlock()
        DecodedFrame.flush()
    }

    /// Forgets all pictures, so they are decoded anew. Who is using one still has it.
    func renew() {
        lock.lock()
        for (owner, own) in frames { for i in own.keys { remove(owner, i) } }
        lock.unlock()
        DecodedFrame.flush()
    }

    /// Ends decoders nobody has used for some seconds, and forgets pictures nobody has looked at for minutes (or seconds, when nobody watches, and single ones).
    func tidy(decoders: Double? = nil, pictures: Double? = nil) {
        lock.lock()
        while closeOldest(idle: decoders ?? (sparing ? 2 : 6)) {}
        calm()
        let pictures = pictures ?? (sparing && !isShort ? 5 : 120)
        for e in waits() where e.wait > (frames[e.owner]?[e.index]?.isSingle == true ? min(5, pictures) : pictures) { throwOut(e.owner, e.index) }
        for (o, all) in thrown { thrown[o] = all.filter { poured - $0.value < most } }
        lock.unlock()
        DecodedFrame.flush()
    }

    /// Does that by itself, as long as there is something to give back. When nobody watches, files are closed after a minute, too: until then the disk
    /// they are on can't be ejected.
    func tidyLater() {
        guard !willTidy else { return }
        willTidy = true
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self else { return }
            lock.lock(); let held = holds; lock.unlock()
            tidy()
            let isOpen = MediaPool.sparing && OpenFiles.shared.tidy()
            lock.lock()
            willTidy = false
            // (Once more after the last of it went: the system's helper gives back the pictures it holds with the next round.)
            if held || holds || isOpen { tidyLater() }
            lock.unlock()
        }
    }
}
