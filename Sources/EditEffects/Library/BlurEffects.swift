import EditCore

enum BlurEffects {
    static let all: [EffectDef] = [gaussian, directional, zoom, spin, realMotion] + BlurLens.all + [softFocus] + BlurDetail.all + [hideFaces, censor, prism]

    static let gaussian = EffectDef(
        "gaussianBlur", "Gaussian Blur", .blur,
        about: "Softens the whole picture evenly, to pull focus with keyframes or to calm a background behind text.",
        tags: ["soft", "defocus", "smooth", "background", "focus pull", "blurry", "blurred", "hide"],
        params: [
            .px("radius", "Radius", 24, 0...600, "How far each point spreads", slider: 0...150),
            .choice("direction", "Direction", "both", [("both", "Both"), ("horizontal", "Horizontal"), ("vertical", "Vertical")], "Spread every way, or only sideways or up and down"),
            .toggle("lights", "Keep Lights Bright", false, "Blurs like a lens, so lamps and highlights stay bright instead of turning gray"),
        ],
        presets: [
            EffectPreset("Light", ["radius": 8]),
            EffectPreset("Heavy", ["radius": 90]),
            EffectPreset("City Lights", ["radius": 40, "lights": true]),
            EffectPreset("Sideways", ["radius": 60, "direction": "horizontal"]),
        ],
        passes: [.run("prepare"), .blur { $0.text("direction") == "both" ? $0["radius"] : 0 }, .run("finish")],
        margin: { $0["radius"] * 1.5 },
        shader: LightKit.light + """
        // The even blur is done by the engine. One direction alone is done here in two steps: `prepare` fills the gap between the samples `finish` takes.
        static float gap(P p) { return max(p.radius * 1.5 / 24.0, 0.01); }
        static float2 line(FX fx, P p) { return p.direction == 0 ? float2(0.0) : (p.direction == 1 ? float2(1, 0) : float2(0, 1)) / fx.size; }
        float4 prepare(FX fx, P p) {
          float gain = p.lights ? 6.0 * smoothstep(0.0, 6.0 * fx.px, p.radius) : 0.0;
          if (p.direction == 0) return p.lights ? asLight(fx.src(), gain) : fx.src();
          float4 c = 0.0;
          for (int i = -8; i <= 8; i++) {
            float x = float(i) / 9.0; float4 s = around(fx, fx.uv + line(fx, p) * x * gap(p));
            c += (p.lights ? asLight(s, gain) : s) * (1.0 - abs(x));
          }
          return c / 9.0;
        }
        float4 finish(FX fx, P p) {
          float4 c = fx.prev();
          if (p.direction != 0) {
            float n = 0.0; c = 0.0;
            for (int i = -24; i <= 24; i++) { float w = exp(-float(i * i) / 128.0); c += around(fx, fx.uv + line(fx, p) * float(i) * gap(p)) * w; n += w; }
            c /= n;
          }
          return p.lights ? asPicture(c) : c;
        }
        """)

    static let directional = EffectDef(
        "directionalBlur", "Directional Blur", .blur,
        about: "Smears the picture along a straight line, like a fast move or a pan in which highlights leave bright streaks.",
        tags: ["motion blur", "speed", "whip", "pan", "smear", "movement", "horizontal", "fast", "streaks"],
        params: [
            .px("length", "Length", 130, 0...3000, "How far each point is smeared", slider: 0...600),
            .angle("angle", "Angle", 0, "0 is sideways, 90 up and down"),
            .choice("direction", "Direction", "both", [("both", "Both Ways"), ("forward", "Forward"), ("back", "Back")], "Smears to both sides or only one, like a trail"),
            .percent("fade", "Fade Out", 0, 0...100, "Lets the smear run out softly instead of ending suddenly"),
            .percent("highlights", "Highlights", 35, 0...100, "How brightly lamps and reflections streak"),
        ],
        presets: [
            EffectPreset("Speed", ["length": 320, "direction": "back", "fade": 100, "highlights": 60]),
            EffectPreset("Falling", ["length": 260, "angle": 90, "direction": "back", "fade": 80]),
            EffectPreset("Shaky Hand", ["length": 26, "angle": 35, "highlights": 60]),
            EffectPreset("Light Curtain", ["length": 900, "angle": 90, "highlights": 100]),
        ],
        passes: LightKit.smearPasses,
        margin: { $0["length"] },
        shader: LightKit.smear + """
        float2 way(FX fx, P p, float t) { return fx.uv + float2(cos(p.angle), sin(p.angle)) * t * p.length / fx.size; }
        float4 effect(FX fx, P p) { return mix(fx.src(), smeared(fx, p), smoothstep(0.0, 2.0, p.length)); }
        """)

