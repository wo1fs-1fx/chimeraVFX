import VFXCore

extension RetroEffects {
    static let filmGrain = EffectDef(
        "filmGrain", "Film Grain", .retro,
        about: "Living grain like on real film: soft clumps that are strongest in the middle tones and change with every frame.",
        tags: ["noise", "cinema", "analog", "texture", "movie", "stock", "35mm", "16mm", "grainy", "film noise", "celluloid"],
        params: [
            .percent("amount", "Amount", 45, 0...200, "How strong the grain is"),
            .px("size", "Size", 2.6, 0.8...20, "How large the clumps are; small gauges have larger grain", slider: 1...8),
            .percent("roughness", "Roughness", 45, 0...100, "From even and fine to clumpy and torn"),
            .percent("color", "Color", 35, 0...100, "0 is silver, like black and white stock; more gives every color its own grain"),
            .percent("everywhere", "Shadows & Lights", 20, 0...100, "More grain in the darkest and brightest parts too"),
            .number("rate", "Rate", 24, 0...60, .fps, "How many new patterns a second; 0 stands still"),
        ],
        presets: [
            EffectPreset("Fine Stock", ["amount": 28, "size": 1.8, "roughness": 20, "color": 30]),
            EffectPreset("Fast Stock", ["amount": 80, "size": 3, "roughness": 60, "color": 45]),
            EffectPreset("Small Gauge", ["amount": 95, "size": 5.5, "roughness": 70, "color": 40]),
            EffectPreset("Silver", ["amount": 75, "size": 3, "roughness": 75, "color": 0, "everywhere": 35]),
        ],
        animated: true, showcase: ["amount": 120, "size": 8, "roughness": 60, "color": 45],
        shader: RetroKit.film + """
        float4 effect(FX fx, P p) {
          float3 g = grain(fx, p.size, p.roughness, filmFrame(fx, p.rate)), one = float3(g.x);
          // The picture itself is made of the grains, so fine edges break up a little.
          float4 c = fx.src(fx.uv + g.yz * (0.12 + 0.25 * p.roughness) * min(p.amount, 1.0) * p.size * fx.unit());
          float3 v = plain(c); float l = luma(v);
          v += mix(one, mix(one, g, 0.75), p.color) * p.amount * 0.26 * mix(grainy(l), 0.8, p.everywhere);
          return premul(saturate(v), c.a);
        }
        """)

    static let dustScratches = EffectDef(
        "dustScratches", "Dust & Scratches", .retro,
        about: "Lays dust, hairs and scratches of an old film print over the picture and leaves everything else as it is.",
        tags: ["dirt", "hair", "film", "old", "damage", "overlay", "specks", "scratched", "dirty film", "hairs", "lint", "scratches"],
        params: [
            .percent("amount", "Amount", 80, 0...100, "How clearly the dirt shows"),
            .percent("dust", "Dust", 45, 0...100, "How many specks"),
            .percent("hairs", "Hairs", 35, 0...100, "How often a hair lies on the film"),
            .percent("scratches", "Scratches", 40, 0...100, "How many scratches run through the picture"),
            .number("size", "Size", 2, 0.5...10, .times, "How large the dirt is", slider: 0.5...5),
            .choice("tone", "Tone", "both", [("light", "Light"), ("dark", "Dark"), ("both", "Both")], "Dirt on the negative is light, dirt on the print is dark"),
            .number("rate", "Rate", 18, 1...60, .fps, "How often the dust changes"),
        ],
        presets: [
            EffectPreset("A Few Specks", ["dust": 25, "hairs": 0, "scratches": 0, "size": 1.6, "tone": "light"]),
            EffectPreset("Dark Lint", ["dust": 85, "hairs": 100, "scratches": 0, "size": 3.5, "tone": "dark"]),
            EffectPreset("Scratched Print", ["dust": 35, "hairs": 10, "scratches": 90, "size": 2, "tone": "light"]),
            EffectPreset("Attic Find", ["amount": 100, "dust": 100, "hairs": 80, "scratches": 80, "size": 3]),
        ],
        animated: true, showcase: ["amount": 100, "dust": 100, "hairs": 100, "scratches": 80, "size": 4.5],
        shader: RetroKit.film + """
        float4 effect(FX fx, P p) {
          float n = filmFrame(fx, p.rate), s = p.size, light = 0.0, dark = 0.0; float2 line = scratches(fx, p.scratches, 0.8 * s, n);
          light = max(speck(fx, n, 40.0 * s, p.dust * 0.12, 0.7 * s), speck(fx, n + 0.3, 130.0 * s, p.dust * 0.45, 1.6 * s));
          dark = max(speck(fx, n + 0.5, 44.0 * s, p.dust * 0.12, 0.7 * s), speck(fx, n + 0.7, 120.0 * s, p.dust * 0.45, 1.6 * s));
          light = max(light, hair(fx, n, p.hairs * 0.5, 2.0 * s)); dark = max(dark, max(hair(fx, n + 0.4, p.hairs * 0.6, 2.0 * s), hair(fx, floor(n / 9.0) + 0.6, p.hairs * 0.6, 2.4 * s)));
          light = max(light, line.x); dark = max(dark, line.y);
          if (p.tone == 0) { light = max(light, dark); dark = 0.0; } else if (p.tone == 1) { dark = max(light, dark); light = 0.0; }
          float4 c = fx.src();
          c.rgb = mix(c.rgb, float3(0.05, 0.035, 0.03) * c.a, dark * p.amount);
          c.rgb = mix(c.rgb, float3(1.0, 0.98, 0.93) * c.a, light * p.amount);
          return c;
        }
        """)

