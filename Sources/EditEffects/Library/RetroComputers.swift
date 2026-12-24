import EditCore

extension RetroEffects {
    static let homeComputer = EffectDef(
        "homeComputer", "Home Computer", .retro,
        about: "The clip as a picture on a computer of the eighties: big pixels, a handful of colors, only two of them in each little square, and a border that flashes in stripes while the picture loads from tape. Also as a page of television text.",
        tags: ["8-bit", "pixel art", "game", "loading screen", "teletext", "text page", "videotext", "1980s", "80s computer", "color clash", "tape loading", "demo", "arcade", "retro gaming", "programmer", "stripes", "old computer", "art", "bitmap", "video game", "screens", "programming", "retro", "computer"],
        params: [
            .choice("mode", "Picture", "fine", [("fine", "Fine Pixels"), ("wide", "Wide Pixels"), ("page", "Text Page"), ("open", "Open Text Page")], "Fine: two colors in each square. Wide: four, but coarser. Text pages build pictures from six blocks per letter"),
            .choice("colors", "Colors", "bright", [("bright", "Bright"), ("muted", "Muted"), ("pure", "Eight Pure"), ("cyan", "Cyan and Magenta"), ("green", "Green Screen"), ("mono", "Black and White")], "The colors the computer knows"),
            .px("size", "Pixel Size", 5, 1...40, "5 gives about as many pixels as there were", slider: 2...14),
            .percent("mixing", "Mixing", 70, 0...100, "Checkered mixtures of two colors; 0 leaves flat areas").when("mode", "fine", "wide"),
            .percent("contrast", "Contrast", 50, 0...100, "Clearer shapes and stronger colors before the few colors are picked"),
            .text("header", "Top Line", "Late Night News", "Stands at the top of the page, with a page number and a clock; empty for none").when("mode", "page", "open"),
            .choice("border", "Border", "none", [("none", "None"), ("plain", "Plain"), ("stripes", "Loading Stripes")], "The frame around the picture, as computers left one on every television"),
            .color("edge", "Border Color", "#2A2AC8", "The border when nothing loads").when("border", "plain", "stripes"),
            .number("load", "Loading Time", 0, 0...120, .seconds, "The picture arrives line by line in the order the memory had, then the colors; 0 shows it at once", slider: 0...15),
        ],
        presets: [
            EffectPreset("Loading From Tape", ["border": "stripes", "load": 6, "edge": "#000000"]),
            EffectPreset("After School", ["mode": "wide", "colors": "muted", "border": "plain", "edge": "#716EE0", "size": 5.4]),
            EffectPreset("Text Page", ["mode": "page", "colors": "pure", "contrast": 65, "size": 4]),
            EffectPreset("Open Text Page", ["mode": "open", "colors": "pure", "contrast": 65, "size": 4, "header": ""]),
            EffectPreset("Office Machine", ["colors": "cyan", "mixing": 100, "size": 5.4]),
            EffectPreset("Green Screen", ["colors": "green", "mixing": 100, "size": 4]),
        ],
        passes: [.blur(scale: 0.25) { _ in 120 }, .run("tiny"), .run("fields", scale: 0.5), .run("screen_")],
        assets: [.glyphs { p in Y2KEffects.pixelText(p.text("header")) }, .glyphs { _ in Y2KEffects.pixelText("P0123456789:") }],
        animated: true,
        showcase: ["border": "stripes", "size": 7],
        shader: RetroKit.dots + Y2KEffects.ink + """
        constant uint INKS[] = {
          0x000000, 0x0000D8, 0xD80000, 0xD800D8, 0x00D800, 0x00D8D8, 0xD8D800, 0xD8D8D8, 0x000000, 0x0000FF, 0xFF0000, 0xFF00FF, 0x00FF00, 0x00FFFF, 0xFFFF00, 0xFFFFFF,
          0x000000, 0x312C9E, 0x54390A, 0x8C3036, 0x4A4A4C, 0x8C3D98, 0x95552A, 0x7C7C7E, 0x55A94E, 0xCB6A68, 0x716EE0, 0x74CCC7, 0xB1B1B3, 0xEAE974, 0xA6F099, 0xFFFFFF,
          0x000000, 0x0000FF, 0xFF0000, 0xFF00FF, 0x00FF00, 0x00FFFF, 0xFFFF00, 0xFFFFFF, 0x000000, 0xFF55FF, 0x55FFFF, 0xFFFFFF, 0x04200F, 0x52FF8C, 0x000000, 0xFFFFFF };
        constant int2 SETS[] = { int2(0, 16), int2(16, 16), int2(32, 8), int2(40, 4), int2(44, 2), int2(46, 2) };
        static float3 inkOf(P p, int i) { uint v = INKS[SETS[p.colors].x + i]; return float3((v >> 16) & 255, (v >> 8) & 255, v & 255) / 255.0; }
        static float apart(float3 a, float3 b) { float3 d = a - b; float l = luma(d); return dot(d * d, float3(0.22, 0.32, 0.16)) + 0.5 * l * l; }

        // Where the picture lies: its corner and its size. A border needs a whole picture to go around: words and cut-outs get none.
        static float4 screenOf(FX fx, P p) {
          bool whole = p.border > 0 && min(min(fx.src(float2(0.02)).a, fx.src(float2(0.98)).a), min(fx.src(float2(0.02, 0.98)).a, fx.src(float2(0.98, 0.02)).a)) > 0.5;
          float2 b = whole ? round(0.085 * fx.size) : float2(0.0); return float4(b, fx.size - 2.0 * b);
        }
        // One dot of the picture, and how many of them share their colors.
        static float2 dotOf(FX fx, P p) { return max(p.size, 1.0) * (p.mode == 0 ? float2(1.0) : (p.mode == 1 ? float2(2.0, 1.0) : float2(4.0, 10.0 / 3.0))); }
        static int2 perField(P p) { return p.mode == 0 ? int2(8, 8) : (p.mode == 1 ? int2(4, 8) : int2(2, 3)); }

        // The dots, one texel for each, in the corner of this step's picture.
        float4 tiny(FX fx, P p) {
          int2 t = int2(floor(fx.map(fx.uv) * fx.size / fx.padS)); float4 s = screenOf(fx, p); float2 d = dotOf(fx, p); if (any(float2(t) * d >= s.zw)) return 0.0;
          int2 n = clamp(int2(ceil(d * 0.5)), 2, 8); float4 c = 0.0;
          for (int y = 0; y < n.y; y++) for (int x = 0; x < n.x; x++) c += fx.src((float2(t) + (float2(x, y) + 0.5) / float2(n)) * d / s.zw); c /= float(n.x * n.y);
          float3 v = plain(c); float l = luma(plain(fx.pass(0, (float2(t) + 0.5) * d / s.zw)));
          v = l + (v - l) * (1.0 + p.contrast) + (0.46 - l) * 0.55 * p.contrast; v = mix(v, smoothstep(0.0, 1.0, v), p.contrast); return float4(clamp(saturateColor(v, 1.0 + 0.9 * p.contrast), 0.0, 1.0), c.a);
        }

        // The colors that suit each square best: two of them, or black and three more.
        float4 fields(FX fx, P p) {
          int2 room = int2(floor(fx.size / fx.padS * 0.5 + 0.5)), f = int2(floor(fx.map(fx.uv) * float2(room))), per = perField(p), o = f * per; float4 s = screenOf(fx, p);
          if (any(float2(o) * dotOf(fx, p) >= s.zw)) return 0.0;
          float3 c[64]; int m = 0, n = SETS[p.colors].y;
          for (int i = 0; i < per.x * per.y; i++) { float4 v = fx.passT[1].read(uint2(o + int2(i % per.x, i / per.x))); if (v.a > 0.5) c[m++] = v.rgb; }
          if (m == 0) return 0.0;
          float4 best = 0.0; float least = 1e9;
          if (p.mode == 1) {
            float off[64]; for (int i = 0; i < m; i++) off[i] = apart(c[i], inkOf(p, 0));
            for (int r = 0; r < 3; r++) {
              int pick = 0; least = 1e9; for (int k = 1; k < n; k++) { float3 a = inkOf(p, k); float e = 0.0; for (int i = 0; i < m; i++) e += min(off[i], apart(c[i], a)); if (e < least) { least = e; pick = k; } }
              best[r] = float(pick); float3 a = inkOf(p, pick); for (int i = 0; i < m; i++) off[i] = min(off[i], apart(c[i], a));
            }
            return best;
          }
          float mixing = p.mode == 0 ? p.mixing : 0.0;
          for (int i = 0; i < n; i++) for (int k = i + 1; k < n; k++) {
            if (p.colors == 0 && (i >> 3) != (k >> 3)) continue; // both bright or both dim
            float3 a = inkOf(p, i), v = inkOf(p, k) - a, hue = v - luma(v); float l = dot(v, v), noise = 0.10 * dot(hue, hue) + 0.10 * l, e = 0.0; if (l < 1e-4) continue; // red with green looks noisier than black with yellow
            for (int j = 0; j < m && e < least; j++) { float x = clamp(dot(c[j] - a, v) / l, 0.0, 1.0); x = mix(step(0.5, x), x, mixing); e += apart(c[j], a + v * x) + noise * x * (1.0 - x); }
            if (e < least) { least = e; best = float4(float(i), float(k), 0.0, 0.0); }
          }
          return best;
        }

        // While data comes in from the tape the computer switches the border's color, faster than the television draws a line:
        // broad stripes for the tone before it, thin ones for the ones and zeros.
        static float3 borderOf(FX fx, P p, float part) {
          if (p.border == 1 || part >= 1.0) return p.edge.rgb;
          float line = 3.5 * fx.px, y = floor(fx.pos.y / line) + fx.uv.x, n = floor(fx.time * 25.0 + 0.01); bool tone = part < 0.10; float broad = tone ? 20.0 : 15.2; y += hash11(n + 0.5) * 97.0 + 7.0;
          float slot = floor(y / broad), h = hash12(float2(slot, n)); float x = fract(y / broad) * (!tone && h < 0.55 ? 2.0 : 1.0); int k = int(floor(x * 2.0)) & 1;
          if (p.colors == 1) return inkOf(p, tone ? (k ? 15 : 10) : int(hash13(float3(slot, floor(x * 2.0), n)) * 15.99));
          if (p.colors == 3) return inkOf(p, tone ? k * 3 : 1 + k); if (p.colors > 3) return inkOf(p, k);
          return tone ? (k ? float3(0.85, 0.0, 0.0) : float3(0.0, 0.85, 0.85)) : (k ? float3(0.0, 0.0, 0.85) : float3(0.85, 0.85, 0.0));
        }
        // The top line of a text page: its number, a title and the time.
        static float3 headline(FX fx, P p, float2 q, float2 cell, float wide) {
          float2 f = floor(q / cell), at = floor(fract(q / cell) * float2(6.0, 9.0)) - float2(0.0, 1.0); float x = f.x - 1.0, end = floor(wide / cell.x) - 9.0; constexpr float digit = 1.0;
          if (x >= 0.0 && x < 4.0) { int k = int(x) == 0 ? 0 : (int(x) == 1 ? 2 : 1); return at.x < 5.0 ? float3(ink(fx, 1, float2(float(k) * 6.0 + at.x, at.y))) : float3(0.0); }
          if (f.x >= end && f.x < end + 8.0) {
            int t = int(fx.time) + 47 * 60 + 5, k = int(f.x - end), h = 21 + t / 3600, mm = t / 60 % 60, ss = t % 60, v = k == 2 || k == 5 ? 10 : (k == 0 ? h % 24 / 10 : (k == 1 ? h % 24 % 10 : (k == 3 ? mm / 10 : (k == 4 ? mm % 10 : (k == 6 ? ss / 10 : ss % 10)))));
            return at.x < 5.0 ? float3(1.0, 1.0, 0.0) * ink(fx, 1, float2((float(v) + digit) * 6.0 + at.x, at.y)) : float3(0.0);
          }
          return f.x >= 6.0 && f.x < end - 1.0 && at.x < 5.0 ? float3(0.0, 1.0, 1.0) * ink(fx, 0, float2((f.x - 6.0) * 6.0 + at.x, at.y)) : float3(0.0);
        }
        // What dot t shows. x: how far across the picture it lies.
        static float3 dotColor(P p, int2 t, float3 v, float4 k, float rows, float x, float part) {
          int2 f = t / perField(p); float3 low, high_; bool up;
          if (p.mode > 1) { float3 one = inkOf(p, int(k.x)), two = inkOf(p, int(k.y)); return (float(f.y) + x) / rows >= part ? float3(0.0) : (apart(v, two) < apart(v, one) ? two : one); }
          int2 b = t & 3; float th = (float(((b.x ^ b.y) & 1) * 8 + (b.y & 1) * 4 + (((b.x ^ b.y) >> 1) & 1) * 2 + ((b.y >> 1) & 1)) + 0.5) / 16.0;
          if (p.mode == 0) {
            low = inkOf(p, int(k.x)); high_ = inkOf(p, int(k.y)); if (luma(low) > luma(high_)) { float3 swap = low; low = high_; high_ = swap; }
            float3 w = high_ - low; up = clamp(dot(v - low, w) / max(dot(w, w), 1e-4), 0.0, 1.0) > mix(0.5, th, p.mixing);
          } else { // the nearest of the four, mixed with the one that comes closest together with it
            float e = 1e9, share = 0.0; for (int i = 0; i < 4; i++) { float3 z = inkOf(p, int(k[i])); float g = apart(v, z); if (g < e) { e = g; low = z; } } high_ = low;
            for (int i = 0; i < 4; i++) { float3 z = inkOf(p, int(k[i])), w = z - low; float l = dot(w, w); if (l < 1e-4) continue; float y = clamp(dot(v - low, w) / l, 0.0, 0.5), g = apart(v, low + w * y) + apart(low, z) * y * 0.10; if (g < e) { e = g; high_ = z; share = y; } }
            up = share * p.mixing > th; if (luma(low) > luma(high_)) { float3 swap = low; low = high_; high_ = swap; up = !up; }
          }
          // Memory went through the screen in thirds, and in each through every eighth line first. The colors came last.
          if (part >= 1.0 || (float(f.y) + x) / rows < (part - 0.88) / 0.12) return up ? high_ : low;
          float third = ceil(rows / 3.0), at = (floor(float(f.y) / third) * 8.0 * third + float(t.y & 7) * third + fmod(float(f.y), third) + x) / (24.0 * third);
          return at < (part - 0.10) / 0.76 && !up ? float3(0.0) : (p.colors == 4 ? inkOf(p, 1) : float3(0.85));
        }
        float4 screen_(FX fx, P p) {
          if (any(fx.uv < 0.0) || any(fx.uv >= 1.0)) return 0.0;
          float4 s = screenOf(fx, p); float2 q = fx.pos - s.xy, d = dotOf(fx, p); float part = p.load > 0.0 ? clamp(fx.time / p.load, 0.0, 1.0) : (p.border == 2 ? 0.5 : 1.0);
          if (any(q < 0.0) || any(q >= s.zw)) return premul(borderOf(fx, p, part), fx.src(fx.uv).a);
          if (p.load <= 0.0) part = 1.0;
          int2 per = perField(p); float2 cell = d * float2(per); float rows = ceil(s.w / cell.y);
          if (p.mode > 1 && q.y < cell.y && letters(fx, 0) > 0.0 && fx.src(float2(0.02)).a > 0.5) { float3 c = 0.0; for (int i = 0; i < 9; i++) c += headline(fx, p, q + float2(i % 3 - 1, i / 3 - 1) / 3.0, cell, s.z); return float4(c / 9.0, 1.0); }
          int2 first = int2(floor((q - 0.5) / d)); float4 sum = 0.0; float all = 0.0;
          for (int i = 0; i < 4; i++) {
            int2 t = first + int2(i & 1, i >> 1); float2 from = float2(t) * d, w = covered(q, from, from + d); if (any(t < 0) || any(from >= s.zw) || w.x * w.y <= 0.0) continue; all += w.x * w.y;
            float4 v = fx.passT[1].read(uint2(t)), k = fx.passT[2].read(uint2(t / per)); if (v.a < 0.5) continue;
            float3 c = dotColor(p, t, v.rgb, k, rows, (from.x + d.x * 0.5) / s.z, part);
            // Open blocks stand a little apart, on the darker of their two colors.
            if (p.mode == 3) { float2 z = covered(q, from + d * 0.22, from + d); float3 one = inkOf(p, int(k.x)), two = inkOf(p, int(k.y)); c = mix(part < 1.0 && !any(c > 0.0) ? c : (luma(one) < luma(two) ? one : two), c, z.x * z.y / (w.x * w.y)); }
            sum += float4(c, 1.0) * w.x * w.y;
          }
          return sum / max(all, 1e-4);
        }
        """)
}
