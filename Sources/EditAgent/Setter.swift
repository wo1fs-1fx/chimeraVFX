import EditCore
import EditRender
import Foundation

/// A clip of this kind doesn't have what was asked for.
struct NotFor: Error, CustomStringConvertible {
    let description: String
    init(_ s: String) { description = s }
}

/// Sets properties and flags of clips by name, however they are written, and says what changed.
struct Setter {
    let call: Call
    let comp: ID
    /// The clips that are named: each is changed for itself. What is linked to one of them goes along with it.
    var own: Set<ID> = []
    /// A flip in the same call says itself how a clip is turned.
    var flips = false

    /// Applies settings to clips. Gives one line for each clip that changed.
    /// For new clips it is `lenient`: a property that doesn't exist is no reason to make nothing at all.
    @discardableResult func apply(_ settings: [(name: String, value: JSON)], to ids: [ID], lenient: Bool = false, in p: inout Project) throws -> [(clip: ID, changes: [String])] {
        var out: [(ID, [String])] = [], failures: [(clip: ID, error: Error)] = [], titles: Set<ID> = [], unfit: [(name: String, error: Error)] = [], took: Set<String> = []
        // Who says "all" means those it makes sense for.
        let asked = Set((call["clip"]?.string() ?? "").split { !$0.isLetter && !$0.isNumber }.map(String.init)), vague = ids.count > 1 && !ids.contains(where: asked.contains)
        var all = Setter.ordered(settings)
        let one = Setter(call: call, comp: comp, own: own.union(ids), flips: all.contains { let k = Easing.key($0.name); return k.hasPrefix("flip") || k.hasPrefix("mirror") })
        // New words for "the title" are for its main line.
        let words = Easing.key(call["clip"]?.text ?? "").hasPrefix("title") ? Set(all.map(\.name).filter { ["text", "content", "words", "caption", "title"].contains(Easing.key($0)) }) : []
        var kept: [Clip] = []
        let before = p.comp(comp)
        // (“The title” is all of it, with its boxes and lines.)
        let isTitle = ["title", "thetitle"].contains { Easing.key(call["clip"]?.text ?? "").hasPrefix($0) }
        func isCommon(_ n: String, _ title: [Clip]) -> Bool { Titles.isCommon(n) || before.map { Titles.isSize(n, of: title, Titles.isMeant(title, call) ? title.map(\.id) : ids, isNamed: isTitle || vague, $0) } ?? false }
        // Several go to a lane together. One by one the main lane would close up behind each that leaves it and take along what is above it by then, and
        // each would go in front of the one before it, every time anew.
        func isLane(_ s: (name: String, value: JSON)) -> Bool { ["lane", "track", "layer"].contains(Easing.key(s.name)) }
        var order = ids, gone: Set<ID> = [], went = 0
        // (Beside a new start the lane is a part of that.)
        if ids.count > 1, let c = before, let i = all.firstIndex(where: { isLane($0) || $0.value["lane"] != nil }), case let goal = all[i].value["lane"] ?? all[i].value, let n = Setter.lane(goal, c, own: Set(ids).union(Edits.partners(Set(ids), c))) {
            // (Those that are in front of all others already stay there.)
            if let place = all[i].value.object { all[i].value = .object(place.merging(["lane": .num(n)]) { $1 }) } else if n != Setter.lane(goal, c) { all.remove(at: i) } else { all[i].value = .num(n) }
            let row = n == 0 ? [] : Timeline.lane(0, of: c).filter { ids.contains($0.id) && Titles.parts($0.id, c).isEmpty }
            if row.count > 1 {
                try Finder.open(n, c, p)
                (gone, went) = (Set(row.map(\.id)), n)
                Timeline.move(gone.union(Edits.partners(gone, c).subtracting(ids)), by: 0, lanes: n, comp: comp, in: &p)
                // (Pictures go under the words of that lane, like one alone. In front of all others they are meant to lie over the words, too.)
                if n < Edits.top(c) { Spot.settle(row, up: n, call, comp, in: &p) }
            }
            // (What lay in front of another one still does.)
            func height(_ id: ID) -> Int { (c.clip(id)?.lane ?? 0) * (n < 0 ? -1 : 1) }
            order = ids.enumerated().sorted { (height($0.element), $0.offset) < (height($1.element), $1.offset) }.map(\.element)
        }
        // "+1": each would run into the next one, which is to go on as well, so the last one goes first.
        if ids.count > 1, let t = all.first(where: { ["start", "at", "starttime"].contains(Easing.key($0.name)) })?.value, let sign = (t["time"] ?? t).text?.trimmingCharacters(in: .whitespaces).first, "+-−".contains(sign) {
            func way(_ id: ID) -> Double { (before?.clip(id)?.start ?? 0) * (sign == "+" ? -1 : 1) }
            order = order.enumerated().sorted { (way($0.element), $0.offset) < (way($1.element), $1.offset) }.map(\.element)
        }
        for id in order {
            var changes: [String] = []
            let all = one.placeFirst(one.ended(gone.contains(id) ? all.filter { !isLane($0) } : all, id, p), id, p)
            let title = p.comp(comp).map { Titles.parts(id, $0) }.flatMap { t in all.contains { isCommon($0.name, t) } ? t : nil } ?? [], list = title.isEmpty ? all : all.filter { !isCommon($0.name, title) }
            if !title.isEmpty, titles.isDisjoint(with: title.map(\.id)) {
                titles.formUnion(title.map(\.id))
                let named = ids.filter { i in title.contains { $0.id == i } }
                // (What the same call unlocks can have the rest of it, too.)
                let freed = all.contains { ["locked", "lock"].contains(Easing.key($0.name)) && $0.value.bool == false } ? title.filter { $0.locked && (isTitle || named.contains($0.id)) }.map(\.id) : []
                for i in freed { Edits.change(i, comp, in: &p) { $0.locked = false } }
                defer { for i in freed { Edits.change(i, comp, in: &p) { $0.locked = true } } }
                do {
                    let done = try all.filter { isCommon($0.name, title) }.compactMap { try Titles.set($0.name, $0.value, title, named: named, one, in: &p) }.filter { !$0.isEmpty }
                    took.formUnion(all.map(\.name).filter { isCommon($0, title) })
                    if !done.isEmpty, let c = p.comp(comp), case let new = title.compactMap({ c.clip($0.id) }), case let free = Titles.free(new, c) {
                        out += free.map { ($0.id, done) }
                        try spare(new, c, p)
                        // (A size of all of it was meant for all of it.)
                        if !lenient, all.contains(where: { Titles.isCommon($0.name) }), free.contains(where: { !named.contains($0.id) }) { Titles.tell(title, named, free.count == title.count ? "changed" : "changed except what is locked", call) }
                    }
                } catch { if ids.count == 1 || ids.allSatisfy({ i in title.contains { $0.id == i } }) { throw error }; failures.append((id, error)) }
            }
            let lines = words.isEmpty ? [] : p.comp(comp).map { Titles.parts(id, $0) } ?? []
            for s in p.comp(comp)?.clip(id)?.kind.hasSourceTime ?? false ? Setter.parted(list) : list {
                // (Letters of neon and their glow are two clips with the same words.)
                if words.contains(s.name), let main = Titles.main(lines), main.id != id, ids.contains(main.id), let k = lines.first(where: { $0.id == id }), k.says != before?.clip(main.id)?.says { kept.append(k); continue }
                do {
                    if let t = try one.set(id, s.name, s.value, in: &p) { changes.append(t) }
                    took.insert(s.name)
                } catch let e as UnknownProperty where lenient { call.warn(e.short) } catch {
                    if ids.count == 1 {
                        // The line and the box of a title have no words: these are in the clips beside them.
                        if error is UnknownProperty, ["text", "title", "words", "content", "caption", "headline"].contains(Easing.key(s.name)), let c = p.comp(comp), let k = c.clip(id), case let lines = Titles.parts(id, c).filter({ $0.kind == .text }), let main = Titles.main(lines) ?? lines.first {
                            throw CommandError("\(k.label) is a part of a title and has no words. They are in \(Finder.some(lines)): \(Show.call("set", ["clip": .string(main.id), "text": s.value])).")
                        }
                        // (Nothing of it has happened, so the text is called what it was.)
                        let was = before?.clip(id)
                        if let was, let u = error as? UnknownProperty { throw UnknownProperty(clip: was, name: u.name, near: u.near, all: u.all, style: u.style) }
                        if let was, let new = p.comp(comp)?.clip(id)?.label, new != was.label, let e = error as? CommandError { throw CommandError(e.description.replacingOccurrences(of: new, with: was.label)) }
                        throw error
                    }
                    // (What moves a title has nothing else, and nobody meant it when all clips are named.)
                    if let k = p.comp(comp)?.clip(id), Carrier.isOne(k) { continue }
                    if vague, error is UnknownProperty || error is NotFor { if !unfit.contains(where: { $0.name == s.name }) { unfit.append((s.name, error)) }; continue }
                    failures.append((id, error))
                }
            }
            changes += try one.seen(id, list, in: &p)
            if gone.contains(id), !changes.contains(where: { $0.hasPrefix("moved to ") || $0.contains(", moved to ") }), let c = p.comp(comp), let now = c.clip(id) {
                if now.lane != went { call.warn(Setter.missed(went, now)) }
                Spot.tellUnseen([id], since: before, call, comp, in: p)
                changes.insert("moved to \(Show.span(now)) on \(Show.lane(now.lane))\(Edits.with(Edits.partners([id], c).subtracting(ids)))", at: 0)
            }
            if list.contains(where: { SlowMotionWords.names[Easing.key($0.name)] != nil }), let c = p.comp(comp), let k = c.clip(id), k.playsVideo(in: p), k.slowMotion != .repeatFrames, !SlowMotionWords.isBetween(k, p, c) {
                call.warn("\(k.label) \(k.kind == .comp ? "plays its own frames" : "shows a frame of its own every time") at \(k.speed.short)× speed, so there is nothing to put in between. “slowMotion” works when it plays slower.")
            }
            if let i = out.firstIndex(where: { $0.0 == id }) { out[i].1 += changes } else if !changes.isEmpty { out.append((id, changes)) }
        }
        if order != ids || !gone.isEmpty { out.sort { (ids.firstIndex(of: $0.0) ?? ids.count) < (ids.firstIndex(of: $1.0) ?? ids.count) } }
        // (In the row of the main lane each one moves those after it.)
        if let c = p.comp(comp), case let due = call.due, case let off = ids.filter({ id in due[id].flatMap { t in c.clip(id).map { $0.lane == 0 && abs($0.start - t) > c.frame * 0.6 } } ?? false }), let id = off.first, let k = c.clip(id), let t = due[id] {
            call.warn("The main lane has no gaps: \(off.count == 1 ? "\(id) took its place in the row and" : "they took their place in the row, and \(id)") starts at \(Show.time(k.start)), not \(Show.time(t)). Clips on other lanes can be anywhere.")
        }
        call.due = [:]
        // “The title” is locked when all of it is: without its window or its box it would be a ruin. (What this unlocks can have the rest, too.)
        let locks = all.filter { ["locked", "lock"].contains(Easing.key($0.name)) }
        func lock(_ on: Bool) throws {
            guard isTitle, let c = p.comp(comp), case let locks = locks.filter({ ($0.value.bool ?? true) == on }), !locks.isEmpty else { return }
            for k in Titles.each(ids.compactMap(c.clip), c).flatMap(\.title) where !ids.contains(k.id) && !Carrier.isOne(k) {
                let done = try locks.compactMap { try one.set(k.id, $0.name, $0.value, in: &p) }.filter { !$0.isEmpty }
                if let i = out.firstIndex(where: { $0.0 == k.id }) { out[i].1 += done } else if !done.isEmpty { out.append((k.id, done)) }
            }
        }
        try lock(false)
        // “The title” is off when all of it is: its boxes and lines stayed behind.
        let light = all.filter { ["enabled", "visible", "shown", "show", "active", "hidden", "hide", "disabled", "opacity", "transparency"].contains(Easing.key($0.name)) }
        if !light.isEmpty, Easing.key(call["clip"]?.text ?? "").hasPrefix("title"), let c = p.comp(comp) {
            for t in Titles.each(ids.compactMap(c.clip), c) {
                let seen = Titles.seen(t.title, c)
                for k in seen where !ids.contains(k.id) && !c.isLocked(k) {
                    let done = try light.compactMap { try one.set(k.id, $0.name, $0.value, in: &p) }
                    if !done.isEmpty { out.append((k.id, done)) }
                }
                try spare(seen.filter { !ids.contains($0.id) || !c.isLocked($0) }, c, p)
            }
        }
        try lock(true)
        // (What others of them have, and had already, is no mistake.)
        if out.isEmpty, let e = failures.first?.error ?? unfit.first(where: { !took.contains($0.name) })?.error { throw e }
        // (What none of them has was dropped without a word.)
        for u in unfit where !took.contains(u.name) {
            let near = (u.error as? UnknownProperty).map { e in "None of these clips has “\(u.name)”, so it was ignored.\(e.near.map { " Did you mean “\($0)”?" } ?? "")" }
            call.warn(near ?? "\(u.error)")
        }
        if !kept.isEmpty { call.warn("The new words are those of the main line. \(Finder.some(kept)) \(kept.count == 1 ? "stays" : "stay") as before; name \(kept[0].id) to change \(kept.count == 1 ? "it" : "that one").") }
        for f in failures { let m = "\(f.error)"; call.warn(m.contains(f.clip) ? m : "\(f.clip): \(m)") }
        return out.map { (clip: $0.0, changes: $0.1) }
    }

