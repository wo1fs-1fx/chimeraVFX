import EditCore

enum TrippyEffects {
    static let all: [EffectDef] = [kaleidoscope, mandala, fractalMirror, fractalDive, infiniteZoom, tunnel, blackHole, vertigo, doubleVision, breathing, closedEyes, thirdEye, echoFigures, acidWarp, melt, oilSlick, liquidLight, dreamSmear, videoFeedback, rainbowTrails, neonTrails, colorDelay, hueCycle, opArt, moire, livingPatterns, psychedelicPoster, sacredGeometry, spectrumWaves]

    /// Shared by the trippy effects.
    static let kit = """
    // How hard the music hits right now: a push on each beat marker that dies away, and some of the loudness.
    static float hit(FX fx) { return max(exp(-fx.beat * 5.0) * smoothstep(-0.04, 0.05, fx.beat), fx.loud * fx.loud * 0.7); }
    // Beyond its edges the picture goes on as in a mirror; titles and cutouts have clear room there.
    static float4 look(FX fx, float2 uv) { return fx.src(uv, fx.margin ? 0 : 2); }
    // For effects that fill the frame: a smaller clip that is a plain rectangle, not a title or a cutout, is treated like a full one and
    // the effect stays inside it. Gives 1 where there is something to draw.
    static float card(thread FX &fx) {
      if (!fx.margin) return 1.0;
      if (fx.src(float2(0.02)).a + fx.src(float2(0.98, 0.02)).a + fx.src(float2(0.02, 0.98)).a + fx.src(float2(0.98)).a < 3.5) return 1.0;
      fx.margin = false; return fx.inside(fx.uv);
    }
    // Around titles and cutouts these effects fade away towards the end of the room there.
    static float rim(FX fx, float room) { return fx.margin ? smoothstep(1.0, 0.4, length(max(max(-fx.uv, fx.uv - 1.0), 0.0) * fx.size) / (room * fx.px)) : 1.0; }
    // Titles are wide and low: figures as large as they are high would be too small.
    static float broad(FX fx) { return fx.margin ? max(0.6 * fx.aspect, 1.0) : 1.0; }

    """

    /// The picture at 1/2, 1/4, 1/8 and 1/16 size, for effects that show it from far away: small copies would sparkle without them.
    /// They have to be the first steps.
    static let smaller: [Pass] = [.run("smaller", scale: 0.5), .run("smaller", scale: 0.25), .run("smaller", scale: 0.125), .run("smaller", scale: 0.0625)]
    static let far = """
    float4 smaller(FX fx, P p) { return fx.prev(); }
    // The same where `shrink` of its pixels fall on one here.
    static float4 far(FX fx, float2 uv, float shrink) {
      float2 q = fx.margin ? uv : fx.wrap(uv, 2); float l = clamp(log2(max(shrink, 1.0)), 0.0, 4.0); int i = int(l);
      float4 c = i == 0 ? mix(fx.src(q), fx.pass(0, q), l) : mix(fx.pass(i - 1, q), fx.pass(min(i, 3), q), l - float(i));
      // The edges of a card have mixed with the clear room around it.
      return !fx.margin && fx.padO.x > 0.0 ? c / max(c.a, 0.05) : c;
    }

    """

    /// For effects that build on their own last result.
    static let loop = """
    // The last result, sampled so that going around many times doesn't blur it (a cubic curve through the pixels, in five taps, after
    // Matt Pettineo, MIT license: see THIRD-PARTY.txt).
    static float4 crisp(FX fx, float2 uv) {
      float2 x = uv * fx.size - 0.5, i = floor(x), f = x - i;
      float2 w0 = f * (f * (1.0 - 0.5 * f) - 0.5), w3 = f * f * (0.5 * f - 0.5), w = 1.0 - w0 - w3, mid = (i + 0.5 + f * (0.5 + f * (2.0 - 1.5 * f)) / w) / fx.size, a = (i - 0.5) / fx.size, b = (i + 2.5) / fx.size;
      float4 s = fx.last(mid) * w.x * w.y + (fx.last(float2(a.x, mid.y)) * w0.x + fx.last(float2(b.x, mid.y)) * w3.x) * w.y + (fx.last(float2(mid.x, a.y)) * w0.y + fx.last(float2(mid.x, b.y)) * w3.y) * w.x;
      return max(s / (w.x * w.y + (w0.x + w3.x) * w.y + (w0.y + w3.y) * w.x), 0.0);
    }
    // Trails of dark things are the trails of bright ones in the negative.
    static float4 flip(float4 c, bool dark) { return dark ? float4(c.a - c.rgb, c.a) : c; }

    """

    static let hexagons = """
    // From the nearest middle of a floor of hexagons that are 1 wide.
    static float2 hexagon(float2 q) {
      float2 s = float2(1.0, 1.7320508), a = q - s * round(q / s), b = q - s * (floor(q / s) + 0.5);
      return dot(a, a) < dot(b, b) ? a : b;
    }

    """
}
