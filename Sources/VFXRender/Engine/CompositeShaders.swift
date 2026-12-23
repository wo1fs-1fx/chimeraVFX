/// The engine's own shaders: reading sources, cropping and masking, placing layers with blend modes, and output.
enum CompositeShaders {
    static let source = """

    // ---- sources

    struct SourceU {
      float4 uvA;       // picture uv -> stored uv: a b c d
      float4 uvB;       // offset x, y, taps, bicubic
      float4 yuv0, yuv1, yuv2;  // rows of the YCbCr -> RGB matrix, w is the offset
      float4 color;     // transfer (0 SDR, 1 HLG, 2 PQ, 3 sRGB), primaries (0 709, 1 P3, 2 2020), luma scale, chroma scale
      float4 crop;      // left, top, right, bottom as 0..1 of the picture
      float4 cropMore;  // corner radius, feather (pixels), has a mask, sides that are soft (1 left, 2 top, 4 right, 8 bottom)
      float4 size;      // picture width, height, stored width, height
      float4 chroma;    // where color samples are looked up: offset x, y from where brightness is; interlaced
      float4 pad;       // as in EngineU
    };

    static float cropCoverage(float2 uv, constant SourceU& u) {
      float2 a = u.crop.xy * u.size.xy, b = u.crop.zw * u.size.xy, p = uv * u.size.xy;
      float2 half_ = max((b - a) * 0.5, 0.0);
      if (half_.x < 0.01 || half_.y < 0.01) return 0.0;
      float f = u.cropMore.y;
      bool whole = u.crop.x <= 0.0 && u.crop.y <= 0.0 && u.crop.z >= 1.0 && u.crop.w >= 1.0 && u.cropMore.x <= 0.0 && f <= 0.0;
      if (whole) return 1.0;
      if (f > 0.5 && u.cropMore.x <= 0.0) { // the other sides count as if they were farther out than the softness reaches
        int soft = int(u.cropMore.w); a -= 2.0 * f * float2((soft & 1) == 0, (soft & 2) == 0); b += 2.0 * f * float2((soft & 4) == 0, (soft & 8) == 0); half_ = (b - a) * 0.5;
      }
      float d = sdBox(p - (a + b) * 0.5, half_, min(u.cropMore.x, min(half_.x, half_.y)));
      return f > 0.5 ? smoothstep(0.0, 1.0, clamp(-d / f, 0.0, 1.0)) : edge(d);
    }

    // Light (1 is paper white) up to 40 % stays; what is brighter is pressed together more and more, up to 1000 nits, so that clouds, snow and lamps
    // keep their shapes. (Phones record the sky at 400 nits and more.)
    static float3 rolledOff(float3 x) {
      float k = 0.4, top = (1000.0 / 203.0 - k) / (1.0 - k); float3 t = max(x - k, 0.0) / (1.0 - k);
      return min(select(x, k + (1.0 - k) * t * (1.0 + t / (top * top)) / (1.0 + t), x > k), 1.0);
    }

    static float3 toneMapped(float3 rgb, constant SourceU& u) {
      if (u.color.x > 2.5) { // the same light, in the numbers video has for it
        float3 e = clamp(rgb, 0.0, 1.0), l = select(e / 12.92, pow((e + 0.055) / 1.055, 2.4), e > 0.04045);
        rgb = min(l * 16.0, pow(l, 1.0 / 1.9609375));
      } else if (u.color.x > 0.5) {
        float3 nits;
        if (u.color.x < 1.5) { // HLG, shown on a 1000-nit display
          float3 e = clamp(rgb, 0.0, 1.0);
          float3 s = select((exp((e - 0.55991073) / 0.17883277) + 0.28466892) / 12.0, e * e / 3.0, e <= 0.5);
          float y = dot(s, float3(0.2627, 0.6780, 0.0593));
          nits = s * pow(max(y, 1e-6), 0.2) * 1000.0;
        } else { // PQ
          float3 e = pow(clamp(rgb, 0.0, 1.0), 1.0 / 78.84375);
          nits = pow(max(e - 0.8359375, 0.0) / (18.8515625 - 18.6875 * e), 1.0 / 0.1593017578125) * 10000.0;
        }
        // 203 nits is paper white.
        float3 x = nits / 203.0;
        if (u.color.y > 1.5) x = float3(dot(x, float3(1.6605, -0.5876, -0.0728)), dot(x, float3(-0.1246, 1.1329, -0.0083)), dot(x, float3(-0.0182, -0.1006, 1.1187)));
        // The brightest of the three decides, so that colors stay what they are; a quarter each for itself lets very bright ones get paler, as film does.
        float m = max(max3(x.r, x.g, x.b), 1e-6);
        x = mix(max(x * (rolledOff(float3(m)).x / m), 0.0), rolledOff(max(x, 0.0)), 0.25);
        return pow(x, 1.0 / 2.2);
      }
      if (u.color.y > 0.5) {
        float3 c = toLinear(clamp(rgb, 0.0, 1.0));
        if (u.color.y > 1.5) c = float3(dot(c, float3(1.6605, -0.5876, -0.0728)), dot(c, float3(-0.1246, 1.1329, -0.0083)), dot(c, float3(-0.0182, -0.1006, 1.1187)));
        else c = float3(dot(c, float3(1.2249, -0.2247, 0.0)), dot(c, float3(-0.0420, 1.0419, 0.0)), dot(c, float3(-0.0197, -0.0786, 1.0979)));
        return toGamma(max(c, 0.0));
      }
      return rgb;
    }

    // Catmull-Rom, for pictures shown larger than they are. (With five samples, after Matt Pettineo, MIT license: see THIRD-PARTY.txt.)
    static float4 bicubic(texture2d<float> t, float2 uv) {
      float2 size = float2(t.get_width(), t.get_height()), p = uv * size, c = floor(p - 0.5) + 0.5, f = p - c;
      float2 w0 = f * (-0.5 + f * (1.0 - 0.5 * f)), w1 = 1.0 + f * f * (-2.5 + 1.5 * f), w2 = f * (0.5 + f * (2.0 - 1.5 * f)), w3 = f * f * (-0.5 + 0.5 * f), w12 = w1 + w2;
      float2 a = (c - 1.0) / size, b = (c + w2 / w12) / size, d = (c + 2.0) / size;
      float4 s = t.sample(smpClamp, float2(b.x, a.y)) * w12.x * w0.y + t.sample(smpClamp, float2(a.x, b.y)) * w0.x * w12.y + t.sample(smpClamp, b) * w12.x * w12.y
        + t.sample(smpClamp, float2(d.x, b.y)) * w3.x * w12.y + t.sample(smpClamp, float2(b.x, d.y)) * w12.x * w3.y;
      float n = w12.x * w0.y + w0.x * w12.y + w12.x * w12.y + w3.x * w12.y + w12.x * w3.y;
      return s / n;
    }

    // Interlaced video: every other line was taken a moment later, so what moves has teeth. Where such a line differs from both of its neighbors
    // but not from the next one of its own moment, it is made anew from the neighbors; everything that rests keeps all of its lines.
    static float4 row(texture2d<float> t, float x, float n) { return t.sample(smpClamp, float2(x, (n + 0.5) / float(t.get_height()))); }
    static float4 interlaced(texture2d<float> t, float2 uv) {
      float y = uv.y * float(t.get_height()) - 0.5, first = floor(y), odd = fract(first * 0.5) > 0.25 ? first : first + 1.0;
      float4 a = row(t, uv.x, odd - 1.0), b = row(t, uv.x, odd), c = row(t, uv.x, odd + 1.0);
      float4 off = min(abs(b - a), abs(b - c)) * step(0.0, (b - a) * (b - c)) - min(abs(b - row(t, uv.x, odd - 2.0)), abs(b - row(t, uv.x, odd + 2.0)));
      b = mix(b, 0.5 * (a + c), smoothstep(0.012, 0.04, off));
      return odd == first ? mix(b, c, y - first) : mix(a, b, y - first);
    }

    static float2 stored(float2 uv, constant SourceU& u) { return float2(dot(u.uvA.xy, uv), dot(u.uvA.zw, uv)) + u.uvB.xy; }

    static float4 finishSource(float4 c, float2 uv, float2 tuv, constant SourceU& u, texture2d<float> mask) {
      float k = cropCoverage(uv, u) * step(0.0, uv.x) * step(uv.x, 1.0) * step(0.0, uv.y) * step(uv.y, 1.0);
      if (u.cropMore.z > 0.5) k *= mask.sample(smpClamp, uv).r;
      return c * k;
    }

    fragment Rounded fs_sourceYUV(VOut in [[stage_in]], constant SourceU& u [[buffer(0)]], texture2d<float> yT [[texture(0)]], texture2d<float> cT [[texture(1)]], texture2d<float> mask [[texture(2)]]) {
      float2 uv = (in.uv - u.pad.xy) / u.pad.zw;
      int n = max(1, int(u.uvB.z)); float3 sum = 0.0;
      bool teeth = u.chroma.z > 0.5;
      if (u.uvB.w > 0.5 && !teeth) {
        float2 s = stored(uv, u);
        sum = float3(bicubic(yT, s).r, cT.sample(smpClamp, s + u.chroma.xy).rg);
      } else {
        for (int y = 0; y < n; y++) for (int x = 0; x < n; x++) {
          float2 s = stored(uv + ((float2(x, y) + 0.5) / float(n) - 0.5) / u.size.xy, u);
          sum += teeth ? float3(interlaced(yT, s).r, interlaced(cT, s + u.chroma.xy).rg) : float3(yT.sample(smpClamp, s).r, cT.sample(smpClamp, s + u.chroma.xy).rg);
        }
        sum /= float(n * n);
      }
      float3 v = float3(sum.x * u.color.z, sum.yz * u.color.w);
      float3 rgb = float3(dot(u.yuv0.xyz, v) + u.yuv0.w, dot(u.yuv1.xyz, v) + u.yuv1.w, dot(u.yuv2.xyz, v) + u.yuv2.w);
      return finishSource(float4(clamp(toneMapped(rgb, u), 0.0, 1.0), 1.0), uv, in.uv, u, mask);
    }

    fragment Rounded fs_sourceRGB(VOut in [[stage_in]], constant SourceU& u [[buffer(0)]], texture2d<float> t [[texture(0)]], texture2d<float> unused [[texture(1)]], texture2d<float> mask [[texture(2)]]) {
      float2 uv = (in.uv - u.pad.xy) / u.pad.zw;
      int n = max(1, int(u.uvB.z)); float4 sum = 0.0;
      if (u.uvB.w > 0.5) sum = max(bicubic(t, stored(uv, u)), 0.0);
      else {
        for (int y = 0; y < n; y++) for (int x = 0; x < n; x++) sum += t.sample(smpClamp, stored(uv + ((float2(x, y) + 0.5) / float(n) - 0.5) / u.size.xy, u));
        sum /= float(n * n);
      }
      if (u.color.x > 0.5 || u.color.y > 0.5) { float4 c = unpremul(sum); sum = premul(float4(clamp(toneMapped(c.rgb, u), 0.0, 1.0), c.a)); }
      return finishSource(sum, uv, in.uv, u, mask);
    }

    fragment Rounded fs_fill(VOut in [[stage_in]], constant float4& c [[buffer(0)]]) { return premul(c); }

    // Copies a picture into a texture with other margins.
    struct CopyU { float4 from, to; };
    fragment Rounded fs_copy(VOut in [[stage_in]], constant CopyU& u [[buffer(0)]], texture2d<float> t [[texture(0)]]) {
      float2 uv = (in.uv - u.to.xy) / u.to.zw;
      return t.sample(smpZero, u.from.xy + uv * u.from.zw);
    }

    fragment Rounded fs_times(VOut in [[stage_in]], texture2d<float> t [[texture(0)]], texture2d<float> mask [[texture(1)]]) { return t.sample(smpNearest, in.uv) * mask.sample(smpClamp, in.uv).r; }

    // Stands in for media that can't be read: violet stripes nobody takes for a picture.
    fragment Rounded fs_missing(VOut in [[stage_in]], constant float4& u [[buffer(0)]]) {
      float x = (in.position.x + in.position.y) / max(u.x, 0.01) / 48.0;
      float d = abs(fract(x) - 0.5) - 0.25, k = clamp(d * 48.0 * max(u.x, 0.01) * 0.7 + 0.5, 0.0, 1.0);
      return float4(mix(float3(0.13, 0.11, 0.17), float3(0.20, 0.16, 0.28), k), 1.0);
    }

    // The second sample picture for transition previews: the scene mirrored, in cool colors.
    // For previews: someone in front of a screen that is lit a little unevenly, with its green light on them.
    fragment Rounded fs_greenScreen(VOut in [[stage_in]], texture2d<float> t [[texture(0)]], texture2d<float> man [[texture(1)]]) {
      float k = man.sample(smpClamp, in.uv).r, near = smoothstep(0.0, 1.0, man.sample(smpClamp, in.uv, level(0)).r);
      float3 screen = float3(0.13, 0.66, 0.24) * (1.08 - 0.35 * length((in.uv - float2(0.42, 0.40)) * float2(1.0, 0.8)));
      float3 c = t.sample(smpClamp, in.uv).rgb; c = mix(c, float3(c.r, max(c.g, 0.5 * (c.r + c.b)), c.b), 0.25 * near);
      return float4(mix(screen, c, k), 1.0);
    }
    // For previews of retouching: a face in the evening light, with spots, blotches and pores. u.x: how wide the picture is for its height
    fragment Rounded fs_face(VOut in [[stage_in]], constant float4& u [[buffer(0)]]) {
      float2 p = (in.uv - 0.5) * float2(u.x, 1.0), q = float2(abs(p.x), p.y);
      float3 back = mix(float3(0.95, 0.45, 0.50), float3(0.33, 0.16, 0.46), smoothstep(-0.8, 0.8, p.x + 0.4 * p.y)), hair = mix(float3(0.17, 0.09, 0.11), float3(0.30, 0.15, 0.17), vnoise(float2(p.x * 60.0, p.y * 3.0)));
      float3 c = mix(back, hair, smoothstep(0.01, -0.01, length(p / float2(0.64, 0.95)) - 1.0));
      // Skin: lit from the left, violet on the far side.
      float2 f = p / float2(0.47 - 0.10 * max(p.y, 0.0), 0.70); float in_ = smoothstep(0.02, -0.02, length(f) - 1.0), far = smoothstep(0.35, 1.0, length(f));
      float3 skin = float3(0.90, 0.66, 0.52) * (1.02 - 0.10 * p.x - 0.42 * far * smoothstep(-0.3, 0.6, p.x)) + float3(0.16, 0.02, 0.22) * far * smoothstep(0.0, 0.5, p.x);
      skin *= 1.0 - 0.16 * exp(-pow((q.x - 0.062) / 0.022, 2.0)) * smoothstep(-0.12, 0.10, p.y) * smoothstep(0.20, 0.13, p.y) - 0.16 * exp(-dot((q - float2(0.0, 0.185)) / float2(0.06, 0.012), (q - float2(0.0, 0.185)) / float2(0.06, 0.012)));
      skin += 0.07 * exp(-pow(q.x / 0.022, 2.0)) * smoothstep(-0.10, 0.0, p.y) * smoothstep(0.16, 0.10, p.y) + 0.05 * exp(-dot((q - float2(0.24, 0.07)) / 0.09, (q - float2(0.24, 0.07)) / 0.09));
      // What gets retouched.
      skin = mix(skin, skin * float3(1.02, 0.80, 0.80), 0.7 * smoothstep(0.42, 0.75, fbm(p * 5.0 + 3.0, 3)));
      for (int i = 0; i < 26; i++) {
        float2 h = hash21(float(i) * 3.7 + 1.0), at = float2(h.x - 0.5, h.y - 0.5) * float2(0.80, 0.94); float r = mix(0.006, 0.015, hash11(float(i) + 9.0));
        skin = mix(skin, skin * float3(0.90, 0.50, 0.46), 0.75 * smoothstep(r, 0.35 * r, length(p - at)));
      }
      skin *= 1.0 + 0.10 * (vnoise(p * 150.0) - 0.5) + 0.07 * (vnoise(p * 64.0) - 0.5);
      // Brows, eyes, mouth.
      float along = (q.x - 0.085) / 0.245, brow = -0.175 - 0.045 * sin(PI * clamp(along * 0.8 + 0.1, 0.0, 1.0));
      skin = mix(skin, float3(0.24, 0.12, 0.12), 0.85 * smoothstep(0.004, -0.004, abs(p.y - brow) - 0.017 * (1.0 - 0.75 * along)) * step(0.0, along) * step(along, 1.0));
      float2 e = q - float2(0.205, -0.07); float a = 1.0 - pow(e.x / 0.098, 2.0), top = -0.044 * a, low = 0.027 * a, sight = length(p - float2(sign(p.x) * 0.205, -0.078));
      float3 eye = mix(float3(0.95, 0.90, 0.92), float3(0.40, 0.24, 0.17), smoothstep(0.037, 0.033, sight)); eye = mix(eye, float3(0.05, 0.03, 0.05), smoothstep(0.019, 0.015, sight));
      eye = mix(eye, float3(1.0), smoothstep(0.009, 0.006, length(p - float2(sign(p.x) * 0.205 - 0.013, -0.091))));
      skin = mix(skin, eye, step(0.0, a) * smoothstep(-0.003, 0.003, e.y - top) * smoothstep(0.003, -0.003, e.y - low));
      skin = mix(skin, float3(0.12, 0.05, 0.07), smoothstep(-0.12, 0.0, a) * smoothstep(0.012, 0.004, abs(e.y - min(top, 0.0)))); skin *= 1.0 - 0.18 * step(0.0, a) * smoothstep(0.010, 0.0, abs(e.y - top + 0.026));
      float m = 1.0 - pow(p.x / 0.135, 2.0), up = 0.300 - 0.038 * m + 0.014 * exp(-pow(p.x / 0.026, 2.0)), down = 0.300 + 0.050 * m;
      float3 lips = float3(0.76, 0.33, 0.36) * (1.0 + 0.18 * smoothstep(0.30, 0.325, p.y) * smoothstep(0.35, 0.33, p.y)); lips *= 1.0 - 0.5 * smoothstep(0.007, 0.0, abs(p.y - 0.300 - 0.004 * cos(p.x * 40.0)));
      skin = mix(skin, lips, step(0.0, m) * smoothstep(-0.004, 0.004, p.y - up) * smoothstep(0.004, -0.004, p.y - down));
      skin *= 1.0 - 0.55 * smoothstep(0.004, -0.004, length((q - float2(0.036, 0.160)) / float2(1.0, 0.5)) - 0.013);
      return float4(clamp(mix(c, skin, in_), 0.0, 1.0), 1.0);
    }
    // For previews of repairs. u: how many specks, how bright, a number for this moment, the size of a speck
    fragment Rounded fs_trouble(VOut in [[stage_in]], constant float4& u [[buffer(0)]], texture2d<float> t [[texture(0)]]) {
      float4 c = t.sample(smpClamp, in.uv); float2 q = floor(in.position.xy / u.w) + 0.5;
      float3 specks = hash32(q + u.z * 37.0) - 0.5 + 1.2 * (hash12(q + u.z * 53.0 + 91.0) - 0.5);
      return float4(clamp(c.rgb * u.y + specks * u.x, 0.0, 1.0), c.a);
    }
    struct SquaresU { float4 a, b; };
    fragment Rounded fs_squares(VOut in [[stage_in]], constant SquaresU& u [[buffer(0)]], texture2d<float> t [[texture(0)]]) {
      int2 q = int2(floor(in.position.xy / u.a.w)); float3 c = ((q.x + q.y) & 1) == 0 ? u.a.rgb : u.b.rgb;
      return over(t.sample(smpClamp, in.uv), float4(c, 1.0));
    }
    fragment Rounded fs_otherSample(VOut in [[stage_in]], texture2d<float> t [[texture(0)]]) {
      float3 c = t.sample(smpClamp, float2(1.0 - in.uv.x, in.uv.y)).rgb;
      return float4(clamp(hueShift(c, -1.75) * float3(0.95, 1.03, 1.05), 0.0, 1.0), 1.0);
    }

    // One mask on top of the ones before it. mode: 0 add, 1 subtract, 2 intersect, 3 difference
    struct MaskU { float4 v; };
    fragment Rounded fs_mask(VOut in [[stage_in]], half4 below [[color(0)]], constant MaskU& u [[buffer(0)]], texture2d<float> t [[texture(0)]]) {
      float m = t.sample(smpClamp, in.uv).r; if (u.v.y > 0.5) m = 1.0 - m; m *= u.v.z;
      float b = below.r;
      int mode = int(u.v.x);
      float r = mode == 0 ? b + m - b * m : (mode == 1 ? b * (1.0 - m) : (mode == 2 ? b * m : abs(b - m)));
      return float4(r, r, r, 1.0);
    }

    // ---- layers

    struct LayerU {
      float4x4 m;       // picture (composition pixels, centered) -> frame (homogeneous, centered)
      float4 size;      // picture width, height, margin in composition pixels; samples for motion blur
      float4 frame;     // composition width, height, render scale, seed
      float4 look;      // opacity, blend mode, matte (0 none, 1 alpha, 2 alpha inverted, 3 luma, 4 luma inverted), whether it lies between the frame's pixels
      float4 pad;       // as in EngineU
    };
    struct LayerV { float4 position [[position]]; float2 p; };

    vertex LayerV vs_layer(uint id [[vertex_id]], constant LayerU& u [[buffer(0)]]) {
      LayerV o;
      if (u.size.w > 1.5) { // motion blur looks its samples up itself
        float2 q = float2((id << 1) & 2, id & 2); o.position = id < 3 ? float4(q.x * 2.0 - 1.0, 1.0 - q.y * 2.0, 0.0, 1.0) : float4(-1.0, 1.0, 0.0, 1.0); o.p = 0.0; return o;
      }
      float grow = u.size.z > 0.0 ? 0.0 : 1.5 / max(u.frame.z * 0.05, length(float2(u.m[0][0], u.m[0][1])) * u.frame.z);
      float2 c = float2(id & 1, id >> 1) * 2.0 - 1.0, p = c * (u.size.xy * 0.5 + u.size.z + grow);
      float4 h = u.m * float4(p, 0.0, 1.0);
      o.position = float4(h.x / (u.frame.x * 0.5), -h.y / (u.frame.y * 0.5), 0.5 * h.w, h.w);
      o.p = p;
      return o;
    }

    constexpr sampler smpLayer(filter::linear, mip_filter::linear, max_anisotropy(4), address::clamp_to_edge);

    static float lum(float3 c) { return dot(c, float3(0.3, 0.59, 0.11)); }
    static float3 clipColor(float3 c) { float l = lum(c), n = min3(c.r, c.g, c.b), x = max3(c.r, c.g, c.b); if (n < 0.0) c = l + (c - l) * l / max(l - n, 1e-6); if (x > 1.0) c = l + (c - l) * (1.0 - l) / max(x - l, 1e-6); return c; }
    static float3 setLum(float3 c, float l) { return clipColor(c + (l - lum(c))); }
    static float satOf(float3 c) { return max3(c.r, c.g, c.b) - min3(c.r, c.g, c.b); }
    static float3 setSat(float3 c, float s) { float n = min3(c.r, c.g, c.b), x = max3(c.r, c.g, c.b); return x > n ? (c - n) * s / (x - n) : float3(0.0); }

    // The order is BlendMode.allCases.
    static float3 blendRGB(int mode, float3 b, float3 s) {
      switch (mode) {
        case 2: return min(b, s);
        case 3: return b * s;
        case 4: return blendBurn(b, s);
        case 5: return max(b + s - 1.0, 0.0);
        case 6: return max(b, s);
        case 7: return blendScreen(b, s);
        case 8: return blendDodge(b, s);
        case 9: return min(b + s, 1.0);
        case 10: return blendOverlay(b, s);
        case 11: return blendSoftLight(b, s);
        case 12: return blendHardLight(b, s);
        case 13: return select(blendDodge(b, 2.0 * s - 1.0), blendBurn(b, 2.0 * s), s < 0.5);
        case 14: return clamp(b + 2.0 * s - 1.0, 0.0, 1.0);
        case 15: return select(max(b, 2.0 * s - 1.0), min(b, 2.0 * s), s < 0.5);
        case 16: return step(1.0, b + s);
        case 17: return abs(b - s);
        case 18: return b + s - 2.0 * b * s;
        case 19: return max(b - s, 0.0);
        case 20: return min(b / max(s, 1e-4), 1.0);
        case 21: return setLum(setSat(s, satOf(b)), lum(b));
        case 22: return setLum(setSat(b, satOf(s)), lum(b));
        case 23: return setLum(s, lum(b));
        case 24: return setLum(b, lum(s));
        default: return s;
      }
    }

    static float4 blendLayer(int mode, float4 d, float4 s, float2 pixel, float seed) {
      if (mode == 25) return d * s.a;
      if (mode == 26) return d * (1.0 - s.a);
      if (mode == 1) { float k = step(hash13(float3(pixel, seed)), s.a); return over(premul(plain(s), k), d); }
      if (mode == 0) return over(s, d);
      float3 cs = clamp(plain(s), 0.0, 1.0), cb = clamp(plain(d), 0.0, 1.0);
      return float4(s.rgb * (1.0 - d.a) + d.rgb * (1.0 - s.a) + s.a * d.a * blendRGB(mode, cb, cs), s.a + d.a - s.a * d.a);
    }

    // How much a matte lets show: 0 all, 1 its alpha, 2 its alpha inverted, 3 its brightness, 4 its brightness inverted
    static float matteAt(texture2d<float> matte, float2 uv, int kind) {
      if (kind <= 0) return 1.0;
      float4 k = matte.sample(smpClamp, uv); float v = kind <= 2 ? k.a : luma(k.rgb);
      return clamp(kind == 2 || kind == 4 ? 1.0 - v : v, 0.0, 1.0);
    }

    static float4 layerColor(float2 p, float2 fw, constant LayerU& u, texture2d<float> t) {
      float2 uv = p / u.size.xy + 0.5;
      float2 at = u.pad.xy + uv * u.pad.zw;
      // Pictures that glide or grow slowly stay as sharp as they are at rest.
      float4 c = u.look.w > 0.5 ? max(bicubic(t, at), 0.0) : t.sample(smpLayer, at, gradient2d(float2(fw.x / u.size.x * u.pad.z, 0.0), float2(0.0, fw.y / u.size.y * u.pad.w)));
      if (u.size.z > 0.0) { float2 q = (abs(p) - u.size.xy * 0.5 - u.size.z); return c * (q.x < 0.0 && q.y < 0.0 ? 1.0 : 0.0); }
      float2 d = (u.size.xy * 0.5 - abs(p)) / max(fw, 1e-6) + 0.5;
      return c * clamp(d.x, 0.0, 1.0) * clamp(d.y, 0.0, 1.0);
    }

    fragment Rounded fs_layer(LayerV in [[stage_in]], half4 below [[color(0)]], constant LayerU& u [[buffer(0)]], constant float3x3* inverse_ [[buffer(1)]],
        texture2d<float> t [[texture(0)]], texture2d<float> matte [[texture(1)]]) {
      float4 c = 0.0;
      if (u.size.w > 1.5) {
        int n = int(u.size.w);
        float2 f = in.position.xy / u.frame.z - u.frame.xy * 0.5;
        float jitter = hash12(in.position.xy);
        for (int i = 0; i < n - 1; i++) { // one sample between each two moments
          float k = jitter; float3x3 m = inverse_[i] * (1.0 - k) + inverse_[i + 1] * k;
          float3 q = m * float3(f, 1.0), qx = m * float3(f + float2(1.0 / u.frame.z, 0.0), 1.0), qy = m * float3(f + float2(0.0, 1.0 / u.frame.z), 1.0);
          if (q.z <= 0.0) continue;
          float2 p = q.xy / q.z; float2 fw = abs(qx.xy / qx.z - p) + abs(qy.xy / qy.z - p);
          c += layerColor(p, fw, u, t);
        }
        c /= float(n - 1);
      } else {
        c = layerColor(in.p, fwidth(in.p), u, t);
      }
      c *= u.look.x * matteAt(matte, in.position.xy / (u.frame.xy * u.frame.z), int(u.look.z));
      return blendLayer(int(u.look.y), float4(below), c, in.position.xy, u.frame.w);
    }

    // An adjustment clip: the changed picture instead of what it was made from. v: opacity, blend mode, has a mask, how its matte is read
    struct AdjustU { float4 v; };
    fragment Rounded fs_adjust(VOut in [[stage_in]], half4 under [[color(0)]], constant AdjustU& u [[buffer(0)]], texture2d<float> t [[texture(0)]], texture2d<float> mask [[texture(1)]], texture2d<float> matte [[texture(2)]]) {
      float4 below = float4(under), c = t.sample(smpClamp, in.uv); int mode = int(u.v.y);
      // Blending changes its colors, not how much there is of it: it takes the place of what is below.
      if (mode > 1 && mode < 25) { float3 cs = clamp(plain(c), 0.0, 1.0); c.rgb = c.a * mix(cs, blendRGB(mode, clamp(plain(below), 0.0, 1.0), cs), clamp(below.a, 0.0, 1.0)); }
      float k = u.v.x * matteAt(matte, in.uv, int(u.v.w)); if (u.v.z > 0.5) k *= mask.sample(smpClamp, in.uv).r;
      return mix(below, c, k);
    }

    // What a generator made, over the clip it is on. v: mix, there is a picture below, it stays inside a shape, it has a mask
    fragment Rounded fs_lay(VOut in [[stage_in]], constant AdjustU& u [[buffer(0)]], texture2d<float> made [[texture(0)]], texture2d<float> below [[texture(1)]],
                           texture2d<float> shape [[texture(2)]], texture2d<float> mask [[texture(3)]]) {
      float k = u.v.x;
      if (u.v.z > 0.5) k *= shape.sample(smpClamp, in.uv).a;
      if (u.v.w > 0.5) k *= mask.sample(smpClamp, in.uv).r;
      float4 g = made.sample(smpClamp, in.uv) * k;
      return u.v.y > 0.5 ? g + below.sample(smpClamp, in.uv) * (1.0 - g.a) : g;
    }

    // Sharp or soft-scaled output over the background, with a little noise so gradients don't band.
    struct OutputU { float4 background; float4 v; };
    fragment float4 fs_output(VOut in [[stage_in]], constant OutputU& u [[buffer(0)]], texture2d<float> t [[texture(0)]]) {
      float4 c = t.sample(smpClamp, in.uv);
      c = over(c, premul(u.background));
      float3 n = (hash32(in.position.xy + u.v.y) + hash32(in.position.xy + 71.3 + u.v.y) - 1.0) * u.v.x;
      return float4(clamp(c.rgb + n * step(0.002, c.a), 0.0, 1.0), clamp(c.a, 0.0, 1.0));
    }

    // Blurs happen in linear light when asked for.
    fragment Rounded fs_toLinear(VOut in [[stage_in]], texture2d<float> t [[texture(0)]]) { return toLinear(t.sample(smpNearest, in.uv)); }
    fragment Rounded fs_toGamma(VOut in [[stage_in]], texture2d<float> t [[texture(0)]]) { return toGamma(t.sample(smpNearest, in.uv)); }
    fragment Rounded fs_scale(VOut in [[stage_in]], texture2d<float> t [[texture(0)]]) { return t.sample(smpClamp, in.uv); }
    """
}
