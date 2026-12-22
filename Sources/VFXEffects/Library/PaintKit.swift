import VFXCore

/// Shader code the paint and stylize effects share: which way the shapes of a picture run, strokes that follow them, paper, canvas and light on paint.
enum PaintKit {
    /// The direction of the shapes, from a smoothed structure tensor. Passes: `.run("tensor")`, a small and a wide blur of it, then a step that calls `flowField`.
    static let flow = """
    // How the colors change here, as a tensor (xx, yy, xy). Strong edges are toned down so that they don't drown everything near them.
    static float4 tensorAt(FX fx, float2 uv, float reach) {
      float2 e = max(reach * fx.unit(), fx.texel());
      float4 a = fx.src(uv + e * float2(-1, -1)), b = fx.src(uv + e * float2(0, -1)), c = fx.src(uv + e * float2(1, -1)), d = fx.src(uv + e * float2(-1, 0));
      float4 f = fx.src(uv + e * float2(1, 0)), g = fx.src(uv + e * float2(-1, 1)), h = fx.src(uv + e * float2(0, 1)), i = fx.src(uv + e * float2(1, 1));
      float4 x = (c + 2.0 * f + i - a - 2.0 * d - g) * 0.25, y = (g + 2.0 * h + i - a - 2.0 * b - c) * 0.25;
      float3 t = float3(dot(x, x), dot(y, y), dot(x, y));
      return float4(t / sqrt(t.x + t.y + 0.0016), 1.0);
    }
    // A direction (cos, sin) from its doubled angle, which can be blended and filtered without caring about signs.
    static float2 halfAngle(float2 v) {
      v /= length(v) + 1e-6;
      if (v.x >= 0.0) { float c = sqrt(0.5 + 0.5 * v.x); return float2(c, v.y / (2.0 * c)); }
      float s = sqrt(0.5 - 0.5 * v.x); return float2(v.y / (2.0 * s), s);
    }
    static float2 doubleAngle(float a) { return float2(cos(2.0 * a), sin(2.0 * a)); }
    // A direction of its own (as a doubled angle): a steady slant that swirl bends into waves and then into eddies.
    static float2 eddies(float2 q, float slant, float swirl) {
      float e = 0.12, x = fbm(q + float2(0, e), 2) - fbm(q - float2(0, e), 2), y = fbm(q - float2(e, 0), 2) - fbm(q + float2(e, 0), 2);
      float2 v = float2(cos(slant), sin(slant)) * 0.5 + float2(x, y) / e * swirl;
      return float2(v.x * v.x - v.y * v.y, 2.0 * v.x * v.y) / max(dot(v, v), 1e-6);
    }
    // xy: doubled angle of the way the shapes run, z: how clearly (0..1), w: how strong the edges are.
    // near and far are the two blurs of the tensor; own is the direction (doubled angle) where there are no shapes.
    static float4 flowField(float3 near, float3 far, float2 own, float follow) {
      float3 t = near + far * 0.35;
      float2 v = float2(t.y - t.x, -2.0 * t.z) * follow;
      float sum = t.x + t.y;
      v += own * (0.012 + 0.35 * sum * (1.0 - follow));
      float n = length(v);
      return float4(v / max(n, 1e-6), clamp(n / (sum + 0.012), 0.0, 1.0), near.x + near.y);
    }
    static float2 flowAt(FX fx, int field, float2 pos) { return halfAngle(fx.pass(field, pos / fx.size).xy); }
    """

