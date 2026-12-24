import EditCore

extension PrintEffects {
    static let blueprint = EffectDef(
        "blueprint", "Blueprint", .print,
        about: "An architect's plan: the outlines of the picture as fine white lines on blue paper, with a measuring grid, some hatching and worn folds.",
        tags: ["plan", "technical drawing", "architect", "grid", "outline", "sketch", "engineering", "lines", "invention", "schematics", "architecture", "floor plan", "white lines", "technical", "patent", "construction drawing"],
        params: [
            .percent("lines", "Lines", 60, 0...100, "How many outlines are drawn"),
            .px("width", "Line Width", 3, 0.8...20, "How thick the pen is", slider: 1...8).when("lines", over: 0),
            .percent("shade", "Hatching", 45, 0...100, "Slanted lines that give shapes some body: in the bright parts, or in the shadows if the ink is darker than the paper"),
            .percent("gridShow", "Grid", 35, 0...100, "How clearly the measuring grid shows"),
            .px("grid", "Grid Size", 48, 10...400, "From one line to the next; every fifth is stronger", slider: 20...160).when("gridShow", over: 0),
            .percent("worn", "Worn Paper", 45, 0...100, "Folds, faded patches and chalky lines"),
            .toggle("frame", "Frame", false, "A border as on a drawing sheet"),
            .color("paper", "Paper", "#1D4E9E"),
            .color("ink", "Ink", "#EAF2FF"),
        ],
        presets: [
            EffectPreset("Drawing Sheet", ["frame": true, "gridShow": 45, "shade": 30]),
            EffectPreset("Patent", ["paper": "#EFE6D0", "ink": "#2A2723", "gridShow": 0, "frame": true, "shade": 60]),
            EffectPreset("Night Plan", ["paper": "#0B1730", "ink": "#7FE3FF", "grid": 36, "worn": 10]),
            EffectPreset("Forgotten Plan", ["worn": 100, "paper": "#3B6796", "lines": 45]),
        ],
        passes: [
            .blur(scale: 0.25) { _ in 120 }, .blur(input: -1) { 1.2 + $0["width"] * 0.4 },
            .run("slopes", scale: 0.5), .blur(scale: 0.5) { 5 + $0["width"] * 1.5 }, .run("way", scale: 0.5), .run("edges"), .run("draw"),
        ],
        shader: PrintMetal.shapes + PrintMetal.paper + PrintMetal.decay + """

        float4 slopes(FX fx, P p) { return slopes2(fx); }
        float4 way(FX fx, P p) { return flow(fx.prev(), float2(1.0, 0.0)); }

        // How much brighter (or darker, below 0) a place is than what lies beside it across the shapes: r close by, g further off, for soft edges.
        // b: how bright it is, a: whether it is a dot or a hairline.
        float4 edges(FX fx, P p) {
          float2 d = along(fx.prev().xy), n = float2(-d.y, d.x) * 1.1 * fx.unit(), v = 0.0;
          float light = 0.15 + 0.60 * luma(plain(fx.pass(0, fx.uv)));
          for (int j = 0; j < 2; j++) {
            float in = 0.0, out = 0.0, a = 0.0, b = 0.0;
            for (int i = -5; i <= 5; i++) {
              float l = luma(plain(fx.pass(1, fx.uv + n * float(i)))), x = float(i * i), g = exp(-x / 2.6), h = exp(-x / 9.0);
              in += l * g; a += g; out += l * h; b += h;
            }
            v[j] = (in / a - out / b) / light; n *= 4.0;
          }
          // Darker 2.5 px to each side means that this is finer than an outline can go around.
          float l = luma(plain(fx.pass(1, fx.uv))); d = n / 7.0;
          return float4(v, l / light, (l - max(luma(plain(fx.pass(1, fx.uv + d))), luma(plain(fx.pass(1, fx.uv - d))))) / light);
        }

        // An outline runs where that passes 0 while the picture itself rises by more than `need`. Dividing by the slope gives a line of even width.
        static float outline(float v, float2 rise, float width, float need) {
          float2 slope = float2(dfdx(v), dfdy(v)); float off = abs(v) / max(length(slope), 1e-6), thin = min(width, 1.0); width = max(width, 1.0);
          return thin * smoothstep(0.5 * width + 0.7, 0.5 * width - 0.5, off) * smoothstep(need, need * 1.7, length(rise)) * step(0.0, dot(slope, rise));
        }

        float4 draw(FX fx, P p) {
          float2 q = fx.pos / fx.px, sum = fx.pass(5, fx.uv).rg, e = fx.unit() * 1.5; float all = 1.0;
          // Smoothing along the shapes makes one line out of many bits.
          for (int side = -1; side <= 1; side += 2) {
            float2 at = fx.uv, d = along(fx.pass(4, fx.uv).xy) * float(side);
            for (int i = 1; i <= 7; i++) {
              at += d * 1.6 * fx.unit(); float2 n = along(fx.pass(4, at).xy); d = dot(n, d) < 0.0 ? -n : n;
              float w = 1.0 - float(i) / 8.0; sum += fx.pass(5, at).rg * w; all += w;
            }
          }
          sum /= all;
          float2 rise = float2(fx.pass(5, fx.uv + float2(e.x, 0.0)).b - fx.pass(5, fx.uv - float2(e.x, 0.0)).b,
              fx.pass(5, fx.uv + float2(0.0, e.y)).b - fx.pass(5, fx.uv - float2(0.0, e.y)).b) / 3.0;
          // Foliage and grain have no clear direction: they need more to be drawn.
          float sure = smoothstep(0.30, 0.75, fx.pass(4, fx.uv).z), need = 0.25 * pow(0.03, p.lines) * mix(2.8, 0.85, sure);
          float line = max(outline(sum.x, rise, p.width, need), outline(sum.y, rise, p.width, need * 0.4) * smoothstep(0.06, 0.02, abs(sum.x)));
          // What is finer than the pen gets one stroke, not an outline.
          line = max(line, smoothstep(need * 2.0, need * 4.0, fx.pass(5, fx.uv).a)) * step(0.001, p.lines);
          float v = luma(evened(fx, fx.uv, 0, 0.45, 0.7)), hatch = 0.0; if (luma(p.ink.rgb) < luma(p.paper.rgb)) v = 1.0 - v;
          // Two directions of hatching, the second only where there should be most ink.
          for (int i = 0; i < 2; i++) {
            float y = dot(q, i == 0 ? float2(0.7071, 0.7071) : float2(0.7071, -0.7071)) / 9.0 + 0.15 * vnoise(q * 0.02),
                d = abs(fract(y) - 0.5) * 9.0;
            // Too fine to be seen: the tint it would give.
            hatch = max(hatch, mix(0.17, smoothstep(1.15, 0.35, d), smoothstep(0.22, 0.45, fx.px)) * smoothstep(i == 0 ? 0.46 : 0.72, i == 0 ? 0.62 : 0.84, v) * (0.45 + 0.35 * v));
          }
          hatch *= p.shade;
          // The grid starts in the middle; every fifth line is stronger.
          float cell = p.grid / fx.px;
          float2 g = (q - 0.5 * fx.size / fx.px) / cell, near = abs(g - round(g)) * cell,
              strong = step(abs(round(g) - 5.0 * round(g / 5.0)), float2(0.5));
          float half_ = max(0.5, 0.55 / fx.px);
          float2 w = smoothstep(half_ * (1.0 + 0.7 * strong) + 0.35, half_ * (1.0 + 0.7 * strong) - 0.35, near) * (0.42 + 0.58 * strong) * (0.55 / half_);
          float grid = max(w.x, w.y) * p.gridShow * 0.75;
          if (p.frame) {
            float2 r = min(q, fx.size / fx.px - q); float d = min(r.x, r.y); grid *= step(46.0, d); hatch *= step(46.0, d); line *= step(46.0, d);
            float2 box = fx.size / fx.px - q - 46.0;
            float b = max(box.x - 330.0, box.y - 92.0), rows = min(abs(box.y - 46.0), 99.0) + step(330.0, box.x) * 99.0,
                cols = abs(box.x - 120.0) + step(92.0, box.y) * 99.0;
            if (b < 0.0 && d > 46.0) { grid = 0.0; hatch = 0.0; line = 0.0; }
            line = max(line, max3(smoothstep(1.9, 1.1, abs(d - 46.0)), smoothstep(1.3, 0.5, abs(d - 34.0)) * 0.8,
                step(46.0, d) * max3(smoothstep(1.7, 0.9, abs(b)), smoothstep(1.2, 0.4, rows), smoothstep(1.2, 0.4, cols))));
          }
          // White that was rubbed off, folds that turned pale and blue that bleached in the sun.
          float chalk = grit(q * 0.32, 3),
              ink = clamp(max(max(line, hatch), grid), 0.0, 1.0) * (1.0 - p.worn * 0.80
                  * smoothstep(0.44, 0.72, chalk + 0.5 * (fbm(q * 0.012, 3) - 0.5)));
          float2 size = fx.size / fx.px, part = size / float2(4.0, 2.0),
              k = (q + 9.0 + q.yx * float2(0.007, -0.004) + 3.0 * (vnoise(q * 0.03) - 0.5)) / part, f = abs(k - round(k)) * part;
          f += (step(k, float2(0.5)) + step(float2(3.5, 1.5), k)) * 99.0;
          float fold = max(exp(-f.x / 1.5), exp(-f.y / 1.5)) * smoothstep(0.30, 0.55, chalk + 0.15), soft = max(exp(-f.x / 22.0), exp(-f.y / 22.0)),
              side = fmod(floor(k.x) + floor(k.y), 2.0) - 0.5;
          bool dark = luma(p.paper.rgb) < 0.5;
          float rim = exp(-min(min(q.x, size.x - q.x), min(q.y, size.y - q.y)) / 26.0), water = tideMarks(q, 420.0, 0.55, 5.0),
              clouds = smoothstep(0.35, 0.75, grit(q * 0.006, 5)), rubbed = smoothstep(0.50, 0.66, grit(q * 0.045, 4) + 0.10 * soft + 0.08 * rim);
          float pale = p.worn * clamp(0.62 * fold + 0.16 * soft + 0.16 * rim + 0.26 * water + 0.14 * clouds + 0.16 * rubbed
              + 0.08 * (chalk - 0.5), 0.0, 1.0);
          float3 paper = p.paper.rgb * (1.0 + 0.07 * paperGrain(q) + 0.07 * p.worn * side);
          paper = mix(paper, dark ? mix(paper, float3(0.80, 0.86, 0.92), 0.6) : paper * float3(0.80, 0.70, 0.55), pale);
          return premul(clamp(mix(paper, p.ink.rgb, ink * 0.94), 0.0, 1.0), fx.src().a);
        }
        """)

