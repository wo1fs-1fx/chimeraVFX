import EditCore

extension PrintEffects {
    /// Letters for Text Art. The space comes first: dark places stay empty.
    private static func letters(_ v: ParamValues) -> String {
        switch v.text("set") {
        case "signs": return " .,:;-~=+*#%@"
        case "capitals": return " ABCDEFGHIJKLMNOPQRSTUVWXYZ"
        case "numbers": return " 0123456789"
        case "binary": return " 01"
        case "blocks": return " ░▒▓█▀▄▌▐▖▗▘▝▙▛▜▟▚▞"
        case "pipes": return " ·/\\─│┌┐└┘├┤┬┴┼═║╔╗╚╝╬"
        case "kana": return " ｦｱｲｳｴｵｶｷｸｹｺｻｼｽｾｿﾀﾁﾂﾃﾄﾅﾆﾇﾈﾉﾊﾋﾌﾍﾎﾏﾐﾑﾒﾓﾔﾕﾖﾗﾘﾙﾚﾛﾜﾝ"
        case "symbols": return " ·✧✦☆★♡♥♪✿●"
        case "own": let own = String(v.text("own").prefix(200)); return own.isEmpty ? " " : own
        default: return String((32...126).map { Character(UnicodeScalar(UInt8($0))) })
        }
    }

