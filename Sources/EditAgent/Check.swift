import CoreGraphics
import EditCore
import EditRender
import Foundation
import ImageIO
import Vision

/// Finds what people would notice: black gaps and bars, text nobody can read or over a face, clips without their file, sound that clips.
enum Check {
    struct Item {
        enum Level: String { case problem, hint }
        var level = Level.problem
        let text: String
        var clips: [ID] = []
        var time: Double?
        /// A command that would put it right.
        var fix: JSON?

        /// With the command, ready to be sent.
        var line: String {
            guard var o = fix?.object, let op = o.removeValue(forKey: "op")?.text else { return text }
            o["project"] = nil
            if let l = o["clip"]?.array, l.count == 1 { o["clip"] = l[0] }
            return "\(text) → \(Show.call(op, .object(o)))"
        }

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
    /// - Parameter dropped: files whose clips were deleted on purpose.
    static func structure(_ p: Project, dropped: Set<ID> = []) -> [Item] {
        let c = p.mainComp
        return files(p) + gaps(p, c) + bars(p, c) + clips(p, c) + hidden(p, c) + texts(p, c) + twice(c) + Effects.waiting(p).map { $0.item(p, clips: true) } + [unused(p, dropped)].compactMap { $0 } + Editing.outgrown(p)
    }

    /// A few files that nobody sees were forgotten; of many somebody chose.
    static func unused(_ p: Project, _ dropped: Set<ID> = []) -> Item? {
        let used = Set(p.comps.flatMap(\.clips).compactMap(\.media)), idle = p.media.filter { !used.contains($0.id) && !dropped.contains($0.id) }
        // A video that shows nothing of all that was brought in for it: its clips were forgotten.
        let seen = p.media.filter { $0.kind != .audio && (used.contains($0.id) || !dropped.contains($0.id)) }
        if !seen.isEmpty, !p.mainComp.clips.isEmpty, !seen.contains(where: { used.contains($0.id) }) {
            return Item(text: "The video shows none of the files that were brought in: \(Read.list(seen.prefix(12).map(\.label))).", fix: ["op": "add_clip", "project": .string(p.id), "media": .string(seen.prefix(12).map(\.id).joined(separator: ", "))])
        }
        guard (1...3).contains(idle.count), used.count >= idle.count else { return nil }
        return Item(level: .hint, text: "\(Read.list(idle.map(\.label))) \(idle.count == 1 ? "is" : "are") in the project, but not in the video.", fix: ["op": "add_clip", "project": .string(p.id), "media": .string(idle.map(\.id).joined(separator: ", "))])
    }

    /// One plain cut among others that all have the same transition was forgotten: as a line with the call that puts it there. Many of them, or every
    /// third one, somebody chose.
    static func plainCut(_ p: Project, _ c: Comp) -> String? {
        let row = Timeline.lane(0, of: c).filter { !Timeline.isGap($0) }, joints = zip(row, row.dropFirst()).filter { abs($0.end - $1.start) < c.frame / 2 }.map(\.1)
        let on = Dictionary(Timeline.transitions(c).compactMap { w in w.from == nil ? nil : w.to.map { ($0, w.transition) } }) { a, _ in a }
        let others = joints.compactMap { on[$0.id] }, bare = joints.indices.filter { on[joints[$0].id] == nil }
        guard others.count > 1, let t = others.first, others.allSatisfy({ $0.type == t.type }), !bare.isEmpty, bare.count * 3 <= joints.count else { return nil }
        let steps = Set(zip(bare, bare.dropFirst()).map { $1 - $0 })
        if steps.count == 1, let s = steps.first, bare[0] < s { return nil }
        let at = bare.map { joints[$0] }, usual = Timeline.newTransition(t.type, on: at[0], atStart: true, in: c).duration
        var call: [String: JSON] = ["project": .string(p.id), "clip": .string(at.map(\.id).joined(separator: ", ")), "transition": .string(t.type)]
        // (Two clips that follow each other would be the cut between them.)
        if at.count > 1 { call["side"] = "start" }
        if others.allSatisfy({ abs($0.duration - t.duration) < 0.01 }), abs(usual - t.duration) > 0.01 { call["duration"] = .number(t.duration.tidy) }
        if !t.params.isEmpty, others.allSatisfy({ $0.params == t.params }) { call["settings"] = .object(t.params.mapValues { JSON.from($0.value) }) }
        return "The \(at.count == 1 ? "cut" : "cuts") at \(Read.list(at.prefix(8).map { Show.time($0.start) })) \(at.count == 1 ? "is" : "are") plain, and the others have \(EffectRegistry.shared[t.type]?.name ?? t.type): \(Show.call("add_transition", .object(call))) puts it there."
    }

    /// Clips that play the same sound as this one at the same time.
    static func doubles(of k: Clip, _ c: Comp) -> [Clip] {
        func sounds(_ x: Clip) -> Bool { x.kind == .audio && x.enabled && !x.muted && !c.lane(x.lane).muted && x.media != nil }
        // (A short piece of a song laid over its end makes it longer.)
        return !sounds(k) ? [] : c.clips.filter { o in o.id != k.id && sounds(o) && o.media == k.media && min(o.end, k.end) - max(o.start, k.start) > min(3, min(o.duration, k.duration) * 0.6) }
    }

