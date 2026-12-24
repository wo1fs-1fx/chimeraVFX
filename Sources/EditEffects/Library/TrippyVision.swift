import EditCore

/// What eyes do when the senses slip.
extension TrippyEffects {
    static let vertigo = EffectDef(
        "vertigo", "Vertigo", .trippy,
        about: "The center holds still while everything around it stretches, turns and blurs, as if the ground gave way.",
        tags: ["dolly zoom", "dizzy", "spin", "zoom", "warp", "faint", "panic", "fisheye"],
        params: [
            .percent("amount", "Stretch", 70, -100...300, "How far the edges are pulled; negative sucks them in"),
            .angle("twist", "Turn", 35, "How far the edges turn around the center"),
            .percent("hold", "Still Center", 25, 0...100, "How much of the middle stays as it is"),
            .percent("blur", "Blur", 50, 0...100, "Smears the edges along their movement"),
            .percent("fringe", "Color Fringe", 40, 0...100, "Splits the smear into colors"),
            .number("speed", "Sway", 0.2, 0...10, .times, "How often it swings back and forth in a second; 0 holds still", slider: 0...2),
            .spot("center", "Center", 50, 50, "The point that holds still"),
            .percent("beat", "Beat", 0, 0...100, "Jolts with beat markers and loud sound"),
        ],
        presets: [
            EffectPreset("Slightly Off", ["amount": 30, "twist": 12, "blur": 30, "fringe": 20]), EffectPreset("Falling", ["amount": 200, "twist": 0, "blur": 90, "hold": 15]),
            EffectPreset("Blackout Spin", ["amount": 60, "twist": 160, "blur": 80, "speed": 0.35]), EffectPreset("Bass Hit", ["amount": 40, "twist": 15, "beat": 100, "speed": 0.1]),
        ],
        animated: true, margin: { 200 + min(1200, max(0, $0["amount"]) * 8) },
        follows: EffectNeed.whenBeat(),
        shader: kit + """
        float4 effect(FX fx, P p) {
          float2 q = fx.centered(p.center); float r = length(q) * 2.04 / length(float2(fx.aspect, 1.0)), t = fx.time * p.speed * TAU, jolt = p.beat * hit(fx);
          float out_ = smoothstep(p.hold * 0.55, p.hold * 0.55 + 0.75, r);
          float stretch = p.amount * (0.7 + 0.3 * sin(t) + jolt) * out_, turn_ = p.twist * (0.65 + 0.35 * sin(t * 0.77 + 1.0) + 0.6 * jolt) * out_;
          // From where the picture was to where it is now: the smear, with the colors arriving one after the other.
          float4 c = float4(0.0); float3 sum = float3(0.0); const int n = 20;
          float jitter = hash12(fx.pos + fract(fx.time) * 61.0);
          for (int i = 0; i < n; i++) {
            float x = (float(i) + jitter) / float(n), k = 1.0 - p.blur * 0.55 * (1.0 - x);
            float2 s = turn(q, -turn_ * k) * exp2(-stretch * k);
            float3 w = max(1.0 - p.fringe * abs(x * 3.0 - float3(2.5, 1.5, 0.5)), 0.05);
            float4 v = look(fx, fx.uncentered(s, p.center));
            c += float4(v.rgb * w, v.a / float(n)); sum += w;
          }
          return float4(c.rgb / sum, c.a);
        }
        """)

