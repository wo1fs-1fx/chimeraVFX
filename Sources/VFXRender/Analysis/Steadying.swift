import AVFoundation
import Foundation
import VFXCore

/// Finds out how the camera moved in footage that is to be steadied, in the background, and works out where its frames go.
///
/// The movements are found in pieces of a few seconds, several hundred frames a second, only for what clips show and a little around it. They are
/// kept in memory and as small files in the caches folder (36 kB for a minute), so that they are there at once the next time.
public final class Steadying: @unchecked Sendable {
    public static let shared = Steadying { Places.caches.appendingPathComponent("Steady", isDirectory: true) }
    /// The effect that asks for it.
    public static let effect = "steady"

    /// What a clip asks for: the seconds of its film that are shown, how calm it should be, and the zoom when it was chosen by hand.
    struct Wish: Hashable, Sendable { var used: ClosedRange<Double>, smoothness: Double, zoom: Double? }

    enum Answer {
        /// Where the frames go, from this one on.
        case path(SteadyPath, first: Int)
        /// How much of it is there, 0…1.
        case looking(Double)
        case failed(String)
    }

    /// Frames that are looked at in one go.
    static let piece = 240
    private struct Piece: Hashable { let film, number: Int }
    private struct Known: Hashable { let film: Int, wish: Wish }

    private let folder: () -> URL, work = OperationQueue()
    private let gate = NSCondition()
    // Guarded by the gate:
    private var moves: [Piece: [CameraMove]] = [:], paths: [Known: (path: SteadyPath, first: Int)] = [:]
    private var busy: Set<Piece> = [], failed: [Piece: (why: String, at: Date)] = [:]
    /// What the open project needs, and what somebody waits for (and how many do). Anything else isn't worth going on with.
    private var wanted: Set<Piece> = [], awaited: [Piece: Int] = [:]
    private var calls = 0

    init(folder: @escaping () -> URL) {
        self.folder = folder
        work.maxConcurrentOperationCount = 2
        work.qualityOfService = .userInitiated
    }

    // MARK: Who asks for what

    /// What each steadied clip of a composition asks for. Clips that go on in the same film where another one ends, like those of a clip that was cut in
    /// two, are one shot: neither the zoom nor the way jumps between them.
    static func wishes(_ c: Comp, _ e: Evaluator) -> [ID: Wish] {
        struct Group: Hashable { let media: ID?, smoothness: Double, zoom: Double? }
        var groups: [Group: [(clip: ID, used: ClosedRange<Double>)]] = [:]
        lazy var windows = Timeline.transitions(c)
        for k in c.clips where k.kind == .video {
            guard let fx = steady(k), let def = EffectRegistry.shared[effect] else { continue }
            let v = e.values(fx, def, clip: k, at: 0)
            // Transitions show it for longer.
            var from = 0.0, to = k.duration - c.frame
            for w in windows where w.from == k.id || w.to == k.id { from = min(from, w.start - k.start); to = max(to, w.end - k.start) }
            let count = k.props["timeRemap"] == nil && !k.hasTimeCurve ? 1 : min(4000, max(1, Int(((to - from) / c.frame).rounded(.up))))
            var a = Double.infinity, b = -Double.infinity
            for i in 0...count { let s = e.pictureTime(k, at: from + (to - from) * Double(i) / Double(count)); a = min(a, s); b = max(b, s) }
            guard a.isFinite, b.isFinite else { continue }
            groups[Group(media: k.media, smoothness: (v["smoothness"] / 100).clamped(0, 1), zoom: v.text("zoom") == "manual" ? (v["amount"] / 100).clamped(1, 2) : nil), default: []].append((k.id, a...b))
        }
        var out: [ID: Wish] = [:]
        for (g, all) in groups {
            var row: [(clips: [ID], used: ClosedRange<Double>)] = []
            for x in all.sorted(by: { $0.used.lowerBound < $1.used.lowerBound }) {
                if let l = row.last, x.used.lowerBound < l.used.upperBound + 0.5 { row[row.count - 1] = (l.clips + [x.clip], l.used.lowerBound...max(l.used.upperBound, x.used.upperBound)) } else { row.append(([x.clip], x.used)) }
            }
            for r in row { for k in r.clips { out[k] = Wish(used: r.used, smoothness: g.smoothness, zoom: g.zoom) } }
        }
        return out
    }

