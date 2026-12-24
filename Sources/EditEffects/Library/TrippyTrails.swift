import EditCore

/// Trails, echoes and pictures that look at themselves.
extension TrippyEffects {
    static let videoFeedback = EffectDef(
        "videoFeedback", "Video Feedback", .trippy,
        about: "A camera pointed at its own screen: the picture holds itself again and again in turning, color-shifting tunnels and streaming trails.",
        tags: ["infinity mirror", "hall of mirrors", "loop", "recursive", "trippy", "tunnel", "screen", "camera", "trail", "droste", "analog"],
        params: [
            .number("length", "Length", 2.5, 0.05...4, .seconds, "How long the copies live", slider: 0.1...4),
            .choice("live", "Live Picture", "front", [("front", "In Front of a Screen"), ("screen", "Around a Screen"), ("lights", "Its Bright Parts"), ("darks", "Its Dark Parts"), ("window", "In a Window")], "How the picture is fed into the loop"),
            .percent("screen", "Screen Size", 86, 20...98, "How large the screen in the picture is").when("live", "front", "screen"),
            .percent("zoom", "Zoom", 60, -90...900, "How much the copies grow in a second; below 0 they sink into the distance").when("live", "lights", "darks", "window"),
            .angle("turn", "Turn", 16, "How far the copies turn in a second"),
            .px("shift", "Shift", 0, -4000...4000, "How far the copies slide sideways in a second", slider: -400...400),
            .angle("hue", "Color Drift", 90, "How far the colors of the copies move around the color wheel in a second"),
            .spot("center", "Center", 50, 50, "Where the copies come from or go to"),
            .percent("beat", "Beat", 0, 0...100, "The loop jumps with beat markers and loud sound"),
        ],
        presets: [
            EffectPreset("Spinning Hall", ["live": "screen", "screen": 92, "turn": 45, "hue": 40, "length": 4]), EffectPreset("Light Streams", ["live": "lights", "zoom": 90, "turn": 25, "hue": 120, "length": 2]),
            EffectPreset("Falling Away", ["live": "lights", "zoom": -45, "turn": -40, "hue": 60, "length": 3]), EffectPreset("Out of the Middle", ["live": "window", "zoom": 80, "turn": 30, "hue": 90, "length": 4]),
        ],
        passes: [.run("effect")], memory: .feedback(warmup: { Int($0["length"] * 40) }), animated: true, margin: { ["front", "screen"].contains($0.text("live")) ? 60 : 500 },
        shader: kit + loop + """
        float4 effect(FX fx, P p) {
          // In a hall of screens the copies follow each other closely; they are drawn as if they were a quarter of a second apart.
          bool screen = p.live < 2, dark = p.live == 3; float dt = screen ? 0.25 : 1.0 / fx.fps, push = p.beat * hit(fx);
          float zoom = screen ? p.screen * (1.0 - 0.12 * push) : pow(max(1.0 + p.zoom + (p.zoom < 0.0 ? -0.6 : 2.5) * push, 0.02), dt);
          float2 q = fx.centered(p.center) - float2(p.shift * dt / fx.size.y, 0.0), uv = fx.uncentered(turn(q, -p.turn * dt) / zoom, p.center);
          float4 now = flip(fx.src(), dark), old = crisp(fx, uv);
          old = flip(premul(hueShift(plain(old), p.hue * dt), old.a), dark);
          float keep = pow(0.05, 1.0 / max(p.length * fx.fps, 1.0));
          if (screen) {
            old = float4(saturateColor(old.rgb, 1.03) * keep, old.a);
            // Copies of titles and cutouts sink away behind them; a whole picture has the screen inside.
            float2 c = float2(0.03, 0.97); if (fx.margin && min(min(fx.src(c.xx).a, fx.src(c.yx).a), min(fx.src(c.xy).a, fx.src(c.yy).a)) < 0.9) return over(now, old);
            // Bright parts of the picture stay in front. The glass of the screen has a rounded frame, and there is a little shadow around it.
            if (p.live == 0) old = mix(old, now, 0.9 * smoothstep(0.32, 0.75, luma(now.rgb)));
            float d = sdBox((uv - 0.5) * fx.size, fx.size * 0.5, 26.0 * fx.px) * zoom / fx.px;
            now.rgb = now.rgb * (1.0 - 0.75 * exp(-max(d - 6.0, 0.0) * 0.05)) * smoothstep(5.0, 7.0, d) + float3(0.35) * now.a * exp(-pow((d - 5.0) * 0.8, 2.0)) * (0.5 - 0.5 * (fx.uv.y - 0.5));
            return mix(now, old, edge(d * fx.px));
          }
          if (p.live == 4) {
            // The live picture shows where the copies start from: in the middle when they grow, around the edge when they shrink.
            float r = length(fx.centered(p.center) * float2(0.8, 1.0)), m = p.zoom >= 0.0 ? smoothstep(0.36, 0.20, r) : smoothstep(0.30, 0.46, max(abs(fx.uv.x - 0.5), abs(fx.uv.y - 0.5)));
            return mix(now, mix(old, now, m), pow(keep, 0.4));
          }
          // Nothing streams in from outside the frame.
          float2 rim = min(uv, 1.0 - uv) * fx.size / fx.px; old *= fx.margin ? 1.0 : smoothstep(0.0, 40.0, min(rim.x, rim.y));
          return flip(now + max(old - now, 0.0) * keep, dark);
        }
        """)