    static let doubleVision = EffectDef(
        "doubleVision", "Double Vision", .trippy,
        about: "Two or more views of the picture drift over each other, losing focus and splitting into colors, like after one drink too many.",
        tags: ["drunk", "dizzy", "hangover", "tipsy", "ghost", "overlap", "blur", "woozy", "concussion", "stoned", "out of body"],
        params: [
            .px("distance", "Distance", 70, 0...1000, "How far the views drift apart", slider: 0...300),
            .integer("views", "Views", 2, 2...6, "How many pictures float over each other"),
            .px("blur", "Blur", 14, 0...200, "How far each view goes out of focus, one after the other", slider: 0...60),
            .percent("color", "Color Split", 45, 0...100, "Tints the views in opposite colors; where they meet the colors are true"),
            .number("sway", "Tilt", 3, 0...180, .degrees, "How far the views tip over while they drift", slider: 0...30),
            .number("speed", "Speed", 1, 0...20, .times, "How fast the views drift; 0 holds still", slider: 0...4),
            .choice("blend", "Blend", "mix", [("mix", "Mix"), ("lighten", "Lighten")], "Lighten keeps bright parts of every view"),
            .percent("beat", "Beat", 0, 0...100, "Views jump apart with beat markers and loud sound"),
        ],
        presets: [
            EffectPreset("Tipsy", ["distance": 30, "blur": 8, "color": 15, "sway": 1]), EffectPreset("Wasted", ["distance": 160, "views": 3, "blur": 30, "sway": 8, "speed": 0.8]),
            EffectPreset("Anaglyph Drift", ["distance": 24, "blur": 0, "color": 100, "sway": 0]), EffectPreset("Light Ghosts", ["views": 5, "distance": 120, "blend": "lighten", "color": 70, "beat": 40]),
        ],
        passes: [.blur(scale: 0.5) { $0["blur"] }, .run("effect")], animated: true, margin: { 40 + $0["distance"] * (0.6 + 0.01 * $0["beat"]) + $0["blur"] * 1.5 },
        follows: EffectNeed.whenBeat(),
        shader: kit + """
        float4 effect(FX fx, P p) {
          float t = fx.time * p.speed, far_ = p.distance * 0.5 * (1.0 + 1.5 * p.beat * hit(fx)) / fx.size.y; float4 sum = float4(0.0), most = float4(0.0);
          for (int i = 0; i < p.views; i++) {
            float a = TAU * float(i) / float(p.views);
            float2 q = fx.centered() - far_ * float2(cos(a + 0.6 * sin(t * 0.7)), 0.5 * sin(a + t * 0.9));
            q = turn(q, p.sway * sin(t * 0.8 + a)) * (1.0 - 0.02 * sin(t * 0.6 + a * 2.0));
            float2 uv = fx.uncentered(q, float2(0.5)); float focus = clamp(p.blur / fx.px * 0.5, 0.0, 1.0) * (0.55 + 0.45 * sin(t * 1.1 + a));
            float4 v = mix(look(fx, uv), fx.prev(uv, fx.margin ? 0 : 2), focus);
            // The tints of all views add up to white.
            float3 tint = 1.0 + p.color * cos(a + TAU * float3(0.0, 1.0, 2.0) / 3.0);
            v.rgb = p.blend == 0 ? v.rgb * tint : v.rgb * min(tint, 1.0);
            sum += v / float(p.views); most = max(most, v);
          }
          return p.blend == 0 ? mix(sum, most, 0.3) : most;
        }
        """)

