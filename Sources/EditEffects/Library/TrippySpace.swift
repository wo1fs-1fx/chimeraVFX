import EditCore

/// A black hole that bends the picture behind it.
extension TrippyEffects {
    static let blackHole = EffectDef(
        "blackHole", "Black Hole", .trippy,
        about: "A black hole floats in front of the picture and bends its light into rings, with glowing gas racing around it. Keyframe Swallowed and it eats the whole picture.",
        tags: ["space", "gravity", "wormhole", "lens", "event horizon", "galaxy", "cosmic", "universe", "vortex", "suck in", "swallow", "disappear", "portal", "sci-fi"],
        params: [
            .percent("size", "Size", 22, 1...200, "How large the black ball is, compared with the frame", slider: 5...60),
            .percent("bend", "Gravity", 100, 0...400, "How strongly it bends the picture around it", slider: 0...200),
            .choice("gas", "Glowing Gas", "fire", [("fire", "Fire"), ("ice", "Ice Blue"), ("own", "From the Picture"), ("one", "One Color"), ("none", "None")], "The disc of hot gas that races around it"),
            .color("color", "Gas Color", "#B04CFF", "The color of the gas; its hottest parts are always nearly white").when("gas", "one"),
            .angle("tilt", "Disc Tilt", 9, "0 looks along the disc, 90 straight down on it", -90...90).when("gas", "fire", "ice", "own", "one"),
            .angle("roll", "Roll", -14, "Turns the disc like the hand of a clock", -3600...3600).when("gas", "fire", "ice", "own", "one"),
            .number("speed", "Speed", 1, -20...20, .times, "How fast the gas races around", slider: 0...4).when("gas", "fire", "ice", "own", "one"),
            .percent("swallow", "Swallowed", 0, 0...100, "How much of the picture has fallen in. Keyframe it from 0 to 100 and everything disappears into the hole"),
            .spot("center", "Center", 50, 50, "Where it floats"),
        ],
        presets: [
            EffectPreset("Gravity Lens", ["gas": "none", "size": 30, "bend": 170]),
            EffectPreset("Blue Giant", ["gas": "ice", "size": 26, "tilt": 24, "roll": 18]),
            EffectPreset("Seen from Above", ["gas": "own", "size": 20, "tilt": 64, "roll": 0]),
            EffectPreset("Violet Portal", ["gas": "one", "size": 34, "tilt": 82, "bend": 140, "speed": 1.6]),
            EffectPreset("Half Swallowed", ["swallow": 50, "size": 18, "tilt": 16, "roll": -20]),
        ],
        passes: smaller + [.run("gas", input: -1), .blur(scale: 0.25, input: 4) { 2.4 * $0["size"] }, .run("effect")],
        animated: true, still: { $0["speed"] == 0 || $0.text("gas") == "none" },
        margin: { min($0["size"] * 18, 900) },
        shader: kit + far + """
        // Light on its way past the hole. All lengths are in sizes of the hole's edge, where nothing comes back from. Seen from its middle, the light comes in from
        // the angle 0 (where we are) and goes around by `turned`; without the hole that would be exactly half a turn.
        struct Way { float2 r; float turned; float lost; }; // r: how far out it crosses the disc the first and the second time, 0 for never
        static Way way(float b, float first) {
          const float h = 0.13; Way w; w.r = 0.0; w.turned = PI; w.lost = 1.0; float u = 0.0, v = 1.0 / max(b, 0.05), at = 0.0; // u is one over the distance
          for (int i = 0; i < 52; i++) {
            float a = u * (1.5 * u - 1.0), u1 = u + h * (v + 0.5 * h * a), v1 = v + 0.5 * h * (a + u1 * (1.5 * u1 - 1.0));
            for (int k = 0; k < 2; k++) { float t = (first + PI * float(k) - at) / h; if (t >= 0.0 && t < 1.0) { float x = mix(u, u1, t); if (x > 1e-3 && x < 1.0) w.r[k] = 1.0 / x; } }
            if (u1 <= 0.0) { w.turned = at + h * u / max(u - u1, 1e-6); w.lost = 0.0; break; }
            if (u1 > 1.0) break;
            u = u1; v = v1; at += h;
          }
          return w;
        }
        static float reach(FX fx, P p) { return max(0.5 * p.size * min(fx.size.x, fx.size.y) * broad(fx) * smoothstep(1.0, 0.86, p.swallow) / 2.6, 0.01); } // the ball looks 2.6 times as large as it is
        // The gas at one place of the disc: light, and how much it hides. at is seen from the hole, forth how fast it comes towards us.
        static float4 glow_(FX fx, P p, float r, float2 at, float forth) {
          float x = (r - 2.9) / 5.8; if (x <= 0.0 || x >= 1.0) return 0.0;
          // Gas further in is faster, which would wind every pattern up endlessly: two patterns take turns, each starting anew while it can't be seen.
          float t = fx.time * p.speed * 0.16, race = 13.0 * pow(3.0 / r, 1.5), n = 0.0;
          for (int i = 0; i < 2; i++) {
            float q = t + 0.5 * float(i), part = fract(q); float2 a = turn(at, race * (part - 0.5));
            float streaks = fbm(float3(a * 1.7, r * 2.6 + 11.3 * floor(q) + 5.7 * float(i)), 4); n += streaks * (1.0 - abs(2.0 * part - 1.0));
          }
          float thick = smoothstep(0.0, 0.07, x) * pow(1.0 - x, 1.3) * smoothstep(0.22, 0.75, n) * (2.4 - 1.1 * abs(sin(p.tilt))), heat = pow(3.0 / r, 1.1) * (0.55 + 0.75 * n);
          float3 hot = float3(1.0, 0.90, 0.74), mid = float3(1.0, 0.50, 0.16), cold = float3(0.62, 0.13, 0.04);
          if (p.gas == 1) { hot = float3(0.90, 0.97, 1.0); mid = float3(0.30, 0.62, 1.0); cold = float3(0.09, 0.14, 0.62); }
          if (p.gas == 2) {
            // Around letters there is no color: then that of the letters in general.
            float4 s = fx.pass(3, 0.5 + 0.46 * at * smoothstep(-0.3, 1.0, x)) * 6.0; for (int i = 0; i < 9; i++) s += fx.pass(3, (float2(i % 3, i / 3) + 0.75) / 3.5) * 0.12; mid = plain(s); mid = max(mix(saturateColor(mid / max(max3(mid.r, mid.g, mid.b), 0.12), 1.1), 1.0, 0.08), 0.0); hot = mix(mid, 1.0, 0.7); cold = mid * 0.45; }
          if (p.gas == 3) { mid = p.color.rgb; hot = mix(mid, 1.0, 0.78); cold = mid * 0.4; }
          float3 c = mix(mix(cold, mid, smoothstep(0.15, 0.62, heat)), hot, smoothstep(0.62, 1.15, heat));
          // What races towards us is brighter.
          float beam = pow(1.0 / (1.0 - 0.42 * forth * sqrt(3.0 / r)), 2.4); return float4(c * thick * beam * (0.6 + 1.5 * heat), 1.0 - exp(-1.5 * thick));
        }
        // rgb is the light of the gas, a how much of the picture gets past it and the ball.
        float4 gas(FX fx, P p) {
          float unit_ = reach(fx, p); float2 o = fx.pos - p.center * fx.size; if (unit_ < 0.02) return float4(0.0, 0.0, 0.0, 1.0);
          float edge_ = p.gas == 4 ? 3.2 : 10.5; if (length(o) > edge_ * unit_ + 2.0) return float4(0.0, 0.0, 0.0, 1.0);
          float3 up = float3(0.0, cos(p.tilt), sin(p.tilt)), side = float3(1.0, 0.0, 0.0), deep = cross(up, side); float4 sum = 0.0;
          for (int i = 0; i < 4; i++) {
            float2 j = float2(float(i) + 0.5, float((i * 2 + i / 2 + 1) % 4) + 0.5) / 4.0 - 0.5, q = turn((o + j) * float2(1.0, -1.0), p.roll) / unit_; float b = max(length(q), 1e-3); float2 e = q / b;
            // Light runs in the plane of the hole, us and this pixel. It meets the disc where that plane does.
            float lean = e.y * up.y, first = atan2(up.z, -lean); if (first <= 0.0) first += PI;
            Way w = way(b, first); float pass_ = 1.0; float3 light = 0.0;
            if (p.gas != 4) for (int k = 0; k < 2; k++) {
              if (w.r[k] <= 0.0) continue;
              float f = first + PI * float(k); float3 there = cos(f) * float3(0.0, 0.0, 1.0) + sin(f) * float3(e, 0.0); float2 at = float2(dot(there, side), dot(there, deep));
              float4 g = glow_(fx, p, w.r[k], at, dot(cross(up, there), float3(0.0, 0.0, 1.0)) * (p.speed < 0.0 ? -1.0 : 1.0)); light += g.rgb * pass_; pass_ *= 1.0 - g.a;
            }
            sum += float4(light, pass_ * (1.0 - w.lost));
          }
          return sum * 0.25;
        }
        float4 effect(FX fx, P p) {
          float room = card(fx); if (room <= 0.0) return 0.0;
          float unit_ = reach(fx, p); float2 o = fx.pos - p.center * fx.size; float b = max(length(o) / unit_, 0.3); float2 e = o / max(length(o), 1e-3);
          Way w = way(b, 100.0); float bent = min(w.turned - PI, 1.9), hit = b - 9.0 * p.bend * 2.0 * tan(0.5 * bent); float2 q = e * hit * unit_; float gone = p.swallow * p.swallow * (2.2 - 1.2 * p.swallow);
          if (p.swallow > 0.0) {
            // What was further out has come here on a spiral.
            float2 corner = max(p.center, 1.0 - p.center) * fx.size; float r2 = dot(q, q), was = sqrt(r2 + gone * dot(corner, corner) * 1.02), r = sqrt(r2); q = turn(q / max(r, 1e-3), -2.6 * gone * (1.0 - r / was) - 1.5 * gone) * was;
          }
          float2 uv = p.center + q / fx.size, dx = dfdx(q), dy = dfdy(q); float close_ = smoothstep(0.9, 1.9, w.turned - PI), shrink = min(max(length(dx), length(dy)), 40.0) * (1.0 + 14.0 * close_);
          // Right around the ball the picture repeats without end, finer than anyone can see: there it turns into a soft, darker shine.
          // (Also in the pixels that only touch the ball, whose middle is inside.)
          float4 g = fx.pass(4, fx.uv), c = w.lost > 0.5 ? float4(0.0) : far(fx, uv, shrink * 0.8); if (w.lost > 0.5) close_ = g.a > 0.0 ? 1.0 : 0.0;
          if (close_ > 0.0) { float4 all = 0.0; for (int i = 0; i < 9; i++) all += fx.pass(3, fx.uv + 0.13 * float2(i % 3 - 1, i / 3 - 1)) / 9.0; c = mix(c, all, w.lost > 0.5 ? 1.0 : 0.9 * close_); c.rgb *= 1.0 - 0.4 * close_; }
          if (p.swallow > 0.0) {
            // What was in the middle is gone, so nothing is left to see close to the hole.
            float2 rim_ = min(uv, 1.0 - uv) / max(fwidth(uv), 1e-6); c *= mix(1.0, saturate(min(rim_.x, rim_.y) + 0.5) * smoothstep(0.0, 1.8, hit), smoothstep(0.0, 0.06, p.swallow));
          }
          float3 light = g.rgb + fx.pass(5, fx.uv).rgb * 0.55; light = 1.0 - exp(-1.35 * light);
          // The ball hides what is behind it, even where nothing else is.
          float dark = 1.0 - g.a; c = c * (1.0 - dark) + float4(0.0, 0.0, 0.0, dark); if (!fx.margin && p.swallow <= 0.0) c.a = max(c.a, fx.src().a);
          float a = max(c.a, max3(light.r, light.g, light.b)); c = float4(c.rgb * (1.0 - light) + light, a); return fx.margin ? c * rim(fx, 880.0) : c * room;
        }
        """)
}
