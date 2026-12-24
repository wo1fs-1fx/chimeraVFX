import AVFoundation
import CoreGraphics
@testable import EditAgent
import EditCore
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
import VideoToolbox

// Where these tests run: on threads of their own, one test at a time on each. They wait for decoders and files, and when waiting tests hold
// all of Swift's few shared threads, AVFoundation has none left to finish what they wait for.
@globalActor actor Lane1 { static let shared = Lane1(), queue = DispatchSerialQueue(label: "tests 1"); nonisolated var unownedExecutor: UnownedSerialExecutor { Lane1.queue.asUnownedSerialExecutor() } }
@globalActor actor Lane2 { static let shared = Lane2(), queue = DispatchSerialQueue(label: "tests 2"); nonisolated var unownedExecutor: UnownedSerialExecutor { Lane2.queue.asUnownedSerialExecutor() } }
@globalActor actor Lane3 { static let shared = Lane3(), queue = DispatchSerialQueue(label: "tests 3"); nonisolated var unownedExecutor: UnownedSerialExecutor { Lane3.queue.asUnownedSerialExecutor() } }
@globalActor actor Lane4 { static let shared = Lane4(), queue = DispatchSerialQueue(label: "tests 4"); nonisolated var unownedExecutor: UnownedSerialExecutor { Lane4.queue.asUnownedSerialExecutor() } }

/// A place of its own for a test: an engine that works on a temporary folder.
final class Bench: @unchecked Sendable {
    /// One home for the whole run, set before anything asks where home is, and taken away at the end.
    static let home: URL = {
        let u = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("chimeraedit-tests-\(getpid())", isDirectory: true)
        // (A run that was stopped took nothing away, and its number comes again some day.)
        try? FileManager.default.removeItem(at: u)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        setenv("CHIMERAEDIT_HOME", u.path, 1)
        atexit { try? FileManager.default.removeItem(at: Bench.home) }
        return u
    }()

    let folder: URL
    let store: ProjectStore
    let engine: CommandEngine
    /// The project the commands of a test are about.
    var id = "trip"

    init() {
        folder = Bench.home.appendingPathComponent(UUID().uuidString, isDirectory: true)
        store = ProjectStore(folder: folder.appendingPathComponent("Projects", isDirectory: true))
        engine = CommandEngine(host: FileHost(store: store))
    }
    deinit { try? FileManager.default.removeItem(at: folder) }

    /// With an empty project “Trip”.
    static func trip(width: Int = 640, height: Int = 360, fps: Double = 30, lanes: (inout Comp) -> Void = { _ in }) throws -> Bench {
        let b = Bench()
        var p = Project(id: "trip", name: "Trip", width: width, height: height, fps: fps)
        p.edit(p.mainComp.id, lanes)
        try b.store.create(p)
        return b
    }

    /// With five colored clips of two seconds each on the main lane, c1 to c5, and a text c6 over the first.
    static func colors() throws -> Bench {
        let b = try trip()
        for c in ["red", "green", "blue", "yellow", "white"] { b.ok(["op": "add_solid", "color": .string(c), "duration": 2]) }
        b.ok(["op": "add_text", "text": "Hello", "at": 0, "duration": 2])
        return b
    }

