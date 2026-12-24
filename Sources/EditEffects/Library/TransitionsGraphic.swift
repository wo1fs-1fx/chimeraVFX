import EditCore

/// Transitions of motion graphics: flat color, strips, quick cuts, and the blades of a camera.
enum TransitionsGraphic {
    static let all: [EffectDef] = [colorLayers, stripSlide, flickerCut, cameraShutter]

    private static let kit = TransitionKit.shader

    static let colorLayers = EffectDef(
        "colorLayers", "Color Layers", .transition, kind: .transition,
        about: "Bands of flat color sweep over the picture one after another, with the next picture behind the last, as in logo stings, sports graphics and channel trailers.",
        tags: ["motion graphics", "flat", "shapes", "stinger", "sting", "sports", "channel", "logo", "corporate", "colorful", "swoosh", "drips", "circle", "shape", "mask", "liquid shapes", "paint"],
        params: [
            .choice("shape", "Edge", "curve", [("straight", "Straight"), ("curve", "Curve"), ("waves", "Waves"), ("zigzag", "Zigzag"), ("drips", "Drips"), ("circle", "Growing Circle")], "What the front of each layer looks like"),
            .integer("count", "Layers", 3, 1...3, "Bands of color before the next picture"),
            .percent("spread", "Spacing", 45, 0...100, "How far the layers follow behind each other", slider: 5...100),
            TransitionKit.direction(0),
            .percent("depth", "Edge Depth", 50, 0...150, "How deep curves, waves, points and drips are").when("shape", "curve", "waves", "zigzag", "drips"),
            TransitionKit.center("Where the circles grow from").when("shape", "circle"),
            .color("color1", "Color 1", "#FF3D6E", "The first band").in("Colors"),
            .color("color2", "Color 2", "#FFC93C", "The second band").when("count", over: 1).in("Colors"),
            .color("color3", "Color 3", "#16C2D5", "The third band").when("count", over: 2).in("Colors"),
        ],
        presets: [
            EffectPreset("Black Slash", ["shape": "straight", "count": 1, "angle": 20, "color1": "#101014", "spread": 40]),
            EffectPreset("Paint Drips", ["shape": "drips", "angle": 90, "depth": 90, "color1": "#7A2BFF", "color2": "#FF4FB0", "color3": "#FFD23F"]),
            EffectPreset("Pop Circles", ["shape": "circle", "spread": 60, "color1": "#5B3DF5", "color2": "#FF3D6E", "color3": "#FFC93C"]),
            EffectPreset("Ocean Waves", ["shape": "waves", "angle": -90, "color1": "#CFF6FF", "color2": "#4CC9F0", "color3": "#1D6FD8", "depth": 60]),
            EffectPreset("Team Colors", ["shape": "zigzag", "count": 2, "color1": "#E4002B", "color2": "#FFFFFF", "spread": 35, "angle": 12]),
        ],
        length: 0.8, shader: kit + """
        // How far the front of layer i runs ahead (in frame heights) at the place v across its way.
        static float front(P p, float v, float half_, float i, float t) {
          float k = p.depth;
          if (p.shape == 1) { float x = v / max(half_, 0.1); return -0.34 * k * x * x; }
          if (p.shape == 2) return k * 0.14 * (sin(v * 7.0 + t * 5.0 + i * 1.3) + 0.45 * sin(v * 12.6 - t * 3.0 + i * 2.1)) - 0.2 * k;
          if (p.shape == 3) return k * 0.30 * (abs(fract(v * 3.0 + 0.25) - 0.5) * 2.0 - 1.0);
          if (p.shape == 4) {
            // Drops of different length: round at their tips, upright at their sides, and just as round where they part.
            float s = v * 5.0 + i * 3.7, n = floor(s), f = abs(s - n - 0.5), long_ = 0.22 + 0.78 * hash12(float2(n, i + 3.0)), tip = min(0.14 / (k * 0.62 * long_ + 0.01), 0.7), x = f / 0.33, y = (0.5 - f) / 0.17;
            return k * 0.62 * (long_ * (f < 0.33 ? 1.0 - tip + tip * sqrt(max(1.0 - x * x, 0.0)) : (1.0 - tip) * (1.0 - sqrt(max(1.0 - y * y, 0.0)))) - 1.0);
          }
          return 0.0;
        }
        float4 effect(FX fx, P p) {
          float t = within(fx); float2 full = filled(fx); float n = float(p.count), unit = fx.size.y; float2 d = float2(cos(p.angle), sin(p.angle)), q = fx.centered(), frame = float2(fx.aspect, 1.0) * 0.5;
          bool round_ = p.shape == 5; if (round_) { q = fx.centered(p.center); }
          float along = round_ ? length(q) : dot(q, d), across = dot(q, float2(-d.y, d.x)), side = dot(abs(float2(-d.y, d.x)), frame);
          float2 far = abs(p.center - 0.5) * float2(fx.aspect, 1.0) + frame; float begin = round_ ? -0.06 : -dot(abs(d), frame) - 0.06, end = round_ ? length(far) + 0.02 : dot(abs(d), frame) + 0.02 + (p.shape == 0 ? 0.0 : p.depth * (p.shape == 4 ? 0.64 : 0.5));
          if (p.shape == 3) begin -= 0.02;
          float4 c = fx.from(fx.uv), next = fx.to(fx.uv), ink[3] = { p.color1, p.color2, p.color3 }; float solid = max(full.x, full.y), wait = p.spread * 0.9;
          float body = solid > 0.5 ? 1.0 : max(c.a, next.a); // through a title the colors run inside its letters
          for (int i = 0; i <= p.count; i++) {
            float u = clamp(t * (1.0 + wait) - wait * float(i) / n, 0.0, 1.0), way = end - begin, lead = mix(begin, end, easeInOut(u)) - along + (round_ ? 0.0 : front(p, across, side, float(i), t));
            // Where an edge runs along the way it is as sharp as elsewhere. Flat shapes want crisp edges, so the shutter smears them only a little.
            float e = 0.5 / unit, slope = round_ ? 1.0 : length(float2(1.0, (front(p, across + e, side, float(i), t) - front(p, across - e, side, float(i), t)) / (2.0 * e)));
            float blur = 1.0 + 6.0 * u * (1.0 - u) * (1.0 + wait) * way * unit * shutter(fx, 0.35), away = lead * unit / min(slope, 6.0), k = clamp(away / max(blur / min(slope, 6.0), 1.0) + 0.5, 0.0, 1.0);
            c.rgb *= 1.0 - 0.16 * solid * exp(min(lead, 0.0) * 22.0) * step(0.001, u) * step(u, 0.999) * (1.0 - k) * step(lead, 0.0);
            c = mix(c, i < p.count ? premul(ink[i]) * body : next, k);
          }
          return c;
        }
        """)

