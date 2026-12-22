import VFXCore

extension PrintEffects {
    static let dither = EffectDef(
        "dither", "Dither", .print,
        about: "Draws the picture in crisp square pixels with only a few colors, mixing them in fine patterns like early computers, pocket games and photocopied zines.",
        tags: ["pixel", "1-bit", "bitmap", "bayer", "error diffusion", "8-bit", "lofi", "palette", "retro", "posterize"],
        params: [
            .percent("amount", "Dithering", 100, 0...100, "How much the colors are mixed; 0 leaves flat areas of the nearest color"),
            .choice("pattern", "Pattern", "ordered4", [
                ("ordered2", "Ordered 2×2"), ("ordered4", "Ordered 4×4"), ("ordered8", "Ordered 8×8"), ("noise", "Blue noise"), ("diffused", "Diffused"), ("crisp", "Diffused, crisp"),
                ("dots", "Dots"), ("lines", "Lines"), ("diagonal", "Diagonal lines"), ("hatch", "Crosshatch"), ("checks", "Checks"),
            ], "How the colors are mixed"),
            .px("size", "Pixel size", 4, 1...80, "How large each pixel is", slider: 1...24),
            .choice("palette", "Colors", "bw", [
                ("bw", "Black & white"), ("gray", "Four grays"), ("two", "Two own colors"), ("four", "Four own colors"), ("pocket", "Pocket green"), ("amber", "Amber terminal"),
                ("green", "Green terminal"), ("computer", "Early computer, 16 colors"), ("office", "Office computer, 16 colors"), ("magentaCyan", "Magenta and cyan"),
                ("sunset", "Sunset"), ("candy", "Candy"), ("ember", "Ember"), ("ice", "Ice"), ("picture", "The picture's own"),
            ], "The colors it may use"),
            .color("dark", "Darkest", "#1B1340").when("palette", "two", "four"),
            .color("low", "Dark", "#7A3BD1").when("palette", "four"),
            .color("high", "Light", "#FF7AB8").when("palette", "four"),
            .color("light", "Lightest", "#FFF3D6").when("palette", "two", "four"),
            .integer("levels", "Levels", 3, 2...12, "Steps from dark to light in red, green and blue").when("palette", "picture"),
            .percent("brightness", "Brightness", 0, -100...100, "Lighter or darker before the colors are picked"),
            .percent("contrast", "Contrast", 25, -100...100, "Harder or softer before the colors are picked"),
            .percent("even", "Even light", 25, 0...100, "Lifts dark parts and calms bright ones, so shapes show everywhere"),
            .percent("detail", "Detail", 40, 0...200, "Brings out edges first, so small things survive"),
            .percent("gap", "Gaps", 0, 0...50, "Thin lines between the pixels, like on an old display"),
            .number("boil", "Shuffle", 0, 0...30, .fps, "How often a second the pattern changes; 0 keeps it still", slider: 0...15),
        ],
        presets: [
            EffectPreset("1-Bit", ["pattern": "crisp", "size": 3, "palette": "bw", "contrast": 20, "even": 50]),
            EffectPreset("Pocket Green", ["pattern": "ordered4", "size": 6, "palette": "pocket", "gap": 14, "even": 40, "brightness": 8]),
            EffectPreset("Zine", ["pattern": "diffused", "size": 3, "palette": "two", "dark": "#1D1A2B", "light": "#FF9FC6", "contrast": 45, "boil": 6]),
            EffectPreset("Old Terminal", ["pattern": "lines", "size": 4, "palette": "amber", "contrast": 30]),
            EffectPreset("Early Computer", ["pattern": "ordered4", "size": 6, "palette": "computer"]),
            EffectPreset("Candy", ["pattern": "ordered8", "size": 5, "palette": "candy"]),
            EffectPreset("Newspaper Dots", ["pattern": "dots", "size": 2, "palette": "two", "dark": "#231F20", "light": "#EDE6D6"]),
        ],
        passes: [.blur(scale: 0.25) { _ in 110 }, .run("shrink"), .run("pick", times: { ["diffused", "crisp"].contains($0.text("pattern")) ? 64 : 1 }), .run("show")],
        assets: [.blueNoise], animated: true,
        shader: PrintMetal.cells + """

        // Built-in palettes from dark to light, one after the other, and where each starts and how many colors it has.
        constant uint inks[] = {
          0x000000, 0xFFFFFF, 0x000000, 0x555555, 0xAAAAAA, 0xFFFFFF, 0x12301C, 0x356B3C, 0x8BAB3F, 0xC4D66A, 0x120800, 0x6E3B00, 0xD98A10, 0xFFC65C, 0x00140A, 0x0C5A2C, 0x2CC864, 0xB6FFC8,
          0x000000, 0x312C9E, 0x54390A, 0x8C3036, 0x4A4A4C, 0x8C3D98, 0x95552A, 0x7C7C7E, 0x55A94E, 0xCB6A68, 0x716EE0, 0x74CCC7, 0xB1B1B3, 0xEAE974, 0xA6F099, 0xFFFFFF,
          0x000000, 0x0000AA, 0xAA0000, 0xAA00AA, 0x555555, 0x00AA00, 0xAA5500, 0x5555FF, 0x00AAAA, 0xFF5555, 0xFF55FF, 0xAAAAAA, 0x55FF55, 0x55FFFF, 0xFFFF55, 0xFFFFFF,
          0x000000, 0xFF55FF, 0x55FFFF, 0xFFFFFF, 0x1A1034, 0x521E6E, 0xA82F78, 0xEE5E5C, 0xFFA55A, 0xFFE9AE, 0x35245C, 0x7B5BE0, 0xFF6FB5, 0x7FE0E8, 0xFFE58A, 0xFFF9F4,
          0x12040A, 0x6E1414, 0xDB4319, 0xFFB04A, 0xFFF3CF, 0x081A38, 0x1E5EA6, 0x6CC4EA, 0xF1FCFF };
        constant int2 sets[] = { int2(0, 2), int2(2, 4), int2(0, 2), int2(0, 4), int2(6, 4), int2(10, 4), int2(14, 4), int2(18, 16), int2(34, 16), int2(50, 4), int2(54, 6), int2(60, 6), int2(66, 5), int2(71, 4), int2(0, 2) };
        static float3 ink(P p, int i) {
          if (p.palette == 2) return i == 0 ? p.dark.rgb : p.light.rgb;
          if (p.palette == 3) return i == 0 ? p.dark.rgb : (i == 1 ? p.low.rgb : (i == 2 ? p.high.rgb : p.light.rgb));
          uint v = inks[sets[p.palette].x + i]; return float3((v >> 16) & 255, (v >> 8) & 255, v & 255) / 255.0;
        }

        // The order in which the cells of a tile fill up: two round dots.
        constant uchar dotRank[36] = { 14, 4, 16, 24, 33, 19, 2, 0, 6, 30, 35, 26, 12, 8, 10, 23, 29, 20, 25, 32, 18, 15, 5, 17, 31, 34, 27, 3, 1, 7, 22, 28, 21, 13, 9, 11 };
        constant uchar lineRank[6] = { 0, 2, 4, 5, 3, 1 };
        static float ordered(int2 c, int bits) {
          int v = 0; for (int i = 0; i < bits; i++) { int x = (c.x >> i) & 1, y = (c.y >> i) & 1; v = v * 4 + (((x ^ y) << 1) | y); }
          return (float(v) + 0.5) / float(1 << (2 * bits));
        }
        static int around(int x, int n) { return ((x % n) + n) % n; }
        static float lineStep(int s, float fine) { return (float(lineRank[around(s, 6)]) + fine) / 6.0; }
        // A cell's place in the pattern, 0..1: the higher, the sooner it turns light.
        static float threshold(FX fx, P p, int2 c) {
          switch (p.pattern) {
            case 0: return ordered(c, 1);
            case 1: return ordered(c, 2);
            case 2: return ordered(c, 3);
            case 6: return (float(dotRank[around(c.y, 6) * 6 + around(c.x, 6)]) + 0.5) / 36.0;
            case 7: return lineStep(c.y, ordered(int2(c.x, c.y / 6), 1));
            case 8: return lineStep(c.x + c.y, ordered(int2(c.x, c.x + c.y), 1));
            case 9: { // One direction first, the other joins in the dark half; spread so that every tone keeps its share.
              float x = min(lineStep(c.x + c.y, 0.5) * 0.7, 0.35 + lineStep(c.x - c.y, 0.5) * 0.65);
              return x < 0.35 ? x / 0.7 : 1.0 - (1.0 - x / 0.7) * (1.0 - (x - 0.35) / 0.65);
            }
            case 10: return (c.x + c.y) & 1 ? 0.7 : 0.3;
          }
          return fx.auxTile(0, (float2(c) + 0.5) / 128.0).r;
        }
        static int2 shuffled(P p, FX fx, int2 c) { return c + int2(hash21(floor(fx.time * p.boil + 0.001) * step(0.01, p.boil)) * 128.0) * (p.boil > 0.01 ? 1 : 0); }

        float4 shrink(FX fx, P p) {
          Cells g = cellGrid(fx, p.size); int2 t = texelOf(fx);
          if (!isCell(g, t)) return 0.0;
          float4 c = cellColor(fx, g, t); float3 v = clamp(plain(c), 0.0, 1.0);
          // Even light: a gamma that brings the light around here to the middle.
          float around_ = clamp(luma(plain(fx.pass(0, (float2(t + g.first) + 0.5) * g.size / fx.size))), 0.03, 0.97);
          v = pow(v, mix(1.0, clamp(log(0.45) / log(around_), 0.35, 2.6), p.even));
          float k = p.contrast < 0.0 ? 1.0 + p.contrast : 1.0 + p.contrast * p.contrast * 3.0 + p.contrast;
          return premul(clamp((v - 0.5) * k + 0.5 + p.brightness * 0.6, 0.0, 1.0), c.a);
        }

        // The color of a cell, with its edges brought out.
        static float3 wanted(FX fx, P p, Cells g, int2 t) {
          float4 c = cellRead(fx.passT[1], g, t); if (p.detail < 0.001) return plain(c);
          float4 s = 0.0; for (int y = -2; y <= 2; y++) for (int x = -2; x <= 2; x++) s += cellRead(fx.passT[1], g, t + int2(x, y));
          float3 a = plain(c); return clamp(a + (a - plain(s)) * p.detail * 1.6, 0.0, 1.0);
        }
        static int nearest(P p, int n, float3 want) {
          float3 lab = rgb2oklab(want); int best = 0; float low = 1e9;
          for (int i = 0; i < n; i++) { float3 d = lab - rgb2oklab(ink(p, i)); float q = dot(d, d); if (q < low) { low = q; best = i; } }
          return best;
        }
        // Which color a cell gets from a pattern: the palette is asked again and again for the best match, each time correcting for
        // what the picks so far got wrong. The threshold then takes one of the picks, from dark to light.
        static int mixed(P p, int n, float3 c, float place) {
          float3 colors[16], labs[16]; int picks[16];
          for (int i = 0; i < n; i++) { colors[i] = ink(p, i); labs[i] = rgb2oklab(colors[i]); picks[i] = 0; }
          int rounds = n > 6 ? 16 : 32; float3 err = 0.0;
          for (int k = 0; k < rounds; k++) {
            float3 lab = rgb2oklab(clamp(c + err * p.amount, 0.0, 1.0)); int best = 0; float low = 1e9;
            for (int i = 0; i < n; i++) { float3 d = lab - labs[i]; float q = dot(d, d); if (q < low) { low = q; best = i; } }
            picks[best]++; err += c - colors[best];
          }
          int want = int(place * float(rounds)), seen = 0;
          for (int k = 0; k < n; k++) {
            int best = -1; float low = 1e9;
            for (int i = 0; i < n; i++) if (picks[i] > 0 && labs[i].x < low) { low = labs[i].x; best = i; }
            seen += picks[best]; picks[best] = 0; if (want < seen) return best;
          }
          return n - 1;
        }

        static float3 passed(FX fx, int2 t, int x, int y) { return t.x + x < 0 || t.y + y < 0 ? float3(0.0) : fx.prevT.read(uint2(t + int2(x, y))).rgb; }

        // One texel for each cell: which color it gets, and what that got wrong. Palettes of one hue follow the brightness of the picture
        // and always use their whole range (`x` is a place between the first and the last color); the others look for the closest color.
        float4 pick(FX fx, P p) {
          Cells g = cellGrid(fx, p.size); int2 t = texelOf(fx);
          if (!isCell(g, t)) return 0.0;
          int n = sets[p.palette].y, levels = p.levels; int2 c = shuffled(p, fx, t + g.first);
          bool own = p.palette == 14, tonal = p.palette < 7 || p.palette == 12 || p.palette == 13;
          if (p.pattern != 4 && p.pattern != 5) {
            float3 v = wanted(fx, p, g, t); float dark = threshold(fx, p, c), k = 0.5 + (0.5 - dark) * p.amount;
            if (tonal) { float x = luma(v) * float(n - 1), i = min(floor(x), float(n - 2)); return float4(0.0, 0.0, 0.0, i + step(k, x - i)); }
            if (own) { int3 q = int3(min(floor(v * float(levels - 1) + 1.0 - k), float(levels - 1))); return float4(0.0, 0.0, 0.0, float(q.x + levels * (q.y + levels * q.z))); }
            return float4(0.0, 0.0, 0.0, float(mixed(p, n, v, dark)));
          }
          // What a color got wrong is passed on to the cells to the right and below. A cell can be settled once those to its left and above are,
          // so this goes diagonal by diagonal, in strips of 64 that run side by side and start from a little noise.
          int turn = around(t.x + 2 * t.y, 64);
          float noise = fx.auxTile(0, (float2(c) + 0.5) / 128.0).r - 0.5, rough = (fx.auxTile(0, (float2(c.yx) + 0.5) / 128.0).r - 0.5) * 0.12 * p.amount;
          if (turn != fx.iter) return fx.iter == 0 ? float4(noise * (tonal ? 0.5 : 0.2)) : fx.prevT.read(uint2(t));
          float3 e = noise * (tonal ? 0.5 : 0.2);
          if (fx.iter > 0) {
            e = p.pattern == 4 ? passed(fx, t, -1, 0) * 0.4375 + passed(fx, t, 1, -1) * 0.1875 + passed(fx, t, 0, -1) * 0.3125 + passed(fx, t, -1, -1) * 0.0625
                               : (passed(fx, t, -1, 0) + passed(fx, t, -2, 0) + passed(fx, t, 1, -1) + passed(fx, t, 0, -1) + passed(fx, t, -1, -1) + passed(fx, t, 0, -2)) * 0.125;
          }
          float3 v = wanted(fx, p, g, t);
          if (tonal) {
            float x = luma(v) * float(n - 1) + e.x * p.amount, i = clamp(floor(x + rough + 0.5), 0.0, float(n - 1));
            return float4(float3(x - i), i);
          }
          // Colors the palette can't reach would pile up errors without end: a little is let go at each step.
          v = clamp(v + clamp(e * p.amount * 0.9, -0.35, 0.35), -0.4, 1.4);
          if (own) {
            int3 q = int3(clamp(floor((v + rough) * float(levels - 1) + 0.5), 0.0, float(levels - 1)));
            return float4(v - float3(q) / float(levels - 1), float(q.x + levels * (q.y + levels * q.z)));
          }
          int best = nearest(p, n, v + rough);
          return float4(v - ink(p, best), float(best));
        }

        float4 show(FX fx, P p) {
          Cells g = cellGrid(fx, p.size); int2 t = cellAt(fx, g);
          int i = int(cellRead(fx.passT[2], g, t).a + 0.5); float3 c;
          if (p.palette == 14) { int l = p.levels; c = float3(i % l, (i / l) % l, i / (l * l)) / float(l - 1); } else c = ink(p, i);
          float a = cellRead(fx.passT[1], g, t).a;
          if (a < 0.999) a = step(0.5 + (threshold(fx, p, shuffled(p, fx, t + g.first)) - 0.5) * p.amount, a);
          // Gaps are whole pixels wide too; a gap thinner than one is drawn fainter, and pixels too small to have one lose it.
          float2 in = fx.pos - floor(fx.pos / g.size) * g.size; float wide = p.gap * g.size, line = max(1.0, floor(wide + 0.25));
          float k = step(g.size - line, max(in.x, in.y)) * min(1.0, wide) * step(2.5, g.size);
          c = mix(c, p.palette == 4 ? ink(p, 3) : (p.palette == 14 ? c * 0.3 : ink(p, 0)), k * 0.8);
          return premul(c, a);
        }
        """)
}