    static let zoom = EffectDef(
        "zoomBlur", "Zoom Blur", .blur,
        about: "Streaks race out of a point as if the camera zoomed during the shot, for hits, reveals and speed.",
        tags: ["radial blur", "speed", "impact", "rush", "warp", "hyperspace"],
        params: [
            .percent("amount", "Amount", 35, 0...400, "How far the picture stretches towards the edges"),
            .spot("center", "Center", 50, 50, "The point everything races away from"),
            .choice("direction", "Direction", "out", [("both", "Both Ways"), ("out", "Outwards"), ("in", "Inwards")], "Which way the streaks run"),
            .percent("fade", "Fade Out", 60, 0...100, "Lets the streaks run out softly"),
            .percent("highlights", "Highlights", 50, 0...100, "How brightly lamps and reflections streak"),
            .percent("sharp", "Sharp Center", 10, 0...100, "The size of the part around the center that stays sharp"),
        ],
        presets: [
            EffectPreset("Hyper Jump", ["amount": 200, "highlights": 100, "fade": 80, "sharp": 0]),
            EffectPreset("Gentle Push", ["amount": 12, "sharp": 30]),
            EffectPreset("Pulled In", ["amount": 70, "direction": "in", "fade": 90]),
        ],
        passes: LightKit.smearPasses,
        margin: { min($0["amount"] * 9.6, 900) },
        shader: LightKit.smear + """
        // Zooming adds up as powers, so equal steps of t are equal parts of the zoom.
        float2 way(FX fx, P p, float t) {
          float2 q = fx.centered(p.center); float free = smoothstep(p.sharp * 0.5, p.sharp * 1.2 + 0.02, length(q));
          return fx.uncentered(q * exp(t * log(1.0 + p.amount * mix(1.0, free, step(0.001, p.sharp)))), p.center);
        }
        float4 effect(FX fx, P p) { return p.amount <= 0.0 ? fx.src() : smeared(fx, p) * room(fx); }
        """)

    static let spin = EffectDef(
        "spinBlur", "Spin Blur", .blur,
        about: "Turns the picture around a point while the shutter is open: wheels, records, dizziness and spinning transitions.",
        tags: ["radial blur", "rotate", "twirl", "wheel", "dizzy", "circular"],
        params: [
            .number("turn", "Turn", 16, 0...360, .degrees, "How far it turns while it is blurred", slider: 0...90),
            .spot("center", "Center", 50, 50, "The point everything turns around"),
            .choice("direction", "Direction", "both", [("both", "Both Ways"), ("clockwise", "Clockwise"), ("counter", "Counterclockwise")], "Which way the smear trails"),
            .percent("fade", "Fade Out", 20, 0...100, "Lets the smear run out softly"),
            .percent("highlights", "Highlights", 50, 0...100, "How brightly lamps and reflections streak"),
            .percent("sharp", "Sharp Center", 0, 0...100, "The size of the part around the center that stays sharp"),
        ],
        presets: [
            EffectPreset("Star Trails", ["turn": 70, "highlights": 100, "fade": 0]),
            EffectPreset("Dizzy", ["turn": 30, "sharp": 35]),
            EffectPreset("Slight Turn", ["turn": 5]),
        ],
        passes: LightKit.smearPasses,
        margin: { min($0["turn"] * 17, 570) },
        shader: LightKit.smear + """
        float2 way(FX fx, P p, float t) {
          float2 q = fx.centered(p.center); float free = p.sharp > 0.001 ? smoothstep(p.sharp * 0.5, p.sharp * 1.2, length(q)) : 1.0;
          return fx.uncentered(turn(q, t * p.turn * free), p.center);
        }
        float4 effect(FX fx, P p) { return p.turn <= 0.0 ? fx.src() : smeared(fx, p) * room(fx); }
        """)

