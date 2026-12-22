import Foundation
import os
import QuartzCore
import VFXCore

/// Pictures of media files, decoded as they are needed and kept while they are likely to be needed again.
///
/// Every picture is the right one: the last whose time has come, by the times stored in the file. Playing in either direction reads
/// ahead in the background, and after a jump everything decoded on the way is kept for the steps that follow. Pools share open files
/// and memory (about a thirtieth of the Mac's), so making one costs nothing.
public final class MediaPool: MediaSource, @unchecked Sendable {
    private struct State {
        var scrubbing = false
        var arrived: (@Sendable () -> Void)?
        var prepared: [String: Double] = [:]
    }
    private let state = OSAllocatedUnfairLock(uncheckedState: State())

    public init() {}

    /// How many bytes of decoded pictures are kept, by all pools together. nil goes back to what suits this Mac.
    public static var memory: Int? {
        get { let s = FrameStore.shared; s.lock.lock(); defer { s.lock.unlock() }; return s.most == FrameStore.usualLimit ? nil : s.most }
        set { let s = FrameStore.shared; s.lock.lock(); s.most = newValue ?? FrameStore.usualLimit; s.lock.unlock() }
    }
    public static let usualMemory = FrameStore.usualLimit

    /// While someone drags the playhead: a frame close to the asked one is fine when it comes sooner.
    public var scrubbing: Bool {
        get { state.withLockUnchecked { $0.scrubbing } }
        set { state.withLockUnchecked { $0.scrubbing = newValue } }
    }

    /// Called (on any thread) when the right frame has come after another was given for it while scrubbing: draw again.
    public var arrived: (@Sendable () -> Void)? {
        get { state.withLockUnchecked { $0.arrived } }
        set { state.withLockUnchecked { $0.arrived = newValue } }
    }

    public func frame(_ item: MediaItem, project: ID, at time: Double, viewer: ID, longSide: Int) -> SourceFrame? {
        guard item.kind != .audio, let file = OpenFiles.shared.open(item, project: project) else { return nil }
        let tell = state.withLockUnchecked { $0.scrubbing ? $0.arrived ?? {} : nil }
        switch file {
        case .footage(let f): return f.frame(at: time, viewer: viewer, tell: tell)
        case .still(let s): return s.frame(longSide: longSide, tell: tell)
        }
    }

    /// Gets files ready that come on screen within the next moments, so that playback doesn't hesitate at cuts. Returns at once.
    /// Call it for every frame while playing.
    /// - Parameter ahead: how many seconds to look ahead. Less than 0 when playing backwards.
    public func prepare(_ project: Project, comp: ID, at t: Double, ahead: Double = 1) {
        guard let comp = project.comp(comp) else { return }
        prepare(project, comp, from: t, to: t + ahead, isNew: false, depth: 0)
    }

    /// - Parameter isNew: the composition isn't on screen yet itself, so what it begins with is needed too.
    private func prepare(_ project: Project, _ comp: Comp, from: Double, to: Double, isNew: Bool, depth: Int) {
        guard depth < 6 else { return }
        // Transitions show a clip before it starts and after it ends.
        var starts: [ID: Double] = [:], ends: [ID: Double] = [:]
        for w in Timeline.transitions(comp) {
            if let id = w.to { starts[id] = min(starts[id] ?? w.start, w.start) }
            if let id = w.from { ends[id] = max(ends[id] ?? w.end, w.end) }
        }
        let mattes = Set(comp.clips.compactMap { $0.matte?.clip }), solo = comp.clips.contains { $0.solo && $0.enabled && $0.kind.isVisual }
        let back = to < from, e = Evaluator(project: project, comp: comp)
        for clip in comp.clips {
            let start = min(clip.start, starts[clip.id] ?? .infinity), end = max(clip.end, ends[clip.id] ?? 0)
            guard start < max(from, to), end > min(from, to) else { continue }
            guard mattes.contains(clip.id) || (clip.enabled && !comp.lane(clip.lane).hidden && (!solo || clip.solo)) else { continue }
            let isComing = isNew || (back ? end <= from : start > from)
            // The moment of the clip that shows first, and the last one that matters now.
            let enters = (back ? min(from, end - comp.frame) : max(from, start)) - clip.start
            let leaves = (back ? max(to, start) : min(to, end)) - clip.start
            switch clip.kind {
            case .video, .image:
                let viewer = "\(comp.id).\(clip.id)"
                guard isComing, let item = project.item(clip.media), isDue(viewer) else { continue }
                if clip.kind == .image {
                    // As large as the renderer will want it at most.
                    let grow = max(1, Geometry.largestScale(clip, e))
                    let longSide = Int(Double(max(comp.width, comp.height)) * grow) + 1
                    DispatchQueue.global(qos: .userInitiated).async {
                        if case .still(let s)? = OpenFiles.shared.open(item, project: project.id) { s.prepare(longSide: longSide) }
                    }
                } else {
                    let time = e.pictureTime(clip, at: enters), isBackward = e.sourceTime(clip, at: leaves) < time
                    DispatchQueue.global(qos: .userInitiated).async {
                        if case .footage(let f)? = OpenFiles.shared.open(item, project: project.id) { f.prepare(time, viewer: viewer, backward: isBackward) }
                    }
                }
            case .comp:
                guard let inner = project.comp(clip.comp) else { continue }
                prepare(project, inner, from: e.sourceTime(clip, at: enters), to: e.sourceTime(clip, at: leaves), isNew: isComing, depth: depth + 1)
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

    /// Closes files that haven't been used for a while.
    public func tidy() {
        OpenFiles.shared.tidy()
        FrameStore.shared.tidy()
    }
}