    /// A project with a bit of everything: videos c1 and c2, pictures c3 and c5, a group c7 on the main lane, a text c4 above and music c6 below;
    /// c1 has a glow (e5) and a mask, c3 moves, c2 comes with a transition, and there are beats.
    static func full() throws -> Bench {
        let b = Bench(), t = b.engine.tools
        var p = Project(id: "trip", name: "Trip", width: 640, height: 360, fps: 30)
        for (id, name, u) in [("m1", "beach.mov", Material.beach), ("m2", "song.mp3", Material.song), ("m3", "street.mov", Material.street), ("m4", "sunset.jpg", Material.sunset), ("m8", "tower.png", Material.tower)] {
            var m = try t.probe(u.path)
            m.id = id; m.name = name
            p.media.append(m)
        }
        func clip(_ id: ID, _ kind: ClipKind, _ name: String, _ a: Double, _ z: Double, lane: Int = 0, media: ID? = nil, _ more: (inout Clip) -> Void = { _ in }) -> Clip {
            var c = Clip(id: id, kind: kind, name: name, lane: lane, start: a, duration: z - a)
            c.media = media
            more(&c)
            return c
        }
        var inner = Comp(id: "comp1", name: "Intro", width: 640, height: 360, fps: 30)
        inner.clips = [clip("c20", .solid, "Back", 0, 2), clip("c21", .text, "Inside", 0, 2, lane: 1) { $0.props["text"] = Prop(.text("Inside")) }]
        p.comps.append(inner)
        p.edit(p.main) { c in
            c.clips = [
                clip("c1", .video, "beach", 0, 5, media: "m1") { $0.effects = [Effect(id: "e4", type: "vignette"), Effect(id: "e5", type: "glow")]; $0.masks = [Mask(id: "k1", name: "Mask 1")] },
                clip("c2", .video, "beach", 5, 9, media: "m1") { $0.transitionIn = Transition(type: "crossfade", duration: 0.5) },
                clip("c3", .image, "sunset", 9, 13, media: "m4") {
                    var s = Prop(.point(Vec2(100, 100))), q = Prop(.point(.zero))
                    s.setKey(0, .point(Vec2(100, 100)), path: false); s.setKey(4, .point(Vec2(120, 120)), path: false)
                    q.setKey(0, .point(.zero), path: false); q.setKey(4, .point(Vec2(30, 0)), path: false)
                    $0.props = ["scale": s, "position": q]
                },
                clip("c5", .image, "tower", 13, 17, media: "m8"),
                clip("c7", .comp, "Intro", 17, 19) { $0.comp = "comp1" },
                clip("c4", .text, "Hello", 1, 4, lane: 1) { $0.props["text"] = Prop(.text("Hello")) },
                clip("c6", .audio, "song", 0, 19, lane: -1, media: "m2"),
            ]
            c.markers = (0..<38).map { Marker(id: "b\($0)", t: Double($0) / 2, kind: .beat) }
        }
        try b.store.create(p)
        return b
    }

    // MARK: Commands

    func run(_ j: JSON) -> CommandResult {
        var o = j.object ?? [:]
        if o["project"] == nil, let op = o["op"]?.text.flatMap({ Op.find($0) ?? Habits.op($0) }), op.use != .none || op.name == "batch" { o["project"] = .string(id) }
        return engine.run(j.object == nil ? j : .object(o), who: "tester")
    }

    /// A command that has to work.
    @discardableResult func ok(_ j: JSON, _ at: SourceLocation = #_sourceLocation) -> CommandResult {
        let r = run(j)
        #expect(r.ok, "\(j.string()) → \(r.message)", sourceLocation: at)
        return r
    }

