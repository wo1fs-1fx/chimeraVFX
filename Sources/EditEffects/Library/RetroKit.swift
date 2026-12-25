import EditCore
import Foundation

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

    /// Big square dots on a grid that doesn't fit the pixels of this render: each is drawn as far as it covers a pixel. Drawn whole or not at all,
    /// some would come out wider than others, and a pattern of them would show stripes and checks that aren't there.
    static let dots = """
    static float2 covered(float2 at, float2 from, float2 to) { return clamp(min(at + 0.5, to) - max(at - 0.5, from), 0.0, 1.0); }

    """

    /// The way through a home video recorder, for effects whose first step picks the picture for every scan line. Goes with `RetroKit.video`.
    static let tape = """
    // Color has a tenth of the detail of the brightness. The recorder smears it to the right, and a comb filter mixes neighboring lines.
    // Gives Y, I, Q and alpha.
    static float4 tapeColor(FX fx, float bleed) {
      float s = mix(2.0, 34.0, bleed) * fx.px, l = LINE * fx.px, n = 0.0; float4 c = 0.0;
      for (int i = 0; i < 26; i++) {
        float d = mix(-1.5, 2.9, (float(i) + 0.5) / 26.0), w = exp(-0.5 * d * d / (d < 0.0 ? 0.36 : 1.3));
        float4 t = fx.pass(0, (fx.pos - float2(d * s, i % 2 == 0 ? l : -l)) / fx.size);
        c += float4(rgb2yiq(t.rgb), t.a) * w; n += w;
      }
      return c / n;
    }
    // Brightness: a soft low-pass, sharpened again by the recorder, which leaves a rim before and a ringing after every edge. Gives Y and alpha.
    static float4 tapeLight(FX fx, float softness) {
      float s = mix(0.7, 6.5, softness) * fx.px, peak = mix(0.5, 0.35, softness), n = 0.0, v = 0.0, a = 0.0, an = 0.0;
      for (int i = 0; i < 22; i++) {
        float d = -2.6 + float(i) * 0.5, g = exp(-0.5 * d * d), w = g * (1.0 + peak) - peak * exp(-0.095 * d * d) * 0.435;
        if (d > 0.0) w += 0.30 * exp(-d / 2.4) * cos(1.7 * d + 0.24);
        float4 t = fx.pass(0, float2((fx.pos.x - d * s) / fx.size.x, fx.uv.y));
        v += dot(t.rgb, float3(0.299, 0.587, 0.114)) * w; n += w; a += t.a * g; an += g;
      }
      return float4(v / n, a / an, 0.0, 1.0);
    }
    // Tape noise: x for the brightness, long and thin; yz for the color, slower and in smears. Around 0.
    static float3 tapeNoise(float x, float line, float n) {
      float grit = (along(x / 3.4, line, n) - 0.5) * 0.55 + (along(x / 9.0, line, n + 31.0) - 0.5) * 0.5 + (along(x / 70.0, line, n + 57.0) - 0.5) * 0.25;
      float2 r = hash21(n) * 90.0, smear = float2(vnoise(float2(x / 110.0, line / 3.2) + r), vnoise(float2(x / 110.0, line / 3.2) - r)) - 0.5;
      smear += 0.6 * float2(along(x / 45.0, floor(line * 0.5), n + 12.0) - 0.5, along(x / 45.0, floor(line * 0.5), n + 14.0) - 0.5);
      return float3(grit, smear);
    }
    // From the lines of the step before (Y, I, Q, alpha) to a picture, with a faint ghost. Tape never gets quite black or quite white;
    // its shadows lean to violet and its lights to cream.
    static float4 tapeScreen(FX fx, float saturation) {
      float2 l = float2(0.0, 0.5 * LINE * fx.px / fx.size.y);
      float4 c = (fx.prev(fx.uv - l) + fx.prev() * 1.4 + fx.prev(fx.uv + l)) / 3.4;
      c.x += (fx.prev(fx.uv - float2(30.0, 0.0) * fx.unit()).x - c.x) * 0.05;
      float a = saturate(c.w); float3 v = max(yiq2rgb(float3(c.x, c.yz * saturation)), 0.0);
      return float4(a * float3(0.034, 0.028, 0.050) + v * float3(0.955, 0.945, 0.915), a);
    }
    """

    /// On-screen text made of blocks, like the character chip of a recorder draws it. Goes with `RetroKit.letters`.
    static let letters = """
    static float4 letterBlock(FX fx, int i, float2 cell, float2 o, float d) {
      float2 c = (cell + 0.5) * d + o, e = float2(0.25, -0.25) * d;
      return 0.25 * (fx.aux(i, (c + e.xx) / fx.size) + fx.aux(i, (c + e.xy) / fx.size) + fx.aux(i, (c + e.yx) / fx.size) + fx.aux(i, (c + e.yy) / fx.size));
    }
    // On words and cut-outs the text would float in the air: with room around the picture, all of its corners have to be filled.
    static bool roomy(FX fx) { return !fx.margin || min(min(fx.src(float2(0.05)).a, fx.src(float2(0.95, 0.05)).a), min(fx.src(float2(0.05, 0.95)).a, fx.src(float2(0.95)).a)) > 0.9; }
    // How large the letters' reference pixels are: smaller in a narrow picture, so that all of them fit side by side.
    static float letterPx(FX fx) { return min(fx.px, fx.size.x / 800.0); }
    // Draws text `i` with a dark outline over `under`. `m` is how far it sits from the picture's edges (0..1), so that the blocks line up
    // with it in every corner. Where blocks would be finer than pixels the text stays smooth.
    static float4 letters(FX fx, int i, float2 m, float block, float4 under) {
      if (!roomy(fx)) return under;
      float d = block * letterPx(fx); float2 e = d / fx.size, o = select(m, 1.0 - m, fx.uv > 0.5) * fx.size, cell = floor((fx.pos - o) / d);
      bool fine = d < 1.8; float2 at = fine ? fx.uv : ((cell + 0.5) * d + o) / fx.size;
      float4 t = fine ? fx.aux(i, fx.uv) : letterBlock(fx, i, cell, o, d); float ink = fine ? t.a : smoothstep(0.42, 0.52, t.a), rim = ink;
      for (int k = 0; k < 8; k++) { float2 q = turn(float2(1.0, 0.0), float(k) * PI / 4.0); rim = max(rim, smoothstep(0.4, 0.6, fx.aux(i, at + e * sign(round(q * 2.0))).a)); }
      return over(premul(plain(t), ink), over(float4(0.0, 0.0, 0.0, rim * 0.7), under));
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
        EffectMemory.hold(max(0.5, rate), time)
    }

    /// A line of on-screen text. A letter is 12 blocks wide and 20 high; a block is `block` reference pixels.
    /// - Parameter over: where the line below it sits.
    static func letters(_ text: String, _ x: Double, _ y: Double, over: Double? = nil, anchor: Vec2 = Vec2(0, 0), block: Double = 4, color: RGBA = RGBA("#EDF2FF")!) -> EffectAsset.Line {
        var l = EffectAsset.Line(text, at: Vec2(x, y), anchor: anchor, size: 20 * block, color: color, font: "Menlo", weight: 700, tracking: -0.04 * block)
        l.made = 800
        l.over = over
        return l
    }

    /// 0:12:34
    static func counter(_ seconds: Double) -> String {
        let s = max(0, Int(seconds))
        return String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
    }

    /// A time of day as someone typed it ("PM 4:28", "23:59:50"), some seconds later. Text without a time stays as it is.
    static func later(_ text: String, _ seconds: Double) -> String {
        guard let r = text.range(of: #"\d+(:\d\d)+"#, options: .regularExpression) else { return text }
        let parts = text[r].split(separator: ":"), long = parts.count > 2
        let h = Int(parts[0]) ?? 0, m = Int(parts[1]) ?? 0, s = long ? Int(parts[2]) ?? 0 : 0
        let all = h * 3600 + m * 60 + s + max(0, Int(seconds))
        let hour = String(all / 3600 % 24), padded = parts[0].count > 1 && hour.count < 2 ? "0" + hour : hour
        return text.replacingCharacters(in: r, with: padded + String(format: ":%02d", all / 60 % 60) + (long ? String(format: ":%02d", all % 60) : ""))
    }

    /// True for the first part of every second, for signs that blink.
    static func blinks(_ clock: Double) -> Bool { clock - clock.rounded(.down) < 0.6 }
}
