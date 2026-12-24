import EditCore

/// Transitions that bend, melt and shake the pictures into each other.
enum TransitionsWarp {
    static let all: [EffectDef] = [morphFlow, ripplePool, swirl, kaleidoCut, warpSpeed, heatWave, beatPunch]

    private static let kit = TransitionKit.shader + """
    // The farthest corner from a spot, in centered units.
    static float corner(FX fx, float2 c) { return length((abs(c - 0.5) + 0.5) * float2(fx.aspect, 1.0)); }

    """

    static let morphFlow = EffectDef(
        "morphFlow", "Liquid Morph", .transition, kind: .transition,
        about: "The old picture runs like liquid towards the bright shapes of the next one, which pours in along them, best between similar shots, faces and landscapes.",
        tags: ["morph", "fluid", "melt", "flow", "seamless", "organic", "liquid", "smooth"],
        params: [
            .px("flow", "Flow", 320, 0...1500, "How far the pictures run", slider: 0...700),
            .px("size", "Shapes", 60, 8...400, "Small follows every detail, large moves whole areas", slider: 15...200),
            .angle("turn", "Swirl", 25, "0 runs straight towards the light, 90 circles around it", -180...180).when("flow", over: 0),
            .percent("soft", "Softness", 55, 5...200, "Low values keep the pictures apart like oil and water, high values fade them"),
            .percent("gloss", "Gloss", 50, 0...200, "Light on the edge of the liquid"),
        ],
        presets: [EffectPreset("Gentle", ["flow": 140, "gloss": 0, "soft": 120]), EffectPreset("Whirlpools", ["turn": 90, "flow": 480]), EffectPreset("Oil and Water", ["size": 100, "gloss": 140, "flow": 420, "soft": 12]), EffectPreset("Fine Grain", ["size": 18, "flow": 200, "gloss": 20])],
        passes: [.run("tones", scale: 0.25), .blur(scale: 0.25) { $0["size"] }, .run("field", scale: 0.25), .blur(scale: 0.25) { $0["size"] * 0.4 }, .run("effect")],
        length: 1, shader: kit + """
        float4 tones(FX fx, P p) { return float4(luma(fx.from(fx.uv).rgb), luma(fx.to(fx.uv).rgb), 0.0, 1.0); }
        // xy: everything moves from where the old picture is bright to where the new one is. z: how much brighter the new one is, which parts come first.
        float4 field(FX fx, P p) {
          float2 o = max(p.size * 0.35, 2.0) / fx.size, dx = fx.prev(fx.uv + float2(o.x, 0.0)).xy - fx.prev(fx.uv - float2(o.x, 0.0)).xy, dy = fx.prev(fx.uv + float2(0.0, o.y)).xy - fx.prev(fx.uv - float2(0.0, o.y)).xy, here = fx.prev(fx.uv).xy;
          float2 g = turn(float2(dx.y - dx.x, dy.y - dy.x), p.turn) * 6.0; float more = here.y - here.x + (vnoise(fx.pos / fx.px / 210.0) - 0.5) * 0.24; return float4(g / (1.0 + length(g)), more / (0.22 + abs(more)), 1.0);
        }
        float4 effect(FX fx, P p) {
          float t = within(fx); if (t <= 0.0) return fx.from(fx.uv); if (t >= 1.0) return fx.to(fx.uv);
          float2 full = filled(fx), a = fx.uv, b = fx.uv, step_ = p.flow / fx.size / 12.0;
          // Both pictures ride on the same current, so what one starts the other goes on with.
          for (int i = 0; i < 12; i++) { a -= fx.prev(a).xy * step_ * t; b += fx.prev(b).xy * step_ * (1.0 - t); }
          // The liquid's surface moves along with them.
          float soft = 0.06 + 0.9 * p.soft; float2 at = mix(a, b, t), o = 9.0 * fx.unit(); float h = fx.prev(at).z, k = smoothstep(-soft, soft, h + (2.0 * t - 1.0) * (0.95 + soft));
          float4 u = fromFar(fx, a, full), v = toFar(fx, b, full), c = mix(u, v, k); float slope = (fx.prev(at + o).z - fx.prev(at - o).z) / 0.35, rim = 4.0 * k * (1.0 - k) * min(hump(t) * 2.0, 1.0);
          c.rgb += c.a * p.gloss * rim * (0.55 * pow(clamp(slope, 0.0, 1.0), 2.0) - 0.45 * clamp(-slope, 0.0, 1.0)) * (0.2 + 0.8 * luma(c.rgb)); return float4(max(c.rgb, 0.0), c.a);
        }
        """)

