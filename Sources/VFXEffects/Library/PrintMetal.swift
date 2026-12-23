/// Metal code the print effects share. Each effect puts the parts it needs in front of its own.
enum PrintMetal {
    /// Cells that sit on whole pixels, so their edges stay crisp at every render size. Steps before the last keep one texel for
    /// each cell in the corner of their picture, which makes heavy work per cell cheap.
    static let cells = """
    struct Cells { float2 size; int2 first, count; };
    static float2 whole(FX fx) { return float2(fx.srcT.get_width(), fx.srcT.get_height()); }
    // `smallest` is 2 for effects whose steps run at half size: there is room for that many cells only.
    static Cells cellGrid(FX fx, float2 size, float smallest = 1.0) {
      Cells g; g.size = max(smallest, round(size)); float2 room = fx.padO * whole(fx);
      g.first = int2(floor(-room / g.size)); g.count = int2(ceil((fx.size + room) / g.size)) - g.first; return g;
    }
    // The cell a texel of such a step stands for, and whether there is one.
    static int2 texelOf(FX fx, float scale = 1.0) { return int2(floor((fx.padO + fx.uv * fx.padS) * floor(whole(fx) * scale + 0.5))); }
    static bool isCell(Cells g, int2 t) { return all(t < g.count); }
    static int2 cellAt(FX fx, Cells g) { return int2(floor(fx.pos / g.size)) - g.first; }
    static float2 cellMiddle(FX fx, Cells g, int2 t) { return (float2(t + g.first) + 0.5) * g.size / fx.size; }
    static float4 cellRead(texture2d<float> t, Cells g, int2 c) {
      return t.read(uint2(clamp(c, int2(0), min(g.count, int2(t.get_width(), t.get_height())) - 1)));
    }
    // Rounding cells to whole pixels changes how many there are, but what happens to a row or column should stay in its place at every render
    // size. So those are counted in their exact size: the first and the last whose middle lies in cell `t`, or a last before the first if none.
    static int2 exactly(int t, float size, float exact) { return int2(ceil((float(t) + float2(0.0, 1.0)) * size / exact - 0.5)) - int2(0, 1); }
    // The picture averaged over a cell, so nothing flickers when it moves.
    static float4 cellColor(FX fx, Cells g, int2 t) {
      int2 n = clamp(int2(ceil(g.size * 0.5)), 1, 16); float2 at = float2(t + g.first) * g.size; float4 c = 0.0;
      for (int y = 0; y < n.y; y++) for (int x = 0; x < n.x; x++) c += fx.src((at + (float2(x, y) + 0.5) / float2(n) * g.size) / fx.size);
      return c / float(n.x * n.y);
    }
    """

    /// Light and shapes: evening out a picture before it is cut down to a few tones, and finding the way its shapes run.
    static let shapes = """
    // Brings the light around a place (`wide`) to the middle with a gamma, so that shapes show in dark and in bright parts.
    static float3 evened(float3 c, float wide, float middle, float amount) {
      return pow(clamp(c, 0.0, 1.0), mix(1.0, clamp(log(middle) / log(clamp(wide, 0.03, 0.97)), 0.35, 2.6), amount));
    }
    static float3 evened(FX fx, float2 uv, int wide, float middle, float amount) {
      return evened(plain(fx.src(uv)), luma(plain(fx.pass(wide, uv))), middle, amount);
    }

    // The way shapes run, in three steps: `slopes2` (products of the slopes of the step before), a blur of it, then `flow` keeps the direction
    // as a double angle in xy, which can be blended without flipping, and how sure it is in z. Where nothing happens it follows `calm`, a
    // direction of its own.
    static float4 slopes2(FX fx) {
      float2 e = max(fx.unit() * 1.5, fx.texel() * 2.0);
      float a = luma(fx.prev(fx.uv - e).rgb), b = luma(fx.prev(fx.uv + float2(e.x, -e.y)).rgb), c = luma(fx.prev(fx.uv + float2(-e.x, e.y)).rgb),
          d = luma(fx.prev(fx.uv + e).rgb);
      float2 g = float2(b + d - a - c, c + d - a - b) * 0.5; return float4(g.x * g.x, g.x * g.y, g.y * g.y, 1.0);
    }
    static float4 flow(float4 t, float2 calm) {
      float2 n = float2(-calm.y, calm.x) * 0.02; t.xyz += float3(n.x * n.x, n.x * n.y, n.y * n.y); float2 d = -float2(t.x - t.z, 2.0 * t.y);
      float l = length(d);
      return float4(d / max(l, 1e-8), l / max(t.x + t.z, 1e-8), 1.0);
    }
    static float2 along(float2 twice) {
      twice = normalize(twice + 1e-6); float c = sqrt(max(0.5 + 0.5 * twice.x, 0.0));
      return c > 1e-3 ? float2(c, twice.y / (2.0 * c)) : float2(0.0, 1.0);
    }
    // Noise smeared along the flow (step `i`): long streaks about `cell` wide and `reach` long, in reference pixels, with tapered ends. Around 0.5.
    static float streaks(FX fx, int i, float cell, float reach, float seed) {
      float sum = vnoise(fx.pos / fx.px / cell + seed) , all = 1.0; float2 first = along(fx.pass(i, fx.uv).xy);
      for (int side = -1; side <= 1; side += 2) {
        float2 q = fx.pos / fx.px, d = first * float(side);
        for (int k = 1; k <= 11; k++) {
          q += d * reach / 22.0; float2 n = along(fx.pass(i, q * fx.unit()).xy); d = dot(n, d) < 0.0 ? -n : n;
          float w = 1.0 - float(k) / 12.0; sum += vnoise(q / cell + seed) * w; all += w;
        }
      }
      return (sum / all - 0.5) * 2.1 + 0.5;
    }
    """

