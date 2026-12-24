import EditCore

extension GlitchEffects {
    /// A block coder like those of JPEG and early web video, as five steps: the picture is made small, turned into 8×8 blocks of
    /// frequencies, rounded coarsely, and turned back. Color is kept at half size. The effect after it says what goes in and how coarse it is:
    ///   float4 incoming(FX, P, float2 uv)          the picture
    ///   float pixelOf(FX, P)                       the size of one of its small pixels, in pixels of this render
    ///   float4 coarse(FX, P, int2 block, int2 freq) rounding: brightness, color, noise in the rounding, how much is added to the block
    static let coderSteps: [Pass] = [.run("squeeze"), .run("across"), .run("down"), .run("up"), .run("back")]
    static let coder = """
    static float pixelOf(FX fx, P p);
    static float4 incoming(FX fx, P p, float2 uv);
    static float4 coarse(FX fx, P p, int2 block, int2 freq);
    static float3 toYCC(float3 c) { float y = dot(c, float3(0.299, 0.587, 0.114)); return float3(y, (c.b - y) * 0.564, (c.r - y) * 0.713); }
    static float3 fromYCC(float3 c) { return float3(c.x + 1.403 * c.z, c.x - 0.344 * c.y - 0.714 * c.z, c.x + 1.773 * c.y); }
    // The small picture lies in the corner of each step's picture, one texel for each of its pixels.
    static int2 texelOf(FX fx) { return int2(floor(fx.map(fx.uv) * fx.size / fx.padS)); }
    static bool outside(FX fx, P p, int2 c) { return any(float2(c) * pixelOf(fx, p) >= fx.size / fx.padS); }
    static float4 area(FX fx, P p, float2 from, float size) {
      float2 full = fx.size / fx.padS; float4 s = 0.0;
      for (int i = 0; i < 9; i++) s += incoming(fx, p, ((from + (float2(i % 3, i / 3) + 0.5) / 3.0 * size) * pixelOf(fx, p) / full - fx.padO) / fx.padS);
      return s / 9.0;
    }
    float4 squeeze(FX fx, P p) {
      int2 c = texelOf(fx); if (outside(fx, p, c & ~15)) return 0.0;
      float4 s = area(fx, p, float2(c), 1.0); return float4(toYCC(s.rgb).x, toYCC(area(fx, p, float2(c & ~1), 2.0).rgb).yz, s.a);
    }
    static float wave(int n, int u) { return (u == 0 ? 0.35355339 : 0.5) * cos(float((2 * n + 1) * u) * PI / 16.0); }
    // One line of a block: from pixels to frequencies, or back. Brightness and alpha in blocks of 8 texels, color in blocks of 16.
    static float4 turnLine(FX fx, int2 c, bool x, bool back) {
      int a = x ? c.x : c.y, i = a & 7, j = (a & 15) >> 1, o = a - i, q = a - (a & 15), end = int(x ? fx.prevT.get_width() : fx.prevT.get_height()) - 1; float4 r = 0.0;
      for (int n = 0; n < 8; n++) {
        // A block cut off by the edge goes on with the last pixels; frequencies there was no room for are left out.
        int g = o + n, h = q + 2 * n; float2 in_ = back ? float2(g <= end, h <= end) : float2(1.0); g = min(g, end); h = min(h, end);
        float4 y = fx.prevT.read(uint2(x ? int2(g, c.y) : int2(c.x, g))) * in_.x, k = fx.prevT.read(uint2(x ? int2(h, c.y) : int2(c.x, h))) * in_.y;
        r.xw += y.xw * (back ? wave(i, n) : wave(n, i)); r.yz += k.yz * (back ? wave(j, n) : wave(n, j));
      }
      return r;
    }
    float4 across(FX fx, P p) { int2 c = texelOf(fx); return outside(fx, p, c & ~15) ? float4(0.0) : turnLine(fx, c, true, false); }
    static float rounded(float x, float size, float noise) { float a = abs(x) / size; return sign(x) * floor(a + 0.42 + noise) * size; }
    float4 down(FX fx, P p) {
      int2 c = texelOf(fx); if (outside(fx, p, c & ~15)) return 0.0;
      float4 f = turnLine(fx, c, false, false); int2 u = c & 7, v = (c & 15) >> 1;
      float4 k = coarse(fx, p, c >> 4, u), m = coarse(fx, p, c >> 4, v);
      // Fine detail is rounded far more than the block's average.
      float a = float(u.x + u.y), b = float(v.x + v.y), y = a == 0.0 ? 0.05 * sqrt(k.x) : (0.03 + 0.026 * a) * k.x, z = b == 0.0 ? 0.06 * sqrt(m.y) : min(0.06 + 0.07 * b, 0.4) * m.y;
      float n = (hash13(float3(float2(c.yx), floor(fx.time * 10.0))) - 0.5) * k.z;
      return float4(rounded(f.x, y, n) + (a == 0.0 ? k.w : 0.0), rounded(f.y, z, n), rounded(f.z, z, n), rounded(f.w, max(y * 0.7, 0.02), n));
    }
    float4 up(FX fx, P p) { int2 c = texelOf(fx); return outside(fx, p, c & ~15) ? float4(0.0) : turnLine(fx, c, false, true); }
    float4 back(FX fx, P p) { int2 c = texelOf(fx); return outside(fx, p, c & ~15) ? float4(0.0) : turnLine(fx, c, true, true); }
    // The finished small picture at a place of the large one; soft joins its pixels smoothly.
    static float4 decoded(FX fx, P p, int step_, float2 uv, bool soft) {
      texture2d<float> t = fx.passT[step_]; float2 room = float2(t.get_width(), t.get_height()), full = fx.size / fx.padS, n = full / pixelOf(fx, p), at = clamp(fx.map(uv) * n, 0.5, n - 0.5);
      float4 c = t.sample(smpClamp, (soft ? at : floor(at) + 0.5) / room); float a = clamp(c.a, 0.0, 1.0);
      return float4(clamp(fromYCC(c.xyz), 0.0, a), a);
    }

    """

