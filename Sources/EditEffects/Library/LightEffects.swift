import EditCore

enum LightEffects {
    static let all: [EffectDef] = [
        glow, LightScene.lightLeak, LightFlare.lensFlare, lightRays, neonEdges, LightScene.goldenHour, LightShadows.waterLight, LightShadows.windowShadows,
        bloom, halation, streaks, starGlints, LightScene.spotlight, LightScene.haze, LightEdge.lightSweep, LightPortrait.portraitLight,
        LightEdge.rimLight, LightEdge.innerGlow, LightFlash.flicker, LightFlash.strobe, LightFlash.beatFlash,
    ]

    /// The bright parts of the picture as light, for steps drawn at half size.
    private static let bright = LightKit.light + """
    // The edges of letters and cutouts shine in every color, not only where they are nearly white. `open` tells how much this is such an edge.
    static float4 edgeLight(FX fx, float4 c, float open, float gain) {
      if (open <= 0.0 || c.a <= 0.0) return c;
      float2 rim = min(fx.pos, fx.size - fx.pos) / fx.px; float l = max(luma(c.rgb), 1e-3), k = max(1.0, gain * (0.3 + 0.7 * min(l, 1.0)) / l);
      // A side of the picture that is covered from end to end is the border of a clip, and stays dark.
      if (min(rim.x, rim.y) < 20.0) {
        float full = 0.0; float2 at = clamp(fx.uv, 3.0 * fx.unit(), 1.0 - 3.0 * fx.unit());
        for (int i = 0; i < 12; i++) { float t = (float(i) + 0.5) / 12.0; full += fx.src(rim.x < rim.y ? float2(at.x < 0.5 ? 3.0 * fx.unit().x : 1.0 - 3.0 * fx.unit().x, t) : float2(t, at.y < 0.5 ? 3.0 * fx.unit().y : 1.0 - 3.0 * fx.unit().y)).a; }
        if (full > 11.0) k *= smoothstep(12.0, 20.0, min(rim.x, rim.y));
      }
      return c * mix(1.0, k, open);
    }
    // A pixel of a half-size step stands for four. A lamp may be only one of them: `one` tells how much the brightest counts against all together.
    static float brightest(FX fx, float2 uv, float one) {
      float most = 0.0, all = 0.0; for (int i = 0; i < 4; i++) { float y = glareAt(fx, uv + (float2(i & 1, i >> 1) - 0.5) * fx.texel()); most = max(most, y); all += y * 0.25; }
      return mix(all, most, one);
    }
    // What is brighter than `from`, with a soft limit. `gain` strengthens the very brightest, which video has clipped.
    static float4 brightPart(FX fx, float from, float gain) {
      float4 c = 0.0;
      for (int i = 0; i < 4; i++) {
        float2 uv = fx.uv + (float2(i & 1, i >> 1) - 0.5) * fx.texel(); float4 s = fx.src(uv); float y = glareAt(fx, uv), k = smoothstep(0.7, 0.96, y);
        c += float4(toLinear(plain(s)) * (1.0 + gain * k * k), 1.0) * s.a * smoothstep(from - 0.12, from + 0.2, y);
      }
      return c * 0.25;
    }

    """