    static let ripplePool = EffectDef(
        "ripplePool", "Ripple Pool", .transition, kind: .transition,
        about: "A drop falls into the picture and its rings run outwards, bending the light, with the next picture behind them, for water, calm and dreams.",
        tags: ["water", "drop", "waves", "rings", "pond", "liquid", "calm"],
        params: [
            .px("height", "Height", 46, 0...400, "How strongly the waves bend the picture", slider: 0...150),
            .px("length", "Wave Length", 170, 20...1500, "From one ring to the next", slider: 50...500),
            .number("rings", "Rings", 3.5, 1...12, .none, "How many waves follow each other"),
            .percent("shine", "Shine", 70, 0...200, "Light on the slopes of the waves"),
            TransitionKit.center("Where the drop falls"),
        ],
        presets: [EffectPreset("Stone", ["height": 90, "length": 260, "rings": 5]), EffectPreset("Fine Rings", ["length": 80, "height": 22, "rings": 7]), EffectPreset("Single Wave", ["rings": 1, "length": 360, "height": 110]), EffectPreset("From the Corner", ["center": .point(Vec2(8, 90))])],
        length: 1.2, shader: kit + """
        float4 effect(FX fx, P p) {
          float t = within(fx), len = p.length / fx.size.y, pack = len * p.rings; float2 full = filled(fx), q = fx.centered(p.center); float r = length(q), s = mix(-len * 0.1, corner(fx, p.center) + pack, t) - r;
          // s: how far the front has passed. Waves rise behind it and calm down after a few rings.
          float strength = smoothstep(0.0, len * 0.5, s) * smoothstep(pack, pack * 0.25, s) * smoothstep(0.0, len * 0.6, r + len * 0.2), phase = s / len * TAU, slope = cos(phase) * strength; float2 d = q / max(r, 1e-4), push = d * slope * p.height / fx.size.y;
          float k = smoothstep(len * 0.05, len * 0.85, s); float4 c = 0.0;
          // Water splits colors a little.
          float4 a, b; for (int i = 0; i < 3; i++) { float2 at = fx.uv - push * (0.94 + 0.06 * float(i)) / float2(fx.aspect, 1.0); a = k < 1.0 ? fromFar(fx, at, full) : float4(0.0); b = k > 0.0 ? toFar(fx, at, full) : float4(0.0); float4 m = mix(a, b, k); c[i] = m[i]; c.a = i == 1 ? m.a : c.a; }
          float lit = dot(d, float2(-0.55, -0.84)) * slope, crest = pow(max(sin(phase + 0.6), 0.0), 14.0) * strength;
          c.rgb += c.a * p.shine * (lit * 0.20 + 0.55 * pow(max(lit, 0.0), 5.0) + 0.10 * crest); return float4(max(c.rgb, 0.0), c.a);
        }
        """)

