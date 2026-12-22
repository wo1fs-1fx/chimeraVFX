/// Metal code the print effects share. Each effect puts the parts it needs in front of its own.
enum PrintMetal {
    /// Square cells that sit on whole pixels, so their edges stay crisp at every render size. Steps before the last keep one
    /// texel for each cell in the corner of their picture, which makes heavy work per cell cheap.
    static let cells = """
    struct Cells { float size; int2 first, count; };
    static float2 whole(FX fx) { return float2(fx.srcT.get_width(), fx.srcT.get_height()); }
    static Cells cellGrid(FX fx, float size) {
      Cells g; g.size = max(1.0, round(size)); float2 room = fx.padO * whole(fx);
      g.first = int2(floor(-room / g.size)); g.count = int2(ceil((fx.size + room) / g.size)) - g.first; return g;
    }
    // The cell a texel of such a step stands for, and whether there is one.
    static int2 texelOf(FX fx) { return int2(floor((fx.padO + fx.uv * fx.padS) * whole(fx))); }
    static bool isCell(Cells g, int2 t) { return all(t < g.count); }
    static int2 cellAt(FX fx, Cells g) { return int2(floor(fx.pos / g.size)) - g.first; }
    static float4 cellRead(texture2d<float> t, Cells g, int2 c) { return t.read(uint2(clamp(c, int2(0), g.count - 1))); }
    // The picture averaged over a cell, so nothing flickers when it moves.
    static float4 cellColor(FX fx, Cells g, int2 t) {
      int n = clamp(int(ceil(g.size * 0.5)), 1, 16); float2 at = float2(t + g.first) * g.size; float4 c = 0.0;
      for (int y = 0; y < n; y++) for (int x = 0; x < n; x++) c += fx.src((at + (float2(x, y) + 0.5) / float(n) * g.size) / fx.size);
      return c / float(n * n);
    }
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
