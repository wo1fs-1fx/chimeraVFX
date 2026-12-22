import VFXCore

extension PrintEffects {
    static let barcodeLines = EffectDef(
        "barcodeLines", "Line Screen", .print,
        about: "Draws the picture with straight parallel lines that get thicker where it is dark: clean and graphic, for portraits, covers and title backgrounds.",
        tags: ["lines", "stripes", "barcode", "halftone", "graphic", "op art", "poster", "minimal", "line art", "barcodes", "striped", "stripe portrait", "album cover"],
        params: [
            .px("size", "Spacing", 13, 2...200, "From one line to the next", slider: 5...50),
            .angle("angle", "Angle", 0, "0 lies flat, 90 stands upright"),
            .percent("contrast", "Contrast", 50, 0...100, "How far thick and thin lines differ"),
            .percent("bend", "Bend", 35, 0...100, "Lines rise and sink with the light, which gives the picture depth"),
            .percent("thin", "Thinnest line", 4, 0...50, "In the brightest places; 0 lets lines end"),
            .percent("thick", "Thickest line", 88, 30...100, "In the darkest places"),
            .choice("color", "Colors", "two", [("two", "Ink and paper"), ("picture", "Picture on paper"), ("dark", "Picture on ink")], "Lines of one ink, or in the colors of the picture"),
            .color("ink", "Ink", "#15161C").when("color", "two", "dark"),
            .color("paper", "Paper", "#F6F2E9").when("color", "two", "picture"),
        ],
        presets: [
            EffectPreset("Barcode", ["angle": 90, "size": 11, "bend": 0, "contrast": 75]),
            EffectPreset("Record Sleeve", ["size": 18, "bend": 90, "ink": "#F4EDE0", "paper": "#101014"]),
            EffectPreset("Neon Lines", ["color": "dark", "size": 14, "thin": 6, "bend": 50, "ink": "#07070C"]),
            EffectPreset("Diagonal Red", ["angle": 45, "size": 10, "ink": "#D3202B", "bend": 0]),
        ],
        passes: [.blur(scale: 0.25) { _ in 120 }, .blur(scale: 0.5, input: -1) { max(2, $0["size"] * 0.55) }, .blur(scale: 0.25) { 10 + $0["size"] * 2 }, .run("effect")],
        showcase: ["size": 30, "bend": 60],
        shader: PrintMetal.shapes + """

        static float shade(FX fx, P p, int i, float2 uv) {
          float v = luma(evened(plain(fx.pass(i, uv)), luma(plain(fx.pass(0, uv))), 0.48, 0.6));
          return clamp((v - 0.5) * (1.0 + 1.8 * p.contrast) + 0.5, 0.0, 1.0);
        }

        float4 effect(FX fx, P p) {
          float2 across = float2(-sin(p.angle), cos(p.angle));
          float size = max(p.size, 2.0), lift = (shade(fx, p, 2, fx.uv) - 0.5) * p.bend * 2.4, y = dot(fx.pos - fx.size * 0.5, across) / size + lift;
          // Everything about a line is read at its own middle, so its sides stay smooth. `steep` keeps lines that crowd together from growing.
          float d = fract(y) - 0.5, steep = max(length(float2(dfdx(y), dfdy(y))), 1e-4);
          float2 uv = fx.uv - across * d * size * min(1.0, 1.0 / (steep * size)) / fx.size;
          bool light = luma(p.ink.rgb) > luma(p.paper.rgb), glow = p.color == 2; float v = shade(fx, p, 1, uv), dark = light || glow ? v : 1.0 - v;
          float wide = mix(p.thin, p.thick, dark), line = clamp((wide * 0.5 - abs(d)) / steep + 0.5, 0.0, 1.0) * smoothstep(0.0, 0.02, wide);
          line = mix(line, wide, smoothstep(0.34, 0.5, steep)); // lines too fine to draw turn into an even tint
          float4 s = fx.pass(1, uv); float3 c = plain(s), ink = p.ink.rgb, paper = p.paper.rgb;
          if (p.color == 1) ink = mix(c, saturateColor(c, 1.25), 0.8) * mix(1.0, 0.72, smoothstep(0.55, 1.0, luma(c)));
          if (glow) { paper = p.ink.rgb; ink = saturateColor(c / max(max3(c.r, c.g, c.b), 0.25), 1.15); }
          return premul(clamp(mix(paper, ink, line), 0.0, 1.0), fx.src().a);
        }
        """)

