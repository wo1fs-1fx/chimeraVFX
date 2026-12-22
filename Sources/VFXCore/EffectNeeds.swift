import Foundation

/// What some effects get from around them. Without it they stand still or change nothing, which looks like a mistake.
public enum EffectNeed: String, Sendable, CaseIterable {
    /// Beat markers on the timeline.
    case beats
    /// Anything that can be heard.
    case sound
    /// A person or a thing that stands out in the picture.
    case subject
    /// Somebody's face.
    case face

    /// For effects with a setting for how much they follow beats and sound: once it is turned up, people wait for something to happen.
    public static func whenBeat(over amount: Double = 0) -> @Sendable (ParamValues) -> Set<EffectNeed> { { $0["beat"] > amount ? [.beats, .sound] : [] } }

    /// In a sentence, when it isn't there.
    public static func tell(_ missing: Set<EffectNeed>) -> String {
        if missing.contains(.beats) { return missing.contains(.sound) ? "It moves with beats and sound, and neither is on the timeline yet." : "It waits for beats, and none are marked on the timeline yet." }
        return missing.contains(.sound) ? "It moves with the sound, and nothing can be heard on the timeline yet." : (missing.contains(.face) ? "It looks for faces." : "It looks for a person or a thing that stands out.")
    }
}

extension EffectAsset {
    /// It is the subject, and wanted with these settings.
    public func isSubject(_ v: ParamValues) -> Bool {
        switch self {
        case .subject: return true
        case .when(let wanted, let a): return wanted(v) && a.isSubject(v)
        default: return false
        }
    }
    /// The same for the sound.
    func isSound(_ v: ParamValues) -> Bool {
        switch self {
        case .sound: return true
        case .when(let wanted, let a): return wanted(v) && a.isSound(v)
        default: return false
        }
    }
}

extension EffectDef {
    /// What it counts on with these settings: beats and sound at once mean that either will do.
    public func needs(_ v: ParamValues) -> Set<EffectNeed> {
        var out = follows?(v) ?? []
        if assets.contains(where: { $0.isSound(v) }) { out.insert(.sound) }
        if assets.contains(where: { $0.isSubject(v) }) { out.insert(.subject) }
        if assets.contains(where: { if case .faces = $0 { return true } else { return false } }) { out.insert(.face) }
        return out
    }

    /// What a shader reads, for effects nobody has looked through.
    public static func reads(_ shader: String) -> Set<EffectNeed> {
        Set([shader.contains("fx.beat") ? .beats : nil, shader.contains("fx.loud") ? .sound : nil].compactMap { $0 })
    }
}

extension Project {
    /// True when a clip in it could be heard.
    public func isHeard(_ c: Comp, depth: Int = 0) -> Bool {
        depth < 12 && c.clips.contains { isHeard($0, in: c, depth: depth) }
    }

    /// The compositions that play another one.
    private func around(_ comp: ID) -> [Comp] { comps.filter { $0.clips.contains { $0.comp == comp } } }

    /// True when there is a sound that what is in it can move with: its own, or where it is silent, what sounds where it plays.
    public func hears(_ c: Comp, depth: Int = 0) -> Bool {
        isHeard(c) || depth < 12 && around(c.id).contains { hears($0, depth: depth + 1) }
    }

    /// The files that beats may be in, the likeliest first: music before voices and the sound of videos, long ones before short ones. When no music
    /// is in the composition itself, that where it plays counts.
    public func music(for c: Comp) -> [MediaItem] {
        func files(_ c: Comp, _ depth: Int) -> Set<ID> {
            let own = heardFiles(c.clips, in: c)
            return depth > 12 || own.contains { item($0)?.isMusic ?? false } ? own : around(c.id).reduce(into: own) { $0.formUnion(files($1, depth + 1)) }
        }
        return inOrder(files(c, 0))
    }
    public func music(in clips: [Clip], of c: Comp) -> [MediaItem] { inOrder(heardFiles(clips, in: c)) }
    private func inOrder(_ files: Set<ID>) -> [MediaItem] {
        files.compactMap { item($0) }.sorted { ($0.isMusic ? 0 : 1, -$0.duration, $0.id) < ($1.isMusic ? 0 : 1, -$1.duration, $1.id) }
    }

    /// The files that can be heard in clips, also in nested ones.
    public func heardFiles(_ clips: [Clip], in c: Comp, depth: Int = 0) -> Set<ID> {
        clips.filter { isHeard($0, in: c) }.reduce(into: []) { all, k in
            if let m = k.media { all.insert(m) } else if depth < 12, let inside = comp(k.comp) { all.formUnion(heardFiles(inside.clips, in: inside, depth: depth + 1)) }
        }
    }

    /// True when a clip has a sound and nobody turned it off.
    public func isHeard(_ k: Clip, in c: Comp, depth: Int = 0) -> Bool {
        guard k.enabled, !k.muted, k.kind.hasAudio, !c.lane(k.lane).muted else { return false }
        if k.kind == .comp { return comp(k.comp).map { isHeard($0, depth: depth + 1) } ?? false }
        return item(k.media).map { $0.kind == .audio || $0.hasAudio } ?? false
    }

    /// The beats or the sound an effect waits for where nothing of the kind is on the timeline. With keyframes, their largest numbers count.
    public func missing(_ fx: Effect, in c: Comp) -> Set<EffectNeed> {
        guard fx.enabled, let d = EffectRegistry.shared[fx.type] else { return [] }
        let v = d.values(fx.params.mapValues { p in p.keys.map(\.v).max { abs($0.number) < abs($1.number) } ?? p.value }), needs = d.needs(v)
        return missing(needs, in: c)
    }

    /// The beats or the sound that something waits for. Either will do.
    public func missing(_ needs: Set<EffectNeed>, in c: Comp) -> Set<EffectNeed> {
        let wanted = needs.intersection([.beats, .sound])
        return wanted.contains { $0 == .beats ? c.markers.contains { $0.kind == .beat } : hears(c) } ? [] : wanted
    }
}