    /// What is locked in a title was left out: said once, also of clips that nobody named.
    private func spare(_ title: [Clip], _ c: Comp, _ p: Project) throws {
        let told = call.warnings.filter { $0.contains("locked") }
        let new = title.filter { k in !Carrier.isOne(k) && c.isLocked(k) && !told.contains { $0.range(of: "\\b\(k.id)\\b", options: .regularExpression) != nil } }
        if !new.isEmpty, let k = title.first(where: { !c.isLocked($0) }) { _ = try Finder(project: p, comp: c, open: call.open, call: call).unlocked(new + [k]) }
    }

    /// Flat pairs, in the order they have to be applied: "top right" depends on the size, the size on the text, and a mirrored clip is a scale below zero; time comes last.
    static func ordered(_ settings: [(name: String, value: JSON)]) -> [(name: String, value: JSON)] {
        var flat: [(name: String, value: JSON)] = []
        for s in settings {
            let v = Call.unpacked(s.value)
            if !Missing.says(v, s.name) { continue }
            // {"text": {"content": "Hello", "color": "gold"}}
            if ["text", "caption", "title"].contains(Easing.key(s.name)), let o = v.object { flat += ordered(o.map { (["content", "value", "string"].contains(Easing.key($0.key)) ? "text" : $0.key, $0.value) }); continue }
            if let all = Spoken.several(s.name, v) { flat += ordered(all) } else { let t = Call.time(s.name, v) ?? (s.name, v); flat.append((Spoken.property(t.name), t.value)) }
        }
        // Width and height together are one size: each alone would undo the other.
        if let w = flat.firstIndex(where: { ["width", "w"].contains(Easing.key($0.name)) }), let h = flat.firstIndex(where: { ["height", "h"].contains(Easing.key($0.name)) }) {
            flat[w] = ("widthheight", .array([flat[w].value, flat[h].value]))
            flat.remove(at: h)
        }
        // A start and an end color are one blend.
        func color(_ side: [String]) -> Int? { flat.firstIndex { let k = Easing.key($0.name); return side.contains { [$0 + "color", "color" + $0, "gradient" + $0].contains(k) } } }
        if let a = color(["start", "from"]), let b = color(["end", "to"]) {
            flat[a] = ("gradient", .array([flat[a].value, flat[b].value]))
            flat.remove(at: b)
        }
        // x and y together are a place.
        if let x = flat.firstIndex(where: { ["x", "positionx"].contains(Easing.key($0.name)) }), let y = flat.firstIndex(where: { ["y", "positiony"].contains(Easing.key($0.name)) }), Read.number(flat[x].value) != nil, Read.number(flat[y].value) != nil {
            flat[x] = ("position", .array([flat[x].value, flat[y].value]))
            flat.remove(at: y)
        }
        // A new place is all of it at once: on the way there another clip could be in the way, and a new end counts from the new start.
        for (part, names) in [("lane", ["lane", "track", "layer"]), ("end", ["end", "endtime"])] {
            guard let l = flat.lastIndex(where: { names.contains(Easing.key($0.name)) }), let s = flat.lastIndex(where: { ["start", "at", "starttime"].contains(Easing.key($0.name)) }) else { continue }
            var place = flat[s].value["time"] == nil ? ["time": flat[s].value] : flat[s].value.object ?? [:]
            place[part] = flat[l].value
            flat[s].value = .object(place)
            flat.remove(at: l)
        }
        func rank(_ n: String) -> Int {
            let k = Easing.key(n)
            if ["text", "font", "content"].contains(k) { return 0 }
            if ["position", "pos", "x", "y", "positionx", "positiony", "location", "xy", "left", "top", "center", "centered", "centre"].contains(k) || k.hasPrefix("flip") || k.hasPrefix("mirror") { return 3 }
            // A fade is made of keyframes at the ends: it needs the length, and an opacity beside it is what it fades from.
            if ["fadein", "fadeout"].contains(k) { return 99 }
            if let i = ["speed", "in", "out", "sourcein", "sourceout", "duration", "length", "end", "start", "at", "lane", "track", "layer"].firstIndex(of: k) { return 4 + i }
            return k.contains("size") || k.contains("scale") || k == "wrap" || k == "fit" ? 2 : 1
        }
        return flat.sorted { (rank($0.name), $0.name) < (rank($1.name), $1.name) }
    }

    /// An end and a length say when a clip starts. One after the other the end made it as long again as it was not to be. Where it can't start at that time,
    /// as in the row of the main lane, the length is what counts, as for `trim`.
    private func ended(_ all: [(name: String, value: JSON)], _ id: ID, _ p: Project) -> [(name: String, value: JSON)] {
        func at(_ names: [String]) -> Int? { all.firstIndex { names.contains(Easing.key($0.name)) } }
        guard let l = at(["duration", "length"]), let c = p.comp(comp), let k = c.clip(id).map({ Titles.asOne($0, c) }) else { return all }
        let f = Finder(project: p, comp: c, open: call.open, call: call).here(), place = at(["start", "at", "starttime"]), own = at(["end", "endtime"]), row = at(["lane", "track", "layer"])
        func time(_ name: String, _ v: JSON) -> Double? { try? f.time(shifted(k, name, v, c), name) }
        guard let i = place ?? own, let v = place.map({ all[$0].value["end"] }) ?? all[i].value, let long = time("duration", all[l].value), long > 0, let end = time("end", v) else { return all }
        var all = all
        let from = place.map { time("start", all[$0].value["time"] ?? .null) } ?? k.start, free = place == nil && (row.flatMap { Setter.lane(all[$0].value, c) } ?? k.lane != 0 || !c.magnetic) && end - long > -c.frame / 2
        if !free, let from, abs(end - from - long) > c.frame {
            call.warn("“duration” and “end” say different things, so “end” was left out: \(place == nil ? "the start stays, and " : "")the length is \(Show.seconds(long)).")
            if let place { all[place].value = all[place].value["time"] ?? .null } else { all.remove(at: i) }
            return all
        }
        if free {
            all[i] = ("start", .object(["time": .number(max(0, end - long)), "end": .number(end)].merging(row.map { ["lane": all[$0].value] } ?? [:]) { a, _ in a }))
            if let row { all[row].name = "" }
        }
        // (What both say is said once.)
        all[free || place != nil ? l : i].name = ""
        return all.filter { !$0.name.isEmpty }
    }

    /// A clip that gets longer and goes elsewhere needs the room there and not where it was, so it goes first.
    private func placeFirst(_ all: [(name: String, value: JSON)], _ id: ID, _ p: Project) -> [(name: String, value: JSON)] {
        func at(_ names: [String]) -> Int? { all.firstIndex { names.contains(Easing.key($0.name)) } }
        let speed = at(["speed", "playbackspeed", "rate"]), length = at(["duration", "length"]), end = at(["end", "endtime"])
        guard let s = at(["start", "at", "starttime"]) ?? at(["lane", "track", "layer"]), all[s].value["end"] == nil, let l = [speed, length, end].compactMap({ $0 }).min(), l < s, let c = p.comp(comp), let k = c.clip(id).map({ Titles.asOne($0, c) }) else { return all }
        func time(_ i: Int, _ name: String) -> Double? { TimeText.read(shifted(k, name, all[i].value, c), rate: c.rate, length: c.duration) }
        let long = length.flatMap { time($0, "duration") } ?? end.flatMap { time($0, "end") }.map { $0 - k.start }, fast = speed.flatMap { try? Setter.speed(all[$0].value, was: k.speed, note: { _ in }) }
        if long.map({ $0 < k.duration }) ?? fast.map({ $0 > k.speed }) ?? false { return all }
        var all = all
        all.insert(all.remove(at: s), at: l)
        return all
    }

    /// One setting of one clip. nil when it was like that already.
    func set(_ id: ID, _ name: String, _ value: JSON, in p: inout Project) throws -> String? {
        guard let c = p.comp(comp), let k = c.clip(id) else { return nil }
        if let r = switched(k, name, value, in: &p) { return r.isEmpty ? nil : r }
        if let r = try flag(k, name, value, c, in: &p) { return r.isEmpty ? nil : r }
        let f = Finder(project: p, comp: c, open: call.open, call: call)
        if let r = try shortcut(k, Easing.key(name), value, f, in: &p) { return r.isEmpty ? nil : r }
        let slot: Slot
        do { slot = try f.slot(name, k, value: value) } catch let e as UnknownProperty {
            if isUsual(name, value, k, f) { return nil }
            // "volume_db": -12, "new_text", "clip_name"
            if let u = Call.unit(name, value) { return try set(id, Spoken.property(u.name), u.value, in: &p) }
            if Settings.blend(value) != nil || !Easing.key(name).contains("gradient"), let r = try picture(k, name, value, in: &p) { return r.isEmpty ? nil : r }
            let w = Op.words(name)
            guard w.count > 1, ["new", "clip", "the", "target", "value"].contains(w[0]) else { throw e }
            return try set(id, w.dropFirst().joined(separator: "_"), value, in: &p)
        }
        if slot.spec.id == "text", slot.owner == .clip, let s = value.text { try Missing.words([s]) }
        if slot.spec.id == "timeRemap" { throw CommandError("“timeRemap” only works with keyframes. For slow motion set “speed”; for ramps and freezes use speed_ramp and freeze_frame.") }
        var prop = slot.prop(k)
        let old = prop.keys.isEmpty ? prop.value : prop.keyed(at: 0, path: false)
        let isPlace = slot.spec.id == "position" && slot.owner == .clip, place = isPlace ? Read.parts(value, of: [value], name, note: call.warn) : value
        let value = isPlace && slot.part == nil ? corner(place, size: f.scene(k).size, letters: k.kind == .text, c) ?? place : place
        // A picture as large as the frame is nowhere but in its middle. (That it is “like that already” was read as done.)
        if isPlace, slot.part == nil, let word = value.text, let spot = ParamSpec.namedSpot(word), spot != Vec2(50, 50) {
            let s = f.scene(k), stays = Read.place(spot, s) == Read.place(Vec2(50, 50), s)
            if stays && [.video, .image, .comp, .solid].contains(k.kind) || Setter.fillsCorner(k, word, s) {
                if stays { call.limited = true }
                let how = stays ? spot.x == 50 ? "tall" : spot.y == 50 ? "wide" : "large" : s.size.x < s.frame.x * 0.7 ? "tall" : s.size.y < s.frame.y * 0.7 ? "wide" : "large"
                call.warn("\(k.label) is \(stays ? "" : "nearly ")as \(how) as the frame, so it can't go to the “\(word)”. To make it small and put it there: \(Show.call("set", ["clip": .string(id), "set": ["scale": 40, "position": .string(word)]])).")
            }
        }
        let read = slot.merged(try Read.value(value, slot.reading, old: slot.part.map { .number($0 == 0 ? old.point.x : old.point.y) } ?? old, name: slot.name, f.scene(k), more: true, note: call.warn), over: old), new = flips || old.point.x < 0 && old.point.y < 0 ? read : Setter.facing(read, value, slot, k, note: call.warn)
        if slot.spec.id == "text", slot.owner == .clip, !prop.keys.isEmpty, let r = try Titles.recount(k, new.text, c, call, in: &p) { return r.isEmpty ? nil : r }
        if !prop.keys.isEmpty {
            if Setter.rests(prop, at: new, k) { call.warn("\(slot.name) of \(id) is \(slot.show(new)) already when its movement is over, so that stays. clear_animation removes it."); return nil }
            // (The keyframes of a scale are for both of its sides.)
            let whole = slot.part == nil ? slot.name : String(slot.name.dropLast(2))
            call.warn("\(whole) of \(id) had \(Read.count(prop.keys.count, "keyframe")); they were removed so that \(Show.value(new, slot.spec)) holds for the whole clip. To change a movement use animate; undo brings it back.")
        } else if prop.expression != nil { call.warn("\(slot.name) of \(id) also has an expression, which still runs on top of the new value (clear_animation removes it).") }
        let was = prop
        prop.keys = []
        prop.value = new
        // (As they are saved: 80% of the height is 108.00000000000001 before that.)
        if prop == was || JSON.from(prop) == JSON.from(was) { return nil }
        Edits.change(id, comp, in: &p) { x in
            slot.set(prop, in: &x)
            if slot.spec.id == "text", slot.owner == .clip { x.says(new.text, before: old.text) }
        }
        let along = slot.owner == .clip ? "" : Effects.join(k, comp, in: &p).map { ", \($0.name) \($0.change)" }.joined()
        return slot.spec.kind == .text ? "\(slot.name) is now “\(new.text.replacingOccurrences(of: "\n", with: " / "))”"
            // (An arrow stands for a movement: “scale 100% → 120%” was taken for the zoom that had been asked for.)
            : slot.owner == .clip && ["scale", "rotation", "opacity"].contains(slot.spec.id) ? "\(slot.name) is \(slot.show(new)) now, all the time\(was.keys.isEmpty ? " (it was \(slot.show(old)))" : "")" : "\(slot.name) \(slot.show(old)) → \(slot.show(new))\(along)"
    }

