@testable import EditCore
@testable import EditEffects
@testable import EditRender
import Foundation
import Testing

/// Files with odd values in them, as a slip of the pen or an agent leaves them, the same ones every time: whatever can be read can be drawn
/// and played, too. `RV_FUZZ=50` tries many more, with all effects.
@Suite(.serialized) struct OddFileTests {
    init() { EffectLibrary.install() }

    private typealias Dice = RandomPictureTests.Dice
    private static let odd: [JSON] = [0, -1, 1e-9, 0.5, 7, 1e4, 1e9, 1e15, 1e30, -1e30, true, "", "x", "#FFFFFF", [], [1, 2], [[0, 0], [1, 1]], [:], .null]

    /// Pictures have the size of their files, whatever the project says.
    private final class Reel: MediaSource, @unchecked Sendable {
        let real = RandomPictureTests.Reel()
        func frame(_ item: MediaItem, project: ID, at time: Double, viewer: ID, longSide: Int) -> SourceFrame? {
            var m = item
            m.width = 96; m.height = 54
            return time.isFinite && abs(time) < 1e6 ? real.frame(m, project: project, at: time, viewer: viewer, longSide: longSide) : nil
        }
    }

    /// Every value in some JSON, as the way to it.
    private static func places(_ j: JSON, _ way: [String] = []) -> [[String]] {
        switch j {
        case .object(let o): return o.keys.sorted().flatMap { places(o[$0]!, way + [$0]) }
        case .array(let a) where !a.isEmpty: return a.indices.flatMap { places(a[$0], way + [String($0)]) }
        default: return [way]
        }
    }
    private static func put(_ x: JSON, _ j: JSON, at way: ArraySlice<String>) -> JSON {
        guard let k = way.first else { return x }
        switch j {
        case .object(var o): if let y = o[k] { o[k] = put(x, y, at: way.dropFirst()) }; return .object(o)
        case .array(var a): if let i = Int(k), a.indices.contains(i) { a[i] = put(x, a[i], at: way.dropFirst()) }; return .array(a)
        default: return j
        }
    }

    /// A setting with an odd value, or with odd keyframes.
    private static func setting(_ d: inout Dice) -> JSON {
        if d.chance(0.5) { return d.pick(odd) }
        let keys = (0..<(1 + d.upTo(3))).map { _ in JSON.object(["t": d.pick(odd), "v": d.pick(odd)]) }
        return ["value": d.pick(odd), "keys": .array(keys)]
    }

    @Test func whatCanBeReadCanBeDrawnAndPlayed() throws {
        let sound = try Studio.wav("odd.wav", [Studio.tone(330, 6), Studio.noise(6)])
        let reel = Reel(), rounds = RandomPictureTests.more, loud = ProcessInfo.processInfo.environment["RV_LOUD"] != nil, first = ProcessInfo.processInfo.environment["RV_FIRST"].flatMap(Int.init) ?? 0
        for seed in first..<max(12, first + rounds * 20) {
            var d = Dice(seed), whole = RandomPictureTests.project(&d, all: rounds > 0), log: [String] = []
            for i in whole.media.indices where whole.media[i].kind == .video { whole.media[i].path = sound.path; whole.media[i].duration = 6; whole.media[i].hasAudio = true }
            // Settings that are there seldom.
            for c in whole.comps.indices { for i in whole.comps[c].clips.indices {
                for s in whole.comps[c].clips[i].specs where d.chance(0.12) { whole.comps[c].clips[i].props[s.id] = Prop(s.def) }
                for e in whole.comps[c].clips[i].effects.indices { for s in EffectRegistry.shared[whole.comps[c].clips[i].effects[e].type]?.allParams ?? [] where d.chance(0.12) { whole.comps[c].clips[i].effects[e].params[s.id] = Prop(s.def) } }
            } }
            var j = JSON.from(whole)
            for _ in 0..<(3 + d.upTo(12)) {
                var way = d.pick(Self.places(j)), x = d.pick(Self.odd)
                if let i = way.lastIndex(where: { $0 == "props" || $0 == "params" }), i + 1 < way.count, d.chance(0.6) { way = Array(way[...(i + 1)]); x = Self.setting(&d) }
                log.append("\(way.joined(separator: " › ")): \(x.string())")
                j = Self.put(x, j, at: way[...])
            }
            guard var p = try? j.decode(Project.self) else { continue }
            // (Large frames only take long.)
            for i in p.comps.indices { p.comps[i].width = min(p.comps[i].width, 200); p.comps[i].height = min(p.comps[i].height, 200) }
            func step(_ what: String, _ f: () throws -> Void) {
                if loud { FileHandle.standardError.write(Data("seed \(seed) \(what)\n      \(log.joined(separator: "\n      "))\n".utf8)) }
                let from = Date()
                do { try f() } catch { if loud { FileHandle.standardError.write(Data("  \(error)\n".utf8)) } }
                let took = Date().timeIntervalSince(from)
                if took > 8 { Issue.record("seed \(seed): \(what) took \(took) s\nafter \(log.joined(separator: "\n      "))") }
            }
            let engine = RenderEngine(media: reel)
            for t in [0, 0.3] { step("drawn at \(t)") { _ = try engine.render(p, at: t, scale: 0.5) } }
            step("played") { _ = Mixer(store: Studio.store).mix(p, comp: p.main, from: 0, count: 4800) }
        }
    }
}
