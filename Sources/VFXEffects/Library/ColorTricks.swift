import VFXCore

/// Colors no eye sees (infrared, heat, night vision) and tone tricks (negative, posterize, threshold, solarize), and .cube files.
extension ColorEffects {
    /// How bright the whole picture is, for effects that set their own exposure like a camera does.
    static let meter = """
    // Average brightness and how far tones lie apart, the same in every pixel.
    float4 meter(FX fx, P p) {
      float2 s = 0.0; float n = 0.0;
      for (int y = 0; y < 14; y++) for (int x = 0; x < 24; x++) { float4 c = fx.src((float2(x, y) + 0.5) / float2(24.0, 14.0)); float l = luma(plain(c)); s += float2(l, l * l) * c.a; n += c.a; }
      s /= max(n, 1e-3); return float4(s.x, sqrt(max(s.y - s.x * s.x, 0.0)), 0.0, 1.0);
    }

    """

    static let infrared = EffectDef(
        "infrared", "Infrared", .color,
        about: "Shows the world as infrared film sees it: leaves and grass glow in pink or white, skies go dark and everything looks like a dream.",
        tags: ["false color", "pink trees", "surreal", "foliage", "dream", "ir"],
        params: [
            .percent("strength", "Strength", 100, 0...100, "How completely green parts change"),
            .color("leaves", "Leaves", "#FF5C9E", "What green things turn into"),
            .percent("sky", "Dark Sky", 50, 0...100, "Deepens blue parts"),
            .percent("rest", "Color of the Rest", 60, 0...100, "0 makes everything but the leaves black and white"),
            .percent("glow", "Glow", 45, 0...150, "Bright leaves spill light around them"),
            .percent("contrast", "Contrast", 25, -50...100),
        ],
        presets: [
            EffectPreset("White Trees", ["leaves": "#FFFFFF", "rest": 0, "sky": 90, "glow": 70, "contrast": 40]),
            EffectPreset("Crimson Hills", ["leaves": "#E0243F", "rest": 75, "sky": 65, "glow": 20]),
            EffectPreset("Golden Woods", ["leaves": "#FFC94F", "rest": 80, "sky": 75, "glow": 40]), EffectPreset("Violet Meadow", ["leaves": "#B06BFF", "rest": 55, "glow": 80]),
        ],
        passes: [.run("hues", scale: 0.5) { _ in 2 }, .run("see"), .run("leaves", scale: 0.25), .blur(scale: 0.25, linear: true) { _ in 46 }, .run("effect")],
        shader: tools + """
        // Video stores color in coarse blocks. Averaged over what looks alike around it, a leaf is one color and keeps its outline.
        float4 hues(FX fx, P p) {
          bool first = fx.iter == 0; float3 v = first ? plain(fx.src()) : fx.prev().rgb; float4 sum = float4(v, 1.0) * 0.5;
          for (int i = 0; i < 16; i++) {
            float a = float(i) * 2.39996, k = sqrt((float(i) + 0.5) / 16.0) * (first ? 8.0 : 24.0); float2 uv = fx.uv + float2(cos(a), sin(a)) * k * fx.unit();
            float4 s = first ? fx.src(uv) : fx.prev(uv); float3 o = first ? plain(s) : s.rgb, d = o - v; sum += float4(o, 1.0) * s.a * exp(-dot(d, d) * 60.0);
          }
          return float4(sum.rgb / sum.a, 1.0);
        }
        // Leaves reflect infrared strongly; they are found by being greener than blue, and not much redder than green, as dry grass is
        // but orange flowers aren't. In the dark that is hard to tell.
        static float leafAt(FX fx, P p) {
          float3 v = clamp(fx.pass(0, fx.uv).rgb, 0.0, 1.0); float sum = v.r + v.g + v.b + 0.12;
          return smoothstep(0.0, 0.24, min((2.0 * v.g - v.r - v.b) / sum + 0.04, (v.g - v.b) / sum * 1.6)) * smoothstep(-0.14, -0.06, (v.g - v.r) / sum) * p.strength;
        }
        float4 see(FX fx, P p) {
          float4 c = fx.src(); float3 v = clamp(plain(c), 0.0, 1.0); float sum = v.r + v.g + v.b + 0.06, leaf = leafAt(fx, p);
          float blue = smoothstep(0.0, 0.35, (v.b - v.r) / sum) * smoothstep(-0.1, 0.05, (v.b - v.g * 0.9) / sum);
          float y = toGamma(luma(toLinear(v)) * exp2(-2.4 * p.sky * blue));
          float3 lab = rgb2oklab(v * (y + 1e-3) / (luma(v) + 1e-3)); lab.yz *= p.rest;
          float3 rest = contrasted(lab2rgb(lab), p.contrast);
          // The leaves are far brighter than they look, and keep their light and shade.
          float ir = contrasted(clamp(0.22 + 1.25 * pow(luma(v), 0.8), 0.0, 1.0), p.contrast); float3 tint = rgb2oklab(p.leaves.rgb);
          float3 k = float3(mix(tint.x * ir * 1.15, 1.0, 0.75 * smoothstep(0.72, 1.05, ir)), tint.yz * mix(min(ir * 1.5, 1.0), 0.25, smoothstep(0.65, 1.05, ir)));
          return float4(mix(rest, lab2rgb(k), leaf) * c.a, c.a);
        }
        float4 leaves(FX fx, P p) { return fx.pass(1, fx.uv) * leafAt(fx, p); }
        float4 effect(FX fx, P p) {
          float4 c = fx.pass(1, fx.uv), g = fx.prev();
          return float4(c.rgb + g.rgb * smoothstep(0.25, 0.9, max3(g.r, g.g, g.b)) * p.glow * (c.a - c.rgb * 0.85), c.a);
        }
        """)