    /// The same music on top of itself is loud and hollow, and never meant.
    private static func twice(_ c: Comp) -> [Item] {
        var out: [Item] = [], told: Set<ID> = []
        for k in c.clips.filter({ $0.kind == .audio }).sorted(by: { $0.start < $1.start }) where !told.contains(k.id) {
            let more = doubles(of: k, c)
            guard !more.isEmpty else { continue }
            told.formUnion([k.id] + more.map(\.id))
            out.append(Item(text: "\(Finder.some([k] + more, 4)) are the same sound at the same time, so it is heard \(more.count == 1 ? "twice" : "\(more.count + 1) times").", clips: [k.id] + more.map(\.id), time: more[0].start, fix: ["op": "delete_clips", "clip": .string(more.map(\.id).joined(separator: ", "))]))
        }
        return out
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

    /// A sound, or a group that holds nothing else: there is nothing of it to see.
    static func isHeard(_ k: Clip, _ p: Project, _ deep: Int = 0) -> Bool {
        k.kind == .audio || k.kind == .comp && deep < 9 && p.comp(k.comp).map { c in !c.clips.isEmpty && c.clips.allSatisfy { isHeard($0, p, deep + 1) } } ?? false
    }
    /// Where the pictures on the main lane end. In a group of sounds there are none.
    private static func pictureEnd(_ c: Comp, _ p: Project) -> Double { Timeline.lane(0, of: c).last { !isHeard($0, p) }?.end ?? 0 }

    /// Shows a picture of its own that can fill the frame.
    private static func isPicture(_ k: Clip, _ c: Comp, _ mattes: Set<ID>) -> Bool { !mattes.contains(k.id) && hiding(k, c) == nil && fills(k) }

    /// Why nothing of a clip is seen, and what shows it again.
    private static func hiding(_ k: Clip, _ c: Comp) -> (why: String, fix: [String: JSON])? {
        if !k.enabled { return ("switched off", ["op": "set", "set": ["enabled": true]]) }
        if c.lane(k.lane).hidden { return ("on a hidden lane", ["op": "set_lane", "lane": .num(k.lane), "hidden": false]) }
        if let o = k.props["opacity"], o.keys.isEmpty, o.expression == nil, o.value.number <= 0 { return ("at 0% opacity", ["op": "set", "set": ["opacity": 100]]) }
        return nil
    }

    private static func fills(_ k: Clip) -> Bool {
        switch k.kind {
        case .video, .image, .comp: return true
        // Behind snow, audio bars and the like it stays black.
        case .solid: return k.prop("color").value.color.a > 0.01 || k.effects.contains { $0.enabled && (Adding.filling.contains($0.type) || CustomEffects.isMine($0.type)) }
        default: return false
        }
    }

    private static func isBlack(_ c: Comp) -> Bool { c.background.a < 0.01 || max(c.background.r, c.background.g, c.background.b) < 0.02 }

    /// Stretches in which only the background shows.
    static func gaps(_ p: Project, _ c: Comp) -> [Item] {
        guard !c.clips.isEmpty, isBlack(c) else { return [] }
        let mattes = Set(c.clips.compactMap { $0.matte?.clip }), shown = c.clips.filter { isPicture($0, c, mattes) && !isHeard($0, p) }.sorted { $0.start < $1.start }
        // Text on black is a style of its own when nothing else is there at all.
        guard let last = shown.map(\.end).max() else { return [] }
        let others = c.clips.filter { k in hiding(k, c) == nil && [.text, .shape, .solid].contains(k.kind) && !Timeline.isGap(k) && !mattes.contains(k.id) && !shown.contains { $0.id == k.id } }
        /// What is seen there on black. A few words are a style of their own.
        func seen(_ a: Double, _ b: Double) -> (clips: [Clip], card: Bool) {
            let l = others.filter { min($0.end, b) - max($0.start, a) > c.frame }
            return (l, l.contains { $0.kind == .text && min($0.end, b) - max($0.start, a) > (b - a) * 0.6 })
        }
        /// A picture that is there and can't be seen: whoever hears that no clip is there adds another one.
        func dark(_ a: Double, _ b: Double) -> (text: String, fix: JSON)? {
            let l = c.clips.filter { k in min(k.end, b) - max(k.start, a) > c.frame && !Timeline.isGap(k) && !mattes.contains(k.id) && fills(k) && hiding(k, c) != nil }
            guard let h = l.first.flatMap({ hiding($0, c) }), case let same = l.filter({ hiding($0, c)?.fix == h.fix }) else { return nil }
            var fix = h.fix.merging(["project": .string(p.id)]) { a, _ in a }
            if fix["lane"] == nil { fix["clip"] = .string(same.map(\.id).joined(separator: ", ")) } else if c.id != p.main { fix["comp"] = .string(c.id) }
            return ("\(Finder.some(same, 3)) \(same.count == 1 ? "is" : "are") there, but \(h.why).", .object(fix))
        }
        var out: [Item] = [], t = 0.0
        for k in shown {
            if k.start > t + c.frame * 1.01 {
                let on = seen(t, k.start), when = "from \(Show.time(t)) to \(Show.time(k.start))", off = dark(t, k.start)
                out.append(Item(level: on.card ? .hint : .problem, text: on.clips.isEmpty ? "The picture is black \(when): \(off?.text ?? "no clip is there.")" : "The picture is black behind \(Finder.some(on.clips, 3)) \(when): \(off?.text ?? "nothing else is there.")", clips: on.clips.map(\.id), time: t, fix: off?.fix))
            }
            t = max(t, k.end)
        }
        let end = c.fixedDuration ?? c.duration
        if end > last + c.frame * 1.01 {
            if let off = dark(last, end) { return out + [Item(level: seen(last, end).card ? .hint : .problem, text: "The picture is black from \(Show.time(last)) to \(Show.time(end)): \(off.text)", time: last, fix: off.fix)] }
            let late = c.clips.filter { $0.end > last + c.frame && $0.enabled }.sorted { $0.end > $1.end }
            /// Each ends there, a title as one thing.
            func ended(_ l: [Clip]) -> JSON? {
                let all = Titles.each(l, c), ways = all.prefix(12).compactMap { title, named in ending(Titles.main(title) ?? named[0], at: last, c) }
                guard ways.count == min(12, all.count) else { return nil }
                let ops = ways.map { w -> [String: JSON] in w.args.merging(["op": .string(w.name)]) { a, _ in a } }
                return ops.count == 1 ? .object(ops[0].merging(["project": .string(p.id)]) { a, _ in a }) : ["op": "batch", "project": .string(p.id), "ops": .array(ops.map(JSON.object))]
            }
            /// Earlier, over the pictures. (In the row of the main lane it would go between them.)
            func move(_ l: [Clip], to t: Double) -> JSON {
                var o: [String: JSON] = ["op": "move", "project": .string(p.id), "clip": .string(l.map(\.id).joined(separator: ", ")), "to": .number(max(0, t).tidy)]
                if c.magnetic, l.contains(where: { $0.lane == 0 }) { o["lane"] = 1 }
                return .object(o)
            }
            let fix: JSON? = late.contains { $0.kind == .audio } && late.allSatisfy { $0.kind == .audio && $0.start < last - c.frame } ? late.count == 1 ? .object((Tune.fit(late[0], until: last).object ?? [:]).merging(["op": "set", "project": .string(p.id)]) { a, _ in a }) : ["op": "end_with_picture", "project": .string(p.id), "comp": .string(c.id)] : late.count != 1 ? late.isEmpty || late.contains { $0.kind == .audio } ? .none
                // Words that hang over the end go back together, as far as they do. (From the start there is no way back: they end with the picture.)
                : (late.map(\.start).min() ?? 0) >= end - last - c.frame ? move(late.sorted { $0.start < $1.start }, to: (late.map(\.start).min() ?? 0) - (end - last))
                : late.allSatisfy { $0.start < last - c.frame } ? ended(late) : .none
                // (What begins after the last picture has nothing to be trimmed to: it goes under the pictures, or over the last one.)
                : late[0].start < last - c.frame ? ended(late)
                : move([late[0]], to: late[0].kind == .audio ? 0 : last - late[0].duration)
            if seen(last, end).card { return out + [Item(level: .hint, text: "The last picture ends at \(Show.time(last)); after it \(Finder.some(late, 4)) \(late.count == 1 ? "is" : "are") on black until \(Show.time(end)).", clips: late.map(\.id), time: last)] }
            out.append(Item(text: "The picture ends at \(Show.time(last)), but \(late.isEmpty ? "the video" : Finder.some(late, 4)) \(late.count > 1 ? "go" : "goes") on until \(Show.time(end)): black at the end.", clips: late.map(\.id), time: last, fix: fix))
        }
        return out
    }

    /// Black beside pictures of another shape than the frame.
    private static func bars(_ p: Project, _ c: Comp) -> [Item] {
        guard isBlack(c) else { return [] }
        let mattes = Set(c.clips.compactMap { $0.matte?.clip }), shown = c.clips.filter { isPicture($0, c, mattes) && !isHeard($0, p) }.sorted { $0.start < $1.start }.prefix(150)
        var found: [(share: Double, sides: String, clips: [Clip])] = []
        for k in shown where k.kind != .solid {
            guard let (share, sides) = open(beside: k, shown.filter { $0.contains(settled(k)) }, p, c) else { continue }
            if let i = found.firstIndex(where: { $0.sides == sides && abs($0.share - share) < 0.08 }) { found[i].clips.append(k) } else { found.append((share, sides, [k])) }
        }
        return found.prefix(4).map { share, sides, list in
            let own = list.filter { Structure.showsBars($0, p, c) && $0.lane == 0 && !c.isLocked($0) }, fix: JSON? = own.isEmpty ? nil : ["op": "fit_media", "project": .string(p.id), "clip": .list(own.map(\.id))]
            let text = "\(Finder.some(list, 5)) \(list.count == 1 ? "leaves" : "leave") the frame black \(sides): only \(Int((share * 100).rounded())) % of it is picture."
            return Item(level: own.isEmpty || share > 0.7 ? .hint : .problem, text: text + (own.isEmpty ? "" : " Fill it with a blurred copy behind, or crop with \"style\": \"crop\":"), clips: list.map(\.id), time: settled(list[0]), fix: fix)
        }
    }

    /// How much of the frame is covered while a clip shows, and on which sides it isn't. Nil when it is full, or when another clip is the largest there.
    private static func open(beside k: Clip, _ others: [Clip], _ p: Project, _ c: Comp) -> (share: Double, sides: String)? {
        // (A soft copy of itself reaches as far as the frame.)
        let boxes = others.compactMap { o in o.blursBars ? (id: o.id, a: c.size * -0.5, b: c.size * 0.5) : Sizing.box(o, p, c, at: settled(k)).map { (id: o.id, a: $0.min, b: $0.max) } }
        guard boxes.max(by: { ($0.b.x - $0.a.x) * ($0.b.y - $0.a.y) < ($1.b.x - $1.a.x) * ($1.b.y - $1.a.y) })?.id == k.id else { return nil }
        func free(_ x: Double, _ y: Double) -> Bool { !boxes.contains { $0.a.x <= x * c.size.x && $0.b.x >= x * c.size.x && $0.a.y <= y * c.size.y && $0.b.y >= y * c.size.y } }
        let steps = (0..<24).map { (Double($0) + 0.5) / 24 - 0.5 }, holes = steps.reduce(0) { n, x in n + steps.filter { free(x, $0) }.count }, share = 1 - Double(holes) / 576
        guard share < 0.95 else { return nil }
        var sides: [String] = []
        if steps.allSatisfy({ free(-0.48, $0) }) { sides.append("left") }
        if steps.allSatisfy({ free(0.48, $0) }) { sides.append("right") }
        if steps.allSatisfy({ free($0, -0.48) }) { sides.append("top") }
        if steps.allSatisfy({ free($0, 0.48) }) { sides.append("bottom") }
        return (share, sides.isEmpty ? "beside it" : sides.count == 4 ? "all around" : "at the \(Read.list(sides))")
    }

    private static func clips(_ p: Project, _ c: Comp) -> [Item] {
        var out: [Item] = []
        for k in c.clips where k.enabled {
            if let s = short(k, p, c) { out.append(s) }
            if let m = p.item(k.media), m.width > 0, k.kind.isVisual, k.realEffects.isEmpty {
                let s = Sizing.shown(k, p, c, at: k.duration / 2), by = min(s.x / Double(m.width), s.y / Double(m.height))
                if by > 2.6 { out.append(Item(level: .hint, text: "\(k.label) is only \(m.width)×\(m.height) px and is shown \(((by * 10).rounded() / 10).short) times as large, so it looks soft. Show it smaller, or use a larger file.", clips: [k.id], time: k.start)) }
            }
            if k.kind == .audio, p.isHeard(k, in: c), k.duration > 5, k.end > c.duration - 0.3, let m = p.item(k.media), m.duration - k.sourceIn - k.sourceDuration > 0.4, k.prop("fadeOut").value.number < 0.2, k.props["volume"]?.keys.isEmpty ?? true {
                out.append(Item(level: .hint, text: "\(k.label) breaks off at the end of the video instead of fading away.", clips: [k.id], time: k.end, fix: ["op": "set", "project": .string(p.id), "clip": .string(k.id), "set": ["fadeOut": 2]]))
            }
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
        for (i, k) in list.prefix(200).enumerated() {
            for o in crossing(k, p, c, except: [], among: list[(i + 1)...]) where told.insert([k.id, o.id].sorted().joined(separator: "+")).inserted {
                if says(k) == says(o) {
                    let new = (Int(k.id.dropFirst()) ?? 0) > (Int(o.id.dropFirst()) ?? 0) ? k : o
                    out.append(Item(text: "\(k.label) and \(o.label) say the same at the same time, one over the other. Only one of them is needed.", clips: [k.id, o.id], time: max(k.start, o.start), fix: ["op": "delete_clips", "project": .string(p.id), "clip": .string(new.id)]))
                    continue
                }
                out.append(Item(text: "\(k.label) and \(o.label) lie over each other from \(Show.time(max(k.start, o.start))) to \(Show.time(min(k.end, o.end))). Give one of them another “position” or time.", clips: [k.id, o.id], time: max(k.start, o.start)))
            }
        }
        return out
    }

    /// What a text says, whatever its case. (“★★★” and “→” have no letters.)
    private static func says(_ k: Clip) -> String { let s = k.prop("text").value.text, w = Easing.key(s); return w.isEmpty ? s.trimmingCharacters(in: .whitespacesAndNewlines) : w }

    private static func letterHeight(_ k: Clip, _ p: Project, _ c: Comp) -> Double {
        let e = Evaluator(project: p, comp: c), t = settled(k) - k.start
        return e.value(k, "size", at: t).number * abs(e.value(k, "scale", at: t).point.y) / 100
    }

    /// Text and pictures that aren't in the frame, or stick out of it.
    static func place(_ k: Clip, _ p: Project, _ c: Comp) -> [String] {
        guard k.enabled, [.text, .shape, .video, .image, .comp].contains(k.kind), k.duration > 0, let b = Sizing.box(k, p, c, at: settled(k)) else { return [] }
        if Evaluator(project: p, comp: c).value(k, "opacity", at: settled(k) - k.start).number < 5 { return [] }
        let w = c.size.x / 2, h = c.size.y / 2
        func isOut(_ b: (min: Vec2, max: Vec2)) -> Bool { b.max.x <= -w || b.min.x >= w || b.max.y <= -h || b.min.y >= h }
        // (Credits and tickers pass through the frame. They are longer than it is, or gone again in their middle.)
        let way = [0.35, 0.65].compactMap { Sizing.box(k, p, c, at: k.start + k.duration * $0)?.min }
        if way.count == 2, abs(way[0].x - way[1].x) > w * 0.08 || abs(way[0].y - way[1].y) > h * 0.08, stride(from: 0.02, to: 1, by: 0.06).contains(where: { t in Sizing.box(k, p, c, at: k.start + k.duration * t).map { !isOut(($0.min, $0.max)) } ?? false }) { return [] }
        if isOut((b.min, b.max)) {
            return ["\(k.label) is outside the frame at \(Show.time(settled(k))): positions count from the middle, so x goes from \(Int(-w)) to \(Int(w)) and y from \(Int(-h)) to \(Int(h))."]
        }
        guard k.kind == .text else { return [] }
        let out = [("left", -w - b.min.x), ("right", b.max.x - w), ("top", -h - b.min.y), ("bottom", b.max.y - h)].filter { $0.1 > c.size.x * 0.004 + 2 }
        return out.isEmpty ? [] : ["\(k.label) sticks out of the frame at the \(Read.list(out.map { "\($0.0) (by \(Int($0.1.rounded(.up))) px)" })). Make it smaller, move it, or let it break into lines with “wrap”."]
    }

    /// Other text a text lies on, of all or of `some`.
    static func crossing(_ k: Clip, _ p: Project, _ c: Comp, except: Set<ID>, among some: ArraySlice<Clip>? = nil) -> [Clip] {
        guard isText(k, c) else { return [] }
        return (some ?? c.clips[...]).filter { o in
            guard min(k.end, o.end) - max(k.start, o.start) > 0.15, o.id != k.id, !except.contains(o.id), isText(o, c), o.link == nil || o.link != k.link else { return false }
            return shared(k, o, p, c) > 0.12 && !apart(k, o, p, c)
        }
    }

    /// Words that came to lie over others because their times changed: a shorter clip of the main lane takes along what lies over the next ones.
    static func crossed(_ p: Project, since old: Project) -> [String] {
        p.comps.flatMap { c -> [String] in
            guard let was = old.comp(c.id), was.clips != c.clips else { return [] }
            let before = Dictionary(was.clips.map { ($0.id, $0) }) { a, _ in a }, list = c.clips.filter { before[$0.id] != nil && isText($0, c) }.sorted { $0.start < $1.start }
            // (Two titles of several clips are told about once.)
            func title(_ k: Clip) -> (id: ID, start: Double, end: Double) { let t = Titles.parts(k.id, c); return (t.first?.id ?? k.id, t.map(\.start).min() ?? k.start, t.map(\.end).max() ?? k.end) }
            var out: [String] = [], more = 0, told: Set<[ID]> = []
            for (i, k) in list.enumerated() {
                for o in list[(i + 1)...] {
                    if o.start > k.end - 0.15 { break }
                    guard let a = before[k.id], let b = before[o.id], min(a.end, b.end) - max(a.start, b.start) <= 0.15, o.link == nil || o.link != k.link, shared(k, o, p, c) > 0.12, !apart(k, o, p, c) else { continue }
                    let first = title(k), next = title(o)
                    guard told.insert([first.id, next.id]).inserted else { continue }
                    if out.count == 2 { more += 1; continue }
                    let fits = first.end + next.end - next.start < Edits.pictureEnd(c) + c.frame && !c.isLocked(o)
                    out.append("\(k.label) and \(o.label) lie over each other now, from \(Show.time(max(k.start, o.start))) to \(Show.time(min(k.end, o.end))). \(fits ? "To let \(o.id) come after \(k.id): \(Show.call("move", ["clip": .string(o.id), "to": .number(first.end.tidy)]))." : "Give one of them another “position” or time.")")
                }
            }
            return more == 0 ? out : out + ["So do \(more) more."]
        }
    }

    /// The call that lets a clip end at a moment. A title that would be too short for its words then goes there as it is, if there is room for it.
    private static func ending(_ k: Clip, at end: Double, _ c: Comp) -> (name: String, args: [String: JSON])? {
        let title = Titles.parts(k.id, c), long = (title.map(\.end).max() ?? k.end) - (title.map(\.start).min() ?? k.start)
        if title.isEmpty || Titles.canEnd(title, at: end, c) { return ("trim", ["clip": .string(k.id), "end": .number(end.tidy)]) }
        return long < end + c.frame / 2 ? ("move", ["clip": .string(k.id), "to": .number(max(0, end - long).tidy)]) : nil
    }

    /// What can't be seen any more, or not yet, because a picture in front of it fills the frame. (Pictures of the main lane are there to be laid over, words aren't.)
    static func buried(_ p: Project, since old: Project?) -> [String] {
        p.comps.flatMap { c -> [String] in
            let was = old?.comp(c.id), before = Dictionary((was?.clips ?? []).map { ($0.id, $0) }) { a, _ in a }, mattes = Set(c.clips.compactMap { $0.matte?.clip })
            guard old == nil || was != nil else { return [] }
            let all = was?.lanes != c.lanes || was?.size != c.size, new = all ? c.clips : c.clips.filter { before[$0.id] != $0 }, ids = Set(new.map(\.id))
            /// The pictures in front of a clip, from when to when they hide it for the longest, and for how much of its time in all.
            func under(_ k: Clip, _ p: Project, _ c: Comp) -> (over: [Clip], from: Double, to: Double, share: Double)? {
                guard k.enabled, !c.lane(k.lane).hidden, k.kind == .text ? isText(k, c) : [.shape, .video, .image, .solid, .comp].contains(k.kind) && !Timeline.isGap(k) && !isHeard(k, p) else { return nil }
                let over = c.clips.filter { $0.lane > k.lane && ($0.link == nil || $0.link != k.link) && $0.start < k.end && $0.end > k.start && hides($0, at: (max($0.start, k.start) + min($0.end, k.end)) / 2, p, c) }.sorted { $0.start < $1.start }
                var parts: [(from: Double, to: Double)] = []
                // (What shows for a moment between two of them nobody sees, and a flash is over before anybody misses anything.)
                for m in over { if let l = parts.last, m.start < l.to + 0.2 { parts[parts.count - 1].to = min(k.end, max(l.to, m.end)) } else { parts.append((max(m.start, k.start), min(m.end, k.end))) } }
                guard let x = parts.max(by: { $0.to - $0.from < $1.to - $1.from }), x.to - x.from > k.duration * 0.4 else { return nil }
                return (over.filter { $0.start < x.to && $0.end > x.from }, x.from, x.to, parts.reduce(0) { $0 + $1.to - $1.from } / k.duration)
            }
            let gone = c.clips.filter { k in
                guard k.lane != 0 || k.kind == .text, !mattes.contains(k.id), ids.contains(k.id) || new.contains(where: { $0.lane > k.lane && $0.start < k.end && $0.end > k.start }), let x = under(k, p, c) else { return false }
                // (What was hidden before is known, unless it was on the main lane or for much less of its time.)
                return before[k.id].flatMap { k in k.lane == 0 && k.kind != .text ? nil : old.flatMap { o in was.flatMap { under(k, o, $0) } } }.map { x.share - $0.share > 0.2 } ?? true
            }
            var found: [(over: [Clip], what: [(clip: Clip, name: String)], from: Double, to: Double, isPart: Bool)] = []
            for (title, hid) in Titles.each(gone, c) {
                // (Of a title that can be read, only what is gone of it.)
                let isAll = !title.isEmpty && title.allSatisfy { k in !isText(k, c) || hid.contains { $0.id == k.id } }, main = Titles.main(title) ?? hid[0]
                for k in isAll ? [main] : hid {
                    guard let x = under(k, p, c) ?? under(hid[0], p, c) else { continue }
                    let name = isAll ? "the title \(Titles.ids(title)) “\(main.says)”" : k.label, isPart = x.to - x.from < k.duration - 0.2
                    if let i = found.firstIndex(where: { $0.over.map(\.id) == x.over.map(\.id) }) {
                        found[i].what.append((k, name))
                        (found[i].from, found[i].to, found[i].isPart) = (min(found[i].from, x.from), max(found[i].to, x.to), found[i].isPart || isPart)
                    } else { found.append((x.over, [(k, name)], x.from, x.to, isPart)) }
                }
            }
            let more = found.dropFirst(2).reduce(0) { $0 + $1.what.count }
            return found.prefix(2).map { x in
                let one = x.what.count == 1, names = x.what.prefix(4).map(\.name)
                // (Where both fill the frame one of them hides the other, and what is locked stays where it is.)
                let way = x.what.count > 12 || x.what.contains { k in c.lane(k.clip.lane).locked || hides(k.clip, at: settled(k.clip), p, c) } ? "" : " To bring \(one ? "it" : "them") to the front: \(Show.call("move", ["clip": .string(x.what.map(\.clip.id).joined(separator: ", ")), "lane": "front"]))."
                // (In the row of the main lane something comes after them, and that closes up.)
                let row = !way.isEmpty && c.magnetic && x.what.contains { k in k.clip.lane == 0 && c.clips.contains { $0.lane == 0 && $0.start > k.clip.start } } ? " The clips after \(one ? "it" : "them") on the main lane start earlier then." : ""
                return "\(Show.big(x.what.count > 4 ? "\(names.joined(separator: ", ")) and \(x.what.count - 4) more" : Read.list(names))) can't be seen\(x.isPart ? " from \(Show.time(x.from)) to \(Show.time(x.to))" : ""): \(Finder.some(x.over, 3)) \(x.over.count == 1 ? "lies" : "lie") in front of \(one ? "it" : "them") and \(x.over.count == 1 ? "fills" : "fill") the frame.\(way)\(row)"
            } + (more == 0 ? [] : ["\(more) more can't be seen either."])
        }
    }

    /// Words, sound and grades that go on after the last picture, over nothing, and how they end with it: those that are new, and those that didn't,
    /// or not that long, before the last change.
    static func outlasting(_ p: Project, since old: Project?) -> [String] {
        // (A picture above the main lane is one, too, when it is as wide or as high as the frame. What a group shows nobody knows without looking.)
        func seen(_ c: Comp, _ p: Project) -> Double {
            let main = pictureEnd(c, p)
            return max(main, c.clips.filter { k in
                guard k.lane > 0, k.enabled, k.end > main, !isHeard(k, p) else { return false }
                let at = k.start + k.duration / 2
                if k.kind == .comp || hides(k, at: at, p, c) { return true }
                guard [.video, .image].contains(k.kind), !isGlassy(k, p), let r = Sizing.box(k, p, c, at: at) else { return false }
                return r.max.x - r.min.x > c.size.x - 2 || r.max.y - r.min.y > c.size.y - 2
            }.map(\.end).max() ?? 0)
        }
        return p.comps.compactMap { c -> String? in
            let was = old?.comp(c.id), pictures = seen(c, p), before = was.map { seen($0, old ?? p) } ?? 0, e = c.frame
            guard pictures > e, was?.clips != c.clips else { return nil }
            let late = c.clips.filter { k in
                guard k.lane != 0, k.enabled, k.kind != .null, k.end > pictures + e else { return false }
                // (A song that was there first waits for its pictures.)
                return was?.clip(k.id).map { before > 0 && k.end - pictures > max(0, $0.end - before) + e } ?? true
            }.sorted { ($0.start, $0.lane) < ($1.start, $1.lane) }
            guard let end = late.map(\.end).max(), end > c.duration - e else { return nil }
            // (A title is one thing, whichever of its clips comes last.)
            struct Late { let clip: Clip, name: String, start: Double, end: Double }
            let all = late.filter { $0.kind == .audio }.map { Late(clip: $0, name: $0.label, start: $0.start, end: $0.end) } + Titles.each(late.filter { $0.kind != .audio }, c).map { title, named in
                let main = Titles.main(title) ?? named[0]
                return Late(clip: main, name: title.isEmpty ? main.label : "the title \(Titles.ids(title)) “\(main.says)”", start: title.map(\.start).min() ?? main.start, end: title.map(\.end).max() ?? main.end)
            }
            guard let first = all.first else { return nil }
            var way = ""
            // What begins under a picture ends with the last one. What only begins after it has nothing to play to.
            let under = all.filter { $0.start < pictures - e }, after = all.filter { $0.start >= pictures - e }, isSound = first.clip.kind == .audio
            func fit(_ x: Late) -> String? { x.clip.kind == .audio ? Show.call("set", Tune.fit(x.clip, until: pictures)) : ending(x.clip, at: pictures, c).map { Show.call($0.name, .object($0.args)) } }
            let ends = under.prefix(4).compactMap(fit).joined(separator: ", then ")
            // (A song from the start that went along with the first picture belongs there again.)
            let went = all.count == 1 && isSound && first.start > e && was?.clip(first.clip.id).map { $0.start < e } ?? false
            if all.contains(where: { c.isLocked($0.clip) }) {}
            else if after.isEmpty, !went { way = ends.isEmpty ? "" : " To let \(all.count == 1 ? "it" : "them") end with the picture: \(ends)." }
            // (Under the pictures it would be heard twice where it plays already.)
            else if all.count == 1, isSound, !went, let twin = c.clips.first(where: { $0.id != first.clip.id && $0.kind == .audio && $0.media == first.clip.media && $0.start < pictures - e }) { way = " \(Show.big(twin.id)) plays the same under the pictures already. To take this one away: \(Show.call("delete_clips", ["clip": .string(first.clip.id)]))." }
            else if all.count == 1, isSound { way = " \(went ? "It begins at \(Show.time(first.start)) now. " : "")To have it under the pictures\(went ? " from the start" : ""): \(first.end - first.start > pictures ? Show.call("set", Tune.fit(first.clip, until: pictures, from: 0)) : Show.call("move", ["clip": .string(first.clip.id), "to": 0]))." }
            else if all.count == 1 { way = " To lay it over the last picture: \(Show.call("move", ["clip": .string(first.clip.id), "to": .number(max(0, pictures - (first.end - first.start)).tidy)]))." }
            else if all.allSatisfy({ $0.clip.kind == .audio }) { way = " To let the sound end with the picture: \(ends)\(under.isEmpty ? "" : ", then ")\(Show.call("delete_clips", ["clip": .string(after.map(\.clip.id).joined(separator: ", "))]))." }
            let place = c.id == p.main ? "" : " in “\(c.name)”"
            let who = all.count > 4 ? "\(all.prefix(3).map(\.name).joined(separator: ", ")) and \(all.count - 3) more" : Read.list(all.map(\.name)), far = end - (all.map(\.end).min() ?? end) > e ? "up to " : ""
            return "\(Show.big(who)) \(all.count == 1 ? "goes" : "go") on \(far)\(Show.seconds(end - pictures)) after the last picture\(pictures > pictureEnd(c, p) + e ? "" : " on the main lane")\(place), which ends at \(Show.time(pictures)); the background is \(c.background == .black ? "black" : "empty") there.\(way)"
        }
    }

    /// Whether a picture between two clips fills the frame, so that only the upper one shows.
    private static func apart(_ a: Clip, _ b: Clip, _ p: Project, _ c: Comp) -> Bool {
        let t = (max(a.start, b.start) + min(a.end, b.end)) / 2, low = min(a.lane, b.lane), high = max(a.lane, b.lane)
        return c.clips.contains { $0.lane > low && $0.lane < high && hides($0, at: t, p, c) }
    }

    /// Whether a picture lies in front of it, so that nobody sees it.
    static func isBehind(_ k: Clip, _ p: Project, _ c: Comp, except: ID? = nil) -> Bool {
        let t = settled(k)
        return c.clips.contains { $0.lane > k.lane && $0.id != except && hides($0, at: t, p, c) }
    }

    /// Whether a clip fills the frame at a moment, so that nothing of what lies below it is seen. Grades and the soft copy behind a picture of
    /// another shape change nothing about that; with other effects nobody knows without looking.
    static func hides(_ m: Clip, at t: Double, _ p: Project, _ c: Comp) -> Bool {
        guard m.contains(t), m.enabled, !c.lane(m.lane).hidden, [.video, .image, .solid, .comp].contains(m.kind), m.masks.isEmpty, m.matte == nil, m.blend == .normal, !Timeline.isGap(m), !Output.isClear(m),
              !c.clips.contains(where: { $0.matte?.clip == m.id }), Evaluator(project: p, comp: c).value(m, "opacity", at: t - m.start).number > 95,
              m.realEffects.allSatisfy({ e in !e.enabled || EffectRegistry.shared[e.type].map { $0.category == .color || $0.kind == .generator && !isFaint(e) } ?? false }), !isGlassy(m, p) else { return false }
        if m.blursBars { return true }
        // What a color or a group is made of can be half clear.
        if m.kind == .solid, m.prop("color").value.color.a < 0.95, !m.effects.contains(where: { $0.enabled && Adding.filling.contains($0.type) }) { return false }
        if m.kind == .comp { guard let i = m.comp, let inner = p.comp(i), !inner.clips.contains(where: { x in x.comp.map { p.comp($0, contains: i) } ?? false }), case let s = m.sourceTime(at: t - m.start), inner.clips.contains(where: { hides($0, at: s, p, inner) }) else { return false } }
        guard let r = Sizing.box(m, p, c, at: t) else { return false }
        return r.min.x < 2 - c.size.x / 2 && r.min.y < 2 - c.size.y / 2 && r.max.x > c.size.x / 2 - 2 && r.max.y > c.size.y / 2 - 2
    }

    /// A gradient that ends in nothing, or one that is only half there.
    private static func isFaint(_ e: Effect) -> Bool {
        e.params.values.contains { if case .color(let c) = $0.value { return c.a < 0.99 }; return false } || ["mix", "opacity"].contains { e.params[$0].map { $0.value.number < 95 || !$0.keys.isEmpty || $0.expression != nil } ?? false }
    }

    /// A logo or a frame from a file: it has clear parts.
    private static func isGlassy(_ k: Clip, _ p: Project) -> Bool {
        guard k.kind == .image, let m = p.item(k.media), let u = Places.file(m, project: p.id), let s = CGImageSourceCreateWithURL(u as CFURL, nil) else { return false }
        return (CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any])?[kCGImagePropertyHasAlpha] as? Bool ?? false
    }

    /// Whether some of it can really be seen through. (A screenshot could have clear parts by its kind of file, and is solid.)
    static func isClear(_ k: Clip, _ p: Project) -> Bool {
        let n = 96
        guard isGlassy(k, p), let u = p.item(k.media).flatMap({ Places.file($0, project: p.id) }), let s = CGImageSourceCreateWithURL(u as CFURL, nil),
              let i = CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: n * 2] as CFDictionary),
              let g = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        g.draw(i, in: CGRect(x: 0, y: 0, width: n, height: n))
        guard let dots = g.data?.assumingMemoryBound(to: UInt8.self) else { return false }
        return (0..<n * n).contains { dots[$0 * 4 + 3] < 128 }
    }

