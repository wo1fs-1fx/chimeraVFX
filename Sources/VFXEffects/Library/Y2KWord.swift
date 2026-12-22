import VFXCore

extension Y2KEffects {
    static let wordArt = EffectDef(
        "wordArt", "3D Word", .y2k,
        about: "Turns a title into a chunky 3D word like those of 1990s posters and school projects: deep sides, beveled rainbow face, outline and shadow, bent into an arch or a wave if you like.",
        tags: ["extrude", "bevel", "3d text", "title", "gradient", "rainbow", "retro", "headline", "poster", "y2k", "90s"],
        params: [
            .px("depth", "Depth", 60, 0...300, "How far the letters reach back", slider: 0...160),
            .angle("angle", "Direction", 60, "Where the sides go: 90 is straight down, 0 to the right"),
            .choice("shape", "Shape", "none", [("none", "Straight"), ("arch", "Arch"), ("wave", "Wave"), ("bulge", "Bulge"), ("rise", "Rising")], "Bends the whole word"),
            .percent("bend", "Bend", 50, -100...100, "How far it bends, and which way").when("shape", "arch", "wave", "bulge", "rise"),
            .color("top", "Top Color", "#FFF04A", "The face, from top to bottom").in("Colors"),
            .color("middle", "Middle Color", "#FF7A1C").in("Colors"),
            .color("bottom", "Bottom Color", "#E0218A").in("Colors"),
            .color("side", "Side Color", "#4B1D9E").in("Colors"),
            .percent("bevel", "Bevel", 60, 0...100, "Slanted, lit edges on the face"),
            .px("line", "Outline", 7, 0...60, "A white line around the face", slider: 0...24),
            .percent("shadow", "Shadow", 45, 0...100, "Shade on the wall behind"),
        ],
        presets: [
            EffectPreset("Rainbow Arch", ["shape": "arch", "bend": 60, "top": "#FF3B3B", "middle": "#FFE93B", "bottom": "#2BB3FF", "side": "#5B2BB0", "angle": 90]),
            EffectPreset("Science Fair", ["shape": "wave", "bend": 55, "top": "#B6F7FF", "middle": "#2B8CFF", "bottom": "#0A2F9E", "side": "#071B54", "angle": 45]),
            EffectPreset("Steel Sports", ["top": "#FFFFFF", "middle": "#8E9BB3", "bottom": "#E9EEF7", "side": "#1C2333", "shape": "rise", "bend": 45, "bevel": 90]),
            EffectPreset("Candy Shop", ["top": "#FFFFFF", "middle": "#FFB3E1", "bottom": "#FF4FA8", "side": "#A3157A", "shape": "bulge", "bend": 60, "line": 10]),
        ],
        passes: [.run("bent"), .run("outlined"), .blur(scale: 0.5, input: 0) { _ in 5 }, .blur(scale: 0.25, input: 0) { _ in 18 }, .run("word")],
        margin: { p in
            let bend: Double = p.text("shape") == "none" ? 0 : abs(p["bend"]) * 2.2
            return p["depth"] + p["line"] * 1.5 + 70 + bend
        }, stage: .cutout,
        shader: """
        // Where the straight word is, for a place in the bent one.
        float4 bent(FX fx, P p) {
          float2 uv = fx.uv; float x = uv.x * 2.0 - 1.0, k = p.bend, tall = fx.size.y, room = 200.0 * fx.px;
          if (p.shape == 1) uv.y -= k * (x * x - 0.45) * room / tall;
          if (p.shape == 2) uv.y -= k * sin(uv.x * TAU) * 0.55 * room / tall;
          if (p.shape == 3) { float m = 1.0 + k * (0.75 * cos(clamp(x, -1.0, 1.0) * PI * 0.5) - 0.32); uv.y = (uv.y - 0.5) / max(m, 0.15) + 0.5; }
          if (p.shape == 4) { uv.y -= k * -0.5 * x * room / tall; uv.y = (uv.y - 0.5) / (1.0 + 0.35 * k * x) + 0.5; }
          return fx.src(uv);
        }
        // x: the shape made fatter by the outline, with round corners; a: the shape itself.
        float4 outlined(FX fx, P p) {
          float own = fx.prev().a, a = own;
          if (p.line > 0.3) for (int i = 0; i < 20; i++) { float t = float(i) / 20.0 * TAU; float2 d = float2(cos(t), sin(t)) * p.line / fx.size; a = max(a, max(fx.prev(fx.uv + d).a, fx.prev(fx.uv + d * 0.5).a)); }
          return float4(a, 0.0, 0.0, own);
        }
        static float2 slope(FX fx, float2 uv) {
          float2 e = 2.5 * fx.unit();
          return float2(fx.pass(2, uv + float2(e.x, 0.0)).a - fx.pass(2, uv - float2(e.x, 0.0)).a, fx.pass(2, uv + float2(0.0, e.y)).a - fx.pass(2, uv - float2(0.0, e.y)).a);
        }
        float4 word(FX fx, P p) {
          float2 dir = float2(cos(p.angle), sin(p.angle)), step_ = dir / fx.size; float4 here = fx.pass(1, fx.uv);
          // The face and its bevel: light from the upper left on slanted edges.
          float lit = dot(slope(fx, fx.uv), float2(0.55, 0.83)) * 1.9 * p.bevel, y = clamp((fx.uv.y - 0.12) / 0.76, 0.0, 1.0);
          float3 c = y < 0.5 ? mixColor(p.top.rgb, p.middle.rgb, y * 2.0) : mixColor(p.middle.rgb, p.bottom.rgb, y * 2.0 - 1.0);
          c = lit > 0.0 ? mix(c, float3(1.0), clamp(lit, 0.0, 0.85)) : c * (1.0 + max(lit, -0.62)); c += 0.10 * smoothstep(0.52, 0.48, y) * p.bevel * smoothstep(0.90, 0.99, fx.pass(2, fx.uv).a);
          float4 r = over(premul(clamp(c, 0.0, 1.0), here.a), premul(mix(float3(1.0), p.side.rgb, 0.04), here.x));
          // The sides: go back until the outline is met, then close in on the exact place.
          float n = ceil(clamp(p.depth / 1.5, 8.0, 64.0)), far = p.depth, a = 0.0, at = 1.0, before_ = 0.0;
          if (far > 0.5 && r.a < 0.999) {
            for (float i = 1.0; i <= n; i += 1.0) { float k = i / n, s = fx.pass(1, fx.uv - step_ * far * k).x; a = max(a, s); if (s > 0.5) { at = k; break; } before_ = k; }
            if (a > 0.5) {
              a = max(a, fx.pass(1, fx.uv - step_ * min(far * at + 2.0, far)).x);
              for (int i = 0; i < 5; i++) { float k = 0.5 * (before_ + at); if (fx.pass(1, fx.uv - step_ * far * k).x > 0.5) at = k; else before_ = k; }
            }
            // Each side is lit by the way it faces; the farther back, the darker.
            float2 m = normalize(slope(fx, fx.uv - step_ * far * at) + 1e-5); float shade = 0.62 + 0.38 * dot(-m, normalize(float2(0.75, -0.65)));
            r = over(r, premul(clamp(p.side.rgb * (0.55 + 0.95 * shade) * (1.0 - 0.45 * at) + 0.05 * shade, 0.0, 1.0), smoothstep(0.0, 0.9, a)));
          }
          float2 back = fx.uv - step_ * (far + 22.0 * fx.px); float wall = max(fx.pass(3, back).a, 0.75 * fx.pass(3, back - step_ * 14.0 * fx.px).a) * p.shadow * 0.75;
          return over(r, float4(0.0, 0.0, 0.0, clamp(wall, 0.0, 1.0)));
        }
        """)
}
