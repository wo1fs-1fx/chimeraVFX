import EditCore

extension Y2KEffects {
    static let mediaPlayer = EffectDef(
        "mediaPlayer", "Media Player Visuals", .y2k,
        about: "Glowing waves that dance to the sound and flow away in slowly changing colors, like the visuals of a music player in the early 2000s. Over the picture or instead of it.",
        tags: ["music", "visualizer", "audio", "sound reactive", "waveform", "spectrum", "trance", "psychedelic", "feedback", "party", "y2k", "2000s", "visuals", "music player", "winamp", "player", "plasma", "trippy", "equalizer"],
        params: [
            .percent("amount", "Brightness", 85, 0...200, "How strongly the light glows"),
            .choice("style", "Style", "tunnel", [("tunnel", "Tunnel"), ("ribbons", "Silk Ribbons"), ("flower", "Flower"), ("flames", "Sound Flames"), ("galaxy", "Galaxy")], "How the light moves"),
            .choice("colors", "Colors", "ocean", [("ocean", "Ocean"), ("acid", "Acid"), ("sunset", "Sunset"), ("rainbow", "Rainbow"), ("own", "Own Color")], "The range the colors wander through"),
            .color("color", "Color", "#FF4FD8", "The light starts in this color").when("colors", "own"),
            .percent("picture", "Picture", 45, 0...100, "How bright the picture stays behind; 0 shows only the light"),
            .percent("trails", "Trails", 65, 0...100, "How long the light lingers and flows"),
            .percent("react", "Reaction", 100, 0...300, "How strongly it follows the sound"),
            .number("speed", "Speed", 1, 0...4, .times, "How fast it flows and turns", slider: 0...3),
        ],
        presets: [
            EffectPreset("Silk Ribbons", ["style": "ribbons", "colors": "sunset", "trails": 80]),
            EffectPreset("Acid Flower", ["style": "flower", "colors": "acid", "picture": 0, "trails": 75]),
            EffectPreset("Sound on Fire", ["style": "flames", "colors": "sunset", "picture": 60, "react": 130, "trails": 60]),
            EffectPreset("Space Trip", ["style": "galaxy", "colors": "rainbow", "picture": 0, "trails": 85]),
            EffectPreset("Full Screen", ["picture": 0, "trails": 75]),
        ],
        assets: [.sound], memory: .feedback(warmup: { p in
            // As long as a trail is still visible.
            let keep = 0.86 + 0.122 * (p["trails"] / 100).squareRoot()
            return min(120, Int(3 / (1 - keep)))
        }), animated: true, margin: { _ in 200 },
        follows: { $0["react"] > 0 ? [.sound] : [] },
        shader: """
        // The sound of this moment as a smooth curve: row 0 are frequencies from low to high, row 1 is the wave.
        static float sound(FX fx, float x, uint row) {
          float u = clamp(x, 0.0, 1.0) * 64.0 - 0.5, i = floor(u), f = u - i, g = 1.0 - f; float4 w = float4(g * g * g, 4.0 - 6.0 * f * f + 3.0 * f * f * f, 4.0 - 6.0 * g * g + 3.0 * g * g * g, f * f * f) / 6.0; float s = 0.0;
          for (int k = 0; k < 4; k++) s += w[k] * fx.auxT[0].read(uint2(uint(clamp(i - 1.0 + float(k), 0.0, 63.0)), row)).r; return row == 1 ? s * 2.0 - 1.0 : s;
        }
        // The colors: k moves along the range, w toward white.
        static float3 paint(P p, float k, float w) {
          float3 a = 0.5, b = 0.5, d = float3(0.00, 0.33, 0.67);
          if (p.colors == 0) { a = float3(0.10, 0.44, 0.84); b = float3(0.16, 0.44, 0.20); d = float3(0.75, 0.05, 0.30); }
          if (p.colors == 1) { a = float3(0.50, 0.66, 0.16); b = float3(0.50, 0.38, 0.30); d = float3(0.55, 0.00, 0.35); }
          if (p.colors == 2) { a = float3(0.92, 0.34, 0.34); b = float3(0.14, 0.34, 0.40); d = float3(0.00, 0.10, 0.60); }
          float3 c = p.colors == 4 ? hueShift(p.color.rgb, 0.8 * sin(k * TAU)) : clamp(a + b * cos(TAU * (k + d)), 0.0, 1.0); return mix(c, float3(1.0), w);
        }
        static float glow(float d, float r) { return r / (d + r) * smoothstep(0.34, 0.0, d); }
        float4 effect(FX fx, P p) {
          float4 s = fx.src(); float dt = 1.0 / max(fx.fps, 1.0), t = fx.time, v = p.speed, step_ = v * dt * 60.0;
          // Heights of the picture; around a title the light takes its width into account.
          float unit = min(fx.size.x, fx.size.y); if (fx.margin) unit = max(unit, 0.75 * max(fx.size.x, fx.size.y)); float2 span = fx.size / unit, q = (fx.uv - 0.5) * span;
          float l = length(q), a = atan2(q.y, q.x), loud = clamp(fx.loud * p.react, 0.0, 1.6), kick = exp(-fx.beat * 6.0) * min(p.react, 1.5), still = smoothstep(0.10, 0.0, fx.loud);

          // Where the light at this point was one frame ago.
          float2 b = q;
          if (p.style == 0) b = turn(q, 0.013 * sin(t * 0.31) * step_) * (1.0 - (0.020 + 0.014 * loud) * step_) + 0.0020 * step_ * float2(sin(q.y * 6.0 + t * 1.1), cos(q.x * 5.0 - t * 0.9));
          if (p.style == 1) b = float2(q.x, q.y * (1.0 - 0.013 * step_)) + step_ * float2(0.0030 * sin(q.y * 4.0 + t * 0.7), 0.0040 * sin(q.x * 3.1 + t * 0.9) + 0.0022 * cos(q.x * 7.0 - t * 1.3));
          if (p.style == 2) b = turn(q, -0.014 * step_ * (1.1 - l)) * (1.0 - (0.017 + 0.012 * loud) * step_ * (0.8 + 0.4 * sin(a * 6.0 + t * 0.6)));
          float bottom = span.y * 0.5, fire = p.style == 3 ? vnoise(float3(q.x * 8.0, q.y * 3.5 + t * 2.6 * v, t * 1.1)) : 0.0;
          if (p.style == 3) b = q + step_ * float2(0.0052 * sin(q.y * 13.0 + t * 3.1 + 2.5 * sin(q.x * 6.0)), 0.0060 + 0.0130 * fire);
          if (p.style == 4) b = turn(q, 0.030 * step_ / (0.45 + l * 2.0)) * (1.0 - 0.0075 * step_);
          float2 was = b / span + 0.5, inside = fx.map(was);
          // The last result was the picture with light on top: what is left without the picture is the light alone.
          if (!fx.margin) was = clamp(was, 0.5 / fx.size, 1.0 - 0.5 / fx.size); float3 old = fx.time <= 0.0 || (fx.margin && (any(inside < 0.0) || any(inside > 1.0))) ? float3(0.0) : max(fx.last(was).rgb - fx.before(was).rgb * p.picture, 0.0);
          float keep = pow(0.86 + 0.122 * sqrt(p.trails), 60.0 * dt), hue = p.style == 3 ? 0.05 * sin(t * 0.4 * v) : t * 0.06 * v;
          // Light changes its color as it goes; flames cool down from white to the deepest color of the range.
          if (p.style == 3) { float3 deep = paint(p, hue, 0.0); old = max(old * pow(float3(keep), 0.9 + 2.6 * (1.0 - deep / max3(deep.r, deep.g, deep.b))) - 0.10 * dt, 0.0); } else old = max(hueShift(old, 1.1 * dt * v) * keep - 0.06 * dt, 0.0);

          // New light, drawn by the sound. In silence it still breathes.
          float3 c = 0.0;
          if (p.style == 0) {
            float w = abs(a) / PI, y = sound(fx, 0.08 + 0.55 * w, 1) * 0.24 * p.react * smoothstep(0.0, 0.10, w) * smoothstep(1.0, 0.90, w), d = abs(l - 0.21 - 0.05 * kick - 0.02 * sin(t * 0.7) - y - 0.012 * (1.0 + 2.0 * still) * sin(a * 5.0 + t * 1.6));
            c = paint(p, hue + 0.5 * w, 0.65 * smoothstep(0.010, 0.0, d)) * glow(d, 0.0065);
          }
          if (p.style == 1) for (int i = 0; i < 3; i++) {
            float f = float(i), x = q.x / span.x + 0.5, ends = smoothstep(0.0, 0.2, x) * smoothstep(1.0, 0.8, x), y = (0.15 * sin(q.x * 1.9 + t * (0.8 + 0.23 * f) * v + f * 2.0) + sound(fx, 0.05 + x * 0.42 + 0.22 * f, 1) * 0.26 * p.react + 0.05 * still * sin(q.x * 6.0 + t * 2.0 + f)) * ends, d = abs(q.y - y - 0.05 * (f - 1.0));
            c += paint(p, hue + 0.14 * f + q.x * 0.10, 0.55 * smoothstep(0.008, 0.0, d)) * glow(d, 0.0028) * 0.8;
          }
          if (p.style == 2) {
            float w = abs(fract(a / TAU * 6.0 + t * 0.03 * v) - 0.5) * 2.0, y = sound(fx, 0.02 + 0.62 * w, 0) * p.react, d = abs(l - 0.10 - 0.05 * kick - 0.21 * y * (1.0 - 0.35 * w) - 0.05 * (0.3 + still) * cos(w * PI)), e = abs(l - 0.07 - 0.05 * loud);
            c = paint(p, hue + 0.32 * w, 0.6 * smoothstep(0.010, 0.0, d)) * glow(d, 0.0055) + paint(p, hue + 0.5, 0.6) * glow(e, 0.0030) * 0.7;
          }
          if (p.style == 3) {
            // Low notes burn in the middle, high ones at the sides; the letters of a title burn themselves.
            float x = abs(q.x) / span.x * 2.0, up = bottom - q.y, y = 0.07 + 0.50 * sound(fx, 0.02 + 0.45 * x + 0.4 * x * x, 0) * p.react + 0.05 * still, tongue = smoothstep(0.30, 0.74, fire), e = fx.margin ? s.a * smoothstep(0.35, 0.8, fire + 0.4 * loud) : clamp(1.0 - up / y, 0.0, 1.0) * (0.22 + 0.78 * tongue) * step(0.0, up);
            c = paint(p, hue, 0.5 * e * e) * e;
            // Sparks fly up.
            for (int i = 0; i < 12; i++) { float f = float(i), h = hash11(f + 2.0), go = t * (0.30 + 0.35 * h) * v + hash11(f * 3.1), n = floor(go), k = fract(go); float2 at = float2((hash12(float2(f, n)) - 0.5) * span.x + 0.06 * sin(k * 9.0 + f), bottom - k * (0.5 + 0.5 * h) * span.y); c += paint(p, hue, 0.5) * (1.0 - k) * smoothstep(0.0055, 0.0015, length(q - at)); }
          }
          if (p.style == 4) {
            // Stars on their orbits; each reaches back to where the flow has taken its light since the last frame.
            for (int i = 0; i < 30; i++) {
              float f = float(i), h = hash11(f * 1.7 + 3.0), y = sound(fx, 0.02 + 0.9 * h * h, 0) * p.react, turn_ = (0.45 + 0.6 * h) * v, a1 = t * turn_ + f * 2.4, a0 = a1 - dt * turn_; float far = 0.06 + 0.52 * hash11(f + 9.0); float2 from = turn(far * float2(cos(a0), sin(a0)), -0.030 * step_ / (0.45 + far * 2.0)) / (1.0 - 0.0075 * step_); float d = sdSegment(q, from, far * float2(cos(a1), sin(a1))), r = 0.0045 + 0.018 * y + 0.004 * still, g = glow(d, r); c += paint(p, hue + h * 0.7, 0.7 * smoothstep(r, 0.0, d)) * g * g * (0.6 + 1.2 * y + 0.5 * kick);
            }
            // Clouds of light in spiral arms.
            c += paint(p, hue + l, 0.0) * pow(0.5 + 0.5 * sin(2.0 * a + log(l + 0.05) * 4.5 - t * 0.8 * v), 3.0) * exp(-l * 3.0) * (0.022 + 0.05 * loud);
          }
          // Mist that flows along and gets brighter with the music.
          float mist = vnoise(float3(q * 3.2 + 4.0, t * 0.55)); c += paint(p, hue + 0.35 + 0.4 * l, 0.0) * smoothstep(0.52, 0.95, mist) * (0.020 + 0.055 * loud) * (p.style == 3 ? 0.3 : 1.0) * (fx.margin ? s.a : 1.0);
          float3 light = min(c * p.amount, 1.5); light = p.style == 3 ? min(max(old, light) + 0.12 * min(old, light), 1.0) : min(old + light * (1.0 - 0.7 * old), 1.0);
          // Around a title it fades before the room ends.
          if (fx.margin) { float2 e = fx.map(fx.uv); e = min(e, 1.0 - e) * fx.size / fx.padS / (150.0 * fx.px); light *= smoothstep(0.0, 1.0, min(e.x, e.y)); }
          float3 all_ = min(s.rgb * p.picture + light, 1.0); return float4(all_, max(s.a, clamp(max3(light.r, light.g, light.b), 0.0, 1.0)));
        }
        """)
}
