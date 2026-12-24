import EditCore

/// A video recorder that doesn't just play: paused, and winding with the picture on.
extension RetroEffects {
    static let tapePause = EffectDef(
        "tapePause", "Tape Pause", .retro,
        about: "The trembling still of a paused video tape: a held picture that shakes between two fields, with bars of noise and a PAUSE sign.",
        tags: ["freeze", "still", "video", "vhs", "80s", "noise bar", "hold", "frame hold", "pause screen", "paused", "screen", "tape", "vcr pause"],
        params: [
            .percent("noise", "Noise Bars", 60, 0...100, "How much of the picture the recorder can't read"),
            .integer("bars", "Number of Bars", 1, 1...6, "How many bands of noise cross the picture").when("noise", over: 0),
            .percent("place", "Bar Position", 84, 0...100, "Where the bar stands; with several bars, where the first one does").when("noise", over: 0),
            .percent("drift", "Bar Drift", 12, -200...200, "How fast the bars wander; at 100 one takes six seconds through the picture").when("noise", over: 0),
            .percent("shake", "Shake", 55, 0...200, "The picture trembles up and down and at its edges"),
            .percent("wear", "Tape Wear", 50, 0...100, "Softness, smeared color and noise in the whole picture"),
            .number("at", "Pause At", 0, 0...36000, .seconds, "Plays normally until this moment of the clip, then holds it", slider: 0...30),
            .toggle("sign", "Pause Sign", true, "PAUSE and the counter, as the recorder writes them"),
        ],
        presets: [
            EffectPreset("Good Machine", ["noise": 25, "place": 97, "drift": 0, "shake": 25, "wear": 30]),
            EffectPreset("Old Machine", ["noise": 80, "bars": 2, "place": 30, "drift": 25, "shake": 90, "wear": 75]),
            EffectPreset("Can't Hold Still", ["noise": 100, "bars": 3, "drift": 150, "shake": 180, "wear": 80]),
            EffectPreset("No Sign", ["sign": false, "noise": 50, "place": 88, "shake": 40]),
        ],
        passes: [.run("fields"), .run("chroma", scale: 0.25), .run("luma"), .run("tape"), .run("screen")],
        assets: [.lines { p, clock in
            guard p.bool("sign") else { return [] }
            let held = clock >= p["at"], count = RetroKit.counter(min(clock, p["at"]) + 754)
            return [RetroKit.letters(held ? "PAUSE ❚❚" : "PLAY ▶", 6, 7), RetroKit.letters(count, 6, 93, anchor: Vec2(0, 1))]
        }],
        memory: .frames { p, fps, t in [min(0, p["at"] - t), min(0, p["at"] - t) - 0.5 / fps] },
        animated: true,
        margin: { _ in 70 },
        shader: RetroKit.video + RetroKit.tape + RetroKit.letters + """
        // Playing, the lines come from two fields in turn. Paused, the head reads the same two tracks over and over: one field after the other.
        float4 fields(FX fx, P p) {
          float l = LINE * fx.px, line = floor(fx.pos.y / l), odd = l > 1.0 ? fmod(line, 2.0) : 0.0;
          if (fx.time >= p.at) odd = p.shake > 0.0 ? fmod(floor(fx.time * 30.0 + 0.01), 2.0) : 0.0;
          float2 at = float2(fx.uv.x, (line + 0.5) * l / fx.size.y); return odd > 0.5 ? fx.echo(1, at) : fx.echo(0, at);
        }
        float4 chroma(FX fx, P p) { return tapeColor(fx, 0.35 + 0.6 * p.wear); }
        float4 luma(FX fx, P p) { return tapeLight(fx, 0.25 + 0.55 * p.wear); }
        float4 tape(FX fx, P p) {
          float n = field(fx), t = fx.time, x = fx.pos.x / fx.px, y = fx.pos.y / fx.px, high = fx.size.y / fx.px, line = floor(y / LINE), whole = fx.margin ? 0.0 : 1.0, held = step(p.at, t);
          // The two tracks sit one line apart, and the tape never stands quite still.
          float hop = held * p.shake * ((fmod(floor(t * 30.0 + 0.01), 2.0) - 0.5) * 1.6 + (hash11(floor(n / 2.0)) - 0.5) * 1.2 + (hash11(floor(t * 7.0)) > 0.88 ? 5.0 : 0.0)) * LINE;

          float miss = 0.0, bend = 0.0, wide = (26.0 + 105.0 * p.noise) * held;
          for (int i = 0; i < p.bars; i++) {
            float f = float(i), c = (fract(p.place + f / float(p.bars) - t * p.drift / 6.0 + 0.5 * f * p.drift * 0.1) * (high + wide * 1.4) - wide * 0.7) + (vnoise(float2(t * 1.7, f * 9.0)) - 0.5) * 26.0 * p.shake, d = (y - c) / wide;
            miss = max(miss, smoothstep(1.0, 0.15, abs(d)) * (0.75 + 0.25 * hash12(float2(f, n)))); bend += exp(-max(d, 0.0) * 2.2) * step(0.0, d) - 0.6 * exp(max(-d, 0.0) * -4.0) * step(d, 0.0);
          }
          miss *= smoothstep(0.0, 0.15, p.noise);
          float lost = saturate(miss * (0.55 + 0.75 * p.noise) * (0.35 + 0.9 * hash12(float2(line, n)) + 0.4 * vnoise(float2(line / 6.0, n))) * (0.35 + 1.1 * vnoise(float2(x / 240.0 + n * 3.7, line / 8.0))));

          float shift = ((vnoise(float2(line * 0.012, t * 2.0)) - 0.5) * 9.0 + (hash12(float2(line, n)) - 0.5) * 3.2 + (hash11(n + 2.0) - 0.5) * 3.0) * p.shake * (0.4 + 0.6 * held);
          shift += bend * 16.0 * p.noise * (0.6 + 0.8 * hash11(n + 4.0)) + miss * p.noise * (along(line * 0.23, 3.0, n) - 0.5) * 60.0;
          float end = (high - y) / LINE; shift += whole * held * smoothstep(15.0, 0.0, end) * (12.0 + 60.0 * smoothstep(8.0, 0.0, end)) * (0.7 + 0.5 * hash11(n + 6.0)) * min(1.0, p.shake * 2.0);

          float2 at = fx.uv - float2(shift, hop) * fx.px / fx.size, late = float2(mix(2.0, 8.0, p.wear), 2.0) * fx.unit();
          float4 l = fx.pass(2, at), q = fx.pass(1, at - late); float Y = l.x, a = l.y; float2 iq = q.yz;
          float3 g = tapeNoise(x, line, n) * (0.15 + 0.75 * p.wear);
          Y += g.x * (1.0 + 2.5 * miss) * mix(0.34, 0.20, saturate(Y)) * a; iq += g.yz * (0.10 + 0.55 * length(iq)) * a;
          Y = max(Y * (1.0 - 0.5 * lost), dashes(x, line, n, lost) * 1.1 * a) - dashes(x + 40.0, line, n + 40.0, lost) * 0.4 * a;
          iq *= 1.0 - saturate(miss * 1.1 + lost);
          return float4(Y, iq, max(a, q.w));
        }
        float4 screen(FX fx, P p) {
          float4 o = tapeScreen(fx, 1.1);
          return p.sign ? letters(fx, 0, float2(0.06, 0.07), 4.0, o) : o;
        }
        """)

