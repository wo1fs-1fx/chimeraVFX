import EditCore

/// Video cameras, and what the air does to a television signal.
extension RetroEffects {
    static let camcorder = EffectDef(
        "camcorder", "Camcorder", .retro,
        about: "A family camcorder of the nineties: hard sharpened edges, cool whites, glowing highlights and the viewfinder's date, time, REC and battery.",
        tags: ["home video", "date stamp", "timestamp", "rec", "viewfinder", "handycam", "90s", "2000s", "tape", "video", "party", "found footage", "old", "skate video", "footage", "home movie", "vhs", "backrooms", "liminal", "birthday", "1990s", "recording"],
        params: [
            .percent("strength", "Video Look", 70, 0...100, "Low detail, bleeding color and lifted blacks of a small video camera"),
            .percent("sharpen", "Hard Edges", 60, 0...200, "The dark and bright rims of electronic sharpening"),
            .percent("bloom", "Highlight Glow", 50, 0...200, "Bright spots bloom and leave a faint column of light"),
            .percent("noise", "Noise", 30, 0...100, "Crawling grain, strongest in the dark"),
            .percent("white", "White Balance", -30, -100...100, "Left is cool and bluish, right is warm like lamp light"),
            .percent("combing", "Interlacing", 70, 0...100, "Fine teeth on everything that moves"),
            .choice("display", "Display", "all", [("all", "Everything"), ("stamp", "Date and Time"), ("finder", "Viewfinder"), ("off", "Off")], "What is written over the picture. The viewfinder shows REC, a counter and the battery"),
            .text("date", "Date", "JUL 14 1996", "Shown as you type it").when("display", "all", "stamp"),
            .text("time", "Time", "PM 4:28:07", "Runs on from here").when("display", "all", "stamp"),
        ],
        presets: [
            EffectPreset("Birthday Party", ["white": 45, "noise": 40, "bloom": 75, "display": "stamp", "date": "NOV 02 1994", "time": "PM 7:42:15"]),
            EffectPreset("Winter Vacation", ["white": -70, "sharpen": 80, "bloom": 70, "noise": 20, "date": "DEC 27 1998", "time": "AM 10:05:31"]),
            EffectPreset("Dark Hallway", ["strength": 85, "noise": 95, "sharpen": 45, "bloom": 60, "white": -10, "display": "finder"]),
            EffectPreset("Clean Digital Tape", ["strength": 35, "sharpen": 90, "bloom": 30, "noise": 12, "white": -20, "display": "off"]),
        ],
        passes: [.run("fields"), .run("glare", scale: 0.25), .blur(scale: 0.25) { _ in 22 }, .run("column", scale: 0.25), .run("picture"), .run("finish")],
        assets: [.lines { p, clock in
            let show = p.text("display"), edge = 6.0
            var l: [EffectAsset.Line] = []
            if show == "all" || show == "stamp" {
                l.append(RetroKit.letters(RetroKit.later(p.text("time"), clock), edge, 86, over: 93, anchor: Vec2(0, 1)))
                l.append(RetroKit.letters(p.text("date"), edge, 93, anchor: Vec2(0, 1)))
            }
            if show == "all" || show == "finder" {
                l.append(RetroKit.letters("  REC", edge, 7))
                if RetroKit.blinks(clock) { l.append(RetroKit.letters("●", edge, 7, color: RGBA("#FF3B30")!)) }
                l.append(RetroKit.letters(RetroKit.counter(clock + 1507), 100 - edge, 7, anchor: Vec2(1, 0)))
            }
            return l
        }],
        memory: .frames { _, fps, _ in [-0.5 / fps] },
        animated: true,
        shader: RetroKit.video + RetroKit.letters + """
        // The chip hands over every other line half a frame later.
        float4 fields(FX fx, P p) {
          float l = LINE * fx.px, line = floor(fx.pos.y / l); if (l < 1.0) return fx.src();
          float2 at = float2(fx.uv.x, mix(fx.uv.y, (line + 0.5) * l / fx.size.y, p.strength));
          return fmod(line, 2.0) > 0.5 ? mix(fx.src(at), fx.echo(0, at), p.combing) : fx.src(at);
        }
        // What is too bright for the chip.
        float4 glare(FX fx, P p) { float4 c = fx.pass(0, fx.uv); return float4(c.rgb * smoothstep(0.60, 1.0, max3(c.r, c.g, c.b)), 0.0); }
        // Its charge spills up and down the column.
        float4 column(FX fx, P p) {
          float4 s = 0.0;
          for (int i = 0; i < 36; i++) { float y = (float(i) + 0.5) / 36.0; float4 c = fx.pass(1, float2(fx.uv.x, y)); s += c * c * exp(-3.0 * abs(y - fx.uv.y)); }
          return s / 36.0;
        }
        // Brightness with some detail, color with little and a bit late. Y, I, Q.
        float4 picture(FX fx, P p) {
          float s = p.strength * 2.1 * fx.px / fx.size.x, n = 0.0, Y = 0.0, a = 0.0; float2 iq = 0.0;
          for (int i = -4; i <= 4; i++) {
            float d = float(i) * 0.6, w = exp(-0.5 * d * d); float4 c = fx.pass(0, fx.uv + float2(d * s, 0.0));
            Y += dot(c.rgb, float3(0.299, 0.587, 0.114)) * w; a += c.a * w; n += w; iq += rgb2yiq(fx.pass(0, fx.uv + float2((d * 6.0 - 3.0) * s, 0.0)).rgb).yz * w;
          }
          return float4(Y, iq, a) / n;
        }
        static float block(float2 b, float4 r) { return b.x >= r.x && b.y >= r.y && b.x < r.z && b.y < r.w ? 1.0 : 0.0; }
        // Under the counter, two of three cells left. Made of the same blocks as the letters.
        static float4 battery(FX fx, float4 under) {
          float2 b = floor((fx.pos - float2(0.94, 0.07) * fx.size) / (4.0 * letterPx(fx))); float ink = block(b, float4(-31, 26, -3, 40)) - block(b, float4(-29, 28, -5, 38)) + block(b, float4(-3, 30, -1, 36));
          ink += block(b, float4(-27, 30, -21, 36)) + block(b, float4(-20, 30, -14, 36)); float rim = max(block(b, float4(-32, 25, -2, 41)), block(b, float4(-3, 29, 0, 37)));
          return over(float4(float3(0.93, 0.95, 1.0) * ink, ink), over(float4(0.0, 0.0, 0.0, rim * 0.55), under));
        }
        float4 finish(FX fx, P p) {
          float2 u = fx.unit(); float4 c = fx.pass(4, fx.uv); float n = field(fx), Y = c.x, a = c.a, x = fx.pos.x / fx.px, line = floor(fx.pos.y / (LINE * fx.px)), wide = 0.0;
          for (int i = 1; i <= 3; i++) { float2 d = float2(float(i) * 1.9 * u.x, 0.0); wide += fx.pass(4, fx.uv + d).x + fx.pass(4, fx.uv - d).x; }
          float2 v2 = float2(0.0, 2.4 * u.y); float tall = fx.pass(4, fx.uv + v2).x + fx.pass(4, fx.uv - v2).x;
          Y += clamp((Y - wide * 0.103 - tall * 0.19) * 1.5, -0.20, 0.24) * p.sharpen;
          Y = mix(Y, min(Y * 1.10, a) * 0.95 + 0.05 * a, p.strength); // it clips early, and its black is a dark gray

          float grit = (along(x / 2.6, line, n) - 0.5) * 0.6 + (along(x / 7.0, line, n + 31.0) - 0.5) * 0.4, dark = 1.0 - 0.7 * smoothstep(0.1, 0.8, Y);
          float2 smear = float2(along(x / 26.0, floor(line * 0.5), n + 12.0), along(x / 26.0, floor(line * 0.5), n + 14.0)) - 0.5;
          float3 v = yiq2rgb(float3(Y + grit * p.noise * 0.34 * dark * a, c.yz * mix(1.0, 1.12, p.strength) + smear * p.noise * 0.17 * dark * a));
          v = max(v, 0.0) * (1.0 + p.white * float3(0.17, 0.02, -0.21));
          v = blendScreen(blendScreen(min(v, 1.0), saturate(fx.pass(2, fx.uv).rgb * 0.62 * p.bloom)), saturate(fx.pass(3, fx.uv).rgb * 2.6 * p.bloom));
          float4 o = float4(min(v, a), a);
          if (p.display < 3) o = letters(fx, 0, float2(0.06, 0.07), 4.0, o);
          return (p.display == 0 || p.display == 2) && roomy(fx) ? battery(fx, o) : o;
        }
        """)