    static let glow = EffectDef(
        "glow", "Glow", .light,
        about: "Bright parts spill light around them, which suits titles, neon signs, screens and skies.",
        tags: ["bloom", "neon", "shine", "halo", "luminous", "aura", "glowing", "soft glow", "text glow", "light"],
        params: [
            .percent("amount", "Amount", 100, 0...400, "How strong the light is"),
            .px("radius", "Radius", 44, 1...400, "How far the light reaches", slider: 1...200),
            .percent("threshold", "Threshold", 62, 0...100, "Only parts brighter than this glow"),
            .color("tint", "Tint", "#FFFFFF", "Colors the light"),
            .percent("outside", "Only Around", 40, 0...100, "Keeps the bright parts themselves as they are and lights up just their surroundings"),
        ],
        presets: [
            EffectPreset("Dreamy", ["amount": 130, "radius": 110, "threshold": 40]),
            EffectPreset("Neon Violet", ["amount": 230, "radius": 70, "threshold": 45, "tint": "#A97CFF", "outside": 70]),
            EffectPreset("Golden", ["amount": 160, "radius": 80, "threshold": 55, "tint": "#FFC36B"]),
            EffectPreset("Tight", ["amount": 180, "radius": 12, "outside": 20]),
        ],
        passes: [.run("bright", scale: 0.5), .blur(scale: 0.5, input: 0) { $0["radius"] * 0.35 }, .blur(scale: 0.25, input: 0) { $0["radius"] },
                 .blur(scale: 0.25, input: 0) { $0["radius"] * 2.4 }, .run("effect")],
        margin: { $0["radius"] * 3 },
        shader: bright + """
        float4 bright(FX fx, P p) { return brightPart(fx, p.threshold, 0.6); }
        float4 effect(FX fx, P p) {
          // A bright core and two wider skirts fall off like real light; a single blur would look like fog.
          float3 light = fx.pass(1, fx.uv).rgb * 0.7 + fx.pass(2, fx.uv).rgb * 0.6 + fx.pass(3, fx.uv).rgb * 0.4;
          light = max(light - p.outside * fx.pass(0, fx.uv).rgb, 0.0);
          return addLight(fx.src(), light * toLinear(p.tint.rgb) * p.amount * 1.3 * room(fx));
        }
        """)

    static let bloom = EffectDef(
        "bloom", "Bloom", .light,
        about: "Strong lights flood the lens: a wide, natural glow in many sizes at once, with the color of each light.",
        tags: ["glow", "lens", "hdr", "dreamy", "highlights", "light spill", "cinematic", "heavenly", "ethereal", "soft"],
        params: [
            .percent("amount", "Amount", 60, 0...300, "How much light spills"),
            .px("radius", "Spread", 170, 5...800, "How far the widest part of the glow reaches", slider: 10...400),
            .percent("focus", "Highlights Only", 60, 0...100, "At 0 the whole picture glows softly, at 100 only real lights do"),
            .percent("warmth", "Warmth", 0, -100...100, "Warmer or colder light"),
            .percent("dust", "Lens Dust", 0, 0...100, "Specks and smudges on the lens that light up in the glow"),
        ],
        presets: [
            EffectPreset("Night City", ["amount": 110, "radius": 260, "focus": 85]),
            EffectPreset("Heaven", ["amount": 150, "radius": 320, "focus": 20, "warmth": 15]),
            EffectPreset("Dusty Lens", ["amount": 140, "radius": 360, "focus": 70, "dust": 100, "warmth": 20]),
            EffectPreset("Subtle", ["amount": 25, "radius": 120]),
        ],
        passes: [.run("bright", scale: 0.5), .blur(scale: 0.5, input: 0) { $0["radius"] * 0.05 },
                 .blur(scale: 0.25, input: 0) { $0["radius"] * 0.18 }, .blur(scale: 0.25, input: 0) { $0["radius"] * 0.55 },
                 .blur(scale: 0.25, input: 0) { $0["radius"] * 1.6 }, .run("effect")],
        margin: { $0["radius"] * 2 },
        shader: bright + """
        float4 bright(FX fx, P p) { return brightPart(fx, 0.85 * p.focus - 0.2, 5.0 * p.focus); }
        // Round specks in three sizes and a few smears, always at the same places.
        static float dirt(float2 q) {
          float d = 0.0;
          for (int i = 0; i < 3; i++) {
            float2 g = q * (3.0 + 4.0 * float(i)) + float(i) * 7.3, id = floor(g); float2 at = hash22(id + float(i) * 31.0); float r = 0.10 + 0.24 * at.x * at.y;
            float e = length(fract(g) - 0.5 + (at - 0.5) * 0.5);
            d += hash12(id + 3.7) * step(0.45, hash12(id)) * smoothstep(r, r * 0.75, e) * (0.45 + 0.55 * smoothstep(0.2 * r, r, e)) * (0.8 - 0.2 * float(i));
          }
          return d + 0.35 * smoothstep(0.5, 0.9, fbm(turn(q, 0.5) * float2(2.0, 9.0), 4));
        }
        float4 effect(FX fx, P p) {
          float3 near = fx.pass(1, fx.uv).rgb * 0.40 + fx.pass(2, fx.uv).rgb * 0.38,
                 far = saturateColor(fx.pass(3, fx.uv).rgb * 0.30 + fx.pass(4, fx.uv).rgb * 0.34, 1.35);
          float3 warm = mix(float3(1.0), p.warmth > 0.0 ? float3(1.25, 0.95, 0.60) : float3(0.62, 0.95, 1.30), abs(p.warmth));
          float3 light = near + far * warm; if (p.dust > 0.0) light += far * warm * dirt(fx.centered()) * p.dust * 4.0;
          return addLight(fx.src(), light * p.amount * 1.2 * room(fx));
        }
        """)