    static let breathing = EffectDef(
        "breathing", "Breathing", .trippy,
        about: "Surfaces swell and sink gently as if the picture were alive, following its own shapes.",
        tags: ["hallucination", "trippy", "alive", "swell", "pulse", "organic", "mushrooms", "shrooms", "psilocybin", "subtle", "walls", "stoned"],
        params: [
            .px("amount", "Amount", 40, 0...300, "How far surfaces move", slider: 0...100),
            .px("size", "Shape Size", 60, 8...400, "Fine skin or large bodies", slider: 15...200),
            .number("speed", "Breaths", 0.25, 0...5, .none, "Per second; 0 holds the breath", slider: 0...1),
            .percent("follow", "Follow Picture", 65, 0...100, "Swell along the picture's shapes, or in waves of their own"),
            .percent("light", "Light", 50, 0...100, "Raised parts catch light, so they look round"),
            .percent("color", "Color", 40, 0...100, "Colors deepen and shift a little with each breath"),
            .percent("beat", "Beat", 0, 0...100, "Breathes with beat markers and loud sound"),
        ],
        presets: [
            EffectPreset("Barely There", ["amount": 10, "light": 15, "color": 10, "speed": 0.15]), EffectPreset("Deep Breaths", ["amount": 60, "size": 140, "speed": 0.18, "light": 50]),
            EffectPreset("Crawling Skin", ["amount": 14, "size": 18, "speed": 0.6, "follow": 40]), EffectPreset("Heartbeat", ["amount": 20, "beat": 100, "speed": 0.1, "color": 50]),
        ],
        passes: [.run("shape", scale: 0.25), .blur(scale: 0.25) { $0["size"] * 0.8 }, .run("effect")], animated: true, margin: { $0["amount"] * 2 },
        showcase: ["amount": 85, "light": 85, "color": 80],
        follows: EffectNeed.whenBeat(),
        shader: kit + """
        float4 shape(FX fx, P p) { return float4(luma(fx.src().rgb), 0.0, 0.0, 1.0); }
        // A surface that rises and falls: x is its height from the picture's own light and dark, y from slow waves.
        static float2 height(FX fx, P p, float2 uv) { return float2(fx.prev(uv, fx.margin ? 0 : 2).x, fbm(float3(uv * fx.size / (p.size * 3.5), fx.time * p.speed * 0.9), 2) * 2.0 - 1.0); }
        float4 effect(FX fx, P p) {
          float2 e = p.size * 0.3 / fx.size, r = height(fx, p, fx.uv + float2(e.x, 0)) - height(fx, p, fx.uv - float2(e.x, 0)), d = height(fx, p, fx.uv + float2(0, e.y)) - height(fx, p, fx.uv - float2(0, e.y));
          float2 shape_ = float2(r.x, d.x), wave = float2(r.y, d.y) * 1.7;
          shape_ /= length(shape_) + 0.10;
          // Every place breathes at its own moment, and on the beat all at once.
          float2 at = fx.pos / (p.size * 9.0); float breath = sin(TAU * (fx.time * p.speed + 1.3 * vnoise(at + 7.0))) + 1.5 * p.beat * hit(fx);
          float2 slope = mix(wave * (1.0 + 0.6 * breath), shape_ * breath, p.follow);
          float2 h = height(fx, p, fx.uv); float up = mix(h.y, (h.x * 2.0 - 1.0) * breath, p.follow);
          float4 c = look(fx, fx.uv - slope * p.amount / fx.size); float3 v = plain(c);
          v = saturateColor(hueShift(v, p.color * 0.8 * up), 1.0 + p.color * (0.3 + 0.6 * up)) * (1.0 + p.light * (0.55 * dot(slope, float2(-0.6, -0.8)) + 0.3 * up));
          return premul(v, c.a);
        }
        """)