    static let broadcast80s = EffectDef(
        "broadcast80s", "Eighties Broadcast", .retro,
        about: "The dreamy picture of old studio tube cameras: soft detail, glowing highlights with sparkling stars, and comet tails behind everything bright that moves.",
        tags: ["tv", "music video", "studio", "tube", "comet tail", "glow", "soft", "star filter", "80s", "disco", "stage", "80s intro", "intro", "vaseline lens", "aerobics", "dreamy", "retro", "trailing lights", "1980s"],
        params: [
            .percent("strength", "Tube Look", 65, 0...100, "Soft, slightly smeared picture in pastel colors"),
            .percent("glow", "Highlight Glow", 60, 0...200, "Soft light around everything bright"),
            .percent("tails", "Comet Tails", 65, 0...100, "How long bright things drag a tail when they move"),
            .percent("stars", "Star Filter", 60, 0...200, "Rays on lamps and glints"),
            .integer("rays", "Star Points", 4, 2...8, "Four is a cross, six looks like a stage show").when("stars", over: 0),
            .percent("fringes", "Color Fringes", 40, 0...200, "The three tubes, one for each color, never lie exactly on top of each other"),
            .percent("warmth", "Warmth", 20, -100...100, "Left is cool, right is warm like stage light"),
        ],
        presets: [
            EffectPreset("Music Show", ["stars": 130, "rays": 6, "glow": 90, "tails": 85, "warmth": -15]),
            EffectPreset("Daytime Drama", ["strength": 90, "glow": 85, "stars": 0, "tails": 40, "warmth": 45]),
            EffectPreset("Evening News", ["strength": 45, "glow": 25, "stars": 0, "tails": 50, "fringes": 70, "warmth": 5]),
            EffectPreset("Dream Sequence", ["strength": 100, "glow": 180, "stars": 80, "tails": 95, "warmth": 25]),
        ],
        passes: [.run("tubes"), .run("glints", scale: 0.5), .blur(scale: 0.5, input: 1) { _ in 4 }, .blur(scale: 0.25, input: 1) { _ in 46 }, .run("rays", scale: 0.5), .blur(scale: 0.25, linear: true, input: 0) { _ in 84 }, .run("show")],
        memory: .feedback(warmup: { Int(10 + $0["tails"] * 0.7) }),
        margin: { 10 + ($0["stars"] > 0 ? 190 : ($0["glow"] > 0 ? 100 : 0)) },
        shader: """
        // Three tubes, each a little out of place and out of focus.
        float4 tubes(FX fx, P p) {
          float2 q = fx.centered(), off = fx.unit() * p.fringes * float2(1.6 + 3.2 * q.x, 0.8 + 3.2 * q.y); float s = mix(0.4, 3.0, p.strength) * fx.px / fx.size.x, n = 0.0; float4 c = 0.0;
          for (int i = -4; i <= 4; i++) {
            float w = exp(-0.12 * float(i * i)); float2 at = fx.uv + float2(float(i) * 0.7 * s, float(i % 2) * s * 0.8 * fx.aspect); float4 g = fx.src(at);
            c += float4(fx.src(at + off).r, g.g, fx.src(at - off).b, g.a) * w; n += w;
          }
          c /= n; float a = c.a; float3 v = plain(c);
          v = mix(v, 0.05 + 0.93 * pow(max(v, 0.0), 0.90), p.strength); v = saturateColor(v, 1.0 - 0.10 * p.strength); v = mix(v, v + float3(0.045, -0.004, 0.060) * (1.0 - luma(v)) * (1.0 - luma(v)), p.strength);
          return premul(saturate(v * (1.0 + p.warmth * float3(0.10, 0.015, -0.14))), a);
        }
        float4 glints(FX fx, P p) { float4 c = fx.pass(0, fx.uv); float l = max3(c.r, c.g, c.b); return float4(c.rgb * smoothstep(0.52, 0.95, l), 0.0); }
        // Every small glint sends rays in a few directions. They get thinner and redder on the way.
        float4 rays(FX fx, P p) {
          float3 s = 0.0; if (p.stars <= 0.0) return 0.0;
          float from = fract(52.9829189 * fract(dot(floor(fx.pos * 0.5), float2(0.06711056, 0.00583715)))); // hides the steps (Jorge Jimenez' noise)
          for (int k = 0; k < p.rays; k++) {
            float a = (float(k) + 0.5) * TAU / float(p.rays) + (p.rays == 4 ? 0.0 : 0.35); float2 dir = float2(cos(a), sin(a)) * fx.unit();
            for (int i = 0; i < 20; i++) { float d = (float(i) + 0.5 + from) / 20.0; float2 at = fx.uv - dir * d * d * 210.0; float3 g = max(fx.pass(2, at).rgb - fx.pass(3, at).rgb * 1.7, 0.0); s += g * (0.25 + d) * (1.0 - d) * (1.0 - d) * mix(float3(1.0), float3(1.1, 0.75, 0.6), d); }
          }
          return float4(s * 0.95, 0.0);
        }
        float4 show(FX fx, P p) {
          float2 b = 1.4 * fx.unit(); float4 c = fx.pass(0, fx.uv), last = 0.25 * (fx.last(fx.uv + b) + fx.last(fx.uv - b) + fx.last(fx.uv + b * float2(1, -1)) + fx.last(fx.uv - b * float2(1, -1))); float3 v = c.rgb, glow = fx.pass(3, fx.uv).rgb, ray = fx.pass(4, fx.uv).rgb;
          // These cameras drew a thin light and dark line along every edge to make up for their soft tubes.
          float2 e = fx.unit() * float2(3.6, 2.6); float4 near_ = fx.pass(0, fx.uv + float2(e.x, 0.0)) + fx.pass(0, fx.uv - float2(e.x, 0.0)) + fx.pass(0, fx.uv + float2(0.0, e.y)) + fx.pass(0, fx.uv - float2(0.0, e.y));
          v = max(v + clamp((luma(plain(c)) - luma(plain(near_))) * 1.7, -0.13, 0.16) * p.strength * c.a, 0.0);
          // Gauze in front of the lens spreads a part of all light, not only of lamps.
          v = toGamma(mix(toLinear(v), toLinear(plain(fx.pass(5, fx.uv))) * 1.12 * c.a, 0.5 * (1.0 - exp(-1.05 * p.glow))));
          v = blendScreen(saturate(v), saturate(glow * p.glow * (1.15 - 0.85 * saturate(luma(v))))); v = blendScreen(v, saturate(ray * p.stars)); v = min(v, 1.0);
          // Too much light can't be read out at once: what was bright a moment ago is still there, red the longest.
          float3 keep = exp(-1.0 / (fx.fps * max(p.tails * float3(0.52, 0.27, 0.20), 1e-3))); float was = max3(last.r, last.g, last.b);
          // Most of it is gone at once and a faint rest stays, so dark things between bright ones don't fill up.
          v += max(last.rgb - v, 0.0) * keep * (1.0 - 0.17 * was * was) * smoothstep(0.20, 0.52, was);
          return float4(v, saturate(max(c.a, max3(v.r, v.g, v.b) * step(0.001, 1.0 - c.a))));
        }
        """)

