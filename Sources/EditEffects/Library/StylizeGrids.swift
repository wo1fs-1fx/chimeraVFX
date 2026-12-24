import EditCore

/// Pictures made of equal pieces: pixels, lamps, stitches, bricks.
extension StylizeEffects {
    static let grid = """
    // The color of a cell: picture i, already blurred to about the size of a cell, at its middle. Cells cut by the frame take what is inside it.
    static float4 cellColor(FX fx, int i, float2 pos) {
      float2 uv = pos / fx.size;
      return fx.pass(i, fx.margin ? uv : clamp(uv, 0.0, 1.0));
    }
    // Fewer tones and hues, for things that only come in so many colors. 0 leaves the color as it is.
    static float3 fewer(float3 c, float steps) {
      if (steps < 1.0) return c;
      float3 lab = rgb2oklab(c); float chroma = length(lab.yz), hue = atan2(lab.z, lab.y) / TAU, hues = steps * 3.0;
      lab.x = round(lab.x * steps) / steps; hue = round(hue * hues) / hues * TAU;
      chroma = min(round(chroma * steps * 3.6 + 0.2) / (steps * 3.4), 0.35);
      return clamp(oklab2rgb(float3(lab.x, float2(cos(hue), sin(hue)) * chroma)), 0.0, 1.0);
    }
    """

    static let pixelate = EffectDef(
        "pixelate", "Pixelate", .stylize,
        about: "Builds the picture from big crisp cells of one color each: squares, hexagons, triangles, diamonds or dots. For a pixel look, or to hide something.",
        tags: ["pixel", "pixel art", "mosaic", "censor", "8-bit", "blocks", "pixels", "hexagon", "low resolution", "hide", "game"],
        params: [
            .px("size", "Cell Size", 28, 2...400, "How big each cell is", slider: 4...120),
            .choice("shape", "Shape", "squares", [("squares", "Squares"), ("hexagons", "Hexagons"), ("triangles", "Triangles"), ("diamonds", "Diamonds"), ("dots", "Dots")], "The shape of the cells"),
            .percent("gap", "Gaps", 0, 0...80, "Space between the cells"),
            .percent("bevel", "Bevel", 0, 0...100, "Lit, raised edges, like little keys"),
            .integer("steps", "Color Steps", 0, 0...12, "Fewer colors, for a game look; 0 keeps them all"),
            .color("ground", "Gap Color", "#0B0B10", "What shows between the cells; make it clear to see through"),
        ],
        presets: [
            EffectPreset("Game", ["size": 16, "steps": 5]),
            EffectPreset("Honeycomb", ["size": 44, "shape": "hexagons", "gap": 8, "bevel": 45]),
            EffectPreset("Triangles", ["size": 52, "shape": "triangles"]),
            EffectPreset("Dots on Black", ["size": 18, "shape": "dots", "gap": 12]),
            EffectPreset("Keys", ["size": 48, "gap": 12, "bevel": 80]),
        ],
        passes: [.blur(scale: 0.5) { $0["size"] * 0.55 }, .run("effect")],
        shader: grid + """
        // The cell that q (in cells) lies in: xy its middle, z how far away its edge is.
        static float3 cellAt(float2 q, int shape) {
          if (shape == 1) {
            // Two rectangular lattices make up the hexagons; the nearer middle wins.
            float2 r = float2(1.0, 1.7320508), a = (floor(q / r) + 0.5) * r, b = round(q / r) * r, c = length(q - a) < length(q - b) ? a : b, o = abs(q - c);
            return float3(c, 0.5 - max(o.x, dot(o, float2(0.5, 0.8660254))));
          }
          if (shape == 2) {
            float e = 1.45; q /= e;
            float2 s = float2(q.x - q.y * 0.5773503, q.y * 1.1547005), i = floor(s), f = s - i; bool up = f.x + f.y < 1.0;
            float2 m = i + (up ? 0.3333333 : 0.6666667);
            float d = up ? min3(f.x, f.y, 1.0 - f.x - f.y) : min3(1.0 - f.x, 1.0 - f.y, f.x + f.y - 1.0);
            return float3(float2(m.x + m.y * 0.5, m.y * 0.8660254) * e, d * 0.8660254 * e);
          }
          if (shape == 3) {
            float2 r = float2(q.x + q.y, q.y - q.x) * 0.85, i = floor(r) + 0.5, o = abs(r - i);
            return float3(float2(i.x - i.y, i.x + i.y) * 0.5882353, (0.5 - max(o.x, o.y)) * 0.8318903);
          }
          float2 c = floor(q) + 0.5, o = abs(q - c);
          return float3(c, 0.5 - (shape == 4 ? length(o) : max(o.x, o.y)));
        }
        float4 effect(FX fx, P p) {
          float size = max(p.size, 2.0), edge_ = p.gap * 0.5 * (p.shape == 2 ? 0.42 : 0.5);
          float2 q = (fx.pos - fx.size * 0.5) / size; float3 c = cellAt(q, p.shape);
          float4 t = cellColor(fx, 0, c.xy * size + fx.size * 0.5);
          float3 rgb = fewer(plain(t), float(p.steps));
          if (p.bevel > 0.0) {
            // The edge slopes away on all sides: bright where it faces the light at the top left.
            float e = 0.6 / size, wide = p.shape == 2 ? 0.10 : 0.15; float2 slope = float2(cellAt(q + float2(e, 0), p.shape).z - cellAt(q - float2(e, 0), p.shape).z, cellAt(q + float2(0, e), p.shape).z - cellAt(q - float2(0, e), p.shape).z) / (2.0 * e);
            float lit = dot(slope, float2(0.57, 0.82)) * (1.0 - smoothstep(wide * 0.6, wide, c.z - edge_));
            rgb = lit > 0.0 ? mix(rgb, float3(1.0), lit * 0.55 * p.bevel) : rgb * (1.0 + lit * 0.65 * p.bevel);
            rgb *= 1.0 + 0.10 * p.bevel * dot(q - c.xy, float2(-0.57, -0.82));
          }
          float inside = clamp((c.z - edge_) * size + (p.gap > 0.0 || p.shape == 4 ? 0.5 : 1e3), 0.0, 1.0);
          return mix(premul(p.ground) * t.a, premul(rgb, t.a), inside);
        }
        """)

