import CoreGraphics
import Foundation
import VFXCore
import VFXRender

/// Finds what people would notice: black gaps, text nobody can read, clips without their file, sound that clips.
enum Check {
    struct Item {
        enum Level: String { case problem, hint }
        var level = Level.problem
        let text: String
        var clips: [ID] = []
        var time: Double?
        /// A command that would put it right.
        var fix: JSON?

        var json: JSON {
            var o: [String: JSON] = ["level": .string(level.rawValue), "text": .string(text)]
            if !clips.isEmpty { o["clips"] = .list(clips) }
            if let time { o["time"] = .number(time.tidy) }
            if let fix { o["fix"] = fix }
            return .object(o)
        }
    }

    // MARK: What the project itself tells

    /// Everything that can be told without drawing. Quick enough to come with every outline.
    static func structure(_ p: Project) -> [Item] {
        let c = p.mainComp
        return files(p) + gaps(p, c) + clips(p, c) + texts(p, c)
    }

    private static func files(_ p: Project) -> [Item] {
        let used = Set(p.comps.flatMap(\.clips).compactMap(\.media))
        var out = p.media.filter { used.contains($0.id) && Places.file($0, project: p.id) == nil }.map { m in
            Item(text: "The file of \(m.label) is missing: \(m.path). Its clips are empty until relink_media says where it is.", clips: p.comps.flatMap(\.clips).filter { $0.media == m.id }.map(\.id))
        }
        for k in p.comps.flatMap(\.clips) {
            if let m = k.media, p.item(m) == nil { out.append(Item(text: "\(k.label) shows media “\(m)”, which isn't in the project.", clips: [k.id])) }
            for e in k.effects where e.enabled && EffectRegistry.shared[e.type] == nil { out.append(Item(text: "\(k.label) has the effect “\(e.type)”, which this version doesn't have.", clips: [k.id])) }
        }
        return out
    }

    /// Shows a picture of its own that can fill the frame.
    private static func isPicture(_ k: Clip, _ c: Comp, _ mattes: Set<ID>) -> Bool {
        guard k.enabled, !c.lane(k.lane).hidden, !mattes.contains(k.id) else { return false }
        if let o = k.props["opacity"], o.keys.isEmpty, o.expression == nil, o.value.number <= 0 { return false }
        switch k.kind {
        case .video, .image, .comp: return true
        case .solid: return !Edits.isGap(k)
        default: return false
        }
    }

    /// Stretches in which only the background shows.
    static func gaps(_ p: Project, _ c: Comp) -> [Item] {
        guard !c.clips.isEmpty, c.background.a < 0.01 || max(c.background.r, c.background.g, c.background.b) < 0.02 else { return [] }
        let mattes = Set(c.clips.compactMap { $0.matte?.clip }), shown = c.clips.filter { isPicture($0, c, mattes) }.sorted { $0.start < $1.start }
        // Text on black is a style of its own when nothing else is there at all.
        guard let last = shown.map(\.end).max() else { return [] }
        var out: [Item] = [], t = 0.0
        for k in shown {
            if k.start > t + c.frame * 1.01 { out.append(Item(text: "The picture is black from \(Show.time(t)) to \(Show.time(k.start)): no clip is there.", time: t)) }
            t = max(t, k.end)
        }
        let end = c.fixedDuration ?? c.duration
        if end > last + c.frame * 1.01 {
            let late = c.clips.filter { $0.end > last + c.frame && $0.enabled }.sorted { $0.end > $1.end }
            let fix: JSON? = late.count == 1 ? ["op": "trim", "project": .string(p.id), "clip": .string(late[0].id), "end": .number(last.tidy)] : .none
            out.append(Item(text: "The picture ends at \(Show.time(last)), but \(late.isEmpty ? "the video" : Finder.some(late, 4)) \(late.count > 1 ? "go" : "goes") on until \(Show.time(end)): black at the end.", clips: late.map(\.id), time: last, fix: fix))
        }
        return out
    }

    private static func clips(_ p: Project, _ c: Comp) -> [Item] {
        var out: [Item] = []
        for k in c.clips where k.enabled {
            if let m = p.item(k.media), m.kind != .image, m.duration > 0, k.props["timeRemap"]?.keys.isEmpty ?? true, k.sourceIn + k.sourceDuration > m.duration + max(0.05, c.frame * 1.5) {
                out.append(Item(text: "\(k.label) goes \(Show.seconds(k.sourceIn + k.sourceDuration - m.duration)) past the end of its file; \(k.kind == .audio ? "it is silent" : "the last frame stands still") there.", clips: [k.id], time: k.end))
            }
            if k.lane == 0, k.kind.isVisual, k.duration < max(0.09, c.frame * 2.5) {
                out.append(Item(text: "\(k.label) is only \(Read.count(c.rate.nearestFrame(k.duration), "frame")) long: that looks like a mistake.", clips: [k.id], time: k.start, fix: ["op": "delete_clips", "project": .string(p.id), "clip": .string(k.id)]))
            }
        }
        return out
    }