    static func steady(_ k: Clip) -> Effect? { k.effects.first { $0.type == effect && $0.enabled } }

    /// Frames of the film that are looked at for it: with a little on both sides, the calm way begins and ends better.
    private static func frames(_ w: Wish, _ t: FrameTable) -> (used: Range<Int>, around: Range<Int>) {
        let used = t.picture(at: w.used.lowerBound)..<(t.picture(at: w.used.upperBound) + 1), more = Int(t.rate.rounded(.up))
        return (used, max(0, used.lowerBound - more)..<min(t.count, used.upperBound + more))
    }

    // MARK: Asking

    /// Gets going with what a project needs, and stops what it doesn't need any more. Returns at once. nil when the project was closed.
    public func prepare(_ project: Project?) {
        gate.lock()
        calls += 1
        let call = calls
        gate.unlock()
        DispatchQueue.global(qos: .utility).async { [self] in
            var need: [(Piece, Footage)] = []
            for c in project?.comps ?? [] where c.clips.contains(where: { Steadying.steady($0) != nil }) {
                guard let project else { break }
                for (id, w) in Steadying.wishes(c, Evaluator(project: project, comp: c)) {
                    guard let item = project.item(c.clip(id)?.media), case .footage(let f)? = OpenFiles.shared.open(item, project: project.id) else { continue }
                    need += pieces(w, f).map { ($0, f) }
                }
            }
            gate.lock(); defer { gate.unlock() }
            guard call == calls else { return }
            wanted = Set(need.map(\.0))
            for (p, f) in need { begin(p, f) }
        }
    }

    /// Where the frames of a film go. What isn't known yet is looked for in the background.
    /// - Parameter patience: how many seconds to wait for it. Not in a task, unless that is nothing.
    func answer(_ w: Wish, _ f: Footage, patience: Double = 0) -> Answer {
        let known = Known(film: f.seed, wish: w), all = pieces(w, f), end = Date(timeIntervalSinceNow: min(patience, 1e6))
        gate.lock()
        if let p = paths[known] { gate.unlock(); return .path(p.path, first: p.first) }
        if patience > 0 { hold(all) } else { wanted.formUnion(all) }
        // (One that was just given up because nobody needed it begins again.)
        repeat { for p in all { begin(p, f) } } while patience > 0 && all.contains { busy.contains($0) } && gate.wait(until: end)
        if patience > 0 { release(all) }
        if let why = all.lazy.compactMap({ self.failed[$0]?.why }).first { gate.unlock(); return .failed(why) }
        let found = all.compactMap { moves[$0] }
        gate.unlock()
        guard found.count == all.count, let first = all.first else { return .looking(Double(found.count) / Double(max(1, all.count))) }

        let (used, around) = Steadying.frames(w, f.table), from = first.number * Steadying.piece, row = found.flatMap { $0 }
        func inside(_ r: Range<Int>, _ zero: Int) -> Range<Int> { r.lowerBound - zero..<r.upperBound - zero }
        let path = SteadyPath(Array(row[inside(around, from)]), times: Array(f.table.times[around]), used: inside(used, around.lowerBound), smoothness: w.smoothness, zoom: w.zoom, height: f.height)
        gate.lock(); defer { gate.unlock() }
        if paths.count > 60 { paths = [:] }
        paths[known] = (path, around.lowerBound)
        return .path(path, first: around.lowerBound)
    }

