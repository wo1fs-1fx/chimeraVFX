import Foundation
import VFXCore

// Looking through a file before it goes on the timeline: the viewer shows the moment under the pointer, and I and O mark the part to use.

/// What is marked of a file, in its own seconds. Without an end it goes on to the end of the file.
struct MarkedPart: Equatable { var start: Double?; var end: Double? }

extension AppModel {
    /// What a clip made from a file plays of it: the marked part, or all of it.
    func part(of m: MediaItem) -> ClosedRange<Double> {
        let p = parts[m.id], a = (p?.start ?? 0).clamped(0, m.duration)
        return a...max(a, min(p?.end ?? m.duration, m.duration))
    }

    /// The part starts or ends with the picture that shows at a time, and both of them belong to it.
    func mark(_ id: ID, start: Bool, at t: Double) {
        guard let m = project?.item(id), m.kind != .image, m.duration > 0 else { return }
        let r = FrameRate(m.fps > 0 ? m.fps : comp.fps), n = r.frame(at: t.clamped(0, m.duration)), at = min(r.time(ofFrame: start ? n : n + 1), m.duration)
        var p = parts[id] ?? MarkedPart()
        // The other end goes when it would be on the wrong side.
        if start { p.start = at; if let e = p.end, e <= at + 1e-6 { p.end = nil } } else { p.end = at; if let s = p.start, s >= at - 1e-6 { p.start = nil } }
        if p.start ?? 0 < 1e-6 { p.start = nil }
        if p.end ?? m.duration > m.duration - 1e-6 { p.end = nil }
        parts[id] = p == MarkedPart() ? nil : p
    }

    /// Puts a file into the selected clips, or into the one at the playhead, from the start of its marked part on: another shot in the same
    /// place, as long as before, with the same effects and movement.
    func replace(with id: ID, in some: [Clip]? = nil) {
        guard let m = project?.item(id) else { return }
        let sound = m.kind == .audio, from = part(of: m).lowerBound, there = compID
        let list = changeable((some ?? aimed).filter { sound ? $0.kind == .audio : $0.kind == .video || $0.kind == .image }, hint: "Select the \(sound ? "sound" : "video or picture") on the timeline to replace.")
        guard !list.isEmpty else { return }
        edit("Replace with \(m.name)") { p in
            for k in list {
                // The sound that was taken off a video is of its file: it changes with it.
                let along = m.hasAudio ? p.comp(there)?.clips.filter { $0.id != k.id && $0.kind == .audio && $0.media == k.media && $0.link != nil && $0.link == k.link } ?? [] : []
                for x in [k] + along { Timeline.swap(x.id, to: m, from: max(0, from + (x.start - k.start) * k.speed), comp: there, in: &p) }
            }
        }
    }
}
