import EditCore

/// Shows and screens: laser beams, falling code, a film countdown and a progress ring.
extension GenerateEffects {
    static let laserBeams = EffectDef(
        "laserBeams", "Laser Beams", .generate, kind: .generator,
        about: "Fans of bright laser beams that sweep through drifting haze like at a concert, or strike a new pose on every beat.",
        tags: ["stage", "concert", "club", "party", "rave", "light show", "haze", "beat", "rays", "overlay", "edm"],
        params: [
            .percent("bright", "Brightness", 100, 0...300, "How bright the beams are"),
            .choice("from", "From", "corners", [("corners", "Lower Corners"), ("below", "Below"), ("above", "Above"), ("point", "One Point")], "Where the lasers stand"),
            .spot("source", "Source", 50, 50, "Where all beams start").when("from", "point"),
            .integer("beams", "Beams", 9, 1...24, "In each fan"),
            .percent("spread", "Spread", 62, 0...100, "How wide the fans open"),
            .px("thickness", "Thickness", 4, 1...60, "How thick the beams are", slider: 1...20),
            .choice("move", "Movement", "sweep", [("sweep", "Sweeping"), ("beat", "New Pose on the Beat")], "It swings by itself, or jumps at every beat marker"),
            .number("speed", "Speed", 1, 0...5, .times, "How fast the beams swing", slider: 0...3),
            .percent("haze", "Haze", 70, 0...100, "How cloudy the air in the beams is"),
            .seed(),
            .color("color1", "Color 1", "#19FF6E", "Every other fan, or every other beam from one point").in("Colors"),
            .color("color2", "Color 2", "#1F9BFF", "The ones in between").in("Colors"),
        ],
        presets: [
            EffectPreset("Magenta Sky", ["from": "above", "color1": "#FF2BD6", "color2": "#7A3BFF", "beams": 5, "spread": 42]),
            EffectPreset("Beat Strike", ["move": "beat", "from": "below", "color1": "#FF2A2A", "color2": "#FFB01F", "beams": 6, "spread": 55, "bright": 130]),
            EffectPreset("Star Burst", ["from": "point", "beams": 24, "spread": 100, "color1": "#FFFFFF", "color2": "#54D6FF", "thickness": 3]),
            EffectPreset("Red Fan", ["beams": 18, "spread": 48, "color1": "#FF1F2E", "color2": "#FF1F2E", "thickness": 2.5, "speed": 0.6, "haze": 100]),
        ],
        animated: true,
        follows: { $0.text("move") == "beat" ? [.beats] : [] },
        shader: kit + """
        float4 effect(FX fx, P p) {
          float2 q = fx.centered(); float t = fx.time * p.speed, unit = 1.0 / fx.size.y, since = fx.beat, nth;
          float3 sum = 0.0, a = toLinear(p.color1.rgb), b = toLinear(p.color2.rgb);
          // Without beat markers it goes on by itself, twice a second.
          if (since > 4.0) { since = fmod(fx.time, 0.5); nth = floor(fx.time * 2.0 + 1e-4); } else nth = fx.beats;
          float smoke = 0.5 + 0.55 * snoise(float3(q * 2.1 + float2(t * 0.10, 0.0), t * 0.13))
              + 0.34 * snoise(float3(q * 5.3 + float2(t * 0.16, 3.0), t * 0.2)) + 0.18 * snoise(float3(q * 12.0 + float2(t * 0.22, 9.0), t * 0.3));
          smoke = mix(1.0, max(smoke, 0.06) * 1.55, p.haze);
          int lamps = p.from == 0 ? 2 : (p.from == 3 ? 1 : max(3, int(fx.aspect * 2.6 + 0.5)));
          float flash = p.move == 1 ? 0.45 + 1.1 * exp(-since * 5.0) : 1.0;
          for (int i = 0; i < lamps; i++) {
            float side = i == 0 ? -1.0 : 1.0, u = lamps > 1 ? float(i) / float(lamps - 1) - 0.5 : 0.0, f = float(i);
            float3 h = hash33(float3(f, p.move == 1 ? nth : 0.0, float(p.seed) + 0.5)); float2 at; float aim, wide = p.spread * 2.3;
            if (p.from == 0) { at = float2(side * (0.5 * fx.aspect + 0.012), 0.515); aim = -PI * 0.5 - side * 0.62; }
            else if (p.from == 3) { at = (p.source - 0.5) * float2(fx.aspect, 1.0); aim = -PI * 0.5; wide = p.spread * TAU; }
            else { at = float2(u * fx.aspect * 0.92, p.from == 1 ? 0.52 : -0.52); aim = p.from == 1 ? -PI * 0.5 : PI * 0.5; }
            // The fan breathes open and closed while it swings; neighbors follow each other like a wave.
            float phase = f * 0.9 + h.z * 0.8 + float(p.seed) * 1.7, open = p.move == 1 ? 0.35 + 0.85 * h.x : 0.78 + 0.22 * sin(t * 0.83 + phase * 1.6),
                swing = p.move == 1 ? (h.y - 0.5) * 1.1 : 0.34 * sin(t * 1.05 + phase);
            if (p.from == 3) { open = p.move == 1 ? open : 1.0; swing = p.move == 1 ? h.y * TAU : t * 0.35; }
            float2 d = q - at; float away = length(d); sum += mix(a, b, i % 2 == 0 ? 0.0 : 1.0) * (0.00045 / (away * away + 0.0006)) * flash * 0.5;
            for (int k = 0; k < p.beams; k++) {
              float x = (float(k) + 0.5) / float(p.beams) - 0.5, angle = aim + wide * open * x + swing; float2 dir = float2(cos(angle), sin(angle));
              float along = dot(d, dir); if (along <= 0.0) continue;
              // A thin hot core with a soft sleeve of lit haze; it widens and fades on its way.
              float w = max(0.5 * p.thickness * unit * (1.0 + 0.5 * along), 0.7 * unit), across = abs(d.x * dir.y - d.y * dir.x) / w,
                  core = exp(-across * across), sleeve = 0.060 / (1.0 + across * across * 0.05), fall = 1.0 / (1.0 + 0.9 * along * along);
              float3 color = p.from == 3 ? mix(a, b, k % 2 == 0 ? 0.0 : 1.0) : (i % 2 == 0 ? a : b);
              float thin = min(0.5 * p.thickness * unit * (1.0 + 0.5 * along) / w, 1.0);
              sum += (color * (core * 1.5 + sleeve) + core * core * core * 0.42) * fall * smoke * thin * flash;
            }
          }
          return lightOver(toGamma(1.0 - exp(-sum * p.bright * 1.7)));
        }
        """)

