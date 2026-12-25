import EditCore
import Foundation
import os
import QuartzCore

/// Pictures of media files, decoded as they are needed and kept while they are likely to be needed again.
///
/// Every picture is the right one: the last whose time has come, by the times stored in the file. Playing in either direction reads
/// ahead in the background, and after a jump everything decoded on the way is kept for the steps that follow. Pools share open files
/// and memory (about a thirtieth of the Mac's), so making one costs nothing.
public final class MediaPool: MediaSource, @unchecked Sendable {
    private struct State {
        var scrubbing = false
        var arrived: (@Sendable () -> Void)?
        /// When each clip was looked after last.
        var prepared: [String: Double] = [:]
        /// The latest wish to get ready, until somebody takes it.
        var upcoming: (@Sendable () -> Void)?
        var isPreparing = false
        /// An export has begun, and nobody has looked yet at what is on screen in its first frame.
        var isNew = false
        /// In an export: how many frames it has begun, and in which of them each clip was needed last.
        var round = 0, needed: [ID: Int] = [:]
    }
    private let state = OSAllocatedUnfairLock(uncheckedState: State())

    /// Who watches or edits looks at pictures one after another, in either direction. Stills are single ones here and there, and not what
    /// follows them: posters, what an agent looks at. An export goes forward once.
    public enum Use: Sendable { case watching, stills, export }
    private let use: Use
    /// Decoders go by the names of clips. Those of stills and exports have names of their own, so that they don't take the viewer's.
    private let mark: String
    public init(_ use: Use = .watching) { self.use = use; mark = use == .watching ? "" : "\(UUID().uuidString)/" }

    deinit { if use == .export { FrameStore.shared.end(state.withLockUnchecked { Set($0.needed.keys) }) } }

    private func named(_ viewer: ID) -> ID {
        let v = mark + viewer
        if use == .export { state.withLockUnchecked { $0.needed[v] = $0.round } }
        return v
    }

    /// A still picture is finished. (Called by the engine.)
    func settle() { if use == .stills { FrameStore.shared.settle() } }

    /// An export begins its next frame. The decoders of clips that weren't needed for so many frames are ended: each holds up to 200 MB.
    func next(after frames: Int) {
        guard use == .export else { return }
        let over = state.withLockUnchecked { s -> Set<ID> in
            s.round += 1
            guard s.round % 4 == 0 else { return [] }
            let old = Set(s.needed.filter { s.round - $0.value > frames }.keys)
            for k in old { s.needed[k] = nil }
            return old
        }
        if !over.isEmpty { FrameStore.shared.end(over) }
    }

    /// How many bytes of decoded pictures are kept, by all pools together. nil goes back to what suits this Mac.
    public static var memory: Int? {
        get { let s = FrameStore.shared; s.lock.lock(); defer { s.lock.unlock() }; return s.most == FrameStore.usualLimit ? nil : s.most }
        set { let s = FrameStore.shared; s.lock.lock(); s.most = newValue ?? FrameStore.usualLimit; s.lock.unlock() }
    }
    public static let usualMemory = FrameStore.usualLimit

    /// Whether nobody watches, as in a program that only works for agents: then only pictures that are needed next are at hand, and not for long.
    public static var sparing: Bool {
        get { let s = FrameStore.shared; s.lock.lock(); defer { s.lock.unlock() }; return s.sparing }
        set { FrameStore.shared.spare(newValue) }
    }

    /// While someone drags the playhead: a frame close to the asked one is fine when it comes sooner.
    public var scrubbing: Bool {
        get { state.withLockUnchecked { $0.scrubbing } }
        set { state.withLockUnchecked { $0.scrubbing = newValue } }
    }

    /// Called (on any thread) when the right frame has come after another was given for it while scrubbing: draw again. As long as
    /// nobody listens here, `scrubbing` changes nothing and only right frames are given.
    public var arrived: (@Sendable () -> Void)? {
        get { state.withLockUnchecked { $0.arrived } }
        set { state.withLockUnchecked { $0.arrived = newValue } }
    }

