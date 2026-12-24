import EditCore

/// A flight into a fractal that is made of the picture.
extension TrippyEffects {
    static let fractalDive = EffectDef(
        "fractalDive", "Fractal Dive", .trippy,
        about: "An endless flight into a fractal that is made of the picture: it hangs on every spiral arm, again and again, smaller and smaller, and the shape never stops changing.",
        tags: ["fractal zoom", "trippy", "endless", "infinite", "spiral", "julia", "mandelbrot", "psychedelic", "hypnotic", "dmt", "acid trip", "fall", "festival", "visuals", "vj", "rave"],
        params: [
            .integer("arms", "Arms", 5, 2...11, "How many arms wind around the middle"),
            .percent("wind", "Winding", 45, -200...200, "0 is a straight star, more winds the arms into spirals, below 0 the other way round", slider: -100...100),
            .number("dive", "Dive", 0.3, -10...10, .none, "How fast it flies in; below 0 it flies out, 0 stands still", slider: -1.5...1.5),
            .number("morph", "Morph", 1, 0...20, .times, "How fast the fractal changes its shape", slider: 0...4),
            .angle("turn", "Turn", 4, "How far everything turns in a second", -1000...1000),
            .percent("size", "Picture Size", 100, 10...300, "How large the pictures on the arms are", slider: 40...160),
            .percent("colors", "Color Shift", 25, -100...100, "Each picture on the way in has another color than the one before"),
            .percent("glow", "Glow", 60, 0...200, "Light between the arms and along their edges", slider: 0...150),
            .spot("center", "Center", 50, 50, "Where the flight goes"),
        ],
        presets: [
            EffectPreset("Star Tunnel", ["wind": 0, "dive": 0.7, "colors": 40, "morph": 0.5]),
            EffectPreset("Twin Worlds", ["arms": 2, "wind": 60, "dive": 0.2, "size": 115]),
            EffectPreset("Rose Window", ["arms": 10, "wind": 80, "size": 125, "colors": 60, "turn": -8]),
            EffectPreset("Rainbow Descent", ["arms": 7, "wind": -70, "dive": 0.6, "colors": 100, "glow": 120]),
            EffectPreset("Flying Out", ["arms": 3, "wind": 90, "dive": -0.4, "turn": -6]),
        ],
        passes: smaller + [.blur(scale: 0.125, input: 3) { _ in 90 }, .run("effect")],
        animated: true, still: { $0["dive"] == 0 && $0["morph"] == 0 && $0["turn"] == 0 },
        margin: { _ in 700 },
        shader: kit + far + """
        static float2 mul(float2 a, float2 b) { return float2(a.x * b.x - a.y * b.y, a.x * b.y + a.y * b.x); }
        static float2 over_(float2 a, float2 b) { return float2(a.x * b.x + a.y * b.y, a.y * b.x - a.x * b.y) / max(dot(b, b), 1e-12); }
        static float2 power(float2 a, float n) { float r = pow(max(length(a), 1e-9), n), t = atan2(a.y, a.x) * n; return r * float2(cos(t), sin(t)); }
        // How many full turns the arms take to come around: chosen so that the pictures don't cover the middle.
        static float turns(int arms) { return arms < 9 && arms != 7 ? 1.0 : arms == 7 || arms == 9 ? 2.0 : 3.0; }
        float4 effect(FX fx, P p) {
          float room = card(fx); if (room <= 0.0) return 0.0;
          float t = fx.time * p.morph, arms = float(p.arms), zoom = 1.75 + 0.22 * sin(t * 0.23), winding = p.wind * (1.0 + 0.35 * sin(t * 0.31 + 2.0)) + 0.18 * sin(t * 0.47);
          // Every point z jumps to z*z + c, again and again. Around the place `home` these jumps go outwards along the arms, so the fractal is made of smaller copies
          // of itself there: after as many jumps as there are arms, by `by`. Flying in by one copy and starting anew can't be seen, and so the flight has no end.
          float grow = log(zoom) / arms, th = (TAU * turns(p.arms) + winding) / arms; float2 m = exp(grow) * float2(cos(th), sin(th)), home = 0.5 * m, c = home - mul(home, home), by = zoom * float2(cos(winding), sin(winding));
          float deep = fx.time * p.dive, s = fract(deep), k = deep - s; int first = p.arms * int(ceil(log(60.0) / log(zoom))), last_ = first + 40;
          float2 q = turn(fx.centered(p.center) * float2(1.0, -1.0), fx.time * p.turn) * 1.5 / broad(fx), w = mul(q, power(by, -s)); float unit = 1.5 / broad(fx) / fx.size.y * pow(zoom, -s);
          float2 v = mul(w, power(m, -float(first))); float small = exp(-grow * float(first));
          float2 bow = over_(float2(1.0, 0.0), mul(m, m) - m), z = home + v + mul(mul(v, v), bow); float dz = unit * small * (1.0 + 2.0 * length(v) * length(bow));
          float4 sum = 0.0; float wide = fx.margin ? 1.15 : 1.0; float2 half_ = 0.5 * p.size * wide * pow(min(1.0, 6.0 / arms), 0.6) * (fx.aspect > 1.0 ? float2(1.0, 1.0 / fx.aspect) : float2(fx.aspect, 1.0) * 0.8); int n = 0; float r2 = dot(z, z);
          for (; n < last_ && r2 < 1200.0; n++) {
            if (sum.a < 0.99) {
              float2 a = z / half_, in_ = 1.0 - abs(a);
              if (min(in_.x, in_.y) > 0.0) {
                float4 d = far(fx, float2(a.x, -a.y) * 0.5 + 0.5, dz * 0.5 / half_.y * fx.size.y); float a_ = d.a * (fx.margin ? 1.0 : smoothstep(0.0, 0.25, in_.x) * smoothstep(0.0, 0.35, in_.y));
                sum += premul(hueShift(plain(d), (float(n - first) / arms + k) * p.colors * 1.6), a_) * (1.0 - sum.a);
              }
            }
            dz = 2.0 * length(z) * dz; z = mul(z, z) + c; r2 = dot(z, z);
          }
          // Between the arms: how long a point takes to get away gives its color, taken from the picture, and how near the arms are its light.
          float l = log(max(r2, 1.0)) * 0.5, long_ = (float(n - first) - log2(max(l / 3.5, 1e-3))) / arms + k, near = r2 > 1200.0 ? exp(-sqrt(r2) * l / max(dz, 1e-9) * 0.012 / fx.px) : 1.0;
          float3 back = plain(fx.pass(4, 0.5 + 0.42 * float2(sin(long_ * 1.7 + 0.6), cos(long_ * 1.1)))); back = hueShift(back, long_ * p.colors * 1.6);
          float3 light = back * back * 0.30 + p.glow * near * (0.12 + back) * (0.35 + 0.65 * near) * 0.85;
          if (fx.margin) return sum * rim(fx, 700.0);
          sum += float4(light, 1.0) * (1.0 - sum.a);
          return float4(sum.rgb, 1.0) * fx.src().a * room;
        }
        """)
}