    static let halation = EffectDef(
        "halation", "Halation", .light,
        about: "A red-orange fringe around bright edges, as when light bounces back inside film, makes digital video look like it was shot on film.",
        tags: ["film", "analog", "red glow", "cinema", "vintage", "fringe"],
        params: [
            .percent("amount", "Amount", 60, 0...300, "How strong the fringe is"),
            .px("radius", "Radius", 20, 1...150, "How far the fringe reaches", slider: 2...80),
            .percent("threshold", "Threshold", 66, 0...100, "Only parts brighter than this get a fringe"),
            .color("color", "Color", "#FF4A16", "Film gives red to orange"),
            .percent("soften", "Soften Lights", 30, 0...100, "Takes the hard video edge off highlights"),
        ],
        presets: [
            EffectPreset("Subtle Film", ["amount": 30, "radius": 14, "threshold": 70, "soften": 20]),
            EffectPreset("Night Film", ["amount": 160, "radius": 34, "threshold": 50, "soften": 55]),
            EffectPreset("Expired Roll", ["amount": 200, "radius": 60, "threshold": 45, "color": "#FF2E3A", "soften": 80]),
        ],
        passes: [.run("bright", scale: 0.5), .blur(scale: 0.5, input: 0) { $0["radius"] * 0.6 }, .blur(scale: 0.25, input: 0) { $0["radius"] * 2 }, .run("effect")],
        margin: { $0["radius"] * 3 },
        shader: bright + """
        float4 bright(FX fx, P p) { return brightPart(fx, p.threshold, 1.5); }
        float4 effect(FX fx, P p) {
          float4 c = fx.src(), near = fx.pass(1, fx.uv); float3 v = plain(c), red = toLinear(p.color.rgb); float level = glare(v), edge = max(p.threshold, 0.55);
          c = premul(mix(v, asPicture(float4(near.rgb, 1.0)).rgb, 0.6 * p.soften * smoothstep(0.7, 1.0, level)), c.a);
          // It only shows where the picture itself is darker. Close to the edge the fringe turns yellow, further out it is deep red.
          float dim = 1.0 - smoothstep(edge - 0.15, edge + 0.15, level) * c.a, inner = luma(near.rgb) * dim, outer = luma(fx.pass(2, fx.uv).rgb) * dim;
          // Small lamps show it as much as large bright areas do, so narrow gaps between bright parts don't fill up with red.
          inner /= 1.0 + 3.5 * inner; outer /= 1.0 + 3.5 * outer;
          return addLight(c, (inner * 1.6 * (red + float3(0.0, 0.10, 0.01)) + outer * 1.7 * red) * p.amount * 1.4 * room(fx));
        }
        """)

