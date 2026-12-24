import EditCore

extension Y2KEffects {
    static let musicVideo = EffectDef(
        "musicVideo", "Music Video 2001", .y2k,
        about: "The glossy look of pop and hip hop videos around 2001: a wide lens close up, cold steel or amber color, light that burns out, long flares and a hard, stuttering shutter.",
        tags: ["2000s", "hip hop", "pop", "fisheye", "blue", "flare", "bleach bypass", "glossy", "y2k", "rap", "rnb", "fish-eye", "car", "club", "early 2000s"],
        params: [
            .percent("amount", "Strength", 85, 0...100, "How far the color goes"),
            .choice("look", "Look", "steel", [("steel", "Steel Blue"), ("amber", "Warm Amber"), ("silver", "Silver"), ("acid", "Acid Green")], "The color of the whole video"),
            .percent("lens", "Wide Lens", 45, 0...100, "Bulges the middle and bends straight lines"),
            .percent("blown", "Burnt Light", 60, 0...100, "Bright areas turn to glowing white"),
            .percent("flares", "Flares", 60, 0...150, "Long thin streaks across lights, and one that sweeps by"),
            .percent("stutter", "Stutter", 40, 0...100, "Holds frames, like a fast shutter with pictures missing"),
            .percent("beat", "Beat Flashes", 35, 0...100, "A burst of light on every beat marker"),
            .percent("edges", "Dark Edges", 50, 0...100, "Shade toward the corners"),
        ],
        presets: [
            EffectPreset("Desert Convertible", ["look": "amber", "lens": 25, "blown": 80, "stutter": 20]),
            EffectPreset("Chrome Tunnel", ["look": "silver", "lens": 90, "flares": 110, "blown": 70, "edges": 75]),
            EffectPreset("Night Vision Club", ["look": "acid", "stutter": 80, "beat": 80, "lens": 60]),
            EffectPreset("Clean Steel", ["lens": 0, "stutter": 0, "flares": 25, "beat": 0, "blown": 40, "amount": 70]),
        ],
        passes: [.run("lights", scale: 0.25), .run("streak", scale: 0.25), .run("streak", scale: 0.25), .blur(scale: 0.25, input: 0) { _ in 24 }, .blur(scale: 0.125, input: 0) { _ in 130 }, .run("video")],
        // The held frame; without stutter that is the present one.
        memory: .frames { p, _, time in
            let fps = 24 - 0.15 * p["stutter"], since = p["stutter"] < 1 ? 0 : time - (time * fps + 1e-6).rounded(.down) / fps
            return [-min(time, since)]
        }, animated: true,
        follows: { $0["beat"] > 35 ? [.beats] : [] },
        shader: """
        // Where the lens looks: the middle comes closer, the corners stay.
        static float2 bent(FX fx, P p, float2 uv) {
          float2 q = (uv - 0.5) * float2(fx.aspect, 1.0); float far = length(float2(fx.aspect, 1.0)) * 0.5, r = length(q) / far; float k = p.lens * 1.05;
          return q * (1.0 + k * r * r) / (1.0 + k) / float2(fx.aspect, 1.0) + 0.5;
        }
        static float4 seen(FX fx, P p, float2 uv) { return p.lens > 0.0 && !fx.margin ? fx.echo(0, clamp(bent(fx, p, uv), 0.0, 1.0)) : fx.echo(0, uv); }
        float4 lights(FX fx, P p) { float4 c = seen(fx, p, fx.uv); float l = luma(c.rgb); return float4(c.rgb * smoothstep(0.80, 1.04, l + 0.30 * p.blown), c.a); }
        // Each light drawn out to both sides; the second time makes the long, thin tail.
        float4 streak(FX fx, P p) {
          float4 s = 0.0; float n = 0.0;
          for (int i = -10; i <= 10; i++) { float w = exp(-abs(float(i)) * 0.22); s += fx.prev(fx.uv + float2(float(i) * 7.0 * fx.unit().x, 0.0)) * w; n += w; }
          return s / n;
        }
        float4 video(FX fx, P p) {
          float2 e = (fx.uv - 0.5) * 0.006 * p.lens; float4 m = seen(fx, p, fx.uv); float a = m.a;
          float3 c = plain(float4(seen(fx, p, fx.uv - e).r, m.g, seen(fx, p, fx.uv + e).b, a)); float l = luma(c);
          // Half the color, twice the contrast; then the look: one color in the shadows, another in the light.
          float3 dark = p.look == 0 ? float3(0.00, 0.07, 0.19) : (p.look == 1 ? float3(0.12, 0.035, 0.00) : (p.look == 2 ? float3(0.02, 0.03, 0.045) : float3(0.00, 0.10, 0.03)));
          float3 light = p.look == 0 ? float3(0.80, 1.02, 1.17) : (p.look == 1 ? float3(1.24, 0.98, 0.66) : (p.look == 2 ? float3(0.97, 1.0, 1.05) : float3(0.88, 1.18, 0.70)));
          float keep = p.look == 2 ? 0.16 : 0.58; float3 g = mix(float3(l), c, keep); g = mix(g, blendOverlay(g, float3(l)), 0.62); g = g * light + dark * (1.0 - g) * 1.1; g = contrastAround(g, 1.12, 0.45);
          c = mix(c, g, p.amount);
          float3 glow = fx.pass(3, fx.uv).rgb, line = max(fx.pass(1, fx.uv).rgb - glow, 0.0) + 2.6 * max(fx.pass(2, fx.uv).rgb - 0.8 * glow, 0.0), tint = mix(light, light * light, 0.8);
          // When much of the picture is bright the iris closes, so faces keep their features, unless all of it is meant to burn.
          float sum = 0.0; for (int i = 0; i < 12; i++) sum += luma(fx.pass(4, (float2(i % 4, i / 4) + 0.5) / float2(4.0, 3.0)).rgb);
          float iris = smoothstep(0.06, 0.30, sum / 12.0) * (1.0 - p.blown * p.blown * p.blown);
          c *= (1.0 - 0.40 * iris) * (1.0 + 0.8 * p.blown * smoothstep(0.55, 0.95, l) * (1.0 - 0.8 * iris)); c = blendScreen(clamp(c, 0.0, 1.0), clamp(glow * tint * 1.15 * p.blown * (1.0 - 0.7 * iris), 0.0, 1.0));
          c += line * tint * tint * 0.7 * p.flares;
          // One flare passes slowly from side to side: a thin line, a soft core and its ghosts on the other side of the middle.
          float t = fx.time * 0.16 + 0.12; float2 q = fx.centered(), s = float2((fract(t) * 1.7 - 0.35 - 0.5) * fx.aspect, -0.30 + 0.05 * sin(fx.time * 0.7)); float2 d = q - s; float on = smoothstep(0.0, 0.2, fract(t)) * smoothstep(1.0, 0.8, fract(t));
          float3 flare = tint * (exp(-abs(d.y) * 190.0) * exp(-abs(d.x) * 1.3) * 0.55 + 0.028 / (0.045 + dot(d, d) * 9.0) * 0.55);
          for (int i = 0; i < 4; i++) { float f = 0.45 + 0.55 * float(i), r = 0.022 + 0.018 * float((i * 7) % 4); float x = length(q + s * f) - r; flare += tint.brg * (smoothstep(0.004, -0.002, x) * (0.5 + 0.5 * smoothstep(-r, 0.0, x))) * 0.055; }
          c += flare * on * p.flares * 1.2;
          c += tint * exp(-fx.beat * 9.0) * p.beat * (0.35 + 0.65 * l); c *= 1.0 - p.edges * 0.75 * smoothstep(0.35, 1.05, length(q / float2(max(fx.aspect, 1.0) * 0.72, 0.72 * max(1.0, 1.0 / fx.aspect)) * 0.72));
          return premul(clamp(c, 0.0, 1.0), a);
        }
        """)
}
