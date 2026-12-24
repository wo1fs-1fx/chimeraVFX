import EditCore

/// Shader text shared by the blurs and the light effects: light added up as a lens does it, and long smears without dots.
enum LightKit {
    /// Pictures as light (linear, multiplied by alpha) and back.
    static let light = """
    // How bright a color looks to a lens: between its luminance and its strongest channel, so neon counts as bright too.
    static float glare(float3 c) { return 0.5 * (luma(c) + max3(c.r, c.g, c.b)); }
    // The same for a spot of about 4 reference pixels, which is one pixel in a small picture: a lamp has to count alike however large it is drawn.
    static float glareAt(FX fx, float2 uv) {
      float2 d = clamp((fx.px - 0.25) / 0.75, 0.0, fx.px) * fx.texel(); if (d.x <= 0.0) return glare(plain(fx.src(uv)));
      float y = 0.0, a = 0.0; for (int i = 0; i < 4; i++) { float4 s = fx.src(uv + (float2(i & 1, i >> 1) * 2.0 - 1.0) * d); y += glare(plain(s)) * s.a; a += s.a; }
      return y / max(a, 0.01);
    }
    // Video clips highlights. `gain` gives the brightest parts back the strength they had in front of the lens.
    static float4 asLight(float4 c, float gain) {
      float3 v = plain(c); float k = smoothstep(0.78, 1.0, glare(v));
      return float4(toLinear(v) * (1.0 + gain * k * k) * c.a, c.a);
    }
    // Light back to a picture. What is brighter than white keeps its color and turns pale instead of clipping.
    static float4 asPicture(float4 c) {
      float3 v = plain(c); float m = max3(v.r, v.g, v.b);
      if (m > 1.0) v = mix(v / m, float3(1.0), 0.7 * (1.0 - 1.0 / m));
      return premul(toGamma(v), c.a);
    }
    // Light on top of a picture: bright parts roll off, and where the picture is clear the light itself becomes the picture.
    static float4 addLight(float4 c, float3 light) {
      float3 b = toLinear(plain(c)), k = 1.0 - exp(-max(light, 0.0)), g = toGamma(k);
      return float4(mix(g, toGamma(b + max(1.0 - b, 0.0) * k), c.a), c.a + (1.0 - c.a) * max3(g.r, g.g, g.b));
    }
    // More or less light (linear). Above 1, bright parts roll off instead of clipping.
    static float3 expose(float3 v, float3 k) { return select(v * k, 1.0 - pow(max(1.0 - v, 0.0), max(k, 1.0)), k > 1.0); }
    // Light that falls on the picture alone: what is clear stays clear.
    static float4 lightOn(float4 c, float3 light) { float3 b = toLinear(plain(c)); return premul(toGamma(b + max(1.0 - b, 0.0) * (1.0 - exp(-max(light, 0.0)))), c.a); }
    // The clear room around a title or a smaller clip ends somewhere: what shines or smears out there has to be gone by then, or its end shows as a box.
    // Squared, because the eye sees even a hundredth of the light.
    static float room(FX fx) { if (!fx.margin) return 1.0; float2 t = fx.map(fx.uv), e = smoothstep(0.0, 1.0, min(t, 1.0 - t) / fx.padO); return e.x * e.x * e.y * e.y; }
    // How solid the picture is at a point, also in the room around it. Someone cut off by the side of the picture goes on there, so no light
    // runs along the cut. A side that is covered from end to end is a real edge.
    static float shape(FX fx, float2 uv) {
      float2 c = clamp(uv, 0.5 / fx.size, 1.0 - 0.5 / fx.size); if (!fx.margin || all(c == uv)) return fx.src(uv).a;
      float full = 0.0; for (int i = 0; i < 12; i++) { float t = (float(i) + 0.5) / 12.0; full += fx.src(c.x != uv.x ? float2(c.x, t) : float2(t, c.y)).a; }
      return full > 11.0 ? 0.0 : fx.src(c).a;
    }
    // The step before, continued past the edges: clear around titles, mirrored on pictures that fill the frame.
    static float4 around(FX fx, float2 uv) { return fx.margin ? fx.prev(uv) : fx.prev(uv, 2); }

    """

    /// Passes of a smear. The effect adds `way(fx, p, t)`: where the smear leads, for t from -1 to 1, and `effect`, which ends with `smeared(fx, p)`.
    static let smearPasses: [Pass] = [.run("lit"), .run("steps"), .run("effect")]

    /// `steps` takes 40 long steps along the way; `smeared` then fills the gaps between them. Together they are as smooth as hundreds of samples.
    static let smear = light + """
    constant int LONG = 40;
    float2 way(FX fx, P p, float t);
    float4 lit(FX fx, P p) { return asLight(fx.src(), p.highlights * 8.0); }
    // Both ways, one way or the other; `fade` lets it run out.
    float4 steps(FX fx, P p) {
      float4 c = 0.0; float n = 0.0;
      for (int i = 0; i < LONG; i++) {
        float x = (float(i) + 0.5) / float(LONG), far = p.direction == 0 ? abs(2.0 * x - 1.0) : x;
        float w = mix(1.0, (1.0 - far) * (1.0 - far), p.fade);
        c += around(fx, way(fx, p, p.direction == 0 ? x - 0.5 : (p.direction == 1 ? -x : x))) * w; n += w;
      }
      return c / n;
    }
    static float4 smeared(FX fx, P p) {
      float4 c = 0.0;
      for (int i = -8; i <= 8; i++) { float x = float(i) / 9.0; c += around(fx, way(fx, p, x / float(LONG))) * (1.0 - abs(x)); }
      return asPicture(c / 9.0);
    }

    """
}