    /// "glow.enabled": an effect of the clip goes off and on, and stays on it.
    private func switched(_ k: Clip, _ name: String, _ v: JSON, in p: inout Project) -> String? {
        var parts = name.split(separator: ".").map(String.init)
        guard parts.count > 1, let last = parts.popLast().map(Easing.key), ["enabled", "on", "active", "visible", "disabled", "off", "hidden", "bypass"].contains(last), let b = v.bool else { return nil }
        if parts.count > 1, ["effects", "effect", "fx", "filters"].contains(Easing.key(parts[0])) { parts.removeFirst() }
        guard let e = Finder.effect(parts.joined(separator: " "), k), EffectRegistry.shared[e.type]?.param(last) == nil else { return nil }
        let on = ["disabled", "off", "hidden", "bypass"].contains(last) ? !b : b
        if e.enabled == on { return "" }
        Edits.change(k.id, comp, in: &p) { x in if let i = x.effects.firstIndex(where: { $0.id == e.id }) { x.effects[i].enabled = on } }
        return "\(Show.named(e, k)) \(on ? "off → on" : "on → off")"
    }

    /// "volume": 100 for a title. Some fill in all there is beside the one thing they want, and for the rest this says: as usual. The whole call was refused.
    private func isUsual(_ name: String, _ v: JSON, _ k: Clip, _ f: Finder) -> Bool {
        [ClipKind.video, .text, .shape].contains { kind in
            guard kind != k.kind, let s = Finder.slot(name, Clip(id: k.id, kind: kind, name: "", duration: k.duration), note: { _ in }), s.owner == .clip, s.part == nil else { return false }
            return (try? Read.value(v, s.reading, old: s.spec.def, name: s.name, f.scene(k), note: { _ in })) == s.spec.def
        }
    }

    /// The value it has anyway for at least half of the clip, between a movement at its start and one at its end. {"scale": 100, "opacity": 100} beside
    /// what was really wanted took a title the bounce it came in with.
    private static func rests(_ p: Prop, at v: Value, _ k: Clip) -> Bool {
        func same(_ a: Value) -> Bool {
            guard let x = a.components, let y = v.components, x.count == y.count else { return a == v }
            return zip(x, y).allSatisfy { abs($0 - $1) <= (x.count == 2 ? 0.6 : 0.01) }
        }
        let t = [0] + p.keys.map(\.t).filter { $0 > 0 && $0 < k.duration } + [k.duration]
        return zip(t, t.dropFirst()).contains { a, b in b - a >= k.duration / 2 && [a, (a + b) / 2, b].allSatisfy { same(p.keyed(at: $0, path: false)) } }
    }

    /// A place measured from the top left corner, as web pages do it, where only that makes sense: from the middle most of the clip would be outside the frame.
    func corner(_ v: JSON, size: Vec2, letters: Bool, _ c: Comp) -> JSON? {
        guard let n = Read.numbers(v), n.count == 2, n.allSatisfy({ ["", "px"].contains($0.unit) }) else { return nil }
        let x = n[0].value, y = n[1].value, w = c.size.x, h = c.size.y
        guard x >= 0, y >= 0, x <= w, y <= h, size.x > 0, size.y > 0 else { return nil }
        /// How much of the clip is inside the frame with its middle at a place that counts from the frame's middle.
        func seen(_ at: Double, _ size: Double, _ frame: Double) -> Double { max(0, min(at + size / 2, frame / 2) - max(at - size / 2, -frame / 2)) / min(size, frame) }
        guard seen(x, size.x, w) * seen(y, size.y, h) < (letters ? 0.75 : 0.5) else { return nil }
        let a = x - w / 2, b = y - h / 2
        call.warn("“position” counts from the middle of the frame. \(x.short), \(y.short) would be outside, so it was counted from the top left corner instead: \(a.short), \(b.short).")
        return .array([.number(a), .number(b)])
    }

    /// Whether a picture is too large for the corner it is to go to: it would cover most of the frame from there.
    static func fillsCorner(_ k: Clip, _ word: String, _ s: Read.Scene) -> Bool {
        guard [.video, .image, .comp, .solid].contains(k.kind), let spot = ParamSpec.namedSpot(word), spot.x != 50, spot.y != 50 else { return false }
        return s.size.x > s.frame.x * 0.7 || s.size.y > s.frame.y * 0.7
    }

    /// Whether a name is that of a place with two numbers, not of only its x or y.
    static func isPoint(_ name: String) -> Bool { ["position", "pos", "xy", "location", "translate"].contains(Easing.key(name)) }

    // MARK: Flags and places in time

    /// Names that are about the clip and not about its picture.
    static let flags = Set(["name", "blend", "blendmode", "blending", "fit", "enabled", "visible", "hidden", "disabled", "locked", "lock", "muted", "mute", "solo", "motionblur", "reversed", "notes", "parent", "link",
                                     "in", "out", "sourcein", "sourceout", "duration", "length", "end", "start", "at", "starttime", "lane", "track", "layer"] + SlowMotionWords.names.keys)

    /// "+1" and "-0.5" for a time or a length: that much later or longer than it is. None of them is ever below zero.
    private func shifted(_ k: Clip, _ key: String, _ v: JSON, _ c: Comp) -> JSON {
        guard let now = ["duration": k.duration, "length": k.duration, "start": k.start, "at": k.start, "starttime": k.start, "end": k.end][key] else { return v }
        if let o = v.object { return .object(o.merging(["time": o["time"].map { shifted(k, "start", $0, c) }, "end": o["end"].map { shifted(k, "end", $0, c) }].compactMapValues { $0 }) { $1 }) }
        guard let t = v.text?.trimmingCharacters(in: .whitespaces), let sign = t.first, "+-−".contains(sign), let d = TimeText.read(.string(String(t.dropFirst())), rate: c.rate, length: k.duration) else { return v }
        return .number(now + (sign == "+" ? d : -d))
    }

