import EditCore

extension GlitchEffects {
    static let signalLoss = EffectDef(
        "signalLoss", "Signal Loss", .glitch,
        about: "A digital broadcast that breaks up: parts of the picture freeze, rows of blocks go missing or slide away, and at times the whole picture drops out to color bars.",
        tags: ["no signal", "tv", "broadcast", "freeze", "blocks", "color bars", "dropout", "satellite", "bars", "video glitch", "corrupted", "stream", "test card", "broken"],
        params: [
            .percent("amount", "Amount", 60, 0...100, "How much of the picture is hit"),
            .percent("often", "How Often", 65, 0...100, "How much of the time the signal is bad"),
            .px("block", "Block Size", 40, 8...240, "Size of the pieces that get lost", slider: 12...120),
            .choice("fill", "Lost Blocks", "gray", [("gray", "Gray"), ("green", "Green"), ("black", "Black"), ("frozen", "Old Picture")], "What shows where nothing arrives"),
            .percent("drops", "Full Dropouts", 12, 0...100, "How often the whole picture is gone for a moment"),
            .choice("drop", "Drop To", "bars", [("bars", "Color Bars"), ("blue", "Blue Screen"), ("black", "Black"), ("snow", "Snow")], "What a full dropout shows").when("drops", over: 0),
            .text("message", "Message", "NO SIGNAL", "Written on the blue and black screens").when("drop", "blue", "black"),
            .seed(),
        ],
        presets: [
            EffectPreset("Light Rain", ["amount": 35, "often": 75, "block": 24, "fill": "frozen", "drops": 0, "seed": 2]),
            EffectPreset("Storm", ["amount": 90, "often": 100, "drops": 25, "fill": "green"]),
            EffectPreset("Blue Screen", ["amount": 70, "often": 80, "drops": 100, "drop": "blue"]),
            EffectPreset("Off Air", ["drops": 100, "often": 100, "drop": "bars", "amount": 100]),
        ],
        assets: [.lines { p, _ in [.init(p.text("message"), at: Vec2(50, 50), anchor: Vec2(0.5, 0.5), size: 64, font: "Menlo", weight: 700, tracking: 6)] }],
        // Old pictures come from the start of the bad stretch, and from a moment before it.
        memory: .frames { _, _, time in let into = time.truncatingRemainder(dividingBy: 0.8); return [-into, -min(time, into + 0.5)] }, animated: true,
        shader: tools + """
        static float3 barColor(float i) { return float3(fmod(floor(i / 2.0), 2.0) < 1.0, i < 4.0, fmod(i, 2.0) < 1.0) * 0.75; }
        static float3 bars(float2 uv) {
          float i = clamp(floor(uv.x * 7.0), 0.0, 6.0), x = uv.x;
          if (uv.y < 0.67) return barColor(i);
          if (uv.y < 0.75) return fmod(i, 2.0) > 0.5 ? float3(0.07) : barColor(6.0 - i);
          return x < 0.18 ? float3(0.0, 0.13, 0.3) : (x < 0.36 ? float3(1.0) : (x < 0.54 ? float3(0.2, 0.0, 0.42) : float3(0.07 + 0.045 * (step(0.76, x) - step(0.80, x)))));
        }
        float4 effect(FX fx, P p) {
          float s = salt(fx, p.seed), stretch = floor(fx.time / 0.8), into = fract(fx.time / 0.8), k = floor(fx.time * 9.0);
          float3 h = hash32(float2(stretch, s));
          if (h.x >= p.often) return fx.src();
          float alpha = fx.src().a;
          // Everything gone.
          if (h.y < p.drops && into < 0.35 + 0.65 * p.drops) {
            float3 c = p.drop == 0 ? bars(fx.uv) : (p.drop == 1 ? float3(0.04, 0.08, 0.72) : (p.drop == 2 ? float3(0.02) : float3(hash13(float3(floor(fx.pos / fx.px / float2(3.0, 2.0)), floor(fx.time * 24.0))))));
            if (p.drop == 1 || p.drop == 2) c = mix(c, float3(0.95), fx.aux(0, fx.uv).a);
            return premul(c, alpha);
          }
          float amount = p.amount * (0.65 + 0.35 * hash12(float2(k, s + 2.0))), b = max(p.block, 4.0); float2 uv = fx.uv, cell = floor(fx.pos / b), cells_ = ceil(fx.size / b);
          // Bands that slide: a few for the whole bad stretch, some only for a moment.
          float2 band = uneven(uv.y * 6.0 + 3.0 * h.z, 0.9, s + stretch); float3 g = hash32(float2(band.x, stretch + s + 4.0));
          if (g.x < amount * 0.55) uv.x += (g.y - 0.5) * 0.45 * (g.z < 0.5 ? 1.0 : step(0.4, hash12(float2(band.x, k + s))));
          // Rows are lost in groups, each from some block on to the right; groups keep their place for a while, single rows flicker.
          float2 group = uneven(cell.y / 4.0 + 7.0 * h.z, 0.8, s + stretch * 3.0); float3 r = hash32(float2(group.x, stretch + s)), q = hash32(float2(cell.y, k + s));
          float at = r.y * 1.1 - 0.25 + 0.25 * q.x, len = (0.25 + 0.9 * r.z) * (0.5 + 0.7 * q.y), x = (cell.x + 0.5) / cells_.x;
          bool lost = (r.x < amount * 0.85 && q.z < 0.45 + 0.6 * amount || q.z > 1.0 - 0.12 * amount) && x > at && x < at + len;
          if (!lost) return pick(fx, uv);
          // What is left of them comes in runs of blocks: an old picture, one block repeated, its average, a single wave, or nothing.
          float run = floor(cell.x / (1.0 + floor(4.0 * hash12(float2(cell.y, k + s + 7.0))))); float4 c = float4(hash33(float3(run, cell.y, k + s)), hash12(cell + s + stretch));
          float4 flat_ = fx.echo(0, (cell + 0.5) * b / fx.size);
          if (p.fill != 3 && c.x < 0.30) { float3 none = p.fill == 0 ? float3(0.5) : (p.fill == 1 ? float3(0.02, 0.62, 0.12) : float3(0.0)); return premul(none + 0.05 * (c.w - 0.5), alpha); }
          if (c.x < 0.55) return fx.echo(1, fx.uv + (floor(c.yz * 5.0) - 2.0) * b * float2(2.0, 1.0) / fx.size);
          if (c.x < 0.70) return fx.echo(0, (float2(run * 3.0, cell.y) + fract(fx.pos / b)) * b / fx.size);
          if (c.x < 0.82) return flat_;
          if (c.x < 0.90) { float2 w = fract(fx.pos / b) * PI * floor(c.yz * float2(6.0, 4.0) + 1.0); return premul(clamp(plain(flat_) + 0.4 * cos(w.x) * cos(w.y) * (c.wyz + 0.2), 0.0, 1.0), flat_.a); }
          return fx.echo(0, uv);
        }
        """)