    static let thermal = EffectDef(
        "thermal", "Heat Camera", .color,
        about: "Looks like a heat camera: cold parts are blue and black, warm ones glow orange to white, with the soft picture of such a sensor.",
        tags: ["thermal", "heat vision", "temperature", "infrared", "surveillance", "false color"],
        params: [
            .choice("palette", "Colors", "iron", [("iron", "Glowing Iron"), ("rainbow", "Rainbow"), ("ice", "Ice and Fire"), ("white", "White Is Hot"), ("black", "Black Is Hot")]),
            .percent("heat", "Heat", 0, -100...100, "Makes everything colder or hotter"),
            .percent("range", "Range", 55, 0...100, "Low shows only small differences, high spreads them over all colors"),
            .percent("skin", "Warm Colors", 45, 0...100, "Counts skin, fire and other warm colors as hot, not only bright parts"),
            .px("softness", "Softness", 9, 0...80, "Heat cameras see few details", slider: 0...40),
            .percent("detail", "Detail", 35, 0...100, "Brings the sharp edges of the real picture back in, so things stay readable"),
        ],
        presets: [
            EffectPreset("Night Watch", ["palette": "white", "softness": 6, "detail": 20, "range": 65]), EffectPreset("Rainbow Scan", ["palette": "rainbow", "range": 70]),
            EffectPreset("Ice and Fire", ["palette": "ice", "range": 75, "softness": 5]), EffectPreset("Old Sensor", ["palette": "iron", "softness": 30, "detail": 0, "range": 75]),
        ],
        passes: [.run("meter", scale: 0.02), .run("sense", scale: 0.5), .blur(scale: 0.5) { $0["softness"] }, .run("effect")],
        shader: paints + meter + """
        // How hot each part seems: bright and warm-colored is hot.
        float4 sense(FX fx, P p) {
          float4 c = fx.src(); float3 v = clamp(plain(c), 0.0, 1.0);
          float warm = clamp((v.r - v.b) * 0.9 + (v.r - v.g) * 0.25, -0.6, 0.8);
          return float4(luma(v) + warm * 0.55 * p.skin, luma(v), 0.0, 1.0) * c.a;
        }
        float4 effect(FX fx, P p) {
          float4 c = fx.src(), s = fx.prev(), m = fx.pass(0, float2(0.5)); s /= max(s.a, 1e-3);
          float t = 0.42 + (s.x - m.x) / max(m.y, 0.06) * mix(0.10, 0.40, p.range) + p.heat * 0.6;
          // The detail: where the sharp picture differs from its own blur.
          float2 d = fx.unit() * 1.5; float l = luma(fx.src(fx.uv - d).rgb) + luma(fx.src(fx.uv + d).rgb) - luma(fx.src(fx.uv + float2(d.x, -d.y)).rgb) - luma(fx.src(fx.uv + float2(-d.x, d.y)).rgb);
          float edge_ = (luma(plain(c)) - s.y) * 0.9 + abs(l); t = clamp(t + clamp(edge_, -0.3, 0.3) * p.detail, 0.0, 1.0);
          if (p.palette >= 3) return premul(float3(p.palette == 3 ? t : 1.0 - t) * float3(0.95, 0.98, 1.0), c.a);
          float3 k[5]; float at[5] = { 0.02, 0.27, 0.52, 0.78, 0.98 };
          if (p.palette == 0) { k[0] = float3(0.01, 0.0, 0.07); k[1] = float3(0.33, 0.0, 0.60); k[2] = float3(0.88, 0.17, 0.33); k[3] = float3(1.0, 0.66, 0.05); k[4] = float3(1.0, 1.0, 0.88); }
          if (p.palette == 1) { k[0] = float3(0.05, 0.02, 0.35); k[1] = float3(0.0, 0.55, 0.95); k[2] = float3(0.10, 0.80, 0.25); k[3] = float3(1.0, 0.83, 0.0); k[4] = float3(0.95, 0.10, 0.10); }
          if (p.palette == 2) { k[0] = float3(0.60, 0.95, 1.0); k[1] = float3(0.05, 0.35, 0.85); k[2] = float3(0.05, 0.04, 0.12); k[3] = float3(0.95, 0.30, 0.08); k[4] = float3(1.0, 0.93, 0.55); }
          for (int i = 0; i < 5; i++) k[i] = rgb2oklab(k[i]);
          return premul(colorPath(t, k, at), c.a);
        }
        """)

