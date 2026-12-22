import VFXCore

enum TrippyEffects {
    static let all: [EffectDef] = [kaleidoscope, mandala, fractalMirror, infiniteZoom, tunnel, vertigo, doubleVision, breathing, closedEyes, thirdEye]

    /// Shared by the trippy effects.
    static let kit = """
    // How hard the music hits right now: a push on each beat marker that dies away, and some of the loudness.
    static float hit(FX fx) { return max(exp(-fx.beat * 5.0) * smoothstep(-0.04, 0.05, fx.beat), fx.loud * fx.loud * 0.7); }

    """

    /// The picture at 1/2, 1/4, 1/8 and 1/16 size, for effects that show it from far away: small copies would sparkle without them.
    /// They have to be the first steps.
    static let smaller: [Pass] = [.run("smaller", scale: 0.5), .run("smaller", scale: 0.25), .run("smaller", scale: 0.125), .run("smaller", scale: 0.0625)]
    static let far = """
    float4 smaller(FX fx, P p) { return fx.prev(); }
    // The picture, mirrored beyond its edges, where `shrink` of its pixels fall on one here.
    static float4 far(FX fx, float2 uv, float shrink) {
      float2 q = fx.wrap(uv, 2); float l = clamp(log2(max(shrink, 1.0)), 0.0, 4.0);
      if (l < 1.0) return mix(fx.src(q, 1), fx.pass(0, q), l);
      if (l < 2.0) return mix(fx.pass(0, q), fx.pass(1, q), l - 1.0);
      if (l < 3.0) return mix(fx.pass(1, q), fx.pass(2, q), l - 2.0);
      return mix(fx.pass(2, q), fx.pass(3, q), l - 3.0);
    }

    """

    static let hexagons = """
    // From the nearest middle of a floor of hexagons that are 1 wide.
    static float2 hexagon(float2 q) {
      float2 s = float2(1.0, 1.7320508), a = q - s * round(q / s), b = q - s * (floor(q / s) + 0.5);
      return dot(a, a) < dot(b, b) ? a : b;
    }

    """
}
