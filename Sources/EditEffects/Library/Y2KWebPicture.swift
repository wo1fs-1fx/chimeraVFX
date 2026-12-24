import EditCore

extension Y2KEffects {
    /// Which moment of the clip the web picture shows, in seconds from now: it moves in steps, stands still while it loads, and may loop.
    private static func shown(_ p: ParamValues, _ time: Double) -> Double {
        if time < p["load"] { return -time }
        let rate = max(p["fps"], 0.5), loop = p["loop"], at = loop > 0 ? time.truncatingRemainder(dividingBy: max(loop, 1 / rate)) : time
        return (at * rate + 1e-6).rounded(.down) / rate - time
    }

    static let animatedGif = EffectDef(
        "animatedGif", "Animated GIF", .y2k,
        about: "The clip as a small moving web picture: few colors mixed in patterns, big pixels, a handful of frames a second, a white fringe around cut-outs. It can loop, and load line by line over a slow connection.",
        tags: ["gif", "web", "internet", "homepage", "90s website", "dial-up", "loading", "loop", "reaction", "meme", "dither", "low quality", "webcore", "pixelated", "y2k", "2000s", "gifs", "early internet", "old web page", "website", "flash animation", "animation", "8-bit", "animated"],
        params: [
            .number("lines", "Resolution", 240, 24...720, .none, "How many pixels it is high", slider: 48...480),
            .choice("colors", "Colors", "some", [("web", "216 Web Colors"), ("many", "The Best 64"), ("some", "The Best 32"), ("few", "The Best 16"), ("handful", "The Best 8")], "How many colors the file may use"),
            .choice("mixing", "Mixing", "pattern", [("pattern", "Pattern"), ("speckles", "Speckles"), ("none", "None")], "How colors in between are made up"),
            .number("fps", "Frames a Second", 10, 1...60, .fps, "Small files had to do with few", slider: 2...25),
            .number("loop", "Loop After", 0, 0...60, .seconds, "Repeats the first seconds over and over; 0 plays on", slider: 0...6),
            .number("load", "Loading Time", 0, 0...60, .seconds, "The picture arrives line by line, first coarse, then fine", slider: 0...10),
            .percent("halo", "White Fringe", 70, 0...100, "Around words and cut-outs, left over from a white page"),
        ],
        presets: [
            EffectPreset("First Homepage", ["colors": "web", "lines": 120, "fps": 6]),
            EffectPreset("Reaction Loop", ["colors": "many", "lines": 270, "mixing": "speckles", "fps": 12, "loop": 1.6]),
            EffectPreset("Slow Connection", ["colors": "some", "lines": 200, "load": 5]),
            EffectPreset("Art Blog", ["colors": "few", "lines": 400, "mixing": "speckles", "fps": 15, "loop": 3]),
            EffectPreset("Tiny Icon", ["colors": "handful", "lines": 56, "fps": 4]),
        ],
        passes: [.run("tiny"), .run("palette", scale: 0.5, times: { $0.text("colors") == "web" ? 1 : 11 }), .run("mixed"), .run("page")],
        assets: [.blueNoise],
        memory: .frames { p, _, time in [shown(p, time)] },
        animated: true,
        shader: RetroKit.dots + """
        // The small picture lies in the corner of the first and third step, one texel for each of its pixels.
        static float pixelOf(FX fx, P p) { return max(min(fx.size.x, fx.size.y) / p.lines, 1.0); }
        static int2 gridOf(FX fx, P p) { return int2(max(ceil(fx.size / pixelOf(fx, p) - 0.01), 1.0)); }
        float4 tiny(FX fx, P p) {
          int2 t = int2(floor(fx.map(fx.uv) * fx.size / fx.padS)), n = gridOf(fx, p); if (any(t >= n)) return 0.0;
          float4 s = 0.0; for (int i = 0; i < 9; i++) s += fx.echo(0, (float2(t) + (float2(i % 3, i / 3) + 0.5) / 3.0) * pixelOf(fx, p) / fx.size); s /= 9.0;
          // Pixels are there or not. Those in between were mixed with the white of the page they were made for.
          if (s.a <= mix(0.5, 0.03, p.halo)) return 0.0;
          return float4(clamp(mix(plain(s), s.rgb + 1.0 - s.a, p.halo), 0.0, 1.0), 1.0);
        }

        // The colors that serve this picture best, found by asking 1536 of its pixels: each goes to the nearest color, each color moves to
        // the middle of its pixels, five times. The colors come first in this step's picture, then the pixels with the number of their color.
        constant int2 ASK = int2(48, 32);
        static int countOf(P p) { return p.colors == 1 ? 64 : (p.colors == 2 ? 32 : (p.colors == 3 ? 16 : 8)); }
        static float apart(float3 a, float3 b) { float3 d = a - b; return dot(d * d, float3(0.28, 0.50, 0.22)); }
        static float4 asked(FX fx, P p, int2 k) { return fx.passT[0].read(uint2((float2(k) + 0.5) / float2(ASK) * float2(gridOf(fx, p)))); }
        float4 palette(FX fx, P p) {
          int2 room = int2(floor(fx.size / fx.padS * 0.5 + 0.5)), t = int2(floor(fx.map(fx.uv) * float2(room))); int i = t.x + t.y * room.x, n = countOf(p), all = min(ASK.x * ASK.y, room.x * room.y - 64);
          if (p.colors == 0 || i >= all + 64) return 0.0;
          if (i >= 64) { // a pixel
            int k = i - 64; if (fx.iter == 0) return asked(fx, p, int2(k % ASK.x, k / ASK.x)) - float4(0.0, 0.0, 0.0, 1.0);
            float4 s = fx.prevT.read(uint2(t)); if (s.a < 0.0 || (fx.iter & 1) == 0) return s;
            float near_ = 1e9; for (int c = 0; c < n; c++) { float d = apart(s.rgb, fx.prevT.read(uint2(c % room.x, c / room.x)).rgb); if (d < near_) { near_ = d; s.a = float(c); } }
            return s;
          }
          if (i >= n) return 0.0;
          if (fx.iter == 0) { // To begin with, two from every part of the picture: one from its middle, and the most vivid one.
            int2 parts = n == 64 ? int2(8, 4) : (n == 32 ? int2(4, 4) : (n == 16 ? int2(4, 2) : int2(2, 2))), size = ASK / parts, from = int2((i / 2) % parts.x, (i / 2) / parts.x) * size;
            float4 best = asked(fx, p, from + size / 2); float most = -1.0;
            if (i & 1) for (int k = 0; k < size.x * size.y; k += (n < 32 ? 3 : 1)) { float4 s = asked(fx, p, from + int2(k % size.x, k / size.x)); float hi = max3(s.r, s.g, s.b), v = s.a * (hi - min(s.r, min(s.g, s.b)) + 0.3 * hi); if (v > most) { most = v; best = s; } }
            // Beside a cut-out there is nothing to see: ask anywhere else, or it would get colors it does not have.
            for (int k = 0; k < 90 && best.a <= 0.0; k++) best = asked(fx, p, int2(hash21(float(i * 97 + k) + 0.5) * float2(ASK)));
            return best;
          }
          float4 mine = fx.prevT.read(uint2(t)); if ((fx.iter & 1) == 1) return mine;
          float4 sum = 0.0; for (int k = 64; k < all + 64; k++) { float4 s = fx.prevT.read(uint2(k % room.x, k / room.x)); if (s.a == float(i)) sum += float4(s.rgb, 1.0); }
          return sum.a > 0.0 ? float4(sum.rgb / sum.a, 1.0) : mine;
        }

        float4 mixed(FX fx, P p) {
          int2 t = int2(floor(fx.map(fx.uv) * fx.size / fx.padS)); if (any(t >= gridOf(fx, p))) return 0.0;
          float4 s = fx.passT[0].read(uint2(t)); if (s.a < 0.5) return 0.0;
          // Speckles are new in every frame of the file, patterns stay.
          float shot = floor((p.loop > 0.0 ? fmod(fx.time, max(p.loop, 1.0 / p.fps)) : fx.time) * p.fps + 1e-3);
          float th = p.mixing == 0 ? (bayer8(float2(t)) + 0.5 / 64.0) : (p.mixing == 1 ? fx.auxTile(0, (float2(t) + 0.5 + floor(hash21(shot) * 128.0)) / 128.0).r : 0.5);
          if (p.colors == 0) return float4(floor(s.rgb * 5.0 + clamp(th, 0.01, 0.99)) / 5.0, 1.0);
          texture2d<float> c = fx.passT[1]; int wide = int(c.get_width()), n = countOf(p); float3 a = 0.0, b = 0.0; float d = 1e9;
          for (int i = 0; i < n; i++) { float3 k = c.read(uint2(i % wide, i / wide)).rgb; float e = apart(s.rgb, k); if (e < d) { d = e; a = k; } }
          if (p.mixing == 2) return float4(a, 1.0);
          // The second color is the one that comes closest to the wanted one when both are mixed. Colors far apart would look noisy.
          float share = 0.0; for (int i = 0; i < n; i++) {
            float3 k = c.read(uint2(i % wide, i / wide)).rgb, v = k - a; float l = dot(v, v); if (l < 1e-5) continue;
            float f = clamp(dot(s.rgb - a, v) / l, 0.0, 0.5), e = apart(s.rgb, a + v * f) + 0.09 * apart(a, k) * f; if (e < d) { d = e; b = k; share = f; }
          }
          return float4(th < share ? b : a, 1.0);
        }

        // What a browser shows before a picture is there: a gray field with an edge and a little sign.
        static float4 empty(FX fx) {
          float u = 3.0 * fx.px; float2 q = fx.pos / u, end = fx.size / u, d = min(q, end - q); float3 c = 0.80; if (min(d.x, d.y) < 1.0) c = (q.x < 1.0 || q.y < 1.0) ? 0.45 : 0.96;
          float2 g = floor(q) - 7.0; if (all(g >= 0.0) && g.x < 18.0 && g.y < 15.0) {
            c = g.x < 1.0 || g.y < 1.0 || g.x > 16.0 || g.y > 13.0 ? float3(0.35) : float3(0.98);
            if (all(g > 1.0) && g.x < 16.0 && g.y < 13.0) { c = float3(0.62, 0.82, 1.0); if (length(g - float2(12.0, 5.0)) < 2.3) c = float3(1.0, 0.82, 0.22); if (g.y > 6.0 + abs(g.x - 6.0) * 0.9) c = float3(0.30, 0.68, 0.36); }
          }
          return float4(c, 1.0);
        }
        // Interlaced files send every eighth line first, then the ones half way between, and so on.
        static bool arrived(int y, float lines, float all) {
          if ((y & 7) == 0) return float(y / 8) < lines; lines -= all / 8.0;
          if ((y & 7) == 4) return float(y / 8) < lines; lines -= all / 8.0;
          if ((y & 3) == 2) return float(y / 4) < lines; lines -= all / 4.0;
          return (y & 1) == 1 && float(y / 2) < lines;
        }
        float4 page(FX fx, P p) {
          if (any(fx.uv < 0.0) || any(fx.uv >= 1.0)) return 0.0;
          float d = pixelOf(fx, p); int2 n = gridOf(fx, p), first = int2(floor((fx.pos - 0.5) / d)); float all = float(n.y), lines = all * fx.time / max(p.load, 1e-3), sum = 0.0; float4 c = 0.0;
          for (int i = 0; i < 4; i++) {
            int2 t = first + int2(i & 1, i >> 1); if (any(t < 0) || any(t >= n)) continue; float2 w = covered(fx.pos, float2(t) * d, float2(t + 1) * d); if (w.x * w.y <= 0.0) continue; sum += w.x * w.y;
            if (fx.time < p.load) {
              int y = t.y; for (int k = 0; k < 8 && y >= 0 && !arrived(y, lines, all); k++) y--;
              if (y < 0 || !arrived(y, lines, all)) {
                float solid = min(min(fx.src(float2(0.02)).a, fx.src(float2(0.98, 0.02)).a), min(fx.src(float2(0.02, 0.98)).a, fx.src(float2(0.98)).a)); c += empty(fx) * step(0.5, solid) * w.x * w.y; continue;
              }
              t.y = y;
            }
            float4 s = fx.passT[2].read(uint2(t)); c += float4(s.rgb * s.a, s.a) * w.x * w.y;
          }
          return c / max(sum, 1e-4);
        }
        """)
}
