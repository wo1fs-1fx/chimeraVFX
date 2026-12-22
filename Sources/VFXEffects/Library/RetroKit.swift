import VFXCore

/// What the tape, television and film effects share.
enum RetroKit {
    /// Tape and television. Measured in scan lines, 480 to a 1080-line picture, and in reference pixels along them.
    static let video = """
    constant float LINE = 2.25;

    // Counts television fields, 60 a second, without growing too large for the noise functions.
    static float field(FX fx) { return fmod(floor(fx.time * 60.0 + 0.01), 1979.0) + fract(fx.seed * 0.0137) * 7.0; }
    // Smooth noise along a scan line, new for every line and every `n`.
    static float along(float x, float line, float n) {
      float i = floor(x), f = fract(x); f = f * f * (3.0 - 2.0 * f);
      return mix(hash13(float3(i, line, n)), hash13(float3(i + 1.0, line, n)), f);
    }
    // What a tape machine shows where it finds no signal: dashes with a hard start and a fading tail, more of them the more is lost (0..1).
    static float dashes(float x, float line, float n, float lost) {
      float v = 0.0, len = 150.0;
      for (int i = 0; i < 4; i++) {
        float2 s = float2(line, n + float(i) * 3.1); float c = x / len + hash12(s) * 97.0; float2 h = hash22(float2(floor(c), s.x * 1.7 + s.y * 13.0));
        v = max(v, step(1.0 - lost * (0.10 + 0.13 * float(i)), h.x) * (0.45 + 0.65 * h.y) * exp(-fract(c) * 3.0));
        len *= 0.42;
      }
      return v;
    }
    """

    /// On-screen text made of blocks, like the character chip of a recorder draws it. Goes with `RetroKit.letters`.
    static let letters = """
    static float letterBlock(FX fx, int i, float2 cell, float2 o, float d) {
      float2 c = (cell + 0.5) * d + o, e = float2(0.25, -0.25) * d;
      float a = fx.aux(i, (c + e.xx) / fx.size).a + fx.aux(i, (c + e.xy) / fx.size).a + fx.aux(i, (c + e.yx) / fx.size).a + fx.aux(i, (c + e.yy) / fx.size).a;
      return smoothstep(0.42, 0.52, a * 0.25);
    }
    // x: the letters, y: the letters with a dark outline. `m` is how far the text sits from the picture's edges (0..1), so that the blocks
    // line up with it in every corner. Where blocks would be finer than pixels the text stays smooth.
    static float2 letters(FX fx, int i, float2 m, float block) {
      float d = block * fx.px; float2 e = d / fx.size, o = select(m, 1.0 - m, fx.uv > 0.5) * fx.size, cell = floor((fx.pos - o) / d);
      bool fine = d < 1.8; float2 at = fine ? fx.uv : ((cell + 0.5) * d + o) / fx.size;
      float ink = fine ? fx.aux(i, fx.uv).a : letterBlock(fx, i, cell, o, d), rim = ink;
      for (int k = 0; k < 8; k++) { float2 q = turn(float2(1.0, 0.0), float(k) * PI / 4.0); rim = max(rim, smoothstep(0.4, 0.6, fx.aux(i, at + e * sign(round(q * 2.0))).a)); }
      return float2(ink, rim);
    }
    """