    /// Clean areas of color, without blur across edges. Needs `flow`.
    static let calm = """
    // Of eight sectors around a pixel, reaching further along the shapes, the calm ones count most. from is the (slightly blurred) picture, f the flow here.
    // Gives plain colors; w is how much of the surroundings was there at all.
    static float4 calmColor(FX fx, texture2d<float> from, float4 f, float radius, float hard) {
      float2 d = halfAngle(f.xy);
      float a = radius * (1.0 + f.z), b = radius / (1.0 + f.z), all = 0.0;
      float3 m[8], s[8]; float w[8];
      for (int k = 0; k < 8; k++) { m[k] = 0.0; s[k] = 0.0; w[k] = 0.0; }
      for (int y = -4; y <= 4; y++) for (int x = -4; x <= 4; x++) {
        float2 q = float2(x, y) / 4.0; float r2 = dot(q, q);
        if (r2 > 1.1) continue;
        float2 o = d * q.x * a + float2(-d.y, d.x) * q.y * b;
        float4 t = fx.tap(from, fx.uv + o / fx.size); float3 c = plain(t);
        float g = exp(-3.0 * r2) * t.a, sum = 0.0, v[8];
        all += g;
        // Each sector's share: large in its own direction, with soft borders.
        float2 e = q;
        for (int k = 0; k < 8; k++) {
          float z = max(0.0, e.x + 0.33 - 3.77 * e.y * e.y); v[k] = z * z; sum += v[k];
          e = float2(e.x + e.y, e.y - e.x) * 0.70710678;
        }
        g /= max(sum, 1e-5);
        for (int k = 0; k < 8; k++) { float part = v[k] * g; m[k] += c * part; s[k] += c * c * part; w[k] += part; }
      }
      if (all < 0.01) return 0.0;
      float3 sum = 0.0; float n = 0.0;
      for (int k = 0; k < 8; k++) {
        float3 mean = m[k] / max(w[k], 1e-6), spread = abs(s[k] / max(w[k], 1e-6) - mean * mean);
        float t = w[k] / (1.0 + pow(hard * (spread.x + spread.y + spread.z), 4.0));
        sum += mean * t; n += t;
      }
      return float4(sum / max(n, 1e-9), all);
    }
    """

    /// Strokes that follow the flow. Needs `flow`.
    static let strokes = """
    // Strokes start at seeds scattered over a grid and run along the flow, reach pixels both ways. This walks along the flow from here;
    // the strokes whose seed it passes are the ones that cover this spot. For each it calls
    //   use.wants(rnd): whether to look at it at all, and
    //   use.hit(at, uv, rnd): at is the seed, uv.x how far along the stroke this is (-1..1), uv.y how far across (-1..1), rnd three random numbers of its own.
    template <typename T> static void walk(FX fx, int field, float width, float reach, float layer, thread T& use) {
      float cell = width * 1.4, r = width * 0.5, h = width * 0.55, shift = layer * 17.3;
      int n = clamp(int(ceil(reach / h)), 1, 24);
      h = reach / float(n);
      for (int side = 0; side < 2; side++) {
        float2 x = fx.pos, d = flowAt(fx, field, x) * (side == 0 ? 1.0 : -1.0);
        for (int i = 0; i < n; i++) {
          float2 e = flowAt(fx, field, x + d * h * 0.5), was = d; float turned = dot(e, d) < 0.0 ? -1.0 : 1.0;
          d = e * turned;
          float2 mid = x + d * h * 0.5, id = floor(mid / cell + shift); float3 rnd = hash32(id + layer * 91.7 + 13.1);
          float bend = i == 0 ? 0.0 : (was.x * d.y - was.y * d.x) / h;
          x += d * h;
          if (!use.wants(rnd)) continue;
          float2 at = (id + 0.5 + (rnd.xy - 0.5) * (1.0 - width / cell) - shift) * cell, to = mid - at;
          float along = dot(to, d), v = (dot(to, float2(-d.y, d.x)) + 0.5 * bend * along * along) / r;
          // A little more than half a step, so that none slips through where the path bends; it may turn up twice then.
          if (abs(along) > h * 0.55 || abs(v) > 1.0) continue;
          float u = ((float(i) + 0.5) * h - along) * (side == 0 ? 1.0 : -1.0);
          use.hit(at, float2(u / reach, v) * turned, rnd);
        }
      }
    }
    """