    public func frame(_ item: MediaItem, project: ID, at time: Double, viewer: ID, longSide: Int) -> SourceFrame? {
        let tell = state.withLockUnchecked { $0.scrubbing ? $0.arrived : nil }, viewer = named(viewer)
        for _ in 0..<3 {
            guard item.kind != .audio, let file = OpenFiles.shared.open(item, project: project) else { return nil }
            switch file {
            case .footage(let f): if let r = f.frame(at: time, viewer: viewer, tell: tell, single: use == .stills) { return r }
            case .still(let s): if let r = s.frame(longSide: longSide, tell: tell) { return r }
            }
            // Replaced by a new version just now: then that one is asked.
            guard file.isClosed else { return nil }
        }
        return nil
    }

    /// (What is played or exported has been here a moment ago, and with somebody watching there is room for it.)
    public var expecting: Expecting { use == .stills ? .single : MediaPool.sparing ? .film : .nothing }

    public func expect(_ item: MediaItem, project: ID, from: Double, to: Double, viewer: ID) {
        guard expecting != .nothing, item.kind == .video, case .footage(let f)? = OpenFiles.shared.open(item, project: project) else { return }
        f.expect(from: from, to: to, viewer: named(viewer), single: use == .stills)
    }

    public func ready(_ item: MediaItem, project: ID, at time: Double) -> SourceFrame? {
        guard item.kind == .video, case .footage(let f)? = OpenFiles.shared.open(item, project: project) else { return nil }
        return f.ready(at: time)
    }

    public func way(_ item: MediaItem, project: ID, at time: Double) -> (next: Double, part: Double, rate: Double)? {
        guard item.kind == .video, case .footage(let f)? = OpenFiles.shared.open(item, project: project) else { return nil }
        return f.table.way(at: time).map { ($0.next, $0.part, f.table.steady ? f.table.rate : 0) }
    }

    public func frame(_ item: MediaItem, project: ID, number: Int, viewer: ID) -> SourceFrame? {
        guard item.kind == .video, case .footage(let f)? = OpenFiles.shared.open(item, project: project), f.table.times.indices.contains(number) else { return nil }
        return f.frame(at: f.table.times[number], viewer: named(viewer), single: use == .stills)
    }

    /// Gets files ready that come on screen within the next moments, so that playback doesn't hesitate at cuts. Returns at once.
    /// Call it for every frame while playing.
    /// - Parameter ahead: how many seconds to look ahead. Less than 0 when playing backwards.
    public func prepare(_ project: Project, comp: ID, at t: Double, ahead: Double = 1) {
        soon { [self] in if let c = project.comp(comp) { prepare(project, c, from: t, to: t + ahead, isNew: false) } }
    }

    /// The same for a frame of an export. That needs what is on screen in the first one, too (what runs backwards had better know it from the beginning), and as it goes
    /// through to its end, it is known what each clip will still show.
    func prepare(_ project: Project, _ plan: ExportPlan, frame n: Int) {
        if n == 0 { state.withLockUnchecked { $0.isNew = true } }
        let t = plan.time(n), rest = MediaPool.sparing ? Rest(end: plan.time(plan.frames), rate: plan.rate.value) : nil
        soon { [self] in
            let isNew = state.withLockUnchecked { s in defer { s.isNew = false }; return s.isNew }
            if let c = project.comp(plan.comp.id) { prepare(project, c, from: t, to: t + 1, isNew: isNew, rest: rest) }
        }
    }

    /// Looking through a large project takes a moment, so not here. When it takes longer than a frame, only the latest call counts.
    private func soon(_ work: @escaping @Sendable () -> Void) {
        let isBusy = state.withLockUnchecked { s in
            s.upcoming = work
            defer { s.isPreparing = true }
            return s.isPreparing
        }
        if !isBusy { DispatchQueue.global(qos: .userInitiated).async { [self] in while let go = upcoming() { go() } } }
    }