    static let swirl = EffectDef(
        "swirl", "Swirl", .transition, kind: .transition,
        about: "The picture is twisted into a whirlpool and unwinds as the next one, for dreams, hypnosis and flashbacks.",
        tags: ["twirl", "vortex", "whirlpool", "spiral", "hypnosis", "dream", "twist"],
        params: [
            .number("turns", "Turns", 1.1, -8...8, .none, "How often the middle goes around; negative turns the other way", slider: -4...4),
            .percent("radius", "Size", 100, 10...200, "How far out the twist reaches"),
            .percent("pull", "Pull", 35, -100...100, "Sucks the picture into the middle, or pushes it out"),
            TransitionKit.motionBlur(80), TransitionKit.center(),
        ],
        presets: [EffectPreset("Down the Drain", ["turns": 2.2, "pull": 90]), EffectPreset("Lazy", ["turns": 0.5, "pull": 0, "blur": 0]), EffectPreset("Hypnosis", ["turns": -4, "radius": 140, "blur": 140])],
        passes: [.run("move"), .run("effect")],
        length: 0.9, shader: kit + """
        // Where a point of the frame comes from while the middle has turned by a part of the way (0 none, 1 all, negative: still to go). At the change both are fully twisted.
        static float2 seen(FX fx, P p, float part) {
          float2 q = fx.centered(p.center); float k = max(1.0 - length(q) / (corner(fx, p.center) * p.radius), 0.0), a = p.turns * TAU * part * k * k; return fx.uncentered(turn(q, -a) * exp2(abs(part) * p.pull * 2.0 * k), p.center);
        }
        float4 move(FX fx, P p) {
          float2 full = filled(fx); float open = shutter(fx, p.blur) * 1.4; float4 sum = 0.0;
          const int N = 22;
          for (int i = 0; i < N; i++) {
            float v = fx.progress + open * ((float(i) + 0.5) / float(N) - 0.5), u = clamp(v, 0.0, 1.0), k = smoothstep(0.42, 0.58, v);
            if (k < 1.0) sum += toLight(fromFar(fx, seen(fx, p, pow(2.0 * u, 1.7)), full)) * (1.0 - k);
            if (k > 0.0) sum += toLight(toFar(fx, seen(fx, p, -pow(2.0 * (1.0 - u), 1.7)), full)) * k;
          }
          return sum / float(N);
        }
        // Fills the gaps between those samples: a short turn at each place's own speed.
        float4 effect(FX fx, P p) {
          float t = within(fx), part = shutter(fx, p.blur) * 1.4 * 3.4 * pow(2.0 * min(t, 1.0 - t), 0.7) / 22.0; float4 sum = 0.0;
          for (int i = 0; i < 8; i++) sum += fx.prev(seen(fx, p, part * ((float(i) + 0.5) / 8.0 - 0.5)) , 2);
          return fromLight(sum / 8.0);
        }
        """)

    static let kaleidoCut = EffectDef(
        "kaleidoCut", "Kaleidoscope Cut", .transition, kind: .transition,
        about: "Mirrors close in from outside, fold the picture into a turning pattern and open again on the next one, for parties, music and trippy moments.",
        tags: ["mirror", "pattern", "trippy", "symmetry", "psychedelic", "fold", "disco"],
        params: [
            .integer("mirrors", "Mirrors", 6, 3...12, "Mirrors around the middle: 3, 4 and 6 make even patterns"),
            .percent("size", "Pattern Size", 22, 5...80, "How small the middle piece gets"),
            .angle("spin", "Turn", 120, "How far the mirrors turn on the way", -1440...1440),
            .percent("zoom", "Zoom", 30, 0...200, "Comes closer while folded"),
            .percent("glass", "Glass", 45, 0...100, "Darker with every reflection, with bright seams"),
            TransitionKit.center(),
        ],
        presets: [EffectPreset("Triangles", ["mirrors": 3, "size": 18]), EffectPreset("Square Tunnel", ["mirrors": 4, "size": 12, "spin": 45, "glass": 100]), EffectPreset("Big Petals", ["size": 45, "spin": -60, "mirrors": 8]), EffectPreset("Tiny Tiles", ["size": 8, "spin": 200, "zoom": 80])],
        length: 1, shader: kit + """
        float4 effect(FX fx, P p) {
          float t = within(fx), e = easeInOut(1.0 - abs(2.0 * t - 1.0)), far = corner(fx, p.center) * 1.001, o = far * pow(p.size * 0.5 / far, e), base = p.spin * (t - 0.5) * smoothstep(0.0, 0.3, e), seam = 1e3; float2 full = filled(fx), q = fx.centered(p.center); int hits = 0;
          // Each mirror stands at a distance o from the middle; what lies behind one is folded back, until it is in front of all.
          for (int pass_ = 0; pass_ < 9; pass_++) {
            bool moved = false;
            for (int i = 0; i < p.mirrors; i++) { float a = base + TAU * (float(i) + 0.5) / float(p.mirrors); float2 n = float2(cos(a), sin(a)); float d = dot(q, n) - o; seam = min(seam, abs(d)); if (d > 0.0) { q -= 2.0 * d * n; hits++; moved = true; } }
            if (!moved) break;
          }
          float2 at = fx.uncentered(turn(q, -p.spin * 0.6 * e) / (1.0 + p.zoom * e), p.center); float grown = min(length(q) / o * 0.85, 1.25), k = smoothstep(grown, grown + 0.25, clamp((t - 0.34) / 0.32, 0.0, 1.0) * 1.5); float4 c = mix(fromFar(fx, at, full), toFar(fx, at, full), k);
          float line = exp(-seam * fx.size.y / (5.0 * fx.px)) * smoothstep(0.0, 0.4, e);
          c.rgb *= mix(1.0, pow(0.86, float(min(hits, 9))), p.glass * smoothstep(0.0, 0.2, e)); c.rgb *= 1.0 + p.glass * (line * 0.55 + 0.5 * hump(k)); c.rgb += c.a * line * p.glass * 0.03; return c;
        }
        """)