    /// Things of a clip that aren't properties. nil when the name isn't one of them, "" when nothing changed.
    private func flag(_ k: Clip, _ name: String, _ v: JSON, _ c: Comp, in p: inout Project) throws -> String? {
        let key = Easing.key(name), v = shifted(k, key, v, c)
        func change(_ what: String, _ a: String, _ b: String, _ f: (inout Clip) -> Void) -> String {
            if a == b { return "" }
            Edits.change(k.id, comp, in: &p, f)
            return "\(what) \(a) → \(b)"
        }
        func toggle(_ what: String, _ now: Bool, inverted: Bool = false, _ f: (inout Clip, Bool) -> Void) throws -> String {
            guard let b = v.bool else { throw CommandError("“\(name)” is on or off: use true or false, not \(Read.quoted(v)).") }
            let new = inverted ? !b : b
            return change(what, now ? "on" : "off", new ? "on" : "off") { f(&$0, new) }
        }
        func word<T: RawRepresentable & CaseIterable>(_: T.Type, also: [String: T] = [:], more: [String] = []) throws -> T where T.RawValue == String {
            let s = Easing.key(v.text ?? "")
            if let x = T.allCases.first(where: { Easing.key($0.rawValue) == s }) ?? also[s] { return x }
            let all = T.allCases.map(\.rawValue) + more
            throw CommandError("“\(name)” can be \(Read.list(all, "or")), not \(Read.quoted(v)).\(Words.meant(s, all))")
        }
        func lane(_ j: JSON) throws -> Int {
            guard let m = Setter.lane(j, c, own: Edits.partners([k.id], c).union([k.id])) else { throw CommandError("“lane” is a number: 0 is the main lane, 1, 2… lie above it, -1, -2… below.") }
            let n = Spot.layer(m, [k], c, call) ?? m
            if n != k.lane { try Finder.open(n, c, p) }
            return n
        }
        switch key {
        case "name",
             "title" where k.kind != .text && Titles.parts(k.id, c).allSatisfy { $0.kind != .text }:
            guard let n = v.text else { throw CommandError("“name” is text.") }
            return change("name", "“\(k.name)”", "“\(n)”") { $0.name = String(n.prefix(120)) }
        case "blend", "blendmode", "blending", "mode":
            let b = try word(BlendMode.self, also: ["none": .normal, "plus": .add, "lineardodge": .add, "burn": .colorBurn, "dodge": .colorDodge])
            guard k.kind.isVisual else { throw NotFor("\(k.label) is sound: it has no blend mode.") }
            return change("blend", k.blend.rawValue, b.rawValue) { $0.blend = b }
        case "fit", "fitmode", "objectfit":
            guard [.video, .image, .comp].contains(k.kind) else { throw NotFor("\(k.label) is \(k.article) clip: “fit” is for videos and pictures.") }
            // With a soft copy of itself behind it: for agents that is one more way to fit.
            let now = k.fit == .fit && k.blursBars ? "blur" : k.fit.rawValue, new = p.newID("e")
            if ["blur", "blurred", "background", "blurredbackground"].contains(Easing.key(v.text ?? "")) { return change("fit", now, "blur") { $0.fit = .fit; $0.blurBars(true, new) } }
            let m = try word(FitMode.self, also: ["cover": .fill, "crop": .fill, "contain": .fit, "original": .none, "actual": .none], more: ["blur"])
            return change("fit", now, m.rawValue) { $0.fit = m; $0.blurBars(false) }
        case "label", "tag", "clipcolor", "labelcolor",
             "color" where k.spec("color") == nil && k.spec("fill") == nil:
            if v == .string("") || v.text?.lowercased() == "none" { return change("label", k.color ?? "none", "none") { $0.color = nil } }
            guard let s = v.text?.lowercased(), let n = Palette.names.first(where: { $0 == s }) ?? ["red": "brick", "purple": "violet", "blue": "ice", "yellow": "amber", "orange": "amber", "pink": "rose", "gray": "slate", "grey": "slate"][s] else {
                throw CommandError("“\(name)” is the color of the clip on the timeline: \(Read.list(Palette.names, "or")). To color the picture use an effect or a look (apply_look).")
            }
            if Easing.key(name) == "color" { call.warn("This is the color of the clip on the timeline, and the picture looks as before. To color the picture use an effect or a look (apply_look).") }
            return change("label", k.color ?? "none", n) { $0.color = n }
        case "enabled", "visible", "shown", "active", "show": return try toggle("enabled", k.enabled) { $0.enabled = $1 }
        case "hidden", "disabled", "hide": return try toggle("enabled", k.enabled, inverted: true) { $0.enabled = $1 }
        case "locked", "lock":
            let t = try toggle("locked", k.locked) { $0.locked = $1 }
            if p.comp(comp)?.clip(k.id)?.locked == false, c.lane(k.lane).locked { call.warn("\(Show.big(Show.lane(k.lane))) is locked, so \(k.id) still can't be changed. To unlock all of it: \(Finder.unlock(k.lane, c, p)).") }
            return t
        case "muted", "mute":
            guard k.kind.hasAudio else { throw NotFor("\(k.label) is \(k.article) clip and has no sound.") }
            return try toggle("muted", k.muted) { $0.muted = $1 }
        case "solo": return try toggle("solo", k.solo) { $0.solo = $1 }
        case "motionblur": return try toggle("motion blur", k.motionBlur) { $0.motionBlur = $1 }
        case "reversed", "reverse", "backwards":
            guard k.kind.hasSourceTime else { throw CommandError("\(k.label) is \(k.article) clip: only video, sound and nested compositions can play backwards.") }
            if Edits.shown(k).isStill, v.bool == true { call.warn("\(k.label) shows one frame all the time, so “reversed” does nothing there."); return "" }
            // (A speed ramp has its own direction.)
            let t = try toggle("reversed", k.playsBackwards) { _, _ in }
            guard !t.isEmpty, let on = v.bool else { return t }
            let along = Edits.source(k, c).filter { !own.contains($0) }
            p.edit(comp) { c in for i in [k.id] + along where c.clip(i)?.playsBackwards == !on { Timeline.reverse(i, in: &c) } }
            return (k.hasTimeCurve ? "speed ramp turned round" : t) + Edits.with(along)
        case "keeppitch", "preservepitch", "pitch": return try toggle("keep pitch", k.keepPitch) { $0.keepPitch = $1 }
        case "notes", "note", "comment":
            guard let n = v.text else { throw CommandError("“notes” is text.") }
            return change("notes", "“\(k.notes ?? "")”", "“\(n)”") { $0.notes = n.isEmpty ? nil : n }
        case "parent", "follow", "follows", "attachto":
            if v == .string("") || v.bool == false || v.text?.lowercased() == "none" { return change("parent", k.parent ?? "none", "none") { $0.parent = nil } }
            let up = try Finder(project: p, comp: c, open: call.open, call: call).clip(v)
            // (One in a group is in another composition, and the reference would lead nowhere.)
            if c.clip(up.id) == nil {
                let g = c.clips.first { $0.comp != nil && p.comp($0.comp)?.clip(up.id) != nil }
                throw CommandError("\(up.label) is in another composition\(g.map { ", inside \($0.label)" } ?? ""), and a clip can only follow one beside it.\(g.map { $0.id == k.id ? "" : " To follow the whole group: \(Show.call("set", ["clip": .string(k.id), "set": ["parent": .string($0.id)]]))." } ?? "")")
            }
            var seen: Clip? = up, past: Set<ID> = []
            while let s = seen, past.insert(s.id).inserted { if s.id == k.id { throw CommandError(up.id == k.id ? "A clip can't follow itself." : "\(up.label) already follows \(k.label), so \(k.id) can't follow it too.") }; seen = c.clip(s.parent) }
            return change("parent", k.parent ?? "none", up.id) { $0.parent = up.id }
        case "link", "linked", "linkedto":
            guard v == .null || v.bool == false || ["", "none", "off", "no"].contains(v.text?.lowercased() ?? "-") else { throw CommandError("“link” can only be \"none\": then \(k.id) no longer moves together with others. group makes one clip out of several.") }
            return change("link", k.link == nil ? "none" : "with \(Read.list(c.clips.filter { $0.link == k.link && $0.id != k.id }.map(\.id)))", "none") { x in
                x.link = nil
                if let up = c.clip(k.parent), Carrier.isOne(up) { x.parent = nil }
            }
        case "speed", "playbackspeed", "rate":
            return try speed(k, try Setter.speed(v, was: k.speed, note: call.warn), in: &p)
        case _ where SlowMotionWords.names[key] != nil: return try slowMotion(k, name, v, in: &p)
        case "in", "sourcein", "inpoint", "sourcestart",
             "trimstart" where k.spec("trimStart") == nil:
            guard k.kind.hasSourceTime else { throw CommandError("\(k.label) is \(k.article) clip: it has no source to start later in.") }
            if let first = v["time"], let a = v["from"], let b = v["to"] {
                let f = Finder(project: p, comp: c, open: call.open, call: call).here(), long = try f.time(shifted(k, "end", b, c), "end") - f.time(shifted(k, "start", a, c), "start")
                return try long > c.frame / 2 ? part(k, name, from: first, "duration", .number(long), c, in: &p) : flag(k, name, first, c, in: &p)
            }
            if let first = v["time"], let l = v.object?.first(where: { $0.key != "time" }) { return try part(k, name, from: first, l.key, shifted(k, Easing.key(l.key), l.value, c), c, in: &p) }
            guard let t = Finder.second(v, rate: c.rate, length: Timeline.sourceLength(k, in: p) ?? 0) else { throw CommandError("“\(name)” is a time in the source, not \(Read.quoted(v)).") }
            let along = Edits.source(k, c).filter { !own.contains($0) }, was = Edits.shown(k)
            Timeline.slip(Set(along + [k.id]), by: (t - was.from) / k.speed, comp: comp, in: &p)
            let now = p.comp(comp)?.clip(k.id).map { Edits.shown($0).from } ?? t
            if abs(now - t) > c.frame { call.limited = true; call.warn(was.isStill ? "\(k.id) can only show \(Show.time(now)) of its source: that is where it ends." : late(k, t, now, p)) }
            return abs(now - was.from) < 1e-6 ? "" : Edits.begins(was, now) + Edits.with(along)
        case "duration", "length", "end", "out", "sourceout", "outpoint",
             "trimend" where k.spec("trimEnd") == nil:
            let f = Finder(project: p, comp: c, open: call.open, call: call).here()
            let isOut = ["out", "sourceout", "outpoint"].contains(key)
            var t = try isOut ? Finder.second(v, rate: c.rate, length: Timeline.sourceLength(k, in: p) ?? k.duration) ?? f.time(v, name) : f.time(v, name)
            if key == "duration" || key == "length" { guard t > 0 else { throw CommandError("“\(name)” has to be more than 0 seconds.") }; t += k.start }
            var along: Set<ID> = []
            if isOut {
                let was = Edits.shown(k)
                if was.isStill { throw Edits.noPart(k, t) }
                if k.hasTimeCurve, t > was.to + c.frame { call.limited = true; call.warn("\(Edits.ramp(k)).") }
                // (Backwards its last second comes first.)
                if k.playsBackwards { return try Setter.trim(k, atStart: true, to: k.reversed ? k.end - (t - k.sourceIn) / k.speed : Edits.moment(of: t, in: k), except: own, along: &along, call, comp, in: &p).map { $0 + Edits.with(along) } ?? "" }
                t = Edits.moment(of: t, in: k)
            }
            return try Setter.trim(k, atStart: false, to: t, except: own, along: &along, call, comp, in: &p).map { $0 + Edits.with(along) } ?? ""
        case "start", "at", "starttime":
            let f = Finder(project: p, comp: c, open: call.open, call: call).here(), t = try f.time(v["time"] ?? v, name), row = try v["lane"].map(lane)
            guard let end = try v["end"].map({ try f.time($0, "end") }) else { return Setter.move(k, to: t, lane: row, except: own, call, comp, in: &p) ?? "" }
            guard end > t + c.frame / 2 else { throw CommandError("“end” (\(Show.time(end))) has to be after “start” (\(Show.time(t))).") }
            // In the row of the main lane it can't begin at a time, so these are the edges of what stays. Elsewhere it goes there and is that long.
            var along: Set<ID> = [], said: [String] = []
            if k.lane == 0, c.magnetic, row ?? 0 == 0, t > k.start - c.frame / 2, end < k.end + c.frame / 2 {
                if let s = try Setter.trim(k, atStart: false, to: end, except: own, along: &along, call, comp, in: &p) { said.append(s) }
                if let n = p.comp(comp)?.clip(k.id), let s = try Setter.trim(n, atStart: true, to: n.start + t - k.start, except: own, along: &along, call, comp, in: &p) { said.append(s) }
                guard !said.isEmpty, let n = p.comp(comp)?.clip(k.id), case let seen = Edits.shown(n) else { return "" }
                return "\(Show.seconds(k.duration)) → \(Show.seconds(n.duration)) long (\(Show.span(n)))\(n.kind.hasSourceTime && !seen.isStill ? ", plays \(Show.span(seen.from, seen.to)) of the file" : "")\(said.contains { $0.hasSuffix("along") } ? ", its movement goes along" : "")\(Edits.with(along))"
            }
            // (The shorter one of both goes: where it is long there may be no room.)
            for step in end - t < k.duration ? ["length", "place"] : ["place", "length"] {
                guard let n = p.comp(comp)?.clip(k.id) else { break }
                if let s = step == "place" ? Setter.move(n, to: t, lane: row, except: own, call, comp, in: &p) : try Setter.trim(n, atStart: false, to: n.start + end - t, except: own, along: &along, call, comp, in: &p) { said.append(s) }
            }
            return said.joined(separator: ", ") + (said.isEmpty ? "" : Edits.with(along))
        case "lane", "track", "layer":
            let n = try lane(v)
            return Setter.move(k, to: k.start, lane: n, except: own, call, comp, in: &p) ?? ""
        default: return nil
        }
    }

    /// Clouds, a gradient and other generated pictures have their settings in their effect, also by the names these have elsewhere, as when they are
    /// made: "end_color", "gradient". nil when it is none, or has nothing like that.
    private func picture(_ k: Clip, _ name: String, _ v: JSON, in p: inout Project) throws -> String? {
        var notes: [String] = []
        guard let g = k.effects.first, let d = EffectRegistry.shared[g.type], d.kind == .generator, case let some = Settings.read([name: v], d, note: { notes.append($0) }), !some.isEmpty else { return nil }
        notes.forEach(call.warn)
        var list = some.map { ($0.spec.id, $0.value) }
        if Settings.blend(v) != nil, let n = Settings.counted(list.map(\.0), d) { list.append((n.spec.id, n.value.json)) }
        return try list.compactMap { try set(k.id, "\(g.id).\($0.0)", $0.1, in: &p) }.joined(separator: ", ")
    }

    /// Who gives an outline a color wants to see it: it gets a width if it has none. A box behind text needs a color.
    private func seen(_ id: ID, _ list: [(name: String, value: JSON)], in p: inout Project) throws -> [String] {
        guard let k = p.comp(comp)?.clip(id), [.text, .shape].contains(k.kind) else { return [] }
        let given = Set(list.map { Easing.key($0.name) }), width = k.prop("strokeWidth"), line = ["stroke", "outline", "border"]
        if !width.isAnimated, width.value.number == 0, list.contains(where: { s in let n = Easing.key(s.name); return (line + line.map { $0 + "color" }).contains(n) && (Settings.isColor(s.value) || s.value.object?.keys.contains { Easing.key($0) == "color" } ?? false) }),
           given.isDisjoint(with: ["strokewidth", "outlinewidth", "borderwidth"]), k.prop(k.kind == .text ? "strokeColor" : "stroke").value.color.a > 0 {
            let some = k.kind == .text ? max(2, (k.prop("size").value.number * 0.06).rounded()) : 8
            return try set(id, "strokeWidth", .number(some), in: &p).map { [$0] } ?? []
        }
        if k.kind == .text, let n = ["boxPadding", "boxRound"].first(where: { given.contains(Easing.key($0)) }), !k.prop("boxColor").isAnimated, k.prop("boxColor").value.color.a == 0 { call.warn("\(id) has no box behind its text yet, so “\(n)” can't be seen: “boxColor” makes one, like \"#000000B0\".") }
        return []
    }

