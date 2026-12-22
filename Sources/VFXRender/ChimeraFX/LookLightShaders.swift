extension LookShaders {
    /// Light that spreads: halation, glow, diffusion, stars and streaks, and film grain.
    static let light = """
    // ---- blurs

    // One direction of a blur. w holds (distance, weight); each distance is read on both sides, between two pixels where that saves a read.
    // p: direction x, y, how many, and whether the picture is mirrored at its edges instead of stretched.
    fragment Rounded look_blur(VOut in [[stage_in]], constant float *p [[buffer(1)]], constant float2 *w [[buffer(2)]], texture2d<float> t [[texture(0)]]) {
      constexpr sampler mirror(filter::linear, address::mirrored_repeat);
      float2 px = 1.0 / float2(t.get_width(), t.get_height()), uv = in.position.xy * px, along = float2(p[0], p[1]) * px;
      float4 s = t.read(uint2(in.position.xy)) * w[0].y;
      if (p[3] > 0.5) for (int i = 1; i < int(p[2]); i++) s += (t.sample(mirror, uv + along * w[i].x) + t.sample(mirror, uv - along * w[i].x)) * w[i].y;
      else for (int i = 1; i < int(p[2]); i++) s += (t.sample(smpClamp, uv + along * w[i].x) + t.sample(smpClamp, uv - along * w[i].x)) * w[i].y;
      return s;
    }

    // Half the size: the average of four pixels.
    fragment Rounded look_quarter(VOut in [[stage_in]], texture2d<float> t [[texture(0)]]) {
      return t.sample(smpClamp, floor(in.position.xy) * 2.0 / float2(t.get_width(), t.get_height()) + 1.0 / float2(t.get_width(), t.get_height()));
    }

    // A smaller copy that keeps every light where it is: each pixel is shared between the cells around it, as reading the copy smoothly gives it back.
    // p: how many times smaller.
    fragment Rounded look_tent(VOut in [[stage_in]], constant float *p [[buffer(1)]], texture2d<float> t [[texture(0)]]) {
      float s = p[0];
      int2 size = int2(t.get_width(), t.get_height()), here = int2(in.position.xy);
      float2 last = ceil(float2(size) / s) - 1.0;
      int2 from = max(int2(floor((float2(here) - 0.5) * s)), 0), to = min(int2(ceil((float2(here) + 1.5) * s)), size);
      float4 sum = float4(0.0);
      float total = 0.0;
      for (int y = from.y; y < to.y; y++) {
        float wy = max(0.0, 1.0 - abs(clamp((float(y) + 0.5) / s - 0.5, 0.0, last.y) - float(here.y)));
        if (wy <= 0.0) continue;
        for (int x = from.x; x < to.x; x++) {
          float w = wy * max(0.0, 1.0 - abs(clamp((float(x) + 0.5) / s - 0.5, 0.0, last.x) - float(here.x)));
          sum += t.read(uint2(x, y)) * w;
          total += w;
        }
      }
      return sum / max(total, 1e-6);
    }

    // Adds a blurred copy to the coarser ones below it. p: its weight, whether there are any.
    fragment Rounded look_octave(VOut in [[stage_in]], constant float *p [[buffer(1)]], texture2d<float> t [[texture(0)]], texture2d<float> below [[texture(1)]]) {
      float4 c = t.read(uint2(in.position.xy)) * p[0];
      if (p[1] > 0.5) c += below.sample(smpClamp, in.position.xy * 0.5 / float2(below.get_width(), below.get_height()));
      return c;
    }

    // Another one of the same size. p: its weight.
    fragment Rounded look_sum(VOut in [[stage_in]], constant float *p [[buffer(1)]], texture2d<float> sum [[texture(0)]], texture2d<float> t [[texture(1)]]) {
      uint2 xy = uint2(in.position.xy);
      return sum.read(xy) + t.read(xy) * p[0];
    }

    // ---- halation

    // The light above a threshold. p: threshold, where it is full.
    fragment Rounded look_hot(VOut in [[stage_in]], constant float *p [[buffer(1)]], texture2d<float> work [[texture(0)]]) {
      float4 c = work.read(uint2(in.position.xy));
      float y = luma(c.rgb);
      return float4(smoothstep(p[0], p[1], y) * min(y, 4.0) * c.a);
    }

    // What spreads beyond the lights comes back as a colored rim. p: color times intensity.
    fragment Rounded look_halation(VOut in [[stage_in]], constant float *p [[buffer(1)]], texture2d<float> work [[texture(0)]], texture2d<float> hot [[texture(1)]],
                                  texture2d<float> near [[texture(2)]], texture2d<float> far [[texture(3)]]) {
      uint2 xy = uint2(in.position.xy);
      float4 c = work.read(xy);
      float2 uv = in.position.xy / float2(work.get_width(), work.get_height());
      float halo = max(0.0, 0.6 * near.sample(smpClamp, uv).r + 0.4 * far.sample(smpClamp, uv).r - hot.read(xy).r);
      c.rgb += halo * float3(p[0], p[1], p[2]);
      return c;
    }

    // ---- glow, diffusion, stars

    // Brightness for finding lights: strongly colored ones count too.
    static float shine(float3 c) { return max(luma(c), 0.6 * max3(c.r, c.g, c.b)); }
    // 0 for ordinary tones, 1 where the picture is (nearly) clipped and hides how bright a light really was.
    static float clipped(float b) { return smoothstep(0.96, 1.0, toGamma(min(b, 1.0))); }

    // The part of the light above a soft threshold. p: start, end, middle.
    static float above(float b, constant float *p) {
      if (b <= p[0]) return 0.0;
      return max(0.0, b < p[1] ? (b - p[0]) * (b - p[0]) / (2.0 * (p[1] - p[0])) : b - p[2]) / b;
    }
    // How much of a tone a diffusion filter scatters. p[3]: how much it prefers the highlights.
    static float scatters(float b, float prefer) { return b >= 1.0 || prefer <= 0.0 ? 1.0 : pow(toGamma(b), prefer); }

    // The light that will spread. p: start, end, middle (glow and stars), preference, extra from clipped lights (diffusion), what (0 glow, 1 diffusion, 2 stars, 3 streaks).
    fragment Rounded look_bright(VOut in [[stage_in]], constant float *p [[buffer(1)]], texture2d<float> work [[texture(0)]]) {
      int2 xy = int2(in.position.xy), last = int2(work.get_width(), work.get_height()) - 1;
      float4 c = work.read(uint2(xy));
      float b = shine(c.rgb), top = b;
      // The brightest neighbor: soft edges of a light count as part of it.
      for (int i = 0; i < 9; i++) if (i != 4) top = max(top, shine(work.read(uint2(clamp(xy + int2(i % 3, i / 3) - 1, int2(0), last))).rgb));
      int what = int(p[5]);
      float f;
      if (what == 1) {
        float own = b > 0.0 ? scatters(b, p[3]) * (1.0 + p[4] * clipped(b)) : 0.0;
        f = top > 0.0 ? mix(own, scatters(top, p[3]) * (1.0 + p[4] * clipped(top)), clipped(top)) : 0.0;
      } else if (what == 0) {
        float own = above(b, p);
        f = mix(own, above(top, p), clipped(top));
      } else f = above(top, p);
      return float4((what == 3 ? float3(b) : max(c.rgb, 0.0)) * (f * c.a), 1.0);
    }

    // Adds a halo. p: color times intensity, how many times smaller the halo's picture is.
    fragment Rounded look_halo(VOut in [[stage_in]], constant float *p [[buffer(1)]], texture2d<float> work [[texture(0)]], texture2d<float> halo [[texture(1)]]) {
      float4 c = work.read(uint2(in.position.xy));
      c.rgb += max(halo.sample(smpClamp, in.position.xy / (p[3] * float2(halo.get_width(), halo.get_height()))).rgb, 0.0) * float3(p[0], p[1], p[2]);
      return c;
    }

    // A mist filter: scattered light leaves the sharp picture and comes back as the halo. p: as look_halo, then the part that is lost, preference,
    // and the tone from which on brighter tones would turn darker, with the level they are held at instead.
    fragment Rounded look_diffusion(VOut in [[stage_in]], constant float *p [[buffer(1)]], texture2d<float> work [[texture(0)]], texture2d<float> halo [[texture(1)]]) {
      float4 c = work.read(uint2(in.position.xy));
      float b = shine(c.rgb), keep = 1.0, floor_ = 0.0;
      if (b > 0.0) {
        float left = b * (1.0 - p[4] * scatters(b, p[5]));
        if (b > p[6]) left = max(left, p[7]);
        keep = 1.0 - c.a * (1.0 - left / b);
        floor_ = clipped(b);
      }
      float3 h = max(halo.sample(smpClamp, in.position.xy / (p[3] * float2(halo.get_width(), halo.get_height()))).rgb, 0.0);
      return float4(max(max(c.rgb * keep + h * float3(p[0], p[1], p[2]), c.rgb * floor_), 0.0), c.a);
    }

    // Lets small lights through and holds large bright areas back, so a lamp makes a star and a white wall doesn't.
    fragment Rounded look_cores(VOut in [[stage_in]], texture2d<float> bright [[texture(0)]], texture2d<float> around [[texture(1)]]) {
      int2 xy = int2(in.position.xy), last = int2(bright.get_width(), bright.get_height()) - 1;
      float4 c = bright.read(uint2(xy));
      float own = luma(c.rgb), top = 0.0;
      for (int i = 0; i < 9; i++) top = max(top, luma(bright.read(uint2(clamp(xy + int2(i % 3, i / 3) - 1, int2(0), last))).rgb));
      if (own <= 0.0 || top <= 0.0) return c;
      float r = luma(around.sample(smpClamp, in.position.xy / float2(bright.get_width(), bright.get_height())).rgb) / top;
      c.rgb *= 1.0 - 0.95 * smoothstep(0.1, 0.4, r);
      return c;
    }

    // The lights turned, so that the arms run along rows. p: cosine, sine, size of the lights' picture.
    fragment Rounded look_turn(VOut in [[stage_in]], constant float *p [[buffer(1)]], texture2d<float> t [[texture(0)]]) {
      float2 size = float2(p[2], p[3]), here = in.position.xy - 0.5 * float2(p[4], p[5]);
      return t.sample(smpZero, (0.5 * size + float2(here.x * p[0] + here.y * p[1], here.y * p[0] - here.x * p[1])) / size);
    }

    // Arms fading out on both sides of each light, one row (or column) per thread. p: along columns, then decay and weight of the short and the long arm.
    kernel void look_arms(uint line [[thread_position_in_grid]], constant float *p [[buffer(1)]], texture2d<float> t [[texture(0)]],
                          texture2d<half, access::write> ahead [[texture(1)]], texture2d<half, access::write> back [[texture(2)]]) {
      bool down = p[0] > 0.5;
      int n = int(down ? t.get_height() : t.get_width());
      float3 a = float3(0.0), b = float3(0.0);
      for (int i = 0; i < n; i++) {
        uint2 xy = down ? uint2(line, i) : uint2(i, line);
        ahead.write(half4(float4(a + b, 1.0)), xy);
        float3 c = t.read(xy).rgb;
        a = p[1] * a + p[2] * c;
        b = p[3] * b + p[4] * c;
      }
      a = float3(0.0); b = float3(0.0);
      for (int i = n - 1; i >= 0; i--) {
        uint2 xy = down ? uint2(line, i) : uint2(i, line);
        back.write(half4(float4(a + b, 1.0)), xy);
        float3 c = t.read(xy).rgb;
        a = p[1] * a + p[2] * c;
        b = p[3] * b + p[4] * c;
      }
    }

    // Light and arms together. p: weight of the light itself.
    fragment Rounded look_gather(VOut in [[stage_in]], constant float *p [[buffer(1)]], texture2d<float> t [[texture(0)]], texture2d<float> ahead [[texture(1)]], texture2d<float> back [[texture(2)]]) {
      uint2 xy = uint2(in.position.xy);
      return t.read(xy) * p[0] + ahead.read(xy) + back.read(xy);
    }

    // Turned back, on top of the arms so far. p: as look_turn, whether there are any.
    fragment Rounded look_return(VOut in [[stage_in]], constant float *p [[buffer(1)]], texture2d<float> arms [[texture(0)]], texture2d<float> across [[texture(1)]], texture2d<float> before [[texture(2)]]) {
      float2 size = float2(p[2], p[3]), grid = float2(p[4], p[5]), d = in.position.xy - 0.5 * size;
      float2 uv = (0.5 * grid + float2(d.x * p[0] - d.y * p[1], d.x * p[1] + d.y * p[0])) / grid;
      float4 c = arms.sample(smpClamp, uv);
      if (p[6] > 0.5) c += across.sample(smpClamp, uv);
      c = max(c, 0.0);
      return p[7] > 0.5 ? c + before.read(uint2(in.position.xy)) : c;
    }

    // ---- grain

    static uint mixed(uint x) { x ^= x >> 16; x *= 0x7feb352du; x ^= x >> 15; x *= 0x846ca68bu; x ^= x >> 16; return x; }

    // Random numbers, near enough to a bell curve, on the points of a lattice that starts one point outside the picture. s: a seed for each layer.
    fragment Rounded look_nodes(VOut in [[stage_in]], constant uint *s [[buffer(1)]]) {
      int2 q = int2(in.position.xy) - 1;
      float4 n;
      for (int i = 0; i < 3; i++) {
        uint h = mixed(mixed((uint(q.y) * 0x85ebca77u) ^ s[i]) + uint(q.x) * 0x9e3779b1u);
        n[i] = float(int((h & 255u) + ((h >> 8) & 255u) + ((h >> 16) & 255u) + (h >> 24)) - 510) / 147.80063;
      }
      n.a = 0.0;
      return n;
    }

    static float splineBelow(float z) {
      float a = abs(z), v;
      if (a >= 2.0) v = 1.0;
      else if (a >= 1.0) { float t = 2.0 - a; v = 1.0 - t * t * t * t / 24.0; }
      else v = 0.5 + (4.0 * a - 2.0 * a * a * a + 0.75 * a * a * a * a) / 6.0;
      return z < 0.0 ? 1.0 - v : v;
    }

    // Grain of one size at a pixel. p: lattice points per pixel, then for grain finer than a pixel how neighbors mix and how strong it is, then the lattice's own strength.
    static float3 grainAt(texture2d<float> nodes, float2 q, constant float *p) {
      float3 s = float3(0.0);
      if (p[0] > 1.0) {
        int2 i = int2(q) + 1;
        for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) s += nodes.read(uint2(i + int2(x, y))).rgb * ((x == 0 ? 1.0 : p[1]) * (y == 0 ? 1.0 : p[1]));
        return s * p[2];
      }
      // Smooth grains, averaged over the pixel's area.
      float2 a = q * p[0], i0 = floor(a) - 1.0;
      float2 w[5];
      for (int t = 0; t < 5; t++) {
        float2 z = a - i0 - float(t);
        w[t] = float2(splineBelow(z.x + p[0]) - splineBelow(z.x), splineBelow(z.y + p[0]) - splineBelow(z.y)) / p[0];
      }
      uint2 i = uint2(i0 + 1.0);
      for (int y = 0; y < 5; y++) for (int x = 0; x < 5; x++) s += nodes.read(i + uint2(x, y)).rgb * (w[x].x * w[y].y);
      return s / p[3];
    }

    // p: strength, color, which tones (0 film, 1 all, 2 shadows, 3 highlights), then the sizes of clumps and single grains.
    fragment Rounded look_grain(VOut in [[stage_in]], constant At &at [[buffer(0)]], constant float *p [[buffer(1)]], texture2d<float> work [[texture(0)]],
                               texture2d<float> clumps [[texture(1)]], texture2d<float> grains [[texture(2)]]) {
      float4 c = work.read(uint2(in.position.xy));
      float2 q = floor(cell(in.position, at));
      if (any(q < 0.0) || any(q >= at.size)) return c;
      float3 a = grainAt(clumps, q, p + 4);
      float one = grainAt(grains, q, p + 8).r * 0.6;
      float3 n = float3(0.8 * a.r + one);
      if (p[1] > 0.0) n = 0.8 * (a.r + a.g + a.b) / sqrt(3.0) + one + p[1] * sqrt(1.5) * 0.8 * (a - (a.r + a.g + a.b) / 3.0);
      float3 d = toGamma(c.rgb);
      float y = min(luma(d), 1.0), k = p[0];
      switch (int(p[2])) {
        case 1: k *= smoothstep(0.0, 0.05, y) * (1.0 - 0.3 * smoothstep(0.95, 1.0, y)); break;
        case 2: k *= smoothstep(0.0, 0.07, y) * (1.0 - 0.85 * smoothstep(0.15, 0.75, y)); break;
        case 3: k *= (0.15 + 0.85 * smoothstep(0.3, 0.85, y)) * (1.0 - 0.35 * smoothstep(0.96, 1.0, y)) * smoothstep(0.0, 0.05, y); break;
        default: k *= smoothstep(0.0, 0.15, y) * (1.0 - 0.65 * smoothstep(0.35, 0.95, y));
      }
      if (k <= 0.0) return c;
      // Less of it in a channel that is nearly black, so black stays black.
      float3 t = min(d / (2.0 * k), 4.0), t4 = t * t * t * t;
      c.rgb = toLinear(d + k * select(float3(1.0), t / pow(1.0 + t4 * t4, 0.125), t < 2.5) * n);
      return c;
    }

    """
}