    static let nightVision = EffectDef(
        "nightVision", "Night Vision", .color,
        about: "The green, grainy, glowing picture of a night-vision scope, with sparkling noise and an optional round view.",
        tags: ["green", "military", "scope", "goggles", "spy", "surveillance", "phosphor"],
        params: [
            .percent("gain", "Gain", 55, 0...100, "How far the dark is lit up; the scope sets the rest itself"),
            .color("color", "Color", "#4DFF6A", "Green for old tubes, pale blue for new ones"),
            .percent("noise", "Noise", 45, 0...100, "Sparkling grain, strongest in the dark"),
            .percent("glow", "Glow", 55, 0...150, "Lights bloom"),
            .choice("view", "View", "two", [("full", "Full Picture"), ("one", "Round Scope"), ("two", "Goggles")], "What the eye looks through"),
            .percent("lines", "Lines", 10, 0...100, "Fine lines across the screen"),
        ],
        presets: [
            EffectPreset("Full Frame", ["view": "full", "lines": 35]), EffectPreset("Round Scope", ["view": "one"]), EffectPreset("White Tube", ["color": "#BFE4FF", "noise": 30, "lines": 0]),
            EffectPreset("Broken Amber", ["color": "#FFB43A", "noise": 90, "glow": 90, "lines": 60]),
        ],
        passes: [.run("meter", scale: 0.02), .run("bright", scale: 0.25), .blur(scale: 0.25) { _ in 26 }, .run("effect")], animated: true,
        shader: tools + meter + """
        // Light after the amplifier: the darker the scene, the more it is turned up.
        static float amplified(FX fx, P p, float4 c, float average) {
          float3 v = toLinear(max(plain(c), 0.0)); float y = dot(v, float3(0.45, 0.45, 0.10));
          float x = y * mix(0.6, 1.6, p.gain) * 0.24 / max(toLinear(average), 0.012); return pow(x / (x + 0.55), 0.75) * 1.05;
        }
        float4 bright(FX fx, P p) { float4 c = fx.src(); float y = amplified(fx, p, c, fx.pass(0, float2(0.5)).x); return float4(float3(y * smoothstep(0.45, 0.95, y)), 1.0) * c.a; }
        float4 effect(FX fx, P p) {
          float4 c = fx.src(); float y = amplified(fx, p, c, fx.pass(0, float2(0.5)).x) + fx.prev().r * p.glow * 0.7;
          // Noise of two sizes, and now and then a spark, new 24 times a second.
          float2 q = fx.pos / max(fx.px, 0.5) / 2.2 + hash21(floor(fx.time * 24.0)) * 700.0;
          float n = (vnoise(q) + vnoise(turn(q, 0.6) * 0.42 + 90.0) - 1.0) * 1.25; float2 cell = q / 3.0, spot = 0.3 + 0.4 * hash22(floor(cell));
          y += n * p.noise * 0.5 * (1.0 - 0.6 * clamp(y, 0.0, 1.0)) + step(1.0 - 0.006 * p.noise, hash12(floor(cell) + 7.0)) * smoothstep(0.3, 0.1, length(fract(cell) - spot)) * p.noise * 1.3;
          y *= 1.0 - p.lines * 0.45 * (0.5 + 0.5 * cos(fx.pos.y / max(fx.px * 4.0, 3.0) * TAU));
          float2 s = fx.centered(); float r = min(fx.aspect, 1.0), k = 1.0;
          if (p.view == 1) k = smoothstep(0.485 * r, 0.44 * r, length(s)) * (1.0 - 0.45 * smoothstep(0.2 * r, 0.47 * r, length(s)));
          if (p.view == 2) {
            float g = clamp(0.35 + 0.37 * fx.aspect, 0.55, 1.0), w = 0.43 * mix(g, 1.0, 0.5), d = length(float2(abs(s.x) - 0.27 * g, s.y));
            k = smoothstep(w, w - 0.045, d) * (1.0 - 0.45 * smoothstep(w * 0.4, w, d));
          }
          y = max(y, 0.0) * k; float3 tint = p.color.rgb / max(max3(p.color.r, p.color.g, p.color.b), 0.05);
          return premul(clamp(tint * y + float3(0.55, 0.45, 0.5) * smoothstep(0.75, 1.5, y) + tint * 0.015 * k, 0.0, 1.0), c.a);
        }
        """)

