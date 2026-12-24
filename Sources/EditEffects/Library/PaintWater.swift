import EditCore

extension PaintEffects {
    static let watercolor = EffectDef(
        "watercolor", "Watercolor", .paint,
        about: "Paints the picture in transparent washes on rough paper: dark pigment edges, colors that bleed into each other, white paper around it.",
        tags: ["painting", "watercolour", "aquarelle", "wash", "paper", "soft", "wet", "hand painted", "children's book"],
        params: [
            .px("size", "Wash Size", 40, 8...200, "How large and simple the patches of color are", slider: 10...110),
            .percent("pigment", "Pigment", 52, 0...100, "From pale tints to rich color"),
            .integer("layers", "Layers", 5, 2...12, "How many tones are laid over each other"),
            .percent("edges", "Dark Edges", 55, 0...100, "Pigment that gathers where a wash dries"),
            .percent("bleed", "Bleeding", 45, 0...100, "Wet places where colors run into each other"),
            .percent("grain", "Granulation", 50, 0...100, "Pigment that settles in the hollows of the paper"),
            .px("border", "White Border", 46, 0...400, "Paper left bare around the painting", slider: 0...160),
            .color("paper", "Paper", "#FBF8F0", "The sheet that shines through thin paint and stays bare around it"),
            .seed(),
        ],
        presets: [
            EffectPreset("Loose and Wet", ["size": 56, "layers": 4, "edges": 45, "bleed": 85, "border": 90]),
            EffectPreset("Botanical", ["size": 18, "layers": 8, "edges": 60, "bleed": 10, "grain": 35, "border": 0]),
            EffectPreset("Pale Morning", ["size": 50, "pigment": 15, "edges": 70, "bleed": 60, "border": 70]),
            EffectPreset("Storybook", ["size": 26, "pigment": 95, "layers": 5, "edges": 75, "bleed": 25]),
        ],
        passes: [
            .run("tensor", scale: 0.5),
            .blur(scale: 0.5) { $0["size"] * 0.3 + 4 },
            .blur(scale: 0.5, input: -1) { $0["size"] * 0.07 },
            .run("field", scale: 0.5),
            .run("washes", scale: 0.5),
            .blur(scale: 0.5) { _ in 11 },
            .blur(scale: 0.25, input: 4) { $0["size"] * 0.9 + 16 },
            .run("paint"),
        ],
        shader: PaintKit.flow + PaintKit.calm + PaintKit.areas + PaintKit.paper + """
        float4 tensor(FX fx, P p) { return tensorAt(fx, fx.uv, 1.5); }
        // w: the power that lightens a dark picture. Watercolor has no black, and its white is the paper.
        float4 field(FX fx, P p) {
          float3 t = fx.pass(1, fx.uv).xyz;
          return float4(flowField(t, t, float2(1, 0), 1.0).xyz, lift(glance(fx, 2, int2(8, 6)), 0.68, 0.46));
        }
        // Patches of color with wavering outlines, in a few tones. w: 1 where the picture is.
        float4 washes(FX fx, P p) {
          FX at = fx; at.uv += hand(fx.pos / fx.px, float(p.seed)) * 7.0 * fx.unit();
          float4 c = calmColor(at, fx.passT[2], fx.pass(3, at.uv), max(p.size * 0.42, 1.5 * fx.px), 160.0);
          return premul(c.rgb, step(0.0001, c.a));
        }
        float4 paint(FX fx, P p) {
          float2 q = fx.pos / fx.px + float(p.seed) * 191.0;
          float4 dry = fx.pass(4, fx.uv), near = fx.pass(5, fx.uv), wide = fx.pass(6, fx.uv);
          float cloud = fbm(q / 210.0, 5), wet = p.bleed * smoothstep(0.40, 0.62, fbm(q / 340.0 + 8.3, 3) + 0.35 * (p.bleed - 0.5));
          float3 c = mix(crisp(fx, 4, fx.uv), plain(wide), 0.85 * wet);
          // Tones are laid down one over the other; each ends in an uneven line.
          float3 lab = lifted(rgb2oklab(c), fx.pass(3, fx.uv).w);
          float n = float(p.layers), level = lab.x * n + (cloud - 0.5) * 0.6 + 0.35, t = fract(level), slope = max(fwidth(level), 0.004);
          float step_ = smoothstep(0.0, max(0.06, slope * 1.5 + wet * 0.6), t);
          float tone = (floor(level) - 1.0 + step_ + 0.5) / n;
          lab.x = mix(lab.x, tone, 0.58);
          // Where a tone ends, on its dark side, pigment has gathered.
          float rim = exp(-(1.0 - t) / slope * 0.28 / fx.px) * step(level, n - 0.3);
          float gathered = luma(plain(near)) - luma(plain(dry));
          float edges = p.edges * (1.0 - 0.85 * wet);
          float density = mix(0.62, 1.5, p.pigment) * (1.0 + edges * (0.55 * rim + 5.0 * max(gathered, 0.0) - 3.5 * max(-gathered, 0.0)));
          // Clouds in the wash, and lines where water ran back into it.
          float ran = abs(fbm(q / 300.0 + 41.0, 4) - 0.5);
          density *= 0.72 + 0.62 * cloud + 0.30 * edges * exp(-ran * 150.0);
          float hollow = 1.0 - tooth(q, fx.px), dust = vnoise(q / max(1.6, 1.6 / fx.px));
          density *= 1.0 + p.grain * (0.95 * (hollow - 0.5) + 0.4 * (dust - 0.5) * hollow);
          lab.yz *= 1.0 + 0.45 * p.pigment;
          // Highlights stay paper; darks keep some color.
          lab.x = lab.x > 0.0 ? 0.20 + 0.80 * lab.x : 0.20;
          lab.x = mix(lab.x, 1.0, smoothstep(0.86, 0.97, lab.x));
          float3 ink = clamp(oklab2rgb(lab), 0.02, 1.0);
          // The brush stops short of the edges of the sheet, unless this is a cutout or a title.
          float sheet_ = p.border > 0.0 ? min(min(fx.src(float2(0.01)).a, fx.src(float2(0.99)).a), min(fx.src(float2(0.01, 0.99)).a, fx.src(float2(0.99, 0.01)).a)) : 0.0;
          bool bordered = sheet_ > 0.5;
          // Left and right the strokes end one by one, some of them dry; above and below a wash ends in one wavering line.
          float2 d = min(fx.pos, fx.size - fx.pos) / fx.px; float wide_ = p.border / fx.px, stroke = 0.80 * smoothstep(0.1, 0.9, vnoise(float2(q.y / 34.0, q.x / 300.0))) + 0.20 * vnoise(float2(q.y / 5.0, q.x / 90.0 + 7.0));
          float2 margin = wide_ * (1.0 + 0.75 * float2(bumps(q / 210.0 + 3.0), bumps(q / 240.0 + 11.0)) + 0.18 * bumps(q / 37.0)); margin.x += (stroke - 0.5) * min(wide_ * 1.2, 80.0);
          float side = min(d.x - margin.x, d.y - margin.y), dry_ = smoothstep(0.35, 0.8, vnoise(float2(q.x / 120.0, q.y / 5.0))) * smoothstep(0.35, 0.65, tooth(q * float2(0.6, 1.3), fx.px)) * exp(-max(d.x - margin.x, 0.0) / (0.4 * wide_ + 1.0));
          float inside = bordered ? smoothstep(-1.2, 1.2, side) * (1.0 - 0.85 * dry_) : 1.0;
          density *= inside * (1.0 + (bordered ? 0.35 * p.edges * exp(-max(side, 0.0) / 4.0) : 0.0));
          float3 sheet = p.paper.rgb * (1.0 - 0.09 * p.grain * hollow * hollow);
          float2 rough = hand(fx.pos / fx.px * 3.0, 2.0) * 3.0;
          return premul(sheet * exp(log(ink) * max(density, 0.0)), fx.src(fx.uv + rough * fx.unit()).a);
        }
        """)