    static let ledWall = EffectDef(
        "ledWall", "LED Wall", .stylize,
        about: "Shows the picture on a giant stage screen seen from close up: round lamps, dark gaps, a glow around bright spots and the seams between panels.",
        tags: ["led screen", "stage", "concert", "stadium", "display", "lamps", "billboard", "dots", "scoreboard"],
        params: [
            .px("pitch", "Lamp Spacing", 14, 4...120, "How far apart the lamps are; bigger is closer", slider: 5...50),
            .percent("lamp", "Lamp Size", 72, 35...100, "How much of its place each lamp fills; small ones shine brighter"),
            .percent("glow", "Glow", 50, 0...150, "Light that spills over the gaps"),
            .percent("brightness", "Brightness", 125, 20...300, "How hard the lamps shine"),
            .choice("kind", "Lamps", "one", [("one", "One Color Each"), ("three", "Red, Green, Blue")], "Every lamp mixes its color itself, or is made of three"),
            .percent("seams", "Panel Seams", 40, 0...100, "Lines between the panels and small differences in their color"),
            .integer("panel", "Lamps per Panel", 20, 4...96, "How many lamps are in one panel, side by side"),
        ],
        presets: [
            EffectPreset("Stadium", ["pitch": 8, "glow": 80, "brightness": 150, "panel": 32]),
            EffectPreset("Very Close", ["pitch": 44, "kind": "three", "lamp": 80, "glow": 35]),
            EffectPreset("Old Sign", ["pitch": 26, "lamp": 58, "glow": 70, "seams": 90, "panel": 8, "brightness": 105]),
        ],
        passes: [
            .blur(scale: 0.5, linear: true) { $0["pitch"] * 0.55 },
            .run("lamps"),
            .blur(scale: 0.5, linear: true) { $0["pitch"] * (0.7 + $0["glow"] * 0.012) + 1 },
            .blur(scale: 0.25, linear: true, input: 1) { $0["pitch"] * 3 + 14 },
            .run("wall"),
        ],
        showcase: ["pitch": 34],
        shader: grid + """
        // Panels are never quite alike.
        static float3 panelTint(float2 cell, float n, float seams) { return 1.0 + (hash32(floor(cell / n) + 7.0) - 0.5) * 0.14 * seams; }
        float4 lamps(FX fx, P p) {
          float pitch = max(p.pitch, 3.0); float2 q = (fx.pos - fx.size * 0.5) / pitch, cell = floor(q), f = q - cell - 0.5;
          float4 t = cellColor(fx, 0, (cell + 0.5) * pitch + fx.size * 0.5);
          float3 light = toLinear(plain(t)) * p.brightness * pow(0.72 / p.lamp, 1.2) * panelTint(cell, float(p.panel), p.seams); float r = 0.5 * p.lamp;
          float3 on;
          if (p.kind == 0) {
            float d = length(f) / r;
            // Brightest where the diode sits, dimmer towards the rim of the lens.
            on = light * clamp((1.0 - d) * r * pitch + 0.5, 0.0, 1.0) * (1.15 - 0.45 * d * d);
          } else {
            // Three diodes in a triangle, each in its own color.
            float3 d = float3(length(f - float2(0, -0.22) * p.lamp * 1.2), length(f - float2(-0.2, 0.13) * p.lamp * 1.2), length(f - float2(0.2, 0.13) * p.lamp * 1.2)) / (r * 0.44);
            float3 a = clamp((1.0 - d) * r * 0.44 * pitch + 0.5, 0.0, 1.0) * (1.25 - 0.5 * d * d) * light * 2.6;
            on = float3(a.x, 0.06 * a.x, 0.03 * a.x) + float3(0.05 * a.y, a.y, 0.08 * a.y) + float3(0.05 * a.z, 0.10 * a.z, a.z);
          }
          return premul(toGamma(on), t.a);
        }
        float4 wall(FX fx, P p) {
          float pitch = max(p.pitch, 3.0); float2 q = (fx.pos - fx.size * 0.5) / pitch, cell = floor(q), f = q - cell - 0.5;
          float4 on = fx.pass(1, fx.uv), near = fx.pass(2, fx.uv), far = fx.pass(3, fx.uv); float a = cellColor(fx, 0, (cell + 0.5) * pitch + fx.size * 0.5).a;
          // The black face of the panel, with a little shine on each lens.
          float r = 0.5 * p.lamp, d = length(f) / r, fine = smoothstep(3.0, 7.0, pitch);
          float3 face = float3(0.010, 0.010, 0.012) * (1.0 + 0.6 * smoothstep(0.42, 0.5, abs(f.y))) + 0.016 * fine * clamp((1.0 - d) * r * pitch, 0.0, 1.0) * smoothstep(0.7, 0.0, length(f / r + 0.35));
          float2 side = abs(fract((q + float(p.panel) * 0.5) / float(p.panel) + 0.5) - 0.5) * float(p.panel) * pitch / fx.px;
          float seam = p.seams * (1.0 - smoothstep(0.6, 1.8, min(side.x, side.y)));
          float3 c = face + toLinear(on.rgb) + (toLinear(near.rgb) * 0.55 + toLinear(far.rgb) * 0.45) * p.glow * (1.0 - 0.35 * fine * smoothstep(0.9, 1.1, d));
          c = c * (1.0 - 0.75 * seam) + 0.012 * seam;
          // Lamps that run into each other would look brighter than lamps with dark gaps between them.
          c *= mix(0.88, 1.0, fine);
          // Very bright lamps burn out to white.
          c = c / (1.0 + max(max3(c.r, c.g, c.b) - 0.8, 0.0) * 0.6) + max(max3(c.r, c.g, c.b) - 1.0, 0.0) * 0.12;
          return premul(clamp(toGamma(c), 0.0, 1.0), a);
        }
        """)

