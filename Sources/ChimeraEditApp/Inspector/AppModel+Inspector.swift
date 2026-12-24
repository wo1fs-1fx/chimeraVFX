import AppKit
import EditCore
import EditEffects
import EditRender

// Changes only the inspector makes. With several clips selected they go to all of them.

extension AppModel {
    /// The selected clips that may be changed, or the one that shows.
    var editable: [Clip] {
        let list = clips.isEmpty ? [clip].compactMap { $0 } : clips
        return list.filter { !isLocked($0) }
    }

    /// Changes every selected clip that isn't locked.
    func editClips(_ name: String, gesture: String? = nil, _ f: (inout Clip) -> Void) {
        let ids = Set(editable.map(\.id))
        editComp(name, gesture: gesture) { c in for i in c.clips.indices where ids.contains(c.clips[i].id) { f(&c.clips[i]) } }
    }

    /// Sets a switch of every selected clip, of locked ones too: nothing in them changes by it.
    func set(_ flag: WritableKeyPath<Clip, Bool>, _ on: Bool, _ name: String) {
        let ids = selection
        editComp(name) { c in for i in c.clips.indices where ids.contains(c.clips[i].id) { c.clips[i][keyPath: flag] = on } }
    }

    /// Changes how clips lie in time, each with those that are linked to it. First comes the one that shows, so that the others go by it.
    /// Works from how things were when the drag began, so nothing adds up along the way.
    private func retime(_ name: String, _ gesture: String, _ list: [Clip], _ f: (Clip, Set<ID>, Comp, inout Project) -> Void) {
        let id = compID, first = clip?.id, ids = list.map(\.id).filter { $0 == first } + list.map(\.id).filter { $0 != first }
        drag(name, gesture) { p in
            var left = Set(ids)
            for i in ids where left.contains(i) {
                guard let c = p.comp(id), let k = c.clip(i) else { continue }
                let family = Timeline.linked([i], in: c).intersection(left)
                f(k, family, c, &p)
                left.subtract(family)
            }
        }
    }

    /// Of linked clips those that end together go on doing that, and the others stay.
    func setLength(_ s: Double, gesture: String) {
        retime("Change Length", gesture, editable) { k, family, c, p in
            let same = family.filter { i in c.clip(i).map { abs($0.end - k.end) < c.frame * 0.51 } ?? false }
            Timeline.trim(same, atStart: false, to: k.start + max(c.frame, s), comp: c.id, in: &p)
        }
    }

    /// The length of a whole ready-made title: it is laid out for the time it has.
    func setTitleLength(_ s: Double, gesture: String) {
        retime("Change Length", gesture, editable) { k, _, c, p in TitleUse.find(k.id, in: c)?.setLength(max(c.frame, c.snapToFrame(s)), in: &p, comp: c.id) }
    }

    /// Moves the selected clips so that the first of them starts at a time.
    func setStart(_ s: Double, gesture: String) {
        let ids = Set(editable.filter { !($0.lane == 0 && comp.magnetic) }.map(\.id)), id = compID
        drag("Move", gesture) { p in
            guard let c = p.comp(id), let first = c.clips.filter({ ids.contains($0.id) }).map(\.start).min() else { return }
            Timeline.move(ids, by: max(0, s) - first, lanes: 0, comp: id, in: &p)
        }
    }

    func setSpeed(_ s: Double, during gesture: String) {
        let id = compID, ids = Set(editable.filter { $0.kind.hasSourceTime }.map(\.id))
        drag("Change Speed", gesture) { p in Timeline.setSpeed(ids, s, comp: id, in: &p) }
    }

    /// What the selected videos show between two of their frames, and those in nested clips.
    func setSlowMotion(_ way: SlowMotion) { editClips("Slow Motion") { if self.playsVideo($0) { $0.slowMotion = way } } }
    /// A video, or a nested clip with one in it.
    func playsVideo(_ k: Clip) -> Bool { project.map { k.playsVideo(in: $0) } ?? false }

    /// Plays the same part of the source in another length. A picture and its sound get the same speed, by the one that shows.
    func stretch(to length: Double, gesture: String) {
        retime("Change Speed", gesture, editable.filter { $0.kind.hasSourceTime }) { k, family, c, p in
            Timeline.setSpeed(family, k.duration * k.speed / max(c.frame, length), comp: c.id, in: &p)
        }
    }

    /// Plays the selected clips as they were recorded.
    func resetTime() {
        let id = compID, ids = Set(editable.map(\.id))
        edit("Reset Time") { p in
            p.edit(id) { c in for i in c.clips.indices where ids.contains(c.clips[i].id) { c.clips[i].props["timeRemap"] = nil; c.clips[i].reversed = false; c.clips[i].keepPitch = true; c.clips[i].slowMotion = .repeatFrames } }
            Timeline.setSpeed(ids.filter { p.comp(id)?.clip($0)?.kind.hasSourceTime ?? false }, 1, comp: id, in: &p)
        }
    }