    static let rainbowTrails = EffectDef(
        "rainbowTrails", "Rainbow Trails", .trippy,
        about: "Bright or moving things pull trails of light behind them that run through all colors of the rainbow.",
        tags: ["tracer", "light trails", "light painting", "trippy", "comet", "motion", "ghost", "extrude", "retro", "seventies", "70s"],
        params: [
            .number("length", "Length", 1.2, 0.05...4, .seconds, "How long the trails are", slider: 0.1...3),
            .choice("source", "Trails Of", "bright", [("bright", "Bright Parts"), ("moving", "Moving Parts")], "What leaves a trail behind"),
            .percent("threshold", "Threshold", 57, 0...100, "How bright, or how much in motion, something has to be"),
            .px("drift", "Drift", 180, 0...4000, "How far trails are blown in a second, so still things have them too", slider: 0...800),
            .angle("direction", "Direction", -90, "Where they drift to"),
            .percent("spread", "Spread", 15, -90...300, "How much they grow away from the center in a second"),
            .number("turns", "Rainbows", 1, 0.1...10, .none, "How often a trail goes through all colors", slider: 0.2...4),
            .number("cycle", "Color Speed", 0.3, -10...10, .none, "Rainbows per second that run along the trails", slider: -2...2),
            .percent("dim", "Dim Picture", 35, 0...100, "Darkens everything that isn't bright so that the trails glow"),
        ],
        presets: [
            EffectPreset("Tracers", ["source": "moving", "threshold": 15, "drift": 0, "spread": 0, "length": 1.5, "dim": 40]), EffectPreset("Falling Colors", ["direction": 90, "drift": 420, "spread": 0, "turns": 2, "length": 1.6]),
            EffectPreset("Peacock", ["drift": 0, "spread": 90, "turns": 2.5, "length": 2]), EffectPreset("Side Wind", ["direction": 0, "drift": 700, "spread": 0, "length": 0.8, "cycle": 1]),
        ],
        passes: [.run("bright", scale: 0.5), .blur(scale: 0.5) { _ in 14 }, .run("calm", scale: 0.5), .run("effect")],
        memory: .feedback(warmup: { Int($0["length"] * 60) }), animated: true, margin: { min(900, $0["length"] * ($0["drift"] + 4 * $0["spread"]) + 20) },
        shader: kit + """
        // How bright the picture is, and was a frame ago.
        static float bright(float4 c) { float3 v = plain(c); return mix(luma(v), max3(v.r, v.g, v.b), 0.4); }
        float4 bright(FX fx, P p) { return float4(bright(fx.src()), bright(fx.before(fx.uv)), 0.0, 1.0); }
        // The same without texture but with its outlines: of the four patches around a pixel the calmest one counts.
        float4 calm(FX fx, P p) {
          float2 mean = float2(0.0), least = float2(1e3);
          for (int i = 0; i < 4; i++) {
            float2 o = (float2(float(i % 2), float(i / 2)) * 2.0 - 1.0) * 14.0 * fx.unit(), sum = float2(0.0), squares = float2(0.0);
            for (int j = 0; j < 4; j++) { float2 c = fx.prev(fx.uv + o * (float2(float(j % 2), float(j / 2)) * 0.85 + 0.15)).xy; sum += c * 0.25; squares += c * c * 0.25; }
            squares -= sum * sum; mean = select(mean, sum, squares < least); least = min(least, squares);
          }
          return float4(mean, 0.0, 1.0);
        }
        // A trail is light added to the picture. How bright it shines for its strength (1 when new, 0 at its end), and back.
        static float shine(float x) { return x * (1.6 - 0.6 * x); }
        static float strength(float s) { return (1.6 - sqrt(max(2.56 - 2.4 * s, 0.0))) / 1.2; }
        // A direction on the color wheel, shorter for paler colors, and its color with the strongest channel full. Trails show it over a little
        // white that makes the deep blues glow.
        constant float WHITE = 0.09;
        static float2 wheel(float3 c) { float2 d = float2(dot(c, float3(1.0, -0.5, -0.5)), dot(c, float3(0.0, 0.8660254, -0.8660254))); return d / max(length(d), 1e-4) * (1.0 - min3(c.r, c.g, c.b)); }
        static float3 wheelColor(float2 d) {
          float3 c = d.x * float3(1.0, -0.5, -0.5) + d.y * float3(0.0, 0.8660254, -0.8660254); float low = min3(c.r, c.g, c.b);
          return mix(float3(1.0), (c - low) / max(max3(c.r, c.g, c.b) - low, 1e-4), min(length(d), 1.0));
        }
        // Where trails start, which is also where the picture hides them. Titles and cutouts leave them as a whole. `then`: a frame ago.
        static float hides(FX fx, P p, float2 uv, bool then) {
          float4 c = then ? fx.before(uv) : fx.src(uv); if (fx.margin) return c.a; if (p.source == 1) return 0.0;
          float2 calm = fx.pass(2, uv).xy; float least = 0.12 + 0.88 * p.threshold; return smoothstep(least - 0.08, least + 0.08, mix(then ? calm.y : calm.x, bright(c), 0.2));
        }
        // The picture under the trails. What is bright stays bright.
        static float3 shown(FX fx, P p, float4 c, float hides) { return c.rgb * (fx.margin ? 1.0 : 1.0 - p.dim * (1.0 - max(hides, smoothstep(0.5, 1.0, bright(c))))); }
        float4 effect(FX fx, P p) {
          float2 v = (p.drift * float2(cos(p.direction), sin(p.direction)) + p.spread * (fx.pos - fx.size * 0.5)) / fx.fps / fx.size, from = fx.uv - v;
          float life = max(p.length * fx.fps, 1.0), age = p.turns / life + p.cycle / fx.fps, hiding = hides(fx, p, fx.uv, false); float4 now = fx.src();
          // What the last result had more than the picture is the trail. The strongest channel of its color is always full, so that strength and color can
          // be told apart. Taken a little softer every time, so that trails dissolve like light.
          float hid = 0.0, x = 0.0; float2 color = float2(0.0), soft = 2.5 * sqrt(60.0 / fx.fps) * fx.unit();
          for (int i = 0; i < 4; i++) {
            float2 at = from + turn(float2(1.0, 0.0), (float(i) + fx.frame * 0.62) * PI * 0.5) * soft; float h = hides(fx, p, at, true); hid += 0.25 * h;
            if (h > 0.95 || (!fx.margin && fx.inside(at) < 0.5)) continue;
            float3 u = max(fx.last(at).rgb - shown(fx, p, fx.before(at), h), 0.0) / (1.0 - h); float s = max3(u.r, u.g, u.b), k = 0.25 * strength(min(s, 1.0)); x += k; color += k * wheel(max(u / max(s, 1e-4) - WHITE, 0.0) / (1.0 - WHITE));
          }
          color = turn(color / max(x, 1e-4), TAU * age); x -= 1.0 / life;
          // What started since then, all along the way, so that fast trails have no gaps.
          float fresh = hid - 1.0 / life, since = 1.0;
          for (int i = 0; i < 6 && (p.source == 0 || fx.margin); i++) {
            float back = (float(i) + 0.5) / 6.0, f = hides(fx, p, fx.uv - v * back, false) - back / life; if (f > fresh) { fresh = f; since = back; }
          }
          // Light that something moving leaves behind: from a few pixels together, or every grain would do, and a small picture has none.
          if (p.source == 1) {
            float3 gone = 0.0; for (int i = 0; i < 4; i++) { float2 at = fx.uv + (float2(float(i % 2), float(i / 2)) - 0.5) * 4.0 * fx.unit(); gone += (fx.before(at).rgb - fx.src(at).rgb) * 0.25; }
            fresh = smoothstep(p.threshold * 0.5, p.threshold * 0.5 + 0.12, max3(gone.r, gone.g, gone.b)); since = 0.0;
          }
          // The stronger trail wins; where two are about as strong, they melt into each other.
          color = mix(color, turn(float2(1.0, 0.0), TAU * (p.cycle * fx.time + age * since)), smoothstep(-0.15, 0.15, fresh - x) * smoothstep(0.0, 0.15, fresh)); x = max(x, fresh);
          float3 r = WHITE + (1.0 - WHITE) * wheelColor(color);
          float l = x > 0.0 ? shine(x) * (1.0 - hiding) : 0.0;
          return float4(shown(fx, p, now, hiding) + r * l, max(now.a, min(l * 1.6, 1.0)));
        }
        """)