    static let interference = EffectDef(
        "interference", "Interference", .glitch,
        about: "A bad cable or a radio too close: slow bars roll through, fine slanted waves crawl over the picture, ghosts and sparks of noise. An analog fault rather than a digital one.",
        tags: ["analog", "bad reception", "hum", "herringbone", "ghosting", "cable", "tv", "old tv", "waves", "analog glitch", "distorted", "radio", "static noise"],
        params: [
            .percent("amount", "Amount", 70, 0...100, "All of it together"),
            .percent("bars", "Rolling Bars", 60, 0...100, "Wide dark and bright bands that wander up"),
            .percent("waves", "Fine Waves", 55, 0...100, "A slanted pattern of thin lines"),
            .percent("ghost", "Ghost", 45, 0...100, "A pale second picture beside the first"),
            .percent("noise", "Noise", 40, 0...100, "Sparks and grain, strongest inside the bars"),
            .px("bend", "Bend", 24, 0...400, "How far the bars push the picture sideways", slider: 0...120),
            .percent("color", "Color Drift", 45, 0...100, "Colors shift and lose their hold inside the bars"),
            .number("speed", "Speed", 1, 0...5, .times, "How fast bars and waves travel; 0 stops them"),
        ],
        presets: [
            EffectPreset("Loose Plug", ["amount": 60, "waves": 15, "noise": 90, "bend": 70, "bars": 100]),
            EffectPreset("Radio Nearby", ["waves": 100, "bars": 20, "ghost": 0, "noise": 15, "bend": 4]),
            EffectPreset("Old Antenna", ["ghost": 100, "waves": 20, "noise": 55, "bars": 30, "bend": 10]),
        ],
        animated: true,
        margin: { $0["bend"] * 1.5 + 40 },
        shader: tools + """
        float4 effect(FX fx, P p) {
          float t = fx.time * p.speed, y = fx.pos.y / fx.px, x = fx.pos.x / fx.px, line = floor(y / 2.0), k = floor(fx.time * 24.0);
          // Two bands wander up at different speeds; one is wide and soft, one narrow and rough.
          float a = fract(y / 1080.0 * 0.8 + t * 0.13), b = fract(y / 1080.0 * 1.15 + t * 0.21 + 0.4);
          float wide = smoothstep(0.45, 0.95, sin(a * PI)), thin = smoothstep(0.075, 0.02, abs(b - 0.5) + 0.03 * (vnoise(float2(line * 0.7, k)) - 0.5));
          float bar = clamp(wide * 0.7 + thin, 0.0, 1.0) * p.bars * p.amount;
          float push = (sin(a * TAU) * wide * 0.8 + thin * (1.3 * (vnoise(float2(line * 0.35, k * 0.7)) - 0.35) + 0.5)) * p.bend * p.amount;
          push += (hash12(float2(line, k)) - 0.5) * thin * p.bend * 0.5 * p.amount;
          float2 uv = fx.uv + float2(push / fx.size.x, 0.0);
          float4 c = pick(fx, uv); float ghost = p.ghost * p.amount;
          // Ghosts: the same picture a moment later, once pale and once as a faint negative. Color arrives a little late, too.
          float4 g1 = pick(fx, uv - float2(26.0 * fx.px / fx.size.x, 0.0)), g2 = pick(fx, uv - float2(58.0 * fx.px / fx.size.x, 0.0)), late = pick(fx, uv - float2((3.0 + 14.0 * bar) * p.color * p.amount * fx.px / fx.size.x, 0.0));
          float alpha = max(c.a, ghost * 0.4 * g1.a); float3 v = c.rgb + (g1.rgb - c.rgb * 0.7) * 0.5 * ghost - g2.rgb * 0.18 * ghost;
          float3 q = rgb2yiq(v), w = rgb2yiq(late.rgb); q.yz = mix(q.yz, w.yz, p.color);
          float turn_ = p.color * p.amount * (bar * 2.2 * sin(y * 0.011 + t * 2.0) + 0.25 * sin(y * 0.004 - t)); q.yz = turn(q.yz, turn_) * (1.0 - 0.6 * bar * p.color);
          // Slanted waves: a carrier that swells here and there, and the wide, slow pattern it makes against the lines.
          float swell = 0.4 + 0.6 * vnoise(float2(y * 0.006 - t * 0.5, t * 0.7)), bow = sin(y * 0.012 + t * 2.0) * 2.0;
          float wave = sin(x * 0.27 + y * 0.44 + bow - t * 21.0) * swell + 0.45 * sin(x * 0.024 - y * 0.041 + bow * 0.6 + t * 5.0);
          // Lines finer than a pixel fade away instead of flickering.
          wave *= p.waves * p.amount * smoothstep(0.08, 0.2, fx.px);
          q.x = q.x * (1.0 - 0.45 * wide * p.bars * p.amount) + (wave * 0.16 + thin * p.bars * p.amount * 0.22) * alpha;
          q.yz += wave * 0.12 * p.color * float2(cos(x * 0.05 + t * 4.0), sin(x * 0.05 + t * 4.0)) * alpha;
          // Grain in short dashes, with bright sparks inside the bars.
          float2 dash = float2(floor((fx.pos.x + hash12(float2(line, k)) * 50.0) / max(1.0, 3.5 * fx.px)), floor(fx.pos.y / max(1.0, 2.0 * fx.px))); float n = hash13(float3(dash, k));
          q.x += ((n - 0.5) * (0.14 + 0.5 * bar) + smoothstep(1.0 - 0.10 * bar - 0.0015, 1.0, n) * 0.8) * p.noise * p.amount * alpha;
          return float4(clamp(yiq2rgb(q), 0.0, alpha), alpha);
        }
        """)