    /// Width and height in pixels where a clip takes percent: "960x540", {"width": 960, "height": 540}, or two numbers so large that nobody means percent.
    /// nil for all that is in percent. (A shape has a size in pixels, and that of a text is the one of its letters.) `all` are the sizes of one movement: they
    /// are counted in the same way.
    static func pixels(_ name: String, _ v: JSON, _ k: Clip, of all: [JSON] = [], note: (String) -> Void) -> JSON? {
        let key = Easing.key(name), isSize = key == "size", text = v.double == nil ? v.text?.lowercased() : nil
        guard isSize || ["scale", "zoom"].contains(key), k.spec("scale") != nil, k.spec("width") == nil, k.spec("shapeSize") == nil, !isSize || k.spec("size") == nil,
              let n = Read.numbers(text.map { .string($0.replacingOccurrences(of: "px", with: " ")) } ?? v), n.count == 2, n.allSatisfy({ $0.value > 0 && ["", "px"].contains($0.unit) }) else { return nil }
        let px = text?.contains("px") ?? n.contains { $0.unit == "px" }, named = text.map { $0.replacingOccurrences(of: "px", with: "").contains { "x×".contains($0) } } ?? v.object?.keys.contains { ["width", "height", "w", "h"].contains(Easing.key($0)) } ?? false
        let a = n[0].value, b = n[1].value, low = min(a, b), high = max(a, b)
        guard px || (isSize ? high > 200 || named && low >= 20 : low > 800 || low > 100 && high > 400 && a != b || named && low >= 100) || all.contains(where: { pixels(name, $0, k, note: { _ in }) != nil }) else { return nil }
        if !px, !named { note("“\(name)” is in percent, so \(a.short)×\(b.short) was read as pixels.") }
        return [.number(a), .number(b)]
    }

    /// Words that stand for a combination of properties.
    private func shortcut(_ k: Clip, _ key: String, _ v: JSON, _ f: Finder, in p: inout Project) throws -> String? {
        if let px = Setter.pixels(key, v, k, note: call.warn) { return try shortcut(k, "widthheight", px, f, in: &p) }
        func each(_ list: [(String, JSON)]) throws -> String { try list.compactMap { try set(k.id, $0.0, $0.1, in: &p) }.joined(separator: ", ") }
        switch key {
        case "crop" where k.spec("cropLeft") != nil:
            if let o = v.object { return try each(o.sorted { $0.key < $1.key }.map { ("crop" + $0.key.prefix(1).uppercased() + $0.key.dropFirst(), $0.value) }) }
            // "circle", "square", "9:16": what is left has that shape, around the middle.
            if let w = v.text, Read.number(v) == nil {
                let round = ["circle", "round", "circular"].contains(Easing.key(w)), sides = w.split(whereSeparator: { ":/x".contains($0) }).compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
                let off = ["none", "off", "reset"].contains(Easing.key(w)), size = Sizing.natural(k, p, f.comp), now = size.x / max(1, size.y)
                guard let shape = round || Easing.key(w) == "square" ? 1 : off ? now : sides.count == 2 && sides[0] > 0 && sides[1] > 0 ? sides[0] / sides[1] : nil else {
                    throw CommandError("“crop” is how much goes at the sides in percent, like {\"left\": 10, \"right\": 10}, or the shape that is left: \"square\", \"circle\", \"9:16\". Not “\(w)”.")
                }
                let x = now > shape ? (1 - shape / now) * 50 : 0, y = now < shape ? (1 - now / shape) * 50 : 0
                return try each([("cropLeft", .number(x.tidy)), ("cropRight", .number(x.tidy)), ("cropTop", .number(y.tidy)), ("cropBottom", .number(y.tidy))] + (round || off ? [("cropRound", .number(round ? 100 : 0))] : []))
            }
            return try each(["cropLeft", "cropRight", "cropTop", "cropBottom"].map { ($0, v) })
        case "stroke", "outline", "border":
            // {"color": "black", "width": 4}
            guard [.text, .shape].contains(k.kind), let o = v.object else { return nil }
            return try each(o.sorted { $0.key < $1.key }.map { n, x in ["color", "colour"].contains(Easing.key(n)) ? (k.kind == .text ? "strokeColor" : "stroke", x) : ["width", "thickness", "size", "weight"].contains(Easing.key(n)) ? ("strokeWidth", x) : ("stroke " + n, x) })
        case "box", "background", "bg", "backgroundbox", "textbackground", "textbox":
            // true, or {"color": "black", "opacity": 0.6, "padding": 20, "radius": 12}
            guard k.kind == .text else { return nil }
            if let on = v.bool, v.double == nil { return try set(k.id, "boxColor", .string(on ? "#000000B0" : "#00000000"), in: &p) ?? "" }
            guard let o = v.object else { return key == "box" || key == "background" || key == "bg" ? nil : try set(k.id, "boxColor", v, in: &p) ?? "" }
            func part(_ names: String...) -> JSON? { o.first { names.contains(Easing.key($0.key)) }?.value }
            var color = part("color", "colour", "fill", "background").flatMap(Read.color) ?? RGBA(0, 0, 0, 0.7)
            if let n = part("opacity", "alpha").flatMap(Read.number) { color.a = (n.unit == "%" || n.value > 1 ? n.value / 100 : n.value).clamped(0, 1) }
            let known: Set<String> = ["color", "colour", "fill", "background", "opacity", "alpha", "padding", "margin", "radius", "round", "corner", "corners", "cornerradius", "borderradius", "enabled"]
            for n in o.keys.sorted() where !known.contains(Easing.key(n)) { call.warn("The box behind a text has no “\(n)”, so it was ignored. It has: color, opacity, padding, radius.") }
            return try each([("boxColor", .string(color.hex))] + [("boxPadding", part("padding", "margin")), ("boxRound", part("radius", "round", "corner", "corners", "cornerradius", "borderradius"))].compactMap { n, x in x.map { (n, $0) } })
        case "flip", "mirror", "mirrored", "fliphorizontal", "flipvertical", "fliph", "flipv":
            guard k.spec("scale") != nil else { return nil }
            guard let way = Setter.flips(key, v) else { throw CommandError("“flip” can be horizontal, vertical, both or none, not \(Read.quoted(v)).") }
            let q = k.prop("scale"), s = q.value.point, now = (q.keys.isEmpty ? [q.value] : q.keys.map(\.v)).map(\.point), isBack = [now.reduce(0) { $0 + $1.x } < 0, now.reduce(0) { $0 + $1.y } < 0]
            // To flip is to turn round what is there. “Mirrored” says how it should be, so said twice it stays mirrored.
            let turn = [0, 1].map { i in way[i].map { $0 ? key != "mirrored" || !isBack[i] : isBack[i] } ?? false }
            if !turn.contains(true) { return "" }
            if !q.keys.isEmpty { return turned(k, turn, in: &p) }
            let what = try each((turn[0] ? [("scale.x", .string("\(-s.x)%"))] : []) + (turn[1] ? [("scale.y", .string("\(-s.y)%"))] : []))
            return what.isEmpty ? "" : "\(Setter.mirrored(turn, isBack.map { !$0 })), so \(what)"
        case "width", "height", "w", "h":
            // Pictures are sized by their scale; an agent that thinks in pixels gets what it asks for.
            guard k.spec("width") == nil, k.spec("scale") != nil, k.spec("shapeSize") == nil, let n = Read.number(v), n.value > 0 else { return nil }
            let size = Sizing.natural(k, p, f.comp), wide = key.hasPrefix("w")
            let px = n.unit == "%" ? n.value / 100 * (wide ? f.comp.size.x : f.comp.size.y) : n.value
            let s = px / max(1, wide ? size.x : size.y) * 100
            return try set(k.id, "scale", .string("\(s.tidy)%"), in: &p).map { "\($0) (\(Int((size.x * s / 100).rounded()))×\(Int((size.y * s / 100).rounded())) px)" } ?? ""
        case "widthheight":
            guard let both = v.array, both.count == 2 else { return nil }
            guard k.spec("width") == nil, k.spec("scale") != nil, k.spec("shapeSize") == nil, let a = Read.number(both[0]), let b = Read.number(both[1]), a.value > 0, b.value > 0 else { return try each([("width", both[0]), ("height", both[1])]) }
            let frame = f.comp.size, size = Sizing.natural(k, p, f.comp)
            let box = Vec2(a.unit == "%" ? a.value / 100 * frame.x : a.value, b.unit == "%" ? b.value / 100 * frame.y : b.value)
            // All of the frame is what “fit” is for.
            if abs(box.x - frame.x) < 2, abs(box.y - frame.y) < 2, [.video, .image, .comp].contains(k.kind) { return try each([("fit", "fill"), ("scale", "100%")]) }
            let s = min(box.x / max(1, size.x), box.y / max(1, size.y)), now = Vec2((size.x * s).rounded(), (size.y * s).rounded())
            if abs(now.x - box.x) > box.x * 0.02 || abs(now.y - box.y) > box.y * 0.02 { call.warn("\(k.label) keeps its shape, so in \(Int(box.x))×\(Int(box.y)) px it is \(Int(now.x))×\(Int(now.y)). To cut it to another shape use the crop properties.") }
            return try set(k.id, "scale", .string("\((s * 100).tidy)%"), in: &p).map { "\($0) (\(Int(now.x))×\(Int(now.y)) px)" } ?? ""
        case "uppercase", "allcaps", "caps", "lowercase":
            guard k.spec("case") != nil, let on = v.bool else { return nil }
            return try set(k.id, "case", .string(!on ? "asTyped" : key == "lowercase" ? "lower" : "upper"), in: &p) ?? ""
        case "gradient", "gradientcolors", "colorgradient", "textgradient", "fillgradient", "gradientfill", "colors", "color", "colour", "fill", "textcolor", "fontcolor":
            let list = key.contains("gradient") || key == "colors"
            // The own color of a generated picture would lie behind it.
            guard k.spec("fill2") != nil else { return try Settings.blend(v) != nil ? picture(k, "gradient", v, in: &p) : !list && Settings.isColor(v) ? picture(k, "color", v, in: &p) : nil }
            // Letters and shapes fade from one color to another. (One color is set as always.)
            guard let b = Settings.blend(v) else {
                guard list else { return nil }
                if v.bool == false || ["none", "off", "no"].contains(v.text?.lowercased() ?? "") { return try set(k.id, "fill2", "#FFFFFF00", in: &p) ?? "" }
                guard Settings.isColor(v) else { throw CommandError("“\(key == "colors" ? key : "gradient")” takes two colors, like [\"#FF5FA2\", \"#7B5CFF\"], and maybe an angle: {\"from\": \"#FF5FA2\", \"to\": \"#7B5CFF\", \"angle\": 0}. 0 runs left to right, 90 top to bottom.") }
                return try set(k.id, "fill2", v, in: &p) ?? ""
            }
            if b.colors.count > 2 { call.warn("It fades between two colors here, so the first and the last of \(b.colors.count) were used.") }
            if Settings.isRound(v) { call.warn("Letters and shapes fade along a straight line, not from the middle outwards. A round gradient is a picture of its own: add_generator with “generator”: “gradient” and “settings”: {\"shape\": \"radial\"}.") }
            return try each([(k.kind == .text ? "color" : "fill", b.colors[0]), ("fill2", b.colors[b.colors.count - 1])] + (b.angle.map { [("fillAngle", .number($0.tidy))] } ?? []))
        case "color2" where k.spec("fill2") != nil: return try set(k.id, "fill2", v, in: &p) ?? ""
        case "fadein", "fadeout":
            // Sound has these as settings; pictures fade by their opacity.
            guard k.spec("fadeIn") == nil, k.spec("opacity") != nil else {
                let into = key == "fadein", isNo = v == .bool(false) || ["none", "no", "off", "false"].contains(Easing.key(v.text ?? "")), o = k.prop("opacity").keys
                // (Longer than the clip it would never be as loud as it is.)
                if let d = TimeText.read(v, rate: f.comp.rate, length: k.duration), d > k.duration + f.comp.frame / 2, p.item(k.media)?.hasAudio ?? true {
                    call.warn("\(k.id) is only \(Show.seconds(k.duration)) long, so its sound fades \(into ? "in" : "out") over all of it.")
                    return try set(k.id, into ? "fadeIn" : "fadeOut", .number(k.duration.tidy), in: &p) ?? ""
                }
                if isNo || Read.number(v)?.value == 0 {
                    if o.count > 1, let end = into ? o.first : o.last, end.v.number < 0.5 { call.warn("“\(into ? "fadeIn" : "fadeOut")” is about the sound of \(k.id), and its picture still fades \(into ? "in" : "out"). To take that off: \(Show.call("clear_animation", ["clip": .string(k.id), "property": "opacity"])).") }
                } else if k.kind == .video || k.kind == .comp {
                    let silent = p.item(k.media).map { !$0.hasAudio } ?? false
                    call.warn("“\(into ? "fadeIn" : "fadeOut")” \(silent ? "is for sound, and \(k.label) is a video without any" : "fades the sound of \(k.id)"). For its picture: \(Show.call("apply_motion", ["clip": .string(k.id), "motion": .string(into ? "fade in" : "fade out")])).")
                }
                return isNo ? try set(k.id, into ? "fadeIn" : "fadeOut", 0, in: &p) ?? "" : nil
            }
            guard let d = v == .bool(false) || ["none", "no", "off", "false"].contains(Easing.key(v.text ?? "")) ? 0 : TimeText.read(v, rate: f.comp.rate, length: k.duration), d >= 0 else { throw CommandError("“\(key == "fadein" ? "fadeIn" : "fadeOut")” is a number of seconds, not \(Read.quoted(v)).") }
            let long = min(d, k.duration / 2), full = Value.number(k.prop("opacity").keys.map(\.v.number).max() ?? k.prop("opacity").value.number), ease = Easing.named("easyEase") ?? Easing.all[2]
            // None at all: the fade that is there goes.
            guard long > 0 else {
                let q = k.prop("opacity"), out = key == "fadeout", gone = "no longer fades \(out ? "out" : "in")"
                // (A dissolve where no other clip follows is a fade as well.)
                let dissolves = (out ? k.transitionOut : k.transitionIn)?.type == "crossfade" && Timeline.neighbor(k, after: out, in: f.comp) == nil
                if dissolves { Edits.change(k.id, comp, in: &p) { if out { $0.transitionOut = nil } else { $0.transitionIn = nil } } }
                guard let i = out ? q.keys.indices.last : q.keys.indices.first, q.keys.count > 1, q.keys[i].v.number < 0.5, out ? q.keys[i].t > k.duration - 0.05 : q.keys[i].t < 0.05 else { return dissolves ? gone : "" }
                Edits.change(k.id, comp, in: &p) { c in
                    var o = c.prop("opacity")
                    o.keys.remove(at: i)
                    if o.keys.count == 1 { o = Prop(o.keys[0].v) }
                    c.props["opacity"] = o
                }
                return gone
            }
            Edits.change(k.id, comp, in: &p) { c in
                var o = c.prop("opacity")
                let none = Value.number(0), out = key == "fadeout"
                Edits.animate(&o, ClipProps.opacity, [(out ? c.duration - long : 0, out ? full : none, ease), (out ? c.duration : long, out ? none : full, ease)])
                c.props["opacity"] = o
            }
            return "\(key == "fadein" ? "fades in" : "fades out") over \(Show.seconds(long)) (opacity keyframes)"
        case "pan", "balance":
            guard k.spec("pan") != nil, let side = ["left": -100.0, "l": -100, "right": 100, "r": 100, "center": 0, "centre": 0, "middle": 0, "c": 0][Easing.key(v.text ?? "")] else { return nil }
            return try set(k.id, "pan", .number(side), in: &p) ?? ""
        case "transparency", "transparent":
            // (“True” doesn't say how much.)
            if v == .bool(true) || ["true", "yes", "on"].contains(Easing.key(v.text ?? "")) {
                guard let clip = call["clip"] else { call.warn("“\(key)” is in percent, so “true” was left out."); return "" }
                throw CommandError("“\(key)” is in percent. To make \(own.count > 1 ? "them" : "it") half transparent: \(Show.call("set", ["clip": clip, "set": ["transparency": 50]])). To hide \(own.count > 1 ? "them" : "it"): \(Show.call("set", ["clip": clip, "set": ["enabled": false]])).")
            }
            guard k.spec("opacity") != nil, let n = Read.number(v), n.value >= 0, n.value <= 100 else { return nil }
            let isPart = n.unit.isEmpty && n.value > 0 && n.value <= 1, part = isPart ? n.value * 100 : n.value
            if isPart { call.warn("“\(key)” is in percent: \(n.value.short) was read as \(part.tidy.short)%. For \(n.value.short)% write \"\(n.value.short)%\".") }
            return try set(k.id, "opacity", .string("\(100 - part)%"), in: &p) ?? ""
        case "center", "centered", "centre":
            guard k.spec("position") != nil, v.bool != false else { return nil }
            // {"center": "horizontal"} is one side only; "top left" and "50%, 20%" say where its middle goes.
            let w = Easing.key(v.text ?? "")
            if let side = ["horizontal": "x", "horizontally": "x", "x": "x", "h": "x", "vertical": "y", "vertically": "y", "y": "y", "v": "y"][w] { return try set(k.id, "position.\(side)", 0, in: &p) ?? "" }
            let isHere = v.bool == true || v.double == 1 || ["", "both", "center", "centre", "middle", "frame", "screen", "canvas", "video", "picture"].contains(w)
            return try set(k.id, "position", isHere ? "center" : v, in: &p) ?? ""
        case "bold" where k.kind == .text: return try set(k.id, "weight", v, in: &p) ?? ""
        // A text has a soft shadow of its own; one with a color or a place is an effect. "true" and 1 only say that there should be one.
        case _ where ["shadow", "textshadow"].contains(key) && k.kind == .text && v.object == nil && Read.color(v) == nil && !k.effects.contains { $0.type == "dropShadow" }:
            let word = v.text?.lowercased() ?? ""
            if v == .bool(false) || ["none", "off", "no", "false"].contains(word) { return try set(k.id, "shadow", 0, in: &p) ?? "" }
            if v == .bool(true) || v == .number(1) || ["soft", "on", "yes", "true", "1"].contains(word) { return try set(k.id, "shadow", 50, in: &p) ?? "" }
            return key == "shadow" ? nil : try set(k.id, "shadow", v, in: &p) ?? ""
        case _ where Setter.effects[key] != nil && k.kind.isVisual && (k.spec(key) == nil || key == "shadow"): return try effect(k, key, v, f, in: &p)
        default: return nil
        }
    }

