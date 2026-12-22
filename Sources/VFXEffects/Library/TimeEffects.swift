import VFXCore

/// Effects that look back in time. These two build on their own last picture; TimeEchoes.swift has those that show earlier moments, TimeHolds.swift those that hold and repeat them.
enum TimeEffects {
    static let all: [EffectDef] = [trails, echo, longExposure, velocity, slitScan, ghostFrames, motionOnly, stopMotion, stutter, strobeFrames, deflicker]

    static let trails = EffectDef(
        "trails", "Trails", .time,
        about: "Moving things pull a fading trail behind them, like comet tails on lights or smoke behind a dancer; the trail can drift away, grow, blur and change color.",
        tags: ["echo", "ghost", "motion", "afterimage", "light trails", "comet", "smear", "smoke", "persistence", "light painting", "lights", "tracers", "long", "dance", "painting"],
        params: [
            .number("length", "Length", 1, 0.05...3, .seconds, "How long the trail takes to fade", slider: 0.1...2),
            .choice("blend", "What Leaves Trails", "normal", [("normal", "Everything"), ("lighten", "Bright Things"), ("darken", "Dark Things")], "Bright Things is for lights at night, Dark Things for someone in front of a bright wall"),
            .px("soft", "Softness", 16, 0...200, "How blurred the trail is at its end", slider: 0...80),
            .px("drift", "Drift", 0, 0...3000, "How far the trail floats away in a second", slider: 0...500),
            .angle("angle", "Drift Direction", -90, "-90 is up, 0 is to the right").when("drift", over: 0),
            .percent("grow", "Grow", 0, -90...300, "How much larger the trail gets in a second"),
            .angle("hue", "Color Turn", 0, "Turns the trail's colors as it fades; 360 goes through the whole rainbow"),
            .color("tint", "Fades To", "#FFFFFF", "The color the trail takes on; white and gray keep its own"),
        ],
        presets: [
            EffectPreset("Comet Tails", ["blend": "lighten", "length": 1.6, "soft": 24, "tint": "#FF6A1F"]),
            EffectPreset("Smoke", ["length": 1.5, "soft": 70, "drift": 220, "grow": 15]),
            EffectPreset("Rainbow Ribbon", ["blend": "lighten", "length": 1.6, "soft": 6, "hue": 300]),
            EffectPreset("Shadow Dance", ["blend": "darken", "length": 1.3, "soft": 20]),
            EffectPreset("Spirit", ["length": 1.2, "soft": 40, "drift": 90, "tint": "#5FB4FF"]),
        ],
        passes: [.blur(scale: 0.125) { _ in 45 }, .blur(scale: 0.0625) { _ in 150 }, .run("votes", scale: 0.5), .blur(scale: 0.5) { _ in 5 }, .run("effect")],
        memory: .feedback(warmup: { Int(4 + $0["length"] * 48) }),
        margin: { p in min(600, 10 + (p["drift"] + 4 * max(0, p["grow"])) * p["length"] * 0.6 + 2 * p["soft"]) },
        shader: moments + """
        // How unlike its surroundings, near and far, a color is: things stand out, backgrounds don't.
        static float odd(FX fx, float4 c) { return min(most(c - fx.pass(0, fx.uv)), most(c - fx.pass(1, fx.uv))); }
        // Where the picture just changed, did a thing leave (then what was here stood out), or did one arrive that covers the trail? Neighbors vote together, so edges stay smooth.
        float4 votes(FX fx, P p) {
          float4 is = fx.src(), was = fx.before(fx.uv), d = was - is; float w = most(d), light = d.a > 0.02 ? w : dot(d.rgb, float3(0.40, 0.45, 0.15));
          float left = odd(fx, was) - 0.7 * odd(fx, is); if (p.blend == 1) left = min(left, 3.0 * light - 0.1 * w); if (p.blend == 2) left = min(left, d.a > 0.02 ? w : -3.0 * light - 0.1 * w);
          if (d.a < -0.02) left = -w; // where there was nothing, something arrived
          return float4(left * w, w * w, 0.0, 1.0);
        }
        // The trail: what the last result shows on top of the picture it was made from.
        static float4 trail(FX fx, P p, float2 at) {
          float4 l = fx.last(at), was = fx.before(at), is = fx.src(at); float changed = smoothstep(0.01, 0.06, most(is - was));
          if (changed <= 0.0) return l - was;
          float2 v = fx.pass(3, at).xy; return mix(l - was, (l - is) * smoothstep(-0.15, 0.35, v.x / max(v.y, 1e-5)) * (p.blend == 0 ? 0.85 : 1.0), changed);
        }
        // Moves a trail's color on by a small step.
        static float3 dye(float3 c, float3 tint, float turned, float step_) {
          if (turned != 0.0) { float3 h = rgb2hsv(c); h.x += turned * step_ / TAU; c = hsv2rgb(h); }
          float much = smoothstep(0.02, 0.3, max3(tint.r, tint.g, tint.b) - min3(tint.r, tint.g, tint.b)), l = max(luma(tint), 0.15);
          return mix(c, luma(c) * tint / l, 1.0 - exp(-4.0 * much * step_));
        }
        float4 effect(FX fx, P p) {
          float n = max(p.length * fx.fps, 1.0), dt = 1.0 / fx.fps; // the trail lives for n frames, and changes a little in each
          float2 q = fx.centered() / pow(1.0 + p.grow, dt), at = fx.uncentered(q, float2(0.5)) - float2(cos(p.angle), sin(p.angle)) * p.drift * dt / fx.size;
          float4 t = trail(fx, p, at);
          if (p.soft > 0.0) { float a = fmod(fx.frame, 1000.0) * 2.4; float2 r = turn(float2(p.soft * (0.9 + fract(a)) / sqrt(n), 0.0), a), s = float2(-r.y, r.x) / fx.size; r /= fx.size; t = 0.5 * t + 0.125 * (trail(fx, p, at + r) + trail(fx, p, at - r) + trail(fx, p, at + s) + trail(fx, p, at - s)); }
          float4 more = max(t, 0.0), less = max(-t, 0.0); float a = more.a - less.a;
          float3 v = dye(more.rgb, p.tint.rgb, p.hue, 1.0 / n) - dye(less.rgb, 1.0 - p.tint.rgb, p.hue, 1.0 / n);
          float4 o = fx.src(), add = float4(v, a) * exp(-2.6 / n); if (add.a > 0.002) add *= clamp((1.0 - o.a) / add.a, 0.0, 1.0); // behind titles and cutouts
          return max(o + add, 0.0);
        }
        """)