    static let badReception = EffectDef(
        "badReception", "Bad Reception", .retro,
        about: "A television with a poor aerial: snow, ghosts, torn lines, waves of interference, a rolling picture and color that comes and goes.",
        tags: ["tv", "signal", "antenna", "aerial", "interference", "ghosting", "snow", "analog", "vertical hold", "lost signal", "television", "horror", "scary", "creepy", "rolling picture", "static noise", "lost picture", "broken tv", "bad tv"],
        params: [
            .percent("amount", "Bad Signal", 50, 0...100, "How weak the signal is. At 100 there is hardly more than snow"),
            .percent("snow", "Snow", 60, 0...100, "White and black specks from an empty channel"),
            .percent("ghosts", "Ghosts", 50, 0...100, "Faint copies beside the picture, thrown back by hills and houses"),
            .percent("tearing", "Tearing", 45, 0...100, "Lines that lose their place and slide sideways"),
            .percent("roll", "Rolling", 25, 0...100, "How often the picture slips and rolls over, with the black bar between two pictures"),
            .percent("color", "Color Loss", 50, 0...100, "Color that fades, flickers and goes wrong"),
            .percent("waves", "Interference", 35, 0...100, "Fine slanted waves and a slow bright band from another station"),
        ],
        presets: [
            EffectPreset("Rainy Night", ["amount": 40, "snow": 60, "ghosts": 75, "tearing": 25, "roll": 0, "color": 40]),
            EffectPreset("Distant Station", ["amount": 72, "snow": 80, "ghosts": 40, "tearing": 50, "roll": 20, "color": 85, "waves": 60]),
            EffectPreset("Lost Vertical Hold", ["amount": 40, "snow": 25, "tearing": 30, "roll": 100, "color": 20]),
            EffectPreset("Storm Outside", ["amount": 70, "snow": 55, "tearing": 100, "roll": 55, "color": 65, "waves": 50]),
            EffectPreset("Nearly Gone", ["amount": 90, "snow": 95, "ghosts": 60, "tearing": 70, "roll": 35, "color": 100]),
        ],
        passes: [.run("soft", scale: 0.5), .run("air"), .run("screen")],
        animated: true,
        shader: RetroKit.video + """
        // Y, I, Q with the little detail that fits through the air.
        float4 soft(FX fx, P p) {
          float s = 2.2 * fx.px / fx.size.x, n = 0.0; float4 o = 0.0;
          for (int i = -4; i <= 4; i++) { float d = float(i) * 0.6, w = exp(-0.5 * d * d); float4 c = fx.src(fx.uv + float2(d * s, 0.0)), k = fx.src(fx.uv + float2((d * 6.0 - 4.0) * s, 0.0)); o += float4(dot(c.rgb, float3(0.299, 0.587, 0.114)), rgb2yiq(k.rgb).yz, c.a) * w; n += w; }
          return o / n;
        }
        // A picture is followed by a dark pause before the next one begins: to the right, and below. Around words and cut-outs it stays clear.
        static float4 onAir(FX fx, float2 at, float solid) {
          if (fx.margin) return fx.pass(0, at);
          float2 gap = float2(1.11, 1.075), q = fract(at / gap) * gap; if (q.x > 1.0 || q.y > 1.0) return float4(q.y > 1.022 && q.y < 1.05 && q.x > 0.08 && q.x < 0.55 ? 0.0 : 0.035, 0.0, 0.0, 1.0) * solid;
          return fx.pass(0, q);
        }
        float4 air(FX fx, P p) {
          float n = field(fx), t = fx.time, x = fx.pos.x / fx.px, line = floor(fx.pos.y / (LINE * fx.px)), y = fx.uv.y, whole = fx.margin ? 0.0 : 1.0;
          // The signal swells and fades.
          float bad = saturate(p.amount * (0.72 + 0.62 * vnoise(float2(t * 0.9, 1.0)) + 0.14 * (hash11(n) - 0.5)));

          float T = t * mix(0.22, 1.3, p.roll), slip = floor(T) + smoothstep(1.0 - mix(0.30, 1.0, p.roll), 1.0, fract(T)); slip = p.roll > 0.0 ? slip * whole : 0.0;
          float shift = ((vnoise(float2(line * 0.013, t * 1.7)) - 0.5) * 22.0 + (hash12(float2(line, n)) - 0.5) * 5.0) * p.tearing * bad * 1.6;
          // A few times a second a bundle of lines loses its place altogether.
          for (int i = 0; i < 3; i++) {
            float f = float(i), beat = floor(t * (5.0 + 3.0 * f) + f * 0.4); float3 h = hash33(float3(beat, f, 3.0)); if (h.x > p.tearing * bad * 1.5) continue;
            float d = y - h.y, tall = 0.02 + 0.22 * h.z * h.z; shift += step(0.0, d) * step(d, tall) * (1.0 - 0.8 * d / tall) * (hash11(beat + f * 7.0) - 0.45) * 420.0 * p.tearing + (hash12(float2(line, n + f)) - 0.5) * 30.0 * p.tearing * step(0.0, d) * step(d, tall);
          }
          float2 at = float2(fx.uv.x + shift * fx.px / fx.size.x, y + slip * 1.075); float ux = fx.px / fx.size.x;
          float solid = min(min(fx.src(float2(0.02)).a, fx.src(float2(0.98, 0.02)).a), min(fx.src(float2(0.02, 0.98)).a, fx.src(float2(0.98)).a));
          float4 c = onAir(fx, at, solid); float a = c.w;

          // Echoes arrive later, so they stand to the right. Some are negative.
          float sway = 1.0 + 0.10 * sin(t * 2.3), g = p.ghosts * (0.5 + 0.5 * bad);
          float4 g1 = onAir(fx, at - float2(54.0 * sway * ux, 0.0), solid), g2 = onAir(fx, at - float2(131.0 * sway * ux, 0.0), solid), g3 = onAir(fx, at - float2(19.0 * ux, 0.0), solid);
          float Y = c.x + ((g1.x - 0.25 * g1.w) * 0.46 - (g2.x - 0.3 * g2.w) * 0.26 - (g3.x - c.x) * 0.22) * g; float2 iq = c.yz + g1.yz * 0.30 * g;

          // Another station: fine slanted waves that swim, and a slow band.
          float wave = sin(x * 0.42 + line * 1.9 + t * 31.0) * (0.35 + 0.65 * vnoise(float2(x / 300.0 + t * 0.5, line / 60.0))), hum = sin(TAU * (y * 0.9 - t * 0.33));
          Y += p.waves * (wave * 0.085 + hum * 0.06) * (0.45 + 0.75 * bad) * a; iq += p.waves * bad * 0.05 * float2(sin(x * 0.11 + line * 0.9 - t * 11.0), cos(x * 0.11 + line * 0.9 - t * 11.0)) * a;

          // The weaker the signal, the more the set turns up its own noise. On top of it come short clicks, white and black.
          float lost = saturate(bad * p.snow * 1.25), hiss = (along(x / 2.2, line, n) + along(x / 3.9, line, n + 31.0) + along(x / 8.3, line, n + 63.0)) / 1.5 - 1.0, click = along(x / 3.6, line, n + 90.0);
          float many = 0.02 + 0.45 * lost * lost; hiss = hiss * (0.30 + 0.75 * lost * lost) + (smoothstep(1.0 - many, 1.0, click) - 0.55 * smoothstep(many, 0.0, click)) * 0.75;
          Y = mix(Y, (Y - 0.42 * a) * 0.30 + 0.44 * a, lost * lost) + hiss * lost * 1.15 * a;

          // The color decoder gives up in stretches, and guesses in others.
          float hold = p.color * bad, lock = vnoise(float2(line / 34.0 + n * 0.21, t * 3.0)); float2 smear = float2(vnoise(float2(x / 60.0, line / 2.6) + hash21(n) * 90.0), vnoise(float2(x / 60.0, line / 2.6) - hash21(n) * 90.0)) - 0.5;
          iq = turn(iq, (vnoise(float2(t * 1.3, line / 90.0)) - 0.5) * 3.2 * hold) * (1.0 - saturate(hold * 0.9 + smoothstep(1.02 - hold, 1.12 - hold, lock)));
          iq = (iq + smear * (0.10 + 0.6 * length(c.yz)) * hold * 1.5 * a) * (1.0 - smoothstep(0.55, 0.95, lost));
          return float4(Y, iq, a);
        }
        float4 screen(FX fx, P p) {
          float2 l = float2(0.0, 0.5 * LINE * fx.px / fx.size.y); float4 c = (fx.prev(fx.uv - l) + fx.prev() * 1.6 + fx.prev(fx.uv + l)) / 3.6;
          float a = saturate(c.w); return float4(min(max(yiq2rgb(c.xyz), 0.0) * float3(0.97, 0.98, 1.0) + 0.02 * a, a), a);
        }
        """)