    static let sunPrint = EffectDef(
        "sunPrint", "Sun Print", .print,
        about: "A cyanotype: the picture in deep blue and white on watercolor paper, with the brushed edges of the hand-painted coating around it.",
        tags: ["cyanotype", "blue", "photogram", "botanical", "alternative process", "brush", "watercolor paper", "analog", "cyan print", "blue print", "plants", "photographic print"],
        params: [
            .percent("depth", "Exposure", 60, 0...100, "Longer in the sun: deeper blue"),
            .percent("contrast", "Contrast", 45, 0...100, "Harder or softer steps from white to blue"),
            .percent("edge", "Brushed Edges", 45, 0...100, "How far the bare paper with its brush marks reaches in from the sides"),
            .percent("coat", "Uneven Coat", 45, 0...100, "Strokes and clouds in the blue, where the coating was thicker or thinner"),
            .percent("tooth", "Paper Texture", 50, 0...100, "The bumps of heavy watercolor paper"),
            .toggle("negative", "Negative", false, "Swaps light and dark, like plants laid on the paper"),
            .color("blue", "Blue", "#12406F"),
            .color("paper", "Paper", "#F4EFE3"),
            .seed(),
        ],
        presets: [
            EffectPreset("Pressed Flowers", ["negative": true, "depth": 75, "contrast": 65]),
            EffectPreset("Tea Toned", ["blue": "#3A2A2C", "paper": "#EAD9B8", "depth": 65]),
            EffectPreset("Pale Morning", ["depth": 20, "contrast": 25, "coat": 60]),
            EffectPreset("Wild Brush", ["edge": 95, "coat": 90]),
        ],
        passes: [.blur(scale: 0.25) { _ in 140 }, .run("effect")],
        shader: PrintMetal.shapes + PrintMetal.paper + PrintMetal.decay + """

        static float2 place(FX fx, P p) { return fx.pos / fx.px + hash21(float(p.seed) * 1.6 + 0.2) * 2000.0; }

        // How thick the coating is: brushed from side to side, so bristles run out at the left and right and the upper and lower rims are smoother.
        static float coating(FX fx, P p, float2 q, float tooth) {
          float2 e = min(fx.pos, fx.size - fx.pos) / fx.px;
          float left = step(fx.uv.x, 0.5), stroke = q.y / 118.0 + 0.35 * vnoise(float2(q.x * 0.0016, left * 9.0)), row = floor(stroke),
              y = q.y + 5.0 * vnoise(float2(q.x * 0.006, 3.0));
          float reach_ = 34.0 + 150.0 * p.edge;
          float hair = 0.40 * hash12(float2(row, left)) + 0.30 * vnoise(float2(y * 0.055, left * 7.0))
              + 0.30 * vnoise(float2(y * 0.42, left * 5.0 + 2.0)) * vnoise(float2(y * 0.027, left * 3.0 + 5.0)) * 1.8;
          float side = (e.x - reach_ * (0.12 + 0.88 * hair)) / (26.0 + 70.0 * p.edge),
              top = (e.y - reach_ * (0.16 + 0.34 * vnoise(float2(q.x * 0.0042, 11.0)) + 0.10 * vnoise(float2(q.x * 0.03, 12.0)))
                  + 9.0 * (vnoise(float2(q.x * 0.012, y * 0.24)) - 0.5)) / 7.0;
          float full = min(clamp(side, 0.0, 1.0), clamp(top, 0.0, 1.0)); if (p.edge < 0.001) full = 1.0;
          return smoothstep(tooth * 0.85, tooth * 0.85 + 0.22, full * 1.1); // a dry brush only wets the high spots of the paper
        }

        float4 effect(FX fx, P p) {
          float2 q = place(fx, p); float bumps = grit(q * 0.13, 4), tooth = clamp((bumps - 0.5) * 2.2 + 0.5, 0.0, 1.0); float4 s = fx.src();
          float v = luma(evened(fx, fx.uv, 0, 0.5, 0.5)); if (p.negative) v = 1.0 - v;
          v = clamp((v - 0.5) * (1.0 + 1.4 * p.contrast) + 0.5, 0.0, 1.0);
          float strokes = fbm(float2(q.x * 0.0022, q.y * 0.040) + 60.0, 4) - 0.5, clouds = fbm(q * 0.0047 + 20.0, 4) - 0.5,
              coat = coating(fx, p, q, tooth);
          // Light turns the coating blue; what stayed dark under the picture washes out to paper.
          float blue = pow(1.0 - v, mix(1.55, 0.62, p.depth)) * (1.0 + p.coat * (0.75 * strokes + 0.55 * clouds)) + p.coat * 0.05 * (strokes + 0.4);
          blue = clamp(blue * mix(0.80, 1.06, p.depth), 0.0, 1.0) * coat;
          float3 deep = p.blue.rgb * mix(1.0, 0.55, smoothstep(0.75, 1.0, blue)),
              mid = mix(p.paper.rgb, p.blue.rgb * 1.35 + float3(0.05, 0.06, 0.05), 0.80); // thin blue is lighter and livelier
          float3 paper = p.paper.rgb; paper *= mix(float3(1.0), float3(0.985, 0.985, 0.94), coat * 0.6);
          float3 c = blue < 0.5 ? mix(paper, mid, blue * 2.0) : mix(mid, deep, blue * 2.0 - 1.0);
          float2 e = fx.unit() * 1.4; float light = grit((q + e * fx.size / fx.px) * 0.13, 4) - grit((q - e * fx.size / fx.px) * 0.13, 4);
          c *= 1.0 + p.tooth * (0.95 * light + 0.05 * paperGrain(q)); c = mix(c, c + 0.05, p.tooth * smoothstep(0.62, 0.8, bumps) * blue);
          return premul(clamp(c, 0.0, 1.0), s.a);
        }
        """)