    // MARK: Expressions

    /// Opens the expression of a setting in the inspector, to write or change it.
    func showExpression(_ r: PropRef) {
        guard isFree(r) else { return }
        if clip?.id != r.clip { select([r.clip]) }
        panels.showInspector = true
        panels.expression = r
    }

    /// Keyframes in place of an expression, which do the same and can be changed by hand.
    func bake(_ r: PropRef) {
        guard let k = comp.clip(r.clip), let s = k.spec(r), let p = project else { return }
        let sound = mixer, e = Evaluator(project: p, comp: comp, sound: { sound.loudness(p, comp: $0, at: $1) })
        guard let new = e.baked(k.prop(r), s, clip: k, key: k.key(r)) else { say("This expression has a mistake in it.", bad: true); return }
        change(r, "Turn into Keyframes") { $0 = new }
        if new.keys.isEmpty { say("Nothing moved, so there is just the value now.") } else { timeline.opened.insert(k.id) }
    }

    // MARK: Effects

    /// E: brings the effects of the clip into view in the inspector, one after the other.
    func showEffects() {
        guard let k = clip else { say("Select a clip first."); return }
        guard !k.effects.isEmpty else { say("There are no effects on \(k.name.isEmpty ? "this clip" : "“\(k.name)”")."); return }
        let i = k.effects.firstIndex { $0.id == effect }.map { ($0 + 1) % k.effects.count } ?? 0, next = k.effects[i].id
        if effect != next, panels.showInspector { effect = next; return }
        // The only one is chosen already, and may have been scrolled away: chosen anew it comes back. A panel that was closed has to be there first.
        let wait = panels.showInspector ? 0 : 0.3
        panels.showInspector = true
        effect = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in if self?.clip?.id == k.id { self?.effect = next } }
    }

    /// An effect of the clip that shows, and the effects of the same type on the other selected clips.
    func twins(_ e: ID) -> [(clip: ID, effect: ID)] {
        guard let k = clip, let mine = k.effect(e) else { return [] }
        return [(k.id, e)] + editable.filter { $0.id != k.id }.compactMap { o in o.twin(of: mine).map { (o.id, o.effects[$0].id) } }
    }

    /// What is compared with how it was before: what is selected, or everything.
    var compared: [Clip] { selection.isEmpty ? comp.clips : clips }

    /// The viewer shows it without effects, or without this one, until it is told `false`.
    func compare(_ on: Bool, effect e: ID? = nil) {
        viewer.bypass = on ? Set(e.map { twins($0).map(\.effect) } ?? compared.map(\.id)) : []
        player.refresh()
    }

    /// All settings of an effect at once; nil for what it comes with.
    func apply(preset p: EffectPreset?, to e: ID) { editEffects(e, p.map { "\($0.name) Preset" } ?? "Reset Effect") { $0.params = p?.values.mapValues { Prop($0) } ?? [:] } }

    func editEffects(_ e: ID, _ name: String, _ f: (inout Effect) -> Void) {
        let list = twins(e)
        editComp(name) { c in
            for t in list { if let i = c.index(t.clip), let j = c.clips[i].effects.firstIndex(where: { $0.id == t.effect }) { f(&c.clips[i].effects[j]) } }
        }
    }

    func removeEffects(_ e: ID) {
        let list = twins(e)
        editComp(list.count > 1 ? "Remove Effects" : "Remove Effect") { c in for t in list { if let i = c.index(t.clip) { c.clips[i].effects.removeAll { $0.id == t.effect } } } }
        if effect == e { effect = nil }
    }

    /// The copy comes after the original and is worked on from then on.
    func duplicate(effect e: ID, on clip: ID) {
        duplicateEffect(e, on: clip)
        guard let list = comp.clip(clip)?.effects, let i = list.firstIndex(where: { $0.id == e }), list.indices.contains(i + 1) else { return }
        effect = list[i + 1].id
    }

    /// Puts an effect at a place among the others of its clip.
    @discardableResult
    func addEffect(_ type: String, preset: String? = nil, at index: Int, on clip: ID) -> ID? {
        guard let def = EffectRegistry.shared[type] else { return nil }
        let values = def.presets.first { $0.id == preset || $0.name == preset }?.values ?? [:]
        var made: ID?
        edit("Add \(def.name)") { p in
            let e = Effect(id: p.newID("e"), type: def.id, params: values.mapValues { Prop($0) })
            made = e.id
            _ = p.edit(compID) { c in if let i = c.index(clip) { c.clips[i].effects.insert(e, at: min(max(0, index), c.clips[i].effects.count)) } }
        }
        effect = made
        return made
    }

    /// Adds an effect that works only inside a mask, if one is given. Both are one undo step.
    @discardableResult
    func addEffect(_ type: String, preset: EffectPreset?, inside m: ID?, to ids: [ID]?) -> ID? {
        guard let m, let id = ids?.first, let def = EffectRegistry.shared[type] else { return addEffect(type, preset: preset?.id, to: ids).first }
        var made: ID?
        edit("Add \(def.name)") { p in
            let e = Effect(id: p.newID("e"), type: def.id, params: preset?.values.mapValues { Prop($0) } ?? [:], mask: m)
            made = e.id
            _ = p.edit(compID) { c in if let i = c.index(id) { c.clips[i].effects.append(e) } }
        }
        effect = made
        return made
    }

    /// Copies effects, as a clip that has nothing else, so Paste Effects takes them.
    func copyEffect(_ e: ID) {
        guard let k = clip, let x = k.effect(e) else { return }
        var bare = Clip(id: k.id, kind: k.kind, name: k.name, duration: k.duration)
        bare.effects = [x]
        guard let d = try? JSONEncoder().encode(Clippings(clips: [bare], media: [], comps: [])) else { return }
        let b = AppModel.clipboard
        b.clearContents()
        b.setData(d, forType: AppModel.clipType)
        say("Copied. Select clips and choose Paste Effects.")
    }

    /// Limits an effect to a mask of its clip, or lets it work everywhere.
    func limit(_ e: ID, to m: ID?) {
        guard let k = clip else { return }
        editEffect(e, on: k.id, m == nil ? "Effect Everywhere" : "Limit to Mask") { $0.mask = m }
        if m != nil { mask = m }
    }

    /// Limits an effect to a mask made for it.
    func limit(_ e: ID, toNew s: Mask.Shape) {
        guard let k = clip else { return }
        var made: ID?
        edit("Limit to Mask") { p in
            let id = p.newID("k")
            made = id
            _ = p.edit(compID) { c in
                guard let i = c.index(k.id), let j = c.clips[i].effects.firstIndex(where: { $0.id == e }) else { return }
                c.clips[i].masks.append(Mask(id: id, name: "Mask \(c.clips[i].masks.count + 1)", shape: s))
                c.clips[i].effects[j].mask = id
            }
        }
        mask = made
    }

    /// Puts a look on clips of a composition, whichever one is open by now.
    func apply(look: Look, to ids: [ID], in comp: ID) {
        if comp == compID { apply(look: look, to: ids); return }
        edit("Look: \(look.name)") { p in
            let new = p.newID("e")
            _ = p.edit(comp) { c in
                for i in c.clips.indices where ids.contains(c.clips[i].id) {
                    if let j = c.clips[i].effects.firstIndex(where: { $0.type == ChimeraFX.effect }) { c.clips[i].effects[j].params["look"] = Prop(.text(look.json)) } else { c.clips[i].add([Effect(id: new, type: ChimeraFX.effect, params: ["look": Prop(.text(look.json))])]) }
                }
            }
        }
    }

    /// What ChimeraFX Studio made goes on its clip. The person may have gone on working somewhere else in the meantime.
    func take(look json: String, for k: Clip, in comp: ID, of project: ID?) throws {
        // (In another project the same id is another clip.)
        guard self.project?.id == project, self.project?.comp(comp)?.clip(k.id) != nil else {
            throw CommandError("“\(k.title)” isn’t in the open project any more. Save the look to My Looks to keep it.")
        }
        apply(look: Look(id: "clip", name: (try? JSON.parse(json))?["name"]?.text ?? k.title, category: "", origin: .mine, json: json), to: [k.id], in: comp)
    }

    // MARK: Masks

    func editMask(_ m: ID, _ name: String, _ f: (inout Mask) -> Void) {
        guard let k = clip else { return }
        editClip(k.id, name) { k in if let i = k.masks.firstIndex(where: { $0.id == m }) { f(&k.masks[i]) } }
    }

    // MARK: Composition

    func editMarker(_ m: ID, _ name: String, gesture: String? = nil, _ f: (inout Marker) -> Void) {
        editComp(name, gesture: gesture) { c in
            guard let i = c.markers.firstIndex(where: { $0.id == m }) else { return }
            f(&c.markers[i])
            c.markers.sort { $0.t < $1.t }
        }
    }
}

extension Clip {
    /// Where an effect is, or, on another clip, the first one of its type.
    func twin(of e: Effect) -> Int? { effects.firstIndex { $0.id == e.id } ?? effects.firstIndex { $0.type == e.type } }
}