    /// Music or a grade for all of it that ends before the picture does: the video got longer since, or the song is short.
    static func short(_ k: Clip, _ p: Project, _ c: Comp) -> Item? {
        // (Every clip comes by here, and to find the end of the picture all the others are looked at.)
        guard [.audio, .adjustment].contains(k.kind) else { return nil }
        let end = pictureEnd(c, p), left = end - k.end, isSound = k.kind == .audio
        // (Two seconds of a song, and then ten without: it is the only one, and there is more of it.)
        let only = isSound && Timeline.handles(k, in: p).after > left - c.frame && !c.clips.contains { $0.kind == .audio && $0.id != k.id }
        guard isSound || k.kind == .adjustment && k.effects.contains(where: \.enabled), left > (isSound ? 1 : 0.2), k.start < 1, k.duration > end * (only ? 0 : isSound ? 0.4 : 0.7), k.enabled, !k.muted, !c.lane(k.lane).hidden, !c.lane(k.lane).muted else { return nil }
        let own: [String: JSON] = ["op": "trim", "project": .string(p.id)], fit = JSON.object(own.merging(["clip": .string(k.id), "end": .number(end.tidy)]) { a, _ in a })
        func item(_ s: String, _ fix: JSON?) -> Item { Item(level: .hint, text: "\(k.label) ends at \(Show.time(k.end)), \(Show.seconds(left)) before the picture\(s)", clips: [k.id], time: k.end, fix: fix) }
        guard isSound else { return item(", which looks different from there on.", fit) }
        guard p.item(k.media)?.isMusic ?? false, !c.clips.contains(where: { $0.kind == .audio && $0.id != k.id && $0.end > k.end + 0.5 }) else { return nil }
        if Timeline.handles(k, in: p).after > left - c.frame { return item(".", .object((Tune.fit(k, until: end).object ?? [:]).merging(["op": "set", "project": .string(p.id)]) { a, _ in a })) }
        // Pictures can be as short as one likes.
        let row = Timeline.lane(0, of: c), each = (k.end / Double(max(1, row.count)) * 100).rounded(.down) / 100
        return row.allSatisfy { $0.kind == .image } && each > 0.5
            ? item(", and its file isn't longer. To end them together show each picture for a shorter time:", .object(own.merging(["clip": .string(row.map(\.id).joined(separator: ", ")), "duration": .number(each)]) { a, _ in a }))
            : item(", and its file isn't longer. Shorten the pictures, or add something for the rest.", nil)
    }

