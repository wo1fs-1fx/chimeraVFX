extension LookShaders {
    /// Tools that depend on where a pixel is: vignette, light, graduated filters, bars, and the lens's geometry.
    static let place = """
    // A round mask: 0 up to `radius` from the spot, 1 beyond the soft edge, where a corner of the frame is at 1.
    // `round` 1 is a circle, 0 an ellipse in the shape of the frame.
    static float ring(float2 uv, float2 spot, float radius, float soft, float round, constant At &at) {
      float2 d = uv - spot;
      float r = length(mix(d * sqrt(2.0), d * at.size / at.unit, round));
      float s = max(soft, 1e-4);
      return smoothstep(radius - 0.5 * s, radius + 0.5 * s, r);
    }

    // Vignette and spot exposure. p: spot x, y, radius, softness, roundness, stops, inside instead, color.
    fragment Rounded look_ring(VOut in [[stage_in]], constant At &at [[buffer(0)]], constant float *p [[buffer(1)]], texture2d<float> work [[texture(0)]]) {
      float4 c = work.read(uint2(in.position.xy));
      float m = ring(across(in.position, at), float2(p[0], p[1]), p[2], p[3], p[4], at);
      float k = exp2(p[5] * (p[6] > 0.5 ? 1.0 - m : m));
      // Darkening fades toward the color; brightening adds a glow of it.
      return float4(c.rgb * k + float3(p[7], p[8], p[9]) * (k < 1.0 ? 1.0 - k : (k - 1.0) * 0.18), c.a);
    }

    // Graduated filter. p: direction x, y, start, end, mode (0 color, 1 neutral density, 2 screen), amount or stops, color.
    fragment Rounded look_gradient(VOut in [[stage_in]], constant At &at [[buffer(0)]], constant float *p [[buffer(1)]], texture2d<float> work [[texture(0)]]) {
      float4 c = work.read(uint2(in.position.xy));
      float t = dot((across(in.position, at) - 0.5) * at.size / at.unit, float2(p[0], p[1]));
      float m = smoothstep(p[2], p[3], t);
      float3 color = float3(p[6], p[7], p[8]);
      if (p[4] < 0.5) c.rgb *= 1.0 + (color - 1.0) * (p[5] * m);
      else if (p[4] < 1.5) c.rgb *= exp2(p[5] * m);
      else {
        float3 d = toGamma(min(c.rgb, 1.0));
        c.rgb = max(c.rgb, toLinear(d + m * p[5] * color * (1.0 - d)));
      }
      return c;
    }

    // p: where the light comes in x, y, radius, intensity, inner color, outer color.
    fragment Rounded look_leak(VOut in [[stage_in]], constant At &at [[buffer(0)]], constant float *p [[buffer(1)]], texture2d<float> work [[texture(0)]]) {
      float4 c = work.read(uint2(in.position.xy));
      float2 d = (cell(in.position, at) - float2(p[0], p[1])) / p[2];
      float far = dot(d, d);
      if (far > 9.0) return c;
      float3 light = exp(-2.2 * far) * p[3] * mix(float3(p[4], p[5], p[6]), float3(p[7], p[8], p[9]), smoothstep(0.0, 1.2, sqrt(far)));
      c.rgb += light * (1.0 - min(c.rgb, 1.0));
      return c;
    }

    static float overlap(float a0, float a1, float b0, float b1) { return max(0.0, min(a1, b1) - max(a0, b0)); }

    // Cinema bars. p: where they end and start again, along y (0) or x (1), opacity, color (display values).
    fragment Rounded look_bars(VOut in [[stage_in]], constant At &at [[buffer(0)]], constant float *p [[buffer(1)]], texture2d<float> work [[texture(0)]]) {
      float4 c = work.read(uint2(in.position.xy));
      float2 q = floor(cell(in.position, at)), size = at.size;
      if (any(q < 0.0) || any(q >= size)) return c;
      float x = p[2] > 0.5 ? q.x : q.y, end = p[2] > 0.5 ? size.x : size.y;
      float cover = saturate(overlap(x, x + 1.0, -1.0, p[0]) + overlap(x, x + 1.0, p[1], end + 1.0));
      if (cover <= 0.0) return c;
      float op = p[3], ab = op + c.a * (1.0 - op), wb = ab > 0.0 ? op / ab : 1.0;
      float3 bar = toLinear(mix(toGamma(c.rgb), float3(p[4], p[5], p[6]), wb));
      float inside = cover * ab, outside = (1.0 - cover) * c.a, a = inside + outside;
      return float4((inside * bar + outside * c.rgb) / max(a, 1e-6), a);
    }

    // A pixel between pixels, each weighted with its alpha. xy is in pixels of the texture.
    static float4 between(texture2d<float> t, float2 xy) {
      float2 f = xy - 0.5, i = floor(f), k = f - i;
      int2 last = int2(t.get_width(), t.get_height()) - 1;
      uint2 a = uint2(clamp(int2(i), int2(0), last)), b = uint2(clamp(int2(i) + 1, int2(0), last));
      float4 c00 = t.read(a), c10 = t.read(uint2(b.x, a.y)), c01 = t.read(uint2(a.x, b.y)), c11 = t.read(b);
      float4 w = float4((1.0 - k.x) * (1.0 - k.y), k.x * (1.0 - k.y), (1.0 - k.x) * k.y, k.x * k.y);
      float4 wa = w * float4(c00.a, c10.a, c01.a, c11.a);
      float a2 = wa.x + wa.y + wa.z + wa.w;
      if (a2 <= 1e-6) return float4(c00.rgb * w.x + c10.rgb * w.y + c01.rgb * w.z + c11.rgb * w.w, 0.0);
      return float4((c00.rgb * wa.x + c10.rgb * wa.y + c01.rgb * wa.z + c11.rgb * wa.w) / a2, a2);
    }

    // Each color of the picture at its own size. p: centre x, y (pixels), amount, falloff, shift of red, green, blue.
    fragment Rounded look_fringe(VOut in [[stage_in]], constant At &at [[buffer(0)]], constant float *p [[buffer(1)]], texture2d<float> work [[texture(0)]]) {
      float4 c = work.read(uint2(in.position.xy));
      float2 centre = float2(p[0], p[1]), d = cell(in.position, at) - centre;
      float r = length(d) / at.unit;
      if (r <= 1e-9) return c;
      float k = p[2] * pow(r, p[3]) / r;
      for (int i = 0; i < 3; i++) {
        float shift = p[4 + i];
        if (shift == 0.0) continue;
        float4 s = between(work, at.origin + centre + d * (1.0 - shift * k));
        if (s.a > 1e-6) c[i] = max(s[i], 0.0);
      }
      return c;
    }

    // Half the size, colors times alpha.
    fragment Rounded look_half(VOut in [[stage_in]], texture2d<float> work [[texture(0)]]) {
      uint2 a = uint2(in.position.xy) * 2, last = uint2(work.get_width(), work.get_height()) - 1, b = min(a + 1, last);
      a = min(a, last);
      float4 s = float4(0.0);
      for (int i = 0; i < 4; i++) { float4 c = work.read(uint2(i & 1 ? b.x : a.x, i & 2 ? b.y : a.y)); s += float4(c.rgb * c.a, c.a); }
      return s * 0.25;
    }

    // Barrel and pincushion. p: k, inwards, scale, blends in the half size, fades outside.
    fragment Rounded look_bend(VOut in [[stage_in]], constant At &at [[buffer(0)]], constant float *p [[buffer(1)]], texture2d<float> work [[texture(0)]], texture2d<float> half_ [[texture(1)]]) {
      float2 centre = 0.5 * at.size, d = cell(in.position, at) - centre;
      float r = length(d) / at.unit, k = p[0], bend, along;
      if (p[1] < 0.5) { bend = 1.0 + k * r * r; along = 1.0 + 3.0 * k * r * r; }
      else {
        // The exact inverse of the barrel, so one undoes the other.
        float g = r / (1.0 + k * r * r);
        for (int i = 0; i < 6; i++) g -= (g + k * g * g * g - r) / (1.0 + 3.0 * k * g * g);
        bend = r > 1e-6 ? g / r : 1.0;
        along = 1.0 / (1.0 + 3.0 * k * g * g);
      }
      float l = bend * p[2];
      float2 s = centre + d * l;
      float4 c = between(work, at.origin + clamp(s, 0.0, at.size));
      if (p[3] > 0.5) {
        // Where the picture gets smaller, half-size pixels keep fine detail from flickering.
        float m = saturate(log2(max(p[2] * max(bend, along), 1e-6)));
        float4 h = half_.sample(smpClamp, (at.origin + s) * 0.5 / float2(half_.get_width(), half_.get_height()));
        if (m > 0.0) c = float4(mix(c.rgb, h.a > 1e-6 ? h.rgb / h.a : c.rgb, m), mix(c.a, h.a, m));
      }
      if (p[4] > 0.5) {
        float2 room = min(s, at.size - s) / max(l, 1.0) + 0.5;
        float cover = any(room <= 0.0) ? 0.0 : min(room.x, 1.0) * min(room.y, 1.0);
        c = cover > 0.0 ? float4(c.rgb, c.a * cover) : float4(0.0);
      }
      return float4(max(c.rgb, 0.0), saturate(c.a));
    }

    """
}
