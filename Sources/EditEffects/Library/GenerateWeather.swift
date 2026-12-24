import EditCore

/// Weather to lay over a picture: rain, snow, dust, fog and lightning. All of them are see-through where there is nothing.
extension GenerateEffects {
    static let rain = EffectDef(
        "rain", "Rain", .generate, kind: .generator,
        about: "Falling rain in many layers of depth, with wind and splashes on the ground, to lay over a shot and make the weather turn.",
        tags: ["weather", "storm", "water", "drops", "wet", "sad", "noir", "overlay", "atmosphere"],
        params: [
            .percent("amount", "Amount", 60, 0...100, "From drizzle to downpour"),
            .number("speed", "Speed", 1, 0...4, .times, "Low values look like slow motion", slider: 0...2),
            .percent("length", "Streak Length", 100, 5...300, "Short drops or long lines"),
            .percent("size", "Thickness", 100, 30...300, "How thick the streaks are"),
            .angle("wind", "Wind", 9, "Slants the rain; 0 falls straight down"),
            .percent("splashes", "Splashes", 35, 0...100, "Drops hitting the ground along the bottom; 0 when no ground is in view"),
            .percent("mist", "Mist", 30, 0...100, "Spray that hangs in the air"),
            .color("color", "Color", "#DDE8F4", "The drops, the splashes and the mist"),
            .seed(),
        ],
        presets: [
            EffectPreset("Drizzle", ["amount": 30, "length": 60, "size": 70, "wind": 4, "splashes": 15, "mist": 15]),
            EffectPreset("Cloudburst", ["amount": 100, "length": 140, "wind": 18, "mist": 70, "splashes": 100, "size": 120]),
            EffectPreset("Slow Motion", ["amount": 80, "speed": 0.12, "length": 26, "size": 190, "wind": 3, "mist": 20]),
            EffectPreset("Neon Rain", ["color": "#7CE7FF", "length": 170, "size": 90, "amount": 75, "mist": 45]),
        ],
        animated: true,
        shader: kit + """
        // Drops that hit the ground: rings that widen, and a few beads thrown up. The ground is a plane seen from above, so far splashes are small.
        static float splash(FX fx, P p) {
          const float sky = 0.60, high = 0.30, cell = 0.115; float below = fx.uv.y - sky; if (below < 0.10) return 0.0;
          float z = high / below, unit = z / fx.size.y, s = 0.0; float2 w = float2(fx.centered().x * z, z), id = floor(w / cell);
          for (int y = -2; y <= 1; y++) for (int x = -1; x <= 1; x++) {
            float2 i = id + float2(x, y); float3 h = hash32(i + float(p.seed) * 7.0);
            float beat = fx.time * mix(1.1, 2.0, h.x) * mix(1.0, p.speed, step(p.speed, 1.0)) + h.y * 9.0, n = floor(beat), f = beat - n;
            float3 k = hash33(float3(i, n)); if (k.z > p.amount * 1.15) continue;
            float2 at = (i + 0.1 + 0.8 * k.xy) * cell, d = w - at; float r = 0.030 * sqrt(f) * (0.6 + 0.7 * h.z), l = length(d), wide = 0.0010 + unit * z * 1.1;
            s += exp(-pow((l - r) / wide, 2.0)) * (1.0 - f) * (1.0 - f) * 0.55 * smoothstep(0.0, 0.05, f);
            // The beads stand upright on the ground where the drop fell.
            float a = f / 0.45; if (a > 1.0) continue; float2 up = float2(fx.centered().x - at.x / at.y, sky + high / at.y - fx.uv.y) * at.y;
            for (int j = 0; j < 4; j++) {
              float g = float(j) - 1.5, tall = 0.022 + 0.018 * hash12(float2(g, n + h.x)); float2 b = float2(g * 0.011 * a, tall * 4.0 * a * (1.0 - a));
              float2 e = up - b; s += exp(-dot(e, e) / pow(0.0017 + unit * 0.5, 2.0)) * (1.0 - a) * 0.9;
            }
          }
          return s * smoothstep(0.10, 0.17, below);
        }
        float4 effect(FX fx, P p) {
          float2 q = turn(fx.centered(), p.wind); float t = fx.time * p.speed, unit = 1.0 / fx.size.y, clear_ = 1.0, seed = float(p.seed) * 3.7;
          const int N = 9;
          for (int i = 0; i < N; i++) {
            // Near drops are long, quick, wide and out of focus; far ones are a fine drizzle.
            float k = float(i) / float(N - 1), lean = (hash11(float(i) + seed) - 0.5) * 0.05; float2 g = turn(q, lean);
            float wide = mix(0.009, 0.11, k * k), len = mix(0.045, 0.40, k * sqrt(k)) * p.length * mix(0.4, 1.0, min(p.speed + 0.2, 1.0)),
                gap = max(mix(0.30, 1.2, k), len * 1.25);
            float x = g.x / wide + float(i) * 13.1 + seed, col = floor(x); float2 c = hash22(float2(col, float(i) + seed));
            float y = g.y / gap - t * mix(1.1, 3.1, k) * (0.85 + 0.3 * c.x) / gap + c.y * 57.0, n = floor(y);
            float3 h = hash33(float3(col, n, float(i) + seed)); if (h.x > p.amount * (1.05 - 0.35 * k)) continue;
            float thick = mix(0.00055, 0.0036, k * k) * p.size, soft = max(thick, unit * 0.6), dx = (x - col - 0.2 - 0.6 * h.y) * wide,
                a = (y - n) * gap / len - h.z * (gap / len - 1.0);
            if (a < 0.0 || a > 1.0) continue;
            float body = pow(a, 0.8) * smoothstep(1.0, 0.86, a);
            clear_ *= 1.0 - body * exp(-dx * dx / (soft * soft)) * mix(0.60, 0.40, k) * min(thick / soft, 1.0) * (0.55 + 0.9 * h.y);
          }
          float a = 1.0 - clear_; a = 1.0 - (1.0 - a) * (1.0 - clamp(splash(fx, p) * p.splashes, 0.0, 0.85));
          // Spray: thicker toward the ground, in slow veils that the gusts push along.
          float veil = 0.5 + 0.5 * sfbm(float3(q * float2(1.1, 2.2) + float2(t * 0.35 * sin(p.wind) * 3.0, -t * 0.20), t * 0.15), 3);
          a = 1.0 - (1.0 - a) * (1.0 - p.mist * (0.08 + 0.30 * veil) * mix(0.35, 1.0, smoothstep(0.0, 1.0, fx.uv.y)) * p.amount);
          return premul(p.color.rgb, clamp(a, 0.0, 1.0) * p.color.a);
        }
        """)