    static let stripSlide = EffectDef(
        "stripSlide", "Sliding Strips", .transition, kind: .transition,
        about: "The picture is cut into strips that shoot off in turn to the left and the right and pull the next picture in behind them, quick and graphic for sports, fashion and beats.",
        tags: ["strips", "slices", "slide", "push", "alternating", "sliced", "bars", "motion graphics", "sports", "fast", "dynamic", "slot machine"],
        params: [
            .integer("count", "Strips", 6, 2...60, "How many strips the picture is cut into", slider: 2...20),
            .choice("way", "Strips Lie", "level", [("level", "Level"), ("upright", "Upright")], "Level strips slide sideways, upright ones up and down"),
            .choice("move", "Move", "turns", [("turns", "In Turn, Both Ways"), ("first", "All Forward"), ("second", "All Backward"), ("random", "Random")], "Which way the strips go"),
            .percent("stagger", "One by One", 80, 0...300, "0 moves all strips together"),
            .choice("order", "Order", "sweep", [("sweep", "From End to End"), ("middle", "From the Middle"), ("random", "Random")], "Which strips go first").when("stagger", over: 0),
            .percent("bounce", "Overshoot", 25, 0...100, "Strips run a little too far and spring back"),
            .percent("shadow", "Shadow", 30, 0...100, "Between strips that lie at different places"),
            TransitionKit.motionBlur(90),
        ],
        presets: [
            EffectPreset("Upright", ["way": "upright", "count": 8]),
            EffectPreset("Domino", ["move": "first", "count": 10, "stagger": 180, "bounce": 0]),
            EffectPreset("Slot Machine", ["way": "upright", "count": 3, "bounce": 70, "stagger": 120, "move": "first"]),
            EffectPreset("Barcode", ["way": "upright", "count": 36, "move": "random", "order": "random", "stagger": 160, "bounce": 0]),
            EffectPreset("Two Halves", ["count": 2, "stagger": 0, "bounce": 40]),
        ],
        length: 0.7, shader: kit + """
        // How far a strip has gone at its time u: past the end and back.
        static float gone(float u, float bounce) {
          u = clamp(u, 0.0, 1.0); float e = easeInOut(u), k = u < 0.55 ? 0.0 : (u - 0.55) / 0.45; e = mix(e, easeInOut(min(u / 0.72, 1.0)), min(bounce * 2.0, 1.0));
          return e + bounce * 0.16 * sin(k * PI) * (1.0 - k * 0.4) * step(0.55, u);
        }
        static float place(P p, float i, float n, float t) {
          float first = p.order == 0 ? i / max(n - 1.0, 1.0) : (p.order == 1 ? abs(i - 0.5 * (n - 1.0)) / max(0.5 * (n - 1.0), 1.0) : hash11(i * 3.1 + 7.0)), u = t * (1.0 + p.stagger) - p.stagger * first;
          float d = p.move == 0 ? (fmod(i, 2.0) < 0.5 ? 1.0 : -1.0) : (p.move == 1 ? 1.0 : (p.move == 2 ? -1.0 : (hash11(i * 5.7 + 1.0) < 0.5 ? 1.0 : -1.0))); return d * gone(u, p.bounce);
        }
        // How far apart two strips lie. Those that are through, to either side, are at the same place again.
        static float apart(float a, float b) { return min(abs(a - b), max(abs(1.0 - abs(a)), abs(1.0 - abs(b)))); }
        float4 effect(FX fx, P p) {
          float2 full = filled(fx); bool level = p.way == 0; float n = float(p.count), s = (level ? fx.uv.y : fx.uv.x) * n, i = clamp(floor(s), 0.0, n - 1.0), f = s - i, t = within(fx), open = shutter(fx, p.blur), size = (level ? fx.size.y : fx.size.x) / n; float4 sum = 0.0;
          const int N = 14;
          for (int k = 0; k < N; k++) {
            float at = clamp(t + open * ((float(k) + speck(fx)) / float(N) - 0.5), 0.0, 1.0), x = place(p, i, n, at); float2 u = fx.uv - (level ? float2(x, 0.0) : float2(0.0, x)); float along = level ? u.x : u.y;
            // The next picture hangs on behind the old one, on the side it comes from.
            bool next = x > 0.0 ? along < 0.0 : along > 1.0; float2 v = u + (level ? float2(sign(x), 0.0) : float2(0.0, sign(x))) * float(next); sum += next ? toFar(fx, v, full) : fromFar(fx, u, full);
          }
          sum /= float(N);
          // Where neighbors have come farther or less far, one lies in the shadow of the other.
          if (p.shadow > 0.0) {
            float mine = place(p, i, n, t), up = i > 0.0 ? apart(place(p, i - 1.0, n, t), mine) : 0.0, down = i < n - 1.0 ? apart(place(p, i + 1.0, n, t), mine) : 0.0, wide = min(26.0 * fx.px, size * 0.5);
            float dark = fmod(i, 2.0) < 0.5 ? 0.0 : max(min(up * 6.0, 1.0) * smoothstep(wide, 0.0, f * size), min(down * 6.0, 1.0) * smoothstep(wide, 0.0, (1.0 - f) * size)); sum.rgb *= 1.0 - dark * p.shadow * 0.7;
          }
          return sum;
        }
        """)