    static let closedEyes = EffectDef(
        "closedEyes", "Closed-Eye Patterns", .trippy,
        about: "The glowing honeycombs, spirals and tunnels people see behind closed eyelids pulse softly and weave themselves around the picture.",
        tags: ["hallucination", "phosphene", "trippy", "honeycomb", "spiral", "tunnel", "meditation", "dream", "dmt"],
        params: [
            .percent("amount", "Amount", 75, 0...100, "How far the eyes are closed: the picture darkens, the patterns glow"),
            .choice("pattern", "Pattern", "changing", [("changing", "Changing"), ("honeycomb", "Honeycomb"), ("spiral", "Spiral"), ("tunnel", "Tunnel"), ("web", "Web")], "What glows behind the eyelids"),
            .integer("density", "Density", 8, 2...30, "How many cells go around the middle"),
            .number("speed", "Speed", 1, -20...20, .times, "Negative flows inwards", slider: -3...3),
            .percent("weave", "Weave", 60, 0...100, "How much the picture bends the patterns and shines through them"),
            .angle("hue", "Hue", 0, "Shifts all colors of the patterns"),
            .percent("rainbow", "Color Range", 60, 0...100, "One color, or many at once"),
            .spot("center", "Center", 50, 50, "Where the patterns come from"),
            .percent("beat", "Beat", 20, 0...100, "Patterns flash with beat markers and loud sound"),
        ],
        presets: [
            EffectPreset("Amber Honeycomb", ["pattern": "honeycomb", "hue": 175, "rainbow": 15, "density": 10]), EffectPreset("Deep Spiral", ["pattern": "spiral", "density": 6, "hue": -40, "speed": 1.6]),
            EffectPreset("Light Tunnel", ["pattern": "tunnel", "density": 12, "rainbow": 100, "speed": 2, "beat": 70]), EffectPreset("Fine Lace", ["pattern": "honeycomb", "density": 22, "amount": 55, "weave": 100]),
        ],
        passes: [.blur(scale: 0.25) { _ in 26 }, .run("pattern"), .blur(scale: 0.25) { _ in 34 }, .run("weave")], animated: true,
        follows: EffectNeed.whenBeat(over: 20),
        shader: kit + hexagons + """
        // The light of the patterns, and in alpha how much of the picture they let through.
        float4 pattern(FX fx, P p) {
          float2 q = fx.centered(p.center); float t = fx.time * p.speed, near = luma(fx.prev().rgb);
          q += 0.03 * noise2(float3(q * 3.0, t * 0.15)) + p.weave * 0.05 * (near - 0.4) * normalize(q + 1e-4);
          // The eye's map onto the brain is a logarithm of distance and an angle: there, all these patterns are plain stripes and hexagons.
          float n = float(p.density), r = length(q) + 0.015, l = log(r), a = atan2(q.y, q.x), flow = t * 0.27 - p.weave * near * 0.42;
          float2 w = float2(a, l) / TAU * n * 1.5 - float2(0.0, flow), h = hexagon(w), g = abs(h), id = round((w - h) * 2.0 / float2(1.0, 1.7320508)); id.x -= 3.0 * n * floor(id.x / (3.0 * n));
          float comb = max(g.x, dot(g, float2(0.5, 0.8660254))) * 2.0;
          float spiral = 0.5 + 0.5 * cos((l + a) * n - flow * 8.0), rings = 0.5 + 0.5 * cos(l * n * 1.2 - flow * 9.0), web = 0.5 + 0.5 * max(cos(l * n * 1.2 - flow * 6.0), cos(a * n + 0.6 * sin(t * 0.4)));
          float4 share = p.pattern == 0 ? pow(0.5 + 0.5 * sin(t * 0.23 + TAU * float4(0.12, 0.37, 0.62, 0.87) + l * 0.4), 4.0) : float4(p.pattern == 1, p.pattern == 2, p.pattern == 3, p.pattern == 4);
          share /= dot(share, float4(1.0));
          // Thin bright walls, and a soft light inside the cells.
          float4 wall = exp(-abs(float4(comb - 0.93, spiral - 0.5, rings - 0.5, web - 0.86)) * float4(26.0, 11.0, 11.0, 18.0)), core = smoothstep(float4(0.75, 0.55, 0.6, 0.94), float4(0.0, 1.0, 1.0, 1.0), float4(comb, spiral, rings, web));
          core.x *= 0.6 + 0.4 * sin(t * 1.3 + 9.0 * hash12(id));
          float lines = dot(wall, share), cells_ = dot(core, share), fade = smoothstep(0.0, 0.10, r) * smoothstep(1.4, 0.4, r) * (0.8 + 0.2 * sin(t * 1.1 + l * 1.5));
          float hue = 0.62 + p.hue / TAU + p.rainbow * (0.35 * sin(l * 1.6 - t * 0.35) + 0.16 * sin(a * 2.0 + t * 0.2));
          float3 glow = hsv2rgb(float3(hue, 0.85, 1.0)) * lines + hsv2rgb(float3(hue + 0.18 * p.rainbow + 0.03, 0.75, 1.0)) * cells_ * 0.7;
          return float4(glow * fade * (0.8 + p.weave * 0.7 * (near - 0.15)) * (1.0 + 1.3 * p.beat * hit(fx)), min(lines * 0.5 + cells_ * 0.7, 1.0));
        }
        float4 weave(FX fx, P p) {
          float4 c = fx.src(), g = fx.pass(1, fx.uv);
          float3 glow = g.rgb * 0.95 + fx.prev().rgb * 0.8 + float3(0.05, 0.02, 0.09), dark = plain(c) * mix(1.0, 0.2 + 0.5 * p.weave * mix(g.a, 0.5, 0.3), p.amount);
          return premul(blendScreen(clamp(dark, 0.0, 1.0), clamp(glow * p.amount, 0.0, 1.0)), c.a);
        }
        """)

