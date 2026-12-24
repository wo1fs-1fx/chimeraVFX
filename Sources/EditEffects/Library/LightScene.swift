import EditCore

/// Light that falls on the whole picture: leaks, stage lamps, the sun, shadows of a window, water and fog.
enum LightScene {
    static let lightLeak = EffectDef(
        "lightLeak", "Light Leak", .light,
        about: "Warm light leaks in from the side and drifts over the picture, as in an old film camera with a loose back.",
        tags: ["film", "burn", "analog", "vintage", "orange", "overlay", "summer", "memories", "retro", "film burn", "warm", "sunny", "old film"],
        params: [
            .percent("amount", "Amount", 100, 0...300, "How bright the leaks are"),
            .choice("type", "Type", "edge", [("edge", "From the Edge"), ("bands", "Bands"), ("spots", "Soft Spots"), ("burn", "Film Burn"), ("prism", "Prism")], "The shape of the light"),
            .angle("angle", "Side", 0, "Where the light comes in: 0 left, 90 top, 180 right"),
            .percent("size", "Size", 100, 10...300, "How far the light reaches into the picture"),
            .color("color", "Outer Color", "#FF3A12", "The color where the light is weak"),
            .color("core", "Inner Color", "#FFC04D", "The color where it is strong"),
            .number("speed", "Speed", 1, 0...10, .times, "How fast the light drifts; 0 stands still", slider: 0...4),
            .percent("flicker", "Flicker", 25, 0...100, "Quick changes in brightness, as when film runs unevenly"),
            .seed(),
        ],
        presets: [
            EffectPreset("Summer Film", ["angle": 65, "amount": 85, "size": 130, "color": "#FF6A24", "core": "#FFE08A"]),
            EffectPreset("Magenta Haze", ["color": "#E0127A", "core": "#FF8A5C", "angle": 180, "size": 125, "amount": 85]),
            EffectPreset("Passing Bands", ["type": "bands", "amount": 120, "speed": 1.6]),
            EffectPreset("Dreamy Spots", ["type": "spots", "amount": 80, "flicker": 0]),
            EffectPreset("End of the Roll", ["type": "burn", "amount": 150, "flicker": 60, "speed": 1.5]),
            EffectPreset("Glass Prism", ["type": "prism", "amount": 110, "flicker": 0]),
        ],
        animated: true, still: { $0["speed"] == 0 && $0["flicker"] == 0 },
        shader: LightKit.light + """
        float4 effect(FX fx, P p) {
          float2 dir = float2(cos(p.angle), sin(p.angle)), q = fx.centered(), o = hash21(float(p.seed) * 7.13 + fx.seed) * 60.0;
          float t = fx.time * p.speed * 0.22, deep = 0.5 * (abs(dir.x) * fx.aspect + abs(dir.y)), reach = p.size * pow(min(fx.aspect, 1.78) / 1.78, 0.75); // tall frames are narrow
          // s leads from the side into the picture, y along the side. Both are bent a little, so nothing is straight.
          float2 bend = noise2(float3(q * 1.1 + o, t)) * 0.16 + noise2(float3(q * 2.7 - o, t * 1.7)) * 0.05;
          float s = dot(q, dir) + deep + bend.x, y = dot(q, float2(-dir.y, dir.x)) + bend.y, d = 0.0; float3 light = 0.0;
          if (p.type == 0) {
            // The light gets stronger all the way to the side and beyond, so it burns out there and is deep red where it ends.
            float a = reach * (0.11 + 0.46 * vnoise(float2(y * 1.9 + o.x, t))), b = reach * (0.04 + 0.24 * vnoise(float2(y * 2.1 + o.y, t * 1.3 + 9.0)));
            d = 1.9 * exp(-pow(max(s + 0.12 * reach, 0.0) / a, 1.3)) * (0.65 + 0.7 * vnoise(float2(t * 2.3, o.x)))
              + 1.1 * exp(-max(2.0 * deep - s + 0.06 * reach, 0.0) / b) * vnoise(float2(t * 1.9, o.y + 5.0));
          } else if (p.type == 1) {
            for (int i = 0; i < 4; i++) {
              float h = hash11(o.x + float(i) * 3.7), at = fract(h + t * (0.35 + 0.5 * h)) * (2.0 * deep + 1.2) - 0.6, w = reach * (0.06 + 0.20 * hash11(o.y + float(i)));
              float x = (s + y * 0.18 * (h - 0.5) - at) / w; d += exp(-x * x) * (0.20 + 0.50 * vnoise(float2(y * 1.5 + h * 9.0, t * 3.0 + float(i))));
            }
          } else if (p.type == 2) {
            // Spots of light far out of focus: soft discs, brightest in the middle, with a faint rim.
            for (int i = 0; i < 9; i++) {
              float3 h = hash31(o.x + float(i) * 5.1); float2 at = (h.xy - 0.5) * float2(fx.aspect, 1.0) * 1.15 + noise2(float3(float(i) * 3.1, o.y, t * 1.2)) * 0.2;
              float r = reach * (0.08 + 0.20 * h.z), x = length(q + bend * 0.2 - at) / r;
              d += smoothstep(1.0, 0.72, x) * (0.30 + 0.70 * exp(-2.2 * x * x) + 0.16 * smoothstep(0.55, 0.8, x)) * 0.95 * vnoise(float2(t * 3.0, float(i) * 7.7));
            }
          } else if (p.type == 3) {
            // Tongues of light that surge from the side and draw back.
            float surge = 1.3 * vnoise(float2(t * 5.0, o.x)) - 0.05, n = vnoise(float3(q * 1.3 + o, t * 2.2)) * 0.65 + vnoise(float3(q * 2.9 - o, t * 3.0)) * 0.35;
            d = 1.7 * pow(smoothstep(0.0, 1.0, n * 0.9 + surge - s / (deep * 1.5 * p.size)), 1.6) + 0.10 * surge;
          } else {
            // Sunlight split by glass: thin curved bands, crisp on one side, red on one end and violet on the other.
            for (int i = 0; i < 4; i++) {
              float h = hash11(o.x + float(i) * 2.9), at = deep * (0.2 + 1.6 * fract(h + t * 0.16)),
                    w = reach * (0.05 + 0.13 * hash11(h * 91.0)), x = (s + y * (h - 0.5) + y * y * 0.35 - at) / w;
              float3 bow = exp(-pow((x - float3(0.62, 0.0, -0.62)) * float3(1.35, 1.6, 1.35), 2.0)) + float3(0.22, 0.0, 0.0) * exp(-pow((x + 1.05) * 2.2, 2.0));
              light += bow * smoothstep(-1.7, -0.7, x) * (0.15 + 0.85 * smoothstep(0.2, 0.8, vnoise(float2(y * 1.4 + h * 50.0, t * 2.0)))) * 0.55;
            }
          }
          float quick = vnoise(float2(fx.time * 11.0, o.x)) * 0.6 + hash11(floor(fx.time * 18.0) + o.y) * 0.4, k = p.amount * (1.0 - p.flicker * 0.8 * quick);
          // As on film: weak light has the outer color, stronger light the inner one, and only the strongest burns out to white.
          d *= k; float3 outer = toLinear(p.color.rgb), inner = toLinear(p.core.rgb); float4 c = fx.src();
          light = light * k + outer * d * 1.1 + inner * d * d * 0.9 + pow(d, 4.0) * 0.10;
          // Exposed film has little room left for other colors.
          c.rgb *= mix(float3(1.0), sqrt(mix(outer, inner, saturate(d))), 0.75 * saturate(d));
          return lightOn(c, light);
        }
        """)

