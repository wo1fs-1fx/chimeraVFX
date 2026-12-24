import EditCore

/// Pictures reduced to their relief, their outlines or their flat colors.
extension StylizeEffects {
    static let emboss = EffectDef(
        "emboss", "Emboss", .stylize,
        about: "Presses the picture into stone, metal or its own colors as a relief that is lit from one side.",
        tags: ["relief", "stamp", "coin", "carved", "engraved", "raised", "plaster", "metal", "3d"],
        params: [
            .percent("depth", "Depth", 55, 0...100, "How far the shapes stand out"),
            .px("size", "Roundness", 4, 0.5...40, "Small keeps every hair, large only the big forms", slider: 1...20),
            .choice("material", "Material", "stone", [("stone", "Stone"), ("metal", "Metal"), ("own", "The Picture's Colors")],
                    "What the relief is made of: matte stone, shiny metal, or the picture itself"),
            .angle("light", "Light", -125, "Where the light comes from; -90 is above"),
            .percent("shine", "Shine", 35, 0...100, "How polished the surface is"),
            .color("tint", "Color", "#9A9AA0", "The color of the stone or metal").when("material", "stone", "metal"),
        ],
        presets: [
            EffectPreset("Color Relief", ["material": "own", "depth": 60, "size": 3]),
            EffectPreset("Bronze Plaque", ["material": "metal", "tint": "#B97F42", "size": 7, "depth": 70, "shine": 60]),
            EffectPreset("Silver Coin", ["material": "metal", "tint": "#B9BEC8", "size": 6, "shine": 55, "depth": 45]),
            EffectPreset("White Plaster", ["tint": "#E6E1D8", "size": 9, "depth": 80, "shine": 5]),
        ],
        passes: [.blur { $0["size"] }, .blur(scale: 0.5, input: -1) { $0["size"] * 4 + 3 }, .blur(scale: 0.25, input: -1) { $0["size"] * 14 + 12 }, .run("effect")],
        shader: PaintKit.relief + """
        // Bright is high. Cutouts and titles stand out from what is behind them.
        static float high(FX fx, int i, float2 at) { float4 c = fx.pass(i, at / fx.size); return luma(c.rgb) + 0.6 * c.a; }
        // The slope of one of the blurred pictures, as strong for a wide blur as for a fine one.
        static float2 slope(FX fx, int i, float reach) {
          float e = max(reach, 0.75); float2 x = float2(e, 0.0);
          return float2(high(fx, i, fx.pos + x.xy) - high(fx, i, fx.pos - x.xy), high(fx, i, fx.pos + x.yx) - high(fx, i, fx.pos - x.yx));
        }
        float4 effect(FX fx, P p) {
          // Fine lines, forms and large masses together make a relief that looks modeled by hand.
          float2 g = slope(fx, 0, p.size * 0.5) * 2.4 + slope(fx, 1, p.size * 2.0) * 1.5 + slope(fx, 2, p.size * 7.0) * 0.8;
          g *= p.depth * 2.2; g /= 1.0 + 0.35 * length(g);
          float3 n = normalize(float3(-g, 1.0)); float2 light = gloss(n, lightFrom(p.light, 0.95), 24.0);
          // Hollows get less light.
          float hollow = clamp(1.0 + p.depth * 1.3 * (high(fx, 0, fx.pos) - 0.45 * high(fx, 1, fx.pos) - 0.55 * high(fx, 2, fx.pos)), 0.45, 1.35);
          float4 c = fx.src(); float3 rgb;
          if (p.material == 1) {
            // Metal mirrors a bright window on the side of the light and the dark room everywhere else.
            float s = dot(n.xy, float2(cos(p.light), sin(p.light))), window = smoothstep(0.10, 0.42, s) * smoothstep(0.95, 0.60, s), m = 0.55 + 0.75 * s + 0.16 * p.shine * sin(s * 11.0 + n.y * 3.0) + 0.60 * p.shine * window;
            rgb = p.tint.rgb * max(m, 0.03) * hollow; rgb += (0.35 + 0.65 * p.tint.rgb) * p.shine * (light.y * 0.8 + 0.25 * window);
          } else {
            rgb = (p.material == 0 ? p.tint.rgb * 0.92 : plain(c)) * (0.12 + 0.88 * max(light.x, 0.0)) * hollow + light.y * p.shine * 0.55;
            if (p.material == 0) rgb *= 1.0 + 0.05 * (vnoise(fx.pos / max(1.7 * fx.px, 1.0)) - 0.5);
          }
          // Highlights get brighter ever more slowly, so that they keep their shape.
          rgb = mix(rgb, 1.0 - 0.3 * exp((0.7 - rgb) / 0.3), step(0.7, rgb));
          return premul(clamp(rgb, 0.0, 1.0), c.a);
        }
        """)

