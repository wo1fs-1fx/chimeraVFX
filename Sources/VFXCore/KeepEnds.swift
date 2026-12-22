import Foundation

/// What a clip does as it arrives belongs to its start, and what it does as it leaves to its end. When one of its edges is dragged they go along.
/// Else a title that fades out, made longer, would be gone for the rest of its time.
extension Clip {
    /// Call this after an edge was moved and the keyframes count from the new start. A movement over the whole clip goes on to last all of it.
    /// Everything between arriving and leaving stays at its moment, and so does what follows something in the picture.
    /// - from: how long the clip was; head: how much of its start is gone; which: only some of its properties, by the keys of `eachProp`.
    public mutating func keepEnds(from old: Double, head: Double, frame: Double, _ which: (String) -> Bool = { _ in true }) {
        // Many movements stop a moment before the end: that is at the end, too.
        let new = duration, near = max(frame * 1.5, min(0.35, old * 0.1)), place = "\(id).position"
        if abs(new - old) < 1e-6 { return }
        eachProp { key, q in if !key.hasSuffix(".timeRemap"), which(key) { q.keepEnds(from: old, to: new, head: head, near: near, path: key == place && !q.split) } }
    }

    /// From when on all of it has arrived until something of it leaves, in seconds from its start: when it can be seen as it is meant to be.
    public func settled(frame: Double) -> ClosedRange<Double> {
        var k = self, from = 0.0, to = duration
        k.eachProp { key, q in
            let id = key.split(separator: ".").last ?? ""
            guard q.keys.count > 1, id != "timeRemap", id != "text" else { return }
            let rest = q.settled(in: duration, near: max(frame * 1.5, min(0.35, duration * 0.1))), full = ["opacity", "reveal", "trimEnd"].contains(id) ? q.full(in: duration) : nil
            for r in [rest, full] { if let r { from = max(from, r.from); to = min(to, r.to) } }
        }
        (from, to) = (from.clamped(0, duration), to.clamped(0, duration))
        return from <= to ? from...to : (from + to) / 2...(from + to) / 2
    }
}

extension Collection where Element == Clip {
    /// The first moment at which as many of them as possible have settled, the texts above all: when a title looks like itself.
    public func settled(frame: Double) -> Double? {
        let list = filter { $0.enabled && $0.kind.isVisual && $0.duration > 0 }, rests = list.map { $0.settled(frame: frame) }
        let moments = zip(list, rests).map { k, r -> (t: Double, seen: Int) in
            let t = k.start + r.lowerBound
            return (t, zip(list, rests).reduce(0) { n, o in o.1.contains(t - o.0.start) ? n + (o.0.kind == .text ? 10 : 1) : n })
        }
        guard let all = moments.map(\.seen).max(), let from = list.map(\.start).min(), let to = list.map(\.end).max() else { return nil }
        // (What goes on nearly to the end, like words that light up one by one, isn't waited for.)
        let soon = moments.filter { $0.t < (from + to) / 2 }, most = soon.map(\.seen).max() ?? 0
        return moments.filter { $0.seen == all && most * 2 < all || $0.seen == most && $0.t < (from + to) / 2 }.map(\.t).min()
    }
}

extension Prop {
    /// Other times for all keyframes; the curves between them keep their shape.
    public mutating func retime(_ to: [Double], path: Bool) {
        guard to.count == keys.count else { return }
        // In an order in which none has to pass another one.
        for i in keys.indices.reversed() where to[i] > keys[i].t + 1e-9 { moveKey(i, to: to[i], path: path) }
        for i in keys.indices where to[i] < keys[i].t - 1e-9 { moveKey(i, to: to[i], path: path) }
    }