    /// A command that has to be refused, with a message that has these words in it.
    @discardableResult func no(_ j: JSON, _ words: String..., at: SourceLocation = #_sourceLocation) -> CommandResult {
        let r = run(j)
        #expect(!r.ok, "\(j.string()) should have been refused, but: \(r.message)", sourceLocation: at)
        for w in words { #expect(r.message.contains(w), "“\(w)” is missing in: \(r.message)", sourceLocation: at) }
        return r
    }

    var project: Project { get throws { try store.load(id) } }
    var comp: Comp { get throws { try project.mainComp } }
    func clip(_ id: ID) throws -> Clip { try #require(try comp.clip(id)) }
    /// Clips of a lane as "c1 0-2, c2 2-4".
    func row(_ lane: Int = 0) throws -> String {
        func n(_ d: Double) -> String { d == d.rounded() ? String(Int(d)) : String(format: "%g", (d * 1000).rounded() / 1000) }
        return try comp.clips.filter { $0.lane == lane }.sorted { $0.start < $1.start }.map { "\($0.id) \(n($0.start))-\(n($0.start + $0.duration))" }.joined(separator: ", ")
    }
}

extension CommandResult {
    var clip: String { data["clip"]?.text ?? "?" }
    var clips: [String] { data["clips"]?.strings ?? [] }
    /// Everything there is to read.
    var all: String { ([message] + warnings).joined(separator: "\n") }
}

/// Files to edit, made once for the whole run.
enum Material {
    static let folder: URL = {
        let u = Bench.home.appendingPathComponent("material", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()

    /// Six seconds, 320×180, 30 fps: a gray square moves over a color, which changes from blue to orange in the middle. With a tone.
    static let beach: URL = made("beach.mov") { try movie($0, seconds: 6) }
    /// Three seconds, upright, without sound.
    static let street: URL = made("street.mov") { try movie($0, width: 180, height: 320, seconds: 3, sound: false, hue: 0.35) }
    /// 24 seconds at 120 beats a minute, quiet for eight, loud for eight, quiet again.
    static let song: URL = made("song.wav") { try wav($0, seconds: 24) { t in
        let b = t.truncatingRemainder(dividingBy: 0.5), loud = (8..<16).contains(t) ? 0.8 : 0.2
        return loud * sin(2 * .pi * 60 * b) * exp(-9 * b) + 0.15 * loud * sin(2 * .pi * 330 * t)
    } }
    /// Words of a second each with pauses of a second between them: sound at 0–1, 2–3, 4–5, 6–7.
    static let voice: URL = made("voice.wav") { try wav($0, seconds: 8) { t in Int(t) % 2 == 0 ? 0.4 * sin(2 * .pi * 220 * t) * (0.7 + 0.3 * sin(2 * .pi * 5 * t)) : 0 } }
    /// Someone who talks into the camera: a second of words, a second of silence, and so on.
    static let talk: URL = made("talk.mov") { try movie($0, seconds: 12, hue: 0.2) { t in Int(t) % 2 == 0 ? 0.4 * sin(2 * .pi * 220 * t) * (0.7 + 0.3 * sin(2 * .pi * 5 * t)) : 0 } }
    static let sunset: URL = made("sunset.jpg") { try picture($0, 640, 360, hue: 0.08) }
    /// Nothing but a color.
    static let wall: URL = made("wall.png") { try picture($0, 320, 180, hue: 0.4, empty: true) }
    static let tower: URL = made("tower.png") { try picture($0, 240, 480, hue: 0.6) }
    static let srt: URL = made("words.srt") { try "1\n00:00:00,500 --> 00:00:01,900\nThis is <i>Rome</i>\n\n2\n00:00:02,000 --> 00:00:03,500\nin the summer\nof 1962\n".write(to: $0, atomically: true, encoding: .utf8) }

    private static func made(_ name: String, _ make: (URL) throws -> Void) -> URL {
        let u = folder.appendingPathComponent(name)
        do { try make(u) } catch { Issue.record("\(name) could not be made: \(error)") }
        return u
    }

    static func wav(_ url: URL, seconds: Double, rate: Int = 48000, _ f: (Double) -> Double) throws {
        let n = Int(seconds * Double(rate))
        var d = Data("RIFF".utf8)
        func add<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        add(UInt32(36 + n * 2)); d += Data("WAVEfmt ".utf8); add(UInt32(16)); add(UInt16(1)); add(UInt16(1)); add(UInt32(rate)); add(UInt32(rate * 2)); add(UInt16(2)); add(UInt16(16)); d += Data("data".utf8); add(UInt32(n * 2))
        for i in 0..<n { add(Int16((f(Double(i) / Double(rate)).clamped(-1, 1) * 32000).rounded())) }
        try d.write(to: url)
    }

    private static func color(_ hue: Double) -> CGColor {
        func part(_ shift: Double) -> Double { 0.45 + 0.3 * cos(2 * .pi * (hue - shift)) }
        return CGColor(red: part(0), green: part(1.0 / 3), blue: part(2.0 / 3), alpha: 1)
    }

    static func draw(_ g: CGContext, _ w: Int, _ h: Int, hue: Double, k: Double) {
        g.setFillColor(color(hue)); g.fill(CGRect(x: 0, y: 0, width: w, height: h))
        g.setFillColor(CGColor(gray: 0.5, alpha: 1)); g.fill(CGRect(x: Double(w) * 0.8 * k, y: Double(h) * 0.4, width: Double(w) * 0.2, height: Double(h) * 0.25))
        g.setFillColor(CGColor(gray: 0.95, alpha: 1)); g.fillEllipse(in: CGRect(x: Double(w) * 0.6, y: Double(h) * 0.7, width: Double(h) * 0.15, height: Double(h) * 0.15))
    }

    static func picture(_ url: URL, _ w: Int, _ h: Int, hue: Double, empty: Bool = false) throws {
        guard let g = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw CommandError("no context") }
        if empty { g.setFillColor(color(hue)); g.fill(CGRect(x: 0, y: 0, width: w, height: h)) } else { draw(g, w, h, hue: hue, k: 0.3) }
        let type = url.pathExtension == "png" ? UTType.png : UTType.jpeg
        guard let i = g.makeImage(), let d = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else { throw CommandError("no image") }
        CGImageDestinationAddImage(d, i, nil)
        guard CGImageDestinationFinalize(d) else { throw CommandError("not written") }
    }

    static func movie(_ url: URL, width w: Int = 320, height h: Int = 180, fps: Int = 30, seconds: Double, sound: Bool = true, hue: Double = 0.6, tone: @escaping (Double) -> Double = { 0.3 * sin(2 * .pi * 440 * $0) }, paint: (@Sendable (CGContext, Int) -> Void)? = nil) throws {
        let out = try AVAssetWriter(outputURL: url, fileType: .mov)
        let v = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h,
                                                                                  // The video hardware breaks down now and then when many programs want it.
                                                                                  AVVideoEncoderSpecificationKey: [kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder as String: false]])
        let fit = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: v, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
        out.add(v)
        let a = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
                                                                                  AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
        if sound { out.add(a) }
        guard out.startWriting() else { throw out.error ?? CommandError("not started") }
        out.startSession(atSourceTime: .zero)
        let frames = Int(seconds * Double(fps)), all = DispatchGroup()
        // Asked again and again. (To be told when it wants more is what it offers, but once in a hundred films that call never came.)
        func wants(_ i: AVAssetWriterInput) -> Bool { while !i.isReadyForMoreMediaData { if out.status != .writing { return false }; usleep(500) }; return true }
        DispatchQueue(label: "picture").async(group: all) {
            defer { v.markAsFinished() }
            for i in 0..<frames where wants(v) {
                guard let pool = fit.pixelBufferPool else { return }
                var b: CVPixelBuffer?
                CVPixelBufferPoolCreatePixelBuffer(nil, pool, &b)
                guard let b else { return }
                CVPixelBufferLockBaseAddress(b, [])
                if let g = CGContext(data: CVPixelBufferGetBaseAddress(b), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(b), space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
                    let k = Double(i) / Double(frames)
                    if let paint { paint(g, i) } else { draw(g, w, h, hue: k < 0.5 ? hue : hue + 0.47, k: k) }
                }
                CVPixelBufferUnlockBaseAddress(b, [])
                fit.append(b, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: CMTimeScale(fps)))
            }
        }
        if sound {
            var d = AudioStreamBasicDescription(mSampleRate: 48000, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked, mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 1, mBitsPerChannel: 32, mReserved: 0)
            var f: CMAudioFormatDescription?
            CMAudioFormatDescriptionCreate(allocator: nil, asbd: &d, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &f)
            guard let f else { throw CommandError("no sound format") }
            let count = Int(seconds * 48000)
            DispatchQueue(label: "sound").async(group: all) {
                defer { a.markAsFinished() }
                for at in stride(from: 0, to: count, by: 4800) where wants(a) {
                    let n = min(4800, count - at), v = (0..<n).map { Float(tone(Double(at + $0) / 48000)) }
                    var block: CMBlockBuffer?, s: CMSampleBuffer?
                    CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: n * 4, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: n * 4, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
                    guard let block else { return }
                    v.withUnsafeBytes { raw in if let b = raw.baseAddress { _ = CMBlockBufferReplaceDataBytes(with: b, blockBuffer: block, offsetIntoDestination: 0, dataLength: n * 4) } }
                    CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block, formatDescription: f, sampleCount: n, presentationTimeStamp: CMTime(value: CMTimeValue(at), timescale: 48000), packetDescriptions: nil, sampleBufferOut: &s)
                    if let s { a.append(s) }
                }
            }
        }
        all.wait()
        let done = DispatchSemaphore(value: 0)
        out.finishWriting { done.signal() }
        done.wait()
        if out.status != .completed { throw out.error ?? CommandError("not finished") }
    }
}

