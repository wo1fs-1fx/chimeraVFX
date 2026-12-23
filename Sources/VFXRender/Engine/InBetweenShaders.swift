/// The shaders of `Ways`. Ways are measured in pixels of the small pictures they are found in, and always lead from the picture before to the
/// one after once they have arrived at a moment.
enum InBetweenShaders {
    static let source = """
    #include <metal_stdlib>
    using namespace metal;
    constexpr sampler lin(filter::linear, mip_filter::nearest, address::clamp_to_edge);
    constexpr sampler single(filter::nearest, address::clamp_to_edge);

    // size: of the small pictures. part: how far a moment is on the way; below 0 for ways that lead back.
    struct U { float2 size; float level, round, part, jump, step; };

    constant int N = 13;
    constant float2 SPOT[N] = {{0, 0}, {-1, -1}, {1, -1}, {-1, 1}, {1, 1}, {0, -2}, {2, 0}, {0, 2}, {-2, 0}, {-2, -2}, {2, -2}, {-2, 2}, {2, 2}};
    constant half NEAR[N] = {1.0h, 0.819h, 0.819h, 0.819h, 0.819h, 0.67h, 0.67h, 0.67h, 0.67h, 0.449h, 0.449h, 0.449h, 0.449h};
    constant float2 AROUND[9] = {{0, 0}, {-1, -1}, {0, -1}, {1, -1}, {1, 0}, {1, 1}, {0, 1}, {-1, 1}, {-1, 0}};

    static float2 sized(uint w, uint h) { return float2(w, h); }
    static bool within(float2 q) { return all(q > 0.0) && all(q < 1.0); }
    static float differ(float3 a, float3 b) { return dot(abs(a - b), float3(0.35, 0.5, 0.15)); }

    // MARK: Small pictures

    static float4 four(texture2d<float> a, float2 uv, float2 o) {
      return 0.25 * (a.sample(lin, uv - o) + a.sample(lin, uv + o) + a.sample(lin, uv + float2(o.x, -o.y)) + a.sample(lin, uv + float2(-o.x, o.y)));
    }
    kernel void reduce(texture2d<float> a [[texture(0)]], texture2d<float, access::write> out [[texture(1)]], uint2 at [[thread_position_in_grid]]) {
      float2 s = sized(out.get_width(), out.get_height());
      out.write(four(a, (float2(at) + 0.5) / s, 0.25 / s), at);
    }
    // Half as large, a little softer than it has to be: fine rows would come through as coarse ones that go another way.
    kernel void halve(texture2d<float> a [[texture(0)]], texture2d<float, access::write> out [[texture(1)]], uint2 at [[thread_position_in_grid]]) {
      out.write(four(a, (float2(at) + 0.5) / sized(out.get_width(), out.get_height()), 0.85 / sized(a.get_width(), a.get_height())), at);
    }

    // MARK: Finding ways

    // What is around a spot in one picture, to be looked for in the other. What looks like the spot itself counts most: it goes the same way.
    struct Look {
      texture2d<half> b; float2 uv, unit, step; float lod; half all; half3 a[N]; half w[N];
      Look(texture2d<half> a_, texture2d<half> b_, float2 uv_, constant U& u): b(b_), uv(uv_), unit(1.0 / u.size), lod(u.level), all(0.0h) {
        step = 1.0 / sized(a_.get_width(uint(lod)), a_.get_height(uint(lod)));
        for (int j = 0; j < N; j++) {
          float2 q = uv + SPOT[j] * step; a[j] = a_.sample(lin, q, level(lod)).rgb;
          half3 d = abs(a[j] - a[0]); w[j] = NEAR[j] * exp(-6.0h * max3(d.x, d.y, d.z)) * half(within(q)); all += w[j];
        }
      }
      // How different it looks at the end of a way. A change of light counts less than one of the drawing.
      half miss(float2 v) const {
        half3 d[N], m = 0.0h; half k[N], s = 0.0h; float2 c = uv + v * unit;
        for (int j = 0; j < N; j++) { float2 q = c + SPOT[j] * step; k[j] = w[j] * half(within(q)); d[j] = a[j] - b.sample(lin, q, level(lod)).rgb; m += k[j] * d[j]; s += k[j]; }
        if (s < 0.3h * all) return 0.05h;
        m *= 0.7h / s; half e = 0.0h; for (int j = 0; j < N; j++) e += k[j] * dot(abs(d[j] - m), half3(0.35h, 0.5h, 0.15h));
        return e / s + 0.3h * dot(abs(m), half3(0.35h, 0.5h, 0.15h));
      }
    };

    // The coarsest pictures: every way within reach. (xy: the way, z: how different its end looks.)
    kernel void seek(texture2d<half> a [[texture(0)]], texture2d<half> b [[texture(1)]], texture2d<float, access::write> out [[texture(2)]], constant U& u [[buffer(0)]], uint2 at [[thread_position_in_grid]]) {
      float2 s = sized(out.get_width(), out.get_height()), grain = u.size / s; Look l(a, b, (float2(at) + 0.5) / s, u);
      float2 best = 0.0; float low = l.miss(0.0) - 0.002;
      for (int y = -7; y <= 7; y++) for (int x = -7; x <= 7; x++) {
        float2 v = float2(x, y) * grain; float m = l.miss(v) + 0.0006 * length(float2(x, y));
        if (m < low) { low = m; best = v; }
      }
      out.write(float4(best, low, 0.0), at);
    }

    // How the camera moves: x and y of a way each from 1, x and y. Most spots go along with it; what doesn't counts less with every round.
    kernel void camera(texture2d<float> way [[texture(0)]], device float4* out [[buffer(1)]], uint2 at [[thread_position_in_grid]]) {
      float3 px = 0.0, py = 0.0; float wide = 1e6;
      for (int n = 0; n < 9; n++) {
        float3x3 m = float3x3(0.0); float3 bx = 0.0, by = 0.0;
        for (int y = 0; y < 13; y++) for (int x = 0; x < 22; x++) {
          float2 q = (float2(x, y) + 0.5) / float2(22.0, 13.0); float3 v = way.sample(single, q).xyz, c = float3(1.0, q * 2.0 - 1.0);
          float2 r = v.xy - float2(dot(px, c), dot(py, c)); float w = exp(-60.0 * v.z) / (1.0 + length_squared(r) / (wide * wide));
          m += float3x3(c * c.x, c * c.y, c * c.z) * w; bx += w * c * v.x; by += w * c * v.y;
        }
        // (A little weight on standing still: then it can always be solved.)
        m[0][0] += 1e-3; m[1][1] += 0.05; m[2][2] += 0.05;
        float3 a = cross(m[1], m[2]), b = cross(m[2], m[0]), c = cross(m[0], m[1]); float d = dot(m[0], a); if (abs(d) < 1e-9) break;
        px = float3(dot(a, bx), dot(b, bx), dot(c, bx)) / d; py = float3(dot(a, by), dot(b, by), dot(c, by)) / d;
        wide = n == 0 ? 40.0 : max(3.0, wide * 0.6);
      }
      out[0] = float4(px, 0.0); out[1] = float4(py, 0.0);
    }

    // A finer picture: the ways found around here so far, from near and from far, and what lies close to the best of them.
    kernel void follow(texture2d<half> a [[texture(0)]], texture2d<half> b [[texture(1)]], texture2d<float, access::write> out [[texture(2)]], texture2d<float> was [[texture(3)]],
                       device const float4* camera [[buffer(1)]], constant U& u [[buffer(0)]], uint2 at [[thread_position_in_grid]]) {
      float2 s = sized(out.get_width(), out.get_height()), uv = (float2(at) + 0.5) / s, grain = u.size / s, cell = 1.0 / sized(was.get_width(), was.get_height());
      Look l(a, b, uv, u); float2 n[9]; for (int j = 0; j < 9; j++) n[j] = was.sample(single, uv + AROUND[j] * cell).xy;
      bool isFine = u.level < 2.5, isFirst = u.round < 0.5;
      float3 c3 = float3(1.0, uv * 2.0 - 1.0); float2 along = isFine ? float2(dot(camera[0].xyz, c3), dot(camera[1].xyz, c3)) : 0.0;
      float2 best = n[0]; float low = 1e9, scale = 1.0 / grain.x, usual = isFine ? 0.002 : 0.0;
      float4 nx0(n[1].x, n[2].x, n[3].x, n[4].x), ny0(n[1].y, n[2].y, n[3].y, n[4].y), nx1(n[5].x, n[6].x, n[7].x, n[8].x), ny1(n[5].y, n[6].y, n[7].y, n[8].y);
      // A way that goes along with those around it, and with the camera, may look a little more different.
      #define TRY(way) { float2 v = way; \\
        half4 o0 = max(abs(half4(v.x - nx0)), abs(half4(v.y - ny0))) * half(scale), o1 = max(abs(half4(v.x - nx1)), abs(half4(v.y - ny1))) * half(scale); \\
        float m = l.miss(v) + 0.0005 * dot(min(o0, 3.0h) + min(o1, 3.0h), half4(1.0h)) + usual * min(length(v - along) * scale, 3.0); if (m < low) { low = m; best = v; } }
      #define OTHER(way) { float2 w = way; if (length(w - best) * scale > 0.2) TRY(w) }
      TRY(n[0]); for (int i = 1; i < 9; i++) OTHER(n[i]);
      if (u.jump > 1.0) for (int i = 1; i < 9; i++) OTHER(was.sample(single, uv + AROUND[i] * u.jump * cell).xy);
      if (isFirst) { OTHER(float2(0.0)); if (isFine) OTHER(along); }
      // Nothing fits so far: all around. That has to be clearly better, though: what repeats itself looks alike a row further, too.
      if (!isFine && isFirst) {
        for (int k = 0; k < 2; k++) { float2 c = best; for (int i = 1; i < 9; i++) TRY(c + AROUND[i] * (k == 0 ? 0.7 : 0.35) * grain) }
        if (low > 0.012) {
          float2 c = best; float before = low; low = low * 0.6 - 0.001;
          for (int y = -6; y <= 6; y++) for (int x = -6; x <= 6; x++) TRY(float2(x, y) * grain)
          if (all(best == c)) low = before;
        }
      }
      if (u.level > 1.5 && isFine && isFirst && low > 0.02) {
        float2 c = best; float before = low; low = low * 0.6 - 0.001;
        for (int i = 0; i < 8; i++) for (int k = 0; k < 14; k++) {
          float an = (float(k) + 0.5 * float(i & 1)) * 0.44879895, r = (2.0 + 1.3 * float(i) + 0.12 * float(i * i)) * grain.x;
          TRY(r * float2(cos(an), sin(an)))
        }
        if (all(best == c)) low = before;
      }
      float2 c = best; for (int i = 1; i < 9; i++) TRY(c + AROUND[i] * u.step * grain);
      out.write(float4(best, low, 0.0), at);
    }

    // w: 1 for what is seen in both pictures, where the way there and the way back agree. One that nobody around goes is a mistake.
    kernel void agree(texture2d<float> there [[texture(0)]], texture2d<float> back [[texture(1)]], texture2d<float, access::write> out [[texture(2)]], constant U& u [[buffer(0)]], uint2 at [[thread_position_in_grid]]) {
      float2 s = sized(out.get_width(), out.get_height()), uv = (float2(at) + 0.5) / s; float4 v = there.read(at); float2 q = uv + v.xy / u.size;
      float off = 1e9, with = 0.0, slack = 1.0 + 0.05 * length(v.xy);
      for (int j = 0; j < 9; j++) off = min(off, length(v.xy + back.sample(single, q + 1.4 * AROUND[j] / u.size).xy));
      for (int r = 1; r <= 2; r++) for (int j = 1; j < 9; j++) with += smoothstep(2.0 * slack, slack, length(there.sample(single, uv + 3.0 * float(r) * AROUND[j] / u.size).xy - v.xy));
      out.write(float4(v.xyz, float(within(q)) * smoothstep(3.0 * slack, slack, off) * smoothstep(4.0, 7.0, with)), at);
    }

    // What is seen in one picture only goes the way of what is beside it and looks like it. (w: below 0.5, the more the better it fits there.)
    kernel void fill(texture2d<float> was [[texture(0)]], texture2d<float> a [[texture(1)]], texture2d<float, access::write> out [[texture(2)]], constant U& u [[buffer(0)]], uint2 at [[thread_position_in_grid]]) {
      float2 s = sized(out.get_width(), out.get_height()), uv = (float2(at) + 0.5) / s; float4 v = was.read(at);
      if (v.w < 0.5) {
        float3 c = a.sample(lin, uv, level(1)).rgb; float2 best = v.xy; float most = 0.0, fits = 0.0;
        for (int r = 1; r <= 7; r++) for (int k = 0; k < 8; k++) {
          float an = (float(k) + 0.5 * float(r & 1)) * 0.7853981634; float2 q = uv + (float(r) * 3.0 + 0.7 * float(r * r)) * float2(cos(an), sin(an)) / u.size; if (!within(q)) continue;
          float4 n = was.sample(single, q); if (n.w < 0.5) continue;
          float3 d = abs(a.sample(lin, q, level(1)).rgb - c); float like = exp(-12.0 * max3(d.x, d.y, d.z)), w = like * exp(-0.12 * float(r));
          if (w > most) { most = w; best = n.xy; fits = like; }
        }
        v.xy = best; v.w = 0.45 * fits;
      }
      out.write(v, at);
    }

    // Do they belong together? x: 1 for a cut. There hardly anything is found again, or the light has changed all over.
    kernel void judge(texture2d<float> there [[texture(0)]], texture2d<float> back [[texture(1)]], texture2d<float> a [[texture(2)]], texture2d<float> b [[texture(3)]], device float4* out [[buffer(1)]], uint2 at [[thread_position_in_grid]]) {
      float found = 0.0; float3 light = 0.0; const int w = 48, h = 27;
      for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
        float2 q = (float2(x, y) + 0.5) / float2(w, h);
        found += step(0.5, there.sample(single, q).w) + step(0.5, back.sample(single, q).w); light += a.sample(lin, q, level(4)).rgb - b.sample(lin, q, level(4)).rgb;
      }
      light = abs(light) / float(w * h);
      out[0] = float4(found / float(2 * w * h) - 2.0 * max3(light.x, light.y, light.z) < 0.65 ? 1.0 : 0.0, 0.0, 0.0, 0.0);
    }

    // MARK: A moment on the way

    kernel void wipe(device uint* to [[buffer(1)]], uint at [[thread_position_in_grid]]) { to[at] = 0xFFFFFFFF; }

    // Every spot of a picture goes to where it is at the moment. Where several arrive, the one that is seen in both pictures wins, then the better match.
    kernel void send(texture2d<float> way [[texture(0)]], device atomic_uint* to [[buffer(1)]], constant U& u [[buffer(0)]], uint2 at [[thread_position_in_grid]]) {
      int2 s = int2(way.get_width(), way.get_height()); float4 v = way.read(at); float2 q = float2(at) + 0.5 + abs(u.part) * v.xy / u.size * float2(s); int2 c = int2(floor(q - 0.5));
      uint own = at.y * uint(s.x) + at.x, one = v.w > 0.5 ? 0 : 1, worse = uint(clamp(one == 0 ? v.z * 400.0 : 63.0 - 140.0 * v.w, 0.0, 63.0));
      for (int y = 0; y < 2; y++) for (int x = 0; x < 2; x++) {
        int2 p = c + int2(x, y); if (any(p < 0) || any(p >= s)) continue;
        float2 o = abs(float2(p) + 0.5 - q); uint off = uint(clamp(max(o.x, o.y) * 8.0, 0.0, 7.0));
        atomic_fetch_min_explicit(to + p.y * s.x + p.x, one << 30 | worse << 24 | off << 20 | own, memory_order_relaxed);
      }
    }
    kernel void land(texture2d<float> way [[texture(0)]], texture2d<float, access::write> out [[texture(1)]], device const uint* from [[buffer(1)]], constant U& u [[buffer(0)]], uint2 at [[thread_position_in_grid]]) {
      uint w = way.get_width(), k = from[at.y * w + at.x]; if (k == 0xFFFFFFFF) { out.write(float4(0.0, 0.0, 0.0, -1.0), at); return; }
      k &= 0xFFFFF; float4 v = way.read(uint2(k % w, k / w)); out.write(float4(u.part < 0.0 ? -v.xy : v.xy, v.zw), at);
    }
    // Where nothing arrived: the way of the nearest spots.
    kernel void close(texture2d<float> was [[texture(0)]], texture2d<float, access::write> out [[texture(1)]], uint2 at [[thread_position_in_grid]]) {
      float4 v = was.read(at);
      if (v.w < -0.5) {
        float2 s = sized(out.get_width(), out.get_height()), uv = (float2(at) + 0.5) / s; float4 sum = 0.0; float all = 0.0;
        for (int r = 1; r <= 8 && all == 0.0; r++) for (int j = 1; j < 9; j++) { float4 n = was.sample(single, uv + AROUND[j] * float(r) / s); if (n.w > -0.5) { sum += n; all += 1.0; } }
        if (all > 0.0) { v = sum / all; v.w = -0.4; }
      }
      out.write(v, at);
    }

    // Stays as sharp as the picture where a way ends between its pixels, and exactly the same where it ends on one.
    // (Catmull-Rom with five samples, after Matt Pettineo, MIT license: see THIRD-PARTY.txt.)
    static float4 sharp(texture2d<float> t, float2 uv) {
      float2 size = sized(t.get_width(), t.get_height()), p = uv * size, c = floor(p - 0.5) + 0.5, f = p - c;
      float2 w0 = f * (-0.5 + f * (1.0 - 0.5 * f)), w1 = 1.0 + f * f * (-2.5 + 1.5 * f), w2 = f * (0.5 + f * (2.0 - 1.5 * f)), w3 = f * f * (-0.5 + 0.5 * f), w = w1 + w2;
      float2 a = (c - 1.0) / size, b = (c + w2 / w) / size, d = (c + 2.0) / size;
      float4 mid = t.sample(lin, b), s = mid * w.x * w.y + t.sample(lin, float2(b.x, a.y)) * w.x * w0.y + t.sample(lin, float2(a.x, b.y)) * w0.x * w.y + t.sample(lin, float2(d.x, b.y)) * w3.x * w.y + t.sample(lin, float2(b.x, d.y)) * w.x * w3.y;
      return clamp(s / (w.x * w.y + w.x * w0.y + w0.x * w.y + w3.x * w.y + w.x * w3.y), min(mid, 0.0), max(mid, 1.0));
    }
    static float unlike(texture2d<float> a, texture2d<float> b, float2 p, float2 n, float2 cell) {
      float m = 0.0;
      for (int x = 0; x < 5; x++) { float2 o = x == 0 ? float2(0.0) : float2(x & 1 ? 1.5 : -1.5, x & 2 ? 1.5 : -1.5) * cell; m += differ(a.sample(lin, p + o).rgb, b.sample(lin, n + o).rgb); }
      return m / 5.0;
    }

    // The new picture. a and b: the pictures by which a pixel chooses its way; wa and wb: the ways of their spots that are here now; there and
    // back: those they began with. x and y: what is fetched along the way, the same two pictures or their masks.
    kernel void show(texture2d<float> a [[texture(0)]], texture2d<float> b [[texture(1)]], texture2d<float> wa [[texture(2)]], texture2d<float> wb [[texture(3)]],
                     texture2d<float> there [[texture(4)]], texture2d<float> back [[texture(5)]], texture2d<float> x [[texture(6)]], texture2d<float> y [[texture(7)]],
                     texture2d<float, access::write> out [[texture(8)]],
                     device const float4* cut [[buffer(1)]], constant U& u [[buffer(0)]], uint2 at [[thread_position_in_grid]]) {
      float2 uv = (float2(at) + 0.5) / sized(out.get_width(), out.get_height()), cell = 1.0 / sized(a.get_width(), a.get_height()), g = 1.0 / sized(wa.get_width(), wa.get_height()); float t = u.part;
      if (cut[0].x > 0.5) { out.write(t < 0.5 ? x.sample(lin, uv) : y.sample(lin, uv), at); return; }
      // Of the ways that come through around here: the best that is seen in both pictures, and the best that is seen in one only. Staying where
      // it is comes last, unless a spot was found to do so: something else moves over it.
      float2 both = 0.0, va = 0.0, vb = 0.0; float still = unlike(a, b, uv, uv, cell), low = still + 0.1, la = 1e9, lb = 1e9;
      for (int j = 0; j < 5; j++) for (int i = 0; i < 2; i++) {
        float2 q = uv + (j == 0 ? 0.0 : float2(j & 1 ? 0.75 : -0.75, j & 2 ? 0.75 : -0.75)) * g; float4 v = i == 0 ? wa.sample(single, q) : wb.sample(single, q); float off = j == 0 ? 0.0 : 0.003;
        if (v.w < 0.5) {
          float m = off + (v.w < -0.5 ? 0.3 : (v.w < 0.0 ? 0.15 : 0.02 + 0.12 * (0.45 - v.w) / 0.45));
          if (i == 0 && m < la) { la = m; va = v.xy; }
          if (i == 1 && m < lb) { lb = m; vb = v.xy; }
        } else if (all(abs(v.xy) < 0.1)) {
          if (still + off < low) { low = still + off; both = 0.0; }
        } else if (any(abs(v.xy - both) > 0.02)) {
          float m = unlike(a, b, uv - t * v.xy / u.size, uv + (1.0 - t) * v.xy / u.size, cell) + off; if (m < low) { low = m; both = v.xy; }
        }
      }
      float one = min(la, lb), wp = 1.0 - t, wn = t; float2 p = uv - t * both / u.size, n = uv + (1.0 - t) * both / u.size;
      if (low > one) {
        p = uv - t * va / u.size; n = uv + (1.0 - t) * vb / u.size;
        // It is seen in the one where nothing goes another way in front of it.
        float ca = length(back.sample(single, uv + (1.0 - t) * va / u.size).xy + va), cb = length(there.sample(single, uv - t * vb / u.size).xy - vb);
        la -= 0.03 * clamp(ca - cb, -1.0, 1.0);
        wp *= smoothstep(0.05, 0.02, la - lb); wn *= smoothstep(0.05, 0.02, lb - la);
      }
      // What comes in over the edge is only in one of them.
      wp *= float(within(p)); wn *= float(within(n));
      if (wp + wn < 1e-4) { p = n = uv; wp = 1.0 - t; wn = t; }
      out.write((sharp(x, p) * wp + sharp(y, n) * wn) / (wp + wn), at);
    }
    """
}