    /// What a flip does left to right and top to bottom: true turns the picture round, false sets it back, nil leaves that side alone. No answer for words that say none of it.
    private static func flips(_ key: String, _ v: JSON) -> [Bool?]? {
        func on(_ j: JSON) -> Bool { j.bool ?? !["none", "normal", "original", "reset"].contains(Easing.key(j.text ?? "")) }
        // {"horizontal": true, "vertical": false}
        if let o = v.object {
            func side(_ first: String) -> Bool? { o.first { Easing.key($0.key).first.map(first.contains) ?? false }.map { on($0.value) } }
            let both = [side("hx"), side("vy")]
            return both == [nil, nil] ? nil : both
        }
        if let one = ["horizontal", "vertical"].firstIndex(where: { key.hasSuffix($0) || key == "flip\($0.prefix(1))" }) { return [0, 1].map { $0 == one ? on(v) : nil } }
        if !on(v) { return [false, false] }
        let word = Easing.key(v.array?.compactMap(\.text).joined() ?? v.text ?? ""), both = word == "both" || word == "xy"
        let across = both || word.contains("hor") || ["h", "x", "left", "right", "leftright", "lefttoright"].contains(word), up = both || word.contains("ver") || ["v", "y", "up", "down", "updown", "upsidedown", "topbottom", "toptobottom"].contains(word)
        return across || up ? [across ? true : nil, up ? true : nil] : word.isEmpty || v.bool == true ? [true, nil] : nil
    }

    /// Numbers say how large a clip gets, one for both sides or one for each, so what is mirrored stays that. (One below 0 turns it itself. By that both sides
    /// can be below 0, and for the whole clip the next number turns it back.)
    static func facing(_ v: Value, _ j: JSON, _ s: Slot, _ k: Clip, note: (String) -> Void) -> Value {
        guard s.owner == .clip, s.spec.id == "scale", s.part == nil, Read.numbers(j) != nil, v.point.x > 0, v.point.y > 0 else { return v }
        let q = k.prop("scale"), now = (q.keys.isEmpty ? [q.value] : q.keys.map(\.v)).map(\.point), isBack = [now.reduce(0) { $0 + $1.x } < 0, now.reduce(0) { $0 + $1.y } < 0]
        guard isBack.contains(true) else { return v }
        note("\(k.label) stays \(mirrored(isBack, isBack)). To turn it back: \(Show.call("set", ["clip": .string(k.id), "set": ["flip": false]])).")
        return .point(Vec2(v.point.x * (isBack[0] ? -1 : 1), v.point.y * (isBack[1] ? -1 : 1)))
    }

    /// What was turned round, in words: that a scale of -100% is a mirrored picture not everybody knows.
    private static func mirrored(_ turn: [Bool], _ isBack: [Bool]) -> String {
        func names(_ l: [Int]) -> String { Read.list(l.map { $0 == 0 ? "left to right" : "top to bottom" }) }
        let some = [0, 1].filter { turn[$0] }, now = some.filter { isBack[$0] }
        return now.isEmpty ? "no longer mirrored \(names(some))" : "mirrored \(names(now))"
    }

    /// Mirrors a clip whose scale has keyframes: each of them is turned, so it grows or shrinks as before.
    private func turned(_ k: Clip, _ turn: [Bool], in p: inout Project) -> String {
        var s = k.prop("scale")
        func isBack(_ i: Int) -> Bool { s.keys.reduce(0) { $0 + (i == 0 ? $1.v.point.x : $1.v.point.y) } < 0 }
        func eases(_ e: [Ease]) -> [Ease] { (e.count == 1 ? [e[0], e[0]] : e).enumerated().map { i, x in turn[i] ? Ease(speed: -x.speed, influence: x.influence) : x } }
        func way(_ v: Value) -> Value { .point(Vec2(v.point.x * (turn[0] ? -1 : 1), v.point.y * (turn[1] ? -1 : 1))) }
        for i in s.keys.indices { (s.keys[i].v, s.keys[i].intoEase, s.keys[i].outEase) = (way(s.keys[i].v), eases(s.keys[i].intoEase), eases(s.keys[i].outEase)) }
        s.value = way(s.value)
        Edits.change(k.id, comp, in: &p) { $0.props["scale"] = s }
        return "\(Setter.mirrored(turn, [0, 1].map(isBack))), and the \(Read.count(s.keys.count, "keyframe")) of its scale \(s.keys.count == 1 ? "stays" : "stay")"
    }

    /// What people ask for like a property though an effect does it, and the setting that a bare number is for.
    private static let effects: [String: (id: String, amount: String)] = [
        "shadow": ("dropShadow", "opacity"), "dropshadow": ("dropShadow", "opacity"), "textshadow": ("dropShadow", "opacity"), "boxshadow": ("dropShadow", "opacity"), "glow": ("glow", "amount"), "blur": ("gaussianBlur", "radius"),
        "vignette": ("vignette", "amount"), "grain": ("filmGrain", "amount"), "sharpen": ("sharpen", "amount"), "exposure": ("colorAdjust", "exposure"), "brightness": ("colorAdjust", "exposure"), "contrast": ("colorAdjust", "contrast"),
        "saturation": ("colorAdjust", "saturation"), "temperature": ("colorAdjust", "temperature"), "highlights": ("colorAdjust", "highlights"), "shadows": ("colorAdjust", "shadows"), "vibrance": ("colorAdjust", "vibrance"),
    ]

    /// The same for all who ask for a property: "blur" and "Gaussian Blur" are the radius of one.
    static func effect(for name: String) -> (id: String, amount: String)? {
        let k = Easing.key(name)
        return effects[k] ?? effects.values.first { $0.id != "colorAdjust" && Easing.key($0.id) == k }
    }

    /// Names that `set` has a use for, whatever kind of clip it is, in small letters.
    static let known = Set(ClipKind.allCases.flatMap { ClipProps.specs(for: $0) }.map { Easing.key($0.id) } + effects.keys + ["speed", "playbackspeed", "start", "starttime", "duration", "length", "name", "blend", "blendmode", "fit", "lane", "track", "muted", "locked", "enabled",
                                   "visible", "parent", "crop", "flip", "mirrored", "width", "height", "color", "font", "fontsize", "size", "text", "textcolor", "fontfamily", "fadein", "fadeout", "gain", "motionblur", "transparency"] + SlowMotionWords.names.keys)