    static let invert = EffectDef(
        "invert", "Invert", .color,
        about: "Turns the picture into its negative: all of it, only its brightness while colors stay, or only its colors while light stays.",
        tags: ["negative", "opposite", "x-ray", "film negative", "dark mode"],
        params: [
            .choice("what", "Invert", "colors", [("colors", "Everything"), ("brightness", "Only Brightness"), ("hue", "Only Colors")],
                    "Only Brightness keeps red things red; Only Colors keeps the light"),
            .color("base", "Film Base", "#FFFFFF", "Colors the negative; orange-brown looks like a real strip of film"),
            .percent("contrast", "Contrast", 0, -100...100),
        ],
        presets: [EffectPreset("Film Negative", ["base": "#F0A468", "contrast": -25]), EffectPreset("Dark Mode", ["what": "brightness"]), EffectPreset("Other World", ["what": "hue"])],
        shader: tools + """
        float4 effect(FX fx, P p) {
          float4 c = fx.src(); float3 v = clamp(plain(c), 0.0, 1.0), lab = rgb2oklab(v);
          if (p.what == 0) v = 1.0 - v;
          else v = lab2rgb(p.what == 1 ? float3(1.0 - lab.x, lab.yz) : float3(lab.x, -lab.yz));
          return premul(contrasted(v, p.contrast) * p.base.rgb, c.a);
        }
        """)

    static let posterize = EffectDef(
        "posterize", "Posterize", .color,
        about: "Reduces the picture to a few flat tones with clean edges, like a screen-printed poster or a vector drawing.",
        tags: ["poster", "flat", "steps", "banding", "vector", "pop art", "reduce colors"],
        params: [
            .integer("steps", "Steps", 6, 2...24, "How many tones are left"),
            .choice("by", "Steps Of", "light", [("light", "Light and Hue"), ("channels", "Red, Green, Blue")], "The first stays close to the real colors; the second mixes louder ones"),
            .px("smooth", "Smoothing", 8, 0...40, "Melts small detail first, so areas are clean", slider: 0...20),
            .percent("color", "Color", 25, -100...150, "Paler or louder"),
            .percent("softness", "Soft Edges", 0, 0...100, "Blends the steps into each other"),
        ],
        presets: [
            EffectPreset("Three Tones", ["steps": 3, "smooth": 12, "color": 50]), EffectPreset("Loud", ["by": "channels", "steps": 3, "smooth": 6, "color": 40]),
            EffectPreset("Old Computer", ["by": "channels", "steps": 4, "smooth": 0, "color": 0]), EffectPreset("Gentle", ["steps": 9, "smooth": 9, "softness": 50, "color": 10]),
        ],
        passes: [.run("melt", scale: 0.5) { _ in 3 }, .run("effect")],
        shader: tools + """
        // Averages with neighbors of a similar color: areas get flat, edges stay.
        float4 melt(FX fx, P p) {
          float4 c = fx.prev(), sum = c; float n = 1.0; if (p.smooth < 0.5) return c;
          for (int i = 1; i < 24; i++) {
            float r = sqrt(float(i) / 23.0) * p.smooth, a = float(i) * 2.39996 + float(fx.iter); float4 s = fx.prev(fx.uv + float2(cos(a), sin(a)) * r / fx.size);
            float3 d = s.rgb - c.rgb; float w = exp(-dot(d, d) * 60.0); sum += s * w; n += w;
          }
          return sum / n;
        }
        // Rounded to whole steps, with edges one pixel wide so they don't look jagged.
        static float3 stepped(float3 t, float soft) { float3 f = fract(t), w = clamp(max(fwidth(t), soft), 0.0, 1.0) * 0.5 + 1e-4; return floor(t) + smoothstep(0.5 - w, 0.5 + w, f); }
        float4 effect(FX fx, P p) {
          float4 c = fx.src(); float3 v = clamp(plain(fx.prev()), 0.0, 1.0); float n = float(p.steps) - 1.0;
          if (p.by == 1) v = stepped(v * n, p.softness) / n;
          float3 lab = rgb2oklab(v); if (p.by == 0) lab = stepped(lab * float3(n, 17.0, 17.0), p.softness) / float3(n, 17.0, 17.0);
          return premul(lab2rgb(float3(lab.x, lab.yz * (1.0 + p.color))), c.a);
        }
        """)