    private func upcoming() -> (@Sendable () -> Void)? {
        state.withLockUnchecked { s in
            defer { s.isPreparing = s.upcoming != nil; s.upcoming = nil }
            return s.upcoming
        }
    }

    /// When an export is over, in the time of a composition, and how many frames it makes of each second of that.
    private struct Rest { var end: Double, rate: Double }

    /// - Parameters:
    ///   - isNew: the composition isn't on screen yet itself, so what it begins with is needed too.
    ///   - rest: how it goes on after that, when it is known.
    ///   - scale: how large it is drawn.
    ///   - outside: how far before and after a moment effects need it that work on all of it.
    ///   - path: the clips it is played by, as in `FrameContext.path`.
    private func prepare(_ project: Project, _ comp: Comp, from: Double, to: Double, isNew: Bool, rest: Rest? = nil, scale: Double = 1, outside: Evaluator.Reach = .init(), path: String = "", depth: Int = 0) {
        guard depth < 6 else { return }
        let back = to < from, first = min(from, to), last = max(from, to)
        // Transitions show a clip before it starts and after it ends. Finding those of a whole film takes long, so only the ones close by.
        let longest = comp.clips.reduce(0) { max($0, $1.transitionIn?.duration ?? 0, $1.transitionOut?.duration ?? 0) }
        var near = comp
        near.clips = comp.clips.filter { $0.start < last + longest && $0.end > first - longest }
        // To know how long a clip will show it takes the one it leads to as well, however far away that is.
        if rest != nil, longest > 0 {
            let edge = back ? first - longest : last + longest, ends = near.clips.filter { back ? $0.start < edge : $0.end > edge }.map { (lane: $0.lane, at: back ? $0.start : $0.end) }
            if !ends.isEmpty { near.clips += comp.clips.filter { c in (back ? c.end <= edge : c.start >= edge) && ends.contains { $0.lane == c.lane && abs($0.at - (back ? c.end : c.start)) < comp.frame * 0.51 } } }
        }
        var starts: [ID: Double] = [:], ends: [ID: Double] = [:]
        for w in Timeline.transitions(near) {
            if let id = w.to { starts[id] = min(starts[id] ?? w.start, w.start) }
            if let id = w.from { ends[id] = max(ends[id] ?? w.end, w.end) }
        }
        let mattes = Set(comp.clips.compactMap { $0.matte?.clip }), solo = comp.clips.contains { $0.solo && $0.enabled && $0.kind.isVisual }
        let e = Evaluator(project: project, comp: comp)
        // How many of its frames it goes on by with each of the video.
        let step = rest.map { max(1, Int(min(120, comp.rate.value / $0.rate).rounded(.up))) } ?? 1
        /// What effects need of a clip besides what it shows. (With somebody watching there is room for it anyway.)
        func reach(_ clip: Clip, _ enters: Double, _ shows: ClosedRange<Double>) -> Evaluator.Reach { MediaPool.sparing ? e.reach(of: clip, step: step, from: enters, shows: shows, outside: outside) : .init() }
        /// Pixels for a picture of this size, along its long side. Enough for the largest the clip gets.
        func size(_ w: Int, _ h: Int, _ clip: Clip) -> Double {
            let s = Geometry.fitted(Double(w), Double(h), clip.fit, in: comp.size)
            return max(s.x, s.y) * scale * max(1, Geometry.largestScale(clip, e))
        }
        for clip in near.clips {
            let start = min(clip.start, starts[clip.id] ?? .infinity), end = max(clip.end, ends[clip.id] ?? 0)
            guard start < last, end > first else { continue }
            guard mattes.contains(clip.id) || (clip.enabled && !comp.lane(clip.lane).hidden && (!solo || clip.solo)) else { continue }
            let isComing = isNew || (back ? end <= from : start > from)
            // The moment of the clip that shows first, and the last one that matters now.
            let enters = (back ? min(from, end - comp.frame) : max(from, start)) - clip.start
            let leaves = (back ? max(to, start) : min(to, end)) - clip.start
            // The last one that shows at all, unless it goes to and fro.
            let final = rest.map { (back ? max($0.end, start) : min($0.end, end) - 1 / $0.rate) - clip.start }.map { back ? min(enters, $0) : max(enters, $0) }.flatMap { e.goesOneWay(clip, from: enters, to: $0) ? $0 : nil }
            switch clip.kind {
            case .video, .image:
                guard isComing, let item = project.item(clip.media) else { continue }
                let viewer = named("\(path)\(comp.id).\(clip.id)")
                guard isDue(viewer) else { continue }
                if clip.kind == .image {
                    let longSide = Int(min(8192, size(item.width, item.height, clip)).rounded(.up))
                    DispatchQueue.global(qos: .userInitiated).async {
                        if case .still(let s)? = OpenFiles.shared.open(item, project: project.id) { s.prepare(longSide: longSide) }
                    }
                } else {
                    let isBackward = e.sourceTime(clip, at: leaves) < e.sourceTime(clip, at: enters)
                    // What effects look ahead to is needed first.
                    let near = reach(clip, enters, start - clip.start...end - clip.start), ahead = isBackward ? near.most.lowerBound : near.most.upperBound
                    let time = e.pictureTime(clip, at: enters), recall = near.most.upperBound - near.most.lowerBound, first = near.first == 0...0 ? nil : (from: time + near.first.lowerBound, to: time + near.first.upperBound)
                    let until = final.map { (time: e.pictureTime(clip, at: $0) + ahead, frames: abs($0 - enters) * (rest?.rate ?? 0)) }
                    DispatchQueue.global(qos: .userInitiated).async {
                        if case .footage(let f)? = OpenFiles.shared.open(item, project: project.id) { f.prepare(time + ahead, viewer: viewer, backward: isBackward, recall: recall, first: first, until: until) }
                    }
                }
            case .comp:
                guard let inner = project.comp(clip.comp) else { continue }
                let large = size(inner.width, inner.height, clip) / Double(max(inner.width, inner.height, 1))
                let begin = e.sourceTime(clip, at: enters)
                var within: Rest?
                if let rest, let final, case let frames = abs(final - enters) * rest.rate + 1, case let end = e.sourceTime(clip, at: back ? final : final + 1 / rest.rate), end != begin { within = Rest(end: end, rate: frames / abs(end - begin)) }
                prepare(project, inner, from: begin, to: e.sourceTime(clip, at: leaves), isNew: isComing, rest: within, scale: large,
                        outside: reach(clip, enters, start - clip.start...end - clip.start), path: "\(path)\(clip.id)>", depth: depth + 1)
            default: break
            }
        }
    }

    /// Twice a second is often enough to look after a clip.
    private func isDue(_ viewer: ID) -> Bool {
        let now = CACurrentMediaTime()
        return state.withLockUnchecked { s in
            if let last = s.prepared[viewer], now - last < 0.5 { return false }
            if s.prepared.count > 200 { s.prepared = s.prepared.filter { now - $0.value < 0.5 } }
            s.prepared[viewer] = now
            return true
        }
    }

    /// Sent on the main thread when a file is another than the last time it was read, is gone, or is back.
    public static let changed = Notification.Name("chimeraedit.media.changed")

    /// Looks whether somebody changed these files. Those that are open are read again then, as soon as nobody writes to them any more.
    /// It can take long when a disk has to wake up, so not on the main thread.
    public static func lookAgain(_ items: [MediaItem], project: ID) { OpenFiles.shared.look(items, project: project) }

    /// Closes files that haven't been used for so many seconds. As long as they are open, the disk they are on can't be ejected.
    public static func closeFiles(after seconds: Double = 60) { OpenFiles.shared.tidy(seconds) }
}