    static let codeRain = EffectDef(
        "codeRain", "Code Rain", .generate, kind: .generator,
        about: "Columns of glowing characters that rain down, bright at the tip and fading behind, for hacker scenes, computer worlds and tech titles.",
        tags: ["matrix", "hacker", "digital", "computer", "falling letters", "cyber", "data", "terminal", "glyphs", "green", "overlay", "retro"],
        params: [
            .percent("amount", "Amount", 75, 0...100, "How many columns are raining"),
            .px("size", "Letter Size", 28, 8...200, "How large the letters are", slider: 12...80),
            .number("speed", "Speed", 1, 0...6, .times, "How fast it rains", slider: 0...3),
            .percent("tail", "Tail", 60, 5...150, "How far the letters glow on behind the tip"),
            .percent("change", "Change", 40, 0...100, "How often letters turn into others"),
            .choice("letters", "Letters", "kana", [("kana", "Katakana"), ("binary", "0 and 1"), ("hex", "Hex Digits"), ("latin", "Alphabet"), ("symbols", "Symbols")], "What it rains"),
            .percent("depth", "Depth", 60, 0...100, "Smaller, dimmer rain behind"),
            .percent("glow", "Glow", 80, 0...250, "Light around the letters; 0 is flat"),
            .seed(),
            .color("color", "Color", "#23E861", "The letters behind the tip").in("Colors"),
            .color("tip", "Tip Color", "#DDFFE6", "The first letter of every column, the brightest").in("Colors"),
        ],
        presets: [
            EffectPreset("Binary Blue", ["letters": "binary", "color": "#2D8CFF", "tip": "#E3F3FF", "size": 24]),
            EffectPreset("Amber Terminal", ["letters": "hex", "color": "#FF9A1F", "tip": "#FFF0C9", "speed": 0.6, "tail": 90]),
            EffectPreset("Pink Glitch", ["letters": "symbols", "color": "#FF3DBB", "tip": "#FFFFFF", "speed": 2, "change": 100, "size": 34]),
            EffectPreset("Giant Letters", ["size": 90, "amount": 90, "depth": 100, "speed": 0.7, "letters": "latin"]),
        ],
        passes: [.run("letters"), .blur(scale: 0.5) { _ in 12 }, .blur(scale: 0.25, input: 0) { _ in 60 }, .run("shine")],
        assets: [.glyphs { p in
            let kana = "ｱｲｳｴｵｶｷｸｹｺｻｼｽｾｿﾀﾁﾂﾃﾅﾆﾇﾈﾊﾋﾌﾍﾎﾏﾐﾑﾒﾓﾔﾕﾗﾘﾜ0123456789:=*+"
            let others = ["binary": "01", "hex": "0123456789ABCDEF", "latin": "ABCDEFGHIJKLMNOPQRSTUVWXYZ", "symbols": "#$%&@*+=<>/\\?!{}[]~^:;|"]
            if let letters = others[p.text("letters")] { return (letters, "Menlo") }
            return (kana, "Hiragino Sans")
        }],
        animated: true,
        shader: kit + """
        // One sheet of rain with letters `high` pixels tall. Gives how bright this pixel is, and how much of it is the tip.
        static float2 sheet(FX fx, P p, float high, float seed, float speed) {
          float wide = high * 0.62, count = float(fx.auxT[0].get_width() / max(fx.auxT[0].get_height(), 1u)), rows = fx.size.y / high;
          float2 g = float2((fx.pos.x - fx.size.x * 0.5) / wide + 400.0, fx.pos.y / high), id = floor(g), f = g - id; float light = 0.0, tip = 0.0;
          for (int k = 0; k < 2; k++) {
            // The letters stand still; what falls is the light. Two drops run in each column, one after the other.
            float3 h = hash33(float3(id.x, seed, float(k) + 0.5)); if (h.z > p.amount * (k == 0 ? 1.0 : 0.55)) continue;
            float tail = max(rows * p.tail * mix(0.35, 1.0, h.y), 3.0), way = rows * 1.25 + tail,
                behind = floor(fmod(fx.time * speed * mix(9.0, 21.0, h.x) + h.y * 97.0 + way, way)) - id.y;
            if (behind < 0.0 || behind > tail) continue; float b = pow(1.0 - behind / tail, 1.4); if (b > light) light = b; if (behind < 1.0) tip = 1.0;
          }
          if (light <= 0.0) return 0.0;
          float own = hash13(float3(id, seed + 5.0)), turn_ = floor(fx.time * p.change * p.change * mix(1.0, 26.0, own * own) + own * 50.0),
              letter = floor(hash13(float3(id + 0.5, turn_ + seed)) * count * 0.9999), ink = 0.0;
          for (int k = 0; k < 4; k++) {
            float2 u = f + (float2(k % 2, k / 2) - 0.5) * 0.5 / float2(wide, high); if (p.letters == 0 && own > 0.5) u.x = 1.0 - u.x;
            if (u.x < 0.02 || u.x > 0.98 || u.y < 0.0 || u.y > 1.0) continue;
            ink += fx.aux(0, float2((letter + 0.5 + (u.x - 0.5) * 0.66) / count, u.y)).a * 0.25;
          }
          return float2(light * mix(0.55, 1.0, hash12(id + turn_ * 0.37)), tip) * ink;
        }
        float4 letters(FX fx, P p) {
          float seed = float(p.seed) * 3.0;
          float2 near = sheet(fx, p, max(p.size, 6.0), seed, p.speed), far = 0.0;
          if (p.depth > 0.0) far = sheet(fx, p, max(p.size * 0.58, 5.0), seed + 11.0, p.speed * 0.7);
          float3 c = toLinear(p.color.rgb), t = toLinear(p.tip.rgb);
          return float4(c * near.x * 1.1 + t * near.y * 1.3 + (c * far.x + t * far.y * 0.6) * 0.30 * p.depth * (1.0 - min(near.x * 2.0, 1.0)), 1.0);
        }
        float4 shine(FX fx, P p) {
          float3 tint = mix(float3(1.0), toLinear(p.color.rgb) / max(max3(p.color.r, p.color.g, p.color.b), 0.05), 0.7),
              c = fx.pass(0, fx.uv).rgb * 1.7 + (fx.pass(1, fx.uv).rgb * 1.7 + fx.pass(2, fx.uv).rgb * 2.0) * tint * p.glow;
          return lightOver(toGamma(1.0 - exp(-c)));
        }
        """)

