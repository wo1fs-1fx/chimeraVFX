import Foundation
import VFXCore

/// How things move from an earlier picture to this one, found by comparing the two: first roughly over a wide area, then finer. For blur along the way things really take.
enum MotionTools {
    /// Steps 0 to 5. Effects read step 5: `xy` is how far (in reference pixels) the thing at this spot has come since the earlier picture, `zw` the way of the fastest thing that passes over it.
    static let steps: [Pass] = [
        .run("pair", scale: 0.25), .blur(scale: 0.25, input: 0) { _ in 14 }, .blur(scale: 0.125, input: 0) { _ in 64 },
        .run("seek", scale: 0.0625), .run("follow", scale: 0.125, times: { _ in 3 }), .run("reach", scale: 0.25, times: { _ in 2 }),
    ]

    /// How many frames back the earlier picture is. Footage often has fewer frames a second than the project, so it goes back far enough to never meet the same picture twice.
    static func frames(_ fps: Double) -> Double { fps < 26.5 ? 1 : (fps < 35 ? 2 : (0.0415 * fps).rounded(.up)) }

    /// Before it, an effect defines `THEN(uv)`, the earlier picture; `SPAN`, a `float2`: from when to when the shutter is open, in steps from the earlier picture (-1) to this one (0); and
    /// `LIGHT(c)`, which turns a color into the light that is added up. `smeared` gives that light.
    static let find = """
    static float framesBack(FX fx) { return fx.fps < 26.5 ? 1.0 : (fx.fps < 35.0 ? 2.0 : ceil(0.0415 * fx.fps)); }
    static float2 within(FX fx, float2 at) { return fx.margin ? at : clamp(at, 0.0, 1.0); }
    // Both pictures small, in two numbers each: brightness and warmth.
    static float2 look(float4 c) { return float2(luma(c.rgb), 0.6 * (c.r - c.b)); }
    float4 pair(FX fx, P p) {
      float2 r = fx.texel(), q = float2(r.x, -r.y);
      float4 now = 0.25 * (fx.src(fx.uv + r) + fx.src(fx.uv - r) + fx.src(fx.uv + q) + fx.src(fx.uv - q)), then = 0.25 * (THEN(fx.uv + r) + THEN(fx.uv - r) + THEN(fx.uv + q) + THEN(fx.uv - q));
      return float4(look(now), look(then));
    }
    // How many reference pixels a pixel of a step stands for. In a small picture they are large, and looking less than one of them further shows the same again.
    static float grain(FX fx, texture2d<float> t) { return fx.size.x / fx.px / (float(t.get_width()) * fx.padS.x); }
    constant float2 AROUND[9] = {{0, 0}, {0.7, 0.7}, {-0.7, 0.7}, {-0.7, -0.7}, {0.7, -0.7}, {1, 0}, {0, 1}, {-1, 0}, {0, -1}};
    // Looks for the way that explains best what is seen around here (within r) in both pictures.
    struct Way {
      FX fx; float2 best, near[9]; float low_, r, firm;
      Way(FX fx, int from, float r): fx(fx), best(0.0), low_(9.0), r(max(r, 0.8 * grain(fx, fx.passT[from]))), firm(0.0) {}
      float miss(int from, float2 v) {
        float s = 0.0; for (int j = 0; j < 5; j++) { float2 at = fx.uv + AROUND[j] * r * fx.unit(), d = fx.pass(from, at).xy - fx.pass(from, at - v * fx.unit()).zw; s += abs(d.x) + abs(d.y); }
        return 0.2 * s;
      }
      // A short way is likelier than a long one, and one that the spots around take too is likelier than one of its own.
      void test(int from, float2 v) {
        float m = miss(from, v) + 0.00004 * length(v); if (firm > 0.0) { float o = 0.0; for (int j = 0; j < 9; j++) o += min(length(v - near[j]), 9.0); m += firm * o / 81.0; } else if (any(v != 0.0)) m += 0.002;
        if (m < low_) { low_ = m; best = v; }
      }
      void neighbors(int from, texture2d<float> t, float d) { d = max(d, 1.1 * grain(fx, t)); for (int j = 0; j < 9; j++) near[j] = t.sample(smpNearest, fx.map(within(fx, fx.uv + AROUND[j] * d * fx.unit()))).xy; firm = 0.005; test(from, 0.0); for (int j = 0; j < 9; j++) test(from, near[j]); }
      void around(int from, float d) { float2 at = best; for (int j = 1; j < 9; j++) test(from, at + AROUND[j] * d); }
    };
    float4 seek(FX fx, P p) {
      Way w(fx, 2, 26.0); w.test(2, 0.0);
      for (int i = 0; i < 9; i++) for (int k = 0; k < 14; k++) w.test(2, turn(float2(10.0 + 9.0 * float(i) + 2.4 * float(i * i), 0.0), (float(k) + 0.5 * float(i & 1)) * TAU / 14.0));
      return float4(w.best, w.low_, 1.0);
    }
    float4 follow(FX fx, P p) {
      int from = fx.iter == 0 ? 2 : 1; Way w(fx, from, fx.iter == 0 ? 20.0 : 12.0); w.neighbors(from, fx.prevT, fx.iter == 0 ? 17.0 : 10.0);
      float d = fx.iter == 0 ? 24.0 : (fx.iter == 1 ? 8.0 : 3.0); w.around(from, d); w.around(from, 0.5 * d);
      return float4(w.best, w.low_, 1.0);
    }
    float4 reach(FX fx, P p) {
      if (fx.iter == 0) {
        Way w(fx, 1, 7.0); w.neighbors(1, fx.passT[4], 8.0); w.around(1, 1.5);
        float m = w.miss(1, w.best); return float4(w.best * smoothstep(0.16, 0.08, m), m, 1.0); // nothing alike: a cut, or something new
      }
      // Of the ways around, the one that is most like all others: single wrong ones vanish.
      float2 u[9], v = 0.0; float best = 1e9, d = max(13.0, 1.1 * grain(fx, fx.prevT)); for (int j = 0; j < 9; j++) u[j] = fx.prevT.sample(smpNearest, fx.map(within(fx, fx.uv + AROUND[j] * d * fx.unit()))).xy;
      for (int j = 0; j < 9; j++) { float s = 0.0; for (int k = 0; k < 9; k++) s += min(length(u[j] - u[k]), 20.0); if (s < best) { best = s; v = u[j]; } }
      // What is fast covers what is slow, as far as it gets while the shutter is open.
      float2 span = SPAN, far = 0.0, by = 0.0; float all_ = 0.0, some = 1e-3;
      for (int i = 0; i < 6; i++) for (int k = 0; k < 12; k++) {
        float2 o = turn(float2(9.0 + 14.0 * float(i) + 4.0 * float(i * i), 0.0), (float(k) + 0.5 * float(i & 1)) * TAU / 12.0); float3 w = fx.passT[4].sample(smpNearest, fx.map(within(fx, fx.uv + o * fx.unit()))).xyz;
        float d = dot(w.xy, w.xy) * smoothstep(0.09, 0.01, w.z), room = 6.0 + 4.0 * float(i), much = d * smoothstep(1.5 * room, 0.5 * room, sdSegment(-o, w.xy * span.x, w.xy * span.y));
        far += w.xy * much; all_ += much; by += w.xy * d; some += d;
      }
      // Something that passes by has just uncovered this spot: then it can't be found in the earlier picture, and all matches are wrong. What was here is now a step further.
      by /= some; float was = 0.0; for (int j = 0; j < 5; j++) { float2 at = fx.uv + AROUND[j] * 7.0 * fx.unit(), d = fx.pass(1, at).zw - fx.pass(1, at + by * fx.unit()).xy; was += 0.2 * (abs(d.x) + abs(d.y)); }
      if (length(by) > 4.0 && 2.0 * was + 0.012 * max(1.0, 0.15 * grain(fx, fx.passT[1])) < fx.prev().z) v = 0.0;
      float own = dot(v, v); if (own * 40.0 > all_ / 72.0) { far += v * own * 6.0; all_ += own * 6.0; }
      return float4(v, far / (all_ + 1e-3));
    }
    static float moves(float2 way, float far) { return smoothstep(0.25, 0.55, length(way) / far); }
    // The picture as an open shutter sees it. What moves is where it was at every moment; what stands still is seen as long as nothing passes over it.
    static float4 smeared(FX fx, P p, float2 span) {
      float4 c = LIGHT(fx.src()), way = fx.pass(5, fx.uv); float2 v = way.zw; float l = length(v) * abs(span.y - span.x) * fx.px; if (l < 0.7) return c;
      int n = clamp(int(l / 2.0), 4, 56); float far = length(v), own = moves(way.xy, far), part = fract(52.98 * fract(dot(floor(fx.pos), float2(0.0671, 0.00584)))); float4 s = 0.0;
      for (int i = 0; i < n; i++) {
        float2 at = fx.uv - v * mix(span.x, span.y, (float(i) + part) / float(n)) * fx.unit(); at = within(fx, at);
        s += mix(c, LIGHT(fx.src(at)), max(own, moves(fx.pass(5, at).xy, far)));
      }
      return s / float(n);
    }

    """
}