    static let securityCam = EffectDef(
        "securityCam", "Security Camera", .retro,
        about: "A cheap surveillance camera: wide lens, few frames a second, crude compression, gray or green picture and a time code with the camera's name.",
        tags: ["surveillance", "cctv", "night vision", "found footage", "timecode", "monochrome", "crime", "hidden camera", "security footage", "footage", "bodycam", "dashcam", "doorbell", "spy", "gas station", "poor quality"],
        params: [
            .percent("amount", "Low Quality", 55, 0...100, "How crudely the recorder compresses the picture, down to visible blocks"),
            .choice("color", "Picture", "mono", [("mono", "Black & White"), ("night", "Night Green"), ("blue", "Cold Blue"), ("faded", "Faded Color")], "Most of these cameras saw no color, least of all at night"),
            .percent("lens", "Wide Lens", 45, 0...100, "Bends the picture outward and darkens the corners"),
            .number("rate", "Frame Rate", 6, 1...60, .fps, "Recorders saved space with few frames", slider: 1...30),
            .percent("noise", "Noise", 40, 0...100, "Grain from a sensor that gets too little light"),
            .percent("light", "Lamp", 45, 0...100, "The camera's own light: bright in the middle, dark around"),
            .text("name", "Camera Name", "CAM 03  LOADING DOCK", "Top left. Leave it empty for none"),
            .text("stamp", "Date and Time", "2004-11-19  02:47:31", "Bottom left; the time runs on. Leave it empty for none"),
        ],
        presets: [
            EffectPreset("Parking Garage", ["name": "CAM 07  LEVEL B2", "stamp": "2006-02-08  23:18:04", "amount": 60, "light": 30]),
            EffectPreset("Night Vision", ["color": "night", "light": 90, "noise": 65, "name": "CAM 01  BACK DOOR", "stamp": "03:12:55", "rate": 10]),
            EffectPreset("Shop Counter", ["color": "faded", "amount": 45, "lens": 55, "light": 10, "noise": 25, "rate": 8, "name": "REGISTER 2", "stamp": "2001-07-21  16:05:40"]),
            EffectPreset("Elevator", ["color": "blue", "lens": 100, "amount": 50, "light": 25, "rate": 5, "name": "ELEVATOR B", "stamp": "2009-10-30  21:44:12"]),
            EffectPreset("Bad Connection", ["amount": 100, "rate": 2, "noise": 55]),
        ],
        passes: [.run("lens"), .run("across"), .run("pack"), .run("back"), .run("unpack"), .run("monitor")],
        assets: [.lines { p, clock in
            let held = clock - RetroKit.hold(p["rate"], clock)
            return [RetroKit.letters(p.text("name"), 4, 5, block: 3), RetroKit.letters(RetroKit.later(p.text("stamp"), max(held, 0)), 4, 95, anchor: Vec2(0, 1), block: 3)].filter { !$0.text.isEmpty }
        }],
        memory: .frames { p, _, t in [RetroKit.hold(p["rate"], t)] },
        animated: true,
        shader: RetroKit.letters + """
        // The recorder's own pixels: 480 lines or fewer, never finer than this render, and a whole number of blocks across the picture.
        static float2 dotSize(FX fx, P p) { float d = max(1.0, (2.25 + 2.25 * p.amount * p.amount) * fx.px); return fx.size / (8.0 * max(floor(fx.size / (8.0 * d)), 1.0)); }
        static float held(FX fx, P p) { return fmod(floor(fx.time * p.rate + 0.01), 983.0); }
        // Y, I, Q through a wide lens.
        float4 lens(FX fx, P p) {
          float2 d = dotSize(fx, p), at = (floor(fx.pos / d) + 0.5) * d / fx.size, q = (at - 0.5) * float2(fx.aspect, 1.0);
          float k = 1.1 * p.lens / max(1.0, fx.aspect * fx.aspect * 0.4), side = 0.25 * max(1.0, fx.aspect * fx.aspect); if (!fx.margin) q *= (1.0 + k * dot(q, q)) / (1.0 + k * side);
          at = q / float2(fx.aspect, 1.0) + 0.5; float2 e = 0.45 * d / fx.size;
          float4 c = 0.25 * (fx.echo(0, at + e) + fx.echo(0, at - e) + fx.echo(0, at + e * float2(1, -1)) + fx.echo(0, at - e * float2(1, -1)));
          if (!fx.margin) c.rgb *= smoothstep(0.012, 0.0, max(abs(at.x - 0.5), abs(at.y - 0.5)) - 0.5);
          return float4(rgb2yiq(c.rgb), c.a);
        }
        // Real block compression: 8 by 8 pixels become waves, their strengths are rounded, and the waves become pixels again.
        static float4 at8(FX fx, P p, int i, float2 cell) { return fx.passT[i].sample(smpNearest, fx.map((cell + 0.5) * dotSize(fx, p) / fx.size)); }
        static float4 forward(FX fx, P p, int i, float2 along_) {
          float2 c = floor(fx.pos / dotSize(fx, p)), b = floor(c / 8.0) * 8.0; float u = dot(c - b, along_); float4 s = 0.0;
          for (int k = 0; k < 8; k++) s += at8(fx, p, i, mix(c, b + float(k), along_)) * cos((2.0 * float(k) + 1.0) * u * PI / 16.0);
          return s * (u < 0.5 ? 0.35355 : 0.5);
        }
        static float4 inverse(FX fx, P p, int i, float2 along_) {
          float2 c = floor(fx.pos / dotSize(fx, p)), b = floor(c / 8.0) * 8.0; float x = dot(c - b, along_); float4 s = 0.0;
          for (int k = 0; k < 8; k++) s += at8(fx, p, i, mix(c, b + float(k), along_)) * (k == 0 ? 0.35355 : 0.5) * cos((2.0 * x + 1.0) * float(k) * PI / 16.0);
          return s;
        }
        float4 across(FX fx, P p) { return forward(fx, p, 0, float2(1, 0)); }
        float4 pack(FX fx, P p) {
          float4 c = forward(fx, p, 1, float2(0, 1)); if (p.amount <= 0.0) return c;
          float2 f = floor(fx.pos / dotSize(fx, p)); f -= floor(f / 8.0) * 8.0; float step_ = pow(p.amount, 1.5) * (0.13 + 0.15 * (f.x + f.y)); // fine waves are rounded hardest
          float3 q = step_ * float3(1.0, 1.6, 1.6); c.rgb = sign(c.rgb) * floor(abs(c.rgb) / q + 0.42) * q; return c;
        }
        float4 back(FX fx, P p) { return inverse(fx, p, 2, float2(1, 0)); }
        float4 unpack(FX fx, P p) { return inverse(fx, p, 3, float2(0, 1)); }
        float4 monitor(FX fx, P p) {
          float2 d = dotSize(fx, p), e = float2(0.35 * d.x, 0.0) / fx.size; float n = held(fx, p), a = fx.pass(0, fx.uv).a; float2 q = fx.centered();
          float3 c = 0.5 * fx.pass(4, fx.uv).rgb + 0.25 * (fx.pass(4, fx.uv + e).rgb + fx.pass(4, fx.uv - e).rgb);
          // Its own lamp lights the middle; the electronics lift the dark and add their hiss.
          float r2 = dot(q, q) / (0.25 + 0.25 * fx.aspect * fx.aspect), lit = mix(1.0, 0.24 + 1.35 * exp(-2.8 * r2), p.light); c *= lit;
          float2 cell = floor(fx.pos / d); float hiss = hash13(float3(cell, n)) + hash13(float3(cell + 71.0, n)) - 1.0, row = hash12(float2(cell.y, n)) - 0.5;
          float Y = c.x / max(a, 1e-3); Y += (hiss * 0.23 + row * 0.05) * p.noise * (1.0 - 0.55 * saturate(Y));
          Y = mix(Y, smoothstep(-0.06, 0.92, Y), 0.65) * 0.95 + 0.035; float3 v;
          if (p.color == 0) v = Y * float3(0.96, 1.0, 0.99);
          else if (p.color == 1) v = float3(0.10, 0.95, 0.32) * Y + float3(0.55, 0.35, 0.45) * pow(saturate(Y), 3.0);
          else if (p.color == 2) v = float3(0.68, 0.88, 1.06) * Y + float3(0.0, 0.01, 0.035);
          else v = yiq2rgb(float3(Y, c.yz / max(a, 1e-3) * 0.62)) * float3(1.0, 1.0, 0.88) + float3(0.02, 0.03, 0.0);
          float2 w = abs(fx.uv - 0.5) * 2.0; if (!fx.margin) v *= 1.0 - (0.25 + 0.45 * p.lens) * smoothstep(0.55, 1.35, length(w * w));
          return letters(fx, 0, float2(0.04, 0.05), 3.0, premul(saturate(v), a));
        }
        """)