    static let countdown = EffectDef(
        "countdown", "Film Countdown", .generate, kind: .generator,
        about: "The countdown from the start of an old film, with circles, a cross and a sweeping hand, that clears after the last number to start what lies below.",
        tags: ["leader", "film", "cinema", "movie", "timer", "intro", "numbers", "retro", "vintage", "start"],
        params: [
            .integer("seconds", "Count From", 5, 1...60, "The first number"),
            .number("pace", "Time per Number", 1, 0.1...5, .seconds, "Real film counted one a second", slider: 0.25...2),
            .percent("size", "Size", 100, 20...200, "Of the number and the circles"),
            .percent("sweep", "Sweep", 60, 0...100, "How dark the hand leaves the picture behind it"),
            .percent("wear", "Wear", 65, 0...150, "Dust, scratches, flicker and a shaky picture"),
            .color("paper", "Background", "#CFC8B8", "The ground behind the numbers"),
            .color("ink", "Ink", "#1A1714", "The numbers, the circles and the cross"),
            .seed(),
        ],
        presets: [
            EffectPreset("Worn Out", ["wear": 140, "paper": "#C2A878", "ink": "#2B180B", "sweep": 75]),
            EffectPreset("Clean Night", ["wear": 0, "paper": "#17181C", "ink": "#FFFFFF", "sweep": 45]),
            EffectPreset("Party Pink", ["wear": 0, "paper": "#FF4F9A", "ink": "#FFF6D9", "pace": 0.6, "sweep": 70]),
            EffectPreset("Silver Screen", ["wear": 90, "paper": "#A9ADB0", "ink": "#0C0D0E"]),
        ],
        assets: [.lines { p, clock in
            let n = p["seconds"] - (clock / max(p["pace"], 0.01) + 1e-6).rounded(.down), size = (n >= 10 ? 4.0 : 5.0) * p["size"]
            guard n >= 1 else { return [] }
            return [.init("\(Int(n))", at: Vec2(50, 50), anchor: Vec2(0.5, 0.518), size: size, font: "Helvetica Neue", weight: 700)]
        }],
        animated: true,
        shader: kit + """
        float4 effect(FX fx, P p) {
          float beat = fx.time / max(p.pace, 0.01) + 1e-6; if (beat >= float(p.seconds)) return float4(0.0);
          // Film stands still for a 24th of a second, then jumps to the next picture, never quite to the same place.
          float frame = floor(fx.time * 24.0), side = min(fx.size.x, fx.size.y), wear = p.wear;
          float3 r = hash31(frame + float(p.seed) * 13.0 + 3.0), r2 = hash31(floor(frame / 5.0) + float(p.seed) * 5.0 + 71.0);
          float2 shake = (r.xy - 0.5) * float2(1.6, 3.2) * fx.px * wear, uv = fx.uv + shake / fx.size, q = fx.centered() * fx.size.y + shake;
          float unit = side / 1080.0 * p.size, away = length(q), turn_ = fract(beat), a = fract(atan2(q.x, -q.y) / TAU + 1.0);
          float3 paper = p.paper.rgb, ink = p.ink.rgb, c = paper;
          // Behind the hand the picture is darker (or lighter, when the ink is the lighter one). The hand is a line from the middle past the edge.
          float along = a - turn_, soft = 1.0 / (TAU * max(away, 1.0));
          c = mix(c, ink, 0.38 * p.sweep * clamp(0.5 - along / soft, 0.0, 1.0) * clamp(a / soft + 0.5, 0.0, 1.0));
          float2 hand = float2(sin(turn_ * TAU), -cos(turn_ * TAU)); float across = dot(q, float2(-hand.y, hand.x));
          float lines = max(edge(abs(q.x) - 1.6 * fx.px), edge(abs(q.y) - 1.6 * fx.px));
          lines = max(lines, edge(abs(across) - 2.4 * fx.px) * step(0.0, dot(q, hand)) * step(0.01, p.sweep)); c = mix(c, ink, lines * 0.85);
          float3 bright = mix(paper, float3(luma(ink) > luma(paper) ? 1.0 : 0.98), 0.72); if (luma(ink) > luma(paper)) bright = ink;
          c = mix(c, bright, max(edge(abs(away - 400.0 * unit) - 5.0 * unit), edge(abs(away - 345.0 * unit) - 5.0 * unit)));
          c = mix(c, ink, fx.aux(0, uv).a);
          if (wear > 0.0) {
            // Scratches run down for a few pictures, dust and hairs last for one, and the lamp flickers.
            float mark = 0.0, light = 0.0;
            for (int i = 0; i < 3; i++) {
              float3 h = hash31(r2.x * 91.0 + float(i) * 7.0);
              float x = (h.x - 0.5) * fx.aspect * fx.size.y + 9.0 * fx.px * snoise(float3(fx.uv.y * 1.3, frame * 0.21, float(i)));
              float line = edge(abs(q.x - x) - (0.3 + 1.1 * h.z) * fx.px) * (0.35 + 0.5 * vnoise(float2(fx.uv.y * 9.0, frame)));
              if (h.y < 0.35 + 0.35 * wear) light = max(light, line);
            }
            float2 g = fx.pos / fx.px / 130.0 + r.xy * 57.0, id = floor(g); float3 d = hash32(id + frame * 3.0);
            if (d.x < 0.10 * wear) {
              float2 o = (fract(g) - 0.5) * 130.0 - (d.yz - 0.5) * 70.0; float s = hash12(id + frame); o = turn(o, s * 40.0);
              if (s < 0.35) o.y += 0.02 * o.x * o.x;
              mark = edge(s < 0.35 ? max(abs(o.y) - 0.9, abs(o.x) - 26.0 * d.y - 6.0) : length(o * float2(1.0, 0.6 + d.y)) - 1.2 - 5.0 * d.z * d.z);
            }
            float grain = hash12(floor(fx.pos / max(1.7 * fx.px, 1.0)) + frame * 17.0) - 0.5, blot = snoise(float3(fx.uv * 2.3, r.z * 40.0));
            c = mix(c, bright, light * min(wear, 1.0) * 0.8); c = mix(c, ink, mark * 0.85); c *= 1.0 + wear * (0.10 * (r.z - 0.5) + 0.03 * blot);
            c += grain * 0.075 * wear; float2 v = (fx.uv - 0.5) * 2.0; c *= 1.0 - 0.30 * min(wear, 1.2) * smoothstep(0.35, 1.5, dot(v, v));
          }
          return premul(clamp(c, 0.0, 1.0), p.paper.a);
        }
        """)

