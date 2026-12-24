/// The Metal code every effect starts from: what it can read (`FX`), and helpers for color, noise,
/// shapes and blending. docs/EFFECTS.md is the reference for people writing effects.
enum Prelude {
    /// Texture slots, shared with EffectProgram.
    enum Slot {
        static let src = 0, prev = 1, last = 2, before = 3, to = 4, curves = 5, lut = 6, mask = 7
        static let pass = 8, aux = 16, echo = 24
    }

    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    constant float PI = 3.14159265358979;
    constant float TAU = 6.28318530717959;

    constexpr sampler smpClamp(filter::linear, address::clamp_to_edge);
    constexpr sampler smpZero(filter::linear, address::clamp_to_zero);
    constexpr sampler smpNearest(filter::nearest, address::clamp_to_edge);
    constexpr sampler smpRepeat(filter::linear, address::repeat);
    constexpr sampler smpTile(filter::nearest, address::repeat);

    struct VOut { float4 position [[position]]; float2 uv; };

    struct EngineU {
      float4 size;    // picture width, height (pixels of this render), px, aspect
      float4 pad;     // picture -> texture: origin.xy, scale.xy
      float4 clock;   // time, frame, fps, duration
      float4 state;   // progress, seed, iter, iters
      float4 end;     // is the last step, mix, has a margin, has an effect mask
      float4 extra;   // curve rows, lut size, echo count, loudness
      float4 room;    // texture width, texture height, how wide its ends fade out, which assets and which sides of a transition there are (bits)
      float4 beat;    // seconds since the last beat, how much of the texture's ends is unused, shutter, beats so far
      float4 frame;   // the whole frame's width and height, and its middle (uv)
      float4 part;    // what the clip's crop leaves of the picture: left, top, right, bottom (uv)
      float4 shown;   // and what its masks leave of that
    };

    // What an effect reads. uv runs from (0, 0) at the top left of the picture to (1, 1) at the bottom right.
    struct FX {
      float2 uv;         // where this pixel is
      float2 size;       // the picture's size in pixels of this render
      float2 pos;        // uv * size
      float px;          // pixels of this render in one reference pixel ("px" settings already have it applied)
      float aspect;      // width / height
      float time;        // seconds since the clip started
      float frame;       // frames since the clip started, whole
      float fps;
      float duration;    // the clip's (or transition's) length in seconds
      float progress;    // 0..1 through the clip, or through the transition (eased)
      float shutter;     // transitions: how much of the progress passes while a camera's shutter is open, for motion blur
      float seed;        // different for each copy of the effect
      int iter, iters;   // which repeat of this step
      float loud;        // how loud the sound is now, 0..1
      float beat;        // seconds since the last beat marker (large when there is none)
      float beats;       // how many beat markers have passed: for things that change with every beat
      bool margin;       // the picture has clear room around it (a title or a smaller clip), instead of filling the frame
      float2 whole;      // the whole frame's size, like "size"
      float2 middle;     // and where its middle is on the picture (0.5, 0.5 when the clip hasn't been moved)
      float4 part;       // what the clip's crop leaves of the picture: left, top, right, bottom (0, 0, 1, 1 when it isn't cropped)
      float4 shown;      // the box around what its masks leave of that

      float2 padO, padS;
      float curveRows, lutSize; int assets;
      texture2d<float> srcT, prevT, lastT, beforeT, toT, curvesT;
      texture3d<float> lutT;
      array<texture2d<float>, 8> passT, auxT, echoT;