    static let neonEdges = EffectDef(
        "neonEdges", "Neon Edges", .light,
        about: "Everything turns dark and its outlines light up as glowing neon tubes.",
        tags: ["outline", "tubes", "sign", "night", "edge glow", "line art", "outlines", "glowing lines", "edges", "drawing", "cyberpunk"],
        params: [
            .percent("glow", "Glow", 100, 0...300, "How much light the tubes give off"),
            .px("thickness", "Thickness", 5, 1...20, "How thick the tubes are", slider: 1...12),
            .percent("detail", "Detail", 55, 0...100, "From only the strongest outlines to every small edge"),
            .percent("darken", "Darken Picture", 80, 0...100, "How dark the picture behind the tubes gets"),
            .choice("coloring", "Colors", "picture", [("picture", "From the Picture"), ("one", "One Color"), ("two", "Two Colors"), ("rainbow", "Rainbow")], "What color the tubes have"),
            .color("color", "Color", "#FF3DAE", "The color of the tubes").when("coloring", "one", "two"),
            .color("color2", "Second Color", "#29D8FF", "The other tubes have this one").when("coloring", "two"),
            .number("speed", "Color Speed", 0.15, 0...4, .times, "How fast the rainbow travels", slider: 0...1).when("coloring", "rainbow"),
        ],
        presets: [
            EffectPreset("Pink and Blue", ["coloring": "two", "darken": 92, "glow": 130]),
            EffectPreset("Rainbow", ["coloring": "rainbow", "darken": 90]),
            EffectPreset("Blueprint Light", ["coloring": "one", "color": "#59C8FF", "thickness": 3, "detail": 75, "darken": 96, "glow": 75]),
            EffectPreset("Over the Picture", ["darken": 25, "glow": 140, "thickness": 6, "detail": 40]),
        ],
        passes: [.blur { max(3, $0["thickness"] * 0.8) + (100 - $0["detail"]) * 0.09 }, .run("bends"), .run("crowd", scale: 0.5), .blur(scale: 0.25) { _ in 26 }, .run("tubes"),
                 .blur(scale: 0.5) { 5 + $0["thickness"] * 2 }, .blur(scale: 0.25, input: 4) { 40 + $0["thickness"] * 8 }, .run("effect")],
        animated: true, still: { $0.text("coloring") != "rainbow" || $0["speed"] == 0 }, margin: { _ in 90 },
        shader: LightKit.light + """
        // Dark parts are stretched, so a wood in the shade has outlines like a roof in the sun.
        static float tone(FX fx, float2 uv) { float4 c = fx.pass(0, uv); float3 v = c.rgb; float y = 0.6 * luma(v) + 0.4 * max3(v.r, v.g, v.b); return 1.9 * y / (y + 0.9) + 0.35 * c.a; }
        // How the brightness bends at each point (x), and its slope for one reference pixel (yz). An outline runs where the bend changes sign, exactly in the middle of an edge.
        float4 bends(FX fx, P p) {
          float step_ = max(fx.px * 1.5, 1.0); float2 e = step_ / fx.size;
          float c = tone(fx, fx.uv), l = tone(fx, fx.uv - float2(e.x, 0)), r = tone(fx, fx.uv + float2(e.x, 0)),
                u = tone(fx, fx.uv - float2(0, e.y)), d = tone(fx, fx.uv + float2(0, e.y));
          return float4(l + r + u + d - 4.0 * c, float2(r - l, d - u) * fx.px / (2.0 * step_), 1.0);
        }
        // The slopes around a point: how many there are, and whether they lead the same way. Windows, leaves and feathers have many in all directions, an outline has one.
        float4 crowd(FX fx, P p) { float2 g = fx.prev().yz * 10.0; return float4(g.x * g.x, g.y * g.y, g.x * g.y, 1.0); }
        static float3 paint(FX fx, P p, float2 slope) {
          if (p.coloring == 0) { float3 v = plain(fx.src()) + 0.02, h = rgb2hsv(max(v, plain(fx.pass(0, fx.uv)))); return hsv2rgb(float3(h.x, min(h.y * 1.7 + 0.12, 1.0), 1.0)); }
          float2 q = fx.centered();
          if (p.coloring == 1) return p.color.rgb;
          if (p.coloring == 2) return mixColor(p.color.rgb, p.color2.rgb, smoothstep(0.25, 0.75, 0.5 + 0.8 * (q.x * 0.6 + q.y * 0.5) + 0.25 * sin(3.0 * atan2(slope.y, slope.x))));
          return hsv2rgb(float3(fract(q.x * 0.6 + q.y * 0.35 - fx.time * p.speed), 0.85, 1.0));
        }
        float4 tubes(FX fx, P p) {
          float2 e = max(fx.px * 1.0, 1.0) / fx.size; float4 b = fx.pass(1, fx.uv), k = fx.prev();
          float2 g = float2(fx.pass(1, fx.uv + float2(e.x, 0)).x - fx.pass(1, fx.uv - float2(e.x, 0)).x,
                            fx.pass(1, fx.uv + float2(0, e.y)).x - fx.pass(1, fx.uv - float2(0, e.y)).x) / (2.0 * e * fx.size);
          // `rise` is how much the brightness changes across the edge, whatever the blur made of it.
          float far = abs(b.x) / max(length(g), 1e-6), slope = length(b.yz), rise = slope * (max(3.0, p.thickness / fx.px * 0.8) + (1.0 - p.detail) * 9.0) * 1.25, from = mix(0.13, 0.02, p.detail);
          float all = k.x + k.y, same = length(float2(k.x - k.y, 2.0 * k.z)) / max(all, 1e-5), alone = slope * slope * 100.0 / max(all, 1e-5);
          float clear = mix(smoothstep(0.15, 0.65, same) * smoothstep(1.0, 3.2, alone), 1.0, p.detail * p.detail * p.detail);
          // Thinner than a pixel, a tube keeps a pixel's width and gives less light.
          float w = p.thickness * 0.5, wide = max(w, 0.6), line = smoothstep(wide + 0.8, max(wide - 0.8, 0.0), far) * smoothstep(from, from * 3.0, rise) * clear * pow(w / wide, 0.8);
          return float4(toLinear(paint(fx, p, b.yz)) * line, line);
        }
        float4 effect(FX fx, P p) {
          float4 c = fx.src(), t = fx.pass(4, fx.uv); c.rgb *= mix(1.0, 0.10, p.darken) * mix(1.0, 0.5 + luma(plain(c)), p.darken);
          float3 light = (fx.pass(5, fx.uv).rgb * 2.8 + fx.pass(6, fx.uv).rgb * 4.4) * p.glow;
          // The gas in the middle of a tube is almost white.
          return addLight(c, (light + t.rgb * 3.0 + t.a * t.a * 0.6) * room(fx));
        }
        """)