    static let threshold = EffectDef(
        "threshold", "Threshold", .color,
        about: "Only two colors are left: everything darker than a level gets one, everything brighter the other, like a stencil, a photocopy or a stamp.",
        tags: ["stencil", "black and white", "two color", "ink", "photocopy", "cutout", "high contrast"],
        params: [
            .percent("level", "Level", 42, 0...100, "Brighter parts than this get the bright color"),
            .percent("softness", "Softness", 4, 0...100, "Width of the change between the two"),
            .px("smooth", "Smoothing", 3, 0...60, "Rounds the shapes and removes specks", slider: 0...20),
            .color("dark", "Dark Color", "#14121A"),
            .color("light", "Light Color", "#FFF4E2"),
            .toggle("local", "Adapt to Each Area", false, "Compares with the surroundings instead of one level: keeps shapes in dark and in bright areas"),
        ],
        presets: [
            EffectPreset("Red Stencil", ["dark": "#120708", "light": "#F2382C", "smooth": 6]), EffectPreset("Blue Stamp", ["dark": "#1C3FA8", "light": "#F4F1E6", "softness": 12, "smooth": 4]),
            EffectPreset("Comic Ink", ["local": true, "smooth": 2, "level": 44, "softness": 1, "dark": "#0B0B0F", "light": "#FFFFFF"]),
            EffectPreset("Acid Night", ["dark": "#0A0F0A", "light": "#C8FF2E", "level": 50, "smooth": 8]),
        ],
        passes: [.blur { $0["smooth"] }, .blur(scale: 0.25, input: -1) { $0.bool("local") ? 90 : 0 }, .run("effect")],
        shader: tools + """
        float4 effect(FX fx, P p) {
          float4 c = fx.src(); float y = luma(plain(fx.pass(0, fx.uv))), at = p.level;
          if (p.local) at = clamp(luma(plain(fx.prev())) + (p.level - 0.5) * 0.5, 0.04, 0.96);
          float w = max(p.softness * 0.5, fwidth(y) * 0.75) + 1e-4;
          return mix(premul(p.dark), premul(p.light), smoothstep(at - w, at + w, y)) * c.a;
        }
        """)