    static let hologram = EffectDef(
        "hologram", "Hologram", .glitch,
        about: "Turns a cutout, title or object into a projection of light: see-through, glowing at its edges, with scan lines, flicker and a lit base. Put it on something cut out, over another clip.",
        tags: ["projection", "sci-fi", "future", "ghost", "scanlines", "cyberpunk", "holo", "3d", "star", "message", "transparent", "space"],
        params: [
            .percent("amount", "Strength", 100, 0...150, "How bright the light is"),
            .color("color", "Color", "#3FD9FF", "The color of the light"),
            .percent("seeThrough", "See-Through", 45, 0...100, "How much of what is behind shows, mostly through dark parts"),
            .percent("own", "Own Colors", 15, 0...100, "How much of the original colors stays"),
            .px("line", "Line Spacing", 7, 2...80, "Distance between scan lines", slider: 3...30),
            .percent("glow", "Glow", 60, 0...200, "Light around the edges"),
            .percent("flicker", "Flicker", 45, 0...100, "Unsteady light and pieces that jump aside"),
            .percent("base", "Base Light", 45, 0...150, "The projector's light, rising from below"),
        ],
        presets: [
            EffectPreset("Distress Call", ["flicker": 100, "line": 9, "seeThrough": 60, "own": 0]),
            EffectPreset("Violet Idol", ["color": "#B06CFF", "own": 45, "glow": 110, "flicker": 20]),
            EffectPreset("Warning Red", ["color": "#FF4338", "flicker": 70, "base": 80, "own": 0]),
            EffectPreset("Clean Display", ["flicker": 0, "line": 4, "own": 35, "base": 0, "seeThrough": 30]),
        ],
        passes: [.run("shape", scale: 0.5), .blur(scale: 0.5, input: 0) { _ in 7 }, .blur(scale: 0.25, input: 0) { _ in 44 }, .run("light")],
        animated: true, margin: { $0["base"] > 0 ? 90 : 60 }, stage: .dark,
        shader: tools + """
        float4 shape(FX fx, P p) { float4 c = fx.src(); return float4(luma(c.rgb) * float3(1.0), c.a); }
        float4 light(FX fx, P p) {
          float t = fx.time, k = floor(t * 18.0), y = fx.pos.y / fx.px;
          // Now and then a slice jumps aside for a moment.
          float n = floor(t * 7.0), hit = step(1.0 - p.flicker * 0.45, hash11(n)), at = hash11(n + 0.5) * fx.size.y / fx.px, high = 14.0 + 80.0 * hash11(n + 0.7);
          float jump = hit * step(at, y) * step(y, at + high) * (hash11(n + 0.9) - 0.5) * 90.0, shiver = p.flicker * 2.5 * (hash12(float2(floor(y / 3.0), k)) - 0.5);
          float2 off = float2((jump + shiver) * fx.px / fx.size.x, 0.0), uv = fx.uv + off, apart = float2(3.0 + abs(jump) * 0.15, 0.0) * fx.px / fx.size.x;
          float4 c = fx.src(uv); float a = c.a, near_ = fx.pass(1, uv).a, far = fx.pass(2, fx.uv).a;
          float3 own = float3(plain(fx.src(uv + apart)).r, plain(c).g, plain(fx.src(uv - apart)).b); float l = luma(own);
          // Edges catch the light, like a thin shell seen from the side.
          float rim = a * smoothstep(0.95, 0.45, near_), detail = clamp((l - luma(plain(fx.pass(1, uv)))) * 5.0, -0.4, 0.9);
          float fine = mix(0.75, 0.42 + 0.58 * pow(0.5 + 0.5 * cos(TAU * (fx.pos.y / max(p.line, 2.0) - t * 1.2)), 0.8), smoothstep(1.5, 3.0, p.line)), roll = fract(y / 700.0 + t * 0.35), band = exp(-9.0 * roll) * smoothstep(0.0, 0.05, roll);
          float body = pow(l, 0.8) * 0.95 + 0.16 + 0.5 * detail; float3 tint = p.color.rgb, hot = mix(tint, float3(1.0), 0.65);
          float3 v = mix(tint * body, mix(own, tint, 0.35) * 1.25, p.own) + hot * (rim * 1.05 + 0.4 * smoothstep(0.7, 1.0, body)) + tint * band * 0.4;
          v *= fine; float solid = a * mix(1.0, clamp(0.18 + 0.85 * body + rim, 0.0, 1.0) * (0.55 + 0.45 * fine), p.seeThrough);
          float unsteady = 1.0 - p.flicker * (0.16 * hash11(k) + 0.55 * step(0.93, hash11(floor(t * 11.0) + 3.0)));
          // The lamp below: its rays fan out upward. Each is as bright as what it meets on its way, and dimmer with distance.
          float base = fx.size.y / fx.px + 26.0, tall = max(base, 200.0), wide = fx.size.x / fx.px, up = base - y, x = (fx.uv.x - 0.5) * wide / (0.75 + 0.35 * up / tall), carried = 0.0;
          for (int i = 0; i < 14; i++) { float h = (float(i) + hash12(fx.pos)) / 14.0 * tall; carried += fx.pass(1, float2(0.5 + x * (0.75 + 0.35 * h / tall) / wide, (base - h) / base * (base / (fx.size.y / fx.px)))).a; }
          float rays = 0.7 + 0.3 * vnoise(float2(x * 0.035, t * 0.7)) + 0.3 * (vnoise(float2(x * 0.11, t * 1.3)) - 0.5);
          float beam = p.base * smoothstep(0.0, 6.0, carried) * rays * (exp(-up / tall * 2.6) + 1.3 * exp(-abs(up) / 12.0)) * smoothstep(-24.0, 0.0, up);
          float halo = (0.55 * far + 0.5 * near_ * (1.0 - a)) * p.glow; float3 air = tint * (halo * 0.75 + beam * (0.5 + 0.3 * a));
          float k2 = p.amount * unsteady; v *= k2; air *= k2;
          return float4(v * solid + air, clamp(solid * min(k2, 1.0) + luma(air) * 0.35, 0.0, 1.0));
        }
        """)

