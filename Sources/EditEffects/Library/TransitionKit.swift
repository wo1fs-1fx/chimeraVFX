import EditCore

/// What transitions share: settings with the same meaning everywhere, and shader helpers.
enum TransitionKit {
    static func direction(_ def: Double, _ help: String = "Which way it goes: 0 right, 90 down, 180 left, -90 up") -> ParamSpec { .angle("angle", "Direction", def, help) }
    static func motionBlur(_ def: Double = 100) -> ParamSpec { .percent("blur", "Motion Blur", def, 0...400, "Smears fast movement as a camera does; 100 is natural") }
    static func backdrop(_ hex: String = "#0D0C12") -> ParamSpec { .color("backdrop", "Backdrop", hex, "Behind the pictures while they move; make it see-through to show the clips below") }
    static func center(_ help: String = "The point everything happens around") -> ParamSpec { .spot("center", "Center", 50, 50, help) }

    /// Every transition starts from this.
    static let shader = """
    // Progress kept between 0 and 1: springy easing runs past both ends.
    static float within(FX fx) { return clamp(fx.progress, 0.0, 1.0); }
    // 0 at both ends, 1 in the middle.
    static float hump(float p) { p = clamp(p, 0.0, 1.0); return 4.0 * p * (1.0 - p); }
    // Slower at the ends and faster in the middle (k 1 changes nothing), and how fast that is. Goes on smoothly past 0 and 1.
    static float accent(float p, float k) { float q = p < 0.5 ? p : 1.0 - p, v = 0.5 * pow(abs(2.0 * q), k) * sign(q); return p < 0.5 ? v : 1.0 - v; }
    static float accentSpeed(float p, float k) { p = clamp(p, 0.0, 1.0); return k * pow(max(2.0 * min(p, 1.0 - p), 1e-4), k - 1.0); }
    // How much of the way passes while the shutter is open. In short ones that would be most of it, which only makes fog.
    static float shutter(FX fx, float amount) { return amount * min(fx.shutter, 0.2); }
    // An even pattern, different for neighboring pixels: turns the steps between samples into fine grain. (Martin Roberts' R2 sequence.)
    static float speck(FX fx) { return fract(dot(floor(fx.pos), float2(0.7548777, 0.5698403))); }
    // Light adds up in linear values. Squares are close enough and cheap; alpha stays multiplied in.
    static float4 toLight(float4 c) { return float4(c.rgb * c.rgb / max(c.a, 1e-4), c.a); }
    static float4 fromLight(float4 c) { return float4(sqrt(max(c.rgb * c.a, 0.0)), c.a); }
    // Whether each picture (x from, y to) fills the frame, seen from its corners. Titles and "nothing" don't: they get no mirrored
    // edges and no backdrop, so what lies below stays visible.
    static float2 filled(FX fx) {
      float2 a = 1.0;
      for (int i = 0; i < 4; i++) { float2 c = float2(i & 1, i >> 1) * 0.996 + 0.002; a = min(a, float2(fx.from(c).a, fx.to(c).a)); }
      return step(0.02, a);
    }
    // Where light or color lies that hides the cut: on the picture that is there now (k: how far the second one has taken over). Where a film
    // begins or ends that is the only one, all the way.
    static float covered(FX fx, float a, float b, float k) { return fx.hasFrom() && fx.hasTo() ? mix(a, b, k) : max(a, b); }
    // The pictures beyond their edges: mirrored when they fill the frame, clear when not.
    static float4 fromFar(FX fx, float2 q, float2 full) { return fx.from(q, 2) * max(fx.inside(q), full.x); }
    static float4 toFar(FX fx, float2 q, float2 full) { return fx.to(q, 2) * max(fx.inside(q), full.y); }
    // The color behind the pictures.
    static float4 behind(float4 color, float2 full) { return premul(color) * min(full.x, full.y); }
    // The angle of a direction, clockwise from twelve o'clock. Fast math takes minus zero for the other side, which would draw a
    // line across frames of odd height.
    static float clockAngle(float2 q) { return atan2(q.x, q.y == 0.0 ? 1e-9 : -q.y); }
    // The way out of the frame in a direction, in pixels.
    static float2 travel(FX fx, float angle) {
      float2 d = float2(cos(angle), sin(angle)); if (abs(d.x) < 1e-5) d.x = 0.0; if (abs(d.y) < 1e-5) d.y = 0.0;
      return d * min(fx.size.x / max(abs(d.x), 1e-6), fx.size.y / max(abs(d.y), 1e-6));
    }
    // Joins the pictures along an edge: d is the distance to it in pixels, positive where the new one shows.
    static float4 joined(float4 a, float4 b, float d, float soft, float line, float4 color) {
      float4 c = mix(a, b, soft > 0.5 ? smoothstep(-soft, soft, d) : clamp(d + 0.5, 0.0, 1.0));
      float k = clamp(line * 0.5 - abs(d) + 0.5, 0.0, 1.0) * min(line, 1.0) * color.a, body = max(a.a, b.a);
      return mix(c, float4(color.rgb * body, body), k);
    }

    """
}