    /// Error diffusion: what a cell's color got wrong is passed on to the cells to its right and below. A cell can be settled once those to its
    /// left and above are, so this goes diagonal by diagonal in 64 steps, in strips that run side by side. Each strip starts from errors made
    /// up to look as if they had been passed on for a while. A step keeps the error in rgb and the outcome in alpha.
    static let diffusion = """
    static bool isTurn(FX fx, int2 t) { return ((t.x + 2 * t.y) & 63) == fx.iter; }
    static float4 waiting(FX fx, int2 t, float3 start) { return fx.iter == 0 ? float4(start, 0.0) : fx.prevT.read(uint2(t)); }
    static float3 from(FX fx, int2 t, int x, int y) { return t.x + x < 0 || t.y + y < 0 ? float3(0.0) : fx.prevT.read(uint2(t + int2(x, y))).rgb; }
    // The error that arrives at a cell, in Floyd and Steinberg's shares. `crisp` drops a quarter of it, as Bill Atkinson did: cleaner blacks
    // and whites.
    static float3 arriving(FX fx, int2 t, float3 start, bool crisp) {
      if (fx.iter == 0) return start;
      if (crisp)
        return (from(fx, t, -1, 0) + from(fx, t, -2, 0) + from(fx, t, 1, -1) + from(fx, t, 0, -1) + from(fx, t, -1, -1) + from(fx, t, 0, -2)) * 0.125;
      return from(fx, t, -1, 0) * 0.4375 + from(fx, t, 1, -1) * 0.1875 + from(fx, t, 0, -1) * 0.3125 + from(fx, t, -1, -1) * 0.0625;
    }
    // A likely error for a value between two levels (0..1): just above the lower one it has mostly been piling up, just below the upper one
    // it is the other way round.
    static float likely(float between, float noise) { return (0.5 - between) * 0.5 + (noise - 0.5) * (0.5 + min(between, 1.0 - between)); }
    """

    /// Halftone screens: how much ink lies on a point, for dots or lines whose size follows the tone.
    static let screens = """
    // How far a dot reaches (in cells) to cover this share of its cell, also when neighboring dots grow into each other.
    static float reach(float share, int shape) {
      if (shape == 1) return share < 0.5 ? sqrt(share * 0.5) : 1.0 - sqrt((1.0 - share) * 0.5);
      if (shape == 2) return share * 0.5;
      if (shape == 3) return sqrt(share) * 0.5;
      return share < 0.7854 ? sqrt(share / PI) : 0.7071 - 0.2071 * sqrt((1.0 - share) / 0.2146) + 0.01 * step(0.995, share);
    }
    static float dotDistance(float2 q, float share, int shape) {
      float r = reach(share, shape); if (share < 0.004) return 1.0;
      if (shape == 1) return (abs(q.x) + abs(q.y) - r) * 0.7071;
      if (shape == 2) return abs(q.y) - r;
      if (shape == 3) return max(abs(q.x), abs(q.y)) - r;
      return length(q) - r;
    }
    """

    /// Paper and ink. Positions are in reference pixels, so the texture has the same size in every render.
    static let paper = """
    // Tiny unevenness and faint clouds, around 0.
    static float paperGrain(float2 q) { return (fbm(q * 0.42, 3) - 0.5) * 0.7 + (fbm(q * 0.031 + 9.0, 3) - 0.5) * 0.5; }
    // Short bent hairs pressed into the paper: 0..1.
    static float fibers(float2 q, float cell, float seed) {
      float2 g = q / cell, i = floor(g); float k = 0.0;
      for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
        float2 c = i + float2(x, y); float3 h = hash32(c + seed * 17.0); float2 d = turn(g - c - h.xy, h.z * TAU);
        float bend = (hash12(c + 3.7 + seed) - 0.5) * 1.6, len = 0.25 + 0.55 * hash12(c.yx + 8.1);
        float line = abs(d.y - bend * d.x * d.x) * cell, along = abs(d.x) / len;
        k = max(k, smoothstep(1.1, 0.2, line) * smoothstep(1.0, 0.7, along) * (0.35 + 0.65 * h.x));
      }
      return k;
    }
    // Where ink didn't take, 0..1: specks of bare paper that crowd together in dry patches, which are also a little paler.
    static float thinInk(float2 q, float amount) {
      float dry = smoothstep(0.42, 0.74, fbm(q * float2(0.0034, 0.0062), 4)), speck = fbm(q * 0.62, 2), low = 0.83 - 0.30 * dry * amount;
      return clamp(amount * (dry * 0.16 + smoothstep(low, low + 0.10, speck)), 0.0, 1.0);
    }
    """
}