    /// Sound that is locked and stayed as it was while its picture was moved, cut or got another speed.
    static func leftBehind(_ p: Project, since old: Project) -> [String] {
        p.comps.flatMap { c -> [String] in
            guard let was = old.comp(c.id), was.clips != c.clips else { return [] }
            func isSame(_ k: Clip) -> Bool {
                guard let o = was.clip(k.id) else { return true }
                return o.start == k.start && o.duration == k.duration && o.sourceIn == k.sourceIn && o.speed == k.speed && o.reversed == k.reversed && o.props["timeRemap"] == k.props["timeRemap"]
            }
            return c.clips.filter { $0.kind == .audio && $0.link != nil && c.isLocked($0) && isSame($0) }.compactMap { k in
                c.clips.first { $0.link == k.link && $0.media == k.media && $0.kind != .audio && !isSame($0) }.map { "\(k.label) belongs to \($0.label) and is locked, so it stayed as it was." }
            }
        }
    }

    /// Words that a picture in front of them hides, and how they come out again.
    private static func hidden(_ p: Project, _ c: Comp) -> [Item] {
        var found: [(over: Clip, words: [Clip])] = []
        for k in c.clips.filter({ isText($0, c) }).prefix(400) {
            // (A flash is over before anybody misses a word.)
            guard let m = c.clips.first(where: { $0.lane > k.lane && min($0.end, k.end) - max($0.start, k.start) > k.duration * 0.4 && hides($0, at: settled(k), p, c) }) else { continue }
            if let i = found.firstIndex(where: { $0.over.id == m.id }) { found[i].words.append(k) } else { found.append((m, [k])) }
        }
        let gone = Set(found.flatMap { $0.words.map(\.id) })
        func front(_ words: [Clip]) -> JSON? {
            let open = words.filter { !c.isLocked($0) }
            if open.isEmpty { return nil }
            return ["op": "move", "project": .string(p.id), "clip": .string(open.map(\.id).joined(separator: ", ")), "lane": "front"]
        }
        /// A picture goes below words that have their lanes to themselves. From everywhere else the words come to the front.
        func way(_ m: Clip, _ words: [Clip]) -> JSON? {
            let low = words.map(\.lane).min() ?? 0, between = c.clips.filter { $0.lane >= low && $0.lane < m.lane && $0.start < m.end && $0.end > m.start }
            guard low > 0, !c.isLocked(m), Timeline.isOpen(low, in: c), hides(m, at: settled(m), p, c), words.allSatisfy({ $0.link == nil }), between.allSatisfy({ [.text, .shape].contains($0.kind) }) else { return front(words) }
            return ["op": "move", "project": .string(p.id), "clip": .string(m.id), "lane": .num(low)]
        }
        return found.map { m, list in
            Item(text: "\(Finder.some(list, 4)) can't be seen: \(m.label) lies in front of \(list.count == 1 ? "it" : "them") and fills the frame.", clips: list.map(\.id) + [m.id], time: settled(list[0]), fix: way(m, list))
        } + c.clips.filter { isText($0, c) && !gone.contains($0.id) }.prefix(400).compactMap { k in
            // A box or a picture that is smaller than the frame can lie on the words as well.
            let t = settled(k)
            guard let m = c.clips.filter({ $0.lane > k.lane && ($0.link == nil || $0.link != k.link) && min($0.end, k.end) - max($0.start, k.start) > k.duration * 0.4 && isSolid($0, at: t, p, c) }).max(by: { covered(k, by: $0, p, c) < covered(k, by: $1, p, c) }), case let part = covered(k, by: m, p, c), part > 0.12 else { return nil }
            return Item(level: part > 0.6 ? .problem : .hint, text: "\(m.label) lies in front of \(k.label) and covers \(part > 0.9 ? "all" : part > 0.6 ? "most" : "a part") of it.", clips: [k.id, m.id], time: t, fix: front([k]))
        }
    }