    /// For an export: waits until everything is known that a composition and those in it need. `goesOn` throws when the export was stopped.
    func finish(_ project: Project, _ comp: ID, _ goesOn: () throws -> Void) throws {
        var row = [comp], seen: Set<ID> = [comp], need: [(Wish, Footage)] = []
        while let c = row.popLast().flatMap({ project.comp($0) }) {
            for k in c.clips { if let i = k.comp, seen.insert(i).inserted { row.append(i) } }
            for (id, w) in Steadying.wishes(c, Evaluator(project: project, comp: c)) {
                guard c.clip(id)?.enabled == true, let item = project.item(c.clip(id)?.media), case .footage(let f)? = OpenFiles.shared.open(item, project: project.id) else { continue }
                need.append((w, f))
            }
        }
        let all = need.flatMap { pieces($0.0, $0.1) }
        gate.lock(); hold(all); gate.unlock()
        defer { gate.lock(); release(all); gate.unlock() }
        for (w, f) in need { while case .looking = answer(w, f, patience: 0.2) { try goesOn() } }
    }

    // Only with the gate held:
    private func hold(_ l: [Piece]) { for p in l { awaited[p, default: 0] += 1 } }
    private func release(_ l: [Piece]) { for p in l { awaited[p] = awaited[p].flatMap { $0 > 1 ? $0 - 1 : nil } } }

    private func pieces(_ w: Wish, _ f: Footage) -> [Piece] {
        let r = Steadying.frames(w, f.table).around
        return r.isEmpty ? [] : (r.lowerBound / Steadying.piece...(r.upperBound - 1) / Steadying.piece).map { Piece(film: f.seed, number: $0) }
    }

    // MARK: Finding

    /// Only with the gate held.
    private func begin(_ p: Piece, _ f: Footage) {
        guard moves[p] == nil, !busy.contains(p) else { return }
        // What went wrong may go right a little later.
        if let l = failed[p] { if Date().timeIntervalSince(l.at) < 10 { return }; failed[p] = nil }
        busy.insert(p)
        work.addOperation { [self] in
            let r = Result { try autoreleasepool { try find(p, f) } }
            gate.lock()
            busy.remove(p)
            switch r {
            case .success(let m):
                // (An hour of film takes 4 MB.)
                if moves.count > 5000 { moves = moves.filter { wanted.contains($0.key) || awaited[$0.key] != nil } }
                moves[p] = m
            case .failure(let e): failed[p] = ("\(e)", Date())
            }
            gate.broadcast()
            gate.unlock()
            NotificationCenter.default.post(name: ChimeraFX.ready, object: nil)
        }
    }

    private func isNeeded(_ p: Piece) -> Bool { gate.lock(); defer { gate.unlock() }; return wanted.contains(p) || awaited[p] != nil }

    /// How the camera moved into each frame of a piece; nil when nobody needs it any more.
    private func find(_ p: Piece, _ f: Footage) throws -> [CameraMove]? {
        guard isNeeded(p) else { return nil }
        guard let file = f.file else { throw CommandError("Only video files can be steadied. This is an animated picture.") }
        let table = f.table, first = p.number * Steadying.piece, end = min(table.count, first + Steadying.piece)
        let place = (try? SoundStore.key(file.url)).map { folder().appendingPathComponent("\($0)-\(p.number).moves") }
        if let v = place.flatMap({ Steadying.read($0) }), v.count == (end - first) * 5 { return Steadying.moves(v) }

        let wide = f.turns % 2 == 0 ? file.shownWidth : file.shownHeight, high = f.turns % 2 == 0 ? file.shownHeight : file.shownWidth
        let out: [CameraMove]? = try LostFrame.again {
            let finder = try ShakeFinder()
            var out = [CameraMove](repeating: CameraMove(trust: 1), count: end - first), sent: [(frame: Int, ShakeFinder.Sent)] = [], last = -1, goes = true
            func take() throws {
                let (i, s) = sent.removeFirst(), m = try finder.result(s)
                if i >= first { out[i - first] = m.upright(turns: f.turns, mirrored: f.mirrored, wide: Double(wide) / Double(file.shownWidth)) }
            }
            try Steadying.pictures(file, from: max(0, first - 1), to: end) { b, i in
                goes = isNeeded(p)
                if i > last { sent.append((i, try finder.send(b, width: wide, height: high))); last = i }
                if sent.count > 5 { try take() }
                return goes
            }
            while !sent.isEmpty { try take() }
            return goes ? out : nil
        }
        guard let out else { return nil }
        // To the last bit what the file will say tomorrow.
        let v = out.flatMap { [Float($0.x), Float($0.y), Float($0.turn), Float($0.grow), Float($0.trust)] }
        if let place { write(v, to: place) }
        return Steadying.moves(v)
    }