    static let snow = EffectDef(
        "snow", "Snow", .generate, kind: .generator,
        about: "Snowflakes that drift down in many layers of depth, the near ones large and out of focus, from a few quiet flakes to a blizzard.",
        tags: ["winter", "christmas", "weather", "flakes", "cold", "blizzard", "ash", "overlay", "holiday"],
        params: [
            .percent("amount", "Amount", 60, 0...100, "From a few flakes to a blizzard"),
            .number("speed", "Speed", 1, 0...10, .times, "How fast they fall", slider: 0...4),
            .percent("size", "Size", 100, 25...400, "Of the flakes"),
            .percent("wind", "Wind", 15, -200...200, "Pushes the snow sideways"),
            .percent("sway", "Sway", 50, 0...100, "How much single flakes wander"),
            .percent("blur", "Near Blur", 60, 0...100, "How far out of focus the near flakes are"),
            .choice("flakes", "Flakes", "soft", [("soft", "Soft"), ("crystal", "Crystals")], "Soft dots, or small stars of ice where they are near"),
            .color("color", "Color", "#FFFFFF", "The color of the flakes"),
            .seed(),
        ],
        presets: [
            EffectPreset("Quiet Night", ["amount": 30, "speed": 0.6, "size": 80, "wind": 5]),
            EffectPreset("Blizzard", ["amount": 100, "speed": 4, "wind": 150, "size": 90, "sway": 20]),
            EffectPreset("Big Soft Flakes", ["amount": 55, "size": 220, "speed": 0.8, "blur": 85]),
            EffectPreset("Crystals", ["flakes": "crystal", "size": 230, "blur": 0, "amount": 70, "speed": 0.7]),
            EffectPreset("Falling Ash", ["color": "#8E8A86", "speed": 0.45, "size": 130, "sway": 90, "wind": -20]),
        ],
        animated: true,
        shader: kit + """
        // A star of six arms with side twigs; how much of the pixel it covers. d is in units of the arm's length.
        static float crystal(float2 d, float kind, float unit) {
          float a = atan2(d.y, d.x), r = length(d); if (r > 1.15) return 0.0; a = abs(fract(a / TAU * 6.0 + 0.5) - 0.5) * TAU / 6.0;
          float2 q = r * float2(cos(a), sin(a)); const float w = 0.045;
          float s = sdSegment(q, float2(0.0), float2(1.0, 0.0)); s = min(s, sdSegment(q, float2(0.52, 0.0), float2(0.52 + 0.20, 0.27 + 0.1 * kind)));
          s = min(s, sdSegment(q, float2(0.76, 0.0), float2(0.76 + 0.12, 0.17))); s = min(s, sdSegment(q, float2(0.26, 0.0), float2(0.26 + 0.12 * kind, 0.14)));
          return clamp((w - s) / unit + 0.5, 0.0, 1.0);
        }
        float4 effect(FX fx, P p) {
          float2 q = fx.centered(); float t = fx.time * p.speed, unit = 1.0 / fx.size.y, clear_ = 1.0, seed = float(p.seed) * 5.3; const int N = 16;
          for (int i = 0; i < N; i++) {
            float k = float(i) / float(N - 1), near = k * k * k, cell = mix(0.034, 0.36, near) * max(1.0, sqrt(p.size))
                * (0.92 + 0.16 * hash11(float(i) + 4.0)), fall = mix(0.045, 0.32, k * k);
            float2 g = turn(q, (hash11(float(i) * 3.0) - 0.5) * 0.3);
            g += float2(-p.wind * fall * 1.7, -fall) * t + 0.04 * p.sway * float2(sin(t * 0.7 + g.y * 2.0 + float(i)), 0.0);
            g = g / cell + float2(float(i) * 7.3 + seed, float(i) * 3.9);
            float col = floor(g.x); g.y += hash11(col + float(i) * 17.0) * 9.0; float2 id = float2(col, floor(g.y));
            float3 h = hash33(float3(id, float(i) + seed)), e = hash33(float3(id, float(i) + seed + 50.0)); if (h.z > p.amount * (1.05 - 0.45 * k)) continue;
            float r = mix(0.0013, 0.0165, near) * p.size * (0.55 + 0.9 * e.x); r = min(r, cell * 0.16);
            float2 at = 0.5 + (h.xy - 0.5) * 0.5 + 0.13 * p.sway * float2(sin(t * (0.9 + 1.4 * e.y) + e.z * TAU), 0.6 * cos(t * (0.7 + e.z) + e.y * TAU)),
                d = (g - id - at) * cell;
            // Out of focus, a flake spreads its light over a larger, softer disc.
            float blur = p.blur * near * 1.1, wide = max(r * (1.0 + blur), unit * 0.85), l = length(d) / wide, a;
            if (p.flakes == 1 && r > unit * 2.5) a = crystal(turn(d, t * (e.y - 0.5) * 1.2 + e.z * 6.0) / (r * 1.5), step(0.5, e.x), unit / (r * 1.5));
            else a = mix(exp(-l * l * 1.6), smoothstep(1.25, 0.45, l * (1.0 + 0.06 * sin(atan2(d.y, d.x) * 2.0 + e.z * 6.0))),
                smoothstep(1.5, 4.0, r / unit) * (1.0 - 0.4 * blur));
            clear_ *= 1.0 - clamp(a, 0.0, 1.0) * mix(1.0, 0.62, blur) * pow(min(r * (1.0 + blur) / wide, 1.0), 1.1) * mix(0.65, 1.0, e.z) * mix(0.85, 1.0, k);
          }
          return premul(p.color.rgb, (1.0 - clear_) * p.color.a);
        }
        """)