    /// Whether nothing can be seen through a clip where it is.
    private static func isSolid(_ m: Clip, at t: Double, _ p: Project, _ c: Comp) -> Bool {
        guard m.contains(t), m.enabled, !c.lane(m.lane).hidden, m.masks.isEmpty, m.matte == nil, m.blend == .normal, !m.effects.contains(where: { $0.enabled }), !c.clips.contains(where: { $0.matte?.clip == m.id }),
              Evaluator(project: p, comp: c).value(m, "opacity", at: t - m.start).number > 95 else { return false }
        if m.kind == .shape { return ["rectangle", "ellipse", "polygon", "star", "heart", "bubble", "burst"].contains(m.prop("shape").value.text) && m.prop("fill").value.color.a > 0.95 }
        return m.kind == .solid ? m.prop("color").value.color.a > 0.95 : [.video, .image].contains(m.kind) && !isGlassy(m, p)
    }

    /// How much of some words lies under another clip, 0…1. (What is turned or round leaves the corners of the box around it free.)
    private static func covered(_ k: Clip, by m: Clip, _ p: Project, _ c: Comp) -> Double {
        guard let x = Sizing.box(k, p, c, at: settled(k)), let q = Sizing.corners(m, p, c, at: settled(k)) else { return 0 }
        let a = q[1] - q[0], b = q[3] - q[0], area = a.x * b.y - a.y * b.x, size = x.max - x.min
        guard abs(area) > 1e-6, size.x > 0, size.y > 0 else { return 0 }
        // Stars, hearts and their like fill the middle of their box for sure.
        let shape = m.kind == .shape ? m.prop("shape").value.text : "rectangle", round = shape == "rectangle" ? nil : shape == "ellipse" ? 0.5 : 0.3
        let row = (0..<20).map { (Double($0) + 0.5) / 20 }
        let under = row.flatMap { i in row.map { Vec2(i, $0) } }.filter { i in
            let d = Vec2(x.min.x + size.x * i.x, x.min.y + size.y * i.y) - q[0], u = (d.x * b.y - d.y * b.x) / area - 0.5, v = (a.x * d.y - a.y * d.x) / area - 0.5
            return round.map { (u * u + v * v).squareRoot() <= $0 } ?? (abs(u) <= 0.5 && abs(v) <= 0.5)
        }
        return Double(under.count) / 400
    }