    static let progressRing = EffectDef(
        "progressRing", "Progress Ring", .generate, kind: .generator,
        about: "A ring, half ring or bar that fills up to a percentage and shows the number, for statistics, loading screens, goals and ratings.",
        tags: ["percent", "loading", "bar", "circle", "chart", "infographic", "counter", "meter", "gauge", "statistics", "overlay", "timer", "countdown bar", "progress bar"],
        params: [
            .percent("amount", "Amount", 72, 0...100, "How full it is"),
            .choice("over", "Fills Up", "start", [("start", "At the Start"), ("clip", "Over the Whole Clip")], "Over the whole clip shows how far the video is, at 100%"),
            .number("fill", "Fills Up In", 1.2, 0...60, .seconds, "0 is full at once", slider: 0...10).when("over", "start"),
            .choice("shape", "Shape", "ring", [("ring", "Ring"), ("half", "Half Ring"), ("bar", "Bar")], "A whole circle, an arch, or a straight bar"),
            .percent("size", "Size", 50, 5...150, "How large it is"),
            .percent("thickness", "Thickness", 20, 1...100, "100 turns the ring into a pie"),
            .integer("parts", "Parts", 1, 1...80, "1 is solid, more cut it into blocks"),
            .toggle("number", "Show Number", true, "Shows the percentage in digits"),
            .spot("position", "Position", 50, 50, "The middle of the ring or bar"),
            .percent("glow", "Glow", 45, 0...250, "Light around the full part; 0 is flat"),
            .color("color1", "Color 1", "#3DA5FF", "At the start").in("Colors"),
            .color("color2", "Color 2", "#B14DFF", "At the tip").in("Colors"),
            .color("track", "Track", "#FFFFFF2E", "The empty part").in("Colors"),
            .color("ink", "Number Color", "#FFFFFF", "The color of the digits").when("number", "true").in("Colors"),
        ],
        presets: [
            EffectPreset("Thin White", ["thickness": 6, "color1": "#FFFFFF", "color2": "#FFFFFF", "glow": 0]),
            EffectPreset("Fuel Gauge", ["shape": "half", "parts": 24, "color1": "#38E07B", "color2": "#FFC93C", "thickness": 34, "size": 62]),
            EffectPreset("Loading Bar", ["shape": "bar", "size": 60, "thickness": 24, "color1": "#19D3C5", "color2": "#5BFF9B", "fill": 4, "amount": 100]),
            EffectPreset("Video Progress", ["shape": "bar", "over": "clip", "amount": 100, "size": 150, "thickness": 6, "position": .point(Vec2(50, 95)), "number": false, "color1": "#FFFFFF", "color2": "#FFFFFF", "glow": 0]),
            EffectPreset("Retro Blocks", ["shape": "bar", "parts": 20, "size": 66, "thickness": 40, "color1": "#2F6BFF", "color2": "#2F6BFF",
                "track": "#00000066", "glow": 0]),
            EffectPreset("Sunset Ring", ["color1": "#FFC24D", "color2": "#FF3D77", "thickness": 34, "glow": 90]),
        ],
        passes: glowPasses(),
        assets: [.linesAt { p, clip in
            guard p.bool("number") else { return [] }
            let t = p["fill"] > 0.01 ? min(clip.time / p["fill"], 1) : 1, now = p["amount"] * (p.text("over") == "clip" ? clip.progress : 1 - (1 - t) * (1 - t) * (1 - t))
            let shape = p.text("shape"), size = p["size"], tall = size * (shape == "bar" ? 1.25 : (shape == "half" ? 2.5 : 2.3))
            // Above the bar, in the middle of the ring, or on the ground line of the half ring.
            let anchor = shape == "bar" ? 1.0 + 0.0126 * p["thickness"] * size / tall / 1.2 : (shape == "half" ? 0.90 : 0.492)
            return [.init("\(Int(now.rounded()))%", at: p.point("position"), anchor: Vec2(0.5, anchor), size: tall)]
        }],
        animated: true,
        shader: kit + glow + """
        // Distance in pixels to the part from..to (0..1) of the ring or bar, and in y how far along this pixel is.
        static float2 piece(FX fx, P p, float from, float to, bool round_) {
          float side = min(fx.size.x, fx.size.y), half_; float2 q = fx.centered(p.position) * fx.size.y;
          if (p.shape == 2) {
            float w = min(0.8 * p.size * side, 0.47 * fx.size.x); half_ = 0.14 * p.size * side * p.thickness; float u = q.x / (2.0 * w) + 0.5;
            float2 c = float2(q.x - ((from + to) - 1.0) * w, q.y), b = float2((to - from) * w, half_);
            if (round_) b.x = max(b.x, half_); if (round_) c.x = q.x + w - max((from + to) * w, from * 2.0 * w + half_);
            return float2(sdBox(c, b, round_ ? half_ : half_ * 0.12), u);
          }
          float span = p.shape == 1 ? 0.5 : 1.0, start = p.shape == 1 ? -0.25 : 0.0, r = length(q), ring = 0.5 * p.size * side;
          half_ = ring * p.thickness * 0.5; ring -= half_;
          float a = fract(atan2(q.x, -q.y) / TAU - start + 1.0), gap = 0.5 * (1.0 - span); if (a > span + gap) a -= 1.0;
          float u = a / span, mid = 0.5 * (from + to), d;
          if (round_) {
            if (u >= from && u <= to) d = abs(r - ring) - half_;
            else {
              float2 e = (float2(from, to) * span + start) * TAU;
              float l = length(q - ring * float2(sin(e.x), -cos(e.x))), m = length(q - ring * float2(sin(e.y), -cos(e.y))); d = min(l, m) - half_;
              u = l < m ? from : to;
            }
          } else { d = abs(r - ring) - half_; if (to - from < 0.9999 || p.shape == 1) d = max(d, (abs(u - mid) - 0.5 * (to - from)) * span * TAU * r); }
          return float2(d, u);
        }
        static bool rounded(P p) { return p.shape == 2 || p.thickness < 0.7; }
        static float full(FX fx, P p) { if (p.over == 1) return p.amount * fx.progress; float t = p.fill > 0.01 ? 1.0 - min(fx.time / p.fill, 1.0) : 0.0; return p.amount * (1.0 - t * t * t); }
        // The block of a cut ring or bar that this pixel is in.
        static float2 block(FX fx, P p) {
          float n = float(p.parts), u = piece(fx, p, 0.0, 1.0, false).y, k = clamp(floor(u * n), 0.0, n - 1.0), gap = 0.16;
          return float2(piece(fx, p, (k + 0.5 * gap) / n, (k + 1.0 - 0.5 * gap) / n, false).x, k);
        }
        float4 draw(FX fx, P p) {
          float v = full(fx, p), d, u; if (v < 0.0005) return float4(0.0);
          if (p.parts > 1) { float2 b = block(fx, p); if (b.y >= round(v * float(p.parts))) return float4(0.0); d = b.x; u = (b.y + 0.5) / float(p.parts); }
          else { float2 b = piece(fx, p, 0.0, v, rounded(p)); d = b.x; u = b.y; }
          float k = clamp(u / v, 0.0, 1.0); return premul(mixColor(p.color1.rgb, p.color2.rgb, k), mix(p.color1.a, p.color2.a, k)) * edge(d);
        }
        float4 show(FX fx, P p) {
          float4 track = premul(p.track) * edge(p.parts > 1 ? block(fx, p).x : piece(fx, p, 0.0, 1.0, rounded(p)).x);
          return over(premul(p.ink) * fx.aux(0, fx.uv).a, over(glowing(fx, 0, p.glow), track));
        }
        """)
}