    static let warpSpeed = EffectDef(
        "warpSpeed", "Warp Speed", .transition, kind: .transition,
        about: "The picture stretches into streaks of light, stars shoot past in a flash, and the next picture is there, for space, games and big jumps in time or place.",
        tags: ["hyperspace", "stars", "space", "tunnel", "streaks", "light speed", "jump", "sci-fi"],
        params: [
            .percent("speed", "Speed", 100, 10...300, "How far the picture is drawn out"),
            .percent("stars", "Star Streaks", 100, 0...300, "Lines of light that shoot past"),
            .color("color", "Color", "#8FBCFF", "Tints the streaks and the flash"),
            .percent("flash", "Flash", 60, 0...200, "Light from the middle at the moment of the jump"),
            TransitionKit.center("The point it races towards"),
            .seed(),
        ],
        presets: [EffectPreset("Through the Stars", ["stars": 220, "flash": 110, "speed": 150]), EffectPreset("Only Speed", ["stars": 0, "flash": 0]), EffectPreset("Golden Tunnel", ["color": "#FFC46B", "flash": 140]), EffectPreset("Violet Tunnel", ["color": "#C46BFF", "speed": 200, "stars": 140])],
        passes: [.run("streaks"), .run("effect")],
        length: 0.8, shader: kit + """
        static float pace(FX fx) { return hump(fx.progress) * hump(fx.progress); }
        float4 streaks(FX fx, P p) {
          float2 full = filled(fx), q = fx.centered(p.center); float x = accent(fx.progress, 2.2), open = 1.5 * pace(fx) * p.speed, all = 0.0, k = smoothstep(0.42, 0.58, fx.progress); float4 sum = 0.0;
          const int N = 30;
          for (int i = 0; i < N; i++) {
            // Drawn out towards the middle: the old picture comes closer, the new one arrives from far away.
            float o = (float(i) + 0.5) / float(N), z = exp2(-open * o), a = exp2(-x * 1.6 * p.speed), b = exp2((1.0 - x) * 0.9 * p.speed); float4 c = 0.0;
            if (k < 1.0) c += toLight(fromFar(fx, fx.uncentered(q * a * z, p.center), full)) * (1.0 - k);
            if (k > 0.0) c += toLight(toFar(fx, fx.uncentered(q * b * z, p.center), full)) * k;
            float w = (1.0 - 0.7 * o) * (1.0 + 10.0 * pace(fx) * pow(luma(c.rgb), 2.0)); sum += c * w; all += w;
          }
          return sum / all;
        }
        float4 effect(FX fx, P p) {
          float2 q = fx.centered(p.center); float r = length(q), e = pace(fx), open = 1.5 * e * p.speed / 30.0, t = within(fx); float4 sum = 0.0;
          for (int i = 0; i < 10; i++) sum += fx.prev(fx.uncentered(q * exp2(-open * ((float(i) + 0.5) / 10.0 - 0.5)), p.center), 2);
          sum /= 10.0; float2 full = filled(fx); float body = max(sum.a, max(full.x, full.y)); float3 tint = p.color.rgb * p.color.rgb, light = 0.0;
          // Stars in rings around the middle. Seen in the logarithm of the distance they all move alike.
          float a = atan2(q.y, q.x) / TAU + 0.5, depth = log2(max(r, 0.004)), sharp = 1.0 / (fx.size.y * max(r, 0.004) * TAU);
          for (int i = 0; i < 3; i++) {
            // Finer than a pixel they get fainter, not thinner.
            float n = 70.0 + 50.0 * float(i), id = floor(a * n); float3 h = hash32(float2(id, float(i) * 17.0 + float(p.seed) * 5.0)); float side = abs(fract(a * n) - 0.2 - 0.6 * h.x) / n, own = mix(0.00012, 0.0009, h.y * h.y), wide = max(own, sharp * 0.8);
            float along = depth * 0.42 - accent(t, 2.0) * (2.6 + h.z) - h.y * 7.0, head = fract(along), len = 0.10 + 0.55 * e; float s = smoothstep(1.0 - len, 1.0, head) * smoothstep(1.0, 0.97, head) * smoothstep(wide * 1.6, wide * 0.3, side) * step(0.45, hash12(float2(id, floor(along) + float(i) * 3.0))) * mix(0.3, 1.4, h.x * h.x) * own / wide;
            light += mix(tint, float3(1.0), 0.35 + 0.5 * h.z) * s * smoothstep(0.02, 0.35, r);
          }
          light *= p.stars * e * 1.7; float core = exp(-r * r * 26.0) * 1.8 + exp(-r * 4.0) * 0.7; light += mix(tint, float3(1.0), 0.6) * core * p.flash * pow(e, 3.0);
          sum.rgb = mix(sum.rgb, sum.rgb * mix(float3(1.0), tint * 1.6, 0.5), e); 
          // Over nothing the light shines by itself.
          float4 c = fromLight(float4(sum.rgb + light * sum.a, sum.a)); c.rgb += sqrt(max(light, 0.0)) * max(body - sum.a, 0.0); return c;
        }
        """)