    /// How much of the smaller of two clips the other one covers, 0…1, in the middle of the time they have in common.
    static func shared(_ k: Clip, _ o: Clip, _ p: Project, _ c: Comp) -> Double {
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
        func tell(_ list: [ID: String], at t: Double) {
            for (id, e) in list.sorted(by: { $0.key < $1.key }) where seen.insert(id + e).inserted {
                let (k, name) = whose(id, c)
                if let k, told.contains(k.id) { continue }
                out.append(Item(text: "\(name) at \(Show.time(t)): \(e)", clips: k.map { [$0.id] } ?? [], time: t))
            }
        }
        let main = c.clips.filter { $0.enabled && $0.kind.isVisual && $0.kind != .null && $0.kind != .adjustment && !c.lane($0.lane).hidden }.sorted { $0.start < $1.start }
        let step = max(1, main.count / 28), looking = main.filter { k in k.effects.contains { !Effects.needs($0).isDisjoint(with: [.subject, .face]) } }.prefix(20)
        let times = Set(stride(from: 0, to: main.count, by: step).map { settled(main[$0]) } + looking.map(settled)).sorted(), end = Date() + 25
        for (i, t) in times.enumerated() {
            // Whoever asked waits for an answer.
            if i > 2, Date() > end { out.append(Item(level: .hint, text: "The frames take long to draw, so only \(i) of \(times.count) moments were looked at, up to \(Show.time(times[i - 1])).")); break }
            progress(Double(i) / Double(max(1, times.count)) * 0.6, "Looking at \(Show.time(t))")
            do {
                let r = try tools.frame(p, c.id, at: t, side: 256)
                tell(r.problems, at: t)
                // Somebody in a small picture is easily overlooked, so it is drawn larger before it is said.
                if r.notes.contains(where: { !seen.contains($0.key + $0.value) }), let large = try? tools.frame(p, c.id, at: t, side: 1280) { tell(large.notes, at: t) }
                if let g = Glance(r.image), g.brightest < 0.03, c.clips.contains(where: { $0.contains(t) && [.video, .image, .comp].contains($0.kind) && $0.enabled && !isHeard($0, p) }) {
                    out.append(Item(level: .hint, text: "The picture is black at \(Show.time(t)), although a clip is there.", time: t))
                }
            } catch { return out + [Item(text: "The frame at \(Show.time(t)) can't be drawn: \(Show.error(error))", time: t)] }
        }
        out += letters(p, c, tools)
        progress(0.8, "Listening")
        out += Loud.check(p, c, tools)
        return out
    }