    static let flickerCut = EffectDef(
        "flickerCut", "Flicker Cut", .transition, kind: .transition,
        about: "Jumps back and forth between both pictures, faster and faster, until the next one stays, with a jolt and a flash at every jump, for hype edits, drops and memories.",
        tags: ["strobe", "stutter", "flash", "hype", "beat", "drop", "quick cuts", "blink", "memory", "flashback", "music video", "fast"],
        params: [
            .integer("cuts", "Jumps", 9, 1...31, "How often it jumps; always an odd number, so that it ends on the next picture"),
            .percent("rush", "Speeds Up", 60, 0...100, "0 keeps an even rhythm"),
            .percent("jolt", "Jolt", 45, 0...200, "How far the picture jumps closer at every cut"),
            .percent("flash", "Flash", 30, 0...150, "Light at every cut"),
            .color("color", "Flash Color", "#FFFFFF", "The flash at every jump").when("flash", over: 0),
            .toggle("negative", "Negative", false, "Every third picture has its colors turned around"),
        ],
        presets: [
            EffectPreset("Hard Hits", ["cuts": 5, "jolt": 120, "flash": 90, "rush": 30]),
            EffectPreset("Memory", ["cuts": 7, "jolt": 0, "flash": 0, "rush": 80]),
            EffectPreset("Negative Strobe", ["negative": true, "cuts": 11, "flash": 0, "jolt": 60]),
            EffectPreset("Red Alarm", ["color": "#FF1F2E", "flash": 110, "cuts": 7, "rush": 0]),
        ],
        poster: 0.49, shader: kit + """
        float4 effect(FX fx, P p) {
          float t = within(fx); if (t <= 0.0) return fx.from(fx.uv); if (t >= 1.0) return fx.to(fx.uv);
          // Each picture stays a little shorter than the one before; y counts the jumps. After the last one the next picture has a moment to land.
          const float last = 0.86; float n = float(p.cuts | 1), r = pow(0.05, max(p.rush, 0.002) / max(n - 1.0, 1.0)), s = min(t / last, 1.0), y = log(max(1.0 - s * (1.0 - pow(r, n)), 1e-6)) / log(r), j = t >= last ? n : min(floor(y), n - 1.0);
          float after = j < n ? y - j : (t - last) * 14.0; bool next = fmod(j, 2.0) > 0.5; float2 full = filled(fx); float hit = j < 0.5 ? 0.0 : exp(-after * 4.0) * smoothstep(1.0, 0.92, t), k = 1.0 + 0.16 * p.jolt * hit; float2 q = (fx.uv - 0.5) / k; float4 c = 0.0;
          // The jump forward is quick enough to smear.
          const int N = 6; for (int i = 0; i < N; i++) { float2 u = q * (1.0 - 0.10 * p.jolt * hit * hit * (float(i) + speck(fx)) / float(N)) + 0.5; c += next ? toFar(fx, u, full) : fromFar(fx, u, full); } c /= float(N);
          if (p.negative && j > 0.5 && fmod(j, 3.0) > 1.5 && j < n) c.rgb = c.a - c.rgb;
          return float4(mix(c.rgb, p.color.rgb * c.a, clamp(p.flash * hit * 0.85, 0.0, 1.0)), c.a);
        }
        """)

