import VFXCore

extension PrintEffects {
    static let twoInk = EffectDef(
        "twoInk", "Two-Ink Print", .print,
        about: "Rebuilds the picture from two or three bright inks on paper, with grainy tints, slipped layers and uneven ink, like a zine from a stencil duplicator.",
        tags: ["riso", "risograph", "spot color", "duotone", "zine", "stencil", "poster", "grain"],
        params: [
            .percent("ink", "Ink", 100, 0...200, "How much ink is laid down"),
            .color("first", "First ink", "#1F4FA3"),
            .color("second", "Second ink", "#FF4F86"),
            .toggle("three", "Third ink", false),
            .color("third", "Third ink color", "#FFD21F").when("three", "true"),
            .choice("split", "Split", "color", [("color", "By color"), ("tone", "By brightness")], "By color comes close to the picture; by brightness puts the first ink in the dark parts and the second in the middle"),
            .choice("tint", "Tints", "grain", [("grain", "Grain"), ("dots", "Dots"), ("lines", "Lines")], "How lighter shades are made"),
            .px("size", "Tint size", 2.6, 1...40, "How coarse the tints are", slider: 1...16),
            .px("shift", "Misregistration", 5, 0...100, "How far the inks slip apart", slider: 0...24),
            .percent("uneven", "Uneven ink", 40, 0...100, "Blotches and specks where the ink didn't take"),
            .color("paper", "Paper", "#F7F1E3"),
        ],
        presets: [
            EffectPreset("Blue & Pink", ["first": "#1F4FA3", "second": "#FF4F86"]),
            EffectPreset("Teal & Orange", ["first": "#00697A", "second": "#FF6B2D", "split": "tone"]),
            EffectPreset("Three Inks", ["first": "#1F4FA3", "second": "#FF4F86", "three": true, "third": "#FFD21F"]),
            EffectPreset("Green Zine", ["first": "#19603C", "second": "#FF8FB3", "split": "tone", "tint": "dots", "size": 9]),
            EffectPreset("Violet & Mint", ["first": "#4A34B0", "second": "#4FDDB0", "split": "tone", "tint": "lines", "size": 8, "shift": 8]),
        ],
        assets: [.blueNoise],
        shader: PrintMetal.screens + PrintMetal.paper + """

        // How much of each ink comes closest to a color: each in turn makes up for what the others leave.
        static float3 shares(P p, float3 v) {
          v = clamp((v - 0.5) * 1.12 + 0.5, 0.0, 1.0);
          if (p.split == 1) {
            float d = 1.0 - luma(v);
            return float3(smoothstep(0.38, 1.0, d), smoothstep(0.02, 0.60, d) * (1.0 - 0.45 * smoothstep(0.7, 1.0, d)), smoothstep(0.0, 0.35, d) * smoothstep(0.85, 0.35, d) * 0.8);
          }
          float3 w = float3(0.65, 1.0, 0.5), t = (1.0 - v / max(p.paper.rgb, 0.2)) * w, a = 0.0;
          float3 d[3] = { (1.0 - p.first.rgb) * w, (1.0 - p.second.rgb) * w, (1.0 - p.third.rgb) * w }; int n = p.three ? 3 : 2;
          for (int k = 0; k < 6; k++) for (int i = 0; i < n; i++) { float3 rest = t; for (int j = 0; j < n; j++) if (j != i) rest -= a[j] * d[j]; a[i] = clamp(dot(rest, d[i]) / max(dot(d[i], d[i]), 1e-3), 0.0, 1.0); }
          return a;
        }

        static float layer(FX fx, P p, int which, float2 slip, float angle) {
          // Each ink is a pass of its own through the machine: moved and turned a little.
          float2 pos = turn(fx.pos - fx.size * 0.5, slip.x / fx.size.y * 0.7) + fx.size * 0.5 - slip, q = pos / fx.px;
          float share = clamp(shares(p, plain(fx.src(pos / fx.size)))[which] * p.ink, 0.0, 1.0), k = 0.0;
          float cell = max(p.size, 0.01);
          if (p.tint == 0) {
            // The grain of a stencil: soft blue noise, one grain a cell, turned so that no rows show.
            float n = fx.auxT[0].sample(smpRepeat, turn(q, 0.46 + 0.8 * float(which)) / (cell / fx.px) / 128.0 + 0.37 * float(which)).r;
            n = clamp((n - 0.5) * 1.35 + 0.5, 0.0, 1.0); k = smoothstep(n - 0.16, n + 0.16, share * 1.32 - 0.16);
          } else {
            float2 c = turn(pos, angle) / cell, d = fract(c) - 0.5; float e = dotDistance(d, share, p.tint == 1 ? 0 : 2) * cell; k = smoothstep(0.7, -0.7, e);
          }
          k = mix(share, k, smoothstep(0.6, 1.4, cell));
          return k * (1.0 - thinInk(q + float(which) * 371.0, p.uneven)) * (0.97 - 0.06 * p.uneven * vnoise(float2(3.0, q.y * 0.02 + float(which) * 9.0)));
        }

        float4 effect(FX fx, P p) {
          float a = fx.src().a; float2 q = fx.pos / fx.px;
          float3 c = p.paper.rgb * (1.0 + 0.09 * paperGrain(q) - 0.05 * fibers(q, 46.0, 1.0));
          float one = layer(fx, p, 0, float2(0.35, -0.2) * p.shift, 0.7854), two = layer(fx, p, 1, float2(-0.65, 0.55) * p.shift, 1.309);
          c *= mix(float3(1.0), p.second.rgb, two);
          if (p.three) c *= mix(float3(1.0), p.third.rgb, layer(fx, p, 2, float2(0.5, 0.8) * p.shift, 0.2618));
          c *= mix(float3(1.0), p.first.rgb, one);
          return premul(clamp(c, 0.0, 1.0), a);
        }
        """)
}