    /// Film: grain, dirt and an unsteady gate. Measured in reference pixels; `n` is the number of the film frame.
    static let film = """
    static float filmFrame(FX fx, float rate) { return fmod(floor(fx.time * rate + 0.01), 983.0) + fract(fx.seed * 0.0137) * 11.0; }

    // Grain: soft clumps of dye at random places instead of single pixels. `p` counts in grains; about -1..1 around 0.
    static float3 clumps(float2 p, float n) {
      float2 i = floor(p), f = p - i; float3 s = 0.0;
      for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
        float2 g = float2(x, y); float3 h = hash33(float3(i + g, n)), k = hash33(float3(i + g, n + 57.3)); float2 d = g + h.xy - f;
        s += (k - 0.5) * exp(-3.2 * dot(d, d));
      }
      return s * 2.4;
    }
    // Rough grain has larger clumps in it. `size` is one grain in reference pixels; finer than a pixel it gets fainter instead of turning into noise.
    static float3 grain(FX fx, float size, float rough, float n) {
      float cell = max(size * fx.px, 1.0); float2 p = fx.pos / cell;
      float3 fine = clumps(p, n), coarse = clumps(p * 0.41 + 37.0, n + 11.0);
      return mix(fine, fine * 0.75 + coarse * 0.95, rough) * sqrt(size * fx.px / cell);
    }
    // Film shows its grain in the middle tones, hardly in deep black or clean white.
    static float grainy(float l) { return 0.20 + 0.80 * smoothstep(0.0, 0.32, l) * smoothstep(1.05, 0.45, l); }

    // Dirt on one film frame, 0..1. Specks are ragged crumbs; they sit in cells, one or none in each, most of them tiny.
    static float speck(FX fx, float n, float cell, float chance, float size) {
      float2 q = fx.pos / fx.px, id = floor(q / cell), f = q - (id + 0.5) * cell; float3 h = hash33(float3(id, n)), k = hash33(float3(id, n + 31.7));
      if (h.x > chance) return 0.0;
      float r = size * mix(0.7, 4.2, k.x * k.x * k.x), aa = max(0.7, 0.7 / fx.px) / r; float2 d = f - (k.yz - 0.5) * (cell - 11.0 * size), e = turn(d, h.y * TAU); e.x *= mix(1.0, 0.45, h.z);
      float ragged = 0.6 * vnoise(d * 0.55 / size + h.yz * 91.0) + 0.4 * vnoise(d * 1.5 / size + h.zy * 57.0);
      return smoothstep(1.0 + aa, 1.0 - aa, length(e) / r + (ragged - 0.45) * 1.7) * (0.55 + 0.45 * k.z);
    }
    // A curled hair, or a fiber of lint.
    static float hair(FX fx, float n, float chance, float size) {
      float3 h = hash31(n * 1.31 + 5.0), k = hash31(n * 2.17 + 9.0); if (h.x > chance) return 0.0;
      float2 q = (fx.pos - fx.size * h.yz) / fx.px; float r = size * mix(12.0, 60.0, k.x * k.x), start = k.y * TAU, open = mix(1.0, 4.2, k.z);
      q += r * float2(cos(start), sin(start)); float a = atan2(q.y, q.x) - start; a -= TAU * round(a / TAU);
      float curl = (0.24 * sin(a * (1.6 + h.y) + h.z * 9.0) + 0.09 * sin(a * (4.0 + 2.0 * h.z) + h.y * 9.0) + 0.02 * sin(a * 13.0 + k.x * 9.0)) * r;
      float w = 0.20 * size, aa = max(0.6, 0.6 / fx.px);
      return smoothstep(w + aa, max(w - aa, 0.0), abs(length(q) - r - curl)) * smoothstep(open * 0.5, open * 0.5 - 0.08, abs(a)) * 0.9;
    }
    // Scratches run along the film, so they stand in the picture for a while and tremble. x: light ones, y: dark ones.
    static float2 scratches(FX fx, float much, float size, float n) {
      float2 q = fx.pos / fx.px, s = 0.0; float wide = fx.size.x / fx.px, t = fx.time, own = fract(fx.seed * 0.0137) * 50.0;
      for (int i = 0; i < 7; i++) {
        float f = float(i), life = 0.4 + 0.45 * f, turn_ = floor(t / life + 0.37 * f); float3 h = hash33(float3(f, turn_, 3.0 + own)); if (h.x > much) continue;
        float x = h.y * wide + (vnoise(float2(t * 0.8, f * 7.0)) - 0.5) * 50.0 + (vnoise(float2(q.y * 0.005 + n * 5.0, f)) - 0.5) * 4.0, w = 0.30 + 0.45 * size * h.z * h.z, aa = max(0.6, 0.6 / fx.px);
        // Broken where the film didn't touch, and rarely alone: a hairline runs beside it.
        float run = q.y + n * 700.0, broken = smoothstep(0.30, 0.62, vnoise(float2(run * 0.0035, f + turn_))) * (0.45 + 0.55 * smoothstep(0.2, 0.6, vnoise(float2(run * 0.05, f + 20.0))));
        float d = abs(q.x - x), e = abs(q.x - x - 3.0 * size * (h.z - 0.3)), v = max(smoothstep(w + aa, max(w - aa, 0.0), d), 0.4 * smoothstep(0.25 + aa, 0.0, e)) * broken * (0.35 + 0.6 * fract(h.z * 7.0));
        if (fract(h.y * 17.0) < 0.6) s.x = max(s.x, v); else s.y = max(s.y, v);
      }
      return s;
    }
    // Where the picture sits in the gate: it sways slowly and shivers from frame to frame. In reference pixels.
    static float2 weave(FX fx, float n) { float t = fx.time; return (float2(vnoise(float2(t * 1.1, 1.0)), vnoise(float2(t * 1.4, 9.0))) - 0.5) * 9.0 + (hash21(n) - 0.5) * float2(1.6, 2.4); }
    """

    /// The moment a film frame was taken, in seconds from now: holds the picture at `rate` frames a second.
    static func hold(_ rate: Double, _ time: Double) -> Double {
        let r = max(0.5, rate)
        return (time * r + 0.01).rounded(.down) / r - time
    }

    /// A line of on-screen text. A letter is 12 blocks wide and 20 high; a block is `block` reference pixels.
    static func letters(_ text: String, _ x: Double, _ y: Double, anchor: Vec2 = Vec2(0, 0), block: Double = 4, color: RGBA = .white) -> EffectAsset.Line {
        .init(text, at: Vec2(x, y), anchor: anchor, size: 20 * block, color: color, font: "Menlo", weight: 700, tracking: -0.04 * block)
    }

    /// 0:12:34
    static func counter(_ seconds: Double) -> String {
        let s = max(0, Int(seconds))
        return String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
    }

    /// True for the first part of every second, for signs that blink.
    static func blinks(_ clock: Double) -> Bool { clock - clock.rounded(.down) < 0.6 }
}