    static let findEdges = EffectDef(
        "findEdges", "Find Edges", .stylize,
        about: "Traces the outlines of everything in the picture as clean lines, thin or thick, on black, white or over the picture.",
        tags: ["edge detection", "outline", "line drawing", "contour", "lines", "line art", "glowing edges", "neon", "sketch", "trace", "blueprint", "wire", "coloring book"],
        params: [
            .px("thickness", "Thickness", 3, 0.5...30, "How thick the lines are", slider: 1...14),
            .percent("detail", "Detail", 62, 0...100, "How faint an edge still gets a line"),
            .px("smooth_", "Simplify", 3, 1...30, "Leaves out texture and small things", slider: 1...16),
            .choice("ground", "Background", "black", [("black", "Black"), ("white", "White"), ("picture", "The Picture"), ("clear", "Clear")],
                    "What the lines are drawn on; Clear leaves only the lines, to lay over something else"),
            .choice("colors", "Line Color", "picture", [("picture", "The Picture's"), ("own", "One Color"), ("rainbow", "By Direction")], "By Direction gives every slant another color"),
            .color("ink", "Color", "#5CE1FF", "One color for all lines").when("colors", "own"),
            .percent("glow", "Glow", 25, 0...100, "Light around the lines"),
        ],
        presets: [
            EffectPreset("Pencil Thin", ["thickness": 1.4, "detail": 75, "ground": "white", "colors": "own", "ink": "#22242C", "glow": 0]),
            EffectPreset("Coloring Book", ["thickness": 5, "detail": 48, "smooth_": 8, "ground": "white", "colors": "own", "ink": "#101014", "glow": 0]),
            EffectPreset("Neon Sign", ["thickness": 5, "glow": 85, "smooth_": 4, "detail": 52]),
            EffectPreset("Rainbow", ["colors": "rainbow", "glow": 45, "thickness": 3.5]),
            EffectPreset("Highlighted", ["ground": "picture", "colors": "own", "ink": "#FFF36B", "thickness": 4, "glow": 50, "detail": 40]),
            EffectPreset("Cold Light", ["colors": "own", "ink": "#BFE0FF", "thickness": 2, "glow": 40, "detail": 65]),
        ],
        passes: [
            .blur(input: -1) { $0["smooth_"] * 0.9 }, .run("change"), .blur(scale: 0.5) { max($0["thickness"] * 0.7, $0["smooth_"] * 0.6 + 1.5) }, .run("joined"), .run("lines"),
            .blur(scale: 0.5) { _ in 14 }, .blur(scale: 0.25, input: 4) { _ in 70 }, .run("show"),
        ],
        showcase: ["thickness": 8, "glow": 60],
        shader: PaintKit.flow + rims + """
        // How strongly the picture changes here, and which way (as a tensor).
        float4 change(FX fx, P p) {
          float2 e = max(0.7 * fx.unit(), fx.texel()); float4 a = fx.prev(fx.uv + float2(e.x, 0)) - fx.prev(fx.uv - float2(e.x, 0)), b = fx.prev(fx.uv + float2(0, e.y)) - fx.prev(fx.uv - float2(0, e.y));
          // A small picture looks further, where there is more change: its edges would all count for more.
          float2 g = pow(fx.unit() / e, 1.25); float3 t = float3(dot(a, a), dot(b, b), dot(a, b)) * g.x; return float4(t / sqrt(t.x + t.y + 1e-5), sqrt(t.x + t.y));
        }
        static float2 along(FX fx, float2 pos) { float3 t = fx.pass(2, pos / fx.size).xyz; return halfAngle(float2(t.y - t.x + 1e-6, -2.0 * t.z)); }
        // The same, averaged along the edges, so that broken ones join. Where everything around is busy, it counts for less: that is texture, not an outline.
        float4 joined(FX fx, P p) {
          float h = max(1.0, 0.45 * p.smooth_), sum = fx.prev().w, n = 1.0, busy = 0.0;
          for (int side = 0; side < 2; side++) {
            float2 x = fx.pos, d = along(fx, x) * (side == 0 ? 1.0 : -1.0);
            for (int k = 1; k <= 7; k++) { x += d * h; float2 e = along(fx, x); d = dot(e, d) < 0.0 ? -e : e; float w = exp(-float(k * k) / 16.0); sum += fx.prev(x / fx.size).w * w; n += w; }
          }
          for (int k = 0; k < 8; k++) { float3 t = fx.pass(2, (fx.pos + turn(float2(1, 0), (float(k) + 0.5) * PI / 4.0) * (14.0 * fx.px + 2.5 * p.smooth_)) / fx.size).xyz; busy += (t.x + t.y) * 0.125; }
          return max(0.0, sum / n - 0.55 * busy) * p.smooth_ / fx.px;
        }
        // A line runs wherever the change is greater than on both sides of it. Looking for that ridge across the edge gives clean lines of any width.
        float4 lines(FX fx, P p) {
          float2 d = along(fx, fx.pos), n = float2(-d.y, d.x);
          float w = max(p.thickness, 1.0), step_ = max(0.75, (0.5 * w + 1.5) / 7.0), v[17]; const int most = 8;
          for (int i = 0; i < 17; i++) v[i] = fx.prev((fx.pos + n * float(i - most) * step_) / fx.size).x;
          float low = mix(0.36, 0.012, sqrt(p.detail)), line = 0.0;
          for (int i = 1; i < 16; i++) {
            if (v[i] < v[i - 1] || v[i] <= v[i + 1] || v[i] < low) continue;
            float top = (v[i - 1] - v[i + 1]) / (2.0 * (v[i - 1] - 2.0 * v[i] + v[i + 1]) - 1e-6), away = abs((float(i - most) + top) * step_), k = smoothstep(low, low * 1.9, v[i]);
            // Faint edges get thinner lines.
            line = max(line, clamp(0.5 * w * (0.45 + 0.55 * k) - away + 0.5, 0.0, 1.0) * min(1.0, 0.3 + k) * min(1.0, p.thickness));
          }
          line = max(line, rimmed(fx, 1.2 * p.thickness, 1.0)); float3 c = p.ink.rgb;
          if (p.colors == 0) {
            // The picture's color, made bright enough for black and dark enough for white paper.
            float3 own = plain(fx.pass(0, fx.uv)); float hi = max(max3(own.r, own.g, own.b), 0.02); float3 lit = saturateColor(own / hi, 1.35);
            c = p.ground == 1 ? clamp(lit * min(0.62, hi), 0.0, 1.0) : clamp(mix(own, lit, 0.75), 0.0, 1.0);
          } else if (p.colors == 2) c = hsv2rgb(float3(fract(atan2(d.y, d.x) / PI + 1.0), 0.72, p.ground == 1 ? 0.8 : 1.0));
          float a = fx.margin ? clamp(fx.src().a * 1.5 + fx.pass(0, fx.uv).a, 0.0, 1.0) : 1.0;
          return premul(c, line * a);
        }
        float4 show(FX fx, P p) {
          float4 line = fx.pass(4, fx.uv), near = fx.pass(5, fx.uv), far = fx.pass(6, fx.uv), c = fx.src(); float3 light = (near.rgb * 0.75 + far.rgb * 0.95) * p.glow;
          if (p.ground == 1) return premul(clamp(mix(float3(1.0) - (1.0 - far.rgb / max(far.a, 1e-3)) * far.a * p.glow * 0.5, plain(line), line.a), 0.0, 1.0), c.a);
          if (p.ground == 3) { float a = clamp(line.a + (near.a * 0.75 + far.a * 0.95) * p.glow, 0.0, 1.0); return float4(min(line.rgb + light * (1.0 - line.a), a), a); }
          float4 back = p.ground == 0 ? float4(0.0, 0.0, 0.0, c.a) : c;
          return float4(clamp(line.rgb * c.a + back.rgb * (1.0 - line.a) + light * c.a * (1.0 - line.a * 0.5), 0.0, c.a), c.a);
        }
        """)

