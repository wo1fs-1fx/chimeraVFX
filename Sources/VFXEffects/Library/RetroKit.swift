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
