import VFXCore

extension PrintEffects {
    static let grunge = EffectDef(
        "grunge", "Grunge", .print,
        about: "Real-looking wear in layers: dirt and stains, scratches, cracks, chipped paint and worn edges, with faded color. For anything that should look old, rough or found.",
        tags: ["dirty", "worn", "old", "scratched", "distressed", "decay", "rust", "texture", "vintage", "punk", "aged", "rough", "concrete"],
        params: [
            .percent("amount", "Strength", 100, 0...100, "All of the wear at once"),
            .percent("dirt", "Dirt and stains", 50, 0...100, "Grime, tide marks and streaks where dirty water ran down").in("Wear"),
            .percent("scratches", "Scratches", 45, 0...100).in("Wear"),
            .percent("cracks", "Cracks", 35, 0...100).in("Wear"),
            .percent("chips", "Paint chips", 45, 0...100, "How much of the picture has flaked off").in("Wear"),
            .percent("edges", "Worn edges", 55, 0...100, "Wear that eats in from the sides and corners").in("Wear"),
            .choice("under", "Underneath", "plaster", [("plaster", "Plaster"), ("paper", "Paper"), ("concrete", "Concrete"), ("rust", "Rust"), ("metal", "Bare metal"), ("clear", "Nothing")], "What shows where the picture is gone; “Nothing” leaves holes that show the clip below").in("Wear"),
            .percent("fade", "Fade", 35, 0...100, "Washed-out blacks and tired colors").in("Color"),
            .percent("cast", "Color cast", 35, 0...100).in("Color"),
            .color("tint", "Cast color", "#D8B27A").in("Color"),
            .percent("scale", "Texture size", 100, 25...400).in("Texture"),
            .choice("change", "Change", "still", [("still", "Never"), ("step", "In steps"), ("slow", "Slowly")], "Whether the wear stays, jumps like in stop motion or creeps").in("Texture"),
            .number("rate", "Changes", 6, 0.1...30, .fps, "", slider: 1...15).in("Texture").when("change", "step"),
            .number("speed", "Speed", 1, 0...10, .times, "", slider: 0...4).in("Texture").when("change", "slow"),
            .seed().in("Texture"),
        ],
        presets: [
            EffectPreset("Basement Show", ["dirt": 85, "scratches": 80, "cracks": 15, "chips": 30, "edges": 80, "under": "paper", "fade": 15, "cast": 90, "tint": "#D9DCC8", "change": "step", "rate": 6]),
            EffectPreset("Rusted Metal", ["dirt": 55, "scratches": 35, "cracks": 10, "chips": 78, "edges": 70, "under": "rust", "fade": 30, "cast": 40, "tint": "#D98A4A"]),
            EffectPreset("Concrete Wall", ["dirt": 60, "scratches": 15, "cracks": 80, "chips": 72, "edges": 30, "under": "concrete", "fade": 60, "cast": 30, "tint": "#B9B6AC"]),
            EffectPreset("Old Poster", ["dirt": 45, "scratches": 20, "cracks": 45, "chips": 36, "edges": 90, "under": "paper", "fade": 60, "cast": 60, "tint": "#E2C184"]),
            EffectPreset("Scratched Glass", ["dirt": 20, "scratches": 100, "cracks": 0, "chips": 0, "edges": 0, "fade": 15, "cast": 25, "tint": "#A9C3CC"]),
        ],
        passes: [.run("grounds", scale: 0.5), .run("relief"), .blur(scale: 0.25) { 16 * $0["scale"] / 100 }, .run("effect")],
        animated: true,
        shader: PrintMetal.paper + PrintMetal.decay + """

        // Where we are on the endless worn surface.
        static float2 place(FX fx, P p) {
          float jump = p.change == 1 ? floor(fx.time * p.rate + 0.001) : 0.0;
          return fx.pos / fx.px / p.scale + hash21(float(p.seed) * 1.37 + 0.5) * 3000.0 + hash21(jump + 7.7) * step(0.5, jump) * 5000.0;
        }

        // The large, soft things: r how worn a place is, g grime, b stains and streaks, a finer mottling.
        float4 grounds(FX fx, P p) {
          float2 q = place(fx, p); float t = p.change == 2 ? fx.time * p.speed * 0.12 : 0.0;
          float2 w = float2(vnoise(q * 0.0031), vnoise(q * 0.0031 + 40.0)) * 2.0 - 1.0;
          float wear = fbm(float3(q * 0.0029 + w * 0.7, t), 4);
          float grime = fbm(float3(q * float2(0.0048, 0.0036) - w * 0.9 + 20.0, t * 0.7), 5);
          float stain = max(tideMarks(q, 620.0, 0.55, 3.0), tideMarks(q + 300.0, 260.0, 0.25, 8.0) * 0.7), run = drips(q, 150.0, 0.45, 4.0);
          return float4(wear, grime, max(stain, run * 0.8), fbm(q * 0.034, 4));
        }

        // How far it is to the side of the picture in reference pixels, uneven; corners count as closer.
        static float side(FX fx, float2 q) {
          float2 e = min(fx.pos, fx.size - fx.pos) / fx.px; float d = min(e.x, e.y) - 26.0 * exp(-length(e) / 130.0);
          return d + 74.0 * (vnoise(q * 0.0075) - 0.42) + 26.0 * (vnoise(q * 0.031) - 0.5);
        }

        // The surface: r the paint (0 gone, 1 there), g cracks below 0 and scratches above, b the paint with the pale undercoat around it, a where it is rubbed thin.
        float4 relief(FX fx, P p) {
          float2 q = place(fx, p), jag = jagged(q * 0.021, 5); float4 s = fx.pass(0, fx.uv); float worn = s.r, corner = sqrt(p.edges) * exp(-max(side(fx, q), 0.0) / 42.0);
          // Flakes come off in pieces: the pieces, how worn the place is and a crumbly fractal decide together.
          float3 big = plates(q / 74.0 + jag * 0.42), small = plates(q / 21.0 + jag * 0.9 + 5.0); float crumb = grit(q * 0.085 + jag, 3), grain = grit(q * 0.55, 3);
          float hold = (worn - 0.5) * 1.5 + (hash12(big.yz) - 0.5) * 0.20 + (hash12(small.yz + 3.0) - 0.5) * 0.13 + (s.a - 0.5) * 0.35 + (crumb - 0.5) * 0.30;
          float need = max(p.chips > 0.001 ? mix(-0.62, 0.14, p.chips) : -2.0, mix(-0.90, 0.55, corner) - (p.edges > 0.001 ? 0.0 : 2.0));
          float left = hold - need, soft = max(fwidth(left), 0.002), paint = clamp(left / soft + 0.5, 0.0, 1.0), rim = 0.012 + 0.16 * smoothstep(0.35, 0.8, vnoise(q * 0.017 + 70.0)) * s.a;
          float coat = clamp((left + rim) / soft + 0.5, 0.0, 1.0);
          // Around the holes and along the sides the paint is rubbed thin: the ground comes through in grains.
          float rub = smoothstep(0.20, 0.0, left) * 0.17 + corner * 0.10; rub = smoothstep(0.02, 0.10, rub) * smoothstep(0.70 - rub, 0.78 - rub, grain);
          // Cracks run between large plates and stop somewhere; finer ones branch off where it is worn.
          float3 wide = plates(q / 330.0 + jag * 0.085 + 9.0); float d = wide.x * 330.0, run = smoothstep(0.70 - 0.50 * p.cracks, 0.80 - 0.40 * p.cracks, vnoise(q * 0.0049 + 31.0) * 0.7 + worn * 0.35);
          float width = (0.35 + 3.2 * smoothstep(0.2, 0.9, vnoise(q * 0.021 + 4.0))) * run, crack = smoothstep(width + 0.6, width - 0.5, d) * step(0.02, run);
          float web = smoothstep(0.62, 0.74, worn + 0.20 * p.cracks - 0.06 + 0.22 * exp(-d / 30.0)) * smoothstep(0.0, 0.3, p.cracks); crack = max(crack, smoothstep(1.0, 0.2, big.x * 74.0) * web * 0.85);
          float lean = 0.4 + 0.9 * hash11(float(p.seed) + 0.3);
          float scratch = max3(scratches(q, 620.0, lean, p.scratches * 0.85, 1.0), scratches(q, 250.0, lean + 0.3, p.scratches * 0.6, 2.0) * 0.8, scratches(q, 90.0, lean - 0.4, p.scratches * 0.4, 3.0) * 0.55);
          scratch = max(scratch, scuffs(q, 420.0, lean, p.scratches * 0.8, 6.0) * 0.6);
          crack *= smoothstep(0.0, 0.25, p.cracks);
          return float4(paint, scratch * (1.0 - crack) - crack, coat, rub);
        }

        static float3 ground(P p, float2 q, float4 s) {
          float3 h = float3(fbm(q * 0.05, 4), fbm(q * 0.011 + 3.0, 4), vnoise(q * 0.8)); float pit = max(specks(q, 34.0, 0.55, 21.0), specks(q + 11.0, 13.0, 0.35 * h.y, 22.0));
          if (p.under == 1) return float3(0.89, 0.86, 0.79) * (0.96 + 0.10 * h.x + 0.05 * (h.z - 0.5)) * (1.0 - 0.10 * fibers(q, 34.0, 2.0));
          if (p.under == 2) return float3(0.57, 0.56, 0.54) * (0.72 + 0.35 * h.x + 0.28 * h.y + 0.10 * (h.z - 0.5)) * (1.0 - 0.45 * pit);
          if (p.under == 3) { float3 c = mix(float3(0.23, 0.11, 0.07), float3(0.66, 0.31, 0.12), smoothstep(0.30, 0.68, h.x * 0.6 + h.y * 0.4)); return mix(c, float3(0.86, 0.52, 0.24), smoothstep(0.60, 0.78, h.x) * 0.6) * (0.82 + 0.36 * h.z) * (1.0 - 0.5 * pit); }
          if (p.under == 4) return float3(0.62, 0.64, 0.67) * (0.80 + 0.30 * vnoise(q * float2(0.9, 0.02)) + 0.18 * h.y) * (1.0 - 0.3 * pit);
          return float3(0.83, 0.80, 0.74) * (0.84 + 0.22 * h.x + 0.10 * h.y + 0.07 * (h.z - 0.5)) * (1.0 - 0.25 * pit);
        }

        float4 effect(FX fx, P p) {
          float4 pic = fx.src(), s = fx.pass(0, fx.uv), r = fx.pass(1, fx.uv), near = fx.pass(2, fx.uv); float2 q = place(fx, p); float3 c = plain(pic);
          // Old color first: blacks lift, colors tire, everything leans to one tone.
          float uneven = 0.75 + 0.5 * s.r; float f = p.fade * uneven;
          c = mix(c, float3(luma(c)), 0.45 * f); c = mix(c, 0.16 + c * 0.76, f); c = mix(c, mix(c, float3(luma(c) * 1.05), p.cast * p.cast) * p.tint.rgb * 1.12 + p.tint.rgb * 0.05, p.cast);
          // Dirt darkens. It is grainy and sits in the mottling, thickest along the sides.
          float g = grit(q * 0.17, 4), cloud = s.g + 0.55 * (s.a - 0.5) + 0.55 * (g - 0.5), sides = exp(-max(side(fx, q), 0.0) / 150.0);
          float grime = smoothstep(0.66 - 0.34 * p.dirt, 0.92 - 0.26 * p.dirt, cloud + 0.22 * sides), film = 0.16 * smoothstep(0.35, 0.70, s.a * 0.5 + g * 0.5), streak = s.b * smoothstep(0.25, 0.60, s.a * 0.5 + g * 0.5);
          float dirt = clamp(p.dirt * (grime * (0.45 + 0.55 * smoothstep(0.38, 0.58, g)) + film + 0.95 * streak), 0.0, 1.0);
          float speck = max(specks(q, 27.0, p.dirt * 0.5, 5.0), specks(q + 9.0, 95.0, p.dirt * 0.4, 6.0)) * smoothstep(0.0, 0.1, p.dirt);
          float3 grimy = mix(float3(1.0), float3(0.34, 0.28, 0.22), dirt * 0.9) * (1.0 - 0.8 * speck); c *= grimy;
          // Light comes from the top left: the broken rim of the paint catches it, and throws a thin shadow on the ground.
          float2 e = fx.unit() * 1.2; float lit = fx.pass(1, fx.uv + e).r - fx.pass(1, fx.uv - e).r;
          float3 base = ground(p, q, s) * mix(float3(1.0), p.tint.rgb * 1.15, p.cast * 0.6), coat = mix(base, float3(0.90, 0.88, 0.83), 0.6) * (0.90 + 0.14 * g);
          base *= (1.0 - 0.45 * smoothstep(0.25, 0.95, near.r)) * mix(float3(1.0), grimy, 0.6); coat *= mix(float3(1.0), grimy, 0.5);
          if (p.under == 3) c *= mix(float3(1.0), float3(0.80, 0.48, 0.26), clamp((1.0 - near.r) * 1.3, 0.0, 0.8) * r.r);
          c = mix(c, coat, r.a * 0.8); float3 worn = p.under == 5 ? mix(coat, c, r.r) : mix(mix(base, coat, r.b), c, r.r); worn *= 1.0 + 0.55 * max(lit, 0.0) - 0.60 * max(-lit, 0.0);
          // Cracks are dark with a light lip; scratches let light through.
          float crack = max(-r.g, 0.0), lip = max(-fx.pass(1, fx.uv - e * 1.3).g, 0.0); worn = mix(worn, worn * 0.22, crack) + 0.16 * max(lip - crack, 0.0);
          worn = mix(worn, blendScreen(worn, float3(0.84, 0.82, 0.78)), max(r.g, 0.0) * (0.7 + 0.3 * p.scratches));
          worn *= 1.0 + 0.05 * paperGrain(q);
          return premul(clamp(mix(plain(pic), worn, p.amount), 0.0, 1.0), pic.a * (p.under == 5 ? mix(1.0, r.b, p.amount) : 1.0));
        }
        """)
}