    static let crossStitch = EffectDef(
        "crossStitch", "Cross Stitch", .stylize,
        about: "Embroiders the picture in little crosses of colored thread on woven cloth, like a hand-stitched sampler.",
        tags: ["embroidery", "thread", "needlework", "sewing", "fabric", "craft", "sampler", "patch", "stitched"],
        params: [
            .px("size", "Stitch Size", 15, 5...120, "How big each cross is", slider: 8...50),
            .percent("thickness", "Thread", 70, 20...100, "How thick the thread is; thin thread lets the cloth show"),
            .integer("steps", "Thread Colors", 8, 0...12, "Fewer kinds of thread; 0 has every color"),
            .percent("bare", "Bare Cloth", 12, 0...100, "Leaves out the stitches where the picture is about as bright as the cloth"),
            .percent("relief", "Depth", 60, 0...100, "Light and shadow on the thread"),
            .color("cloth", "Cloth", "#EDE6D6", "The fabric under the stitches"),
        ],
        presets: [
            EffectPreset("Fine Work", ["size": 9, "steps": 12]),
            EffectPreset("Big Stitches", ["size": 34, "thickness": 80]),
            EffectPreset("Old Sampler", ["size": 17, "steps": 4, "bare": 45, "cloth": "#D8C6A0"]),
            EffectPreset("On Black", ["cloth": "#16161B", "bare": 30]),
        ],
        passes: [.blur(scale: 0.5) { $0["size"] * 0.55 }, .run("effect")],
        showcase: ["size": 44],
        shader: PaintKit.relief + grid + """
        // One thread of a cross, running along d through the middle of the cell: x how much of the pixel it covers, y how much light it gets, z how far along it this is.
        static float3 strand(float2 f, float2 d, float width, float size, float relief) {
          float along = dot(f, d), across = dot(f, float2(-d.y, d.x)), rest = 0.7071 - abs(along);
          // It gets narrow where it goes down through the cloth.
          float w = width * sqrt(clamp(rest / (1.5 * width), 0.0, 1.0)) + 1e-4, s = clamp(across / w, -1.0, 1.0);
          float3 n = float3(float2(-d.y, d.x) * s + d * 0.5 * smoothstep(0.4, 0.7071, abs(along)) * sign(along), sqrt(1.0 - s * s) + 0.25);
          float light = dot(normalize(n), normalize(float3(-0.55, -0.75, 0.75)));
          // Two plies, twisted around each other.
          float ply = abs(cos((along * 3.4 + s * 0.42) * PI));
          return float3(clamp((w - abs(across)) * size + 0.5, 0.0, 1.0), mix(0.92, (0.52 + 0.62 * light) * (0.80 + 0.26 * sqrt(ply)), relief), along);
        }
        float4 effect(FX fx, P p) {
          float size = max(p.size, 3.0); float2 q = (fx.pos - fx.size * 0.5) / size, cell = floor(q), f = q - cell - 0.5;
          float4 t = cellColor(fx, 0, (cell + 0.5) * size + fx.size * 0.5); float3 own = fewer(plain(t), float(p.steps)) * (0.95 + 0.1 * hash12(cell + 3.0));
          float fine = smoothstep(4.0, 10.0, size), width = 0.31 * p.thickness;
          // The cloth: threads over and under each other, with a hole where four stitches meet.
          float hole = length(abs(f) - 0.5);
          float3 cloth = p.cloth.rgb * mix(0.93, (0.80 + 0.34 * weave(q * 4.0, size * 0.25)) * (1.0 - 0.6 * smoothstep(0.17, 0.05, hole)), fine), rgb = cloth;
          float3 apart = rgb2oklab(own) - rgb2oklab(p.cloth.rgb);
          if (length(apart) > p.bare * 0.4 || p.bare == 0.0) {
            float3 low = strand(f, float2(0.7071, -0.7071), width, size, p.relief), high = strand(f, float2(0.7071, 0.7071), width, size, p.relief);
            // Shadows: of the cross on the cloth, and of the upper thread on the lower one.
            float near = min(abs(f.x + f.y), abs(f.x - f.y)) * 0.7071 - width;
            rgb *= 1.0 - 0.5 * p.relief * smoothstep(0.10, 0.0, near);
            rgb = mix(rgb, own * low.y * (1.0 - 0.45 * p.relief * smoothstep(width + 0.13, width, abs(low.z))), low.x);
            rgb = mix(rgb, own * high.y * 1.06, high.x);
            // Stitches too small to be seen: the average of a whole one, thread and cloth with their shadows.
            float open = 1.0 - p.thickness * (0.835 - 0.3 * max(0.0, p.thickness - 0.68)); open *= open;
            rgb = mix(own * 0.95 * (1.0 - open) * (1.0 - 0.105 * p.relief) + cloth * open * (1.0 - p.relief * (0.09 + 0.33 * p.thickness)), rgb, fine);
          }
          return premul(rgb, smoothstep(0.35, 0.65, t.a));  // a stitch is there or it isn't
        }
        """)