    static let spotlight = EffectDef(
        "spotlight", "Spotlight", .light,
        about: "A stage lamp, standing still, swaying or searching, picks out one place and leaves the rest of the picture in the dark.",
        tags: ["stage", "theater", "beam", "follow spot", "focus", "drama", "concert", "searchlight", "vignette"],
        params: [
            .percent("darkness", "Darkness Around", 85, 0...100, "How dark the picture gets outside the light"),
            .spot("position", "Position", 63, 62, "Where the light falls; keyframe it to follow someone"),
            .px("size", "Size", 360, 20...2000, "How large the lit spot is", slider: 50...900),
            .percent("softness", "Soft Edge", 30, 0...100, "From a sharp edge to a soft pool of light"),
            .percent("brightness", "Brightness", 125, 0...300, "How bright the lit part is; 100 leaves it as it was"),
            .color("color", "Color", "#FFEBCB", "The color of the lamp"),
            .percent("beam", "Beam", 45, 0...200, "Shows the beam in slightly hazy air"),
            .choice("movement", "Movement", "still", [("still", "Stands Still"), ("sway", "Sways"), ("circle", "Circles"), ("search", "Searches")], "How the light moves by itself"),
            .number("speed", "Speed", 1, 0...10, .times, "How fast it moves", slider: 0...4).when("movement", "sway", "circle", "search"),
        ],
        presets: [
            EffectPreset("Theater", ["softness": 12, "darkness": 94, "beam": 70, "size": 330]),
            EffectPreset("Searchlight", ["movement": "search", "size": 230, "softness": 8, "beam": 110, "color": "#DCE8FF", "darkness": 92]),
            EffectPreset("Soft Focus on You", ["softness": 100, "darkness": 70, "size": 520, "beam": 0]),
            EffectPreset("Blue Stage", ["color": "#5C8DFF", "beam": 140, "brightness": 190, "movement": "sway", "darkness": 90]),
        ],
        animated: true, still: { ($0.text("movement") == "still" || $0["speed"] == 0) && $0["beam"] == 0 },
        shader: LightKit.light + """
        float4 effect(FX fx, P p) {
          float t = fx.time * p.speed; float2 go = 0.0;
          if (p.movement == 1) go = float2(sin(t * 1.3), 0.12 * cos(t * 2.6));
          if (p.movement == 2) go = float2(sin(t * 1.5), 0.7 * cos(t * 1.5));
          if (p.movement == 3) go = noise2(float3(t * 0.45, 3.0, 8.0)) * float2(2.0, 1.3);
          float2 q = fx.centered(), base = fx.centered() - fx.centered(p.position), at = base + go * 0.26, lamp = float2(base.x * 0.3, -0.95);
          // Seen from the lamp the spot is a circle; on the scene it is a little flatter.
          float r = p.size / fx.size.y, d = length((q - at) * float2(1.0, 1.08)) / r, w = 0.03 + 0.85 * p.softness;
          // Red reaches a little further into the soft edge than blue, as behind a real lens.
          float3 spot = smoothstep(float3(1.012, 1.0, 0.988) + w * 0.5, float3(1.012, 1.0, 0.988) - w, float3(d)) * (1.12 - 0.22 * min(d * d, 1.0));
          float4 c = fx.src(); float3 v = toLinear(plain(c)), lamplight = toLinear(p.color.rgb), dark = float3(0.80, 0.92, 1.15) * pow(1.0 - p.darkness, 1.9);
          v = mix(v * dark, expose(v, lamplight * p.brightness / max(glare(lamplight), 0.3)), spot);
          // The beam: a cone from the lamp that touches the spot from both sides and ends there. Dust drifts through it, and the lens of the lamp draws fine rays.
          float2 axis = at - lamp, from = q - lamp; float far = max(length(axis), r * 1.15), sine = r / far, ends = 1.0 - sine * sine;
          float along = dot(from, axis) / (far * far), side = (from.x * axis.y - from.y * axis.x) / (far * far * max(along, 0.02) * sine / sqrt(ends)), off = abs(side);
          float dust = 0.35 + 1.3 * fbm(float3(from * 3.5 - float2(0.0, fx.time * 0.06), fx.time * 0.15), 4),
                rays = 0.65 + 0.7 * vnoise(float2(side * 5.0, 3.0)) * vnoise(float2(side * 13.0, fx.time * 0.2)) * 2.0;
          float air = dust * rays * smoothstep(1.0 + w * 0.3, 0.8 - w * 0.8, off) * (1.25 - 0.6 * off * off)
            * smoothstep(ends + 0.10, ends - 0.25, along) * step(0.0, along) * (1.0 - 0.8 * spot.g);
          return lightOn(premul(toGamma(v), c.a), lamplight * air * p.beam * 0.13 / pow(0.12 + max(along, 0.0), 1.25));
        }
        """)