    /// The clip a problem or a note is about, and what to call it.
    static func whose(_ id: ID, _ c: Comp) -> (clip: Clip?, name: String) {
        let k = c.clips.first { $0.id == id || $0.effects.contains { $0.id == id } }, d = k?.effects.first { $0.id == id }.flatMap { EffectRegistry.shared[$0.type] }
        return (k, "\(k?.label ?? id)\(d.map { ", \($0.name)" } ?? "")")
    }

    /// Letters that lie on a face, or have nearly the brightness of what is behind them.
    private static func letters(_ p: Project, _ c: Comp, _ tools: Tools) -> [Item] {
        let all = c.clips.filter { isText($0, c) }
        let list = all.filter { k in
            // The second color of a design lies on letters that take care of that already.
            k.link == nil || !all.contains { $0.id != k.id && $0.link == k.link && $0.start < k.end && $0.end > k.start && shared(k, $0, p, c) > 0.5 }
        }
        let step = max(1, list.count / 10)
        return stride(from: 0, to: list.count, by: step).flatMap { i -> [Item] in
            let k = list[i]
            var q = p, face: Item?, faint: Item?
            // All that belongs to the title goes, so that only what is behind it is left.
            for id in Titles.parts(k.id, c).map(\.id) + [k.id] { Edits.change(id, c.id, in: &q) { $0.enabled = false } }
            for t in moments(k, c) where face == nil || faint == nil {
                guard let b = Sizing.box(k, p, c, at: t), let r = try? tools.frame(q, c.id, at: t, side: 640) else { continue }
                let half = Vec2(c.size.x / 2, c.size.y / 2), from = Vec2((b.min.x + half.x) / c.size.x, (b.min.y + half.y) / c.size.y), to = Vec2((b.max.x + half.x) / c.size.x, (b.max.y + half.y) / c.size.y)
                face = face ?? overFace(k, from, to, faces(r.image), p, c, at: t)
                faint = faint ?? Glance(r.image, width: 192).flatMap { pale(k, $0, from, to, p, at: t) }
            }
            return [face, faint].compactMap { $0 }
        }
    }