    /// "shadow": true, "blur": 20, "saturation": -30: puts the effect on, or changes the one that is there.
    private func effect(_ k: Clip, _ key: String, _ v: JSON, _ f: Finder, in p: inout Project) throws -> String? {
        guard let e = Setter.effects[key], let d = EffectRegistry.shared[e.id] else { return nil }
        let old = Finder.holder(e.amount, d.id, k), step = Settings.step(v)
        // (“+=20” of what isn't there yet is 20, and less of it is nothing.)
        if old == nil, step?.sign == "-=", d.param(e.amount)?.range?.lowerBound == 0 { return "" }
        let v = old == nil ? step.map { .string(($0.sign == "-=" ? "-" : "") + $0.by) } ?? v : v, number = Read.number(v)
        if v == .bool(false) || ["none", "off", "no"].contains(v.text?.lowercased() ?? "") {
            guard let old else { return "" }
            Edits.change(k.id, comp, in: &p) { x in x.effects.removeAll { $0.id == old.id } }
            return "without \(d.name)"
        }
        var settings = v.object ?? [:]
        // "shadow": 1 only says that there should be one.
        let plain = v == .bool(true) || v.text == "true" || (number?.value == 1 && number?.unit == "" && e.id != "colorAdjust")
        if v.object == nil, !plain {
            // (Also "low", "strong" and "warm".)
            if number != nil || step != nil || v.text.flatMap({ w in d.param(e.amount).map { Read.isAmount(w, $0) } }) ?? false { settings[key == "brightness" ? key : e.amount] = v } else if Read.color(v) != nil, let c = d.params.first(where: { $0.kind == .color }) { settings[c.id] = v }
            else if let w = v.text, !w.isEmpty, v.bool == nil { call.warn("“\(key)” takes a number here, so “\(w)” was ignored.") }
        }
        // (What none of its settings is called changes nothing, and is no reason to put it on.)
        if !settings.isEmpty, !settings.keys.contains(where: { ["preset", "enabled", "on"].contains(Easing.key($0)) }), Settings.read(settings, d, note: { _ in }).isEmpty { throw CommandError(Settings.unknown(settings.keys.sorted(), d)) }
        // The same words mean the same each time: no color at all, and not the usual colors again.
        if let old, key == "saturation", v.object == nil, step == nil, number?.value == 0, let least = d.param("saturation")?.range?.lowerBound, old.params["saturation"]?.keys.isEmpty ?? false, old.params["saturation"]?.value.number == least {
            call.warn("“saturation” 0 was read as no color at all, and \(k.id) has none already. For its usual colors: \(Show.call("set", ["clip": .string(k.id), "set": .object(["\(old.id).saturation": 0])])).")
            return ""
        }
        if let old { return try Settings.read(settings, d, note: call.warn).compactMap { try set(k.id, "\(old.id).\($0.spec.id)", $0.value, in: &p) }.joined(separator: ", ") }
        if settings.isEmpty, !plain, Effects.idle.contains(d.id) { return "" }
        return "with the effect " + (try Effects.add(d.id, settings, preset: nil, to: k.id, comp, call, in: &p).text)
    }

    /// The setting that a word like “blur” stands for, where it can have keyframes. (Brightness is counted in another way there.)
    static func inEffect(_ name: String) -> (id: String, amount: String)? { let k = Easing.key(name); return k == "brightness" ? nil : effects[k] }

    /// Whether its effect is put on when such a word is to move. (Its ends are read as `set` reads them, brightness too.)
    static func comes(_ name: String) -> Bool { effects[Easing.key(name)] != nil }

    /// “Blur” on a clip that has such an effect.
    static func slot(_ name: String, _ k: Clip) -> Slot? {
        inEffect(name).flatMap { e in Finder.holder(e.amount, e.id, k).flatMap { Finder.slot("\($0.id).\(e.amount)", k, note: { _ in }) } }
    }

    /// “Blur” at a time is the radius of an effect, which the clip gets for it, at nothing until it moves, and “width” is the scale: the property that has
    /// the keyframes, and what it is to be. nil for what has none.
    func moving(_ x: (name: String, value: JSON), _ id: ID, in p: inout Project) throws -> (name: String, value: JSON)? {
        let key = Easing.key(x.name), e = Setter.effects[key], isSize = ["width", "height", "w", "h", "widthheight"].contains(key)
        guard let c = p.comp(comp), let k = c.clip(id), k.kind.isVisual, e != nil || isSize && k.spec("scale") != nil && k.spec("shapeSize") == nil && Titles.parts(id, c).count < 2 else { return nil }
        // (A color, or several settings at once, are no single number.)
        if Read.number(x.value) == nil, Read.color(x.value) != nil { return nil }
        if let o = x.value.object, o.count != 1 || !["amount", "value", "strength", Easing.key(e?.amount ?? "")].contains(Easing.key(o.first?.key ?? "")) { return nil }
        // It is set as always on a copy where nothing moves, and what comes out is the value for that moment.
        var still = p
        let old = e.flatMap { Finder.holder($0.amount, $0.id, k) }
        Edits.change(id, comp, in: &still) { c in
            c.props["scale"]?.keys = []
            // (Of several of a kind only the one that is meant.)
            if let e { c.effects.removeAll { $0.type == e.id && $0.id != old?.id }; for i in c.effects.indices where c.effects[i].type == e.id { c.effects[i].params[e.amount]?.keys = [] } }
        }
        guard let was = still.comp(comp)?.clip(id) else { return nil }
        _ = try apply([x], to: [id], in: &still)
        guard let n = still.comp(comp)?.clip(id) else { return nil }
        guard let e, let d = EffectRegistry.shared[e.id], let s = d.param(e.amount) else {
            // (All of the frame is set with “fit”, which holds for the whole clip. Here it is the scale that comes to the same.)
            var rest = n
            (rest.props["scale"], rest.fit) = (was.props["scale"], was.fit)
            let a = Sizing.natural(n, p, c), b = Sizing.natural(was, p, c), v = n.prop("scale").value.point
            return rest == was && b.x * b.y > 0 ? ("scale", .array([.number((v.x * a.x / b.x).tidy), .number((v.y * a.y / b.y).tidy)])) : nil
        }
        let new = n.effects.last { $0.type == d.id }
        guard var one = old ?? new else { return nil }
        if old == nil {
            let told = call.warnings.count
            one.id = try Effects.add(d.id, [:], preset: nil, to: id, comp, call, in: &p).id
            call.unsay(after: told)
            one.params[e.amount] = Prop(.number(0))
            Edits.change(id, comp, in: &p) { c in if let i = c.effects.firstIndex(where: { $0.id == one.id }) { c.effects[i] = one } }
            call.warn("“\(x.name)” is \(d.id).\(e.amount) here, a setting of the effect \(d.name), which was put on for it.")
        }
        return ("\(one.id).\(e.amount)", new.map { ($0.params[e.amount]?.value ?? s.def).json } ?? 0)
    }

    // MARK: Shared with other commands