    static let goldenHour = EffectDef(
        "goldenHour", "Golden Hour", .light,
        about: "The light of a low evening sun from one side: warm highlights, long soft gradients, glowing haze and cooler shadows.",
        tags: ["sunset", "sunrise", "warm", "evening", "summer", "sun", "romantic", "dreamy", "sunny", "aesthetic", "glow", "sunlight"],
        params: [
            .percent("amount", "Amount", 100, 0...200, "How strong the sunlight is"),
            .spot("sun", "Sun", -6, 26, "Where the sun stands; it may lie outside the picture"),
            .percent("warmth", "Warmth", 60, 0...100, "Turns the whole picture warmer"),
            .percent("haze", "Haze", 45, 0...100, "Glowing air between the sun and the scene"),
            .percent("reach", "Reach", 100, 20...300, "How far the sunlight reaches across the picture"),
            .percent("glow", "Glow", 45, 0...100, "Bright parts shine softly"),
            .percent("shadows", "Cool Shadows", 40, 0...100, "Keeps shadows bluish, which makes the sun look warmer"),
            .color("color", "Sun Color", "#FF9A3D", "The color of the sun"),
        ],
        presets: [
            EffectPreset("Late Summer", ["amount": 120, "haze": 60, "warmth": 70]),
            EffectPreset("Pink Dusk", ["color": "#FF6F7D", "sun": .point(Vec2(104, 40)), "shadows": 70, "haze": 50]),
            EffectPreset("Hazy Backlight", ["sun": .point(Vec2(50, -8)), "haze": 90, "glow": 80, "reach": 130]),
            EffectPreset("Subtle Warmth", ["amount": 50, "haze": 20, "warmth": 50, "glow": 25]),
        ],
        passes: [.blur(scale: 0.5) { _ in 9 }, .blur(scale: 0.25, linear: true) { _ in 90 }, .run("effect")],
        shader: LightKit.light + """
        float4 effect(FX fx, P p) {
          float4 c = fx.src(); float3 g = plain(c), sun = toLinear(p.color.rgb); float2 q = fx.centered(p.sun); float d = length(q), y = luma(g);
          float near = exp(-d * 0.95 / (p.reach * min(fx.aspect, 1.0))), a = p.amount;
          // White balance: warm in the light, cool in the shadows, and a gentle S-curve so the haze doesn't leave it flat.
          float3 v = toLinear(mix(g, g * g * (3.0 - 2.0 * g), 0.28 * min(a, 1.0)));
          v = mix(v, luma(v) * (sun * 0.55 + float3(0.75, 0.52, 0.30)) * 1.5, 0.75 * p.warmth * min(a, 1.3) * near); // even a blue sky turns golden near the sun
          float3 k = mix(float3(1.0), float3(1.24, 0.98, 0.58), p.warmth * a * (0.40 + 0.60 * smoothstep(0.10, 0.75, y)) * (0.60 + 0.5 * near));
          k *= mix(float3(1.0), float3(0.86, 0.93, 1.22), p.shadows * min(a, 1.0) * smoothstep(0.45, 0.05, y));
          // What faces the sun is lit: brightness that rises towards it is taken for a surface that looks that way.
          float2 to = -q / max(d, 1e-3) / float2(fx.aspect, 1.0), e = to * 7.0 * fx.px / fx.size.y;
          float face = luma(plain(fx.pass(0, fx.uv + e))) - luma(plain(fx.pass(0, fx.uv - e)));
          k *= 1.0 + sun * a * (near * 0.75 + (near + 0.25) * 3.6 * clamp(-face, -0.12, 0.35));
          float4 wide = fx.pass(1, fx.uv); float3 soft = plain(wide);
          float3 veil = sun * (0.85 * near * near + 0.16 * near) * p.haze + soft * sun * (0.6 * p.haze * near) + soft * soft * mix(float3(1.0), sun, 0.7) * 1.1 * p.glow;
          return lightOn(premul(toGamma(expose(v, k)), c.a), veil * a);
        }
        """)