    static let oldFilm = EffectDef(
        "oldFilm", "Old Film", .retro,
        about: "A film from the early days of cinema: tinted black and white, flicker, scratches, dust and a picture that dances in the gate.",
        tags: ["silent", "vintage", "1920s", "sepia", "black and white", "scratches", "antique", "projector", "flicker", "movie", "old movie", "silent movie", "slapstick", "hand-cranked", "1910s", "scratched", "vintage film"],
        params: [
            .percent("wear", "Wear", 60, 0...100, "How many scratches, specks and hairs the print has collected"),
            .choice("stock", "Stock", "sepia", [("bw", "Black & White"), ("sepia", "Sepia"), ("amber", "Amber Tint"), ("blue", "Night Blue"), ("faded", "Faded Color")], "The kind of film it was printed on"),
            .percent("flicker", "Flicker", 50, 0...100, "Uneven exposure from frame to frame"),
            .percent("shake", "Gate Weave", 50, 0...200, "How much the picture dances"),
            .percent("grain", "Grain", 45, 0...200, "Coarse silver grain that changes with every frame"),
            .percent("contrast", "Contrast", 60, 0...100, "Glowing whites and deep blacks"),
            .percent("vignette", "Dark Edges", 55, 0...100, "Light that falls off toward the corners"),
            .number("rate", "Frames a Second", 16, 4...60, .fps, "Old cameras took 16 to 18; more is smoother", slider: 8...30),
        ],
        presets: [
            EffectPreset("Silent Comedy", ["wear": 45, "stock": "bw", "flicker": 60, "shake": 70, "contrast": 75]),
            EffectPreset("Family Archive", ["wear": 25, "stock": "sepia", "flicker": 30, "shake": 35, "contrast": 35, "vignette": 65]),
            EffectPreset("Moonlight Scene", ["wear": 40, "stock": "blue", "flicker": 45, "contrast": 65]),
            EffectPreset("Lost Reel", ["wear": 100, "stock": "amber", "flicker": 95, "shake": 130, "grain": 110, "contrast": 85, "vignette": 80]),
            EffectPreset("Faded Print", ["wear": 45, "stock": "faded", "flicker": 25, "shake": 30, "grain": 45, "contrast": 20, "vignette": 30, "rate": 24]),
        ],
        passes: [.run("gate"), .blur(scale: 0.25) { _ in 26 }, .run("print")],
        memory: .frames { p, _, t in [RetroKit.hold(p["rate"], t)] },
        animated: true,
        shader: RetroKit.film + """
        // The film frame, wherever the claw left it. Now and then it misses a perforation.
        float4 gate(FX fx, P p) {
          float n = filmFrame(fx, p.rate); float2 w = weave(fx, n) * p.shake;
          if (hash11(n + 0.7) > 0.975) w.y += (hash11(n + 0.9) - 0.5) * 90.0 * p.shake;
          return fx.echo(0, fx.uv + w * fx.unit());
        }
        float4 print(FX fx, P p) {
          float n = filmFrame(fx, p.rate); float2 u = 1.3 * fx.unit();
          float4 c = fx.pass(0, fx.uv) * 0.4 + (fx.pass(0, fx.uv + float2(u.x, 0)) + fx.pass(0, fx.uv - float2(u.x, 0)) + fx.pass(0, fx.uv + float2(0, u.y)) + fx.pass(0, fx.uv - float2(0, u.y))) * 0.15;
          float a = c.a; float3 v = plain(c), soft = plain(fx.pass(1, fx.uv)), eye = float3(0.16, 0.56, 0.28); // early film hardly saw red
          if (p.stock < 4) { v = pow(dot(v, eye), 0.88); soft = pow(dot(soft, eye), 0.88); }

          // Exposure: every frame a little different, and not the same all over.
          float2 q = fx.centered();
          float wander = 0.55 * (hash11(n) - 0.5) + 0.45 * (vnoise(float2(fx.time * 2.3, 5.0)) - 0.5), patchy = vnoise(q * 1.7 + hash21(n) * 9.0) - 0.5;
          v *= 1.0 + p.flicker * (0.50 * wander + 0.45 * patchy);
          v = mix(v, blendScreen(v, soft * soft * 0.7), 0.25 + 0.75 * p.contrast);
          v = mix(v * 0.92 + 0.04, smoothstep(0.02, 0.94, v), p.contrast);
          float3 g = grain(fx, 3.6, 0.75, n);
          v += mix(float3(g.x), g, p.stock == 4 ? 0.35 : 0.0) * p.grain * 0.26 * grainy(luma(v));
          float2 e = fx.uv * 2.0 - 1.0; float edge_ = length(max(abs(e) - 0.35, 0.0) / 0.65);
          v *= 1.0 - p.vignette * (0.75 * smoothstep(0.35, 1.45, edge_) + 0.10 * patchy);

          // Dirt: scratches on the print are dark, on the negative light.
          float2 line = scratches(fx, p.wear * 0.85, 1.9, n);
          float light = max(line.x, max(speck(fx, n, 60.0, p.wear * 0.10, 1.2), speck(fx, n + 0.3, 210.0, p.wear * 0.32, 2.6)));
          float dark = max(max(line.y, hair(fx, n + 0.4, p.wear * 0.30, 3.6)), max(speck(fx, n + 0.5, 64.0, p.wear * 0.08, 1.2), max(speck(fx, n + 0.7, 230.0, p.wear * 0.30, 3.0), hair(fx, floor(n / 13.0) + 0.6, p.wear * 0.4, 4.2))));
          v = mix(mix(v, float3(0.03), dark * 0.85), float3(0.97), light * 0.8); v = saturate(v);

          // Toning colors the darks, tinting the lights.
          float l = v.x;
          if (p.stock == 1) v = mix(float3(0.075, 0.045, 0.025), float3(1.0, 0.93, 0.78), l) * mix(float3(1.0, 0.86, 0.68), float3(1.0), l);
          else if (p.stock == 2) v = l * float3(1.0, 0.76, 0.36) + 0.02;
          else if (p.stock == 3) v = mix(float3(0.01, 0.02, 0.07), float3(0.66, 0.86, 1.0), l) * mix(float3(0.45, 0.65, 1.0), float3(1.0), l * l);
          else if (p.stock == 4) v = float3(0.10, 0.045, 0.055) + saturateColor(v, 0.62) * float3(0.92, 0.80, 0.72);
          else v = mix(float3(0.025, 0.025, 0.03), float3(0.96, 0.96, 0.93), l);
          return premul(v, a);
        }
        """)
}