/// A server over a bench, with what it wrote.
final class Talk: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [JSON] = []
    private(set) var server: MCPServer!
    init(_ b: Bench, tools: MCPServer.Choice = .full, agent: String? = nil) {
        server = MCPServer(tools: tools, agent: agent, write: { [weak self] d in
            guard let self, d.last == 10, d.dropLast().firstIndex(of: 10) == nil, let j = try? JSON.parse(d) else { Issue.record("not one line of JSON"); return }
            lock.lock(); lines.append(j); lock.unlock()
        }, run: { b.engine.run($0, who: $1, progress: $2) })
    }
    var said: [JSON] { lock.lock(); defer { lock.unlock() }; return lines }
    /// What comes back for a line, once everything is done.
    func say(_ s: String) -> [JSON] {
        let n = said.count
        server.take(Data(s.utf8))
        server.drain()
        server.drain()
        return Array(said.dropFirst(n))
    }
    func ask(_ method: String, _ params: JSON = [:], id: JSON = 1) -> JSON { say((["jsonrpc": "2.0", "id": id, "method": .string(method), "params": params] as JSON).string()).last ?? .null }
    func call(_ tool: String, _ args: JSON) -> (text: String, bad: Bool, parts: [JSON]) {
        let r = ask("tools/call", ["name": .string(tool), "arguments": args])["result"], c = r?["content"]?.array ?? []
        return (c.first?["text"]?.text ?? "", r?["isError"]?.bool ?? true, c)
    }
}