    static let cartoon = EffectDef(
        "cartoon", "Cartoon", .stylize,
        about: "Turns the picture into a cartoon: clean areas of flat, bright color with a few steps of shading and dark ink outlines.",
        tags: ["toon", "cel shading", "anime", "animation", "flat", "outline", "illustration", "vector", "comic", "drawn", "rotoscope"],
        params: [
            .percent("lines_", "Outlines", 70, 0...100, "How many edges get a line"),
            .px("weight", "Line Weight", 4, 0.8...20, "How thick the outlines are", slider: 1...12).when("lines_", over: 0),
            .px("smooth_", "Simplify", 20, 2...100, "Smaller things than this melt into flat areas", slider: 6...50),
            .integer("tones", "Shading Steps", 5, 2...16, "Few steps look like a cartoon, many like a painting"),
            .percent("color", "Color", 45, -100...100, "Brighter or quieter color"),
            .percent("bright", "Brighten Darks", 50, 0...100, "Lifts dark pictures, as if they had been colored for a page"),
            .color("ink", "Line Color", "#14121C", "The ink of the outlines").when("lines_", over: 0),
        ],
        presets: [
            EffectPreset("Saturday Morning", ["color": 85, "tones": 4, "weight": 5.5, "lines_": 80, "bright": 85]),
            EffectPreset("Soft Anime", ["lines_": 55, "weight": 2.2, "tones": 7, "smooth_": 26, "color": 30, "ink": "#3A2B3F"]),
            EffectPreset("Bold Shapes", ["smooth_": 48, "tones": 3, "weight": 8, "lines_": 65]),
            EffectPreset("No Lines", ["lines_": 0, "tones": 5, "smooth_": 24]),
        ],
        passes: [.run("tensor", scale: 0.5), .blur(scale: 0.5) { $0["weight"] * 1.4 + 5 }, .blur(scale: 0.25, input: -1) { _ in 170 }, .run("field", scale: 0.5), .run("flat_", scale: 0.5, input: -1, times: { _ in 2 }), .run("edges"), .run("trace"), .run("draw")],
        showcase: ["weight": 9, "smooth_": 26],
        shader: PaintKit.flow + PaintKit.calm + PaintKit.areas + PaintKit.lines + rims + flat + """
        float4 field(FX fx, P p) { return drawnField(fx, float2(1, 0), 1.0, false); }
        float4 edges(FX fx, P p) { return across(fx, fx.passT[4], p.weight, false); }
        // Twice, so that the areas get really flat.
        float4 flat_(FX fx, P p) { float4 c = calmColor(fx, fx.prevT, fx.pass(3, fx.uv), max(p.smooth_ * (fx.iter == 0 ? 0.6 : 0.45), 1.5 * fx.px), 200.0); return premul(c.rgb, step(0.0001, c.a)); }
        float4 draw(FX fx, P p) {
          float light = mix(1.0, lift(glance(fx, 2, int2(4, 3)), 0.60, 0.5), p.bright); float3 rgb = stepped(lifted(rgb2oklab(crisp(fx, 4, fx.uv)), light), float(p.tones), 0.02, p.color, 1.0);
          rgb = mix(rgb, p.ink.rgb, p.ink.a * max(outline(fx.pass(6, fx.uv), p.lines_), rimmed(fx, 1.4 * p.weight, p.lines_)));
          return premul(rgb, fx.src().a);
        }
        """)