    static let terminalFeed = EffectDef(
        "terminalFeed", "Terminal Feed", .glitch,
        about: "The picture on an old computer screen: one glowing color, thin lines, a beam that sweeps down, and running code in the corners. For hackers, surveillance and machines that watch.",
        tags: ["hacker", "monochrome", "green screen", "phosphor", "code", "surveillance", "computer", "hacking", "night vision", "hacked", "old computer", "robot vision", "command line", "green text", "data", "spy"],
        params: [
            .percent("amount", "Brightness", 100, 20...200, "How strongly the screen shines"),
            .color("color", "Color", "#3DFF7C", "The glow of the screen"),
            .percent("edges", "Outlines", 35, 0...100, "Turns the picture into glowing lines"),
            .px("line", "Line Spacing", 5, 2...40, "Distance between the lines of the screen", slider: 3...20),
            .percent("glow", "Glow", 60, 0...200, "Light that spills around bright parts"),
            .number("sweep", "Sweep", 0.45, 0...4, .times, "Passes of the bright beam per second"),
            .toggle("code", "Code Overlay", true, "Running numbers and a label in the corners"),
            .text("label", "Label", "FEED 03 // LIVE", "Written top left").when("code", "true"),
        ],
        presets: [
            EffectPreset("Amber Monitor", ["color": "#FFB02E", "edges": 15]),
            EffectPreset("Wire Scan", ["edges": 100, "glow": 110, "color": "#54E6FF"]),
            EffectPreset("Paper White", ["color": "#EAF4FF", "edges": 10, "glow": 30, "line": 4]),
            EffectPreset("Clean Green", ["code": false, "edges": 20, "line": 7]),
        ],
        passes: [.run("mono", scale: 0.5), .blur(scale: 0.5) { _ in 5 }, .blur(scale: 0.25, input: 0) { _ in 36 }, .run("screen")],
        assets: [.lines { p, clock in terminalLines(p, clock) }], animated: true,
        shader: tools + """
        static float lightOf(FX fx, P p, float2 uv) {
          float2 e = 1.6 * fx.unit(); float4 c = fx.src(uv);
          float x = luma(fx.src(uv + float2(e.x, 0)).rgb) - luma(fx.src(uv - float2(e.x, 0)).rgb), y = luma(fx.src(uv + float2(0, e.y)).rgb) - luma(fx.src(uv - float2(0, e.y)).rgb);
          float l = luma(c.rgb); l = l * l * (3.0 - 2.0 * l) * 0.95 + 0.02;
          return mix(l, l * 0.22, p.edges) + p.edges * 2.3 * length(float2(x, y));
        }
        float4 mono(FX fx, P p) { return float4(float3(lightOf(fx, p, fx.uv) + fx.aux(0, fx.uv).a * 0.9), 1.0); }
        float4 screen(FX fx, P p) {
          float t = fx.time, k = floor(t * 24.0), jitter = (hash12(float2(floor(fx.pos.y / max(p.line, 1.0)), k)) - 0.5) * 1.6 * fx.px + 26.0 * fx.px * step(0.985, hash11(floor(t * 9.0))) * (vnoise(float2(fx.uv.y * 14.0, k)) - 0.5);
          float2 uv = fx.uv + float2(jitter / fx.size.x, 0.0); float words = fx.aux(0, uv).a, dark = 0.0;
          if (p.code) for (int i = 0; i < 8; i++) dark += fx.aux(0, uv + turn(float2(4.0, 0.0), float(i) * PI / 4.0) * fx.unit()).a; // the picture steps back behind the letters
          float l = lightOf(fx, p, uv) * (1.0 - 0.8 * min(max(words, dark * 0.45), 1.0));
          l += fx.pass(1, uv).r * 0.25 * p.glow + fx.pass(2, uv).r * 0.55 * p.glow;
          // Behind the beam the screen is freshly lit and fades.
          float behind = fract(t * p.sweep - fx.uv.y); l *= p.sweep > 0.0 ? 0.80 + 0.55 * exp(-7.0 * behind) : 1.0; l += p.sweep > 0.0 ? 0.10 * exp(-90.0 * behind) : 0.0;
          float rows = mix(0.72, 0.34 + 0.66 * pow(0.5 + 0.5 * cos(TAU * fx.pos.y / max(p.line, 2.0)), 0.7), smoothstep(1.4, 2.6, p.line));
          l = (l + 0.035 * (hash13(float3(floor(fx.pos / max(1.0, 2.0 * fx.px)), k)) - 0.3)) * rows * 1.35 + words * 1.25;
          float2 q = fx.uv - 0.5; l *= p.amount * (1.0 - 0.55 * smoothstep(0.25, 0.75, length(q * float2(1.0, 0.95)))) * (0.97 + 0.03 * hash11(k));
          // Weak light has the pure color, strong light burns out to white.
          float3 c = p.color.rgb * l + (1.0 - p.color.rgb) * smoothstep(0.75, 1.7, l) * 0.75;
          return premul(clamp(c, 0.0, 1.0), max(fx.src(uv).a, words));
        }
        """)