    static let longExposure = EffectDef(
        "longExposure", "Long Exposure", .time,
        about: "Like a camera whose shutter stays open for seconds: water turns to silk, crowds melt into haze and lights draw glowing lines, while still things stay sharp.",
        tags: ["silky water", "light trails", "motion blur", "shutter", "smooth", "waterfall", "traffic", "average", "night", "trails", "lights", "light painting", "star trails", "silky", "blur", "painting"],
        params: [
            .number("time", "Exposure", 1.5, 0.05...4, .seconds, "How long the shutter stays open", slider: 0.1...4),
            .percent("lights", "Light Trails", 55, 0...100, "How strongly bright things burn in; at 0 fast lights almost vanish"),
        ],
        presets: [
            EffectPreset("Silky Water", ["time": 1.2, "lights": 25]),
            EffectPreset("Night Traffic", ["time": 3, "lights": 90]),
            EffectPreset("Empty Square", ["time": 4, "lights": 0]),
            EffectPreset("A Touch", ["time": 0.3, "lights": 40]),
        ],
        passes: MotionTools.steps + [.run("effect")],
        memory: .feedback(warmup: { Int(6 + $0["time"] * 60) }),
        margin: { _ in 2 },
        // Between two frames everything goes on moving, so each new one is smeared along the way from the last. Otherwise fast lights would leave dots, and people a fence of copies.
        shader: """
        #define THEN(at) fx.before(at)
        #define SPAN float2(-1.0, 0.0)
        #define LIGHT(c) count(c, top(p))
        // Light as film would count it. Near white it rises steeply (real lamps are far brighter than a screen can show), so a short flash leaves a mark. It can be turned back exactly: still things don't change.
        static float top(P p) { return 1.0 + exp(mix(2.5, -4.2, p.lights)); }
        static float4 count(float4 c, float top) { float4 l = toLinear(c); return float4(l.rgb / (top - min(l.rgb, 1.0)), l.a); }
        static float4 develop(float4 s, float top) { return toGamma(float4(top * s.rgb / (1.0 + s.rgb), s.a)); }
        """ + "\n" + MotionTools.find + """
        float4 effect(FX fx, P p) {
          float often = 2.4 / max(p.time * fx.fps, 2.4); if (fx.frame < 0.5) return fx.src(); // the share of a new frame in the running average
          return develop(mix(count(fx.last(fx.uv), top(p)), smeared(fx, p, SPAN), max(often, 1.0 / (fx.frame + 1.0))), top(p));
        }
        """)
}
