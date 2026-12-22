import AppKit
import VFXCore

/// How a move feels: a curve with two handles, or one that has none.
enum EaseShape: Equatable {
    case hold
    case handles(CubicEase)
    /// Bounce, spring, steps…: by its id.
    case function(String)

    init(_ p: Prop, _ i: Int, path: Bool) {
        if p.keys[i].out == .hold { self = .hold } else if let c = p.keys[i].curve.flatMap({ Easing.named($0) }), case .function = c.shape { self = .function(c.id) } else { self = p.handles(of: i, path: path).map(EaseShape.handles) ?? .hold }
    }

    init(_ c: EaseCurve) {
        switch c.shape {
        case .hold: self = .hold
        case .linear: self = .handles(CubicEase(1.0 / 6, 1.0 / 6, 5.0 / 6, 5.0 / 6))
        case .bezier(let b): self = .handles(b)
        case .function: self = .function(c.id)
        }
    }

    var curve: EaseCurve {
        switch self {
        case .hold: return Easing.named("hold") ?? Easing.all[1]
        case .handles(let c): return named ?? EaseCurve(id: "custom", name: "Custom", about: "", shape: .bezier(c))
        case .function(let id): return Easing.named(id) ?? Easing.all[0]
        }
    }

    /// The ready-made ease it is, if it is one.
    var named: EaseCurve? {
        switch self {
        case .hold: return Easing.named("hold")
        case .function(let id): return Easing.named(id)
        case .handles(let c):
            // On the diagonal the handles say nothing: the speed stays the same.
            if abs(c.x1 - c.y1) < 0.004, abs(c.x2 - c.y2) < 0.004 { return Easing.named("linear") }
            return Easing.all.first { e in if case .bezier(let b) = e.shape { return b.isNear(c) }; return false }
        }
    }

    /// "cubic-bezier(0.34, 1.56, 0.64, 1)" or the name: what is copied, and what other programs and agents read.
    var text: String {
        if case .handles(let c) = self, named == nil || named?.id != "linear" { return "cubic-bezier(\(Calc.text(c.x1, digits: 3)), \(Calc.text(c.y1, digits: 3)), \(Calc.text(c.x2, digits: 3)), \(Calc.text(c.y2, digits: 3)))" }
        return curve.id
    }

    func isNear(_ o: EaseShape) -> Bool {
        if case .handles(let a) = self, case .handles(let b) = o { return a.isNear(b) }
        return self == o
    }
}

extension CubicEase {
    func isNear(_ o: CubicEase) -> Bool { abs(x1 - o.x1) < 0.012 && abs(y1 - o.y1) < 0.012 && abs(x2 - o.x2) < 0.012 && abs(y2 - o.y2) < 0.012 }
}

/// The ready-made eases as people look for them.
struct EaseGroup: Identifiable {
    let name: String
    let list: [EaseCurve]
    var id: String { name }

    static let all: [EaseGroup] = {
        let plan: [(String, [String])] = [
            ("Smooth", ["easyEase", "easeIn", "easeOut", "smooth", "glide", "linear"]), ("Punchy", ["snappy", "whip", "rush", "overshoot", "anticipate", "backInOut"]),
            ("Physical", ["spring", "bounce", "elastic", "wobble"]), ("Steps and Hold", ["steps", "stutter", "hold"]),
        ]
        var groups = plan.map { g in EaseGroup(name: g.0, list: g.1.compactMap { id in Easing.all.first { $0.id == id } }) }
        let known = Set(plan.flatMap(\.1)), rest = Easing.all.filter { !known.contains($0.id) }
        if !rest.isEmpty { groups.append(EaseGroup(name: "More", list: rest)) }
        return groups
    }()
}

/// An ease someone saved.
struct SavedEase: Identifiable, Equatable {
    var name: String
    let code: String
    let id: Int

    var curve: EaseCurve? { Easing.named(code).map { EaseCurve(id: code, name: name, about: "", shape: $0.shape) } }

    @MainActor static func load() -> [SavedEase] {
        Saved.list("eases").enumerated().compactMap { n, s in
            let p = s.components(separatedBy: "\t")
            return p.count == 2 && Easing.named(p[1]) != nil ? SavedEase(name: p[0], code: p[1], id: n) : nil
        }
    }
    @MainActor static func store(_ list: [SavedEase]) { Saved.set("eases", list.map { $0.name + "\t" + $0.code }) }
}