    static let stencil = EffectDef(
        "stencil", "Stencil Spray", .print,
        about: "Spray paint through cut-out stencils: two or three flat colors with soft, speckled edges, overspray, runs of paint and the wall behind.",
        tags: ["graffiti", "spray paint", "street art", "urban", "drips", "cutout", "poster", "wall", "revolution", "art", "sprayed", "spray can", "graffiti stencil", "wall art"],
        params: [
            .percent("spray", "Overspray", 50, 0...100, "Mist and speckles around the shapes"),
            .percent("drips", "Drips", 45, 0...100, "Paint that ran down"),
            .percent("balance", "Dark Paint", 50, 0...100, "How much of the picture the dark layer covers"),
            .px("smooth", "Cut", 6, 1...40, "Larger is cut more roughly: big plain shapes", slider: 2...20),
            .color("dark", "Dark", "#17181C"),
            .color("middle", "Middle", "#D8322F"),
            .color("light", "Light", "#EFE6D2"),
            .choice("wall", "Wall", "concrete", [("concrete", "Concrete"), ("brick", "Brick"), ("boards", "Wooden Boards"), ("plaster", "Plaster"), ("clear", "Nothing")], "What it is sprayed on; “Nothing” leaves only the paint"),
            .seed(),
        ],
        presets: [
            EffectPreset("Two Cans", ["middle": "#EFE6D2", "drips": 60]),
            EffectPreset("Back Alley", ["wall": "brick", "middle": "#1E8C93", "light": "#F2D16B"]),
            EffectPreset("Skate Park", ["wall": "boards", "middle": "#F07F2E", "light": "#FFF1D6", "spray": 80, "drips": 25]),
            EffectPreset("Sharp Cut", ["spray": 12, "drips": 0, "smooth": 3]),
        ],
        passes: [.blur(scale: 0.25) { _ in 120 }, .blur(scale: 0.5, input: -1) { $0["smooth"] }, .run("cut"), .blur(scale: 0.25) { _ in 26 }, .run("effect")],
        shader: PrintMetal.shapes + PrintMetal.paper + PrintMetal.decay + """

        static float2 place(FX fx, P p) { return fx.pos / fx.px + hash21(float(p.seed) * 2.7 + 0.8) * 2000.0; }

        // The light around here, half of it from the whole picture: only the close surroundings would leave bright rims around dark shapes.
        static float around(FX fx) {
          float4 c = 0.0; for (int y = 0; y < 3; y++) for (int x = 0; x < 4; x++) c += fx.pass(0, (float2(x, y) + 0.5) / float2(4.0, 3.0));
          return 0.5 * (luma(plain(fx.pass(0, fx.uv))) + luma(plain(c / 12.0)));
        }

        // One sheet for each can: r dark, g middle, b the soft first coat, a what the picture covers.
        float4 cut(FX fx, P p) {
          float2 q = place(fx, p); float4 s = fx.pass(1, fx.uv);
          float wide = around(fx), v = luma(evened(plain(s), wide, 0.5, 0.85)), t = 0.35 + 0.30 * p.balance;
          float2 slip = float2(3.0, -2.0) * fx.unit();
          float w = luma(evened(plain(fx.pass(1, fx.uv + slip)), wide, 0.5, 0.85)), solid = smoothstep(0.4, 0.6, s.a);
          float fray = 0.05 * (grit(q * 0.22, 3) - 0.5);
          float a = clamp((t - 0.06 + fray - v) / max(fwidth(v), 0.012) + 0.5, 0.0, 1.0),
              b = clamp((t + 0.17 + fray - w) / max(fwidth(w), 0.012) + 0.5, 0.0, 1.0);
          // The first coat is a big soft cloud that leaves some wall at the sides.
          float2 e = min(fx.pos, fx.size - fx.pos) / fx.px;
          float d = min(e.x, e.y) - 24.0 * exp(-length(e) / 160.0) - 60.0 * (fbm(q * 0.007, 3) - 0.2) - 14.0;
          float rim = smoothstep(-10.0, 20.0 + 80.0 * p.spray, d); solid *= smoothstep(0.05, 0.30, rim);
          return float4(a * solid, b * solid, rim * smoothstep(0.4, 0.6, s.a), s.a);
        }

        // Paint as it lands: solid where there is much of it, single droplets where there is little.
        static float mist(float2 q, float much, float seed) {
          float fine = hash12(floor(q * 0.9) + seed), big = specks(q + seed * 37.0, 9.0, 0.5 * smoothstep(0.02, 0.5, much), seed + 1.0);
          return clamp(max(smoothstep(fine * 0.92, fine * 0.92 + 0.25, much), big * smoothstep(0.02, 0.2, much)), 0.0, 1.0);
        }
        // Runs start at the lower rim of the paint (channel `c` of the cut sheets) in some columns and end in a drop.
        // They are found by looking up from here.
        static float runs(FX fx, P p, float2 q, int c, float seed) {
          float k = 0.0; float wide = 27.0, col = floor(q.x / wide);
          for (int i = -1; i <= 1; i++) {
            float3 h = hash32(float2(col + float(i), seed)); if (h.x > p.drips * 0.55) continue;
            float x = (col + float(i) + 0.3 + 0.4 * h.y) * wide + 2.5 * (vnoise(float2(q.y * 0.013, h.z * 50.0)) - 0.5),
                len = 24.0 + 230.0 * h.z * h.z * (0.4 + p.drips), off = q.x - x;
            if (abs(off) > 9.0) continue;
            // The softened sheet knows only big shapes: they carry enough paint to run.
            float2 at = float2((fx.pos.x / fx.px - off) * fx.unit().x, fx.uv.y); float down = -1.0, was = 0.0;
            for (int j = 0; j <= 14; j++) {
              float y = float(j) * len / 14.0, m = fx.pass(3, at - float2(0.0, y * fx.unit().y))[c];
              if (m > 0.5) { down = j == 0 ? 0.0 : y - (m - 0.5) / max(m - was, 0.01) * len / 14.0; break; } was = m;
            }
            if (down < 0.0 || fx.pass(3, at - float2(0.0, (down + 22.0) * fx.unit().y))[c] < 0.80) continue;
            // Wide where it leaves the shape, thin on its way, with a round drop at the end.
            float left = len - down,
                r = (1.6 + 1.9 * exp(-down / 9.0) + 1.5 * exp(-pow((left - 4.5) / 5.5, 2.0))) * (0.7 + 0.6 * h.y)
                    * sqrt(clamp(1.0 - pow(max(1.0 - left / 4.5, 0.0), 2.0), 0.0, 1.0));
            float wide_ = max(0.5 / fx.px, 0.6); // half a pixel: a run thinner than one gets fainter instead of slipping between two
            k = max(k, clamp((min(off + wide_, r) - max(off - wide_, -r)) / (2.0 * wide_), 0.0, 1.0) * step(0.0, left));
          }
          return k;
        }

        float4 effect(FX fx, P p) {
          float2 q = place(fx, p); float4 m = fx.pass(2, fx.uv), soft = fx.pass(3, fx.uv);
          float cloud = fbm(q * 0.012, 4) - 0.5, tooth = grit(q * 0.23, 3);
          float3 wall = p.wall == 4 ? p.light.rgb : ground(p.wall == 0 ? 2 : (p.wall == 1 ? 5 : (p.wall == 2 ? 6 : 0)), fx.pos / fx.px);
          float shade = luma(wall) / (p.wall == 1 ? 0.38 : (p.wall == 2 ? 0.45 : 0.62));
          shade = p.wall == 4 ? 1.0 : clamp(mix(1.0, shade, 0.45), 0.6, 1.25);
          float coat = mist(q, m.b * (1.05 + 0.4 * cloud), 1.0); float3 c = mix(wall, p.light.rgb * shade, coat * 0.96); float a = coat;
          float stray = p.spray * 0.62; float rim = smoothstep(0.0, 0.62, m.b);
          float mid = max(m.g * mist(q, 1.2 * rim - 0.08 + 0.5 * cloud - 0.35 * (1.0 - smoothstep(0.35, 0.8, soft.g)), 2.0),
              mist(q, stray * soft.g * soft.g * (0.9 + cloud) * 0.8 * rim, 2.0) * step(0.001, p.spray));
          mid = max(mid, runs(fx, p, q, 1, 21.0)); c = mix(c, p.middle.rgb * shade * (1.0 + 0.16 * cloud), mid * 0.97); a = max(a, mid);
          float dark = max(m.r * mist(q, 1.23 * rim - 0.08 + 0.5 * cloud - 0.35 * (1.0 - smoothstep(0.3, 0.75, soft.r)), 3.0),
              mist(q, stray * soft.r * soft.r * (0.9 + cloud) * rim, 3.0) * step(0.001, p.spray));
          dark = max(dark, runs(fx, p, q, 0, 22.0)); c = mix(c, p.dark.rgb * mix(1.0, shade, 0.6) + 0.02 * smoothstep(0.5, 0.7, tooth), dark * 0.97);
          a = max(a, dark);
          return premul(clamp(c, 0.0, 1.0), fx.margin || p.wall == 4 ? a * smoothstep(0.0, 0.1, max(soft.a, m.a)) : max(a, m.a));
        }
        """)
}
