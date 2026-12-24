@testable import EditCore
@testable import EditEffects
@testable import EditRender
import Foundation
import Metal
import Testing

/// Effects that follow beats, sound or a person say so, and the app says when those are missing.
@Suite(.serialized) struct NeedsTests {
    init() { EffectLibrary.install() }

    private final class Ear: SoundSource, @unchecked Sendable {
        let loud: Double
        init(_ l: Double) { loud = l }
        func loudness(_ project: Project, comp: ID, at t: Double) -> Double { loud }
        func spectrum(_ project: Project, comp: ID, at t: Double) -> (bands: [Float], wave: [Float]) {
            ([Float](repeating: Float(loud), count: 64), (0..<64).map { Float(loud * sin(Double($0))) })
        }
    }

    /// With every preset, the picture changes with what the effect says it counts on. What else it uses it says, too, unless that is as little as by default.
    @Test func effectsUseWhatTheySayTheyNeed() throws {
        let all = EffectRegistry.shared.all.filter { d in d.kind != .audio && (d.shader.contains("fx.beat") || d.hears || d.assets.contains { if case .sound = $0 { return true } else { return false } }) }
        #expect(all.count >= 17)
        // (Each picture has an engine of its own, so they can be made at the same time.)
        let lock = NSLock()
        nonisolated(unsafe) var wrong: [String] = []
        DispatchQueue.concurrentPerform(iterations: all.count) { i in
            let d = all[i]
            for (name, over) in [("defaults", [:])] + d.presets.map({ ($0.name, $0.values) }) {
                func picture(beats: Bool, loud: Double) -> [UInt8] {
                    var p = Project(id: "t", name: "T", width: 128, height: 72, fps: 30), k = Clip(id: "k", kind: .solid, duration: 6)
                    k.effects = [Effect(id: "g", type: "meshGradient"), Effect(id: "e", type: d.id, params: over.mapValues { Prop($0) })]
                    p.edit("main") { c in
                        c.clips = [k]
                        if beats { c.markers = [0.4, 0.9, 1.4].map { Marker(id: "b\($0)", t: $0, kind: .beat) } }
                    }
                    return (try? RenderEngine(sound: Ear(loud)).render(p, at: 1.5)).map { Shot($0.texture).data } ?? []
                }
                func differ(_ a: [UInt8], _ b: [UInt8]) -> Bool { a.count != b.count || zip(a, b).reduce(0) { $0 + (abs(Int($1.0) - Int($1.1)) > 4 ? 1 : 0) } > 30 }
                let still = picture(beats: false, loud: 0), v = d.values(over), needs = d.needs(v).intersection([.beats, .sound])
                let used = Set([differ(still, picture(beats: true, loud: 0)) ? EffectNeed.beats : nil, differ(still, picture(beats: false, loud: 0.9)) ? .sound : nil].compactMap { $0 })
                let aside = d.param("beat").map { v["beat"] <= $0.def.number } ?? ["viewfinder", "mediaPlayer"].contains(d.id)
                if still.isEmpty || !needs.isSubset(of: used) || !(aside || needs == used) { lock.withLock { wrong.append("\(d.id) “\(name)” uses \(used.map(\.rawValue)), says \(needs.map(\.rawValue))") } }
            }
        }
        #expect(wrong.isEmpty, "\(wrong.joined(separator: "\n"))")
    }

    @Test func whatIsMissing() throws {
        var p = Project(id: "t", name: "T", width: 200, height: 100, fps: 30)
        p.media = [MediaItem(id: "m", name: "song", kind: .audio, path: "/song.m4a", duration: 9)]
        func missing(_ type: String, _ params: [String: Prop] = [:]) -> Set<EffectNeed> { p.missing(Effect(id: "e", type: type, params: params), in: p.mainComp) }
        #expect(missing("beatFlash") == [.beats] && missing("audioBars") == [.sound] && missing("glow") == [] && missing("ripple") == [])
        #expect(missing("ripple", ["when": Prop("beat")]) == [.beats])
        // A pulse that comes in later counts, too.
        #expect(missing("tunnel") == [] && missing("tunnel", ["beat": Prop(0, keys: [Keyframe(0, 0), Keyframe(2, 80)])]) == [.beats])
        // One that follows either is content with one.
        #expect(missing("oilSlick", ["beat": Prop(50)]) == [.beats, .sound])
        var song = Clip(id: "s", kind: .audio, lane: -1, duration: 9)
        song.media = "m"
        p.edit("main") { $0.clips = [song] }
        #expect(missing("audioBars") == [] && missing("oilSlick", ["beat": Prop(50)]) == [] && missing("beatFlash") == [.beats])
        p.edit("main") { $0.clips[0].muted = true; $0.markers = [Marker(id: "b", t: 1, kind: .beat)] }
        #expect(missing("audioBars") == [.sound] && missing("beatFlash") == [] && missing("oilSlick", ["beat": Prop(50)]) == [])
    }

    /// An effect that looks for someone says when there is nobody, also when its picture is one from before.
    @Test func nobodyIsThere() throws {
        final class Finder: SubjectSource, @unchecked Sendable {
            var found = false
            func subject(of frame: SourceFrame, device: MTLDevice) -> MTLTexture? { found ? RenderEngine().silence : nil }
        }
        let who = Finder(), engine = RenderEngine(media: TestReel(), subjects: who)
        var p = Project(id: "t", name: "T", width: 200, height: 100, fps: 30), k = Clip(id: "k", kind: .video, duration: 4)
        p.media = [MediaItem(id: "m", name: "m", kind: .video, path: "/m", duration: 9)]
        k.media = "m"
        k.effects = [Effect(id: "e", type: "backgroundBlur"), Effect(id: "f", type: "glow")]
        p.edit("main") { $0.clips = [k] }
        for _ in 0..<2 {
            let o = try engine.render(p, at: 1)
            #expect(o.problems.isEmpty && Set(o.notes.keys) == ["e"], "\(o.notes)")
        }
        who.found = true
        #expect(try engine.render(p, at: 2).notes.isEmpty)
        p.edit("main") { $0.clips[0].kind = .solid }
        #expect(try engine.render(p, at: 1).notes["e"]?.contains("neither") == true)
    }
}
