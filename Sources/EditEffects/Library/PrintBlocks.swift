import EditCore

extension PrintEffects {
    static let blockPrint = EffectDef(
        "blockPrint", "Block Print", .print,
        about: "A print from a hand-carved linoleum or wood block: solid ink, bold shapes and tapered gouge marks that follow the forms, with ridges left standing in the cleared parts.",
        tags: ["linocut", "woodcut", "carved", "relief print", "handmade", "folk", "ink", "stamp", "illustration", "lino print", "wood carving", "rough", "old book", "letterpress"],
        params: [
            .percent("cut", "Cut Marks", 65, 0...100, "How much shading is carved into lines instead of plain shapes"),
            .percent("balance", "Cut Away", 50, 0...100, "How much of the block is carved off, so how much paper shows"),
            .px("size", "Gouge Width", 8, 3...60, "Wide gouges leave big, simple strokes", slider: 4...24),
            .percent("chatter", "Leftover Ridges", 45, 0...100, "Slivers of ink in the cleared parts, where the gouge left some material standing"),
            .percent("salt", "Uneven Ink", 45, 0...100, "Specks of paper in the ink and a mottled roll of color"),
            .color("ink", "Ink", "#1A1B22"),
            .toggle("two", "Second Block", true, "A color printed under the first, in everything but the lights"),
            .color("second", "Second Color", "#E2683C").when("two", "true"),
            .color("paper", "Paper", "#F3ECDD"),
            .seed(),
        ],
        presets: [
            EffectPreset("Black Block", ["two": false, "cut": 75]),
            EffectPreset("Blue Harbor", ["ink": "#14304F", "second": "#7FB7BE", "size": 10]),
            EffectPreset("Folk Tale", ["ink": "#7A1F1C", "second": "#E9B44C", "size": 13, "chatter": 70]),
            EffectPreset("Bold Shapes", ["cut": 15, "size": 14, "chatter": 60, "balance": 45]),
        ],
        passes: [
            .blur(scale: 0.25) { _ in 120 }, .blur(scale: 0.5, input: -1) { max(2.5, $0["size"] * 0.45) },
            .run("slopes", scale: 0.5), .blur(scale: 0.25) { 14 + $0["size"] * 2.2 }, .run("way", scale: 0.25), .run("carve"), .run("effect"),
        ],
        shader: PrintMetal.shapes + PrintMetal.paper + """

        float4 slopes(FX fx, P p) { return slopes2(fx); }
        float4 way(FX fx, P p) {
          float a = 0.35 + 2.4 * (vnoise(fx.pos / fx.px * 0.0035 + float(p.seed)) - 0.5); return flow(fx.prev(), float2(cos(a), sin(a)));
        }

        // r: how high the first block still stands here, g: the second one. Both are cut where a value passes the middle.
        float4 carve(FX fx, P p) {
          float size = p.size / fx.px, seed = float(p.seed) * 3.7, sharp = luma(evened(fx, fx.uv, 0, 0.53, 0.75)),
              smooth_ = luma(evened(plain(fx.pass(1, fx.uv)), luma(plain(fx.pass(0, fx.uv))), 0.53, 0.75));
          float v = clamp((mix(sharp, smooth_, 0.6) - 0.5) * 1.35 + 0.5 + (p.balance - 0.5) * 0.7, -0.2, 1.2);
          // A gouge goes with the form, wider where more light is wanted. Streaks of noise along the flow are the lines it leaves.
          float s = streaks(fx, 4, size * 0.64, size * 11.0, seed), mark = clamp((s - 0.5) * 1.25, -0.5, 0.5);
          float first = v + mark * p.cut * 1.05 * smoothstep(-0.05, 0.22, v), left = smoothstep(0.75, 1.05, v) * p.chatter;
          first = min(first, mix(2.0, 0.5 + (0.86 - s - 0.30 * left) * 2.4, step(0.02, left))); // ridges in the cleared parts
          float t = streaks(fx, 4, size * 0.85, size * 11.0, seed + 31.0), second = v - 0.30 + (t - 0.5) * p.cut * 0.7;
          return float4(first, second, s, 1.0);
        }

        float4 effect(FX fx, P p) {
          float2 q = fx.pos / fx.px; float4 h = fx.pass(5, fx.uv), src = fx.src(); float rough = (vnoise(q * 0.55) - 0.5) * 0.10;
          float a = h.r + rough, first = clamp(0.5 - (a - 0.5) / max(fwidth(a), 0.02), 0.0, 1.0); float2 slip = fx.unit() * float2(2.5, -1.8);
          float b = fx.pass(5, fx.uv + slip).g + rough, second = p.two ? clamp(0.5 - (b - 0.5) / max(fwidth(b), 0.02), 0.0, 1.0) : 0.0;
          // Ink from a roller: a fine orange-peel pattern, bare specks, and a darker rim where it was squeezed out.
          float3 paper = p.paper.rgb * (1.0 + 0.05 * paperGrain(q)) * (1.0 - 0.05 * fibers(q, 38.0, 3.0));
          float dry = thinInk(q, p.salt), peel = vnoise(q * 0.36) * 0.6 + vnoise(q * 0.8) * 0.4, dry2 = thinInk(q + 700.0, p.salt);
          float rim = smoothstep(0.34, 0.49, a) * first;
          float body = first * (1.0 - 0.80 * dry) * (1.0 - p.salt * 0.14 * smoothstep(0.35, 0.75, peel) * (1.0 - rim));
          float3 c = mix(paper, p.second.rgb * mix(float3(1.0), paper, 0.35), second * (1.0 - 0.85 * dry2) * (0.93 - 0.10 * p.salt * peel));
          c = mix(c, p.ink.rgb * mix(1.0, 0.86, rim), body * 0.97);
          return premul(clamp(c, 0.0, 1.0), src.a);
        }
        """)