    static let lightRays = EffectDef(
        "lightRays", "Light Rays", .light,
        about: "Beams of light stream out of the bright parts, away from a point: sun through clouds, stage light through smoke, a title that shines.",
        tags: ["god rays", "beams", "sun", "volumetric", "crepuscular", "shine", "sunbeam", "heaven", "sunshine", "rays", "holy", "dust"],
        params: [
            .percent("amount", "Amount", 100, 0...400, "How bright the beams are"),
            .spot("source", "Light Source", 32, 44, "The point the beams come from; it may lie outside the picture"),
            .percent("length", "Length", 65, 0...100, "How far the beams reach"),
            .percent("threshold", "Threshold", 58, 0...100, "Only parts brighter than this send out beams"),
            .percent("beams", "Separate Beams", 55, 0...100, "From an even shine to clearly separate beams"),
            .number("speed", "Speed", 0.4, 0...5, .times, "How fast the beams shimmer; 0 stands still", slider: 0...2),
            .color("tint", "Tint", "#FFE2B8", "Colors the beams"),
        ],
        presets: [
            EffectPreset("Sun Through Clouds", ["amount": 160, "source": .point(Vec2(50, -20)), "length": 85, "threshold": 45, "beams": 80]),
            EffectPreset("Shining Title", ["amount": 180, "source": .point(Vec2(50, 50)), "length": 45, "threshold": 30, "beams": 30, "tint": "#FFFFFF"]),
            EffectPreset("Blue Stage", ["amount": 200, "source": .point(Vec2(50, -10)), "length": 90, "threshold": 40, "beams": 100, "tint": "#7FB2FF", "speed": 1]),
        ],
        passes: [.run("bright", scale: 0.5), .run("steps", scale: 0.5), .run("fill", scale: 0.5), .run("effect")],
        animated: true, still: { $0["speed"] == 0 || $0["beams"] == 0 }, margin: { $0["length"] * 5 },
        shader: bright + """
        constant int LONG = 48;
        // Along a beam, t from 0 to 1 leads from here towards the source.
        static float2 way(FX fx, P p, float t) { return fx.uncentered(fx.centered(p.source) * exp(-t * p.length * 2.2), p.source); }
        float4 bright(FX fx, P p) {
          float2 q = fx.centered(p.source); float a = atan2(q.y, q.x), t = fx.time * p.speed;
          float2 round = float2(cos(a), sin(a)); // noise on a circle has no seam
          float n = vnoise(float3(round * 7.0, t * 0.5)) * 0.55 + vnoise(float3(round * 21.0 + 9.0, t)) * 0.45;
          return brightPart(fx, p.threshold, 2.0) * mix(1.0, smoothstep(0.30, 0.75, n) * 1.9, p.beams);
        }
        float4 steps(FX fx, P p) {
          float4 c = 0.0; float n = 0.0;
          for (int i = 0; i < LONG; i++) { float t = (float(i) + 0.5) / float(LONG), w = exp(-2.2 * t) * (1.0 - t); c += fx.prev(way(fx, p, t)) * w; n += w; }
          return c / n;
        }
        float4 fill(FX fx, P p) {
          float4 c = 0.0;
          for (int i = -6; i <= 6; i++) { float x = float(i) / 7.0; c += fx.prev(way(fx, p, x / float(LONG))) * (1.0 - abs(x)); }
          return c / 7.0;
        }
        float4 effect(FX fx, P p) { return addLight(fx.src(), fx.prev().rgb * toLinear(p.tint.rgb) * p.amount * 1.7 * room(fx)); }
        """)