    static let knitted = EffectDef(
        "knitted", "Knitted", .stylize,
        about: "Knits the picture from rows of V-shaped wool stitches, like the front of a cozy sweater.",
        tags: ["wool", "sweater", "yarn", "fabric", "winter", "jumper", "craft", "textile"],
        params: [
            .px("size", "Stitch Size", 24, 6...160, "How wide each stitch is", slider: 10...70),
            .percent("relief", "Depth", 65, 0...100, "How round and deep the stitches look"),
            .percent("wool", "Wool", 50, 0...100, "Loose fibers and uneven yarn; none is smooth cotton"),
            .integer("steps", "Yarn Colors", 10, 0...12, "Fewer colors of yarn; 0 has every color"),
        ],
        presets: [
            EffectPreset("Chunky Wool", ["size": 48, "wool": 85, "relief": 80]),
            EffectPreset("Fine Jersey", ["size": 13, "wool": 20, "relief": 50, "steps": 0]),
            EffectPreset("Holiday Sweater", ["size": 22, "steps": 4]),
        ],
        passes: [.blur(scale: 0.5) { $0["size"] * 0.5 }, .run("effect")],
        showcase: ["size": 60],
        shader: grid + """
        float4 effect(FX fx, P p) {
          float size = max(p.size, 4.0), tall = 0.76; float2 q = (fx.pos - fx.size * 0.5) / size;
          // Rows wander a little, as they do when knitted by hand.
          q += 0.09 * p.wool * noise2(float3(q * 0.35, 1.0));
          float column = floor(q.x), u = q.x - column - 0.5, side = u < 0.0 ? -1.0 : 1.0, row = floor(q.y / tall), fine = smoothstep(5.0, 13.0, size);
          float2 a = float2(0.035, 0.62), d = float2(0.35, -0.937); float len = 1.12;
          float4 found = 0.0; float cover = 0.0;
          float4 base = cellColor(fx, 0, float2(column + 0.5, (row + 0.5) * tall) * size + fx.size * 0.5);
          // Each stitch is two plump strands that meet at the bottom. The foot of the one above lies over the head of the one below.
          for (int k = -1; k <= 1 && cover < 1.0; k++) {
            float r = row + float(k); float2 id = float2(column, r), f = float2(abs(u), q.y - (r + 0.5) * tall) - a;
            float3 rnd = hash32(id * 1.7 + (side > 0.0 ? 5.0 : 77.0)) - 0.5;
            float t = dot(f, d) / len, across = dot(f, float2(-d.y, d.x)) + 0.045 * sin(t * PI);
            float fuzz = p.wool * fine * (vnoise(float2(t * 9.0, across * 26.0) + id * 7.0) - 0.5), z = 2.0 * t - 1.0;
            float w = (0.205 + 0.03 * rnd.x * p.wool) * pow(max(0.0, 1.0 - pow(abs(z), 2.6)), 0.55) + fuzz * 0.05;
            if (t < -0.06 || t > 1.06 || w < 0.01) continue;
            float s = across / w, k_ = clamp((w - abs(across)) * size + 0.5, 0.0, 1.0) * clamp(min(t + 0.06, 1.06 - t) * len * size, 0.0, 1.0) * (1.0 - cover);
            if (k_ <= 0.0) continue;
            float4 c = cellColor(fx, 0, float2(column + 0.5, (r + 0.5) * tall) * size + fx.size * 0.5); s = clamp(s, -1.0, 1.0);
            // Round, lit from above left, twisted, and dark where it goes under the next stitch.
            float3 n = normalize(float3(float2(-d.y * side, d.x) * s + float2(d.x * side, d.y) * z * 0.55, sqrt(1.0 - s * s) + 0.3));
            float light = dot(n, normalize(float3(-0.45, -0.75, 0.8))), ply = abs(cos((t * 2.3 - s * 1.15) * PI));
            float shade = (0.52 + 0.70 * light) * (1.0 - 0.38 * s * s); shade *= mix(1.0, 0.76 + 0.32 * sqrt(ply), 0.45 + 0.4 * p.wool);
            shade *= 1.0 - 0.55 * smoothstep(0.62, 0.95, t); shade *= 1.0 + fuzz * 0.7;
            float3 yarn = fewer(plain(c), float(p.steps)) * (1.0 + 0.16 * p.wool * rnd.y);
            found += float4(yarn * mix(0.95, shade, p.relief), 1.0) * k_; cover += k_;
          }
          // Between the stitches it is dark.
          float3 flat_ = fewer(plain(base), float(p.steps)), rgb = found.rgb + flat_ * mix(0.8, 0.22, p.relief) * (1.0 - cover);
          return premul(mix(flat_ * (1.0 - 0.36 * p.relief), rgb, fine), smoothstep(0.35, 0.65, base.a));
        }
        """)