    static let rims = """
    // Letters and cutouts get their outline inside of their own edge. width: the line's, in pixels.
    static float rimmed(FX fx, float width, float amount) {
      if (amount <= 0.0 || fx.src().a < 0.004) return 0.0;
      float least = 1.0; for (int k = 0; k < 12; k++) least = min(least, fx.src(fx.uv + turn(float2(max(width, 1.0), 0.0), (float(k) + 0.5) * PI / 6.0) / fx.size).a);
      return smoothstep(0.75, 0.25, least);
    }

    """

    /// Flat colors and outlines, for `cartoon` and `comicBook`. Needs `flow`, `areas` and `lines`.
    static let flat = """
    // A few even steps from dark to light for a color (in oklab), with clean edges between them; plain also puts the colors in steps.
    static float3 stepped(float3 lab, float n, float soft, float color, float plain_) {
      float level = pow(clamp(lab.x, 0.0, 1.0), 0.9) * n, k = clamp(max(fwidth(level) * 0.8, 0.02) + 0.5 * soft, 0.02, 0.5);
      float tone = (floor(level) + smoothstep(0.5 - k, 0.5 + k, fract(level))) / n;
      // Lighter and richer than the original, as if inked and then colored by hand.
      lab.x = mix(lab.x, pow(tone, 1.0 / 0.9), 0.88); lab.x = mix(lab.x, 0.10 + 0.93 * lab.x, 0.6 * smoothstep(-0.2, 0.6, color));
      if (plain_ > 0.0) {
        float chroma = length(lab.yz), much = chroma * 24.0, turn_ = atan2(lab.z, lab.y) / TAU * 20.0, kc = clamp(fwidth(much) * 0.8, 0.04, 0.5), kh = clamp(fwidth(turn_) * 0.8, 0.04, 0.5);
        chroma = mix(chroma, (floor(much) + smoothstep(0.5 - kc, 0.5 + kc, fract(much))) / 24.0, plain_);
        float hue = mix(turn_, floor(turn_) + smoothstep(0.5 - kh, 0.5 + kh, fract(turn_)), plain_) / 20.0 * TAU; lab.yz = float2(cos(hue), sin(hue)) * chroma;
      }
      lab.yz *= 1.0 + 0.75 * color;
      return clamp(oklab2rgb(lab), 0.0, 1.0);
    }
    // How much ink an outline takes, from the result of `trace`.
    static float outline(float4 t, float amount) {
      if (amount <= 0.0) return 0.0;
      float ink = t.y - 0.55 * t.z, mark = mix(0.15, 0.012, sqrt(amount)), soft = max(fwidth(ink) * 0.75, mark * 0.18); return smoothstep(mark - soft, mark + soft, ink);
    }
    """