    static let badCompression = EffectDef(
        "badCompression", "Bad Compression", .glitch,
        about: "The picture as a file squeezed far too small: flat 8×8 blocks, crawling noise around edges, smeared colors and now and then a broken block. For found footage, memes and dead links.",
        tags: ["jpeg", "low quality", "blocky", "macroblock", "deep fried", "bitrate", "mosquito noise", "quality loss", "fried meme", "cursed image", "crunchy", "compressed", "low bitrate", "pixelated", "meme", "bad quality", "compression artifacts", "potato quality"],
        params: [
            .percent("amount", "Amount", 60, 0...100, "How hard it is squeezed"),
            .px("block", "Block Size", 26, 8...240, "Size of one block; its 8×8 pixels grow with it", slider: 8...120),
            .percent("color", "Color Loss", 50, 0...100, "How coarse and smeared the colors get"),
            .percent("errors", "Broken Blocks", 12, 0...100, "Runs of blocks with wrong brightness, color or patterns"),
            .percent("flicker", "Crawling", 45, 0...100, "The noise around edges changes ten times a second"),
            .toggle("soft", "Smooth Pixels", true, "Joins the coarse pixels smoothly, as a video player does"),
        ],
        presets: [
            EffectPreset("Shared Too Often", ["amount": 78, "block": 20, "color": 75, "errors": 0, "flicker": 20]),
            EffectPreset("Thumbnail", ["amount": 55, "block": 72, "color": 60, "errors": 0, "flicker": 10]),
            EffectPreset("Crushed Pixels", ["amount": 88, "block": 64, "color": 80, "soft": false, "errors": 8]),
            EffectPreset("Broken Download", ["amount": 60, "block": 32, "errors": 70, "flicker": 80]),
        ],
        passes: coderSteps + [.run("show")], animated: true,
        shader: coder + """
        static float pixelOf(FX fx, P p) { return max(p.block / 8.0, 1.0); }
        static float4 incoming(FX fx, P p, float2 uv) { return fx.src(uv); }
        static float runOf(int2 block, float k) { return floor((float(block.x) + 40.0 * hash12(float2(block.y, k))) / (3.0 + 14.0 * hash12(float2(block.y, k + 5.0)))); }
        static float4 coarse(FX fx, P p, int2 block, int2 freq) {
          float k = floor(fx.time * 5.0), a = p.amount; a = 0.15 + 16.0 * a * a * (0.6 + 0.8 * hash12(float2(block)));
          float4 r = float4(a, a * (0.3 + 2.2 * p.color), p.flicker * 0.7, 0.0);
          // Errors run along a row: only the average is left, or one frequency too many.
          float3 h = hash33(float3(runOf(block, k), block.y, k));
          if (h.x < p.errors * 0.3) {
            if (h.y < 0.45) { r.xy *= 40.0; r.w = (h.z - 0.5) * 3.0; }
            else if (h.y < 0.75) r.w = (h.z - 0.5) * 4.0;
          }
          return r;
        }
        float4 show(FX fx, P p) {
          float2 uv = fx.uv, full = fx.size / fx.padS; float k = floor(fx.time * 5.0); int2 block = int2(floor(fx.map(uv) * full / pixelOf(fx, p) / 16.0));
          float3 h = hash33(float3(runOf(block, k), block.y, k)); bool broken = h.x < p.errors * 0.3;
          if (broken && h.y > 0.6) uv -= float2(floor(h.z * 9.0) - 4.0, 0.0) * 16.0 * pixelOf(fx, p) / fx.size;
          float4 c = decoded(fx, p, 4, uv, p.soft);
          if (broken && h.y > 0.4 && h.y < 0.7) c.rgb = clamp(fromYCC(toYCC(c.rgb) * float3(1.0, 0.4, 0.4) + float3(0.0, h.z - 0.5, 0.4 - h.z) * 0.7 * c.a), 0.0, c.a);
          return c;
        }
        """)
}