    static let cameraShutter = EffectDef(
        "cameraShutter", "Camera Shutter", .transition, kind: .transition,
        about: "The blades of a lens turn shut over the picture and open again on the next one, like a photo being taken, for photo series, interviews and freeze frames.",
        tags: ["camera", "photo", "aperture", "iris", "blades", "lens", "snap", "click", "photography", "snapshot", "diaphragm"],
        params: [
            .integer("blades", "Blades", 7, 4...16, "Few leave an angular hole, many a round one"),
            .percent("hold", "Closed", 8, 0...60, "How long it stays shut"),
            .angle("turn", "Turn", 65, "How far the blades turn as they close", -180...180),
            .percent("shine", "Shine", 55, 0...150, "Light on the metal"),
            .color("color", "Blades Color", "#24242B", "The metal of the blades"),
            TransitionKit.center("Where the opening closes to"),
        ],
        presets: [
            EffectPreset("Quick Snap", ["hold": 0, "blades": 6, "turn": 40]),
            EffectPreset("Brass", ["color": "#8A6428", "shine": 110, "blades": 10, "turn": 90]),
            EffectPreset("Flat Black", ["color": "#0A0A0C", "shine": 0, "blades": 8]),
            EffectPreset("White Paper", ["color": "#EDEAE4", "shine": 40, "blades": 5, "turn": 100]),
        ],
        poster: 0.36, shader: kit + """
        float4 effect(FX fx, P p) {
          float t = within(fx), h = 0.5 - 0.5 * p.hold, u = clamp(min(t, 1.0 - t) / max(h, 0.02), 0.0, 1.0); bool next = t >= 0.5; float4 c = next ? fx.to(fx.uv) : fx.from(fx.uv); if (u <= 0.0) return c;
          float2 q = fx.centered(p.center), far = abs(p.center - 0.5) * float2(fx.aspect, 1.0) + float2(fx.aspect, 1.0) * 0.5, full = filled(fx); float solid = max(full.x, full.y); if (solid < 0.5) solid = c.a;
          // It snaps: slow to start, then shut at once.
          float e = u * u * (2.0 - u), r = (length(far) + 0.03) * (1.0 - e) - 0.002, a = p.turn * (next ? 2.0 - e : e), n = float(p.blades), unit = 1.0 / fx.size.y, blur = max(unit, length(far) * 2.0 * shutter(fx, 1.0) * (1.0 - 0.5 * e));
          // Every blade is a sheet with a straight edge. Of all that reach here, the last in the ring lies on top.
          float open = -1e3, d = 0.0, over_ = -1.0, which = 0.0, before = 0.0; float2 dir = 0.0; float last = -1e3;
          for (int i = 0; i <= p.blades; i++) {
            float w = a + float(i) * TAU / n; float2 m = float2(cos(w), sin(w)); float x = dot(q, m) - r; if (i > 0 && x <= 0.0 && last > 0.0) { which = float(i - 1); dir = float2(cos(w - TAU / n), sin(w - TAU / n)); d = last; before = x; over_ = 1.0; } open = max(open, x); last = x;
          }
          float shut = clamp(open / blur + 0.5, 0.0, 1.0); if (shut <= 0.0) return c;
          // Metal, brushed around the middle: each blade catches the light at its own angle, darker where the next one lies on it.
          float along = dot(q, float2(-dir.y, dir.x)), lit = 0.5 + 0.5 * dot(dir, float2(-0.55, -0.83)); float3 m = p.color.rgb * (0.62 + 0.55 * lit);
          m += p.shine * (0.14 * pow(lit, 3.0) + 0.05 * vnoise(float2(d * 260.0, which * 3.0 + along * 2.0))) * (0.4 + p.color.rgb); m *= 1.0 - 0.50 * exp(before * 16.0);
          m += p.shine * 0.35 * smoothstep(3.0 * fx.px * unit, 0.8 * fx.px * unit, abs(d - 1.6 * fx.px * unit)) * (0.3 + lit); return mix(c, float4(clamp(m, 0.0, 1.0), 1.0) * solid, shut * p.color.a);
        }
        """)
}