    static let stamp = EffectDef(
        "stamp", "Rubber Stamp", .print,
        about: "One color of ink pressed on with a rubber stamp: blotchy, dark along the edges and rough, for titles, logos and people as well as whole pictures.",
        tags: ["ink", "stamped", "approved", "postmark", "seal", "distressed", "logo", "title", "one color", "ink stamp", "passport", "grunge", "denied", "wax", "letterpress"],
        params: [
            .percent("inking", "Ink", 65, 0...100, "How evenly and fully the ink took"),
            .choice("parts", "Inked Parts", "dark", [("dark", "Dark Parts"), ("bright", "Bright Parts"), ("all", "Everything")], "“Everything” inks the whole shape, for titles and logos"),
            .percent("balance", "Amount of Ink", 50, 0...100, "How much of the picture is inked").when("parts", "dark", "bright"),
            .percent("grain", "Shading", 45, 0...100, "Speckled half-tones between ink and paper").when("parts", "dark", "bright"),
            .percent("rough", "Rough Edges", 45, 0...100, "Frayed outlines, where the rubber didn't press evenly"),
            .color("color", "Ink Color", "#B4232C"),
            .choice("on", "Stamped On", "paper", [("paper", "Paper"), ("clear", "Nothing")], "“Nothing” leaves only the ink, to lie over other clips"),
            .color("paper", "Paper", "#F1E9D9").when("on", "paper"),
            .seed(),
        ],
        presets: [
            EffectPreset("Post Office", ["color": "#2C3E86", "inking": 50, "rough": 55]),
            EffectPreset("Title Stamp", ["parts": "all", "on": "clear", "inking": 45, "rough": 60]),
            EffectPreset("Clean Black", ["color": "#17171A", "inking": 92, "grain": 25, "rough": 20]),
            EffectPreset("Almost Dry", ["inking": 12, "rough": 80, "grain": 60, "color": "#3F6B4F"]),
        ],
        passes: [.blur(scale: 0.25) { _ in 120 }, .blur(scale: 0.5, input: -1) { _ in 3.5 }, .run("press"), .blur(scale: 0.5) { _ in 11 }, .run("effect")],
        stage: .title,
        shader: PrintMetal.shapes + PrintMetal.paper + PrintMetal.decay + """

        static float2 place(FX fx, P p) { return fx.pos / fx.px + hash21(float(p.seed) * 2.1 + 0.6) * 2000.0; }

        // Where the rubber touches: 0 or 1, with a rough edge.
        float4 press(FX fx, P p) {
          float2 q = place(fx, p); float4 s = fx.pass(1, fx.uv); float2 wob = float2(vnoise(q * 0.16), vnoise(q * 0.16 + 40.0)) - 0.5;
          wob += 0.6 * (float2(vnoise(q * 0.5), vnoise(q * 0.5 + 9.0)) - 0.5);
          s = fx.pass(1, fx.uv + wob * p.rough * 5.0 * fx.unit()); float shape = clamp((s.a - 0.5) * 3.0 + 0.5, 0.0, 1.0), on = shape;
          if (p.parts != 2) {
            float v = luma(evened(plain(s), luma(plain(fx.pass(0, fx.uv))), 0.5, 0.65)), dark = p.parts == 0 ? 1.0 - v : v;
            float grain = (grit(q * 0.42, 2) - 0.5) * 1.1;
            dark = (dark - 0.5) * (2.6 - 1.2 * p.grain) + p.balance + 0.04 + grain * p.grain * 0.85;
            on = min(shape, clamp((dark - 0.5) / max(fwidth(dark), 0.12) + 0.5, 0.0, 1.0));
          }
          return float4(on, s.a, 0.0, 1.0);
        }

        float4 effect(FX fx, P p) {
          float2 q = place(fx, p); float on = fx.pass(2, fx.uv).r, near = fx.pass(3, fx.uv).r, less = 1.0 - p.inking;
          // The hand never presses evenly: one side is lighter, and there only the high spots of the paper took ink.
          // What was squeezed out sits at the edges.
          float2 lean = hash21(float(p.seed) + 4.0) - 0.5;
          float press_ = clamp(fbm(q * 0.0042 + 3.0, 3) * 1.5 - 0.25 + dot(fx.uv - 0.5, lean) * 1.1, 0.0, 1.0), tooth = grit(q * 0.21, 3),
              blot = grit(q * 0.036 + 50.0, 5), rim = on * smoothstep(0.97, 0.50, near);
          float thin = 1.0 - exp(-1.6 * less * (1.45 - 1.25 * press_)), gap = tooth * 0.45 + blot * 0.55,
              holes = smoothstep(0.745 - 0.32 * thin, 0.775 - 0.31 * thin, gap) * step(0.001, less);
          float ink = on * (1.0 - holes * (1.0 - 0.55 * rim)) * (1.0 - less
              * (0.42 * smoothstep(0.32, 0.70, grit(q * 0.013 + 8.0, 5) + 0.25 * (tooth - 0.5)) + 0.25 * (1.0 - press_)) * (1.0 - 0.9 * rim));
          // A trace of ink beside the shapes, from the rubber around them.
          float dirt = (1.0 - on) * smoothstep(0.02, 0.35, near) * smoothstep(0.60, 0.70, tooth) * 0.30 * p.rough;
          ink = clamp(max(ink, dirt), 0.0, 1.0);
          float3 color = p.color.rgb * (1.0 - 0.30 * rim); float base = p.on == 0 ? fx.src().a : 0.0;
          float3 paper = p.paper.rgb * (1.0 + 0.05 * paperGrain(q)) * (1.0 - 0.06 * fibers(q, 36.0, 6.0));
          float4 sheet = premul(paper, base), print = premul(mix(color, color * paper, base * 0.35), ink); return over(print, sheet);
        }
        """)
}