    static let thirdEye = EffectDef(
        "thirdEye", "Third Eye", .trippy,
        about: "An eye opens in the middle of the picture; its iris is woven from the picture, and inside its pupil the picture and the eye go on forever.",
        tags: ["eye", "recursive", "vision", "mystic", "all-seeing", "awakening", "trippy", "portal", "surreal", "weird"],
        params: [
            .percent("open", "Open", 85, 0...100, "How far the lids are open; keyframe it from 0 to let it awaken"),
            .number("size", "Size", 1, 0.1...5, .times, "How large the eye is", slider: 0.3...2),
            .spot("center", "Center", 50, 50, "Where the eye opens"),
            .integer("depth", "Depth", 4, 0...6, "How often the picture repeats inside the pupil"),
            .angle("hue", "Iris Hue", 150, "How far the iris is from the picture's own colors"),
            .color("glow", "Glow", "#FFD98A", "The light along the lids and the rays"),
            .percent("rays", "Rays", 60, 0...100, "Beams of light around the eye"),
            .number("speed", "Life", 1, 0...10, .times, "Blinking, looking around, turning rays; 0 holds still", slider: 0...3),
            .percent("beat", "Beat", 20, 0...100, "Pupil and rays jump with beat markers and loud sound"),
        ],
        presets: [
            EffectPreset("Stare", ["open": 100, "speed": 0, "rays": 0, "hue": 0]), EffectPreset("Cold Oracle", ["hue": -60, "glow": "#8FE9FF", "size": 1.4]),
            EffectPreset("Half Asleep", ["open": 35, "speed": 0.5, "rays": 20, "glow": "#FF9AD5"]), EffectPreset("Awakening", ["size": 1.8, "rays": 100, "beat": 80, "hue": 210]),
        ],
        passes: smaller + [.run("effect")], animated: true, margin: { min(1200, 500 * $0["size"]) },
        follows: EffectNeed.whenBeat(over: 20),
        shader: kit + far + """
        // A color of the iris: never gray, never too light or dark.
        static float3 vivid(float3 c, float3 hint, float turn_) {
          float3 l = rgb2oklab(c); l.yz += rgb2oklab(hint).yz * 0.15; float k = length(l.yz); l.yz = turn(l.yz * max(k, 0.13) / max(k, 1e-4), turn_); return oklab2rgb(float3(0.42 + 0.36 * l.x, l.yz));
        }
        float4 effect(FX fx, P p) {
          // As high as in a wide frame, but never cut off by a narrow one.
          float size = p.size * min(fx.aspect * 0.74, 1.0);
          float t = fx.time * p.speed, push = p.beat * hit(fx), blink = fract(t / 4.7 + 0.6);
          // A blink closes the lids quickly and opens them slowly; their light stays.
          float lids = p.open * smoothstep(0.0, 0.25, p.open) * (1.0 - smoothstep(0.0, 0.03, blink) * smoothstep(0.125, 0.03, blink)) * (0.95 + 0.05 * sin(t * 0.9)), pupil = 0.42 + 0.05 * sin(t * 0.7) + 0.13 * push;
          float2 gaze = 0.09 * lids * float2(sin(t * 0.43) + 0.4 * sin(t * 1.1), 0.4 * sin(t * 0.61)); const float half_ = 0.62, iris = 0.27;
          float2 at = fx.centered(float2(0.5)), middle = (p.center - 0.5) * float2(fx.aspect, 1.0); float shrink = 1.0, left = 1.0; float4 sum = float4(0.0);
          for (int i = 0; i <= p.depth; i++) {
            // One picture with its eye; what falls into the pupil goes on to the next one.
            float2 q = (at - middle) / size; float px = shrink / (fx.size.y * size), x = q.x / half_, arch = max(1.0 - x * x, 0.0), curve = lids * arch * (0.75 + 0.25 * arch);
            float up = q.y + curve * 0.36, low = curve * 0.27 - q.y, slope = lids * 0.32 * abs(x) * (1.5 + arch) / half_, inside = min(up, low) * mix(1.0 / sqrt(1.0 + slope * slope), 1.0, smoothstep(0.7, 1.0, abs(x)));
            float show = smoothstep(-0.75 * px, 0.75 * px, inside) * step(abs(x), 1.0) * smoothstep(0.0, 0.02, lids), away = abs(x) < 1.0 ? max(-inside, 0.0) : length(float2((abs(x) - 1.0) * half_, q.y));
            // Outside, the picture is pushed apart by the lids. They glow, and beams of light come from behind them.
            float2 s = float2(q.x, sign(q.y) * max(abs(q.y) - curve * (q.y < 0.0 ? 0.36 : 0.27) * exp(-away * 2.2), 0.0));
            float4 c = far(fx, fx.uncentered(s * size + middle, float2(0.5)), shrink); float a = atan2(q.y, q.x);
            float beam = pow(0.5 + 0.5 * cos(a * 24.0 + t * 0.5), 14.0) * (0.55 + 0.45 * cos(a * 6.0 - t * 0.3)) + 0.5 * pow(0.5 + 0.5 * cos(a * 40.0 - t * 0.35), 20.0);
            float light = 1.1 * exp(-away * 60.0) + 0.35 * exp(-away * 9.0) + 0.55 * exp(-abs(away - 0.045) * 260.0) * smoothstep(0.0, 0.25, arch) + p.rays * (0.7 + push) * beam * exp(-away * 3.2) * smoothstep(0.02, 0.12, away);
            c.rgb *= 1.0 - 0.45 * p.open * exp(-away * 7.0); c.rgb += p.glow.rgb * light * smoothstep(0.0, 0.08, p.open);
            // The eyeball: a pale rim, the iris cut from the picture like a kaleidoscope, fine fibers, a wet highlight.
            float2 g = q - gaze; float d = length(g) / iris, b = atan2(g.y, g.x), fold = abs(fract(b * 9.0 / TAU + t * 0.01) * 2.0 - 1.0) * PI / 9.0, e = 1.5 * px / iris;
            float2 look = turn(float2(cos(fold), sin(fold)) * (0.10 + 0.30 * d), t * 0.07); float fiber = fbm(float2(b * 22.0, d * 2.4 - t * 0.05), 3) * 0.6 + 0.4 * fbm(float2(b * 60.0, d * 3.0), 2);
            float3 v = vivid(plain(far(fx, fx.uncentered(look, float2(0.5)), shrink * 1.2 / size)), p.glow.rgb, p.hue + 0.6 * sin(d * 5.0));
            v *= (0.45 + 1.2 * smoothstep(0.30, 0.72, fiber)) * mix(1.4, 0.85, smoothstep(pupil, 0.95, d));
            v = (v + p.glow.rgb * 0.5 * exp(-abs(d - pupil - 0.05) * 16.0)) * (1.0 - 0.85 * smoothstep(0.80, 1.0, d));
            // The white of it is a wet ball: darker towards the corners and under the lid, rosy with fine veins at the sides, and it mirrors the light of the picture.
            float2 ball = float2(x, (q.y + 0.03) / 0.40); float rosy = smoothstep(0.40, 1.0, abs(x)), vein = q.y * 15.0 * (1.6 - abs(x)) + 1.7 * vnoise(q * 10.0 + 3.0) + 0.5 * vnoise(q * 37.0), net = abs(fract(vein) - 0.5) + 0.5 * step(hash12(float2(floor(vein), step(0.0, x))), 0.35);
            float3 white = mix(mix(float3(0.95, 0.92, 0.90), p.glow.rgb, 0.12), float3(0.93, 0.56, 0.52), 0.42 * rosy + 0.4 * smoothstep(0.055, 0.0, net) * smoothstep(0.42, 0.8, abs(x)));
            white *= (0.35 + 0.65 * smoothstep(0.0, 0.15, min(up, low + 0.04))) * (1.0 - 0.42 * dot(ball, ball)) * (0.70 + 0.75 * plain(fx.pass(3, fx.uncentered(q * float2(0.9, 1.6), float2(0.5)))));
            v = mix(v, white, smoothstep(1.0 - e, 1.0 + e, d)) * (0.4 + 0.6 * smoothstep(0.0, 0.12, up));
            float wet = 0.85 * smoothstep(0.045, 0.020, length((g + float2(0.095, 0.10)) * float2(1.0, 1.35))) + 0.35 * smoothstep(0.022, 0.012, length(g - float2(0.09, 0.085)));
            float hole = smoothstep(pupil + e, pupil - e, d) * show; bool last = i == p.depth;
            c = mix(c, float4(mix(v, p.glow.rgb * exp(-d * d * 14.0), last ? smoothstep(pupil + e, pupil - e, d) : 0.0) + wet, 1.0), show);
            hole = last ? 0.0 : hole * (1.0 - wet);
            sum += c * left * (1.0 - hole); left *= hole;
            if (left < 0.004) break;
            float k = 0.52 / (iris * pupil); at = g * k; shrink *= k / size;
          }
          return sum * rim(fx, min(1200.0, 500.0 * p.size));
        }
        """)
}
