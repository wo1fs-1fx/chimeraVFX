import EditCore

extension PrintEffects {
    static let halftone = EffectDef(
        "halftone", "Halftone", .print,
        about: "Breaks the picture into printed dots that grow where it is darker, in four process inks, two inks or one, like a comic or a magazine under a loupe.",
        tags: ["dots", "comic", "pop art", "cmyk", "magazine", "print", "screen", "duotone", "art print", "comic book", "dotted", "newspaper", "printed", "halftone dots"],
        params: [
            .px("size", "Dot Size", 12, 2...200, "From one dot to the next", slider: 4...48),
            .choice("inks", "Inks", "four", [("four", "Four Colors"), ("two", "Two Colors"), ("one", "One Color")], "How many inks the picture is printed with"),
            .color("ink", "Ink", "#241C46").when("inks", "one", "two"),
            .color("second", "Second Ink", "#FF5A6E", "Prints the middle tones").when("inks", "two"),
            .choice("shape", "Shape", "round", [("round", "Round"), ("diamond", "Diamond"), ("line", "Line"), ("square", "Square")], "What a single dot looks like").in("Dots"),
            .angle("angle", "Angle", 0, "Turns all screens together").in("Dots"),
            .percent("weight", "Ink Amount", 0, -100...100, "Thinner or fatter dots").in("Dots"),
            .percent("detail", "Sharpness", 35, 0...100, "Lets edges in the picture cut through the dots; 0 keeps every dot whole").in("Dots"),
            .percent("softness", "Softness", 6, 0...100, "Blurs the edge of each dot").in("Dots"),
            .px("shift", "Misregistration", 2, 0...80, "How far the inks slip apart", slider: 0...20).when("inks", "four", "two").in("Print"),
            .color("paper", "Paper", "#FBF6EA", "Make it clear to keep only the ink").in("Print"),
        ],
        presets: [
            EffectPreset("Comic", ["size": 14, "weight": 12, "shift": 4, "paper": "#FFF7DF"]),
            EffectPreset("Fine Magazine", ["size": 6, "shift": 1, "softness": 14]),
            EffectPreset("Pop Duo", ["inks": "two", "size": 18, "ink": "#2B1D6B", "second": "#FF4F8B", "shift": 5, "paper": "#FFE9A8"]),
            EffectPreset("Bold Lines", ["inks": "one", "shape": "line", "angle": -20, "size": 16, "ink": "#15131F", "paper": "#F4EFE6"]),
            EffectPreset("Giant Dots", ["size": 44, "shift": 8]),
        ],
        passes: [.blur(scale: 0.5) { $0["size"] * 0.6 }, .run("effect")],
        showcase: ["size": 19, "shift": 3],
        shader: PrintMetal.screens + """

        constant float3 process[4] = { float3(0.0, 0.62, 0.89), float3(0.91, 0.06, 0.50), float3(1.0, 0.89, 0.04), float3(0.10, 0.09, 0.12) };

        // How much of each ink makes a color. Real inks are impure (magenta also takes away blue), so each is corrected for the others.
        static float4 separate(float3 v) {
          float3 t = clamp(v, 0.0, 1.0), c = 1.0 - t; float k = min3(c.x, c.y, c.z); k = k * k * k * 0.95; c = (c - k) / (1.0 - k);
          t /= 1.0 - k * (1.0 - process[3]);
          for (int i = 0; i < 3; i++) {
            float3 a = 1.0 - c.x * (1.0 - process[0]), b = 1.0 - c.y * (1.0 - process[1]), y = 1.0 - c.z * (1.0 - process[2]);
            c = clamp(float3((1.0 - t.r / (b.r * y.r)) / 1.0, (1.0 - t.g / (a.g * y.g)) / 0.94, (1.0 - t.b / (a.b * b.b)) / 0.96), 0.0, 1.0);
          }
          return float4(c, k);
        }
        static float shareOf(P p, float4 c, int which) {
          float3 v = plain(c); float d = 1.0 - luma(clamp(v, 0.0, 1.0)), s = d;
          if (which < 4) s = separate(v)[which];
          else if (which == 5) s = smoothstep(0.35, 1.0, d);
          else if (which == 6) s = smoothstep(0.0, 0.62, d) * (1.0 - 0.4 * smoothstep(0.75, 1.0, d));
          return clamp(s + p.weight * 0.35 * s * (1.2 - s), 0.0, 1.0);
        }

        // One ink: the nearest dots of its turned grid, each as large as the picture is dark at its middle.
        static float ink(FX fx, P p, int which, float angle, float2 slip) {
          float cell = max(p.size, 1.0), best = 9.0; float2 q = turn(fx.pos - slip - fx.size * 0.5, angle) / cell, base = floor(q);
          float here = shareOf(p, fx.src(fx.uv - slip / fx.size), which);
          for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
            if (p.shape == 2 && x != 0) continue;
            float2 c = base + 0.5 + float2(x, y); if (p.shape == 2) c.x = q.x;
            float share = shareOf(p, fx.pass(0, (turn(c * cell, -angle) + fx.size * 0.5) / fx.size), which);
            best = min(best, dotDistance(q - c, mix(share, here, p.detail * 0.8), p.shape));
          }
          float soft = max(0.7, p.softness * cell * 0.5), k = smoothstep(soft, -soft, best * cell);
          return mix(here, k, smoothstep(1.3, 3.0, cell)); // too small to draw: an even tint
        }

        float4 effect(FX fx, P p) {
          float a = fx.src().a, all = 1.0; float3 rgb = 1.0;
          const float angles[4] = { 0.2618, 1.3090, 0.0, 0.7854 };
          const float2 slips[4] = { float2(-1.0, 0.3), float2(0.8, 0.7), float2(0.2, -1.0), float2(0.0) };
          if (p.inks == 0) for (int i = 0; i < 4; i++) {
            float k = ink(fx, p, i, angles[i] + p.angle, slips[i] * p.shift); rgb *= mix(float3(1.0), process[i], k); all *= 1.0 - k;
          }
          else if (p.inks == 1) {
            float m = ink(fx, p, 6, 1.3090 + p.angle, float2(0.8, -0.6) * p.shift), k = ink(fx, p, 5, 0.7854 + p.angle, 0.0);
            rgb = mix(float3(1.0), p.second.rgb, m) * mix(float3(1.0), p.ink.rgb, k); all = (1.0 - m) * (1.0 - k);
          } else { float k = ink(fx, p, 4, (p.shape == 2 ? 0.0 : 0.7854) + p.angle, 0.0); rgb = mix(float3(1.0), p.ink.rgb, k); all = 1.0 - k; }
          // Ink darkens the paper; without paper only the ink is left.
          float4 c = float4(p.paper.rgb * rgb * p.paper.a + (rgb - all) * (1.0 - p.paper.a), 1.0 - all * (1.0 - p.paper.a));
          return c * a;
        }
        """)
}