    /// Faces in a picture, in parts of its width and height from the top left.
    static func faces(_ i: CGImage) -> [CGRect] {
        let find = VNDetectFaceRectanglesRequest()
        try? VNImageRequestHandler(cgImage: i).perform([find])
        return (find.results ?? []).filter { $0.confidence > 0.5 }.map { CGRect(x: $0.boundingBox.minX, y: 1 - $0.boundingBox.maxY, width: $0.boundingBox.width, height: $0.boundingBox.height) }
    }

    /// A text that hides a good part of a face, and where it would be out of the way.
    static func overFace(_ k: Clip, _ a: Vec2, _ b: Vec2, _ faces: [CGRect], _ p: Project, _ c: Comp, at t: Double) -> Item? {
        let text = CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)
        /// How much of a face is behind it when its middle is at a height.
        func hidden(_ y: Double) -> Double {
            let r = text.offsetBy(dx: 0, dy: y - text.midY)
            return faces.map { f -> Double in
                let x = f.intersection(r)
                return x.isNull ? 0 : Double(x.width * x.height) / Double(f.width * f.height)
            }.max() ?? 0
        }
        guard hidden(text.midY) > 0.2 else { return nil }
        // Low in the picture, or else high.
        let half = Double(text.height) / 2, free = [0.84, 0.16, 0.92, 0.08].first { (y: Double) in y - half > 0 && y + half < 1 && hidden(y) < 0.02 }
        var fix: JSON?
        if let free {
            let at = k.prop("position").value.point, y = at.y + (free - Double(text.midY)) * c.size.y
            fix = ["op": "set", "project": .string(p.id), "clip": .string(k.id), "set": ["position": [.number(at.x.rounded()), .number(y.rounded())]]]
        }
        return Item(text: "\(k.label) lies over a face at \(Show.time(t)). Move it\(free.map { $0 > 0.5 ? " down" : " up" } ?? " or make it smaller").", clips: [k.id], time: t, fix: fix)
    }

    /// Letters that can't be told from the picture behind them, everywhere or in some places: half a word on a white shirt is lost, however dark
    /// the rest is.
    static func pale(_ k: Clip, _ g: Glance, _ a: Vec2, _ b: Vec2, _ p: Project, at t: Double) -> Item? {
        let v = g.values(a, b), ink = k.prop("color").value.color, letters = 0.2126 * ink.r + 0.7152 * ink.g + 0.0722 * ink.b
        guard !v.isEmpty, k.effects.isEmpty, k.prop("strokeWidth").value.number < 2, k.prop("boxColor").value.color.a < 0.4, letters < 0.5 || k.prop("shadow").value.number < 40 else { return nil }
        func light(_ v: Double) -> Double { pow(max(0, v), 2.2) + 0.05 }
        let own = light(letters), mean = Double(v.reduce(0, +)) / Double(v.count)
        func contrast(_ v: Double) -> Double { let m = light(v); return max(own, m) / min(own, m) }
        let all = contrast(mean) < 1.8, lost = Double(v.filter { contrast(Double($0)) < 1.5 }.count) / Double(v.count)
        guard all || lost > 0.22 else { return nil }
        let kind = letters > 0.5 ? "light" : "dark", place = all ? "on a \(mean > 0.5 ? "light" : "dark") picture" : "over \(kind) places in the picture"
        // A shadow leaves the picture as it is, and is enough where only a part is lost. (It is dark, and of no use to dark letters.)
        let fix: JSON = all || letters < 0.5 ? ["boxColor": letters > 0.5 ? "#000000B0" : "#FFFFFFD0"] : ["shadow": 80]
        return Item(text: "\(k.label) is hard to read at \(Show.time(t)): \(kind) letters \(place). Give it \(all ? "a box" : (letters > 0.5 ? "a shadow, a box" : "a box")), an outline or another color.", clips: [k.id], time: t,
                    fix: ["op": "set", "project": .string(p.id), "clip": .string(k.id), "set": fix])
    }

    /// When a text is looked at: in its middle, and while each of the other pictures behind it shows.
    static func moments(_ k: Clip, _ c: Comp) -> [Double] {
        let t = settled(k)
        var others: [Double] = []
        for o in c.clips where o.enabled && o.lane < k.lane && [.video, .image, .solid, .comp].contains(o.kind) && !o.contains(t) && !Timeline.isGap(o) {
            let from = max(o.start, k.start), to = min(o.end, k.end)
            if to - from > 0.5 { others.append((from + to) / 2) }
        }
        return [t] + others.sorted().prefix(4)
    }
}