    static let streaks = EffectDef(
        "streaks", "Light Streaks", .light,
        about: "Long thin lines of light shoot sideways out of lamps and highlights, as with a widescreen movie lens.",
        tags: ["anamorphic", "flare", "lens", "blue streak", "cinematic", "sci-fi", "headlights", "movie lens", "horizontal", "car lights", "night"],
        params: [
            .percent("amount", "Amount", 100, 0...400, "How bright the streaks are"),
            .px("length", "Length", 620, 10...4000, "How far the streaks reach to each side", slider: 50...1600),
            .percent("threshold", "Threshold", 72, 0...100, "Only lights brighter than this streak"),
            .angle("angle", "Angle", 0, "0 is sideways, 90 up and down"),
            .color("color", "Color", "#3D7BFF", "The color of the streaks"),
            .percent("colorize", "Colorize", 70, 0...100, "From the light's own color to the chosen one"),
            .px("softness", "Thickness", 2, 0...40, "Makes the streaks thicker and softer", slider: 0...20),
        ],
        presets: [
            EffectPreset("Blue Movie", ["amount": 160, "length": 1100]),
            EffectPreset("Golden", ["color": "#FFA63D", "length": 700, "amount": 130]),
            EffectPreset("Own Colors", ["colorize": 0, "amount": 140, "length": 500]),
            EffectPreset("Pillars of Light", ["angle": 90, "length": 500, "colorize": 20, "softness": 6, "amount": 130]),
        ],
        passes: [.run("bright", scale: 0.5), .blur(scale: 0.5) { $0["softness"] * 2 }, .run("steps", scale: 0.5), .run("fill", scale: 0.5), .run("effect")],
        margin: { $0["length"] * 0.7 },
        shader: bright + """
        constant int LONG = 48;
        static float2 way(FX fx, P p, float t) { return fx.uv + float2(cos(p.angle), sin(p.angle)) * t * p.length / fx.size; }
        // Large bright areas would only smear: what sticks out from above and below counts most. Fine lines across the lens split wide streaks into many thin ones.
        float4 bright(FX fx, P p) {
          float2 up = float2(-sin(p.angle), cos(p.angle)), d = up * 12.0 * fx.px / fx.size;
          float open = 1.0 - min(fx.src(fx.uv + d).a, fx.src(fx.uv - d).a); float4 c = edgeLight(fx, brightPart(fx, p.threshold * (1.0 - 0.4 * open), 8.0), open, 4.0);
          float level = brightest(fx, fx.uv, 0.0), side = max(glareAt(fx, fx.uv + d), glareAt(fx, fx.uv - d));
          float y = dot(fx.pos, up) / max(fx.px, 0.5), n = vnoise(float2(y / 3.1, 1.0)) * vnoise(float2(y / 11.0, 7.0));
          return c * mix(0.06, 1.0, smoothstep(0.0, 0.3, level - side)) * mix(1.0, 9.0 * n * n + 0.12, exp(-p.softness / fx.px * 0.12));
        }
        float4 steps(FX fx, P p) {
          float4 c = 0.0;
          for (int i = -LONG; i <= LONG; i++) {
            float t = float(i) / float(LONG), a = 1.0 - abs(t);
            c += fx.prev(way(fx, p, t)) * (exp(-9.0 * abs(t)) * 1.6 + exp(-2.5 * abs(t)) * 0.45) * a;
          }
          return c / float(LONG);
        }
        float4 fill(FX fx, P p) {
          float4 c = 0.0;
          for (int i = -8; i <= 8; i++) { float x = float(i) / 9.0; c += fx.prev(way(fx, p, x / float(LONG))) * (1.0 - abs(x)); }
          return c / 9.0;
        }
        float4 effect(FX fx, P p) {
          float3 s = fx.prev().rgb; float y = glare(s); float3 tint = toLinear(p.color.rgb);
          // The hottest streaks burn out to white in the middle.
          s = mix(s, y * (tint * 1.6 / max(glare(tint), 0.15) * 0.6 + 0.05) , p.colorize) + 0.10 * y * y;
          return addLight(fx.src(), s * p.amount * 5.0 * room(fx));
        }
        """)