    fileprivate mutating func keepEnds(from old: Double, to new: Double, head: Double, near: Double, path: Bool) {
        // Their times as they were.
        let t = keys.map { $0.t + head }, n = keys.count
        guard n > 1, case let (atStart, atEnd) = (t[0] < near, t[n - 1] > old - near), atStart || atEnd else { return }
        let gaps = (0..<n - 1).map { (i: $0, long: t[$0 + 1] - t[$0]) }, still = gaps.filter { rests($0.i) }
        /// Arriving and leaving are short or simple. Many keyframes over a longer time follow something.
        func brief(_ a: Int, _ b: Int) -> Bool { b - a < 3 || t[b] - t[a] < 1.5 }
        /// Up to keyframe `a` it arrives, from `b` on it leaves. When both don't fit any more they get quicker. False if something else is in the way.
        func fit(_ a: Int, _ b: Int) -> Bool {
            let first = atStart && brief(0, a), last = atEnd && brief(b, n - 1)
            let long = (first ? t[a] : 0) + (last ? old - t[b] : 0), k = long > new ? new / long : 1
            let to = t.indices.map { i in i <= a && first ? t[i] * k : i >= b && last ? new - (old - t[i]) * k : t[i] - head }
            guard zip(to, to.dropFirst()).allSatisfy({ $0 < $1 + 1e-9 }) else { return false }
            retime(to, path: path)
            return true
        }
        if let most = still.max(by: { $0.long < $1.long }) {
            // Between the first rest and the last there can be more. (A short hold is a part of a movement.)
            let real = still.filter { $0.long >= min(1, most.long / 2) }
            if !fit(real[0].i, real[real.count - 1].i + 1) { _ = fit(most.i, most.i + 1) }
        } else if atStart != atEnd {
            // Only one movement, like a fade at the end.
            if brief(0, n - 1) { _ = atStart ? fit(n - 1, n) : fit(-1, 0) }
        } else if let d = gaps.first(where: { $0.long > old * 0.6 }) ?? drift(gaps) { _ = fit(d.i, d.i + 1) }
    }

    /// Between arriving and leaving. nil for what does neither.
    fileprivate func settled(in long: Double, near: Double) -> (from: Double, to: Double)? {
        let t = keys.map(\.t), n = keys.count, atStart = t[0] < near, atEnd = t[n - 1] > long - near
        guard atStart || atEnd else { return nil }
        let gaps = (0..<n - 1).map { (i: $0, long: t[$0 + 1] - t[$0]) }, still = gaps.filter { rests($0.i) || keys[$0.i].out == .hold }
        if let most = still.map(\.long).max(), case let real = still.filter({ $0.long >= min(1, most / 2) }) { return (atStart ? t[real[0].i] : 0, atEnd ? t[real[real.count - 1].i + 1] : long) }
        if atStart != atEnd { return atStart ? (t[n - 1], long) : (0, t[0]) }
        return (gaps.first { $0.long > long * 0.6 } ?? drift(gaps)).map { (t[$0.i], t[$0.i + 1]) }
    }

    /// Where there is as much of it as there ever is.
    fileprivate func full(in long: Double) -> (from: Double, to: Double)? {
        let v = keys.map(\.v.number), top = v.max() ?? 0
        guard top > 0, let a = v.firstIndex(where: { $0 > top * 0.98 }), let b = v.lastIndex(where: { $0 > top * 0.98 }) else { return nil }
        return (a == 0 ? 0 : keys[a].t, b == v.count - 1 ? long : keys[b].t)
    }

    /// The slow way between arriving and leaving: clearly longer than any other from one keyframe to the next.
    private func drift(_ gaps: [(i: Int, long: Double)]) -> (i: Int, long: Double)? {
        let s = gaps.sorted { $0.long > $1.long }
        return s.count > 2 && s[0].long > s[1].long * 1.5 ? s[0] : nil
    }

    /// Nothing changes between keyframe `i` and the next one.
    private func rests(_ i: Int) -> Bool {
        if keys[i].v == keys[i + 1].v { return true }
        guard let a = keys[i].v.components, let b = keys[i + 1].v.components, a.count == b.count else { return false }
        return zip(a, b).allSatisfy { abs($0 - $1) < 1e-6 }
    }
}