    static let gouache = EffectDef(
        "gouache", "Poster Paint", .paint,
        about: "Simplifies the picture into flat, matte shapes of opaque color with soft brushed edges, like a vintage poster or a picture book.",
        tags: ["gouache", "flat", "poster", "matte", "illustration", "simplify", "tempera", "hand painted", "children's book"],
        params: [
            .px("size", "Shape Size", 34, 6...160, "Smaller things than this melt into their surroundings", slider: 8...90),
            .integer("tones", "Tones", 6, 2...16, "How many steps from dark to light"),
            .percent("soft", "Soft Edges", 30, 0...100, "How gently one tone runs into the next"),
            .percent("brush", "Brush Marks", 45, 0...100, "Streaks of the brush in the paint and along the edges"),
            .percent("color", "Color", 40, -100...100, "Stronger or quieter color"),
            .percent("chalky", "Chalky", 35, 0...100, "Lifts the darks and dries the paint, for a faded print look"),
        ],
        presets: [
            EffectPreset("Travel Poster", ["size": 46, "tones": 5, "soft": 10, "brush": 25, "color": 60, "chalky": 45]),
            EffectPreset("Picture Book", ["size": 24, "tones": 8, "soft": 45, "brush": 70, "color": 25]),
            EffectPreset("Bold Shapes", ["size": 90, "tones": 4, "soft": 15, "brush": 50, "color": 75, "chalky": 10]),
            EffectPreset("Faded", ["tones": 6, "brush": 60, "color": -25, "chalky": 90]),
        ],
        passes: [
            .run("tensor", scale: 0.5),
            .blur(scale: 0.5) { $0["size"] * 0.3 + 4 },
            .blur(scale: 0.5, input: -1) { $0["size"] * 0.06 },
            .run("field", scale: 0.5),
            .run("shapes", scale: 0.5, input: 2, times: { _ in 2 }),
            .run("paint"),
        ],
        shader: PaintKit.flow + PaintKit.calm + PaintKit.areas + PaintKit.paper + """
        float4 tensor(FX fx, P p) { return tensorAt(fx, fx.uv, 1.5); }
        // w: the power that lightens a dark picture a little.
        float4 field(FX fx, P p) {
          float3 t = fx.pass(1, fx.uv).xyz;
          return float4(flowField(t, t, float2(1, 0), 1.0).xyz, lift(glance(fx, 2, int2(8, 6)), 0.55, 0.7));
        }
        // Twice, so that the areas get really flat.
        float4 shapes(FX fx, P p) {
          FX at = fx;
          if (fx.iter == 0) at.uv += hand(fx.pos / fx.px, 4.0) * 4.0 * fx.unit();
          float4 c = calmColor(at, fx.prevT, fx.pass(3, at.uv), max(p.size * 0.42, 1.5 * fx.px), 220.0);
          return premul(c.rgb, step(0.0001, c.a));
        }
        float4 paint(FX fx, P p) {
          float2 q = fx.pos / fx.px;
          // Long, slightly bent marks of the brush.
          float2 m = turn(q, 0.35); m.y += 90.0 * vnoise(m / 260.0);
          float s = max(1.0, 0.8 / fx.px), mark = 0.55 * vnoise(float2(m.x / 90.0, m.y / (4.2 * s))) + 0.45 * vnoise(float2(m.x / 40.0 + 9.0, m.y / (1.9 * s)));
          float2 drag = float2(cos(0.35), -sin(0.35)) * (mark - 0.5) * 16.0 * p.brush;
          float3 lab = lifted(rgb2oklab(crisp(fx, 4, fx.uv + drag * fx.unit())), fx.pass(3, fx.uv).w);
          float n = float(p.tones), level = lab.x * n + (mark - 0.5) * 0.35 * p.brush + (vnoise(q / 150.0) - 0.5) * 0.3, slope = max(fwidth(level), 1e-4);
          float k = max(slope * 0.75, 0.02 + 0.48 * p.soft), tone = (floor(level) + smoothstep(0.5 - k, 0.5 + k, fract(level))) / n;
          lab.x = mix(lab.x, tone, 0.85);
          // Few hues: near ones are drawn together.
          float chroma = length(lab.yz), hue = atan2(lab.z, lab.y) / TAU * 20.0, near_ = (round(hue) + 0.6 * (hue - round(hue))) / 20.0 * TAU;
          lab.yz = float2(cos(near_), sin(near_)) * chroma * (1.0 + 0.8 * p.color);
          lab.x += (mark - 0.5) * 0.07 * p.brush * (0.5 + lab.x) + (tooth(q, fx.px) - 0.5) * (0.02 + 0.05 * p.chalky);
          lab.x = mix(lab.x, 0.26 + 0.68 * lab.x, p.chalky); lab.yz *= 1.0 - 0.18 * p.chalky;
          return premul(clamp(oklab2rgb(lab), 0.0, 1.0), fx.src(fx.uv + drag * 0.5 * fx.unit()).a);
        }
        """)
}