    static let heatWave = EffectDef(
        "heatWave", "Heat Wave", .transition, kind: .transition,
        about: "Hot air rises and makes the picture shimmer and swim until it turns into the next one, for deserts, summer, dreams and memories.",
        tags: ["shimmer", "haze", "hot", "desert", "mirage", "dream", "flashback", "wavy"],
        params: [
            .px("strength", "Strength", 34, 0...300, "How far the picture swims", slider: 0...120),
            .px("size", "Size", 130, 10...1000, "Of the waves in the air", slider: 40...400),
            .number("rise", "Rise", 0.9, 0...5, .none, "How fast the air rises"),
            .percent("sweep", "From Below", 60, 0...200, "The change starts at the bottom; 0 changes everywhere at once"),
            .color("color", "Glow", "#FFB45E", "Warm light in the hot air").when("glow", over: 0),
            .percent("glow", "Glow Strength", 25, 0...100, "How strongly the hot air lights up"),
        ],
        presets: [EffectPreset("Desert Road", ["size": 70, "strength": 20, "sweep": 140, "glow": 40]), EffectPreset("Daydream", ["strength": 80, "size": 320, "rise": 0.4, "sweep": 0, "color": "#FFFFFF", "glow": 20]), EffectPreset("Underwater", ["color": "#4FD0FF", "strength": 50, "size": 240, "rise": 0.5, "glow": 35])],
        length: 1.2, shader: kit + """
        float4 effect(FX fx, P p) {
          float t = within(fx), u = clamp(t * (1.0 + p.sweep) - p.sweep * (1.0 - fx.uv.y), 0.0, 1.0), e = hump(u); float2 full = filled(fx), n = fx.pos / p.size; float lift = fx.time * p.rise * 540.0 * fx.px / p.size;
          // Two layers of air, stretched upwards, the finer one faster.
          float2 a = noise2(float3(n.x * 1.3, n.y * 0.75 + lift, fx.time * 1.3)), b = noise2(float3(n.x * 3.1 + 5.0, n.y * 1.5 + lift * 1.9, fx.time * 2.1)), push = (a + b * 0.42) * p.strength * e / fx.size * float2(1.0, 0.7);
          float late = (a.x + b.y * 0.5) * 0.22, k = smoothstep(0.0, 1.0, (u - 0.5) * (1.0 + 1.3 * e) + 0.5 + late * e); if (u <= 0.0) k = 0.0; if (u >= 1.0) k = 1.0;
          // Hot air bends blue a little more than red.
          float2 r = fx.uv + push * 0.94, g = fx.uv + push, l = fx.uv + push * 1.07; float4 x = mix(fromFar(fx, r, full), toFar(fx, r, full), k), y = mix(fromFar(fx, g, full), toFar(fx, g, full), k), z = mix(fromFar(fx, l, full), toFar(fx, l, full), k), c = float4(x.r, y.g, z.b, max3(x.a, y.a, z.a));
          float warm = (0.55 + 0.45 * a.y) * e * p.glow; c.rgb = mix(c.rgb, c.a - (c.a - c.rgb) * (1.0 - p.color.rgb * 0.8), warm); return c;
        }
        """)