      float2 map(float2 p) const { return padO + p * padS; }
      float4 tap(texture2d<float> t, float2 p) const {
        if (margin) return t.sample(smpZero, map(p));
        return t.sample(smpClamp, map(p));
      }
      // Pictures are premultiplied: rgb is already times alpha.
      float4 src(float2 p) const { return tap(srcT, p); }
      float4 src() const { return tap(srcT, uv); }
      float4 prev(float2 p) const { return tap(prevT, p); }
      float4 prev() const { return tap(prevT, uv); }
      float4 pass(int i, float2 p) const { return tap(passT[i], p); }
      float4 last(float2 p) const { return tap(lastT, p); }
      float4 before(float2 p) const { return tap(beforeT, p); }
      float4 echo(int i, float2 p) const { return tap(echoT[i], p); }
      float4 aux(int i, float2 p) const { return auxT[i].sample(smpZero, p); }
      bool has(int i) const { return (assets >> i & 1) != 0; } // false when there is no sound, no subject, no picture chosen
      float4 auxTile(int i, float2 p) const { return auxT[i].sample(smpTile, p); }
      // Transitions: from is the outgoing picture, to the incoming one. Clear outside the frame.
      float4 from(float2 p) const { return srcT.sample(smpZero, map(p)); }
      float4 to(float2 p) const { return toT.sample(smpZero, map(p)); }
      // False where a clip comes out of nothing, or goes away to nothing: at the start and the end of a film, or over other clips (behind).
      bool hasFrom() const { return has(8); }
      bool hasTo() const { return has(9); }
      bool behind() const { return has(10); }
      // The same with edge rules (1 stretch, 2 mirror, 3 tile), so moving pictures don't leave holes.
      float4 from(float2 p, int edges) const { return srcT.sample(smpClamp, map(wrap(p, edges))) * (edges == 0 ? inside(p) : 1.0); }
      float4 to(float2 p, int edges) const { return toT.sample(smpClamp, map(wrap(p, edges))) * (edges == 0 ? inside(p) : 1.0); }
      // 0 clear, 1 stretch, 2 mirror, 3 tile
      float2 wrap(float2 p, int edges) const {
        if (edges == 1) return clamp(p, 0.5 / size, 1.0 - 0.5 / size);
        if (edges == 2) return 1.0 - abs(fract(p * 0.5) * 2.0 - 1.0);
        if (edges == 3) return fract(p);
        return p;
      }
      float inside(float2 p) const { return step(0.0, p.x) * step(p.x, 1.0) * step(0.0, p.y) * step(p.y, 1.0); }
      float4 src(float2 p, int edges) const {
        if (edges == 0) return srcT.sample(smpZero, map(p)) * (margin ? 1.0 : inside(p));
        return srcT.sample(smpClamp, map(wrap(p, edges)));
      }
      float4 prev(float2 p, int edges) const {
        if (edges == 0) return prevT.sample(smpZero, map(p)) * (margin ? 1.0 : inside(p));
        return prevT.sample(smpClamp, map(wrap(p, edges)));
      }
      // One pixel of this render, and one reference pixel, in uv.
      float2 texel() const { return 1.0 / size; }
      float2 unit() const { return px / size; }
      // Centered coordinates: (0, 0) in the middle, y from -0.5 to 0.5, square units.
      float2 centered() const { return (uv - 0.5) * float2(aspect, 1.0); }
      float2 centered(float2 c) const { return (uv - c) * float2(aspect, 1.0); }
      float2 uncentered(float2 q, float2 c) const { return q / float2(aspect, 1.0) + c; }
      float curve(int row, float x) const { return curvesT.sample(smpClamp, float2((clamp(x, 0.0, 1.0) * 255.0 + 0.5) / 256.0, (float(row) + 0.5) / max(curveRows, 1.0))).r; }
      float3 lut(float3 c) const { return lutT.sample(smpClamp, (clamp(c, 0.0, 1.0) * (lutSize - 1.0) + 0.5) / lutSize).rgb; }
    };

    // ---- alpha
    static float4 premul(float4 c) { return float4(c.rgb * c.a, c.a); }
    static float4 premul(float3 c, float a) { return float4(c * a, a); }
    static float4 unpremul(float4 c) { return c.a > 1e-5 ? float4(c.rgb / c.a, c.a) : float4(0.0); }
    static float3 plain(float4 c) { return c.a > 1e-5 ? c.rgb / c.a : float3(0.0); }
    static float4 over(float4 top, float4 bottom) { return top + bottom * (1.0 - top.a); }

