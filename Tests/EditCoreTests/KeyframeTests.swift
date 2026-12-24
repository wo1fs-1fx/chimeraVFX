@testable import EditCore
import Foundation
import Testing

private func near(_ a: Double, _ b: Double, _ e: Double = 1e-3) -> Bool { abs(a - b) <= e }

@Suite struct KeyframeTests {
    func ramp(_ ease: String? = nil) -> Prop {
        var p = Prop(0, keys: [Keyframe(0, 0), Keyframe(2, 100)])
        if let ease { p.setCurve(0, Easing.named(ease)!, path: false) }
        return p
    }

    @Test func linear() {
        let p = ramp()
        #expect(near(p.keyed(at: 0.5, path: false).number, 25))
        #expect(near(p.speed(at: 1.2, path: false)[0], 50))
        #expect(p.keyed(at: -1, path: false).number == 0)
        #expect(p.keyed(at: 9, path: false).number == 100)
    }

    /// Easy ease is speed 0 and influence 33.33 % on both sides, which is 3x² − 2x³.
    @Test func easyEase() {
        let p = ramp("easyEase")
        #expect(p.keys[0].outEase[0].speed == 0)
        #expect(near(p.keys[0].outEase[0].influence, 33.333, 0.01))
        for x in [0.1, 0.25, 0.5, 0.8] { #expect(near(p.keyed(at: x * 2, path: false).number, 100 * (3 * x * x - 2 * x * x * x), 0.02)) }
        #expect(near(p.speed(at: 1, path: false)[0], 75, 0.05))
        #expect(near(p.speed(at: 0, path: false)[0], 0))
        var q = ramp()
        q.easyEase(0); q.easyEase(1)
        #expect(q.keys[0].isEasyEase)
        #expect(near(q.keyed(at: 0.5, path: false).number, p.keyed(at: 0.5, path: false).number, 0.02))
    }

    /// A CSS curve stored as speed and influence still draws the same curve.
    @Test func cssCurves() {
        for name in ["easeIn", "easeOut", "smooth", "snappy", "whip", "overshoot", "anticipate", "glide"] {
            let c = Easing.named(name)!
            let p = ramp(name)
            for x in stride(from: 0.05, to: 1, by: 0.05) { #expect(near(p.keyed(at: x * 2, path: false).number, c(x) * 100, 0.6), "\(name) at \(x)") }
        }
    }

    @Test func functions() {
        for e in Easing.all { #expect(near(e(0), 0)); #expect(near(e(1), 1)) }
        let p = ramp("bounce")
        #expect(p.keys[0].curve == "bounce")
        #expect(near(p.keyed(at: 2, path: false).number, 100))
        #expect(Easing.named("ease-in-out")?.id == "easyEase")
        #expect(Easing.named("easeOutBack")?.id == "overshoot")
        #expect(Easing.named("cubic-bezier(0.2, 0.9, 0.1, 1)") != nil)
        #expect(Easing.named("zigzag") == nil)
    }

    @Test func hold() {
        let p = ramp("hold")
        #expect(p.keyed(at: 1.999, path: false).number == 0)
        #expect(p.keyed(at: 2, path: false).number == 100)
    }

    /// Changing a value or a time keeps the look of the curve.
    @Test func shapeSurvivesEdits() {
        var p = ramp("overshoot")
        let before = (1..<20).map { p.keyed(at: Double($0) / 10, path: false).number / 100 }
        p.setValue(1, 500, path: false)
        let after = (1..<20).map { p.keyed(at: Double($0) / 10, path: false).number / 500 }
        for (a, b) in zip(before, after) { #expect(near(a, b)) }
        p.moveKey(1, to: 4, path: false)
        let later = (1..<20).map { p.keyed(at: Double($0) / 5, path: false).number / 500 }
        for (a, b) in zip(before, later) { #expect(near(a, b)) }
    }

    @Test func motionPath() {
        let spec = ClipProps.position
        var p = Prop(.point(.zero), keys: [Keyframe(0, .point(Vec2(0, 0)), pathOut: Vec2(0, -100)), Keyframe(1, .point(Vec2(200, 0)), pathIn: Vec2(0, -100))])
        #expect(p.followsPath(spec))
        // Constant speed along the curve: equal times cover equal distances.
        let pts = (0...20).map { p.keyed(at: Double($0) / 20, path: true).point }
        let steps = zip(pts, pts.dropFirst()).map { ($1 - $0).length }
        #expect((steps.max()! - steps.min()!) / steps.max()! < 0.03)
        #expect(pts[10].y < -60)
        p.easyEase(0); p.easyEase(1)
        #expect(near(p.keyed(at: 0.5, path: true).point.x, 100, 0.5))
        #expect(p.speed(at: 0, path: true)[0] < 1)
        p.split = true
        #expect(!p.followsPath(spec))
    }

    @Test func autoPassesSmoothly() {
        var p = Prop(0, keys: [Keyframe(0, 0), Keyframe(1, 50), Keyframe(2, 100), Keyframe(3, 40)])
        for i in p.keys.indices { p.setSide(i, into: .auto, out: .auto) }
        #expect(near(p.speed(at: 1 - 1e-6, path: false)[0], p.speed(at: 1 + 1e-6, path: false)[0], 0.1))
        // No overshoot at the peak.
        let top = stride(from: 0.0, through: 3, by: 0.01).map { p.keyed(at: $0, path: false).number }.max()!
        #expect(top <= 100.0001)
    }

    @Test func reversing() {
        var p = ramp("snappy")
        let q = p
        p.reverseKeys(path: false)
        for x in stride(from: 0.0, through: 2, by: 0.1) { #expect(near(p.keyed(at: x, path: false).number, q.keyed(at: 2 - x, path: false).number, 0.01)) }
    }

    @Test func files() throws {
        #expect(JSON.from(Prop(80)).string() == "80")
        #expect(JSON.from(Prop("#B48EF7")).string() == "\"#B48EF7\"")
        let p = ramp("overshoot")
        let back = try JSON.from(p).decode(Prop.self)
        #expect(near(back.keyed(at: 0.7, path: false).number, p.keyed(at: 0.7, path: false).number, 1e-3))
        let outline = Prop(.outline(Outline([PathPoint(Vec2(0, 0)), PathPoint(Vec2(10, 0), into: Vec2(1, 1), out: Vec2(2, 2))])))
        #expect(try JSON.from(outline).decode(Prop.self) == outline)
        #expect(RGBA("rebecca") == nil)
        #expect(RGBA("#b48ef7")?.hex == "#B48EF7")
        #expect(RGBA("rgba(255, 0, 0, 0.5)")?.hex == "#FF000080")
    }

    @Test func expressions() {
        let project = Project(id: "p", name: "P")
        var clip = Clip(id: "c1", kind: .text, start: 1, duration: 4)
        let e = Evaluator(project: project, comp: project.mainComp)
        clip.props["opacity"] = Prop(50, expression: "value + time * 10")
        #expect(near(e.value(clip, "opacity", at: 2).number, 70))
        clip.props["rotation"] = Prop(0, keys: [Keyframe(0, 0), Keyframe(1, 90)], expression: "loopOut('cycle')")
        #expect(near(e.value(clip, "rotation", at: 2.5).number, 45, 0.01))
        clip.props["rotation"]?.expression = "loopOut('pingpong')"
        #expect(near(e.value(clip, "rotation", at: 1.25).number, 67.5, 0.01))
        clip.props["position"] = Prop(.point(Vec2(10, 20)), expression: "wiggle(3, 40)")
        let a = e.value(clip, "position", at: 0.4).point, b = e.value(clip, "position", at: 0.4).point, c = e.value(clip, "position", at: 0.7).point
        #expect(a == b && a != c)
        #expect(abs(a.x - 10) <= 40 && abs(a.y - 20) <= 40)
        clip.props["scale"] = Prop(.point(Vec2(100, 100)), expression: "nope(")
        #expect(e.value(clip, "scale", at: 0).point == Vec2(100, 100))
        #expect(e.errors["c1.scale"] != nil)
    }

    @Test func coercing() {
        #expect(ClipProps.opacity.coerce("80%") == .number(80))
        #expect(ClipProps.opacity.coerce(400) == .number(100))
        #expect(ClipProps.scale.coerce(150) == .point(Vec2(150, 150)))
        #expect(ClipProps.position.coerce("120, -40") == .point(Vec2(120, -40)))
        // Percent of which frame? Nobody knows here. An effect's spot is in percent anyway.
        #expect(ClipProps.position.coerce("50%, 25%") == nil && ParamSpec.spot("c", "Center").coerce("50%, 25%") == .point(Vec2(50, 25)))
        let mode = ParamSpec.choice("m", "Mode", "soft", [("soft", "Soft Light"), ("hard", "Hard Light")])
        #expect(mode.coerce("hard light") == .text("hard"))
        #expect(mode.coerce("purple") == nil)
        #expect(ParamSpec.spot("c", "Center").coerce("top left") == .point(Vec2(0, 0)))
        #expect(ClipProps.spec("color", .text)?.coerce("hot pink") == .color(RGBA(hex: 0xFF1493)))
    }

    @Test func times() {
        let r = FrameRate(29.97)
        #expect(r.num == 30000 && r.den == 1001)
        #expect(TimeText.read("1:23.5", rate: r, length: 10) == 83.5)
        #expect(near(TimeText.read("00:00:02:15", rate: FrameRate(30), length: 10)!, 2.5))
        #expect(TimeText.read("50%", rate: r, length: 10) == 5)
        #expect(near(TimeText.read("15f", rate: FrameRate(30), length: 10)!, 0.5))
        #expect(TimeText.read("end", rate: r, length: 10) == 10)
        #expect(TimeText.read("soon", rate: r, length: 10) == nil)
        #expect(TimeText.clock(83.456) == "1:23.46")
    }
}