    /// Frames of a film in a row, as fast as they can be read, with their numbers. Apart from the player's decoders, so it doesn't disturb them.
    /// `use` returns false to stop.
    private static func pictures(_ f: VideoFile, from: Int, to: Int, _ use: (CVPixelBuffer, Int) throws -> Bool) throws {
        let r = try AVAssetReader(asset: f.asset), t = f.table, a = 0.3 / t.rate
        let o = AVAssetReaderTrackOutput(track: f.track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelBufferMetalCompatibilityKey as String: true,
        ])
        o.alwaysCopiesSampleData = false
        func broken() -> CommandError { CommandError("“\(f.url.lastPathComponent)” can't be read to find out how the camera moved: \(r.error?.localizedDescription ?? "the file is damaged or of an unknown kind").") }
        guard r.canAdd(o) else { throw broken() }
        r.add(o)
        func time(_ s: Double) -> CMTime { CMTime(seconds: max(0, s), preferredTimescale: 90_000) }
        r.timeRange = CMTimeRange(start: time(t.times[from] - a), end: time(t.times[to - 1] + a))
        guard r.startReading() else { throw broken() }
        defer { r.cancelReading() }
        // Of several for the same place the last one counts: where a film begins later than its file, a black one comes first.
        var held: (picture: CVPixelBuffer, number: Int)?
        while let s = o.copyNextSampleBuffer() {
            guard let b = CMSampleBufferGetImageBuffer(s), case let i = t.nearest(CMSampleBufferGetPresentationTimeStamp(s).seconds), i >= from, i < to else { continue }
            if let h = held, h.number != i, try !autoreleasepool(invoking: { try use(h.picture, h.number) }) { return }
            held = (b, i)
        }
        if r.status == .failed { throw broken() }
        if let h = held { _ = try use(h.picture, h.number) }
    }

    // MARK: Files

    /// Stands in front. Another number when the movements are found in another way.
    private static let magic: Float = 5301

    private static func moves(_ v: [Float]) -> [CameraMove] {
        stride(from: 0, to: v.count, by: 5).map { CameraMove(x: Double(v[$0]), y: Double(v[$0 + 1]), turn: Double(v[$0 + 2]), grow: Double(v[$0 + 3]), trust: Double(v[$0 + 4])) }
    }

    private static func read(_ url: URL) -> [Float]? {
        guard let data = try? Data(contentsOf: url), data.count % 4 == 0 else { return nil }
        let v = data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        return v.first == magic && v.allSatisfy(\.isFinite) ? Array(v.dropFirst()) : nil
    }

    private func write(_ v: [Float], to url: URL) {
        let folder = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Without it, it is just looked for again next time.
        try? ([Steadying.magic] + v).withUnsafeBytes { Data($0) }.write(to: url, options: .atomic)
        SoundStore.prune(folder, to: 100 << 20) { _ in true }
    }
}

extension Footage {
    /// How high the upright picture is, in parts of its width.
    var height: Double { file.map { Double($0.shownHeight) / Double(max(1, $0.shownWidth)) } ?? 1 }
}
