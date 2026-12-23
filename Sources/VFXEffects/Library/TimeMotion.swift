import Foundation
import VFXCore

/// Effects made from movement: speed that comes and goes in rhythm, and pictures of nothing but what moves.
extension TimeEffects {
    /// How far along its ramp the video is, when `u` (0 to 1) of the ramp's time has passed. Slow parts and fast parts make up for each other, so every ramp ends where the video would be anyway.
    static func ramped(_ order: String, _ much: Double, _ u: Double) -> Double {
        let bent: Double
        switch order {
        case "snapFirst": bent = 1 - pow(1 - u, 5)
        case "middle": bent = 0.5 + 16 * pow(u - 0.5, 5)
        default: bent = pow(u, 5)
        }
        return u + much * (bent - u)
    }

    /// Where the video is at `time`, seconds from there.
    static func warp(_ p: ParamValues, _ time: Double) -> Double {
        let length = max(0.05, p["length"]), x = (time - p["start"]) / length, n = x.rounded(.down)
        return (ramped(p.text("order"), min(p["amount"] / 100, 0.98), x - n) - (x - n)) * length
    }

    static let velocity = EffectDef(
        "velocity", "Velocity", .time,
        about: "The video drags in slow motion and then snaps ahead, again and again in rhythm, like the velocity edits of dance, sports and fan videos; the sound plays on as it is. With the clip's Slow Motion set to Optical Flow the slow parts are smooth.",
        tags: ["speed up", "speed change", "speed ramp", "ramp", "slow motion", "slow-mo", "fast forward", "time warp", "rhythm", "beat", "dance", "edit", "fan edit", "bullet time", "snap", "motion", "slowmo", "slow", "speed", "fast", "ramping", "montage", "hype"],
        params: [
            .number("length", "Ramp Length", 1, 0.1...20, .seconds, "Time from one snap to the next; at 120 beats a minute 1 second is two beats", slider: 0.25...4),
            .percent("amount", "Slow Down", 85, 0...98, "How slow the slow part gets; at 98 it almost stands still"),
            .choice("order", "Order", "slowFirst", [("slowFirst", "Slow, Then Snap"), ("snapFirst", "Snap, Then Slow"), ("middle", "Slow in the Middle")], "Where in each ramp the slow part is"),
            .number("start", "Move Ramps", 0, -10...10, .seconds, "Shifts all ramps in time, so that the snap lands on the beat", slider: -1...1),
            .percent("blur", "Motion Blur", 60, 0...200, "Smears fast parts, as a camera does", slider: 0...100),
            .percent("punch", "Zoom With Speed", 8, 0...60, "The picture comes closer while it races", slider: 0...30),
        ],
        presets: [
            EffectPreset("Dance Edit", ["length": 0.5, "amount": 75, "punch": 12]),
            EffectPreset("Slow and Snap", ["length": 2, "amount": 94, "punch": 14, "blur": 100]),
            EffectPreset("Bullet Time", ["length": 3, "amount": 97, "order": "middle", "punch": 0, "blur": 80]),
            EffectPreset("Hit and Hang", ["length": 1, "amount": 90, "order": "snapFirst", "punch": 18]),
        ],
        // While it races, 8 moments that lie around this one make the blur. While it is slow they are nearly the same, and in steps of a sixteenth of a frame hardly more than one is drawn.
        memory: .frames { p, fps, time in
            let open = 0.5 * p["blur"] / 100 / fps, grid = 16 * fps
            return (0..<8).map { i in
                let t = time + open * (Double(i) / 7 * 2 - 1), ago = warp(p, t) + t - time
                return (ago * grid).rounded() / grid
            }
        }, slows: true,
        margin: { p in 4 + 6 * p["punch"] }, poster: 0.95,
        shader: """
        float4 effect(FX fx, P p) {
          // The speed at this moment, from 0 (as slow as it gets) to 1 (as fast as it gets): the slope of `ramped`.
          float u = fract((fx.time - p.start) / max(p.length, 0.05)), k = p.order == 1 ? 1.0 - u : (p.order == 2 ? abs(2.0 * u - 1.0) : u), fast = k * k * k * k;
          float2 at = fx.uncentered(fx.centered() / (1.0 + p.punch * fast), float2(0.5)); float4 s = 0.0;
          if (p.blur <= 0.0) return fx.echo(0, at);
          for (int i = 0; i < 8; i++) { float4 c = fx.echo(i, at); s += float4(c.rgb * c.rgb, c.a); } // squares are close to light
          return float4(sqrt(s.rgb / 8.0), s.a / 8.0);
        }
        """)