    /// The corners of the terminal: a label, a running clock, and code that scrolls a few times a second.
    private static func terminalLines(_ p: ParamValues, _ clock: Double) -> [EffectAsset.Line] {
        guard p.bool("code") else { return [] }
        func hex(_ n: Int, _ digits: Int) -> String { let s = String(n, radix: 16, uppercase: true); return String(repeating: "0", count: max(0, digits - s.count)) + s }
        func noise(_ n: Int) -> Int { var x = UInt64(truncatingIfNeeded: n &* 7919 &+ 104_729); x ^= x << 13; x ^= x >> 7; x ^= x << 17; return Int(x & 0xFFFF) }
        func two(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }
        let words = ["MOV", "CMP", "JNZ", "SYNC", "READ", "XOR", "PUSH", "CALL", "LOOP", "HASH", "PING", "SEEK"]
        let top = Int(clock * 5), code = (0..<6).map { i -> String in
            let n = top + i
            return "\(hex(0x4A00 + n * 4, 4))  \(words[noise(n) % words.count])  \(hex(noise(n + 50), 4)) \(hex(noise(n + 90) & 0xFF, 2))"
        }.joined(separator: "\n")
        let s = Int(clock), frames = Int(clock * 24) % 24, blink = Int(clock * 2) % 2 == 0
        let time = "\(two(s / 3600)):\(two(s / 60 % 60)):\(two(s % 60)):\(two(frames))"
        func line(_ t: String, _ x: Double, _ y: Double, _ a: Vec2, _ size: Double) -> EffectAsset.Line { .init(t, at: Vec2(x, y), anchor: a, size: size, font: "Menlo", weight: 700) }
        return [
            line("> " + p.text("label") + (blink ? " \u{2588}" : ""), 3, 4.5, Vec2(0, 0), 30), line(time, 97, 4.5, Vec2(1, 0), 30),
            line(code, 3, 95.5, Vec2(0, 1), 21), line("X \(hex(noise(top / 3), 4))  Y \(hex(noise(top / 3 + 9), 4))\nBUF \(two(noise(top / 2) % 100))%", 97, 95.5, Vec2(1, 1), 21),
        ]
    }
}