    static let comicBook = EffectDef(
        "comicBook", "Comic Book", .stylize,
        about: "Prints the picture as a comic page: black ink lines and shadows, flat colors made of dots, cheap paper and colors that don't quite line up.",
        tags: ["pop art", "comics", "halftone", "print", "dots", "ink", "retro", "newspaper", "superhero", "pulp"],
        params: [
            .px("dots", "Dot Size", 8, 3...60, "How big the printed dots are", slider: 4...24),
            .percent("shadows", "Black Shadows", 50, 0...100, "How much of the dark parts is black ink and black dots"),
            .percent("lines_", "Outlines", 70, 0...100, "How many edges get a line"),
            .px("weight", "Line Weight", 3.4, 0.8...20, "How thick the outlines are", slider: 1...10),
            .percent("color", "Color", 60, -100...100, "Brighter or quieter color; -100 is black and white"),
            .px("off", "Misprint", 3, 0...40, "How far the colors are off the lines", slider: 0...12),
            .percent("paper", "Old Paper", 45, 0...100, "Yellowed, rough paper and uneven ink"),
        ],
        presets: [
            EffectPreset("Old Newsprint", ["dots": 9, "off": 5, "paper": 90, "color": 35]),
            EffectPreset("Clean Page", ["dots": 6, "off": 0, "paper": 5, "shadows": 35, "color": 75]),
            EffectPreset("Black and White", ["color": -100, "off": 0, "paper": 25, "shadows": 65]),
            EffectPreset("Big Dots", ["dots": 20, "color": 85, "off": 4, "weight": 6, "paper": 15]),
        ],
        passes: [.run("tensor", scale: 0.5), .blur(scale: 0.5) { $0["weight"] * 1.4 + 5 }, .blur(scale: 0.25, input: -1) { _ in 170 }, .run("field", scale: 0.5), .run("flat_", scale: 0.5, input: -1), .run("edges"), .run("trace"), .run("print")],
        showcase: ["dots": 24, "weight": 8, "off": 4],
        shader: PaintKit.flow + PaintKit.calm + PaintKit.areas + PaintKit.lines + PaintKit.paper + rims + flat + """
        float4 field(FX fx, P p) { return drawnField(fx, float2(1, 0), 1.0, false); }
        float4 edges(FX fx, P p) { return across(fx, fx.passT[4], p.weight, false); }
        float4 flat_(FX fx, P p) { float4 c = calmColor(fx, fx.prevT, fx.pass(3, fx.uv), max(12.0 * fx.px, 1.5), 200.0); return premul(c.rgb, step(0.0001, c.a)); }
        // Printed dots: how much ink lies here when v of the area should be covered.
        static float screen(float2 pos, float angle, float size, float v) {
          float2 q = turn(pos, angle) / size, f = abs(fract(q) - 0.5); float t = 0.5 + 0.25 * (cos(TAU * q.x) + cos(TAU * q.y)), level = 1.0 - (v < 0.5 ? 0.5 * pow(2.0 * v, 0.72) : 1.0 - 0.5 * pow(2.0 - 2.0 * v, 0.72));
          float k = clamp((t - level) * size * 0.55 + 0.5, 0.0, 1.0) * step(f.x + f.y, 1.1); return mix(v, k, smoothstep(2.0, 3.6, size)) * smoothstep(0.0, 0.05, v) * (1.0 - smoothstep(0.95, 1.0, v)) + smoothstep(0.95, 1.0, v);
        }
        float4 print(FX fx, P p) {
          float2 q = fx.pos / fx.px; float size = max(p.dots, 2.0), fibers = tooth(q, fx.px), blots = fbm(q / 210.0, 3) - 0.5;
          float3 rgb = 0.0, sheet = mix(float3(0.99, 0.985, 0.97), float3(0.94, 0.875, 0.74), p.paper) * (1.0 + p.paper * (0.10 * (fibers - 0.5) + 0.16 * blots));
          // One plate for each ink: cyan, magenta and yellow, each a little off in its own direction. Every ink comes in five strengths,
          // and dark pictures are printed brighter than they are.
          // What all three have in common would only be mud: black takes most of it.
          float gray = 0.0, light = min(0.8, lift(glance(fx, 2, int2(4, 3)), 0.66, 0.42));
          for (int i = 0; i < 3; i++) {
            float2 d = i == 0 ? float2(-0.9, 0.35) : i == 1 ? float2(0.75, 0.55) : float2(0.1, -0.8);
            float3 c = 1.0 - stepped(lifted(rgb2oklab(crisp(fx, 4, fx.uv + d * p.off / fx.size)), light), 6.0, 0.02, p.color, 0.0); float low = min3(c.r, c.g, c.b); gray = i == 2 ? low : gray;
            float v = p.color < -0.98 ? 0.0 : clamp((c[i] - 0.75 * low - 0.05) * 1.08, 0.0, 1.0), five = (floor(v * 4.0) + smoothstep(0.42, 0.58, fract(v * 4.0))) / 4.0;
            rgb[i] = 1.0 - screen(fx.pos + d * p.off, i == 0 ? 0.262 : i == 1 ? 1.309 : 0.0, size, five) * (1.0 - p.paper * (0.10 + 0.25 * (fibers - 0.35)));
          }
          // Real inks are not quite pure: cyan swallows some green, magenta some blue.
          float3 ink = 1.0 - rgb; rgb = (1.0 - ink.x * float3(0.96, 0.32, 0.10)) * (1.0 - ink.y * float3(0.07, 0.90, 0.38)) * (1.0 - ink.z * float3(0.0, 0.07, 0.88));
          // The black plate: outlines, solid shadows, and dots where it is only half dark.
          float4 t = fx.pass(6, fx.uv); float dark = mix(t.x, fx.pass(3, fx.uv).w, 0.4) + 0.12 * (around(fx) - 0.45), edge_ = mix(1.25, 0.66, p.shadows), soft = max(fwidth(dark) * 0.7, 0.015);
          float black = p.shadows > 0.0 ? smoothstep(edge_ - soft, edge_ + soft, dark) : 0.0, half_ = max(p.shadows > 0.0 ? clamp((dark - edge_ + 0.34) / 0.34, 0.0, 1.0) * 0.62 : 0.0, 1.02 * pow(clamp((gray - 0.12) / 0.66, 0.0, 1.0), 1.15));
          black = max(max(black, screen(fx.pos, 0.785, size, half_)), max(outline(t, p.lines_), rimmed(fx, 1.4 * p.weight, p.lines_)));
          black *= 1.0 - p.paper * 0.22 * smoothstep(0.55, 0.95, fibers + 0.4 * blots);
          return premul(clamp(mix(rgb * sheet, float3(0.075, 0.065, 0.085), black), 0.0, 1.0), fx.src().a);
        }
        """)

