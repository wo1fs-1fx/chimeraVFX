import CoreGraphics
import Foundation
import Metal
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
    public func prepare(_ project: Project, comp: ID, at t: Double, ahead: Double = 1) {
        guard let comp = project.comp(comp) else { return }
        prepare(project, comp, from: t, to: t + ahead, depth: 0)
    }

    private func prepare(_ project: Project, _ comp: Comp, from a: Double, to b: Double, depth: Int) {
        guard depth < 6 else { return }
        for clip in comp.clips where clip.start < b && clip.end > a {
            switch clip.kind {
            case .video, .image:
                guard clip.start > a, let item = project.item(clip.media) else { continue }
                let viewer = "\(comp.id).\(clip.id)", now = CACurrentMediaTime()
                let isNew = state.withLockUnchecked { s in
                    if let last = s.prepared[viewer], now - last < 0.5 { return false }
                    if s.prepared.count > 200 { s.prepared = s.prepared.filter { now - $0.value < 0.5 } }
                    s.prepared[viewer] = now
                    return true
                }
                guard isNew else { continue }
                let time = clip.kind == .image ? 0 : clip.sourceTime(at: clip.start), longSide = max(comp.width, comp.height)
                DispatchQueue.global(qos: .userInitiated).async {
                    switch OpenFiles.shared.open(item, project: project.id) {
                    case .footage(let f): f.prepare(time, viewer: viewer)
                    case .still(let s): s.prepare(longSide: longSide)
                    case nil: break
                    }
                }
            case .comp:
                guard let inner = project.comp(clip.comp) else { continue }
                let from = clip.sourceTime(at: max(a, clip.start)), to = clip.sourceTime(at: min(b, clip.end))
                // A nested composition that isn't showing yet: what it starts with has to be ready too.
                let early = clip.start > a ? 1e-3 : 0
                prepare(project, inner, from: min(from, to) - early, to: max(from, to), depth: depth + 1)
            default: break
            }
        }
    }

    /// Closes files that haven't been used for a while.
    public func tidy() {
        OpenFiles.shared.tidy()
        FrameStore.shared.tidy()
    }
}

/// Finds out what a file is.
public enum MediaProbe {
    /// Kinds of file that can be imported.
    public static let extensions: Set<String> = []

    /// Kind, size, length, frame rate and so on. The id is left empty for the caller to fill in. Throws a message people understand.
    public static func inspect(_ url: URL) throws -> MediaItem { throw CommandError("Importing is not built yet.") }
}

/// Small pictures of media files for the timeline and the library, kept in memory and on disk.
public final class Filmstrips: @unchecked Sendable {
    public static let shared = Filmstrips()

    /// The picture nearest to a time, if one is at hand.
    public func cached(_ item: MediaItem, project: ID, at t: Double, height: Int) -> CGImage? { nil }

    /// Makes it in the background. `done` runs on the main thread when there is something new to show.
    public func request(_ item: MediaItem, project: ID, at t: Double, height: Int, done: @escaping @MainActor @Sendable () -> Void) {}
}