extension BlurEffects {
    static let realMotion = EffectDef(
        "realMotionBlur", "Real Motion Blur", .blur,
        about: "Finds what moves in the footage and blurs it along its way, as if the shutter had been open longer: fast and choppy shots turn smooth, still things stay sharp.",
        tags: ["motion blur", "shutter", "smooth motion", "speed ramp", "velocity", "gaming", "montage", "choppy", "fluid", "sports", "fps", "laggy", "fast", "action"],
        params: [
            .percent("amount", "Shutter", 100, 0...600, "How long the shutter stays open: at 50 it looks like a movie, at 100 dreamy and smooth, above that fast things melt into streaks", slider: 0...300),
            .percent("lights", "Bright Streaks", 25, 0...100, "How brightly lamps and reflections streak"),
        ],
        presets: [
            EffectPreset("Movie Camera", ["amount": 50]),
            EffectPreset("Game Montage", ["amount": 180, "lights": 60]),
            EffectPreset("Rush", ["amount": 400, "lights": 100]),
        ],
        passes: MotionTools.steps + [.run("effect")],
        memory: .frames { _, fps, _ in [-MotionTools.frames(fps) / fps] },
        margin: { p in p["amount"] <= 0 ? 0 : min(300, 10 + p["amount"] * 0.7) }, showcase: ["amount": 180],
        shader: """
        #define THEN(at) fx.echo(0, at)
        #define SPAN shutter(fx, p)
        #define LIGHT(c) bright(c, p.lights)
        static float2 shutter(FX fx, P p);
        // Squares are close to light, and quick. What is nearly white counts more, because lamps are brighter than a picture can show.
        static float4 bright(float4 c, float lights) { float3 v = plain(c); v *= v; float m = max3(v.r, v.g, v.b); m *= m; return float4(v * (1.0 + 4.0 * lights * m * m) * c.a, c.a); }
        """ + "\n" + MotionTools.find + """
        // Before and after this moment alike. Counted in steps to the earlier picture.
        static float2 shutter(FX fx, P p) { return float2(-0.5, 0.5) * p.amount * fx.fps / (24.0 * framesBack(fx)); }
        float4 effect(FX fx, P p) {
          // And back from light to colors: undoes `bright` exactly, so what stands still doesn't change.
          float4 s = smeared(fx, p, shutter(fx, p)); float3 l = plain(s); float m = max3(l.r, l.g, l.b), k = 4.0 * p.lights, v = min(m, 1.0);
          for (int i = 0; i < 6; i++) { float q = v * v * v * v; v = max(v - (v + k * q * v - m) / (1.0 + 5.0 * k * q), 0.0); }
          return premul(sqrt(max(l * v / max(m, 1e-5), 0.0)), s.a);
        }
        """)
}