    static let interlaced = EffectDef(
        "interlaced", "Interlaced", .retro,
        about: "Shows video the way old televisions got it, half the lines at a time, so everything that moves grows fine teeth at its edges.",
        tags: ["combing", "fields", "scanlines", "video", "tv", "lines", "deinterlace", "digital video", "comb", "horizontal lines", "camcorder"],
        params: [
            .percent("strength", "Combing", 100, 0...100, "How strongly the lines from a moment ago show"),
            .px("height", "Line Height", 3, 1...100, "2 to 3 looks like television, more turns into stripes", slider: 1...24),
            .number("apart", "Frames Apart", 1, 0.5...30, .none, "How old the other lines are; more gives longer teeth", slider: 0.5...8),
            .percent("dark", "Darker Lines", 22, 0...100, "Darkens every other line, so that the lines show on still pictures, too"),
            .choice("first", "Newer Lines", "even", [("even", "Even"), ("odd", "Odd"), ("turns", "Taking Turns")], "Taking turns makes the lines flicker like on a real screen"),
        ],
        presets: [
            EffectPreset("Digital Video", ["height": 2.25, "dark": 0]),
            EffectPreset("Flickering Tube", ["height": 3, "dark": 35, "first": "turns"]),
            EffectPreset("Venetian Blind", ["height": 18, "apart": 4, "dark": 15]),
            EffectPreset("Long Teeth", ["height": 5, "apart": 7, "dark": 10]),
        ],
        memory: .frames { p, fps, _ in [-p["apart"] / fps] },
        animated: true, showcase: ["height": 9, "apart": 2, "dark": 35],
        shader: """
        float4 effect(FX fx, P p) {
          float h = max(p.height, 1.0), row = fx.pos.y / h, line = floor(row); bool odd = fmod(line + (p.first == 1 ? 1.0 : (p.first == 2 ? floor(fx.time * 30.0 + 0.01) : 0.0)), 2.0) > 0.5;
          // Lines finer than two pixels can't be told apart any more and blend.
          float clear_ = smoothstep(1.0, 1.9, p.height); float2 at = float2(fx.uv.x, mix(fx.uv.y, (line + 0.5) * h / fx.size.y, 0.6 * smoothstep(8.0, 3.0, h / fx.px)));
          float4 now = fx.src(at), then_ = mix(now, fx.echo(0, at), p.strength);
          float4 c = odd ? then_ * (1.0 - p.dark) : now; return mix((now + then_ * (1.0 - p.dark)) * 0.5, c, clear_);
        }
        """)
}