    static let textArt = EffectDef(
        "textArt", "Text Art", .print,
        about: "Builds the picture from typed characters, each picked for its shape as well as its weight, so edges come out in slashes, brackets and dashes.",
        tags: ["ascii", "characters", "letters", "terminal", "code", "typewriter", "code rain", "text mode", "words", "ascii art", "text", "typed", "symbols", "code art", "numbers"],
        params: [
            .px("size", "Letter Size", 22, 6...300, "How tall a line of text is", slider: 8...60),
            .choice("set", "Characters", "keyboard", [
                ("keyboard", "Whole Keyboard"), ("signs", "Dots and Signs"), ("capitals", "Capital Letters"), ("numbers", "Numbers"), ("binary", "0 and 1"), ("blocks", "Blocks"),
                ("pipes", "Pipes"), ("kana", "Katakana"), ("symbols", "Hearts and Stars"), ("own", "My Own Text"),
            ], "What the picture is typed with"),
            .text("own", "My Text", "once upon a time ", "Runs through the picture line by line; dark places get faint letters").when("set", "own"),
            .percent("contrast", "Contrast", 35, 0...100, "Emptier darks and denser lights"),
            .choice("colors", "Colors", "picture", [("picture", "From the Picture"), ("one", "One Color"), ("two", "Dark to Bright")], "What color the letters have").in("Colors"),
            .color("ink", "Letters", "#7DFFA0").when("colors", "one", "two").in("Colors"),
            .color("low", "Dark Letters", "#1F6B52").when("colors", "two").in("Colors"),
            .color("paper", "Background", "#0A0C11", "On a light background the letters gather in the dark parts").in("Colors"),
            .percent("behind", "Picture Behind", 15, 0...100, "Colors the background of each letter").in("Colors"),
            .percent("rain", "Falling Light", 0, 0...100, "Light that runs down the columns").in("Movement"),
            .number("change", "Changing Letters", 0, 0...30, .fps, "How often a second a letter is swapped for a similar one, or the text moves on; 0 keeps them still", slider: 0...12).in("Movement"),
        ],
        presets: [
            EffectPreset("Green Terminal", ["colors": "one", "behind": 0, "paper": "#03100A", "size": 16]),
            EffectPreset("Typewriter", ["colors": "one", "ink": "#23201D", "paper": "#F1EADB", "behind": 0, "size": 14]),
            EffectPreset("Falling Code", ["set": "kana", "colors": "two", "ink": "#C8FFD8", "low": "#22D873", "paper": "#010503", "behind": 0,
                                          "size": 22, "contrast": 90, "rain": 65, "change": 5]),
            EffectPreset("Love Letter", ["set": "own", "own": "with all my love ", "size": 20, "paper": "#1A0710", "contrast": 60]),
            EffectPreset("Text Mode", ["set": "blocks", "size": 16, "behind": 45]),
            EffectPreset("Hearts and Stars", ["set": "symbols", "size": 22, "paper": "#20123A", "behind": 25]),
        ],
        passes: [
            .blur(scale: 0.25) { _ in 120 }, .run("fit", scale: 0.25), .run("measure", scale: 0.5), .run("most", scale: 0.25),
            .run("average", scale: 0.5), .run("choose", scale: 0.5), .run("type"),
        ],
        assets: [.glyphs { (letters: letters($0), font: "Menlo") }], animated: true, still: { $0["change"] == 0 && $0["rain"] == 0 },
        showcase: ["size": 46, "behind": 30, "contrast": 50],
        shader: PrintMetal.cells + PrintMetal.shapes + """

        static int letterCount(FX fx) { return max(1, int(fx.auxT[0].get_width()) / 64); }
        // The part of its square (x, y, width, height) that a character's cell shows, for each set.
        // Lines of letters sit close together; blocks and pipes have to touch.
        constant float4 windows[] = {
          float4(0.2415, 0.10, 0.517, 0.87), float4(0.2415, 0.10, 0.517, 0.87), float4(0.2415, 0.125, 0.517, 0.73),
          float4(0.2415, 0.125, 0.517, 0.71), float4(0.2415, 0.125, 0.517, 0.71), float4(0.2415, 0.16, 0.517, 0.82),
          float4(0.2415, 0.165, 0.517, 0.735), float4(0.265, 0.08, 0.470, 0.83), float4(0.23, 0.21, 0.54, 0.65), float4(0.2415, 0.10, 0.517, 0.87) };
        static float4 window(FX fx, P p) { return p.set == 9 && fx.passT[1].read(uint2(0)).r > 0.3 ? float4(0.0, 0.0, 1.0, 1.0) : windows[p.set]; }
        // Whether any character of one's own text is wider than a typed letter. Then each gets a square cell.
        float4 fit(FX fx, P p) {
          if (any(texelOf(fx, 0.25) > 0) || p.set != 9) return 0.0;
          int n = letterCount(fx); float wide = 0.0;
          for (int i = 0; i < n; i++)
            for (int y = 0; y < 8; y++)
              for (int s = -1; s <= 1; s += 2)
                wide = max(wide, fx.aux(0, float2(float(i) + 0.5 + 0.34 * float(s), (float(y) + 0.5) / 8.0) / float2(float(n), 1.0)).a);
          return wide;
        }
        static float glyph(FX fx, float4 w, int n, int i, float2 q) {
          return fx.aux(0, float2((float(i) + w.x + q.x * w.z) / float(n), w.y + q.y * w.w)).a;
        }
        static Cells lines(FX fx, P p) { float4 w = window(fx, p); return cellGrid(fx, float2(p.size * w.z / w.w, p.size), 3.0); }

        // How much ink a character has in each part of its cell: one texel for each of three columns (y), with four rows in it.
        float4 measure(FX fx, P p) {
          int2 t = texelOf(fx, 0.5); int n = letterCount(fx); if (t.x >= n || t.y > 2) return 0.0;
          float4 w = window(fx, p), c = 0.0;
          for (int r = 0; r < 4; r++) {
            for (int y = 0; y < 5; y++)
              for (int x = 0; x < 4; x++) c[r] += glyph(fx, w, n, t.x, (float2(t.y, r) + (float2(x, y) + 0.5) / float2(4.0, 5.0)) / float2(3.0, 4.0));
          }
          return c / 20.0;
        }
        static float inkOf(float4x3 m) {
          return (dot(m[0], float3(1.0)) + dot(m[1], float3(1.0)) + dot(m[2], float3(1.0)) + dot(m[3], float3(1.0))) / 12.0;
        }
        static float4x3 measured(FX fx, int i) {
          return transpose(float3x4(fx.passT[2].read(uint2(i, 0)), fx.passT[2].read(uint2(i, 1)), fx.passT[2].read(uint2(i, 2))));
        }
        float4 most(FX fx, P p) { // the fullest character stands for white
          if (any(texelOf(fx, 0.25) > 0)) return 0.0;
          float m = 0.02; for (int i = 0; i < letterCount(fx); i++) m = max(m, inkOf(measured(fx, i))); return m;
        }

        float4 average(FX fx, P p) { Cells g = lines(fx, p); int2 t = texelOf(fx, 0.5); return isCell(g, t) ? cellColor(fx, g, t) : float4(0.0); }

        static bool onLight(P p) { return luma(p.paper.rgb) > (p.colors == 0 ? 0.5 : luma(p.ink.rgb)); }
        // How much ink a place wants, 0..1.
        static float wanted(P p, float4 c, float wide) {
          float v = luma(evened(plain(c), wide, 0.5, 0.65)); v = clamp((v - 0.5) * (1.0 + 1.6 * p.contrast) + 0.5, 0.0, 1.0);
          return pow(onLight(p) ? 1.0 - v : v, 1.1) * c.a;
        }

        // r: the character for a cell, g: how strongly it is printed, b: how bright the cell is.
        float4 choose(FX fx, P p) {
          Cells g = lines(fx, p); int2 t = texelOf(fx, 0.5); if (!isCell(g, t)) return 0.0;
          int n = letterCount(fx); int2 cell = t + g.first;
          float wide = luma(plain(fx.pass(0, cellMiddle(fx, g, t)))), full = fx.passT[3].read(uint2(0)).r, tone = 0.0;
          float own = hash12(float2(cell) + 3.0), tick = p.change > 0.01 ? floor(fx.time * p.change + own) : 0.0;
          float4x3 want; float2 at = float2(cell) * g.size, part = g.size / float2(3.0, 4.0); int2 k = clamp(int2(ceil(part * 0.5)), 1, 4);
          for (int y = 0; y < 4; y++) for (int x = 0; x < 3; x++) {
            float4 c = 0.0;
            for (int j = 0; j < k.y; j++)
              for (int i = 0; i < k.x; i++) c += fx.src((at + (float2(x, y) + (float2(i, j) + 0.5) / float2(k)) * part) / fx.size);
            want[y][x] = wanted(p, c / float(k.x * k.y), wide); tone += want[y][x] / 12.0;
          }
          if (p.set == 9) { // text in reading order: the tone is in how strongly it is printed
            int columns = int(ceil(fx.size.x / g.size.x)), i = cell.x + cell.y * columns + (p.change > 0.01 ? int(fx.time * p.change + 0.001) : 0);
            return float4(float(((i % n) + n) % n), mix(0.12, 1.0, pow(tone, 0.75)) * step(0.02, tone), tone, 1.0);
          }
          // Sets without light characters (and falling light, which needs letters everywhere) print dimly instead of leaving gaps.
          bool dim = p.rain > 0.001 || p.set == 2 || p.set == 3 || p.set == 4 || p.set == 7; if (dim && tone < 0.03 && p.rain < 0.001) return 0.0;
          // play: how freely it picks where there is no edge to follow
          int best = 0; float low = 1e9, play = dim ? 1.0 : (p.set == 6 || p.set == 8 ? 0.12 : 0.0);
          for (int i = dim ? 1 : 0; i < n; i++) {
            float4x3 has = measured(fx, i);
            float ink = inkOf(has) / full, off = ink - tone, shape = 0.0, along_ = 0.0, luck = hash13(float3(float2(cell), float(i) + tick * 7.0));
            for (int y = 0; y < 4; y++) {
              float3 h = has[y] / full - ink, e = want[y] - tone, d = h - e * 1.8; shape += dot(d, d); along_ += dot(h, e);
            }
            float score = play > 0.0 ? luck * play - along_ * 1.2 + off * off * (dim ? (off > 0.0 ? 0.0 : 5.0) : 16.0)
                : off * off * 40.0 + shape * (0.35 + 0.30 * luck);
            if (score < low) { low = score; best = i; }
          }
          float ink = inkOf(measured(fx, best)) / full; return float4(float(best), clamp(tone / max(ink, 0.01), dim ? 0.08 : 0.25, 1.0), tone, 1.0);
        }

        // Light running down a column, cell by cell. x: how bright it is here, fading behind its head, y: whether this is the head.
        static float2 falling(FX fx, int2 cell, float rows) {
          float2 best = 0.0;
          for (int i = 0; i < 2; i++) {
            float3 h = hash32(float2(cell.x, float(i) * 9.0 + 5.0));
            float run = floor(rows * (1.1 + 1.2 * h.x)), gone = floor(fx.time * rows * (0.25 + 0.45 * h.y) + h.z * run) - float(cell.y),
                behind = gone - run * floor(gone / run);
            best = max(best, float2(exp(-behind / (rows * 0.26)), step(behind, 0.5)));
          }
          return best;
        }

        float4 type(FX fx, P p) {
          Cells g = lines(fx, p); int2 t = cellAt(fx, g);
          float4 w = window(fx, p), c = cellRead(fx.passT[4], g, t), pick = cellRead(fx.passT[5], g, t);
          int n = letterCount(fx), i = int(pick.r + 0.5);
          // Small letters are averaged from their drawing, large ones get their edges sharpened, so both are crisp.
          float2 q = (fx.pos - float2(t + g.first) * g.size) / g.size; float grow = g.size.y / (64.0 * w.w), ink = 0.0;
          int k = clamp(int(ceil(0.6 / grow)), 1, 6);
          for (int y = 0; y < k; y++) for (int x = 0; x < k; x++) ink += glyph(fx, w, n, i, q + ((float2(x, y) + 0.5) / float(k) - 0.5) / g.size);
          ink /= float(k * k); if (grow > 1.0) ink = clamp((ink - 0.5) * grow + 0.5, 0.0, 1.0);
          float3 color = plain(c), letter = p.ink.rgb; float top = max(max3(color.r, color.g, color.b), 0.004);
          if (p.colors == 0) letter = onLight(p) ? color * mix(1.0, 0.75, luma(color)) : color / top * pow(top, 0.30);
          float a = smoothstep(0.15, 0.5, c.a), strong = pick.g, tone = pick.b;
          if (p.rain > 0.001) {
            float2 r = falling(fx, t + g.first, fx.size.y / g.size.y); strong = mix(strong, strong * (0.30 + 1.1 * r.x) + 0.26 * r.x, p.rain);
            tone = mix(tone, max(tone * r.x * 1.2, 0.5 * r.x), p.rain); strong = max(strong, 0.75 * r.y * p.rain); tone = max(tone, r.y * p.rain);
          }
          if (p.colors == 2) letter = mixColor(p.low.rgb, p.ink.rgb, smoothstep(0.05, 0.85, tone));
          float4 back = premul(mix(p.paper.rgb, color, p.behind), mix(p.paper.a, 1.0, p.behind) * a);
          return over(premul(letter, clamp(ink * strong, 0.0, 1.0) * a), back);
        }
        """)
}