    static let haze = EffectDef(
        "haze", "Haze", .light,
        about: "Fog and hazy air with drifting wisps lie over the scene, glow around its lights and take on their color.",
        tags: ["fog", "mist", "smoke", "atmosphere", "depth", "clouds", "morning", "mystery", "horror", "foggy", "smoky", "misty", "fog machine", "spooky"],
        params: [
            .percent("amount", "Density", 55, 0...100, "How thick the fog is"),
            .choice("place", "Where", "ground", [("ground", "On the Ground"), ("horizon", "Around the Horizon"), ("everywhere", "Everywhere")], "Where the fog lies"),
            .percent("height", "Height", 52, 0...100, "How high the ground fog reaches, or how high the horizon is").when("place", "ground", "horizon"),
            .percent("softness", "Soft Border", 45, 0...100, "How gradually the fog ends").when("place", "ground", "horizon"),
            .color("color", "Color", "#C8D2E8", "The color of the fog"),
            .percent("scatter", "Take On Light", 55, 0...100, "Lights glow in the fog and give it their color"),
            .percent("wisps", "Wisps", 60, 0...100, "From even haze to drifting clouds of fog"),
            .px("size", "Wisp Size", 420, 30...4000, "How large the clouds are", slider: 100...1200),
            .number("speed", "Speed", 1, 0...10, .times, "How fast the fog drifts", slider: 0...4),
        ],
        presets: [
            EffectPreset("Morning Mist", ["place": "horizon", "height": 50, "amount": 65, "wisps": 40, "color": "#E6E4E0", "scatter": 70]),
            EffectPreset("Creepy Fog", ["amount": 90, "height": 42, "wisps": 90, "color": "#9FB4B8", "scatter": 20, "size": 520]),
            EffectPreset("City Smog", ["place": "horizon", "amount": 80, "color": "#C79A6B", "wisps": 25, "scatter": 80, "softness": 80]),
            EffectPreset("Smoke Machine", ["place": "everywhere", "amount": 55, "wisps": 100, "size": 300, "scatter": 90, "color": "#FFFFFF", "speed": 1.6]),
        ],
        passes: [.blur(scale: 0.5, linear: true) { _ in 14 }, .blur(scale: 0.25, linear: true) { _ in 170 }, .run("wisps", scale: 0.5), .run("effect")],
        animated: true, still: { $0["speed"] == 0 },
        shader: LightKit.light + """
        // Clouds that drift sideways and slowly change: noise pushed around by slower noise. Flatter on the ground than in the air.
        float4 wisps(FX fx, P p) {
          float t = fx.time * p.speed; float2 q = fx.pos / p.size * float2(1.0, p.place == 2 ? 1.0 : 1.9);
          float2 w = noise2(float3(q * 0.7, t * 0.10)) * 0.55;
          float a = fbm(float3(q + w + float2(-t * 0.10, 0.0), t * 0.09), 5), b = fbm(float3(q * 2.1 - w + float2(-t * 0.17, 3.0), t * 0.13), 4);
          return float4(smoothstep(0.24, 0.78, a * 0.68 + b * 0.32), a, 0.0, 1.0);
        }
        float4 effect(FX fx, P p) {
          float2 n = fx.pass(2, fx.uv).xy; float4 c = fx.src(); float y = fx.uv.y, top = 1.0 - p.height, soft = 0.05 + 0.75 * p.softness, k = 1.0;
          y += (n.y - 0.5) * 0.45 * p.wisps * (p.place == 2 ? 0.0 : 1.0); // clouds make the border uneven
          // On the ground it gets thicker downwards. Around the horizon it is thickest far away and thins out towards the camera and the sky.
          if (p.place == 0) k = smoothstep(top - soft * 0.4, top + soft * 0.6, y) * (0.75 + 0.35 * smoothstep(top, 1.0, y));
          if (p.place == 1) { float d = y - top; k = exp(-pow(abs(d) / (d < 0.0 ? 0.10 + 0.40 * soft : 0.16 + 0.55 * soft), 1.6)); }
          float thick = p.amount * p.amount * 4.5 * k * mix(1.0, 0.12 + 1.75 * n.x, p.wisps), clear = exp(-thick);
          float3 v = toLinear(plain(c)), near = plain(fx.pass(0, fx.uv)), wide = plain(fx.pass(1, fx.uv)), fog = toLinear(p.color.rgb);
          // Fog has no light of its own: it is as bright as what surrounds it, and lamps make bright clouds in it.
          float level = max(luma(wide), 0.02);
          float3 lit = mix(fog * mix(0.55, level, 0.55), wide * (0.55 + 0.6 * fog / max(luma(fog), 0.05)) + near * near * 0.8, p.scatter) + fog * 0.05;
          lit = 0.85 * (1.0 - exp(-lit * 1.35)); // even in front of the sun it never gets quite white
          v = mix(v, near, saturate(thick * 0.4) * (p.place == 0 ? 0.45 : 0.7)); // what lies far inside gets blurry
          return premul(toGamma(v * clear + lit * (0.85 + 0.3 * n.x) * (1.0 - clear)), c.a);
        }
        """)
}