    /// `own`: what goes there. In front of all others it stays where it is, or each time it would lie one lane higher.
    static func lane(_ j: JSON, _ c: Comp, own: Set<ID> = []) -> Int? {
        if let i = j.int { return i.clamped(-99, 99) }
        let k = Easing.key(j.text ?? ""), mine = c.clips.filter { own.contains($0.id) && $0.kind != .audio }.map(\.lane), rest = c.clips.filter { !own.contains($0.id) }.map(\.lane) + [0]
        switch k {
        case "main", "mainlane", "primary", "video", "base": return 0
        case "top", "front", "above", "new", "newlane", "overlay", "overlays", "text", "titles", "graphics": return mine.min().flatMap { $0 > rest.max() ?? 0 ? $0 : nil } ?? Edits.top(c)
        case "bottom", "back", "behind", "below": return mine.max().flatMap { $0 < rest.min() ?? 0 ? $0 : nil } ?? min(0, c.clips.map(\.lane).min() ?? 0) - 1
        case "audio", "sound", "music", "voice", "voiceover", "sfx": return -1
        // V1 is the main lane in other programs, V2 the first above it, A1 the first sound.
        case _ where k.range(of: #"^(v|video|videotrack|a|audio|audiotrack)[1-9]\d?$"#, options: .regularExpression) != nil:
            let n = Int(k.drop { !$0.isNumber }) ?? 1
            return k.hasPrefix("v") ? n - 1 : -n
        default:
            // "above c6" is right over that clip, or over all of its title, and "same as c6" is its lane. (To go below it that one would have to make room.)
            let t = j.text ?? ""
            if let r = t.range(of: #"\b[cC]\d+\b"#, options: .regularExpression), case let w = t[..<r.lowerBound].lowercased(), !w.contains(where: \.isNumber) {
                guard let o = c.clip(t[r].lowercased()), !["below", "under", "behind", "beneath"].contains(where: w.contains) else { return nil }
                if ["above", "over", "top", "front"].contains(where: w.contains) { return o.lane < 0 ? nil : 1 + (Titles.parts(o.id, c) + [o]).reduce(0) { max($0, $1.lane) } }
                return ["same", "lane"].contains(where: t.lowercased().contains) ? o.lane : nil
            }
            return t.split(whereSeparator: { !$0.isNumber && $0 != "-" }).first.flatMap { Int($0) }?.clamped(-99, 99)
        }
    }

    /// 2, "2x", "200%", "half": how fast something plays.
    static func speed(_ v: JSON, was: Double = 1, note: (String) -> Void) throws -> Double {
        if let w = ["half": 0.5, "double": 2, "normal": 1, "slow": 0.5, "slowmotion": 0.4, "slowmo": 0.4, "fast": 2][Easing.key(v.text ?? "")] { return w }
        // "+20%" is that much faster than it is. (Below zero would be backwards.)
        if let t = v.text?.trimmingCharacters(in: .whitespaces), let sign = ["+=", "-=", "*=", "/=", "+", "-"].first(where: { t.hasPrefix($0) }), let n = Read.number(.string(String(t.dropFirst(sign.count)))), n.value > 0, sign != "-" || n.unit == "%" {
            let k = n.unit == "%" ? n.value / 100 : n.value, by = n.unit == "%" ? k * was : k, new = ["*=": was * k, "/=": was / k][sign] ?? (sign.hasPrefix("+") ? was + by : was - by)
            if new > 0 {
                if sign.count == 1 { note("“speed”: \(Read.quoted(v)) was read as a change, \(was.short)× \(sign) \(n.value.short)\(n.unit) = \(new.tidy.short)×.") }
                return try speed(.number(new.tidy), note: note)
            }
        }
        guard let n = Read.number(v), n.value != 0 else { throw CommandError("“speed” is a factor: 2 is twice as fast, 0.5 half speed. \(Read.quoted(v)) isn't one.") }
        if n.value < 0 { throw CommandError("“speed” has to be more than 0. To play backwards use reverse (or \"reversed\": true).") }
        var s = n.unit == "%" ? n.value / 100 : n.value
        if n.unit.isEmpty, s > 16 { note("“speed” is a factor: \(n.value.short) was read as \(n.value.short)%, which is \((s / 100).short)×. For \(n.value.short) times as fast write \"\(n.value.short)x\"."); s /= 100 }
        let all = Clip.speeds, r = s.clamped(all.lowerBound, all.upperBound)
        if r != s { note("“speed” goes from \(all.lowerBound.short) to \(all.upperBound.short), so \(s.short) became \(r.short).") }
        return r
    }

    func speed(_ k: Clip, _ s: Double, in p: inout Project) throws -> String {
        guard k.kind.hasSourceTime else {
            // (At its own pace everything runs anyway.)
            if s == 1 { return "" }
            throw CommandError("\(k.label) is \(k.article) clip: only video, sound and nested compositions have a speed. Change its “duration” instead.")
        }
        if let c = p.comp(comp), k.hasTimeCurve {
            // One speed takes the place of a ramp and shows the same part of the file, the same way round.
            if Edits.shown(k).isStill { throw Edits.noSpeed(k) }
            let part = Edits.played(k, c), back = k.playsBackwards
            for i in [k.id] + Edits.twins(k, c).map(\.id) {
                Edits.change(i, comp, in: &p) { $0.props["timeRemap"] = nil; $0.sourceIn = part.from; $0.speed = 1; $0.reversed = back }
                Timeline.setLength(i, c.snapToFrame(part.to - part.from), comp: comp, in: &p)
            }
            guard let even = p.comp(comp)?.clip(k.id) else { return "" }
            let said = try speed(even, s, in: &p)
            Spot.settle(k, call, comp, in: &p)
            return "one speed instead of its ramp, \(said.isEmpty ? "1× (now \(Show.seconds(even.duration)) long)" : said)"
        }
        if abs(k.speed - s) < 1e-9 { return "" }
        let along = (p.comp(comp).map { Edits.source(k, $0) } ?? []).filter { !own.contains($0) }
        Timeline.setSpeed(Set(along + [k.id]), s, comp: comp, in: &p)
        Spot.settle(k, call, comp, in: &p)
        let now = p.comp(comp)?.clip(k.id) ?? k
        let tip = p.comp(comp).flatMap { SlowMotionWords.tip(now, p, $0) }.map { "; \($0)" } ?? ""
        return "speed \(k.speed.short)× → \(s.short)× (now \(Show.seconds(now.duration)) long)\(Edits.with(along))\(tip)"
    }

    /// “in” and a length are one part of the file, so they are set together.
    static func parted(_ list: [(name: String, value: JSON)]) -> [(name: String, value: JSON)] {
        func time(_ names: [String]) -> Int? { list.lastIndex { names.contains(Easing.key($0.name)) && $0.value.object == nil } }
        guard let i = time(["in", "sourcein", "inpoint", "sourcestart"]) else { return list }
        var list = list
        if let l = time(["out", "sourceout", "outpoint"]) ?? time(["duration", "length"]) ?? time(["end"]) {
            list[i].value = .object(["time": list[i].value, list[l].name: list[l].value])
            list.remove(at: l)
        } else if let s = list.last(where: { ["start", "at", "starttime"].contains(Easing.key($0.name)) })?.value, let a = s["time"], let b = s["end"], ![a, b].contains(where: { $0.text.flatMap(\.first).map("+-−".contains) ?? false }) {
            // (A start and an end are a place, which comes after it. How long that is counts here.)
            list[i].value = .object(["time": list[i].value, "from": a, "to": b])
        }
        return list
    }
    /// Why a clip doesn't begin where it was to.
    private func late(_ k: Clip, _ t: Double, _ now: Double, _ p: Project) -> String {
        // (Of a speed ramp trim only cuts what it shows.)
        let isThere = !k.hasTimeCurve && t < (Timeline.sourceLength(k, in: p) ?? 0) - 0.1
        if let c = p.comp(comp), let s = Edits.heldUp(k.id, by: t - now, c, p, then: { Show.call("set", ["clip": .string(k.id), "set": ["in": .number((now + $0).tidy)]]) }) { return "\(k.id) can only start at \(Show.time(now)) of its source: \(s)" }
        return "\(k.id) can only start at \(Show.time(now)) of its source: otherwise it would run out before the clip ends.\(isThere ? " To let it start at \(Show.time(t)) and get shorter: \(Show.call("trim", ["clip": .string(k.id), "in": .number(t.tidy)]))." : "")"
    }
    /// The length comes before the start where the clip gets shorter: all of a file has nothing to begin later in.
    private func part(_ k: Clip, _ name: String, from a: JSON, _ what: String, _ b: JSON, _ c: Comp, in p: inout Project) throws -> String {
        if Setter.goes(k, with: own, c) { return "" }
        let f = Finder(project: p, comp: c, open: call.open, call: call).here(), full = Timeline.sourceLength(k, in: p) ?? 0, key = Easing.key(what), isOut = key.contains("out")
        guard let s = Finder.second(a, rate: c.rate, length: full) else { throw CommandError("“\(name)” is a time in the source, not \(Read.quoted(a)).") }
        let t = try isOut ? Finder.second(b, rate: c.rate, length: full) ?? f.time(b, what) : f.time(b, what), was = Edits.shown(k)
        if isOut, was.isStill { throw Edits.noPart(k, s) }
        let long = isOut ? (t - s) / k.speed : key == "end" ? t - k.start : t, more = max(0, long - k.duration), along = Edits.source(k, c).filter { i in !own.contains(i) || c.clip(i).map { Setter.goes($0, with: own, c) } ?? false }
        guard long > c.frame / 2 else { throw CommandError(!isOut && key != "end" ? "“\(what)” has to be more than 0 seconds." : "“\(what)” (\(Show.time(t))) has to be after \(key == "end" ? "the start of \(k.id) (\(Show.time(k.start)))" : "“\(name)” (\(Show.time(s)))").") }
        func begin(at s: Double) { if let n = p.comp(comp)?.clip(k.id) { Timeline.slip(Set(along + [k.id]), by: (s - Edits.shown(n).from) / n.speed, comp: comp, in: &p) } }
        // (Backwards the end that gets longer goes to what is earlier in the file.)
        if more > 0 { begin(at: k.reversed ? s + more * k.speed : s) }
        let length = try set(k.id, "duration", .number(long), in: &p)
        begin(at: s)
        let now = p.comp(comp)?.clip(k.id).map { Edits.shown($0).from } ?? s
        if abs(now - s) > c.frame { call.limited = true; call.warn(late(k, s, now, p)) }
        return ([abs(now - was.from) < 1e-6 ? nil : Edits.begins(was, now), length].compactMap { $0 }.joined(separator: ", ")) + (length == nil && abs(now - was.from) > 1e-6 ? Edits.with(along) : "")
    }

    /// A sound that is named beside its picture, from the same start to the same end: it goes along with that one.
    private static func goes(_ k: Clip, with own: Set<ID>, _ c: Comp) -> Bool {
        k.kind == .audio && k.link != nil && own.contains(k.id) && c.clips.contains { own.contains($0.id) && $0.kind != .audio && $0.link == k.link && $0.media == k.media && abs($0.start - k.start) < c.frame / 2 && abs($0.end - k.end) < c.frame / 2 }
    }

    /// Moves one edge of a clip as far as its source and neighbors let it. nil when nothing changed. What is linked to it and has the same edge
    /// goes `along`, `except` for clips that are changed for themselves.
    static func trim(_ k: Clip, atStart: Bool, to t: Double, ripple: Bool = false, except own: Set<ID> = [], along: inout Set<ID>, _ call: Call, _ comp: ID, in p: inout Project) throws -> String? {
        guard let c = p.comp(comp) else { return nil }
        guard atStart ? t < k.end - c.frame * 0.5 : t > k.start + c.frame * 0.5 else { throw CommandError("\(k.label) runs from \(Show.time(k.start)) to \(Show.time(k.end)); \(atStart ? "its start can't go to" : "its end can't go to") \(Show.time(t)). To remove it use delete_clips.") }
        func meets(_ x: Clip) -> Bool { abs(atStart ? x.start - k.start : x.end - k.end) < c.frame * 0.51 }
        if goes(k, with: own, c) { return nil }
        var more = Edits.partners([k.id], c).filter { i in c.clip(i).map { meets($0) && (!own.contains(i) || goes($0, with: own, c)) } ?? false }
        let before = p, e = c.frame * 0.51
        // A piece of its sound that lies wholly in what is cut off goes with that, as when those seconds are deleted. The piece that runs at the new
        // edge ends there. (Other things that are linked to it stay: only their time is the same.)
        func isIn(_ x: Clip) -> Bool { atStart ? x.end < t + e : x.start > t - e }
        if case let shut = more.filter({ c.clip($0).map(isIn) ?? false }), !shut.isEmpty {
            let same = Edits.source(k, c).compactMap(c.clip).filter { !own.contains($0.id) && (atStart ? $0.start > k.start - e : $0.end < k.end + e) }, gone = same.filter(isIn)
            more = more.subtracting(shut).union(same.filter { !isIn($0) && $0.start < t - e && $0.end > t + e }.map(\.id))
            if !gone.isEmpty {
                Timeline.remove(Set(gone.map(\.id)), comp: comp, in: &p)
                call.warn("\(Finder.some(gone)) \(gone.count == 1 ? "belongs" : "belong") to \(k.id) and lay wholly in what was cut off, so \(gone.count == 1 ? "it was" : "they were") deleted with it.")
            }
            let other = shut.subtracting(gone.map(\.id)).compactMap(c.clip)
            if !other.isEmpty { call.warn("\(Finder.some(other)) \(other.count == 1 ? "is" : "are") linked to \(k.id) and lay wholly in what was cut off. \(other.count == 1 ? "It wasn't" : "They weren't") cut.") }
        }
        Timeline.trim(more.union([k.id]), atStart: atStart, to: t, ripple: ripple, comp: comp, in: &p)
        guard let n = p.comp(comp)?.clip(k.id) else { return nil }
        along.formUnion(more)
        let want = abs(atStart ? k.end - t : t - k.start)
        if abs(n.duration - want) > c.frame * 0.6 {
            call.limited = true
            let room = Timeline.handles(k, in: before), all = k.duration + (atStart ? room.before : room.after), out = want > all + c.frame && n.duration > all - c.frame * 1.5
            // (Its sound can be what was stopped.)
            func far(_ x: Clip) -> Double { let l = Timeline.trimLimits(x, atStart: atStart, ripple: ripple || c.magnetic && k.lane == 0, comp: c, in: before); return atStart ? k.end - l.lowerBound : l.upperBound - k.start }
            let other = far(k) < n.duration + c.frame / 2 ? nil : c.clips.first { more.contains($0.id) && far($0) < n.duration + c.frame / 2 }
            call.warn(out ? "\(k.id) could only become \(Show.seconds(n.duration)) long instead of \(Show.seconds(want)): there is no more of its source. Slow it down (speed) or freeze its last frame to fill the time." : "\(k.id) could only become \(Show.seconds(n.duration)) long instead of \(Show.seconds(want)): \(atStart && n.start < c.frame / 2 ? "nothing comes before the start of the timeline" : "the next clip on lane \(other?.lane ?? k.lane) is in the way\(other.map { " of \($0.id), which goes along" } ?? "")").")
        }
        if abs(n.duration - k.duration) < 1e-6 { return nil }
        // The words of a title design come and go by its length. (Any other movement went along with the edge it is at.)
        var carried = false
        for x in c.clips where x.id == k.id || more.contains(x.id) {
            guard let n = p.comp(comp)?.clip(x.id), case let head = atStart ? x.duration - n.duration : 0 else { continue }
            var y = n
            if let d = Titles.designed([x], start: n.start, duration: n.duration, head: head, c)?[x.id] { y.props = d.props; y.effects = d.effects }
            if y != n { Edits.change(x.id, comp, in: &p) { $0 = y } }
            let cut = Timeline.trimmed(x, start: x.start + head, end: x.start + head + n.duration)
            if x.id == k.id { carried = y.props != cut.props || y.effects != cut.effects || y.masks != cut.masks }
        }
        return "\(Show.seconds(k.duration)) → \(Show.seconds(n.duration)) long (\(Show.span(n)))\(carried ? ", its movement goes along" : "")"
    }

    /// Why a clip isn't on the lane that was named.
    static func missed(_ lane: Int, _ k: Clip) -> String {
        k.kind == .audio && lane >= 0 ? "Sounds stay on the lanes below the pictures, so \(k.id) is on lane \(k.lane)." : "Lane \(lane) has no room there, so \(k.id) went to lane \(k.lane)."
    }

    /// Moves a clip, with what is linked to it, and says where it ended up. nil when it stayed.
    static func move(_ k: Clip, to t: Double, lane: Int?, except own: Set<ID> = [], _ call: Call, _ comp: ID, in p: inout Project) -> String? {
        guard let c = p.comp(comp) else { return nil }
        let at = max(0, t), along = Edits.partners([k.id], c).subtracting(own)
        Timeline.move(along.union([k.id]), by: at - k.start, lanes: (lane ?? k.lane) - k.lane, comp: comp, in: &p)
        // (In front of all others it is meant to lie over the words, too.)
        if lane ?? 0 < Edits.top(c) { Spot.settle(k, on: lane, call, comp, in: &p) }
        guard let n = p.comp(comp)?.clip(k.id) else { return nil }
        if let lane, n.lane != lane { call.warn(Setter.missed(lane, n)); if n.lane == k.lane { call.limited = true } }
        if c.magnetic, n.lane == 0, k.lane != 0 || at != k.start { call.due[k.id] = at }
        if n.start == k.start && n.lane == k.lane { return nil }
        Spot.tellUnseen([k.id] + along, since: c, call, comp, in: p)
        return "moved to \(Show.span(n)) on \(Show.lane(n.lane))\(Edits.with(along))"
    }
}

extension Int {
    func clamped(_ a: Int, _ b: Int) -> Int { Swift.min(Swift.max(self, a), b) }
}