    static let softFocus = EffectDef(
        "softFocus", "Soft Focus", .blur,
        about: "A dreamy veil of light melts over the picture while the details underneath stay visible, for romance, memories and beauty shots.",
        tags: ["dreamy", "diffusion", "romantic", "mist", "memory", "beauty", "veil", "glow", "soft glow", "aesthetic", "heavenly", "angelic", "flashback", "dream"],
        params: [
            .percent("amount", "Amount", 65, 0...100, "How much of the veil lies over the picture"),
            .px("radius", "Spread", 46, 2...300, "How far the light melts", slider: 2...150),
            .percent("glow", "Glow", 45, 0...100, "How much bright parts light up what is around them"),
            .percent("veil", "Pale Shadows", 20, 0...100, "Lifts dark parts, like mist in front of the lens"),
            .percent("warmth", "Warmth", 15, -100...100, "Tints the veil golden, or blue below 0"),
        ],
        presets: [
            EffectPreset("First Love", ["amount": 80, "radius": 70, "glow": 60, "veil": 35, "warmth": 45]),
            EffectPreset("Morning Mist", ["amount": 75, "radius": 120, "glow": 30, "veil": 80, "warmth": -25]),
            EffectPreset("Just a Touch", ["amount": 35, "radius": 30, "glow": 30, "veil": 5, "warmth": 5]),
        ],
        passes: [.run("lit", scale: 0.5), .blur(scale: 0.5) { $0["radius"] * 0.5 }, .blur(scale: 0.25, input: 0) { $0["radius"] * 2 }, .run("effect")],
        margin: { $0["radius"] * 2.5 },
        showcase: ["amount": 90, "radius": 60, "glow": 75, "veil": 30],
        shader: LightKit.light + """
        float4 lit(FX fx, P p) { return asLight(fx.src(), 3.0 * p.glow); }
        float4 effect(FX fx, P p) {
          float4 near = fx.pass(1, fx.uv) * room(fx), far = fx.pass(2, fx.uv) * room(fx), veil = mix(near, far, 0.35), c = toLinear(fx.src());
          float3 warm = mix(float3(1.0), p.warmth > 0.0 ? float3(1.18, 0.98, 0.68) : float3(0.78, 0.98, 1.2), abs(p.warmth));
          veil.rgb = max(saturateColor(veil.rgb, 1.25), 0.0) * warm;
          // Part of the light passes the filter straight, the rest is scattered; the scattered part also adds up over and around bright parts.
          float4 soft = asPicture(mix(c, veil, 0.42 * p.amount)); float3 v = plain(soft);
          v = mix(v, v * v * (3.0 - 2.0 * v), 0.45 * p.amount * (1.0 - p.veil));
          v += (1.0 - v) * (1.0 - v) * 0.22 * p.veil * p.amount * mix(warm, float3(1.0), 0.5) * mix(float3(1.0), toGamma(plain(far)), 0.6);
          return addLight(premul(v, soft.a), (near.rgb * 0.5 + far.rgb) * warm * p.glow * p.amount * 0.75);
        }
        """)

    static let prism = EffectDef(
        "prismBlur", "Prism Blur", .blur,
        about: "The blur falls apart into rainbow colors as if you looked through cut glass, which is dreamy on lights, titles and faces.",
        tags: ["rainbow", "spectrum", "chromatic", "glass", "crystal", "dispersion", "aberration"],
        params: [
            .px("length", "Length", 110, 0...1500, "How far the colors are spread", slider: 0...400),
            .choice("style", "Style", "out", [("out", "Outwards"), ("line", "Sideways"), ("round", "Around")], "Away from the center, along a line, or in circles"),
            .spot("center", "Center", 50, 50, "The point the colors spread from").when("style", "out", "round"),
            .angle("angle", "Angle", 0, "0 is sideways, 90 up and down").when("style", "line"),
            .percent("color", "Color", 100, 0...100, "From a plain blur to pure rainbow colors"),
            .percent("sharp", "Keep Sharp", 35, 0...100, "How much of the sharp picture shows through"),
            .percent("highlights", "Highlights", 60, 0...100, "How brightly lamps and reflections spread into colors"),
        ],
        presets: [
            EffectPreset("Crystal", ["length": 260, "sharp": 45, "highlights": 100]),
            EffectPreset("Rainbow Slide", ["style": "line", "length": 220, "sharp": 20]),
            EffectPreset("Halo Turn", ["style": "round", "length": 240, "sharp": 40, "highlights": 80]),
            EffectPreset("Fine Fringe", ["length": 36, "sharp": 0]),
        ],
        passes: LightKit.smearPasses, margin: { min($0["length"], 900) },
        shader: LightKit.light + """
        constant int LONG = 48;
        // Lengths are measured half a frame height from the center.
        static float2 way(FX fx, P p, float t) {
          if (p.style == 1) return fx.uv + float2(cos(p.angle), sin(p.angle)) * t * p.length / fx.size;
          float2 q = fx.centered(p.center); float a = 2.0 * t * p.length / fx.size.y;
          return fx.uncentered(p.style == 0 ? q * exp(-a) : turn(q, a), p.center);
        }
        static float hill(float x, float at, float w) { float k = max(1.0 - (x - at) * (x - at) / (w * w), 0.0); return k * k; }
        float4 lit(FX fx, P p) { return asLight(fx.src(), p.highlights * 8.0); }
        // Every step along the way lets one color of the rainbow through. Each channel is evened out, so plain areas keep their color.
        float4 steps(FX fx, P p) {
          float3 c = 0.0, a = 0.0, n = 0.0;
          for (int i = 0; i < LONG; i++) {
            float x = (float(i) + 0.5) / float(LONG); float4 s = around(fx, way(fx, p, x - 0.5));
            float3 w = mix(float3(0.3), float3(hill(x, 0.12, 0.40) + 0.3 * hill(x, 1.0, 0.2), hill(x, 0.47, 0.34), hill(x, 0.84, 0.36)), p.color);
            c += s.rgb * w; a += s.a * w; n += w;
          }
          a /= n; return float4(c / n, max3(a.r, a.g, a.b));
        }
        float4 effect(FX fx, P p) {
          float4 c = 0.0;
          for (int i = -8; i <= 8; i++) { float x = float(i) / 9.0; c += around(fx, way(fx, p, x / float(LONG))) * (1.0 - abs(x)); }
          return asPicture(mix(c / 9.0, fx.pass(0, fx.uv), p.sharp)) * room(fx);
        }
        """)
}