    static let beatPunch = EffectDef(
        "beatPunch", "Punch In", .transition, kind: .transition,
        about: "A hard cut with a kick, where the next picture hits with a small zoom, a shake and a flash and then settles, made for cutting on the beat.",
        tags: ["beat", "impact", "bump", "shake", "zoom", "music", "hit", "hype"],
        params: [
            .percent("zoom", "Zoom", 22, -60...200, "How large the picture hits; negative starts small"),
            .px("shake", "Shake", 26, 0...400, "How far the picture jumps about on the hit", slider: 0...120),
            .percent("flash", "Flash", 45, 0...100, "How bright the hit is"),
            .px("split", "Color Split", 14, 0...200, "Red and blue come apart at the hit", slider: 0...60),
            .percent("when", "Hit At", 50, 0...90, "When the picture changes and everything hits; 50 is on the cut"),
            .number("settle", "Settle", 3, 1...8, .none, "High values calm down faster"),
            TransitionKit.motionBlur(150),
        ],
        presets: [EffectPreset("Soft Bump", ["zoom": 9, "shake": 0, "flash": 0, "split": 0]), EffectPreset("Earthquake", ["shake": 90, "zoom": 35, "split": 34, "settle": 2]), EffectPreset("Strobe Hit", ["flash": 100, "zoom": 12, "settle": 4]), EffectPreset("Pop Out", ["zoom": -22, "shake": 8])],
        poster: 0.54, length: 0.7, shader: kit + """
        float4 effect(FX fx, P p) {
          float t = within(fx); bool hit = t >= p.when && t > 0.0; float2 full = filled(fx);
          // Before the cut the old picture leans in a little; after it everything dies away.
          float u = hit ? (t - p.when) / (1.0 - p.when) : t / max(p.when, 1e-3), k = hit ? pow(1.0 - u, p.settle) : 0.0, lean = hit ? 0.0 : u * u * u * 0.22, zoom = p.zoom * (hit ? k : lean), beat = fx.time * 21.0;
          float2 jolt = hit ? float2(vnoise(float2(beat, 3.0)) - 0.5, vnoise(float2(beat, 9.0)) - 0.5) * 2.0 * p.shake * k / fx.size : float2(0.0); float roll = hit ? (vnoise(float2(beat, 15.0)) - 0.5) * p.shake / fx.size.y * 1.2 * k : 0.0;
          float speed = p.zoom * (hit ? p.settle * pow(max(1.0 - u, 0.0), p.settle - 1.0) / (1.0 - p.when) : 0.66 * u * u / max(p.when, 1e-3)), smear = p.blur * 0.5 * speed / clamp(fx.duration * fx.fps, 5.0, 60.0) * smoothstep(1.0, 0.8, u), wide = p.split * (hit ? k : lean) / fx.size.y; float4 c = 0.0;
          const int N = 12;
          for (int i = 0; i < N; i++) {
            // Colors come apart along the way out of the middle, and so does the blur.
            float o = (float(i) + speck(fx)) / float(N) - 0.5; float2 q = turn(fx.centered(), roll); float4 s[3];
            for (int j = 0; j < 3; j++) { float z = max(1.0 + zoom + smear * o + wide * 2.0 * float(j - 1), 0.05); float2 at = fx.uncentered(q / z, float2(0.5)) + jolt; s[j] = hit ? toFar(fx, at, full) : fromFar(fx, at, full); }
            c += float4(s[0].r, s[1].g, s[2].b, max3(s[0].a, s[1].a, s[2].a));
          }
          c /= float(N); float f = p.flash * (hit ? pow(1.0 - u, p.settle * 1.6) : lean * 0.4); c.rgb = mix(c.rgb * (1.0 + f * 1.2), float3(c.a), f * f * 0.85); return c;
        }
        """)
}