    // MARK: Text

    static func isText(_ k: Clip, _ c: Comp) -> Bool { k.kind == .text && k.enabled && !c.lane(k.lane).hidden && !k.prop("text").value.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// The moment a clip has settled in: after it arrived, before it leaves.
    private static func settled(_ k: Clip) -> Double { k.start + k.duration * 0.5 }

    private static func texts(_ p: Project, _ c: Comp) -> [Item] {
        var out: [Item] = []
        let list = c.clips.filter { isText($0, c) }
        for k in list.prefix(400) {
            out += place(k, p, c).map { Item(text: $0, clips: [k.id], time: settled(k)) }
            let letters = letterHeight(k, p, c), least = min(c.size.x, c.size.y) * 0.022
            if letters < least { out.append(Item(text: "\(k.label) is hard to read: its letters are only \(Int(letters)) px high in a frame of \(c.width)×\(c.height). \(Int((least * 1.6).rounded())) or more is comfortable.", clips: [k.id], time: k.start, fix: ["op": "set", "project": .string(p.id), "clip": .string(k.id), "set": ["size": .number((k.prop("size").value.number * least * 1.6 / max(1, letters)).rounded())]])) }
            // What is said at the same time is read faster.
            let n = k.prop("text").value.text.filter { !$0.isWhitespace }.count, need = k.notes == "caption" ? 0.2 + Double(n) / 30 : 0.35 + Double(n) / 24
            if k.duration < need, n > 3 { out.append(Item(text: "\(k.label) shows for only \(Show.seconds(k.duration)), too short to read \(n) letters. \(Show.seconds((need * 1.5 * 10).rounded(.up) / 10)) would do.", clips: [k.id], time: k.start)) }
        }
        var told: Set<String> = []
        for k in list.prefix(200) {
            for o in crossing(k, p, c, except: []) where told.insert([k.id, o.id].sorted().joined(separator: "+")).inserted {
                out.append(Item(text: "\(k.label) and \(o.label) lie over each other from \(Show.time(max(k.start, o.start))) to \(Show.time(min(k.end, o.end))). Give one of them another “position” or time.", clips: [k.id, o.id], time: max(k.start, o.start)))
            }
        }
        return out
    }

    private static func letterHeight(_ k: Clip, _ p: Project, _ c: Comp) -> Double {
        let e = Evaluator(project: p, comp: c), t = settled(k) - k.start
        return e.value(k, "size", at: t).number * abs(e.value(k, "scale", at: t).point.y) / 100
    }

    /// Text and pictures that aren't in the frame, or stick out of it.
    static func place(_ k: Clip, _ p: Project, _ c: Comp) -> [String] {
        guard k.enabled, [.text, .shape, .video, .image, .comp].contains(k.kind), k.duration > 0, let b = Sizing.box(k, p, c, at: settled(k)) else { return [] }
        if Evaluator(project: p, comp: c).value(k, "opacity", at: settled(k) - k.start).number < 5 { return [] }
        let w = c.size.x / 2, h = c.size.y / 2
        if b.max.x <= -w || b.min.x >= w || b.max.y <= -h || b.min.y >= h {
            return ["\(k.label) is outside the frame at \(Show.time(settled(k))): positions count from the middle, so x goes from \(Int(-w)) to \(Int(w)) and y from \(Int(-h)) to \(Int(h))."]
        }
        guard k.kind == .text else { return [] }
        let out = [("left", -w - b.min.x), ("right", b.max.x - w), ("top", -h - b.min.y), ("bottom", b.max.y - h)].filter { $0.1 > c.size.x * 0.004 + 2 }
        return out.isEmpty ? [] : ["\(k.label) sticks out of the frame at the \(Read.list(out.map { "\($0.0) (by \(Int($0.1.rounded(.up))) px)" })). Make it smaller, move it, or let it break into lines with “wrap”."]
    }

    /// Other text a text lies on.
    static func crossing(_ k: Clip, _ p: Project, _ c: Comp, except: Set<ID>) -> [Clip] {
        guard isText(k, c) else { return [] }
        return c.clips.filter { o in
            guard o.id != k.id, !except.contains(o.id), isText(o, c), o.link == nil || o.link != k.link, min(k.end, o.end) - max(k.start, o.start) > 0.15 else { return false }
            return shared(k, o, p, c) > 0.12 && !apart(k, o, p, c)
        }
    }

    /// Whether a picture between two clips fills the frame, so that only the upper one shows.
    private static func apart(_ a: Clip, _ b: Clip, _ p: Project, _ c: Comp) -> Bool {
        let t = (max(a.start, b.start) + min(a.end, b.end)) / 2, low = min(a.lane, b.lane), high = max(a.lane, b.lane)
        return c.clips.contains { m in
            guard m.lane > low, m.lane < high, m.contains(t), m.enabled, !c.lane(m.lane).hidden, [.video, .image, .solid].contains(m.kind), m.effects.isEmpty, m.masks.isEmpty, m.matte == nil, m.blend == .normal, !Edits.isGap(m),
                  Evaluator(project: p, comp: c).value(m, "opacity", at: t - m.start).number > 95, let r = Sizing.box(m, p, c, at: t) else { return false }
            return r.min.x < 2 - c.size.x / 2 && r.min.y < 2 - c.size.y / 2 && r.max.x > c.size.x / 2 - 2 && r.max.y > c.size.y / 2 - 2
        }
    }

    /// How much of the smaller of two clips the other one covers, 0…1, in the middle of the time they have in common.
    private static func shared(_ k: Clip, _ o: Clip, _ p: Project, _ c: Comp) -> Double {
        let t = (max(k.start, o.start) + min(k.end, o.end)) / 2
        guard let x = Sizing.box(k, p, c, at: t), let y = Sizing.box(o, p, c, at: t) else { return 0 }
        let wide = min(x.max.x, y.max.x) - max(x.min.x, y.min.x), high = min(x.max.y, y.max.y) - max(x.min.y, y.min.y)
        guard wide > 0, high > 0 else { return 0 }
        let small = min((x.max.x - x.min.x) * (x.max.y - x.min.y), (y.max.x - y.min.x) * (y.max.y - y.min.y))
        return small > 0 ? wide * high / small : 0
    }

    static func overlaps(_ k: Clip, _ p: Project, _ c: Comp, except: Set<ID> = []) -> [String] {
        let o = crossing(k, p, c, except: except)
        return o.isEmpty ? [] : ["\(k.label) lies over \(Finder.some(o, 4)) while both are on screen. Give it another “position” or time."]
    }

    // MARK: What only shows when it is drawn and heard

    /// Draws frames all over the video and listens to it.
    static func senses(_ p: Project, _ c: Comp, _ tools: Tools, progress: (Double, String) -> Void) -> [Item] {
        // Clips whose file or effect is missing have been told about already.
        var out: [Item] = [], seen: Set<String> = []
        let told = Set(files(p).flatMap(\.clips))
        let main = c.clips.filter { $0.enabled && $0.kind.isVisual && $0.kind != .null && $0.kind != .adjustment && !c.lane($0.lane).hidden }.sorted { $0.start < $1.start }
        let step = max(1, main.count / 28), times = stride(from: 0, to: main.count, by: step).map { settled(main[$0]) }.sorted()
        for (i, t) in times.enumerated() {
            progress(Double(i) / Double(max(1, times.count)) * 0.6, "Looking at \(Show.time(t))")
            do {
                let r = try tools.frame(p, c.id, at: t, side: 256)
                for (id, e) in r.problems.sorted(by: { $0.key < $1.key }) where seen.insert(id + e).inserted {
                    let k = c.clips.first { $0.id == id || $0.effects.contains { $0.id == id } }
                    if let k, told.contains(k.id) { continue }
                    out.append(Item(text: "\(k?.label ?? id) at \(Show.time(t)): \(e)", clips: k.map { [$0.id] } ?? [], time: t))
                }
                if let g = Glance(r.image), g.brightest < 0.03, c.clips.contains(where: { $0.contains(t) && [.video, .image, .comp].contains($0.kind) && $0.enabled }) {
                    out.append(Item(level: .hint, text: "The picture is black at \(Show.time(t)), although a clip is there.", time: t))
                }
            } catch { return out + [Item(text: "The frame at \(Show.time(t)) can't be drawn: \(Show.error(error))", time: t)] }
        }
        for k in main.filter({ !$0.effects.isEmpty }).prefix(60) { out += tools.deserted([k], p, c, at: settled(k)).map { Item(text: $0, clips: [k.id], time: settled(k)) } }
        out += contrast(p, c, tools)
        progress(0.8, "Listening")
        out += sound(p, c, tools)
        return out
    }

    /// Letters that have nearly the brightness of what is behind them.
    private static func contrast(_ p: Project, _ c: Comp, _ tools: Tools) -> [Item] {
        let all = c.clips.filter { isText($0, c) }
        let list = all.filter { k in
            guard k.effects.isEmpty, k.prop("strokeWidth").value.number < 2, k.prop("boxColor").value.color.a < 0.4 else { return false }
            // The second color of a design lies on letters that take care of that already.
            return k.link == nil || !all.contains { $0.id != k.id && $0.link == k.link && $0.start < k.end && $0.end > k.start && shared(k, $0, p, c) > 0.5 }
        }
        let step = max(1, list.count / 10)
        return stride(from: 0, to: list.count, by: step).compactMap { i in
            let k = list[i], t = settled(k)
            var q = p
            Edits.change(k.id, c.id, in: &q) { $0.enabled = false }
            guard let b = Sizing.box(k, p, c, at: t), let r = try? tools.frame(q, c.id, at: t, side: 384), let g = Glance(r.image, width: 192) else { return nil }
            let half = Vec2(c.size.x / 2, c.size.y / 2)
            guard let tone = g.tone(Vec2((b.min.x + half.x) / c.size.x, (b.min.y + half.y) / c.size.y), Vec2((b.max.x + half.x) / c.size.x, (b.max.y + half.y) / c.size.y)) else { return nil }
            let ink = k.prop("color").value.color, letters = 0.2126 * ink.r + 0.7152 * ink.g + 0.0722 * ink.b
            func light(_ v: Double) -> Double { pow(max(0, v), 2.2) + 0.05 }
            let a = light(letters), m = light(tone.mean), ratio = max(a, m) / min(a, m)
            guard ratio < 1.8 else { return nil }
            return Item(text: "\(k.label) is hard to read at \(Show.time(t)): \(letters > 0.5 ? "light" : "dark") letters on a \(tone.mean > 0.5 ? "light" : "dark") picture. Give it a box, an outline or another color.", clips: [k.id], time: t,
                        fix: ["op": "set", "project": .string(p.id), "clip": .string(k.id), "set": ["boxColor": letters > 0.5 ? "#000000B0" : "#FFFFFFD0"]])
        }
    }

    /// Too loud, too quiet, or no sound at all.
    private static func sound(_ p: Project, _ c: Comp, _ tools: Tools) -> [Item] {
        let loud = c.clips.filter { k in k.enabled && !k.muted && !c.lane(k.lane).muted && (k.kind == .audio || k.kind == .comp || k.kind == .video && p.item(k.media)?.hasAudio ?? false) }
        guard !loud.isEmpty else { return c.duration > 3 ? [Item(level: .hint, text: "The video has no sound. Music makes a big difference: add_clip with a sound file.")] : [] }
        let rate = 48_000, seconds = 5.0, end = min(c.duration, 600)
        var peak: Float = 0, at = 0.0, energy = 0.0, count = 0.0, t = 0.0
        while t < end {
            let v = tools.mixer.mix(p, comp: c.id, from: t, count: Int(min(seconds, end - t) * Double(rate)))
            guard !v.isEmpty else { break }
            for (i, x) in v.enumerated() where abs(x) > peak { peak = abs(x); at = t + Double(i / 2) / Double(rate) }
            energy += v.reduce(0.0) { $0 + Double($1 * $1) }
            count += Double(v.count)
            t += seconds
        }
        guard count > 0 else { return [] }
        let level = 10 * log10(max(1e-12, energy / count))
        let there = loud.filter { $0.contains(at) }
        if peak > 1.02 { return [Item(text: "The sound is too loud and distorts, most at \(Show.time(at)) (\((20 * log10(Double(peak))).rounded().short) dB over). Lower the “volume” of \(there.isEmpty ? "the clips there" : Finder.some(there, 4)) to about \(Int(100 / Double(peak) * 0.9)) % of what it is.", clips: there.map(\.id), time: at)] }
        if level < -70 { return [Item(level: .hint, text: "The sound is silent from start to end.")] }
        return level < -34 ? [Item(level: .hint, text: "The sound is very quiet (\(Int(level.rounded())) dB on average). Raise the “volume” of the music or the voice.")] : []
    }
}