    static let dust = EffectDef(
        "dust", "Dust", .generate, kind: .generator,
        about: "Tiny specks that float and glint in a patch of light, as in an old attic or a cinema beam, to give still shots air and depth.",
        tags: ["particles", "motes", "light", "specks", "air", "floating", "magic", "overlay", "cinematic"],
        params: [
            .percent("amount", "Amount", 60, 0...100, "How many specks"),
            .percent("size", "Size", 100, 25...400, "How large the specks are"),
            .number("speed", "Speed", 1, 0...10, .times, "How fast they float", slider: 0...4),
            .percent("blur", "Depth Blur", 60, 0...100, "How far near specks are out of focus"),
            .percent("twinkle", "Glint", 60, 0...100, "Specks light up as they turn"),
            .spot("light", "Light", 72, 22, "Specks are brightest here"),
            .percent("spread", "Light Size", 100, 20...500, "How far the light reaches; high values light the whole frame"),
            .percent("haze", "Haze", 35, 0...100, "The light itself, hanging in the air"),
            .color("color", "Color", "#FFE3B0", "The specks and the light they float in"),
            .seed(),
        ],
        presets: [
            EffectPreset("Moon Dust", ["color": "#BFD6FF", "light": .point(Vec2(25, 15)), "speed": 0.6, "haze": 25]),
            EffectPreset("Fairy Dust", ["color": "#FFD36B", "twinkle": 100, "size": 140, "spread": 300, "haze": 0, "speed": 1.6]),
            EffectPreset("Everywhere", ["spread": 500, "haze": 0, "color": "#FFFFFF", "amount": 45, "size": 80]),
            EffectPreset("Spores", ["color": "#B9FF9E", "size": 220, "amount": 45, "blur": 90, "speed": 0.7]),
        ],
        animated: true,
        shader: kit + """
        float4 effect(FX fx, P p) {
          float2 q = fx.centered(), from = fx.centered(p.light); float t = fx.time * p.speed, unit = 1.0 / fx.size.y, seed = float(p.seed) * 4.1;
          float reach = length(from) / p.spread, lit = exp(-reach * reach * 2.4) * 0.8 + exp(-reach * 2.2) * 0.5;
          float3 sum = 0.0, color = toLinear(p.color.rgb);
          const int N = 13;
          for (int i = 0; i < N; i++) {
            float k = float(i) / float(N - 1), near = k * k * k, cell = mix(0.050, 0.44, near) * max(1.0, sqrt(p.size));
            float2 g = turn(q, float(i) * 1.3) + float2(sin(float(i) * 2.0), cos(float(i) * 3.0)) * t * 0.010 * (0.5 + k); g = g / cell + float(i) * 5.7 + seed;
            float2 id = floor(g); float3 h = hash33(float3(id, float(i))), e = hash33(float3(id, float(i) + 40.0)); if (h.z > p.amount) continue;
            float2 at = 0.5 + (h.xy - 0.5) * 0.44 + 0.09 * float2(sin(t * (0.3 + 0.6 * e.x) + e.y * TAU), cos(t * (0.25 + 0.5 * e.z) + e.x * TAU))
                + 0.07 * noise2(float3(id * 0.35, t * 0.25)), d = (g - id - at) * cell;
            float r = min(mix(0.0010, 0.0062, near) * p.size * (0.5 + e.y), cell * 0.12), blur = p.blur * near * 2.6,
                wide = max(min(r * (1.0 + blur), cell * 0.2), unit * 0.85), l = length(d) / wide;
            float disc = mix(exp(-l * l * 1.5), smoothstep(1.15, 0.85, l) * (0.55 + 0.45 * l * l),
                smoothstep(0.4, 1.4, blur) * smoothstep(2.0, 5.0, wide / unit)),
                glint = mix(1.0, 0.12 + 1.6 * pow(0.5 + 0.5 * sin(t * (0.8 + 2.2 * e.z) + e.x * TAU), 5.0), p.twinkle);
            sum += disc * glint * pow(min(r * 1.4 / wide, 1.0), 1.05) * (0.4 + 1.1 * e.x * e.x);
          }
          // The light falls in from outside the frame, in shafts.
          float2 away = q - (p.light - 0.5) * float2(fx.aspect, 1.0) * 1.9 - float2(0.0, -0.35);
          float a = atan2(away.x, away.y), shafts = 0.55 + 0.45 * snoise(float3(a * 6.0, 1.0, t * 0.05)) + 0.25 * snoise(float3(a * 17.0, 7.0, t * 0.08));
          return lightOver(toGamma(1.0 - exp(-color * (sum * lit * 3.6 + p.haze * lit * max(shafts, 0.05) * 0.15)))) * p.color.a;
        }
        """)

