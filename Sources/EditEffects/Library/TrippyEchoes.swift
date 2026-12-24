import EditCore

/// Copies of a figure that march out from behind it.
extension TrippyEffects {
    static let echoFigures = EffectDef(
        "echoFigures", "Echo Figures", .trippy,
        about: "Colored copies of the person or the title step out from behind it, one after the other, larger and larger. For music videos, posters and loud titles.",
        tags: ["clones", "echo", "copies", "silhouette", "repeat", "aura", "layers", "dance", "music video", "poster", "outline", "multiple", "seventies", "70s", "duplicate"],
        params: [
            .integer("count", "Copies", 10, 1...30, "How many stand behind the figure"),
            .choice("look", "Look", "flat", [("flat", "Flat Colors"), ("picture", "Real Copies"), ("lines", "Outlines")], "Colored shapes like cut paper, copies of the figure itself, or only its outline"),
            .choice("colors", "Colors", "sunset", [("sunset", "Sunset"), ("rainbow", "Rainbow"), ("seventies", "Seventies"), ("neon", "Neon"), ("own", "Own Color"), ("none", "As They Are")], "The colors the copies go through"),
            .color("color", "Own Color", "#2F6BFF", "The copies go from its dark to its light tones").when("colors", "own"),
            .percent("grow", "Growth", 17, -50...200, "How much larger each copy is than the one in front of it; negative ones get smaller", slider: -20...50),
            .px("shift", "Step", 0, 0...1000, "How far each copy steps aside", slider: 0...200),
            .angle("angle", "Direction", 0, "Where they step: 0 is right, 90 is down").when("shift", over: 0),
            .angle("twist", "Fan", 0, "Each copy leans a little further than the one in front of it. When they move, the fan swings", -90...90),
            .number("speed", "Speed", 0.6, -10...10, .none, "How many copies step out each second; 0 stands still", slider: -3...3),
        ],
        presets: [
            EffectPreset("Disco Poster", ["colors": "seventies", "grow": 11, "count": 18]),
            EffectPreset("Neon Outlines", ["look": "lines", "colors": "neon", "grow": 13, "count": 14, "speed": 1]),
            EffectPreset("Line of Clones", ["look": "picture", "colors": "none", "grow": -11, "shift": 190, "angle": 180, "count": 7, "speed": 0]),
            EffectPreset("Swinging Fan", ["colors": "rainbow", "twist": 9, "grow": 7, "count": 16, "speed": 0.8]),
            EffectPreset("Blue Shadows", ["colors": "own", "grow": 5, "shift": 46, "angle": 215, "count": 12, "speed": 0.5]),
        ],
        // 0: the figure cut out. 1: its shadow. 2: where it stands.
        passes: [.run("figure"), .blur(scale: 0.25) { _ in 26 }, .run("middle", scale: 0.01), .run("effect")],
        assets: [.subject], animated: true, still: { $0["speed"] == 0 },
        margin: { v in
            let far: Double = v["count"] * v["shift"] * max(1, 1 + v["grow"] / 100), big: Double = abs(v["grow"]) * v["count"] * 3 + abs(v["twist"]) * 8
            return min(60 + far + big, 1100)
        },
        shader: kit + """
        // Titles and cutouts are figures themselves; in a full picture it is the person or thing that was found.
        static bool cutAlready(FX fx) { return fx.src(float2(0.02), 0).a + fx.src(float2(0.98, 0.02), 0).a + fx.src(float2(0.02, 0.98), 0).a + fx.src(float2(0.98), 0).a < 3.5; }
        static float found(FX fx, float2 uv) { float2 k = 2.5 / float2(fx.auxT[0].get_width(), fx.auxT[0].get_height()); return fx.has(0) ? fx.aux(0, clamp(uv, k, 1.0 - k)).r : 0.0; }
        // The edge is a slope about six pixels wide: copies of any size can be cut out of it cleanly.
        float4 figure(FX fx, P p) {
          bool own = cutAlready(fx); float m = 0.0, n = 0.0;
          for (int i = 0; i < 24; i++) {
            float a = float(i) * 2.39996, r = sqrt((float(i) + 0.5) / 24.0); float2 uv = fx.uv + float2(cos(a), sin(a)) * r * 3.4 * fx.px / fx.size;
            m += own ? fx.src(uv, 0).a : found(fx, uv); n += 1.0;
          }
          float4 c = fx.src(); return float4(plain(c), m / n);
        }
        // Its middle; and whether it goes on below the frame. Smaller copies of such a figure stand on the frame's edge too.
        float4 middle(FX fx, P p) {
          float3 s = 0.0; float low = 0.0; for (int y = 0; y < 36; y++) for (int x = 0; x < 64; x++) { float2 uv = (float2(x, y) + 0.5) / float2(64.0, 36.0); float m = fx.prev(uv).a; s += float3(m * uv, m); low += y == 35 ? m : 0.0; }
          if (s.z < 2.0) return float4(0.5, 0.5, 0.0, 1.0);
          s.xy /= s.z; if (low > 2.0 && p.grow < 0.0 && !(fx.margin && cutAlready(fx))) s.y = 1.0;
          return float4(s.xy, 1.0, 1.0);
        }
        // The colors, one for each copy.
        static float3 paint(P p, float n) {
          const float3 sunset[6] = { float3(1.0, 0.80, 0.36), float3(1.0, 0.55, 0.30), float3(0.97, 0.30, 0.38), float3(0.76, 0.18, 0.49), float3(0.45, 0.14, 0.51), float3(0.21, 0.11, 0.40) };
          const float3 warm[6] = { float3(0.95, 0.89, 0.76), float3(0.96, 0.71, 0.20), float3(0.91, 0.42, 0.14), float3(0.73, 0.18, 0.15), float3(0.36, 0.13, 0.16), float3(0.13, 0.43, 0.45) };
          const float3 neon[6] = { float3(0.0, 0.94, 1.0), float3(0.32, 0.36, 1.0), float3(0.72, 0.20, 1.0), float3(1.0, 0.13, 0.68), float3(1.0, 0.42, 0.24), float3(0.76, 1.0, 0.16) };
          int i = int(n - 6.0 * floor(n / 6.0));
          if (p.colors == 0) { i = int(n - 10.0 * floor(n / 10.0)); return sunset[i < 6 ? i : 10 - i]; } // there and back
          if (p.colors == 1) return oklab2rgb(float3(0.74 + 0.08 * cos(n * 1.7), 0.165 * float2(cos(n * 0.698 + 0.5), sin(n * 0.698 + 0.5))));
          if (p.colors == 2) return warm[i];
          if (p.colors == 3) return neon[i];
          if (p.colors == 4) { float k = 0.5 - 0.5 * cos(n * TAU / 8.0); return k < 0.5 ? mixColor(p.color.rgb * 0.28, p.color.rgb, k * 2.0) : mixColor(p.color.rgb, float3(1.0), (k - 0.5) * 1.5); }
          return float3(0.86);
        }
        float4 effect(FX fx, P p) {
          float4 where = fx.prevT.sample(smpNearest, float2(0.5)), own = fx.src(); if (where.z < 0.5) return own;
          bool cut_ = cutAlready(fx); float room = card(fx); if (room <= 0.0) return 0.0;
          float in_ = fx.pass(0, fx.uv).a, front = cut_ ? own.a : clamp((in_ - 0.62) * 6.0 + 0.5, 0.0, 1.0), full = cut_ ? 0.0 : 1.0;
          float step_ = fx.time * p.speed, f = fract(step_), first = floor(step_), swing = p.speed == 0.0 ? 1.0 : sin(fx.time * p.speed * 1.1 + 1.0);
          float2 q = fx.pos - where.xy * fx.size, dir = float2(cos(p.angle), sin(p.angle)) * p.shift; float g = max(1.0 + p.grow, 0.3);
          float4 sum = premul(plain(own), front); float shade = fx.pass(1, fx.uv).a; // the shadow of the one in front
          for (int i = 0; i < p.count && sum.a < 0.995; i++) {
            float u = float(i) + f, s = pow(g, u), far = abs(g - 1.0) < 1e-3 ? u : (s - 1.0) / (g - 1.0);
            // Where the figure is cut by the frame's edge, its copies go on.
            float2 at = turn(q - dir * far, -p.twist * u * swing) / s, uv = where.xy + at / fx.size; if (!fx.margin) uv = fx.wrap(uv, 1);
            float4 c = fx.pass(0, uv), soft = fx.pass(1, uv); float wide = max(6.0 * fx.px * s, 1.0), a = clamp((c.a - 0.5) * wide + 0.5, 0.0, 1.0);
            a *= i == p.count - 1 ? 1.0 - f : 1.0;
            float3 v = paint(p, float(i) - first); float dark = 1.0 - 0.42 * shade * smoothstep(0.0, 1.0, u * 2.0);
            if (p.look == 1) { float y = luma(c.rgb); v = p.colors == 5 ? c.rgb : mix(v * v * 0.3, mix(v, float3(1.0), 0.72), smoothstep(0.02, 0.95, y)); v *= 1.0 - 0.45 * float(i) / float(p.count); }
            if (p.look == 2) {
              // Tubes of light with a shine around them. Thin ones stay a pixel wide and get fainter.
              float w = 2.6 * fx.px * max(sqrt(s), 0.7), line = clamp(max(w, 1.0) * 0.5 + 0.5 - abs(c.a - 0.5) * max(wide, max(w, 1.0) + 1.0), 0.0, 1.0) * min(w, 1.0), shine = 4.0 * soft.a * (1.0 - soft.a); shine *= shine * shine * 0.34;
              float last_ = i == p.count - 1 ? 1.0 - f : 1.0, k = max(line, shine) * last_ * smoothstep(0.0, 0.3, u);
              sum += float4(mix(v, float3(1.0), 0.45 * line) * k, k) * (1.0 - sum.a); shade = 0.0; continue;
            }
            sum += premul(clamp(v * dark, 0.0, 1.0), a) * (1.0 - sum.a); shade = max(soft.a * smoothstep(0.0, 0.35, u), shade * 0.4);
          }
          if (full > 0.5) sum += float4(own.rgb * (1.0 - 0.42 * shade), own.a) * (1.0 - sum.a);
          return sum;
        }
        """)
}
