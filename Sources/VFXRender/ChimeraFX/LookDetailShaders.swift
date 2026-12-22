extension LookShaders {
    /// Tools that work on detail: lens softness, clarity, skin smoothing and sharpening.
    static let detail = """
    // ---- blur that differs from place to place

    constexpr sampler smpMirror(filter::linear, address::mirrored_repeat);

    fragment Rounded look_premul(VOut in [[stage_in]], texture2d<float> work [[texture(0)]]) { return premul(work.read(uint2(in.position.xy))); }

    // Half the size, softly, with the picture mirrored at its edges.
    fragment Rounded look_down(VOut in [[stage_in]], texture2d<float> t [[texture(0)]]) {
      float2 px = 1.0 / float2(t.get_width(), t.get_height()), uv = (floor(in.position.xy) * 2.0 + 1.0) * px, d = 0.75 * px;
      return 0.25 * (t.sample(smpMirror, uv - d) + t.sample(smpMirror, uv + d) + t.sample(smpMirror, uv + float2(d.x, -d.y)) + t.sample(smpMirror, uv + float2(-d.x, d.y)));
    }

    // Mixes ready-made blurs, each twice as wide as the one before. p: how many, tilt (else round), centre x, y,
    // then for round: size, softness, roundness; for tilt: the band's direction x, y, half its width, where the blur is full; then size and width of each blur.
    fragment Rounded look_lens(VOut in [[stage_in]], constant At &at [[buffer(0)]], constant float *p [[buffer(1)]], texture2d<float> work [[texture(0)]], array<texture2d<float>, 6> soft [[texture(1)]]) {
      float4 c = work.read(uint2(in.position.xy));
      float2 centre = float2(p[2], p[3]);
      float t;
      if (p[1] > 0.5) {
        float d = abs(dot(cell(in.position, at) - centre * at.size, float2(p[4], p[5]))) / at.unit;
        t = smoothstep(p[6], p[7], d);
      } else t = ring(across(in.position, at), centre, p[4], p[5], p[6], at);
      if (t <= 0.0) return c;
      int n = int(p[0]), b = 0;
      constant float2 *each = (constant float2 *)(p + 8);   // (how many times smaller, how wide compared to the widest)
      while (b < n - 1 && each[b].y < t) b++;
      float4 s = soft[b].sample(smpMirror, in.position.xy / (each[b].x * float2(soft[b].get_width(), soft[b].get_height())));
      float3 wide = s.a > 1e-6 ? s.rgb / s.a : c.rgb, narrow = c.rgb;
      float k = t / each[0].y;
      if (b > 0) {
        s = soft[b - 1].sample(smpMirror, in.position.xy / (each[b - 1].x * float2(soft[b - 1].get_width(), soft[b - 1].get_height())));
        if (s.a > 1e-6) narrow = s.rgb / s.a;
        k = (t - each[b - 1].y) / (each[b].y - each[b - 1].y);
      }
      return float4(max(mix(narrow, wide, k), 0.0), c.a);
    }

    // ---- clarity and skin smoothing: a blur of the brightness that stops at edges (a guided filter), worked out on blocks of pixels

    static float tone(float3 c) { return log(max(luma(c), 0.0) + 0.01); }

    // Brightness on a logarithmic scale. p: how much of its neighbors is mixed in.
    fragment float4 look_tone(VOut in [[stage_in]], constant float *p [[buffer(1)]], texture2d<float> work [[texture(0)]]) {
      int2 xy = int2(in.position.xy), last = int2(work.get_width(), work.get_height()) - 1;
      float own = tone(work.read(uint2(xy)).rgb), side = p[0];
      if (side <= 0.0) return own;
      float s = 0.0, n = 0.0;
      for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
        float4 c = work.read(uint2(clamp(xy + int2(x, y), int2(0), last)));
        float w = (x == 0 ? 1.0 - 2.0 * side : side) * (y == 0 ? 1.0 - 2.0 * side : side) * c.a;
        s += w * tone(c.rgb);
        n += w;
      }
      return n > 1e-6 ? s / n : own;
    }

    // The average of a block: brightness, its square, and how much of it can be seen. p: pixels a side.
    fragment float4 look_blocks(VOut in [[stage_in]], constant float *p [[buffer(1)]], texture2d<float> tones [[texture(0)]], texture2d<float> work [[texture(1)]]) {
      int s = int(p[0]);
      int2 from = int2(in.position.xy) * s, to = min(from + s, int2(work.get_width(), work.get_height()));
      float4 sum = float4(0.0);
      for (int y = from.y; y < to.y; y++) for (int x = from.x; x < to.x; x++) {
        float v = tones.read(uint2(x, y)).r, a = work.read(uint2(x, y)).a;
        sum += float4(a * v, a * v * v, a, 0.0);
      }
      return sum / float((to.x - from.x) * (to.y - from.y));
    }

    // The same for color, premultiplied.
    fragment float4 look_colors(VOut in [[stage_in]], constant float *p [[buffer(1)]], texture2d<float> work [[texture(0)]]) {
      int s = int(p[0]);
      int2 from = int2(in.position.xy) * s, to = min(from + s, int2(work.get_width(), work.get_height()));
      float4 sum = float4(0.0);
      for (int y = from.y; y < to.y; y++) for (int x = from.x; x < to.x; x++) sum += premul(work.read(uint2(x, y)));
      return sum / float((to.x - from.x) * (to.y - from.y));
    }

    // Joins blocks to larger ones; those at the right and bottom may be cut off. p: pixels a side of a small one, how many a side to join, the picture's width and height.
    fragment float4 look_join(VOut in [[stage_in]], constant float *p [[buffer(1)]], texture2d<float> blocks [[texture(0)]]) {
      int s = int(p[0]), n = int(p[1]);
      float4 sum = float4(0.0);
      float count = 0.0;
      for (int y = 0; y < n; y++) for (int x = 0; x < n; x++) {
        int2 b = int2(in.position.xy) * n + int2(x, y), inside = min(int2(p[2], p[3]) - b * s, s);
        if (inside.x <= 0 || inside.y <= 0) continue;
        sum += blocks.read(uint2(b)) * float(inside.x * inside.y);
        count += float(inside.x * inside.y);
      }
      return sum / count;
    }

    // How much a block looks like skin, dark or light. p: how wide a range of hues counts.
    fragment Rounded look_skin(VOut in [[stage_in]], constant float *p [[buffer(1)]], texture2d<float> colors [[texture(0)]]) {
      float4 q = colors.read(uint2(in.position.xy));
      if (q.a <= 1e-6) return 0.0;
      float3 c = q.rgb / q.a;
      float3 m = pow(max(float3(dot(c, float3(0.4122214708, 0.5363325363, 0.0514459929)), dot(c, float3(0.2119034982, 0.6806995451, 0.1073969566)), dot(c, float3(0.0883024619, 0.2817188376, 0.6299787005))), 0.0), 1.0 / 3.0);
      float3 lab = float3(dot(m, float3(0.2104542553, 0.7936177850, -0.0040720468)), dot(m, float3(1.9779984951, -2.4285922050, 0.4505937099)), dot(m, float3(0.0259040371, 0.7827717662, -0.8086757660)));
      float hue = atan2(lab.z, lab.y) * 180.0 / PI, chroma = length(lab.yz), wide = max(0.2, p[0]);
      float off = abs(hue - 55.0);
      off = min(off, 360.0 - off);
      return (1.0 - smoothstep(22.0 * wide, 45.0 * wide, off)) * smoothstep(0.015, 0.04, chroma) * (1.0 - smoothstep(0.16, 0.24, chroma))
        * smoothstep(0.18, 0.3, lab.x) * (1.0 - smoothstep(0.92, 0.99, lab.x));
    }

    // One direction of a small blur on numbers too exact for the texture unit. p: direction x, y, how many; w: weights.
    fragment float4 look_exact(VOut in [[stage_in]], constant float *p [[buffer(1)]], constant float2 *w [[buffer(2)]], texture2d<float> t [[texture(0)]]) {
      int2 xy = int2(in.position.xy), last = int2(t.get_width(), t.get_height()) - 1, along = int2(p[0], p[1]);
      float4 s = t.read(uint2(xy)) * w[0].y;
      for (int i = 1; i < int(p[2]); i++) s += (t.read(uint2(clamp(xy + along * i, int2(0), last))) + t.read(uint2(clamp(xy - along * i, int2(0), last)))) * w[i].y;
      return s;
    }

    // For each block the straight line that gives its smooth brightness from the real one, times how much of it can be seen: slope, offset, extra.
    // p: contrast that counts as an edge, whether there is an extra picture (else the plain blur is passed on).
    fragment float4 look_lines(VOut in [[stage_in]], constant float *p [[buffer(1)]], texture2d<float> blocks [[texture(0)]], texture2d<float> extra [[texture(1)]]) {
      uint2 xy = uint2(in.position.xy);
      float4 q = blocks.read(xy);
      float seen = q.z > 1e-9 ? q.z : 0.0, m = seen > 0.0 ? q.x / seen : 0.0, v = seen > 0.0 ? max(0.0, q.y / seen - m * m) : 0.0;
      float a = v / (v + p[0]);
      return seen * float4(a, m - a * m, p[1] > 0.5 ? extra.read(xy).r : m, 1.0);
    }

    // The line for a pixel, between the blocks around it.
    static float3 lineAt(texture2d<float> lines, float2 xy, float s) {
      float2 f = xy / s - 0.5, i = floor(f), k = f - i;
      int2 last = int2(lines.get_width(), lines.get_height()) - 1;
      float3 c[4];
      for (int j = 0; j < 4; j++) {
        float4 q = lines.read(uint2(clamp(int2(i) + int2(j & 1, j >> 1), int2(0), last)));
        c[j] = q.w > 1e-9 ? q.xyz / q.w : float3(1.0, 0.0, 0.0);
      }
      return mix(mix(c[0], c[1], k.x), mix(c[2], c[3], k.x), k.y);
    }

    // p: pixels a side of a block, strength, glow of bright surroundings (for softening), how much only the middle tones get.
    fragment Rounded look_clarity(VOut in [[stage_in]], constant float *p [[buffer(1)]], texture2d<float> work [[texture(0)]], texture2d<float> tones [[texture(1)]], texture2d<float> lines [[texture(2)]]) {
      uint2 xy = uint2(in.position.xy);
      float4 c = work.read(xy);
      float3 q = lineAt(lines, in.position.xy, p[0]);
      float l = tones.read(xy).r, base = q.x * l + q.y, d = l - base;
      float change = p[1] * d / sqrt(1.0 + d * d / 0.16);
      if (p[2] > 0.0) {
        float g = max(0.0, q.z - base);
        change += p[2] * g / sqrt(1.0 + g * g / 0.16);
      } else change *= (1.0 - q.x) * (1.0 - q.x);   // none next to strong edges, where it would draw halos
      float shown = toGamma(max(exp(base) - 0.01, 0.0));
      float middle = smoothstep(0.0, 0.35, shown) * (1.0 - smoothstep(0.65, 1.05, shown));
      return float4(c.rgb * exp((1.0 + (middle - 1.0) * p[3]) * change), c.a);
    }

    // p: pixels a side of a block, strength.
    fragment Rounded look_smooth(VOut in [[stage_in]], constant float *p [[buffer(1)]], texture2d<float> work [[texture(0)]], texture2d<float> lines [[texture(1)]]) {
      float4 c = work.read(uint2(in.position.xy));
      float3 q = lineAt(lines, in.position.xy, p[0]);
      float k = p[1] * q.z, l = tone(c.rgb);
      return k > 1e-4 ? float4(c.rgb * exp(k * (q.x * l + q.y - l)), c.a) : c;
    }

    // ---- sharpening

    // Brightness as the eye sees it, times alpha, and alpha.
    fragment Rounded look_root(VOut in [[stage_in]], texture2d<float> work [[texture(0)]]) {
      float4 c = work.read(uint2(in.position.xy));
      return float4(sqrt(max(luma(c.rgb), 0.0)) * c.a, c.a, 0.0, 1.0);
    }

    // p: strength, what a small preview makes up for, noise that is left alone.
    fragment Rounded look_sharpen(VOut in [[stage_in]], constant float *p [[buffer(1)]], texture2d<float> work [[texture(0)]], texture2d<float> soft [[texture(1)]]) {
      uint2 xy = uint2(in.position.xy);
      float4 c = work.read(xy);
      float2 s = soft.read(xy).rg;
      float l = sqrt(max(luma(c.rgb), 0.0));
      if (l <= 0.0) return c;
      float d = (l - (s.g > 1e-6 ? s.r / s.g : l)) * p[1];
      if (p[2] > 0.0) d = d * d * d / (d * d + p[2] * p[2]);
      float g = 1.0 + p[0] * d / l;
      // Dark lines get darker more and more slowly, and never black.
      g = g < 0.6 ? 0.3 + 0.3 * exp((g - 0.6) / 0.3) : min(g, 4.0);
      return float4(c.rgb * g * g, c.a);
    }

    """
}