    static let fog = EffectDef(
        "fog", "Fog", .generate, kind: .generator,
        about: "Banks of mist that drift past in several layers, thick near the ground or filling the frame, for mystery, distance and mood.",
        tags: ["mist", "haze", "smoke", "weather", "horror", "mystery", "clouds", "overlay", "ground fog", "halloween", "spooky"],
        params: [
            .percent("amount", "Amount", 75, 0...100, "How thick it is"),
            .percent("height", "Height", 75, 5...100, "How far up it reaches; 100 fills the frame"),
            .percent("size", "Size", 100, 25...400, "How large the banks are"),
            .number("speed", "Speed", 1, -20...20, .times, "Which way and how fast it drifts", slider: -4...4),
            .percent("contrast", "Wisps", 60, 0...100, "0 is an even haze, 100 has clear gaps"),
            .color("color", "Color", "#E6ECF2", "The color of the mist"),
            .seed(),
        ],
        presets: [
            EffectPreset("Ground Fog", ["height": 38, "amount": 90, "contrast": 45]),
            EffectPreset("Morning Haze", ["amount": 45, "contrast": 20, "color": "#FFEBD0", "height": 100, "speed": 0.4]),
            EffectPreset("Haunted", ["color": "#A9C7B4", "contrast": 95, "amount": 80, "speed": 1.6]),
            EffectPreset("Stage Smoke", ["color": "#B59CFF", "contrast": 75, "size": 70, "amount": 75, "height": 60]),
        ],
        passes: [.run("banks", scale: 0.5), .blur(scale: 0.5) { _ in 3 }, .run("show")],
        animated: true,
        shader: kit + """
        float4 banks(FX fx, P p) {
          float2 q = fx.centered() / p.size + float(p.seed) * 5.1; float t = fx.time * p.speed, up = (1.0 - fx.uv.y) / max(p.height, 0.01);
          float clear_ = 1.0, bright = 0.0;
          for (int i = 0; i < 3; i++) {
            float k = float(i); float2 g = q * float2(0.75, 1.55) * (1.5 - 0.38 * k) + float2(-t * (0.045 + 0.045 * k), 0.012 * t) + k * 7.7;
            float2 w = float2(snoise(float3(g * 0.8, t * 0.05 + k)), snoise(float3(g * 0.8 + 11.0, t * 0.05 + k)));
            float n = 0.5 + 0.62 * sfbm(float3(g + 0.42 * w, t * 0.06 + k * 3.0), 5);
            // Thick at the ground; the top edge is torn by the same noise.
            float top = p.height >= 0.995 ? 1.0 : smoothstep(1.0, 0.15, up + (0.5 - n) * 0.9), gaps = mix(0.62, smoothstep(0.30, 0.78, n), p.contrast),
                d = clamp(gaps * top * p.amount * (0.78 - 0.10 * k), 0.0, 1.0);
            // Lit from above: the upper side of a bank is a little brighter.
            float lit = 0.88 + 0.07 * k + 0.35 * (n - snoise(float3(g * 1.0 + 0.42 * w - float2(0.0, 0.30), t * 0.06 + k * 3.0)) * 0.31 - 0.5) * p.contrast;
            bright = mix(bright, lit, d); clear_ *= 1.0 - d;
          }
          return float4(bright, 1.0 - clear_, 0.0, 1.0);
        }
        float4 show(FX fx, P p) {
          float2 m = fx.pass(1, fx.uv).rg; float a = clamp(m.y, 0.0, 1.0); float3 c = min(p.color.rgb * clamp(m.x / max(a, 0.05), 0.55, 1.12), 1.0);
          return premul(c, a * p.color.a);
        }
        """)