    static let engraving = EffectDef(
        "engraving", "Engraving", .print,
        about: "Fine lines cut in metal, as on banknotes and in old books: they bend around the shapes, swell in the shadows and cross each other in the darkest parts.",
        tags: ["banknote", "money", "etching", "hatching", "crosshatch", "lines", "book", "vintage", "illustration", "engraved", "dollar bill", "currency", "etched", "antique"],
        params: [
            .px("size", "Line spacing", 8.5, 3...60, "From one line to the next", slider: 4...24),
            .percent("follow", "Follow the shapes", 60, 0...100, "How strongly the lines bend around what is in the picture"),
            .percent("contrast", "Contrast", 40, 0...100, "Emptier lights and denser shadows"),
            .percent("cross", "Crossing lines", 65, 0...100, "A second and third set of lines in the shadows"),
            .percent("detail", "Detail", 60, 0...100, "Brings out edges and small things"),
            .angle("angle", "Angle", -25, "The way the lines run where there is no shape to follow"),
            .choice("color", "Colors", "ink", [("ink", "One ink"), ("picture", "From the picture")], "One ink, or lines in the colors of the picture"),
            .color("ink", "Ink", "#1B2B2A").when("color", "ink"),
            .color("paper", "Paper", "#F0EAD8"),
        ],
        presets: [
            EffectPreset("Banknote", ["ink": "#1F4A3B", "paper": "#E4EBD6", "size": 6.5, "follow": 85]),
            EffectPreset("Old Book", ["ink": "#2A211B", "paper": "#EFE3C8", "size": 8.5, "cross": 85]),
            EffectPreset("Night Plate", ["ink": "#EDE6D2", "paper": "#14171F", "size": 7]),
            EffectPreset("Colored Lines", ["color": "picture", "size": 9, "follow": 80, "paper": "#FBF7EE"]),
        ],
        passes: [.blur(scale: 0.25) { _ in 120 }, .blur(scale: 0.25, input: -1) { 14 + $0["size"] * 2.5 }, .blur(scale: 0.5, input: -1) { _ in 10 }, .run("effect")],
        showcase: ["size": 14],
        shader: PrintMetal.shapes + PrintMetal.paper + """

        // One set of lines: dark is how much ink it should put down here. The line gets that share of its width, tapers off and never quite fills up.
        static float lines(float y, float dark, float2 q, float set) {
          // Each line is cut by hand: a little uneven.
          float d = abs(fract(y) - 0.5), steep = max(length(float2(dfdx(y), dfdy(y))), 1e-4), id = floor(y);
          float wide = dark * 0.94 * (0.90 + 0.22 * vnoise(float2(id * 3.7 + set * 50.0, dot(q, float2(0.9, 0.7)) * 0.02)));
          wide *= smoothstep(0.02, 0.09, dark);
          return mix(clamp((wide * 0.5 - d) / steep + 0.5, 0.0, 1.0) * smoothstep(0.0, 0.05, wide), wide, smoothstep(0.36, 0.52, steep));
        }

        float4 effect(FX fx, P p) {
          float2 q = fx.pos / fx.px; float4 s = fx.src();
          float wide = luma(plain(fx.pass(0, fx.uv))), near = luma(plain(fx.pass(2, fx.uv))), l = luma(plain(s));
          float v = luma(evened(float3(clamp(l + (l - near) * p.detail * 1.6, 0.0, 1.0)), wide, 0.50, 0.65));
          v = clamp((v - 0.5) * (1.0 + 1.5 * p.contrast) + 0.5, 0.0, 1.0);
          float form = luma(evened(plain(fx.pass(1, fx.uv)), wide, 0.50, 0.5)); bool light = luma(p.ink.rgb) > luma(p.paper.rgb);
          float dark = light ? v : 1.0 - v;
          // Bright and dark push the lines apart in opposite ways, so they run over the picture as over a relief.
          float2 c = fx.pos - fx.size * 0.5;
          float size = max(p.size, 2.0), push = (form - 0.5) * p.follow * 52.0 * fx.px / size,
              wave = (vnoise(q * 0.0028) - 0.5) * 70.0 * fx.px / size * p.follow;
          float2 a = float2(-sin(p.angle), cos(p.angle)), b = turn(a, 1.02), e = turn(a, -0.80);
          dark = max(dark, 0.13 * smoothstep(0.0, 0.05, dark)); // even bright parts keep a hairline
          // What the sets leave free is multiplied, which also holds for tints of lines too fine to be drawn.
          float open_ = 1.0 - lines(dot(c, a) / size + push + wave, 0.86 * smoothstep(-0.05, 1.05, dark), q, 0.0);
          open_ *= 1.0 - lines(dot(c, b) / size - push * 0.6 + wave, smoothstep(0.52, 1.10, dark) * 0.74 * p.cross, q, 1.0);
          open_ *= 1.0 - lines(dot(c, e) / (size * 0.9) + push * 0.5, smoothstep(0.78, 1.15, dark) * 0.7 * p.cross, q, 2.0);
          float ink = 1.0 - open_;
          float3 color = plain(s),
              tone = p.color == 1 ? saturateColor(color, 1.35) * (0.35 + 0.35 * smoothstep(0.0, 0.7, luma(color)))
                  / max(luma(color) * 0.6 + 0.35, 0.3) : p.ink.rgb;
          float3 paper = p.paper.rgb * (1.0 + 0.045 * paperGrain(q));
          return premul(clamp(mix(paper, tone, ink * (0.95 + 0.05 * vnoise(q * 0.6))), 0.0, 1.0), s.a);
        }
        """)
}