    static let motionOnly = EffectDef(
        "motionExtraction", "Motion Extraction", .time,
        about: "Shows only what moves: everything that stands still turns gray, black or pale, so breathing, clouds and hidden movements become visible.",
        tags: ["movement", "only what moves", "difference", "detector", "invisible", "analysis", "x-ray", "surveillance", "ghost", "vibration", "movement detector", "subtract", "hidden"],
        params: [
            .choice("look", "Look", "gray", [("gray", "On Gray"), ("black", "Glowing in the Dark"), ("over", "In the Picture")], "What becomes of all that stands still"),
            .percent("strength", "Strength", 150, 0...2000, "Makes small movements visible", slider: 50...600),
            .number("delay", "Delay", 0.1, 0.02...10, .seconds, "Compares with the picture this long ago: short for quick movements, long for clouds, shadows and plants", slider: 0.03...2),
            .percent("least", "Ignore Small", 6, 0...60, "Hides noise and faint changes", slider: 0...30),
            .toggle("tinted", "One Color", false, "Paints everything that moves in one color"),
            .color("tint", "Color", "#FF3B1F", "The color of what moves").when("tinted", "true"),
        ],
        presets: [
            EffectPreset("Night Sensor", ["look": "black", "strength": 300, "tinted": true, "tint": "#59FF7A"]),
            EffectPreset("Neon Bodies", ["look": "black", "strength": 200, "delay": 0.25]),
            EffectPreset("Motion Detector", ["look": "over", "strength": 400, "tinted": true]),
            EffectPreset("Slow Changes", ["delay": 1.5, "strength": 300]),
        ],
        passes: [.run("change", scale: 0.5), .blur(scale: 0.5) { _ in 5 }, .run("effect")],
        memory: .frames { p, _, _ in [-p["delay"]] },
        shader: """
        static float most(float4 d) { d = abs(d); return max(max3(d.r, d.g, d.b), d.a); }
        // How much has changed here. Smoothed, it tells real movement from the noise of single pixels.
        float4 change(FX fx, P p) { return float4(most(fx.src() - fx.echo(0, fx.uv)), 0.0, 0.0, 1.0); }
        float4 effect(FX fx, P p) {
          float4 now = fx.src(), then = fx.echo(0, fx.uv), d = now - then; float n = fx.pass(1, fx.uv).x, real_ = smoothstep(0.5 * p.least, 1.5 * p.least + 0.004, n);
          d *= p.strength * real_; float much = 1.0 - exp(-1.6 * most(d)), a = max(now.a, then.a);
          if (p.look == 0) { float3 v = 0.5 + 0.5 * tanh(d.rgb * 1.2); if (p.tinted) v = mix(float3(0.5), dot(d.rgb, float3(1.0)) > 0.0 ? p.tint.rgb : 1.0 - p.tint.rgb, much); return premul(v, a); }
          if (p.look == 1) { float3 v = p.tinted ? p.tint.rgb * much + 0.6 * much * much * much : 1.0 - exp(-1.8 * abs(d.rgb)); return premul(v, a); }
          float3 v = plain(now), pale = mix(float3(luma(v)), v, 0.12) * 0.55 + 0.06; return premul(mix(pale, p.tinted ? mix(v, p.tint.rgb, 0.75) : v, much), now.a);
        }
        """)
}