    static let starGlints = EffectDef(
        "starGlints", "Star Glints", .light,
        about: "Small lights sparkle as stars with 4, 6 or 8 points, as with a star filter on the lens, for jewelry, water, city lights and Christmas.",
        tags: ["sparkle", "cross filter", "twinkle", "glitter", "diamond", "bling", "y2k", "starburst", "sparkles", "stars", "shiny", "magic", "christmas"],
        params: [
            .percent("amount", "Amount", 100, 0...400, "How bright the stars are"),
            .choice("points", "Points", "4", [("4", "4"), ("6", "6"), ("8", "8")], "How many rays each star has"),
            .px("length", "Length", 90, 4...800, "How long the rays are", slider: 10...300),
            .percent("threshold", "Threshold", 66, 0...100, "Only lights brighter than this sparkle"),
            .angle("rotation", "Rotation", 45, "Turns the stars"),
            .percent("twinkle", "Twinkle", 50, 0...100, "How much the stars flicker"),
            .number("speed", "Twinkle Speed", 1, 0...10, .times, "How fast they flicker", slider: 0...4).when("twinkle", over: 0),
            .percent("rainbow", "Rainbow Tips", 35, 0...100, "Splits the ends of the rays into colors"),
        ],
        presets: [
            EffectPreset("Diamonds", ["points": "8", "length": 140, "amount": 150, "rainbow": 80]),
            EffectPreset("Pop Star", ["points": "4", "rotation": 0, "length": 200, "amount": 170, "twinkle": 70, "rainbow": 0]),
            EffectPreset("Christmas", ["points": "6", "rotation": 30, "length": 110, "twinkle": 80, "speed": 1.6]),
        ],
        passes: [.run("bright", scale: 0.5), .run("steps", scale: 0.5), .run("fill", scale: 0.5), .blur(scale: 0.25, input: 0) { $0["length"] * 0.8 }, .run("effect")],
        animated: true, still: { $0["twinkle"] == 0 || $0["speed"] == 0 }, margin: { $0["length"] },
        shader: bright + """
        constant int LONG = 14;
        // Small spots of light that stand out from what is around them, twinkling each in its own time.
        float4 bright(FX fx, P p) {
          float level = brightest(fx, fx.uv, 0.5), open = 0.0; float3 top = 0.0;
          // The three brightest of eight neighbors: a line or an edge has bright ones along it, a spot has none.
          for (int i = 0; i < 8; i++) {
            float a = float(i) * TAU / 8.0 + 0.2; float2 uv = fx.uv + float2(cos(a), sin(a)) * 13.0 * fx.unit(); float full = fx.src(uv).a, v = glareAt(fx, uv) * full; open += (1.0 - full) / 8.0;
            top = v > top.x ? float3(v, top.xy) : (v > top.y ? float3(top.x, v, top.y) : float3(top.xy, max(top.z, v)));
          }
          // On titles the corners of the letters sparkle. They are smaller than lamps, so they get more.
          open = smoothstep(0.2, 0.5, open);
          float4 c = edgeLight(fx, brightPart(fx, p.threshold * (1.0 - 0.4 * open), 10.0), open, 60.0) * smoothstep(0.08, 0.45, level - (top.x + top.y + top.z) / 3.0);
          float2 q = fx.pos / fx.px / 26.0; float t = fx.time * p.speed * 2.2;
          float beat = vnoise(float3(q, t)) * 0.6 + vnoise(float3(q * 1.7 + 5.0, t * 1.9)) * 0.4;
          float rank = vnoise(q * 0.8 + 31.0); // some lights are always stronger than others
          return c * (0.05 + 3.2 * smoothstep(0.45, 0.85, rank)) * mix(1.0, 0.1 + 2.4 * smoothstep(0.3, 0.8, beat), p.twinkle);
        }
        static float2 ray(P p, int i) {
          int n = p.points == 0 ? 2 : (p.points == 1 ? 3 : 4); float a = p.rotation + PI * float(i) / float(n);
          return i < n ? float2(cos(a), sin(a)) : float2(0.0);
        }
        // Each channel holds one line through the stars, so all of them fit into one picture.
        float4 steps(FX fx, P p) {
          float4 c = 0.0;
          for (int k = 0; k < (p.points + 2); k++) {
            float2 d = ray(p, k) * p.length / fx.size; float s = 0.0;
            for (int i = -LONG; i <= LONG; i++) { float t = float(i) / float(LONG); s += luma(fx.prev(fx.uv + d * t).rgb) * exp(-4.5 * abs(t)) * (1.0 - abs(t)); }
            c[k] = s;
          }
          return c / float(LONG);
        }
        float4 fill(FX fx, P p) {
          float4 c = 0.0;
          for (int k = 0; k < (p.points + 2); k++) {
            float2 d = ray(p, k) * p.length / fx.size / float(LONG); float s = 0.0;
            for (int i = -5; i <= 5; i++) { float x = float(i) / 6.0; s += fx.prev(fx.uv + d * x)[k] * (1.0 - abs(x)); }
            c[k] = s / 6.0;
          }
          return c;
        }
        float4 effect(FX fx, P p) {
          float4 r = fx.pass(2, fx.uv) * p.amount * 5.0, near = fx.prev(); r = r * r / (r + 0.02) ;
          float3 own = near.rgb / max(max3(near.r, near.g, near.b), 1e-4), light = 0.0;
          for (int k = 0; k < 4; k++) {
            // The fainter the ray, the further out it is: its color runs through the rainbow towards the tip.
            float3 band = 0.25 + 1.3 * rainbow(0.55 + 0.30 * log2(max(r[k], 1e-4))); light += r[k] * mix(float3(1.0), band, p.rainbow * smoothstep(0.7, 0.1, r[k]));
          }
          return addLight(fx.src(), light * mix(float3(1.0), own, 0.6));
        }
        """)
}
