import Foundation
import VFXCore

/// One setting of a clip, or of an effect, mask or transition on it. Everything in the app that shows, changes or animates a
/// value names it this way.
struct PropRef: Hashable, Sendable {
    enum Owner: Hashable, Sendable { case clip, effect(ID), mask(ID), transitionIn, transitionOut }
    var clip: ID
    var owner: Owner = .clip
    /// A `ParamSpec.id`.
    var id: String

    init(_ clip: ID, _ id: String, _ owner: Owner = .clip) { self.clip = clip; self.id = id; self.owner = owner }
}

/// A keyframe: its property and its time in the clip.
struct KeyRef: Hashable, Sendable {
    var prop: PropRef
    var t: Double
    init(_ prop: PropRef, _ t: Double) { self.prop = prop; self.t = t }
}

/// A transition at one end of a clip.
struct TransitionRef: Hashable, Sendable {
    var clip: ID
    var atStart: Bool
    init(_ clip: ID, atStart: Bool) { self.clip = clip; self.atStart = atStart }
}

/// One edge of a clip. When it `rolls`, the clip that touches it there gives way.
struct ClipEdge: Hashable, Sendable {
    var clip: ID
    var atStart: Bool
    var rolls: Bool
    init(_ clip: ID, atStart: Bool, rolls: Bool = false) { self.clip = clip; self.atStart = atStart; self.rolls = rolls }
}

extension Clip {
    func effect(_ id: ID) -> Effect? { effects.first { $0.id == id } }
    func mask(_ id: ID) -> Mask? { masks.first { $0.id == id } }

    func spec(_ r: PropRef) -> ParamSpec? {
        switch r.owner {
        case .clip: return spec(r.id)
        case .effect(let e): return effect(e).flatMap { EffectRegistry.shared[$0.type]?.param(r.id) }
        case .mask: return ClipProps.mask.first { $0.id == r.id }
        case .transitionIn: return transitionIn.flatMap { EffectRegistry.shared[$0.type]?.param(r.id) }
        case .transitionOut: return transitionOut.flatMap { EffectRegistry.shared[$0.type]?.param(r.id) }
        }
    }

    /// What is stored for a property: nil while it has its default.
    func stored(_ r: PropRef) -> Prop? {
        switch r.owner {
        case .clip: return props[r.id]
        case .effect(let e): return effect(e)?.params[r.id]
        case .mask(let m): return mask(m)?.props[r.id]
        case .transitionIn: return transitionIn?.params[r.id]
        case .transitionOut: return transitionOut?.params[r.id]
        }
    }

    func prop(_ r: PropRef) -> Prop { stored(r) ?? Prop(spec(r)?.def ?? .number(0)) }

    /// Stores a property; nil, or an unanimated default, takes it back to its default.
    mutating func store(_ r: PropRef, _ p: Prop?) {
        var p = p
        if let q = p, !q.isAnimated, !q.split, let d = spec(r)?.def, q.value == d { p = nil }
        switch r.owner {
        case .clip: props[r.id] = p
        case .effect(let e): if let i = effects.firstIndex(where: { $0.id == e }) { effects[i].params[r.id] = p }
        case .mask(let m): if let i = masks.firstIndex(where: { $0.id == m }) { masks[i].props[r.id] = p }
        case .transitionIn: transitionIn?.params[r.id] = p
        case .transitionOut: transitionOut?.params[r.id] = p
        }
    }

    /// What the evaluator calls a property: random expressions start from this name, and their errors are kept under it.
    func key(_ r: PropRef) -> String {
        switch r.owner {
        case .clip: return "\(id).\(r.id)"
        case .effect(let o), .mask(let o): return "\(id).\(o).\(r.id)"
        case .transitionIn: return "\(id).\(id).in.\(r.id)"
        case .transitionOut: return "\(id).\(id).out.\(r.id)"
        }
    }

    /// True for a position that moves along a path with one speed.
    func followsPath(_ r: PropRef) -> Bool { prop(r).followsPath(spec(r)) }

    /// The properties with keyframes or an expression, in the order the inspector shows them.
    var animated: [PropRef] {
        var out = specs.filter { props[$0.id]?.isAnimated ?? false }.map { PropRef(id, $0.id) }
        for e in effects {
            let ids = EffectRegistry.shared[e.type]?.allParams.map(\.id) ?? e.params.keys.sorted()
            out += ids.filter { e.params[$0]?.isAnimated ?? false }.map { PropRef(id, $0, .effect(e.id)) }
        }
        for m in masks { out += ClipProps.mask.filter { m.props[$0.id]?.isAnimated ?? false }.map { PropRef(id, $0.id, .mask(m.id)) } }
        return out
    }

    /// "Position", "Glow · Amount": the property's name with what it belongs to.
    func title(_ r: PropRef) -> String { (owner(r).map { "\($0) · " } ?? "") + (spec(r)?.name ?? r.id) }

    /// The effect, mask or transition a property belongs to. nil for the clip's own.
    func owner(_ r: PropRef) -> String? {
        switch r.owner {
        case .clip: return nil
        case .effect(let e): return effect(e).flatMap { EffectRegistry.shared[$0.type]?.name } ?? "Effect"
        case .mask(let m): return mask(m)?.name ?? "Mask"
        case .transitionIn: return "Transition In"
        case .transitionOut: return "Transition Out"
        }
    }

    /// All keyframe times of the clip, sorted, without repeats.
    var keyTimes: [Double] {
        let all = animated.flatMap { prop($0).keys.map(\.t) }.sorted()
        return all.reduce(into: []) { out, t in if out.last.map({ t - $0 > 1e-4 }) ?? true { out.append(t) } }
    }
}

/// Something from the library that can be put on the timeline: dragged, double-clicked, or picked in a menu.
enum LibraryItem: Codable, Hashable, Sendable {
    case media(ID)
    case effect(String, preset: String?)
    case generator(String, preset: String?)
    case transition(String, preset: String?)
    case title(String)
    case motion(String)
    case stack(String)
    case look(String)
    /// text, rectangle, ellipse…, solid, adjustment, null
    case element(String)

    /// The type name it travels under on the pasteboard.
    static let pasteboard = "engineering.chimera.vfx.item"
}