    // ---- light and color (values are gamma-encoded, as on screen, unless said otherwise)
    static float luma(float3 c) { return dot(c, float3(0.2126, 0.7152, 0.0722)); }
    static float toLinear(float c) { return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4); }
    static float toGamma(float c) { return c <= 0.0031308 ? c * 12.92 : 1.055 * pow(c, 1.0 / 2.4) - 0.055; }
    static float3 toLinear(float3 c) { c = max(c, 0.0); return select(pow((c + 0.055) / 1.055, 2.4), c / 12.92, c <= 0.04045); }
    static float3 toGamma(float3 c) { c = max(c, 0.0); return select(1.055 * pow(c, 1.0 / 2.4) - 0.055, c * 12.92, c <= 0.0031308); }
    static float4 toLinear(float4 c) { float4 u = unpremul(c); return float4(toLinear(u.rgb) * u.a, u.a); }
    static float4 toGamma(float4 c) { float4 u = unpremul(c); return float4(toGamma(u.rgb) * u.a, u.a); }
    static float3 saturateColor(float3 c, float k) { return mix(float3(luma(c)), c, k); }
    static float3 contrastAround(float3 c, float k, float pivot) { return (c - pivot) * k + pivot; }
    // Hue, saturation and value or lightness: the formulas as textbooks have them. Hue goes once around from 0 to 1.
    static float3 rgb2hsv(float3 c) {
      float hi = max3(c.r, c.g, c.b), d = hi - min3(c.r, c.g, c.b), k = 1.0 / (d + 1e-10);
      float h = hi == c.r ? (c.g - c.b) * k + (c.g < c.b ? 6.0 : 0.0) : (hi == c.g ? (c.b - c.r) * k + 2.0 : (c.r - c.g) * k + 4.0);
      return float3(h / 6.0, d / (hi + 1e-10), hi);
    }
    static float3 hsv2rgb(float3 c) { float3 k = fract(c.x + float3(5.0, 3.0, 1.0) / 6.0) * 6.0; return c.z * (1.0 - c.y * clamp(min(k, 4.0 - k), 0.0, 1.0)); }
    static float3 rgb2hsl(float3 c) {
      float hi = max3(c.r, c.g, c.b), lo = min3(c.r, c.g, c.b), l = (hi + lo) * 0.5, d = hi - lo;
      if (d < 1e-6) return float3(0.0, 0.0, l);
      float s = l > 0.5 ? d / (2.0 - hi - lo) : d / (hi + lo);
      float h = hi == c.r ? (c.g - c.b) / d + (c.g < c.b ? 6.0 : 0.0) : (hi == c.g ? (c.b - c.r) / d + 2.0 : (c.r - c.g) / d + 4.0);
      return float3(h / 6.0, s, l);
    }
    static float3 hsl2rgb(float3 c) { float3 k = fmod(c.x * 12.0 + float3(0.0, 8.0, 4.0), 12.0); return c.z - c.y * min(c.z, 1.0 - c.z) * clamp(min(k - 3.0, 9.0 - k), -1.0, 1.0); }
    static float3 rgb2yiq(float3 c) { return float3(dot(c, float3(0.299, 0.587, 0.114)), dot(c, float3(0.596, -0.274, -0.322)), dot(c, float3(0.211, -0.523, 0.312))); }
    static float3 yiq2rgb(float3 c) { return float3(c.x + 0.956 * c.y + 0.621 * c.z, c.x - 0.272 * c.y - 0.647 * c.z, c.x - 1.106 * c.y + 1.703 * c.z); }
    // Oklab, by Björn Ottosson: an even-looking color space for mixing and shifting hues. Takes and gives gamma-encoded colors.
    static float3 rgb2oklab(float3 g) {
      float3 c = toLinear(g);
      float3 m = pow(max(float3(dot(c, float3(0.4122214708, 0.5363325363, 0.0514459929)), dot(c, float3(0.2119034982, 0.6806995451, 0.1073969566)), dot(c, float3(0.0883024619, 0.2817188376, 0.6299787005))), 0.0), 1.0 / 3.0);
      return float3(dot(m, float3(0.2104542553, 0.7936177850, -0.0040720468)), dot(m, float3(1.9779984951, -2.4285922050, 0.4505937099)), dot(m, float3(0.0259040371, 0.7827717662, -0.8086757660)));
    }
    static float3 oklab2rgb(float3 c) {
      float3 m = float3(c.x + 0.3963377774 * c.y + 0.2158037573 * c.z, c.x - 0.1055613458 * c.y - 0.0638541728 * c.z, c.x - 0.0894841775 * c.y - 1.2914855480 * c.z);
      m = m * m * m;
      return toGamma(float3(dot(m, float3(4.0767416621, -3.3077115913, 0.2309699292)), dot(m, float3(-1.2684380046, 2.6097574011, -0.3413193965)), dot(m, float3(-0.0041960863, -0.7034186147, 1.7076147010))));
    }
    static float3 hueShift(float3 c, float radians) { float3 l = rgb2oklab(c); float s = sin(radians), k = cos(radians); return oklab2rgb(float3(l.x, l.y * k - l.z * s, l.y * s + l.z * k)); }
    static float3 mixColor(float3 a, float3 b, float k) { return oklab2rgb(mix(rgb2oklab(a), rgb2oklab(b), k)); }
    // A smooth rainbow: t 0..1 goes once around. (One of Inigo Quilez' cosine palettes, MIT license: see THIRD-PARTY.txt.)
    static float3 rainbow(float t) { return 0.5 + 0.5 * cos(TAU * (t + float3(0.0, 0.3333, 0.6667))); }

    // ---- random numbers and noise (0..1 unless said otherwise)
    // hash11 to hash33 are David Hoskins' “Hash without Sine” (MIT license): see Resources/THIRD-PARTY.txt.
    static float hash11(float p) { p = fract(p * 0.1031); p *= p + 33.33; p *= p + p; return fract(p); }
    static float hash12(float2 p) { float3 q = fract(float3(p.xyx) * 0.1031); q += dot(q, q.yzx + 33.33); return fract((q.x + q.y) * q.z); }
    static float hash13(float3 p) { p = fract(p * 0.1031); p += dot(p, p.zyx + 31.32); return fract((p.x + p.y) * p.z); }
    static float2 hash21(float p) { float3 q = fract(float3(p) * float3(0.1031, 0.1030, 0.0973)); q += dot(q, q.yzx + 33.33); return fract((q.xx + q.yz) * q.zy); }
    static float2 hash22(float2 p) { float3 q = fract(float3(p.xyx) * float3(0.1031, 0.1030, 0.0973)); q += dot(q, q.yzx + 33.33); return fract((q.xx + q.yz) * q.zy); }
    static float2 hash23(float3 p) { p = fract(p * float3(0.1031, 0.1030, 0.0973)); p += dot(p, p.yzx + 33.33); return fract((p.xx + p.yz) * p.zy); }
    static float3 hash31(float p) { float3 q = fract(float3(p) * float3(0.1031, 0.1030, 0.0973)); q += dot(q, q.yzx + 33.33); return fract((q.xxy + q.yzz) * q.zyx); }
    static float3 hash32(float2 p) { float3 q = fract(float3(p.xyx) * float3(0.1031, 0.1030, 0.0973)); q += dot(q, q.yxz + 33.33); return fract((q.xxy + q.yzz) * q.zyx); }
    static float3 hash33(float3 p) { p = fract(p * float3(0.1031, 0.1030, 0.0973)); p += dot(p, p.yxz + 33.33); return fract((p.xxy + p.yxx) * p.zyx); }
    // Value noise, smooth, one feature per unit.
    static float vnoise(float2 p) {
      float2 i = floor(p), f = fract(p); f = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
      return mix(mix(hash12(i), hash12(i + float2(1, 0)), f.x), mix(hash12(i + float2(0, 1)), hash12(i + float2(1, 1)), f.x), f.y);
    }
    static float vnoise(float3 p) {
      float3 i = floor(p), f = fract(p); f = f * f * (3.0 - 2.0 * f);
      float a = mix(mix(hash13(i), hash13(i + float3(1, 0, 0)), f.x), mix(hash13(i + float3(0, 1, 0)), hash13(i + float3(1, 1, 0)), f.x), f.y);
      float b = mix(mix(hash13(i + float3(0, 0, 1)), hash13(i + float3(1, 0, 1)), f.x), mix(hash13(i + float3(0, 1, 1)), hash13(i + float3(1, 1, 1)), f.x), f.y);
      return mix(a, b, f.z);
    }
    // Layered noise: clouds, smoke, paper. Around 0.5.
    static float fbm(float2 p, int octaves) { float s = 0.0, a = 0.5, n = 0.0; float2x2 m = float2x2(0.8, 0.6, -0.6, 0.8); for (int i = 0; i < min(octaves, 24); i++) { s += a * vnoise(p); n += a; p = m * p * 2.03 + 17.3; a *= 0.5; } return s / n; }
    static float fbm(float3 p, int octaves) { float s = 0.0, a = 0.5, n = 0.0; for (int i = 0; i < min(octaves, 24); i++) { s += a * vnoise(p); n += a; p = p * 2.03 + float3(17.3, 3.1, 0.7); a *= 0.5; } return s / n; }
    // Two independent noises, -1..1: for pushing coordinates around.
    static float2 noise2(float3 p) { return float2(vnoise(p), vnoise(p + float3(41.7, 19.3, 7.1))) * 2.0 - 1.0; }
    // Cells (Steven Worley's noise, 1996): x distance to the nearest point, y to the second nearest, zw the nearest cell's id.
    static float4 cells(float2 p, float jitter) {
      float2 i = floor(p), f = fract(p); float a = 8.0, b = 8.0; float2 id = float2(0.0);
      for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
        float2 g = float2(x, y), o = hash22(i + g) * jitter + 0.5 * (1.0 - jitter); float d = length(g + o - f);
        if (d < a) { b = a; a = d; id = i + g; } else if (d < b) b = d;
      }
      return float4(a, b, id);
    }
    // An ordered 8x8 dither threshold for whole pixel coordinates (Bayer's pattern).
    static float bayer8(float2 p) {
      uint2 q = uint2(int2(floor(p)) & 7); uint x = q.x ^ q.y, v = 0;
      v |= ((x & 1) << 5) | ((q.y & 1) << 4) | ((x & 2) << 2) | ((q.y & 2) << 1) | ((x & 4) >> 1) | ((q.y & 4) >> 2);
      return (float(v) + 0.5) / 64.0;
    }

    // ---- shapes (distance to the edge: negative inside) and moves
    // sdBox, sdSegment, sdStar and sdHeart follow Inigo Quilez' distance functions (MIT license): see Resources/THIRD-PARTY.txt.
    static float2x2 rot(float a) { float s = sin(a), c = cos(a); return float2x2(c, s, -s, c); }
    static float2 turn(float2 p, float a) { float s = sin(a), c = cos(a); return float2(p.x * c - p.y * s, p.x * s + p.y * c); }
    static float sdBox(float2 p, float2 b, float r) { float2 q = abs(p) - b + r; return min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - r; }
    static float sdSegment(float2 p, float2 a, float2 b) { float2 q = p - a, d = b - a; return length(q - d * clamp(dot(q, d) / max(dot(d, d), 1e-9), 0.0, 1.0)); }
    static float sdStar(float2 p, float r, int n, float m) {
      float an = PI / float(n), en = PI / mix(float(n), 2.0, clamp(m, 0.0, 1.0)); float2 acs = float2(cos(an), sin(an)), ecs = float2(cos(en), sin(en));
      float bn = fmod(atan2(p.x, -p.y) + TAU * 4.0, 2.0 * an) - an; p = length(p) * float2(cos(bn), abs(sin(bn)));
      p -= r * acs; p += ecs * clamp(-dot(p, ecs), 0.0, r * acs.y / ecs.y); return length(p) * sign(p.x);
    }
    static float sdHeart(float2 p) { // about 1 high, point at (0, 0.5), y down
      p = float2(abs(p.x), 0.5 - p.y) ;
      if (p.y + p.x > 1.0) return length(p - float2(0.25, 0.75)) - 0.35355339;
      float2 a = p - float2(0.0, 1.0), b = p - 0.5 * max(p.x + p.y, 0.0); return sqrt(min(dot(a, a), dot(b, b))) * sign(p.x - p.y);
    }
    // A crisp but smooth edge for a distance in pixels.
    static float edge(float d) { return clamp(0.5 - d, 0.0, 1.0); }
    static float remap(float x, float a, float b, float c, float d) { return c + (d - c) * clamp((x - a) / (b - a), 0.0, 1.0); }
    static float easeInOut(float x) { x = clamp(x, 0.0, 1.0); return x * x * (3.0 - 2.0 * x); }

    // ---- blending two colors (b below, s on top)
    static float3 blendScreen(float3 b, float3 s) { return 1.0 - (1.0 - b) * (1.0 - s); }
    static float3 blendMultiply(float3 b, float3 s) { return b * s; }
    static float3 blendOverlay(float3 b, float3 s) { return select(1.0 - 2.0 * (1.0 - b) * (1.0 - s), 2.0 * b * s, b < 0.5); }
    static float3 blendHardLight(float3 b, float3 s) { return blendOverlay(s, b); }
    static float3 blendSoftLight(float3 b, float3 s) { float3 d = select(sqrt(max(b, 0.0)), ((16.0 * b - 12.0) * b + 4.0) * b, b <= 0.25); return select(b + (2.0 * s - 1.0) * (d - b), b - (1.0 - 2.0 * s) * b * (1.0 - b), s <= 0.5); }
    static float3 blendDodge(float3 b, float3 s) { return min(b / max(1.0 - s, 1e-4), 1.0); }
    static float3 blendBurn(float3 b, float3 s) { return 1.0 - min((1.0 - b) / max(s, 1e-4), 1.0); }

    // What a shader returns for a picture of halves. Left to itself the GPU cuts numbers off when it stores them, and every step would
    // make the picture a little darker.
    struct Rounded {
      half4 color [[color(0)]];
      Rounded(float4 c) : color(half4(c)) {}
      Rounded(float c) : color(half4(half(c))) {}
    };

    vertex VOut vs_full(uint id [[vertex_id]]) {
      VOut o; float2 p = float2((id << 1) & 2, id & 2);
      o.position = float4(p.x * 2.0 - 1.0, 1.0 - p.y * 2.0, 0.0, 1.0); o.uv = p; return o;
    }
    """

    /// The entry point of one shader step.
    static func entry(_ index: Int, _ function: String) -> String {
        """

        fragment Rounded step_\(index)(VOut in [[stage_in]], constant EngineU& u [[buffer(0)]], constant float4* raw [[buffer(1)]],
            texture2d<float> srcT [[texture(0)]], texture2d<float> prevT [[texture(1)]], texture2d<float> lastT [[texture(2)]], texture2d<float> beforeT [[texture(3)]],
            texture2d<float> toT [[texture(4)]], texture2d<float> curvesT [[texture(5)]], texture3d<float> lutT [[texture(6)]], texture2d<float> maskT [[texture(7)]],
            array<texture2d<float>, 8> passT [[texture(8)]], array<texture2d<float>, 8> auxT [[texture(16)]], array<texture2d<float>, 8> echoT [[texture(24)]]) {
          FX fx;
          fx.padO = u.pad.xy; fx.padS = u.pad.zw; fx.uv = (in.uv - u.pad.xy) / u.pad.zw; fx.size = u.size.xy; fx.pos = fx.uv * fx.size; fx.px = u.size.z; fx.aspect = u.size.w;
          fx.time = u.clock.x; fx.frame = u.clock.y; fx.fps = u.clock.z; fx.duration = u.clock.w; fx.progress = u.state.x; fx.seed = u.state.y; fx.iter = int(u.state.z); fx.iters = int(u.state.w);
          fx.margin = u.end.z > 0.5; fx.curveRows = u.extra.x; fx.lutSize = u.extra.y; fx.loud = u.extra.w; fx.beat = u.beat.x; fx.beats = u.beat.w; fx.shutter = u.beat.z; fx.whole = u.frame.xy; fx.middle = u.frame.zw; fx.part = u.part; fx.shown = u.shown; fx.assets = int(u.room.w);
          fx.srcT = srcT; fx.prevT = prevT; fx.lastT = lastT; fx.beforeT = beforeT; fx.toT = toT; fx.curvesT = curvesT; fx.lutT = lutT; fx.passT = passT; fx.auxT = auxT; fx.echoT = echoT;
          P p = loadP(raw);
          float4 c = \(function)(fx, p);
          c = select(c, float4(0.0), isnan(c) || isinf(c));
          if (u.end.x > 0.5) {
            // Light that would reach past the room it has fades out instead of being cut off.
            if (u.room.z > 0.5) { float2 e = min(in.uv, 1.0 - in.uv) * u.room.xy - u.beat.y; c *= smoothstep(0.0, u.room.z, min(e.x, e.y)); }
            float k = u.end.y;
            if (u.end.w > 0.5) k *= maskT.sample(smpZero, in.uv).r;
            if (k < 0.9999) c = mix(srcT.sample(smpClamp, in.uv), c, k);
          }
          return c;
        }
        """
    }
}