    static let tapeRewind = EffectDef(
        "tapeRewind", "Tape Rewind", .retro,
        about: "A video tape wound with the picture on: rows of noise bars run through, the stripes between them show different moments and the color comes and goes.",
        tags: ["fast forward", "search", "vhs", "video", "scrub", "80s", "flashback", "rewinding", "wind back", "tape", "vcr rewind"],
        params: [
            .percent("amount", "Damage", 65, 0...100, "How rough the bars and the noise are"),
            .choice("way", "Direction", "back", [("back", "Rewind"), ("ahead", "Fast Forward")], "The way the bars run, and what the sign says. Play the clip backwards or fast to go with it"),
            .integer("bars", "Number of Bars", 5, 1...12, "Faster winding gives more bars"),
            .number("speed", "Bar Speed", 1, 0...10, .times, "How fast the bars run through; 0 holds them", slider: 0...4),
            .number("apart", "Time Apart", 0.12, 0...2, .seconds, "How far apart the moments in neighboring stripes are", slider: 0...0.5),
            .percent("smear", "Smear", 55, 0...100, "Drags the picture and its color along the lines"),
            .percent("fade", "Color Loss", 50, 0...100, "How often the color drops out. At 100 the picture is black and white"),
            .percent("shake", "Shake", 50, 0...200, "Lines and stripes that jump sideways"),
            .toggle("sign", "Sign", true, "REW or FF with a racing counter"),
        ],
        presets: [
            EffectPreset("Fast Forward", ["way": "ahead", "bars": 6, "speed": 1.4]),
            EffectPreset("Slow Search", ["amount": 45, "bars": 2, "speed": 0.4, "shake": 25, "fade": 25, "smear": 35]),
            EffectPreset("Panic", ["amount": 100, "bars": 10, "speed": 3, "apart": 0.3, "smear": 90, "fade": 75, "shake": 150]),
            EffectPreset("Black and White Search", ["amount": 70, "bars": 7, "fade": 100, "smear": 40]),
        ],
        passes: [.run("fields"), .run("chroma", scale: 0.25), .run("luma"), .run("tape"), .run("screen")],
        assets: [.lines { p, clock in
            guard p.bool("sign") else { return [] }
            let back = p.text("way") == "back", run = (clock * 4).rounded(.down) / 4 * 14
            return [RetroKit.letters(back ? "◀◀ REW" : "FF ▶▶", 6, 7), RetroKit.letters(RetroKit.counter(back ? 5046 - run : 754 + run), 6, 93, anchor: Vec2(0, 1))]
        }],
        memory: .frames { p, _, _ in (0..<8).map { Double($0) * p["apart"] * (p.text("way") == "back" ? 1 : -1) } },
        animated: true,
        margin: { _ in 70 },
        shader: RetroKit.video + RetroKit.tape + RetroKit.letters + """
        // The head crosses many tracks on its way through the picture. Every stripe comes from another one, recorded a little later.
        // x: which stripe, y: how far through it (0..1).
        static float2 stripe(FX fx, P p, float y) {
          float run = fx.time * p.speed * (p.way == 0 ? 0.55 : -0.55), s = y * float(p.bars) + run + 0.10 * sin(y * 5.0 + fx.time * 2.0) + 7.35; return float2(floor(s) - floor(run), fract(s));
        }
        float4 fields(FX fx, P p) {
          float l = LINE * fx.px, line = floor(fx.pos.y / l), n = field(fx); float2 s = stripe(fx, p, (line + 0.5) * l / fx.size.y);
          float hop = ((hash11(floor(n / 2.0)) - 0.5) * 22.0 + (hash12(float2(s.x, floor(n / 3.0))) - 0.5) * 26.0) * p.shake * fx.px;
          float2 at = float2(fx.uv.x, ((line + 0.5) * l + hop) / fx.size.y); return fx.echo(int(s.x) & 7, fx.margin ? at : fx.wrap(at, 2));
        }
        float4 chroma(FX fx, P p) { return tapeColor(fx, 0.4 + 0.6 * p.smear); }
        float4 luma(FX fx, P p) { return tapeLight(fx, 0.25 + 0.75 * p.smear); }
        float4 tape(FX fx, P p) {
          float n = field(fx), t = fx.time, x = fx.pos.x / fx.px, y = fx.pos.y / fx.px, line = floor(y / LINE); float2 s = stripe(fx, p, fx.uv.y);
          // The signal is weakest where the head changes tracks.
          float d = abs(s.y - 0.5) * 2.0, edge_ = 0.80 - 0.38 * p.amount, miss = smoothstep(edge_, 1.0, d) * smoothstep(0.0, 0.2, p.amount), own = hash12(float2(s.x, floor(n / 4.0)));
          float lost = saturate(miss * (0.5 + 0.9 * p.amount) * (0.35 + 0.9 * hash12(float2(line, n)) + 0.4 * vnoise(float2(line / 6.0, n))) * (0.35 + 1.1 * vnoise(float2(x / 260.0 + n * 3.7, line / 8.0))));

          float shift = (s.y - 0.5) * (own - 0.5) * 46.0 + (own - 0.5) * 14.0 + (hash12(float2(line, n)) - 0.5) * 3.6 + (vnoise(float2(line * 0.05, n)) - 0.5) * 8.0;
          shift = shift * p.shake + exp(-s.y * 9.0) * 46.0 * p.amount * (own - 0.2) + miss * p.amount * (along(line * 0.23, 3.0, n) - 0.5) * 80.0;

          float2 at = fx.uv - float2(shift * fx.px / fx.size.x, 0.0), late = float2(mix(2.0, 14.0, p.smear), 2.0) * fx.unit();
          float4 l = fx.pass(2, at), q = fx.pass(1, at - late); float a = l.y, Y = l.x; float2 iq = q.yz;
          // Smear: the slow machine drags bright things to the right.
          float drag = 0.0; for (int i = 1; i < 6; i++) drag = max(drag, fx.pass(2, at - float2(float(i) * 22.0 * p.smear, 0.0) * fx.unit()).x * (1.0 - float(i) / 6.5));
          Y = mix(Y, max(Y, drag), 0.55 * p.smear);
          float3 g = tapeNoise(x, line, n) * (0.25 + 0.75 * p.amount);
          Y += g.x * (1.0 + 2.5 * miss) * mix(0.36, 0.22, saturate(Y)) * a; iq += g.yz * (0.10 + 0.55 * length(iq)) * a;
          Y = max(Y * (1.0 - 0.5 * lost), dashes(x, line, n, lost) * 1.1 * a) - dashes(x + 40.0, line, n + 40.0, lost) * 0.4 * a;
          // The color locks on late in every stripe, and to a wrong hue in some.
          iq = turn(iq, (own - 0.5) * 1.1 * p.fade) * (1.0 - p.fade * smoothstep(1.15 - p.fade, 0.25, s.y)) * (1.0 - saturate(miss * 1.1 + lost));
          return float4(Y, iq, max(a, q.w));
        }
        float4 screen(FX fx, P p) {
          float4 o = tapeScreen(fx, 1.1);
          return p.sign ? letters(fx, 0, float2(0.06, 0.07), 4.0, o) : o;
        }
        """)
}