    static let contourLines = EffectDef(
        "contourLines", "Contour Lines", .stylize,
        about: "Draws the brightness of the picture as height lines, like a hiking map of its light and shadow.",
        tags: ["topographic", "map", "isolines", "terrain", "elevation", "lines", "height", "levels"],
        params: [
            .integer("count", "Lines", 18, 2...100, "How many heights from black to white"),
            .px("weight", "Line Weight", 1.8, 0.5...20, "How thick the lines are; every fifth is bolder", slider: 0.8...6),
            .px("smooth_", "Smoothness", 22, 1...150, "Rounder, simpler lines", slider: 2...70),
            .choice("ground", "Background", "map", [("map", "Map Colors"), ("paper", "Paper"), ("picture", "The Picture"), ("clear", "Clear")],
                    "What lies between the lines: colors by height like in an atlas, plain paper, the picture, or nothing"),
            .percent("relief", "Hill Shading", 40, 0...100, "Light and shadow on the hills").when("ground", "map", "paper", "picture"),
            .number("speed", "Speed", 0, -4...4, .times, "Lines that move over the picture; how many pass by each second"),
            .color("ink", "Line Color", "#4A2F1D", "The color of the height lines"),
            .color("sheet", "Paper", "#F4EFE2", "The color of the sheet").when("ground", "paper"),
        ],
        presets: [
            EffectPreset("Printed Map", ["ground": "paper", "ink": "#8A4B22", "relief": 55]),
            EffectPreset("Night Radar", ["ground": "paper", "sheet": "#06130F", "ink": "#4DFFB0", "relief": 0, "speed": 0.5]),
            EffectPreset("Over the Picture", ["ground": "picture", "ink": "#FFFFFF", "relief": 25, "count": 12, "weight": 1.4, "smooth_": 30]),
            EffectPreset("Fine", ["count": 40, "weight": 1, "smooth_": 14]),
        ],
        passes: [.blur(scale: 0.5) { $0["smooth_"] }, .blur(scale: 0.5) { _ in 5 }, .run("effect")],
        animated: true, still: { $0["speed"] == 0 },
        showcase: ["weight": 5, "count": 12],
        shader: """
        static float high(FX fx, float2 at) { float4 c = fx.pass(1, at / fx.size); return luma(c.rgb) + 1.0 - c.a; }
        // A line of even width where v is a whole number: slope is how much v changes per pixel.
        // Lines thinner than a pixel get fainter, and where there are more than a pixel can show they melt into their average.
        static float line(float v, float slope, float width, float px) {
          float d = abs(fract(v + 0.5) - 0.5) / max(slope, 1e-5), w = max(width, 0.9);
          return mix(clamp(0.5 * w - d + 0.5, 0.0, 1.0) * width / w, min(1.0, slope * width), smoothstep(0.35, 0.7, slope)) * smoothstep(0.0015, 0.006, slope * px);
        }
        float4 effect(FX fx, P p) {
          float h = high(fx, fx.pos), e = max(1.5 * fx.px, 1.0); float2 g = float2(high(fx, fx.pos + float2(e, 0)) - high(fx, fx.pos - float2(e, 0)), high(fx, fx.pos + float2(0, e)) - high(fx, fx.pos - float2(0, e))) / (2.0 * e);
          float n = float(p.count), v = h * n - fract(fx.time * p.speed / 5.0) * 5.0, slope = length(g) * n;
          // Where they would touch each other, lines get thinner.
          float room = smoothstep(0.55, 0.2, slope * p.weight), ink = max(line(v, slope, p.weight * mix(0.6, 1.0, room), fx.px) * mix(0.55, 1.0, room), line(v / 5.0, slope / 5.0, p.weight * 2.1, fx.px));
          float4 c = fx.src(); float3 rgb = plain(c);
          if (p.ground == 0) {
            // From green valleys over yellow slopes and brown rock to snow, in the steps of the lines.
            float level = (floor(v) + fract(fx.time * p.speed / 5.0) * 5.0 + 0.5) / n; const float3 map_[6] = { float3(0.45, 0.67, 0.55), float3(0.66, 0.79, 0.56), float3(0.93, 0.89, 0.64), float3(0.88, 0.71, 0.48), float3(0.75, 0.57, 0.44), float3(0.98, 0.97, 0.95) };
            float x = clamp(level, 0.0, 0.999) * 5.0; int i = int(x); rgb = mix(map_[i], map_[i + 1], x - float(i));
          } else if (p.ground == 1) rgb = p.sheet.rgb;
          float shade = clamp(dot(g, float2(0.6, 0.8)) * 90.0 * fx.px * p.relief, -1.0, 1.0); shade /= 1.0 + 0.5 * abs(shade);
          rgb = shade > 0.0 ? mix(rgb, float3(1.0), 0.45 * shade) : rgb * (1.0 + 0.75 * shade);
          if (p.ground == 3) return premul(p.ink.rgb, p.ink.a * ink) * c.a;
          return premul(clamp(mix(rgb, p.ink.rgb, ink * p.ink.a), 0.0, 1.0), c.a);
        }
        """)