    static let solarize = EffectDef(
        "solarize", "Solarize", .color,
        about: "Tones turn around partway, so bright parts become dark again with a glowing line where they turn; from darkroom elegance to liquid metal.",
        tags: ["sabattier", "darkroom", "reversal", "chrome", "liquid metal", "psychedelic", "surreal"],
        params: [
            .percent("point", "Turning Point", 48, 15...90, "The brightness where tones turn around"),
            .integer("folds", "Turns", 1, 1...6, "How often tones turn: 1 is the darkroom effect, more look like polished metal"),
            .percent("color", "Color", 100, 0...200, "0 is a silver print"),
            .toggle("channels", "Each Color by Itself", true, "Red, green and blue turn separately and make new hues; off keeps the hues"),
            .percent("lines", "Edge Lines", 45, 0...100, "The bright rim where tones turn"),
            .px("smooth", "Smoothing", 0, 0...80, "Melts detail first, so tones flow like metal; many turns get a little by themselves", slider: 0...40),
            .percent("contrast", "Contrast", 35, -50...100),
        ],
        presets: [
            EffectPreset("Silver Print", ["color": 0, "channels": false, "lines": 80, "contrast": 45]),
            EffectPreset("Liquid Metal", ["folds": 3, "color": 15, "channels": false, "lines": 30, "smooth": 14, "contrast": 60]),
            EffectPreset("Acid Trip", ["folds": 3, "color": 160, "lines": 25, "smooth": 10]),
            EffectPreset("Midnight Chrome", ["folds": 2, "color": 45, "point": 40, "lines": 60, "smooth": 8, "contrast": 55]),
        ],
        passes: [.blur { max($0["smooth"], $0["folds"] * 3 - 3, 2) }, .run("effect")],
        shader: tools + """
        // Up to the turning point and down again, n times.
        static float3 folded(float3 v, float at, int n) { v = select(1.0 - 0.5 * (1.0 - v) / (1.0 - at), 0.5 * v / at, v < at) * float(n); return 1.0 - abs(1.0 - 2.0 * fract(v)); }
        float4 effect(FX fx, P p) {
          float4 c = fx.src(), b = fx.prev(); float3 v = clamp(mix(plain(c), plain(b), clamp(p.smooth / fx.px + float(p.folds) - 1.0, 0.0, 1.0)), 0.0, 1.0); float y = luma(v);
          float3 w = p.channels ? folded(v, p.point, p.folds) : v * folded(float3(y), p.point, p.folds) / max(y, 0.02);
          w = contrasted(saturateColor(fitted(w), p.color), p.contrast);
          // The rim follows the line where the picture crosses the turning point, a few pixels wide.
          float2 d = fx.unit() * 2.0, right = float2(d.x, 0), down = float2(0, d.y);
          float gx = luma(fx.prev(fx.uv + right).rgb - fx.prev(fx.uv - right).rgb), gy = luma(fx.prev(fx.uv + down).rgb - fx.prev(fx.uv - down).rgb);
          float slope = length(float2(gx, gy)) / 4.0, off = (luma(plain(b)) - p.point) / max(slope, 1e-4), rim = exp(-off * off / 5.0) * smoothstep(0.002, 0.02, slope) * p.lines;
          return premul(blendScreen(clamp(w, 0.0, 1.0), float3(rim)), c.a);
        }
        """)

    static let lut = EffectDef(
        "lut", "LUT", .color,
        about: "Applies a color look from a .cube file, the format looks and camera conversions are shared in; without a file it changes nothing.",
        tags: ["cube", "lookup table", "look", "grade", "log conversion", "preset file"],
        params: [
            ParamSpec(id: "file", name: "LUT File", kind: .lut, def: .text(""), help: "A .cube file"),
            .percent("strength", "Strength", 100, 0...150, "How much of the look is applied; above 100 exaggerates it"),
            .number("exposure", "Exposure Before", 0, -4...4, .none, "In stops: looks made for darker or brighter footage may need it", slider: -2...2),
        ],
        shader: tools + """
        // Between four of the table's colors, exactly (a filtered texture has only 256 steps): grays stay clean.
        static float3 looked(FX fx, float3 v) {
          float n = fx.lutSize - 1.0; float3 x = clamp(v, 0.0, 1.0) * n, i = min(floor(x), n - 1.0), f = x - i; uint3 o = uint3(i);
          uint3 most = f.x >= f.y && f.x >= f.z ? uint3(1, 0, 0) : (f.y >= f.z ? uint3(0, 1, 0) : uint3(0, 0, 1));
          uint3 least = f.z <= f.x && f.z <= f.y ? uint3(0, 0, 1) : (f.y <= f.x ? uint3(0, 1, 0) : uint3(1, 0, 0));
          float hi = max3(f.x, f.y, f.z), lo = min3(f.x, f.y, f.z), mid = f.x + f.y + f.z - hi - lo;
          return fx.lutT.read(o).rgb * (1.0 - hi) + fx.lutT.read(o + most).rgb * (hi - mid) + fx.lutT.read(o + 1 - least).rgb * (mid - lo) + fx.lutT.read(o + 1).rgb * lo;
        }
        float4 effect(FX fx, P p) {
          float4 c = fx.src(); float3 v = plain(c);
          if (p.exposure != 0.0) v = toGamma(rollOff(toLinear(v) * exp2(p.exposure), exp2(max(p.exposure, 0.0))));
          return premul(v + (looked(fx, v) - clamp(v, 0.0, 1.0)) * p.strength, c.a);
        }
        """)
}
