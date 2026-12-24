import EditCore

extension PrintEffects {
    static let twoInk = EffectDef(
        "twoInk", "Two-Ink Print", .print,
        about: "Rebuilds the picture from two or three bright inks on paper, with grainy tints, slipped layers and uneven ink, like a zine from a stencil duplicator.",
        tags: ["riso", "risograph", "spot color", "duotone", "stencil", "poster", "grain", "risography", "art print", "misregistration", "gig poster", "offset", "two colors"],
        params: [
            .percent("ink", "Ink", 100, 20...200, "How much ink is laid down"),
            .color("first", "First Ink", "#1F4FA3"),
            .color("second", "Second Ink", "#FF4F86"),
            .toggle("three", "Third Ink", false, "One more color for the brightest tints"),
            .color("third", "Third Ink Color", "#FFD21F").when("three", "true"),
            .choice("split", "Split", "color", [("color", "By Color"), ("tone", "By Brightness")],
                    "By color comes close to the picture; by brightness puts the first ink in the dark parts and the second in the middle"),
            .choice("tint", "Tints", "grain", [("grain", "Grain"), ("dots", "Dots"), ("lines", "Lines")], "How lighter shades are made").in("Tints"),
            .px("size", "Tint Size", 2.6, 1...40, "How coarse the tints are", slider: 1...16).in("Tints"),
            .px("shift", "Misregistration", 5, 0...100, "How far the inks slip apart", slider: 0...24).in("Print"),
            .percent("uneven", "Uneven Ink", 40, 0...100, "Blotches and specks where the ink didn't take").in("Print"),
            .color("paper", "Paper", "#F7F1E3").in("Print"),
        ],
        presets: [
            EffectPreset("Blue & Pink", ["first": "#1F4FA3", "second": "#FF4F86", "split": "tone", "size": 4, "shift": 9, "uneven": 60]),
            EffectPreset("Teal & Orange", ["first": "#00697A", "second": "#FF6B2D", "split": "tone"]),
            EffectPreset("Three Inks", ["first": "#1F4FA3", "second": "#FF4F86", "three": true, "third": "#FFD21F"]),
            EffectPreset("Green Zine", ["first": "#19603C", "second": "#FF8FB3", "split": "tone", "tint": "dots", "size": 9]),
            EffectPreset("Violet & Mint", ["first": "#4A34B0", "second": "#4FDDB0", "split": "tone", "tint": "lines", "size": 8, "shift": 8]),
        ],
        passes: [.blur(scale: 0.25) { _ in 120 }, .run("effect")],
        assets: [.blueNoise],
        showcase: ["size": 6, "shift": 10],
        shader: PrintMetal.screens + PrintMetal.paper + PrintMetal.shapes + """

        // How much of each ink comes closest to a color: each in turn makes up for what the others leave.
        static float3 shares(P p, float3 v) {
          v = clamp((v - 0.5) * 1.12 + 0.5, 0.0, 1.0);
          if (p.split == 1) {
            float d = 1.0 - luma(v);
            return float3(smoothstep(0.38, 1.0, d), smoothstep(0.02, 0.60, d) * (1.0 - 0.45 * smoothstep(0.7, 1.0, d)),
                smoothstep(0.0, 0.35, d) * smoothstep(0.85, 0.35, d) * 0.8);
          }
          float3 w = float3(0.65, 1.0, 0.5), t = (1.0 - v / max(p.paper.rgb, 0.2)) * w, a = 0.0;
          float3 d[3] = { (1.0 - p.first.rgb) * w, (1.0 - p.second.rgb) * w, (1.0 - p.third.rgb) * w }; int n = p.three ? 3 : 2;
          for (int k = 0; k < 6; k++) for (int i = 0; i < n; i++) {
            float3 rest = t; for (int j = 0; j < n; j++) if (j != i) rest -= a[j] * d[j];
            a[i] = clamp(dot(rest, d[i]) / max(dot(d[i], d[i]), 1e-3), 0.0, 1.0);
          }
          return a;
        }

        static float layer(FX fx, P p, int which, float2 slip, float angle) {
          // Each ink is a pass of its own through the machine: moved and turned a little.
          float2 pos = turn(fx.pos - fx.size * 0.5, slip.x / fx.size.y * 0.7) + fx.size * 0.5 - slip, q = pos / fx.px;
          // Dark surroundings are lifted a little, or dark footage drowns in ink.
          float2 at = pos / fx.size; float3 v = evened(plain(fx.src(at)), min(luma(plain(fx.pass(0, at))), 0.5), 0.5, 0.36); float share = clamp(shares(p, v)[which] * p.ink, 0.0, 1.0), k = 0.0;
          float cell = max(p.size, 0.01);
          if (p.tint == 0) {
            // The grain of a stencil: soft blue noise, one grain a cell, turned so that no rows show.
            float n = fx.auxT[0].sample(smpRepeat, turn(q, 0.46 + 0.8 * float(which)) / (cell / fx.px) / 128.0 + 0.37 * float(which)).r;
            n = clamp((n - 0.5) * 1.35 + 0.5, 0.0, 1.0); k = smoothstep(n - 0.16, n + 0.16, share * 1.32 - 0.16);
          } else {
            float2 c = turn(pos, angle) / cell, d = fract(c) - 0.5; float e = dotDistance(d, share, p.tint == 1 ? 0 : 2) * cell;
            k = smoothstep(0.7, -0.7, e);
          }
          // Too fine to be drawn: an even tint with as much ink as the grain or the dots would have.
          k = p.tint == 0 ? mix(smoothstep(0.09, 0.91, share), k, smoothstep(0.6, 1.4, cell)) : mix(share, k, smoothstep(1.6, 3.2, cell));
          return k * (1.0 - thinInk(q + float(which) * 371.0, p.uneven)) * (0.97
              - 0.06 * p.uneven * vnoise(float2(3.0, q.y * 0.02 + float(which) * 9.0)));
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

    static let screenPrint = EffectDef(
        "screenPrint", "Screen Print", .print,
        about: "Turns the picture into a flat poster of a few solid inks, with halftone dots where one shade runs into the next and slightly slipped layers.",
        tags: ["silkscreen", "serigraph", "poster", "posterize", "pop art", "flat", "gig poster", "art print", "t-shirt print", "poster art", "silk", "merch"],
        params: [
            .integer("inks", "Inks", 4, 1...4, "How many layers are printed on the paper"),
            .choice("colors", "Colors", "beach", [("beach", "Beach"), ("night", "Night"), ("alarm", "Red Alarm"), ("forest", "Forest"), ("candy", "Candy"), ("own", "Own Colors")], "The set of inks, from dark to light"),
            .color("ink1", "Darkest Ink", "#1B1340").when("colors", "own"),
            .color("ink2", "Dark Ink", "#7A3BD1").when("colors", "own"),
            .color("ink3", "Middle Ink", "#FF5C93").when("colors", "own"),
            .color("ink4", "Light Ink", "#FFC27A").when("colors", "own"),
            .color("paper", "Paper", "#FFF3DE").when("colors", "own"),
            .percent("balance", "Light and Dark", 0, -100...100, "Gives more room to the dark inks or to the paper"),
            .percent("halftone", "Halftone", 55, 0...100, "How far dots carry one shade into the next; 0 keeps hard edges").in("Shades"),
            .px("size", "Dot Size", 9, 2...80, "From one dot to the next", slider: 4...30).when("halftone", over: 0).in("Shades"),
            .px("smooth", "Smoothness", 3, 0...40, "Rounds the shapes and drops small detail", slider: 0...16).in("Shades"),
            .px("shift", "Misregistration", 4, 0...80, "How far the layers slip apart", slider: 0...20).in("Print"),
            .percent("wear", "Uneven Ink", 30, 0...100, "Specks and thin patches").in("Print"),
        ],
        presets: [
            EffectPreset("Beach", ["colors": "beach", "halftone": 15, "smooth": 7, "shift": 6, "wear": 45]),
            EffectPreset("Night Show", ["colors": "night", "halftone": 80, "size": 12]),
            EffectPreset("Red Alarm", ["colors": "alarm", "inks": 3, "halftone": 30, "smooth": 5]),
            EffectPreset("Hard Cut", ["colors": "own", "halftone": 0, "smooth": 7, "shift": 2]),
            EffectPreset("Candy Shop", ["colors": "candy", "size": 16, "halftone": 90, "shift": 7]),
        ],
        passes: [.blur { $0["smooth"] }, .blur(scale: 0.25, input: -1) { _ in 90 }, .run("effect")],
        showcase: ["size": 17, "shift": 7],
        shader: PrintMetal.screens + PrintMetal.paper + """

        // From the paper to the darkest ink.
        constant uint sets[] = {
          0xFDF1D8, 0xFFCB6B, 0xF26B4E, 0x2E7F8F, 0x14233F,  0xFFE8C9, 0xFF9A76, 0xE23E80, 0x57309A, 0x191238,
          0xF7ECDD, 0xF3A58C, 0xDD3A2E, 0x861C22, 0x1B1215,  0xF6F0D8, 0xE9C65B, 0x7FAE5A, 0x2C6B50, 0x10271F,
          0xFFF7EC, 0x7FE3DC, 0xFF9CC4, 0xF2478A, 0x3A1B60 };
        static float3 ink(P p, int i) {
          if (p.colors == 5) return i == 0 ? p.paper.rgb : (i == 1 ? p.ink4.rgb : (i == 2 ? p.ink3.rgb : (i == 3 ? p.ink2.rgb : p.ink1.rgb)));
          uint v = sets[p.colors * 5 + i]; return float3((v >> 16) & 255, (v >> 8) & 255, v & 255) / 255.0;
        }
        // Brightness, evened out against its surroundings so that every ink gets a share.
        static float tone(FX fx, P p, float2 uv) {
          float v = luma(plain(fx.pass(0, uv))), wide = clamp(luma(plain(fx.pass(1, uv))), 0.04, 0.96);
          v = pow(clamp(v, 0.0, 1.0), mix(1.0, clamp(log(0.48) / log(wide), 0.4, 2.2), 0.55));
          return clamp((v - 0.5) * 1.25 + 0.5 + p.balance * 0.35, 0.0, 1.0);
        }

        float4 effect(FX fx, P p) {
          float2 q = fx.pos / fx.px; int n = p.inks;
          float3 c = ink(p, 0) * (1.0 + 0.07 * paperGrain(q) - 0.05 * fibers(q, 50.0, 2.0));
          const float2 slips[4] = { float2(-0.7, 0.5), float2(0.6, 0.4), float2(0.3, -0.8), float2(0.0) };
          const float angles[4] = { 0.2618, 1.309, 0.0, 0.7854 };
          for (int i = 0; i < n; i++) { // the lightest ink first, each darker one over it
            int which = i + 1 + (4 - n) * (i + 1) / n; float2 slip = slips[which - 1] * p.shift, at = fx.uv - slip / fx.size;
            float v = tone(fx, p, at), limit = 1.0 - (float(i) + 0.75) / (float(n) + 0.5), steep = max(fwidth(v), 1e-5);
            // Dots fill the ink in where the shade changes slowly; steep changes come out as clean edges by themselves.
            float room = p.halftone * 0.62 / (float(n) + 0.5), cell = max(p.size, 2.0), hard = smoothstep(-0.7, 0.7, (limit - v) / steep), k = hard;
            if (room > 0.002) {
              float share = clamp((limit + room - v) / (2.0 * room), 0.0, 1.0);
              float2 d = fract(turn(fx.pos - slip, angles[which - 1]) / cell) - 0.5;
              k = share > 0.985 ? 1.0 : smoothstep(0.7, -0.7, dotDistance(d, share, 0) * cell);
              k = mix(k, hard, smoothstep(room * 0.25, room, steep));
            }
            // Ink is a little thicker along its edge.
            float rim = k * smoothstep(3.5, 0.5, (limit - v) / steep / fx.px) * step(room * 0.05, steep);
            float3 coat = ink(p, which) * (1.0 - 0.10 * rim + 0.05 * paperGrain(q * 0.8 + float(i) * 31.0));
            c = mix(c, coat, k * 0.97 * (1.0 - thinInk(q + float(which) * 233.0, p.wear)));
          }
          return premul(clamp(c, 0.0, 1.0), fx.src().a);
        }
        """)

    static let newsprint = EffectDef(
        "newsprint", "Newspaper Print", .print,
        about: "Prints the picture like a daily paper: coarse black dots on thin gray paper, with the text of the page behind it showing through.",
        tags: ["newspaper", "halftone", "press", "clipping", "vintage", "newspapers", "article", "headline", "black and white", "daily paper", "dots", "yellowed paper"],
        params: [
            .percent("ink", "Ink", 92, 0...100, "How black the print is"),
            .px("size", "Dot Size", 9, 2...80, "From one dot to the next", slider: 3...30),
            .toggle("color", "Color Page", false, "Prints in four inks, like a Sunday supplement"),
            .percent("through", "Show-through", 55, 0...100, "How much of the back page can be seen"),
            .percent("rough", "Rough Print", 50, 0...100, "Frayed dots, specks and dry patches"),
            .percent("age", "Age", 25, 0...100, "Yellows the paper and pales the ink"),
            .percent("fold", "Fold", 30, 0...100, "The crease in the middle of the page"),
        ],
        presets: [
            EffectPreset("Morning Edition", ["size": 6.5, "ink": 100, "rough": 20, "through": 40, "age": 0, "fold": 70]),
            EffectPreset("Old Clipping", ["age": 90, "rough": 80, "ink": 88, "through": 30]),
            EffectPreset("Color Supplement", ["color": true, "size": 8, "through": 25, "fold": 0]),
            EffectPreset("Coarse Photo", ["size": 18, "ink": 95, "rough": 30]),
        ],
        passes: [.blur { $0["size"] * 0.45 }, .blur(scale: 0.25, input: -1) { _ in 120 }, .run("effect")],
        showcase: ["size": 17, "ink": 100, "through": 35],
        shader: PrintMetal.screens + PrintMetal.paper + """

        // Lines of made-up words in columns, seen from behind: 0..1.
        static float backPage(float2 q, float2 size) {
          q.x = size.x - q.x; float wide = 268.0, line = 15.0; float2 c = float2(q.x / wide, q.y / line);
          float col = floor(c.x), x = fract(c.x) * wide - 14.0, row = floor(c.y), y = fract(c.y);
          float block = floor((row + hash11(col + 3.0) * 30.0) / 34.0), into = fract((row + hash11(col + 3.0) * 30.0) / 34.0) * 34.0;
          if (into < 4.0) { // a headline
            float hy = into / 4.0 + y / 4.0, hx = x / 25.0, word = hash12(float2(floor(hx), block + col * 7.0));
            return smoothstep(0.16, 0.26, hy) * smoothstep(0.86, 0.76, hy) * step(0.2, word) * smoothstep(0.02, 0.12, fract(hx))
                * smoothstep(0.98, 0.88, fract(hx)) * step(0.0, x) * step(x, wide - 40.0);
          }
          float end = wide - 28.0 - (hash12(float2(row, col)) > 0.85 ? 120.0 * hash12(float2(col, row)) : 0.0), at = x / 6.0;
          float word = vnoise(float2(at * 0.42 + row * 37.0, col)), letters = 0.65 + 0.35 * hash12(float2(floor(at), row + col * 91.0));
          return smoothstep(0.24, 0.34, word) * letters * smoothstep(0.18, 0.34, y) * smoothstep(0.80, 0.64, y) * step(0.0, x) * step(x, end);
        }
        static float dot_(FX fx, P p, float share, float angle, float2 q, float seed) {
          float cell = max(p.size, 1.0); float2 d = fract(turn(fx.pos, angle) / cell) - 0.5; share = clamp(share, 0.0, 1.0);
          float e = dotDistance(d, share, 0) * cell + (vnoise(q * 0.9 + seed) - 0.5) * p.rough * 2.2 * fx.px, soft = max(0.7, 0.5 * fx.px);
          return share > 0.99 ? 1.0 : mix(share, smoothstep(soft, -soft, e), smoothstep(1.3, 3.0, cell)); // too small to draw: an even tint
        }

        float4 effect(FX fx, P p) {
          float2 q = fx.pos / fx.px, size = fx.size / fx.px; float3 v = clamp(plain(fx.pass(0, fx.uv)), 0.0, 1.0);
          // Press photos are lightened and hardened first, or they would drown in the ink.
          float wide = clamp(luma(plain(fx.pass(1, fx.uv))), 0.04, 0.96); v = pow(v, mix(1.0, clamp(log(0.56) / log(wide), 0.4, 1.8), 0.7));
          v = clamp((v - 0.5) * 1.75 + 0.55, 0.0, 1.0);
          // Thin gray stock with flecks of pulp.
          float3 paper = mix(float3(0.925, 0.910, 0.868), float3(0.88, 0.77, 0.57), p.age * 0.85);
          float flecks = smoothstep(0.73, 0.86, fbm(q * 0.33 + 40.0, 2));
          paper *= 1.0 + 0.16 * paperGrain(q) - 0.10 * fibers(q, 30.0, 5.0) - 0.07 * flecks;
          paper *= 1.0 - 0.10 * p.age * smoothstep(0.45, 0.75, fbm(q * 0.004, 4))
              - 0.22 * p.age * smoothstep(0.20, 0.0, min(min(fx.uv.x, 1.0 - fx.uv.x) * fx.aspect, min(fx.uv.y, 1.0 - fx.uv.y))
              + 0.08 * (vnoise(q * 0.01) - 0.5));
          float2 soak = float2(vnoise(q * 0.5), vnoise(q * 0.5 + 77.0)) * 3.0; paper *= 1.0 - 0.24 * p.through * backPage(q + soak, size);

          float thin = thinInk(q, p.rough), full = 0.3 + 0.7 * p.ink, black = full * (1.0 - 0.18 * p.age) * (1.0 - 0.75 * thin); float3 c = paper;
          if (p.color) {
            float3 t = pow(v, 0.9), cmy = 1.0 - t; float k = min3(cmy.x, cmy.y, cmy.z); k *= k; cmy = (cmy - k) / max(1.0 - k, 0.05);
            cmy = clamp((cmy - 0.04) * 1.05 - float3(0.0, 0.0, 0.25 * cmy.y), 0.0, 1.0);
            c *= mix(float3(1.0), float3(1.0, 0.89, 0.25), dot_(fx, p, cmy.z, 0.0, q, 3.0) * full);
            c *= mix(float3(1.0), float3(0.86, 0.22, 0.46), dot_(fx, p, cmy.y, 1.309, q, 9.0) * full * (1.0 - 0.5 * thin));
            c *= mix(float3(1.0), float3(0.13, 0.55, 0.76), dot_(fx, p, cmy.x, 0.2618, q, 17.0) * full * (1.0 - 0.5 * thin));
            c *= mix(float3(1.0), float3(0.17, 0.165, 0.17), dot_(fx, p, k, 0.7854, q, 23.0) * black);
          } else {
            float d = clamp((1.0 - luma(v)) * 1.03 - 0.01, 0.0, 1.0);
            c *= mix(float3(1.0), float3(0.10, 0.095, 0.10), dot_(fx, p, d, 0.7854, q, 0.0) * black);
          }
          // The page was folded once: a dark line, a light one beside it, and the lower half catches less light.
          float y = (fx.uv.y - 0.5) * size.y + (vnoise(float2(q.x * 0.03, 1.0)) - 0.5) * 3.0;
          c *= 1.0 + p.fold * (-0.30 * exp(-abs(y) / 2.2) + 0.12 * exp(-abs(y + 5.0) / 3.0) - 0.10 * step(0.0, y) * exp(-y / 160.0)
              + 0.05 * step(y, 0.0) * exp(y / 90.0));
          return premul(clamp(c, 0.0, 1.0), fx.src().a);
        }
        """)
}
