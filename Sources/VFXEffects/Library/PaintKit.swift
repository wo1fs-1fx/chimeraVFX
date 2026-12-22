import VFXCore

/// Shader code the paint and stylize effects share: which way the shapes of a picture run, strokes that follow them, paper, canvas and light on paint.
enum PaintKit {
    /// The direction of the shapes, from a smoothed structure tensor. Passes: `.run("tensor")`, a small and a wide blur of it, then a step that calls `flowField`.
    static let flow = """
    // How light the picture is on white paper.
    static float toneOf(float4 c) { return luma(c.rgb) + 1.0 - c.a; }
    // How the colors change here, as a tensor (xx, yy, xy), and in w how dark it is. Strong edges are toned down so that they don't drown everything near them.
    static float4 tensorAt(FX fx, float2 uv, float reach) {
      float2 e = max(reach * fx.unit(), fx.texel());
      float4 a = fx.src(uv + e * float2(-1, -1)), b = fx.src(uv + e * float2(0, -1)), c = fx.src(uv + e * float2(1, -1)), d = fx.src(uv + e * float2(-1, 0));
      float4 f = fx.src(uv + e * float2(1, 0)), g = fx.src(uv + e * float2(-1, 1)), h = fx.src(uv + e * float2(0, 1)), i = fx.src(uv + e * float2(1, 1));
      float4 x = (c + 2.0 * f + i - a - 2.0 * d - g) * 0.25, y = (g + 2.0 * h + i - a - 2.0 * b - c) * 0.25;
      float3 t = float3(dot(x, x), dot(y, y), dot(x, y));
      float4 all = (a + b + c + d + f + g + h + i) * 0.125;
      return float4(t / sqrt(t.x + t.y + 0.0016), 1.0 - toneOf(all));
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
        float2 x = fx.pos, d = flowAt(fx, field, x) * (side == 0 ? 1.0 : -1.0), id = 1e6, at = 0.0, uv = 0.0; float3 rnd = 0.0; bool found = false;
        for (int i = 0; i <= n; i++) {
          float2 was = d, e = i < n ? flowAt(fx, field, x + d * h * 0.5) : d; float turned = dot(e, d) < 0.0 ? -1.0 : 1.0;
          d = e * turned;
          // Both ways begin on the line across the flow, and a step ends on the line that halves the angle to the next one (if that looks into the
          // same cell). So no seed slips through where the path bends, and none turns up twice.
          float2 on = i == 0 ? was : was + d, mid = x + d * h * 0.5, next = floor(mid / cell + shift); bool same = i == 0 || i == n || all(next == id);
          if (found && (!same || dot(at - x, on) < 0.0)) use.hit(at, uv, rnd);
          if (i == n) break;
          id = next; rnd = hash32(id + layer * 91.7 + 13.1); found = false;
          if (use.wants(rnd)) {
            // Seeds keep so far from the edges of their cell that a stroke is never looked for next door.
            at = (id + 0.5 + (rnd.xy - 0.5) * (1.0 - 1.15 * width / cell) - shift) * cell; float2 to = mid - at;
            float along = dot(to, d), bend = (was.x * d.y - was.y * d.x) / (i == 0 ? 0.5 * h : h), v = (dot(to, float2(-d.y, d.x)) - 0.5 * bend * (0.25 * h * h - along * along)) / r;
            found = abs(v) <= 1.0 && abs(along) < h * 0.5 + r && (!same || dot(at - x, on) >= 0.0);
            uv = float2((along - (float(i) + 0.5) * h) / reach, v) * turned;
          }
          x += d * h;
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

    /// The first steps of a drawing: 0 how colors change and how dark they are, 1 a small blur of that, 2 a wide one of the picture, 3 the way its strokes run,
    /// with how dark to draw in w, 4 its outlines, 5 the same smoothed along the shapes. The effect writes `field` (with `drawnField`) and `edges` (with `across`).
    static func study(_ near: @escaping @Sendable (ParamValues) -> Double) -> [Pass] {
        [.run("tensor", scale: 0.5), .blur(scale: 0.5, near), .blur(scale: 0.25, input: -1) { _ in 170 }, .run("field", scale: 0.5), .run("edges"), .run("trace")]
    }

    /// Outlines, shadows and strokes of a drawing. Needs `flow`; comes with the steps of `study`.
    static let lines = """
    float4 tensor(FX fx, P p) { return tensorAt(fx, fx.uv, 1.5); }
    // How dark the picture is around here. What is clear doesn't count, or everything near the edge of a small clip would look dark against it.
    static float around(FX fx) { float4 c = fx.pass(2, fx.uv); return (c.a - luma(c.rgb)) / max(c.a, 0.02); }
    // The flow, and how dark a drawing should be here: more contrast between neighbors than the picture has, and the whole brought near a middle gray,
    // so that a night scene keeps some white paper and a snow field some shadows.
    static float toDraw(float dark, float wide) { return clamp(1.5 * dark - 0.9 * wide + 0.14, 0.0, 1.0); }
    // negative: light lines on dark paper, which draw the lights and leave the shadows to the paper.
    static bool negative(float4 ink, float4 paper) { return paper.a > 0.5 && luma(ink.rgb) > luma(paper.rgb); }
    static float4 drawnField(FX fx, float2 own, float follow, bool negative) {
      float4 near = fx.pass(1, fx.uv); float dark = toDraw(near.w, around(fx));
      return float4(flowField(near.xyz, near.xyz, own, follow).xyz, negative ? 1.0 - dark : dark);
    }
    // The way the shapes run, whatever the strokes do; a steady slant where there are none.
    static float2 shapeAt(FX fx, float2 pos) { float4 t = fx.pass(1, pos / fx.size); return halfAngle(float2(t.y - t.x + 0.0035, -2.0 * t.z - 0.005)); }
    // Blurs from across the shapes, a little and a little more: outlines run where they differ. width is the line's, in pixels.
    // x: how dark to draw, sharper than in the field, y: how much darker it is than what is around, z: how much lighter (in brightness or in one of the
    // colors), w: noise for streaks.
    static float4 across(FX fx, texture2d<float> from, float width, bool negative) {
      float s = max(width * 0.5, 0.6), gap = max(1.0, s * 0.5), na = 0.0, nb = 0.0; float2 d = shapeAt(fx, fx.pos), n = float2(-d.y, d.x) / fx.size; float4 a = 0.0, b = 0.0;
      for (int i = -8; i <= 8; i++) {
        float x = float(i) * gap, wa = exp(-0.5 * x * x / (s * s)), wb = exp(-0.5 * x * x / (s * s * 4.5));
        float4 c = fx.tap(from, fx.uv + n * x), v = negative ? float4(c.rgb, luma(c.rgb)) : float4(c.rgb + 1.0 - c.a, toneOf(c));
        a += v * wa; b += v * wb; na += wa; nb += wb;
      }
      float4 e = b / nb - a / na;
      float dark = toDraw(1.0 - a.w / na, around(fx)), y = max(e.w, 0.7 * max3(e.x, e.y, e.z)), z = max(-e.w, -0.7 * min3(e.x, e.y, e.z));
      float4 out = float4(dark, y, z, vnoise(fx.pos / max(2.4 * fx.px, 1.5)));
      return negative ? float4(1.0 - dark, z, y, out.w) : out;
    }
    // Follows the shapes both ways and averages the outlines there: they get smooth and long.
    float4 trace(FX fx, P p) {
      float h = max(1.0, 3.0 * fx.px); float2 n = 1.0; float4 sum = fx.prev();
      for (int side = 0; side < 2; side++) {
        float2 x = fx.pos, d = shapeAt(fx, x) * (side == 0 ? 1.0 : -1.0);
        for (int k = 1; k <= 8; k++) {
          x += d * h; float2 e = shapeAt(fx, x); d = dot(e, d) < 0.0 ? -e : e;
          float2 w = float2(exp(-float(k * k) / 14.0), 1.0); sum += fx.prev(x / fx.size) * w.xxxy; n += w;
        }
      }
      return sum / n.xxxy;
    }
    // How much pigment a shadow takes. Light tones are left to the paper.
    static float shadow(float dark) { return -log(1.0 - 0.95 * pow(max(0.0, dark - 0.1) / 0.9, 1.35)); }
    // Pencil and chalk only reach the high spots of the paper until they are pressed hard. density: how much there would be on smooth paper.
    static float grip(float density, float high, float rough) { return density * mix(1.0, 1.35 * smoothstep(0.52, 0.86, high + 0.46 * min(density, 1.2)), rough); }
    // Ink of one color over paper; paper that is clear leaves only the ink.
    static float4 inked(float3 ink, float k, float4 paper, float3 sheet, float a) {
      return float4(ink * k + sheet * paper.a * (1.0 - k), k + paper.a * (1.0 - k)) * a;
    }
    """

    /// Drawings that are redrawn eight times a second. Needs `paper`.
    static let shaky = """
    // How far off the lines are this time, in pixels.
    static float2 tremble(FX fx, float shake) { return hand(fx.pos / fx.px * 1.6, floor(fx.time * 8.0) * step(0.001, shake) * 3.7) * shake * 3.5 * fx.px; }
    """
}