    static let wireframe = EffectDef(
        "wireframe", "Wire Landscape", .stylize,
        about: "Rebuilds the picture from stacked glowing lines that rise where it is bright, like a mountain range of signals.",
        tags: ["lines", "terrain", "signal", "wave", "synthwave", "scan", "ridges", "topography"],
        params: [
            .px("height", "Height", 120, 0...800, "How far bright parts rise", slider: 0...300),
            .px("gap", "Line Spacing", 15, 3...120, "How far apart the lines are", slider: 6...40),
            .px("weight", "Line Weight", 2.2, 0.5...20, "How thick the lines are", slider: 1...8),
            .px("smooth_", "Smoothness", 12, 1...120, "Rounder hills", slider: 1...50),
            .percent("tilt", "Tilt", 0, 0...100, "Leans the landscape back into the distance"),
            .color("low", "Valleys", "#3B4A8C", "The color of low lines; make it clear to take the picture's own"),
            .color("peak", "Peaks", "#FFFFFF", "The color of high lines; make it clear to take the picture's own"),
            .percent("glow", "Glow", 25, 0...100, "Light around the lines"),
            .color("ground", "Background", "#05060A", "Make it clear to keep only the lines"),
        ],
        presets: [
            EffectPreset("White Signals", ["low": "#E8E8E8", "peak": "#FFFFFF", "glow": 5, "gap": 17, "height": 150]),
            EffectPreset("Neon Hills", ["low": "#5B1BFF", "peak": "#FF4FD8", "glow": 80, "tilt": 70, "gap": 18, "height": 170]),
            EffectPreset("In Color", ["low": "#00000000", "peak": "#00000000", "gap": 9, "height": 60, "weight": 2.6]),
            EffectPreset("Green Radar", ["low": "#0B4D2C", "peak": "#8CFFB4", "glow": 55, "gap": 12]),
        ],
        passes: [.blur(scale: 0.5) { $0["smooth_"] }, .run("hills", scale: 0.5), .run("lines"), .blur(scale: 0.5) { _ in 12 }, .blur(scale: 0.25, input: 2) { _ in 60 }, .run("show")],
        margin: { $0["height"] + 1 },
        showcase: ["weight": 5.5, "gap": 26, "height": 150],
        shader: """
        static float high(FX fx, float2 uv) { float4 c = fx.pass(0, uv); return pow(max(luma(c.rgb), 0.0), 0.8); }
        // How high the land is, how steep to the side, and how much of a picture there is.
        float4 hills(FX fx, P p) { float2 e = float2(1.5 * fx.unit().x, 0.0); return float4(high(fx, fx.uv), (high(fx, fx.uv + e) - high(fx, fx.uv - e)) / (3.0 * fx.px), fx.pass(0, fx.uv).a, 1.0); }
        // Where a line of the picture (v from top to bottom) lies when the land leans back: x its place on the screen, y how much smaller it is there.
        static float2 leaned(float v, float tilt) { float far = 1.0 / (1.0 + 1.9 * tilt * (1.0 - v)); return float2(mix(v, 1.0 - (1.0 - v) * far * (1.0 - 0.12 * tilt), tilt > 0.0 ? 1.0 : 0.0), far); }
        float4 lines(FX fx, P p) {
          // In a cutout the land needs more rows than there are lines, or its outline would go in steps.
          int fine = fx.margin ? 3 : 1; float gap = max(p.gap, 2.5) / fx.size.y, row = gap / float(fine), y = fx.uv.y, w = max(p.weight, 1.0), open = 1.0; float4 land = premul(p.ground), c = 0.0;
          // Leaning back, the land goes on behind the picture (mirrored) and fades away.
          bool wide = p.tilt > 0.0 && !fx.margin; float behind = wide ? 1.8 * p.tilt : 0.0;
          // Start with the nearest line that could reach up to here, and go back until something hides the rest.
          float v = y;
          if (p.tilt > 0.0) { float r = (1.0 - y) / (1.0 - 0.12 * p.tilt), k = 1.9 * p.tilt * r; v = k < 0.98 ? 1.0 - r / (1.0 - k) : -40.0; }
          int first = int(ceil((max(v, -behind - gap) - 0.5 * gap - w / fx.size.y) / row));
          int count = int(min(ceil(p.height / (gap * fx.size.y)) * (1.0 + 1.9 * p.tilt * (1.0 + behind)) + 3.0, 70.0)) * fine;
          for (int i = first + count; i >= first - 1; i--) {
            float at = float(i) * row + 0.5 * gap; if (at > 1.0 + gap || at < -behind) continue;
            float2 l = leaned(at, p.tilt); float2 from = float2((fx.uv.x - 0.5) / l.y + 0.5, at);
            // Far away the lines are too close together to be seen as lines.
            float seen = 1.0; if (wide) { seen = smoothstep(1.3, 3.2, gap * fx.size.y * l.y * l.y / fx.px) * smoothstep(-behind, 0.0, at); from = fx.wrap(from, 2); }
            // Where a cutout is clear there is no land.
            float there = 1.0; if (fx.margin) { float2 g = float2(from.x, max(at, v)), e = float2(0.0, fx.unit().y); there = v > at ? fx.src(g).a : max(fx.src(g - e).a, fx.src(g + e).a); }
            if (seen * there <= 0.0) continue;
            float4 h = fx.pass(1, float2(from.x, min(from.y, 0.9995))); float up = h.x * p.height * l.y, below = (y - l.x) * fx.size.y + up, steep = h.y * p.height;
            float d = below / sqrt(1.0 + steep * steep), thin = w * mix(1.0, sqrt(l.y), 0.8), k = i % fine == 0 ? clamp(0.5 * thin - abs(d) + 0.5, 0.0, 1.0) * min(1.0, thin + 0.2) * min(1.0, p.weight) * seen * there : 0.0;
            float3 own = plain(fx.pass(0, from)); own = own / max(max3(own.r, own.g, own.b), 0.25) * (0.45 + 0.55 * h.x) + own * 0.35;
            float3 ink = mix(mix(own, p.low.rgb, p.low.a), mix(own, p.peak.rgb, p.peak.a), smoothstep(0.05, 0.85, h.x)) * mix(0.45, 1.0, l.y);
            c += float4(ink, 1.0) * k * open; open *= 1.0 - k;
            // Under this line the land hides everything further back.
            if (y < l.x + row) { there *= clamp(d + 0.5, 0.0, 1.0); c += land * there * open; open *= 1.0 - there; if (open < 0.01) break; }
          }
          return fx.margin ? c : c + land * open;
        }
        float4 show(FX fx, P p) {
          // The lines glow as much as they are brighter than the ground.
          float4 c = fx.pass(2, fx.uv), blur = fx.pass(3, fx.uv) * 0.9 + fx.pass(4, fx.uv) * 1.3; float3 light = max(blur.rgb - p.ground.rgb * blur.a, 0.0) * p.glow;
          return clamp(float4(c.rgb + light * (1.0 - 0.7 * c.rgb), max(c.a, max3(light.r, light.g, light.b))), 0.0, 1.0);
        }
        """)
}