    static let neonTrails = EffectDef(
        "neonTrails", "Neon Edge Trails", .trippy,
        about: "Glowing outlines peel off the picture and echo outwards one after the other, each in the next neon color.",
        tags: ["outline", "edges", "glow", "echo", "aura", "radar", "ripple", "eighties"],
        params: [
            .integer("echoes", "Echoes", 6, 1...8, "How many outlines are on their way at once"),
            .number("speed", "Speed", 1.4, 0.1...20, .none, "New outlines per second", slider: 0.2...6),
            .percent("reach", "Reach", 55, -90...400, "How much larger an outline gets before it is gone; negative goes inwards"),
            .spot("center", "Center", 50, 50, "Where they spread from"),
            .px("width", "Line Width", 7, 0.5...40, "How thick the outlines are", slider: 1...16),
            .percent("detail", "Detail", 45, 0...100, "Only strong edges, or fine ones too"),
            .color("color", "Color", "#FF2BB8", "Color of the first outline"),
            .angle("hue", "Color Steps", 48, "How far the color moves from one outline to the next"),
            .percent("dark", "Darken Picture", 65, 0...100, "Darkens the picture so that the outlines glow"),
        ],
        presets: [
            EffectPreset("Single Halo", ["echoes": 2, "speed": 0.8, "reach": 30, "color": "#7DF9FF", "hue": 0, "dark": 40]), EffectPreset("Rainbow Radar", ["echoes": 8, "speed": 4, "reach": 120, "hue": 45, "dark": 85]),
            EffectPreset("Falling In", ["echoes": 7, "speed": 2, "reach": -70, "color": "#FFB000", "hue": -20]), EffectPreset("Only Light", ["dark": 100, "detail": 65, "width": 4, "color": "#22E0FF", "hue": 25]),
        ],
        passes: [.run("first", scale: 0.5), .blur(scale: 0.5) { 16 - $0["detail"] * $0["detail"] * 0.0014 }, .run("second", scale: 0.5), .blur(scale: 0.5) { 16 - $0["detail"] * $0["detail"] * 0.0014 },
                 .run("strong", scale: 0.01), .run("lines"), .blur(scale: 0.25) { $0["width"] * 5 }, .run("effect")],
        // Every outline is a snapshot from the moment it left.
        memory: .frames { p, _, t in let v = max(0.05, p["speed"]), k = (t * v).rounded(.down); return (0..<Int(p["echoes"])).map { (k - Double($0)) / v - t } }, animated: true, margin: { max(0, $0["reach"]) * 4 + 80 },
        shader: kit + """
        // Eight moments as light and dark in eight channels, blurred so that only shapes are left and no texture.
        static float gray(FX fx, int i) { float4 c = fx.echo(i, fx.uv); return sqrt(dot(c.rgb, float3(0.35, 0.45, 0.2)) * 0.7 + c.a * 0.3); }
        float4 first(FX fx, P p) { return float4(gray(fx, 0), gray(fx, 1), gray(fx, 2), gray(fx, 3)); }
        float4 second(FX fx, P p) { return float4(gray(fx, 4), gray(fx, 5), gray(fx, 6), gray(fx, 7)); }
        static float at(FX fx, int i, float2 uv) { return i < 4 ? fx.pass(1, uv)[i] : fx.pass(3, uv)[i - 4]; }
        static float2 slope(FX fx, int i, float2 uv, float2 e) { return float2(at(fx, i, uv + float2(e.x, 0)) - at(fx, i, uv - float2(e.x, 0)), at(fx, i, uv + float2(0, e.y)) - at(fx, i, uv - float2(0, e.y))); }
        // How far apart to look for a slope, in pixels. Small pictures can't look as closely as they should, and find less.
        static float close_(FX fx, P p) { return (9.6 - p.detail * p.detail * 8.4) * fx.px; }
        static float wide(FX fx, P p) { return max(close_(fx, p), 2.2); }
        // How steep the steeper slopes of a picture are: for the first four moments in the left half, for the others in the right one.
        float4 strong(FX fx, P p) {
          float2 e = wide(fx, p) / fx.size; texture2d<float> four = fx.passT[fx.uv.x < 0.5 ? 1 : 3]; float4 sum = 0.0;
          for (int k = 0; k < 240; k++) {
            float2 uv = (float2(k % 20, k / 20) + 0.5) / float2(20.0, 12.0); float4 x = fx.tap(four, uv + float2(e.x, 0)) - fx.tap(four, uv - float2(e.x, 0)), y = fx.tap(four, uv + float2(0, e.y)) - fx.tap(four, uv - float2(0, e.y));
            float4 v = x * x + y * y; sum += v * v;
          }
          return pow(sum / 240.0, 0.25);
        }
        float4 lines(FX fx, P p) {
          float t = fract(fx.time * p.speed), born = floor(fx.time * p.speed), w = wide(fx, p), least = mix(0.14, 0.025, p.detail) * pow(close_(fx, p) / w, 0.22); float2 q = fx.centered(p.center), e = w / fx.size; float4 sum = float4(0.0);
          for (int i = 0; i < p.echoes; i++) {
            float age = (float(i) + t) / float(p.echoes), grow = max(1.0 + p.reach * age, 0.03); float2 uv = fx.uncentered(q / grow, p.center);
            // A foggy landscape gets outlines, too, and stripes don't fill everything.
            float low = least * clamp(fx.pass(4, float2(i < 4 ? 0.25 : 0.75, 0.5))[i % 4] / 0.068, 0.3, 1.7);
            // An outline runs where the slope is steepest: how far away that is comes from the slopes on both sides.
            float2 g = slope(fx, i, uv, e); float s = length(g); if (s < low * 0.5 || (!fx.margin && fx.inside(uv) < 0.5)) continue;
            float2 n = g / s * e; float a = length(slope(fx, i, uv - n, e)), b = length(slope(fx, i, uv + n, e)), curve = min(a + b - 2.0 * s, -1e-4), off = 0.5 * (a - b) / curve;
            float d = abs(off) * w * grow - p.width * 0.5, line = edge(d) * smoothstep(low, low * 1.5, s - 0.25 * (a - b) * off) * smoothstep(0.0, 0.10, age) * (1.0 - age * age);
            float3 c = mix(hueShift(p.color.rgb, p.hue * (float(i) - born)), float3(1.0), 0.65 * smoothstep(-0.12, -0.4, d / p.width));
            sum += (1.0 - sum) * float4(c, 1.0) * line;
          }
          return sum;
        }
        float4 effect(FX fx, P p) {
          float4 c = fx.src(), l = fx.pass(5, fx.uv), g = fx.prev() * 3.2; g /= 1.0 + 0.7 * max3(g.r, g.g, g.b);
          return float4(blendScreen(min(c.rgb * (1.0 - p.dark), 1.0), blendScreen(l.rgb, min(g.rgb, 1.0))), max(c.a, min(l.a + g.a, 1.0)));
        }
        """)