    static let toyBricks = EffectDef(
        "toyBricks", "Toy Bricks", .stylize,
        about: "Builds the picture from plastic toy bricks with round studs in a few bright colors. Plain areas get bigger bricks.",
        tags: ["building blocks", "blocks", "studs", "lego", "plastic", "toy", "kids", "game", "plates"],
        params: [
            .px("size", "Stud Spacing", 32, 8...240, "How big a brick with one stud is", slider: 14...100),
            .choice("colors", "Colors", "toy", [("toy", "Toy Colors"), ("own", "The Picture's"), ("gray", "Grays")], "A box of bright bricks, or bricks in every color"),
            .percent("studs", "Studs", 65, 0...100, "How far the studs stand out"),
            .percent("gloss", "Gloss", 50, 0...100, "Shine of the plastic"),
            .toggle("join", "Bigger Bricks", true, "Joins neighbors of one color into bricks of two, four or eight studs"),
            .angle("light", "Light", -125, "Where the light comes from; -90 is above"),
        ],
        presets: [
            EffectPreset("Tiny Pieces", ["size": 17, "join": false]),
            EffectPreset("Big Blocks", ["size": 70, "studs": 80]),
            EffectPreset("Every Color", ["colors": "own", "size": 26]),
            EffectPreset("Gray Set", ["colors": "gray", "gloss": 35]),
        ],
        passes: [.blur(scale: 0.5) { $0["size"] * 0.5 }, .run("sort", scale: 0.25), .run("build")],
        showcase: ["size": 62],
        shader: grid + """
        // What is in the box.
        constant float3 toys[] = {
          float3(0.96, 0.96, 0.95), float3(0.70, 0.72, 0.74), float3(0.42, 0.44, 0.47), float3(0.24, 0.25, 0.28), float3(0.09, 0.09, 0.11),
          float3(0.84, 0.11, 0.12), float3(0.50, 0.07, 0.10), float3(0.98, 0.47, 0.08), float3(0.99, 0.81, 0.10), float3(1.00, 0.93, 0.55), float3(0.90, 0.80, 0.60),
          float3(0.67, 0.50, 0.32), float3(0.37, 0.20, 0.12), float3(0.98, 0.76, 0.62), float3(0.66, 0.82, 0.16), float3(0.13, 0.58, 0.24), float3(0.05, 0.28, 0.17),
          float3(0.45, 0.60, 0.50), float3(0.55, 0.80, 0.93), float3(0.05, 0.42, 0.78), float3(0.06, 0.16, 0.38), float3(0.04, 0.60, 0.62), float3(0.45, 0.55, 0.70),
          float3(0.72, 0.62, 0.85), float3(0.38, 0.18, 0.56), float3(0.22, 0.10, 0.32), float3(0.97, 0.62, 0.76), float3(0.85, 0.22, 0.52), float3(0.52, 0.12, 0.38),
          float3(0.45, 0.45, 0.17), float3(0.66, 0.33, 0.10), float3(0.15, 0.66, 0.86), float3(0.98, 0.42, 0.38), float3(0.53, 0.33, 0.84)
        };
        static float size_(P p) { return max(p.size, 7.0); }
        // One color for all of the cell this pixel lies in.
        float4 sort(FX fx, P p) {
          float size = size_(p); float2 cell = floor((fx.pos - fx.size * 0.5) / size); float4 t = cellColor(fx, 0, (cell + 0.5) * size + fx.size * 0.5); float3 c = plain(t);
          t.a = smoothstep(0.35, 0.65, t.a);  // there are no half bricks
          if (p.colors == 1) return float4(fewer(c, 14.0), t.a);
          if (p.colors == 2) return float4(float3(round(luma(c) * 6.0) / 6.0) * float3(0.88, 0.90, 0.92) + 0.06, t.a);
          float3 lab = rgb2oklab(pow(c, 0.88)), best = 0.0; float least = 1e9;
          for (int i = 0; i < 34; i++) { float3 e = (rgb2oklab(toys[i]) - lab) * float3(1.0, 1.35, 1.35); float d = dot(e, e); if (d < least) { least = d; best = toys[i]; } }
          return float4(best, t.a);
        }
        static float4 at(FX fx, float2 cell, float size) { return fx.passT[1].sample(smpNearest, fx.map((cell + 0.5) * size / fx.size + 0.5)); }
        static bool same(FX fx, float2 from, int2 n, float4 c, float size) {
          for (int y = 0; y < n.y; y++) for (int x = 0; x < n.x; x++) if (any(abs(at(fx, from + float2(x, y), size) - c) > 0.02)) return false;
          return true;
        }
        float4 build(FX fx, P p) {
          float size = size_(p), fine = smoothstep(6.0, 14.0, size); float2 q = (fx.pos - fx.size * 0.5) / size, cell = floor(q), f = q - cell - 0.5; float4 c = at(fx, cell, size);
          // The biggest brick that fits in here: all of its cells must have this color.
          float2 from = cell, n = 1.0;
          if (p.join) {
            float2 two = floor(cell * 0.5) * 2.0; float lane = fmod(abs(two.y * 0.5), 2.0) * 2.0; float2 four = float2(floor((cell.x - lane) * 0.25) * 4.0 + lane, two.y);
            if (same(fx, four, int2(4, 2), c, size)) { from = four; n = float2(4, 2); }
            else if (same(fx, two, int2(2, 2), c, size)) { from = two; n = 2.0; }
            else if (same(fx, float2(two.x, cell.y), int2(2, 1), c, size)) { from = float2(two.x, cell.y); n = float2(2, 1); }
            else if (same(fx, float2(cell.x, two.y), int2(1, 2), c, size)) { from = float2(cell.x, two.y); n = float2(1, 2); }
          }
          float2 l = float2(cos(p.light), sin(p.light)), o = q - from - n * 0.5; float3 rnd = hash32(from + 5.0);
          float3 rgb = c.rgb * (0.97 + 0.06 * rnd.x) + 0.02;
          // The flat top, a little brighter towards the light, with rounded edges and a dark line around it.
          rgb *= 1.0 + 0.07 * dot(o / n, l);
          // Lines and rims can't get finer than a pixel, only fainter: left is how much of theirs that leaves.
          float side = -sdBox(o, n * 0.5, 0.03), pixel = max(1.0 / size, 0.031), left = 0.031 / pixel; float2 e = float2(sdBox(o + float2(0.01, 0), n * 0.5, 0.03), sdBox(o + float2(0, 0.01), n * 0.5, 0.03)) + side;
          float facing = dot(e / 0.01, l), rim = 1.0 - smoothstep(0.065 - 0.5 * pixel, 0.065 + 0.5 * pixel, side);
          rgb = facing > 0.0 ? mix(rgb, float3(1.0), rim * facing * 0.38) : rgb * (1.0 + rim * facing * 0.42);
          rgb *= 1.0 - 0.75 * left * (1.0 - smoothstep(0.0, pixel, side - 0.004));
          // The stud: its shadow, its side, its top.
          float r = 0.30, d = length(f), wide = pixel; float2 away = f / max(d, 1e-4);
          float2 s = f + l * 0.13 * p.studs; float shadow = smoothstep(r + 0.07, r - 0.05, length(s)) * smoothstep(r - wide, r + wide, d);
          rgb *= 1.0 - 0.52 * p.studs * shadow;
          float in = smoothstep(r + wide * 0.5, r - wide * 0.5, d), lip = smoothstep(0.045 + wide, 0.0, abs(d - r + 0.03)) * 0.076 / (0.045 + wide), turned = dot(away, l);
          rgb = mix(rgb, c.rgb * (1.02 + 0.10 * dot(f, l) / r) + 0.03, in * min(1.0, p.studs * 3.0));
          rgb = turned > 0.0 ? mix(rgb, float3(1.0), in * lip * turned * (0.25 + 0.45 * p.gloss) * p.studs) : rgb * (1.0 + in * lip * turned * 0.45 * p.studs);
          // A window reflected in the plastic.
          float shine = exp(-dot(o - l * n * 0.30, o - l * n * 0.30) * 5.0) * 0.16 + in * exp(-dot(f - l * 0.15, f - l * 0.15) * 70.0) * 0.45;
          rgb += (0.35 + 0.65 * c.rgb) * shine * p.gloss;
          return premul(mix(c.rgb * 0.955 + 0.03, clamp(rgb, 0.0, 1.0), 0.35 + 0.65 * fine), c.a);
        }
        """)
}