    /// Separate straight strokes, each with its own slant. Needs `flow`.
    static let dabs = """
    // Calls use.wants and use.hit like walk, for strokes scattered over a grid of cells. Each turns up to spread radians away from the flow, less where
    // the shapes are clear, and is bent up to arc. width and reach (half the length) are in pixels; reach should not be more than twice the cell.
    template <typename T> static void scatter(FX fx, int field, float cell, float width, float reach, float spread, float arc, float layer, thread T& use) {
      float2 shift = layer * float2(17.3, 7.9), home = floor(fx.pos / cell + shift);
      for (int y = -2; y <= 2; y++) for (int x = -2; x <= 2; x++) {
        float2 id = home + float2(x, y); float3 rnd = hash32(id + layer * 91.7 + 13.1);
        if (!use.wants(rnd)) continue;
        float2 at = (id + rnd.xy - shift) * cell, to = fx.pos - at;
        if (dot(to, to) > reach * reach + width * width) continue;
        float4 f = fx.pass(field, at / fx.size);
        float2 d = turn(halfAngle(f.xy), (fract(rnd.z * 57.31) - 0.5) * 2.0 * spread * (1.0 - 0.8 * f.z));
        float2 uv = float2(dot(to, d) / reach, dot(to, float2(-d.y, d.x)) * 2.0 / width);
        uv.y += (fract(rnd.z * 91.7) - 0.5) * 2.0 * arc * (uv.x * uv.x - 0.4);
        if (abs(uv.x) < 1.0 && abs(uv.y) < 1.0) use.hit(at, uv, rnd);
      }
    }
    """

    /// Canvas and light on paint.
    static let relief = """
    // How high a plain canvas weave stands (0..1), q in threads. It fades to its average when the threads get finer than the pixels.
    static float weave(float2 q, float pixels) {
      q += 0.10 * (float2(vnoise(q * float2(0.9, 0.12)), vnoise(q * float2(0.12, 0.9) + 40.0)) - 0.5);
      float2 c = floor(q), f = cos(PI * (fract(q) - 0.5));
      bool over = fract((c.x + c.y) * 0.5) < 0.25;
      float side = over ? c.y : c.x, thread_ = 0.8 + 0.35 * hash11(side * 1.37 + (over ? 7.0 : 91.0));
      float h = over ? f.y * (0.45 + 0.55 * f.x) : f.x * (0.45 + 0.55 * f.y);
      return mix(0.42, h * thread_, smoothstep(1.6, 3.4, pixels));
    }
    // Which way the light comes from (angle in the picture, height above it).
    static float3 lightFrom(float angle, float up) { return normalize(float3(cos(angle), sin(angle), up)); }
    // Light on a glossy surface with normal n: x how bright it is (1 when flat), y its shine.
    static float2 gloss(float3 n, float3 from, float sharp) {
      float flat_ = pow(from.z * 0.5 + 0.5, sharp * 0.5);
      return float2(dot(n, from) / from.z, max(0.0, pow(max(0.0, dot(n, normalize(from + float3(0, 0, 1)))), sharp) - flat_));
    }
    """

    /// Paper.
    static let paper = """
    // The tooth of rough paper (0..1, around 0.5): q in reference pixels. Never finer than about two pixels of the render, so it doesn't shimmer when small.
    static float tooth(float2 q, float px) {
      float s = max(3.2, 2.0 / px);
      // Each layer is turned another way, or the bumps would line up in rows.
      float n = 0.46 * vnoise(turn(q, 0.5) / s) + 0.30 * vnoise(turn(q, 1.3) / (s * 1.7) + 31.7) + 0.24 * vnoise(turn(q, 2.2) / (s * 5.3) + 7.3);
      return clamp(0.5 + 1.35 * (n - 0.5), 0.0, 1.0);
    }
    // Uneven lines of a hand: pushes positions around by up to 1, slowly and with a little tremble. q in reference pixels.
    static float2 hand(float2 q, float seed) { return noise2(float3(q / 110.0, seed)) * 0.75 + noise2(float3(q / 23.0, seed + 9.0)) * 0.25; }
    """
}