    static let colorDelay = EffectDef(
        "colorDelay", "Color Delay", .trippy,
        about: "Red, green and blue show different moments, so everything that moves splits into colors and everything still stays true.",
        tags: ["rgb", "split", "echo", "motion", "ghost", "chromatic", "time", "offset"],
        params: [
            .number("delay", "Delay", 0.12, 0...2, .seconds, "From one color to the next", slider: 0...0.5),
            .choice("colors", "Colors", "rgb", [("rgb", "Red, Green, Blue"), ("bgr", "Blue, Green, Red"), ("rainbow", "Rainbow"), ("warmcool", "Orange and Blue")], "The order they arrive in"),
            .px("sway", "Sway", 26, 0...400, "The picture floats around, so that still ones split up too", slider: 0...120),
            .number("speed", "Sway Speed", 1, 0...20, .times, "How fast the picture floats around", slider: 0...4).when("sway", over: 0),
            .percent("boost", "Vividness", 25, 0...100, "Stronger colors where moments differ"),
        ],
        presets: [
            EffectPreset("Dance Floor", ["colors": "rainbow", "delay": 0.07, "sway": 0, "boost": 50]), EffectPreset("Slow Thoughts", ["delay": 0.4, "sway": 60, "speed": 0.5, "colors": "warmcool"]),
            EffectPreset("Jittery", ["delay": 0.034, "sway": 40, "speed": 5]),
        ],
        memory: .frames { p, _, _ in let n = p.text("colors") == "rainbow" ? 7 : (p.text("colors") == "warmcool" ? 1 : 2); return (1...n).map { -Double($0) * p["delay"] } }, animated: true, margin: { $0["sway"] * 1.5 },
        shader: kit + """
        static float2 sway(FX fx, P p, float t) { t *= p.speed; return p.sway / fx.size * float2(sin(t * 1.9) + 0.4 * sin(t * 4.3 + 1.0), 0.6 * cos(t * 2.6) + 0.3 * sin(t * 5.1)); }
        static float4 moment(FX fx, P p, int i) {
          float2 uv = fx.uv - sway(fx, p, fx.time - p.delay * float(i)); if (!fx.margin) uv = fx.wrap(uv, 2);
          return i == 0 ? fx.src(uv) : fx.echo(i - 1, uv);
        }
        float4 effect(FX fx, P p) {
          int n = p.colors == 2 ? 8 : (p.colors == 3 ? 2 : 3); float4 sum = float4(0.0); float3 all = float3(0.0), mean = float3(0.0);
          for (int i = 0; i < n; i++) {
            // The tints of all moments add up to white.
            float3 w = p.colors == 0 ? float3(i == 0, i == 1, i == 2) : (p.colors == 1 ? float3(i == 2, i == 1, i == 0) : (p.colors == 3 ? (i == 0 ? float3(1.0, 0.45, 0.0) : float3(0.0, 0.55, 1.0)) : max(cos(TAU * (float(i) / 8.0 - float3(0.0, 1.0, 2.0) / 3.0)) + 0.35, 0.0)));
            float4 c = moment(fx, p, i); sum.rgb += c.rgb * w; all += w; sum.a = max(sum.a, c.a); mean += c.rgb / float(n);
          }
          sum.rgb /= all; float3 split = sum.rgb - mean; float gray = dot(split, float3(1.0 / 3.0));
          return float4(max(sum.rgb + (split - gray) * p.boost * 2.0, 0.0), sum.a);
        }
        """)
}
