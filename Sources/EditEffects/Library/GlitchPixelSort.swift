import EditCore

extension GlitchEffects {
    /// A real sort, not a smear: the picture is read into a grid of lines along the direction, each line is cut into runs of pixels
    /// inside the brightness range, and a sorting network (36 rounds for runs of up to 256 cells) puts every run in order.
    static let pixelSort = EffectDef(
        "pixelSort", "Pixel Sort", .glitch,
        about: "Sorts the pixels of a brightness range into long streaks, so skies and lights melt into silky lines. Keyframe the length to let a picture run out.",
        tags: ["pixel sorting", "streaks", "melt", "drip", "glitch art", "smear", "lines", "sorting", "melting", "stretch"],
        params: [
            .px("length", "Length", 640, 0...2000, "The longest a streak can get", slider: 0...1200),
            .angle("angle", "Angle", 90, "Streaks run this way from dark to bright: 90 is down, 0 is right"),
            .percent("low", "From Brightness", 26, 0...100, "Darker pixels stay in place"),
            .percent("high", "To Brightness", 100, 0...100, "Brighter pixels stay in place"),
            .choice("by", "Sort By", "brightness", [("brightness", "Brightness"), ("hue", "Hue"), ("saturation", "Saturation")], "What the pixels of a streak are put in order by"),
            .px("line", "Line Width", 3, 1...60, "Thickness of the streaks", slider: 1...20),
            .percent("uneven", "Uneven", 65, 0...100, "Streaks of different lengths, with some lines left alone"),
            .percent("over", "Run Over Edges", 50, 0...100, "How far streaks run out of letters, cut-outs and small clips. Nothing to see on a picture that fills the frame"),
        ],
        presets: [
            EffectPreset("Melting Sky", ["length": 1500, "low": 20, "high": 80, "line": 2, "uneven": 25]),
            EffectPreset("Side Wind", ["angle": 0, "length": 600, "low": 25]),
            EffectPreset("Dark Rain", ["low": 0, "high": 45, "length": 700, "uneven": 85]),
            EffectPreset("Coarse Threads", ["line": 12, "length": 800, "low": 20, "uneven": 90, "angle": -90]),
            EffectPreset("Slanted Hues", ["by": "hue", "angle": 35, "low": 15, "length": 700]),
        ],
        passes: [
            .run("cells", scale: 0.6),
            .run("runs", scale: 0.6, times: { _ in 4 }),
            .run("order", scale: 0.6, times: { _ in 36 }),
            .run("behind", scale: 0.6, times: { _ in 4 }),
            .run("show"),
        ],
        margin: { min($0["over"] / 100 * $0["length"], 480) },
        shader: tools + """
        // The grid the sort works on: i counts cells along the direction, j the lines. It lies in the corner of the steps' pictures.
        struct Grid {
          float2 dir, side, full, cells, step_; bool flat_;
          Grid(FX fx, P p, float2 room) {
            dir = float2(cos(p.angle), sin(p.angle)); side = float2(-dir.y, dir.x); full = fx.size / fx.padS; flat_ = abs(dir.x) >= abs(dir.y);
            float2 e = float2(dot(full, abs(dir)), dot(full, abs(side)));
            // Long streaks are smooth along their way, so they get longer cells; both fit into the room there is.
            float2 most = flat_ ? room : room.yx;
            step_ = max(float2(max(p.line, p.length / 210.0), p.line), e / most); cells = min(e / step_, most);
          }
          float2 of(float2 at) const { float2 q = at - 0.5 * full; return float2(dot(q, dir), dot(q, side)) / step_ + 0.5 * cells; }
          float2 place(float2 c) const { float2 q = (c + 0.5 - 0.5 * cells) * step_; return 0.5 * full + dir * q.x + side * q.y; }
          uint2 texel(float2 c) const { return uint2(max(flat_ ? c : c.yx, 0.0)); }
          bool has(float2 c) const { return c.x >= 0.0 && c.y >= 0.0 && c.x < cells.x && c.y < cells.y; }
        };
        static float2 cellAt(FX fx, Grid g, float2 room) { float2 q = floor(fx.map(fx.uv) * room); return g.flat_ ? q : q.yx; }
        static float4 look(FX fx, Grid g, float2 c) {
          float4 s = 0.0; for (int i = 0; i < 4; i++) s += pick(fx, (g.place(c + float2(i & 1, i >> 1) * 0.5 - 0.25) / g.full - fx.padO) / fx.padS);
          return s * 0.25;
        }
        static bool wanted(float4 c, P p) { float l = luma(plain(c)); return c.a > 0.5 && l >= p.low && l <= p.high + 0.003; }

        // The color of each cell. Alpha: 0 goes on with the run, 1 starts a new one, 2 stays where it is, 3 is empty.
        float4 cells(FX fx, P p) {
          float2 room = floor(fx.size / fx.padS * 0.6 + 0.5); Grid g(fx, p, room); float2 c = cellAt(fx, g, room);
          if (!g.has(c)) return 0.0;
          float4 s = look(fx, g, c), before = look(fx, g, c - float2(1.0, 0.0));
          float3 r = hash32(float2(c.y, 7.0)); float most = p.length / g.step_.x * (1.0 - p.uneven * 0.75 * r.x);
          if (s.a <= 0.5) return float4(0.0, 0.0, 0.0, 3.0);
          if (!wanted(s, p) || most < 1.5 || r.z < p.uneven * 0.2) return float4(plain(s), 2.0);
          float at = c.x + r.y * most; bool cut = floor(at / most) != floor((at - 1.0) / most);
          return float4(plain(s), cut || !wanted(before, p) ? 1.0 : 0.0);
        }
        // Numbers the runs of a block of 256 cells by adding up the starts before each cell. Lines have their blocks at different places.
        static int inBlock(float2 c) { return (int(c.x) + int(hash12(float2(c.y, 1.0)) * 256.0)) & 255; }
        float4 runs(FX fx, P p) {
          float2 room = float2(fx.prevT.get_width(), fx.prevT.get_height()); Grid g(fx, p, room); float2 c = cellAt(fx, g, room);
          if (!g.has(c)) return 0.0;
          int l = inBlock(c), w = 1 << (2 * fx.iter); float4 s = fx.prevT.read(g.texel(c));
          float n = fx.iter == 0 ? min(s.a, 1.0) : s.a;
          for (int k = 1; k < 4; k++) if (l - k * w >= 0 && c.x - float(k * w) >= 0.0) { float a = fx.prevT.read(g.texel(c - float2(k * w, 0.0))).a; n += fx.iter == 0 ? min(a, 1.0) : a; }
          return float4(s.rgb, n);
        }
        static float valueOf(float3 c, int by) { if (by == 0) return luma(c); float3 h = rgb2hsv(c); return by == 1 ? h.x : h.y; }
        // One round of the network: every cell meets a partner, the smaller goes first. Runs are kept apart by their number.
        float4 order(FX fx, P p) {
          float2 room = float2(fx.prevT.get_width(), fx.prevT.get_height()); Grid g(fx, p, room); float2 c = cellAt(fx, g, room);
          if (!g.has(c)) return 0.0;
          int n = fx.iter, k = 1; while (n >= k) { n -= k; k++; }
          int l = inBlock(c), o = l ^ (n == 0 ? (1 << k) - 1 : 1 << (k - 1 - n)); float2 d = c + float2(o - l, 0.0);
          float4 a = fx.prevT.read(g.texel(c));
          if (!g.has(d)) return a;
          float4 b = fx.prevT.read(g.texel(d)); float x = valueOf(a.rgb, p.by), y = valueOf(b.rgb, p.by);
          bool less = b.a < a.a || (b.a == a.a && y < x), more = b.a > a.a || (b.a == a.a && y > x);
          return (o > l ? less : more) ? b : a;
        }
        // How many cells back along the line the picture ends: 1 is this very cell, 0 means there is none within 256 cells.
        float4 behind(FX fx, P p) {
          float2 room = float2(fx.prevT.get_width(), fx.prevT.get_height()); Grid g(fx, p, room); float2 c = cellAt(fx, g, room);
          if (!g.has(c)) return 0.0;
          int w = 1 << (2 * fx.iter);
          for (int k = 0; k < 4; k++) {
            float2 d = c - float2(k * w, 0.0); if (d.x < 0.0) break;
            float n = fx.iter == 0 ? step(fx.passT[0].read(g.texel(d)).a, 2.5) : fx.prevT.read(g.texel(d)).r;
            if (n > 0.0) return n + float(k * w);
          }
          return 0.0;
        }
        float4 show(FX fx, P p) {
          float4 s = fx.src(); texture2d<float> t = fx.passT[2]; Grid g(fx, p, float2(t.get_width(), t.get_height()));
          float2 at = g.of(fx.map(fx.uv) * g.full), c = floor(at);
          if (!g.has(c)) return s;
          if (s.a < 0.999 && p.over > 0.0) {
            // Streaks run on where the picture ends: a few long ones, many short ones. They thin out on their way, so words stay readable.
            float n = fx.passT[3].read(g.texel(c)).r; float2 r = hash22(float2(c.y, 19.0));
            float reach = p.over * p.length * pow(r.x, 4.5 * p.uneven) * step(p.uneven * 0.2, r.y), far = (n - 1.0) * g.step_.x / max(reach, 1.0);
            if (n > 0.0 && far < 1.0) s += float4(t.read(g.texel(c - float2(n - 1.0, 0.0))).rgb, 1.0) * (1.0 - s.a) * (1.0 - 0.75 * far);
          }
          if (fx.passT[0].read(g.texel(c)).a > 1.5) return s;
          // Smooth along the streak, as long as the neighbor belongs to it too.
          float f = at.x - c.x - 0.5; float2 d = c + float2(f < 0.0 ? -1.0 : 1.0, 0.0);
          float4 a = t.read(g.texel(c)), b = g.has(d) ? t.read(g.texel(d)) : a;
          return premul(b.a == a.a ? mix(a.rgb, b.rgb, abs(f)) : a.rgb, s.a);
        }
        """)
}