    static let lightning = EffectDef(
        "lightning", "Lightning", .generate, kind: .generator,
        about: "Jagged bolts with branches and a flash that lights up the picture, striking by themselves, on the beat or all the time.",
        tags: ["thunder", "storm", "bolt", "electric", "electricity", "energy", "power", "flash", "overlay", "halloween", "thunderstorm", "tesla coil"],
        params: [
            .choice("when", "Strikes", "often", [("often", "Again and Again"), ("beat", "On the Beat"), ("always", "All the Time")], "By itself, at your beat markers, or without a break"),
            .number("every", "Every", 1.4, 0.2...20, .seconds, "Time between strikes", slider: 0.3...6).when("when", "often"),
            .percent("branches", "Branches", 60, 0...100, "How many side arms the bolt has"),
            .percent("rough", "Jaggedness", 60, 0...150, "How far the bolt strays from a straight line"),
            .percent("size", "Thickness", 100, 20...400, "How thick the bolt is"),
            .percent("glow", "Glow", 100, 0...250, "Light around the bolt"),
            .percent("flash", "Flash", 45, 0...100, "Lights up the whole picture"),
            .spot("from", "From", 58, -4, "Where the bolt starts"),
            .spot("to", "To", 44, 88, "Where it strikes"),
            .color("color", "Color", "#8FA8FF", "The glow; the bolt itself is nearly white"),
            .seed(),
        ],
        presets: [
            EffectPreset("Beat Strike", ["when": "beat", "flash": 70, "color": "#B48CFF"]),
            EffectPreset("Electric Arc", ["when": "always", "from": .point(Vec2(12, 50)), "to": .point(Vec2(88, 50)), "flash": 0, "branches": 35,
                "rough": 45, "color": "#5FD4FF"]),
            EffectPreset("Red Storm", ["color": "#FF5A4A", "branches": 100, "rough": 90, "flash": 60, "every": 0.7]),
            EffectPreset("Sheet Lightning", ["size": 60, "glow": 220, "flash": 100, "branches": 90, "every": 1.45]),
        ],
        passes: [.run("bolts"), .blur(scale: 0.5) { 7 * $0["size"] / 100 + 3 }, .blur(scale: 0.25, input: 0) { _ in 90 }, .run("show")],
        animated: true,
        poster: 1.5, follows: { $0.text("when") == "beat" ? [.beats] : [] }, shader: kit + """
        // Seconds since the last strike, and its number.
        static float2 strike(FX fx, P p) {
          if (p.when == 1) return float2(fx.beat, fx.beats);
          if (p.when == 2) { float n = floor(fx.time * 13.0); return float2(0.0, n); }
          float n = floor(fx.time / p.every); return float2(fx.time - n * p.every, n);
        }
        // Bright at once, dark, then two or three weaker strokes along the same way.
        static float power(FX fx, P p, float2 s) {
          if (p.when == 2) return 0.75 + 0.35 * hash11(s.y + 7.0);
          float a = s.x, r = hash11(s.y * 1.7 + 3.0), k = exp(-a * 11.0); k += 0.75 * exp(-max(a - 0.10 - 0.05 * r, 0.0) * 16.0) * step(0.10 + 0.05 * r, a);
          k += 0.55 * exp(-max(a - 0.24 - 0.10 * r, 0.0) * 10.0) * step(0.24 + 0.10 * r, a); return a > 1.1 ? 0.0 : k;
        }
        // Straight pieces between random points, finer and finer: how far the bolt has strayed at s, and how steeply.
        static float2 stray(float s, float seed) {
          float2 o = float2(0.0); float f = 4.0, k = 0.5;
          for (int i = 0; i < 6; i++) {
            float x = s * f + seed * 17.0 + float(i) * 5.0, n = floor(x), a = hash12(float2(n, seed + float(i))) - 0.5,
                b = hash12(float2(n + 1.0, seed + float(i))) - 0.5;
            o += k * float2(mix(a, b, x - n), (b - a) * f); f *= 2.17; k *= 0.52;
          }
          return o;
        }
        // The light of a bolt from a to b that gets thinner toward its end.
        static float bolt(float2 q, float2 a, float2 b, float rough, float seed, float w0, float w1, float unit) {
          float2 d = b - a; float len = length(d); d /= max(len, 1e-4); float2 r = float2(dot(q - a, d), dot(q - a, float2(-d.y, d.x)));
          float s = clamp(r.x / len, 0.0, 1.0);
          float2 o = stray(s * len * 1.6, seed) * rough; float pin = min(1.0, min(s * 9.0, 1.0)); float off = r.y - o.x * pin;
          off /= sqrt(1.0 + o.y * o.y * 2.56 * pin * pin);
          float past = max(abs(r.x / len - 0.5) - 0.5, 0.0) * len, away = length(float2(off, past)), w = mix(w0, w1, s), core = max(w, unit * 0.7);
          return exp(-away * away / (core * core)) * min(w / core, 1.0) * smoothstep(1.02, 0.9, s * step(w1, w0 * 0.3))
              + 0.05 * w / (away + w * 2.0) * smoothstep(0.08, 0.0, away);
        }
        float4 bolts(FX fx, P p) {
          float2 s = strike(fx, p), q = fx.centered(), a = (p.from - 0.5) * float2(fx.aspect, 1.0), b = (p.to - 0.5) * float2(fx.aspect, 1.0);
          float now = power(fx, p, s); if (now < 0.004) return float4(0.0, 0.0, 0.0, 1.0);
          // Every strike takes another way. The end stays where it is for arcs and moves a little for storms.
          float seed = fmod(s.y, 613.0) * 1.37 + float(p.seed) * 11.0, unit = 1.0 / fx.size.y, len = length(b - a), w = 0.0024 * p.size,
              rough = p.rough * 0.42 * sqrt(len);
          if (p.when != 2) { b.x += (hash11(seed) - 0.5) * 0.35; a.x += (hash11(seed + 2.0) - 0.5) * 0.2; }
          float2 d = (b - a) / max(length(b - a), 1e-4), side = float2(-d.y, d.x);
          float light = bolt(q, a, b, rough, seed, w, w * (p.when == 2 ? 1.0 : 0.6), unit), n = floor(p.branches * 9.0 + 0.5);
          for (float i = 0.0; i < n; i++) {
            float3 h = hash31(i * 3.1 + seed * 2.0 + 1.0), k = hash31(i * 1.7 + seed * 3.0 + 9.0);
            float at = 0.08 + 0.74 * h.x, turn_ = (0.35 + 0.55 * h.y) * (h.z > 0.5 ? 1.0 : -1.0), long_ = len * (0.14 + 0.34 * k.x) * (1.1 - at * 0.5);
            float2 c = mix(a, b, at) + side * stray(at * length(b - a) * 1.6, seed).x * rough, e = c + turn(d, turn_) * long_;
            float wide = w * (0.30 + 0.35 * k.y); light += bolt(q, c, e, rough * 0.75, seed + i + 20.0, wide, wide * 0.15, unit) * 0.75;
            // Some branches fork once more.
            if (k.z > 0.45) {
              float at2 = 0.35 + 0.3 * h.z; float2 c2 = mix(c, e, at2) + turn(side, turn_) * stray(at2 * long_ * 1.6, seed + i + 20.0).x * rough * 0.75;
              light += bolt(q, c2, c2 + turn(d, turn_ + (h.x > 0.5 ? 0.6 : -0.6)) * long_ * 0.5, rough * 0.6, seed + i + 60.0, wide * 0.5, wide * 0.08, unit)
                  * 0.6;
            }
          }
          return float4(float3(light * now), 1.0);
        }
        float4 show(FX fx, P p) {
          float core = fx.pass(0, fx.uv).r, near = fx.pass(1, fx.uv).r, wide = fx.pass(2, fx.uv).r, now = power(fx, p, strike(fx, p));
          float3 color = toLinear(p.color.rgb);
          float2 a = fx.centered(p.from); float lit = p.flash * now * (0.16 + 0.30 * exp(-dot(a, a) * 1.8));
          float3 c = float3(1.0) * core * 2.6 + mix(color, float3(1.0), 0.25) * near * 2.4 * p.glow + color * wide * 5.0 * p.glow
              + mix(color, float3(1.0), 0.45) * lit;
          return lightOver(toGamma(1.0 - exp(-c))) * p.color.a;
        }
        """)
}
