import EditCore

/// Backdrops of a designer's kind: water in the sun, a net of points and lines, and the loose shapes of the nineties.
extension GenerateEffects {
    static let poolWater = EffectDef(
        "poolWater", "Water", .generate, kind: .generator,
        about: "Clear water from above, with the bright net the sun draws on the ground: a swimming pool, a lagoon or the open sea, for summer titles and calm backdrops.",
        tags: ["pool", "swimming pool", "ocean", "sea", "summer", "caustics", "beach", "lagoon", "liquid", "vacation", "calm", "background"],
        params: [
            .percent("waves", "Waves", 50, 0...100, "How rough the water is"),
            .percent("light", "Light Net", 100, 0...250, "The bright lines the sun draws on the ground"),
            .percent("size", "Size", 100, 25...400, "How large the waves are"),
            .number("speed", "Speed", 1, 0...5, .times, "0 stands still", slider: 0...3),
            .choice("ground", "Ground", "tiles", [("tiles", "Pool Tiles"), ("sand", "Sand"), ("none", "None")], "What you see through the water"),
            .percent("glints", "Sparkles", 50, 0...150, "The sun flashing on the surface"),
            .color("water", "Water", "#2CC4E0", "Where the water is shallow"),
            .color("deep", "Depths", "#0B6DB8", "Where the water is deeper"),
            .color("sun", "Sunlight", "#F2FFF4", "The light on the ground and the glints"),
            .seed(),
        ],
        presets: [
            EffectPreset("Lagoon", ["ground": "sand", "water": "#7DEBD8", "deep": "#1B9DBE", "size": 130]),
            EffectPreset("Night Swim", ["water": "#2348A8", "deep": "#0B1047", "sun": "#9FEFFF", "glints": 80, "speed": 0.7]),
            EffectPreset("Open Sea", ["ground": "none", "waves": 85, "size": 110, "water": "#1583AD", "deep": "#053A5C", "light": 40, "glints": 130]),
            EffectPreset("Rose Water", ["ground": "none", "water": "#FFA9CB", "deep": "#C24F92", "sun": "#FFF4E8", "speed": 0.5, "waves": 45, "size": 220, "light": 250]),
        ],
        animated: true,
        shader: kit + """
        // Waves running in all directions. xy: how the surface leans here; zw and the last: how the leaning changes along x, y and across.
        struct Surface { float2 lean; float3 bend; float2 fine; };
        static Surface surface(float2 q, float t, float seed) {
          Surface o; o.lean = 0.0; o.bend = 0.0; o.fine = 0.0; float k = 3.1; q += 0.16 * float2(sin(q.y * 2.3 + t * 0.21 + seed), cos(q.x * 2.1 - t * 0.17));
          for (int i = 0; i < 12; i++) {
            float a = float(i) * 2.399 + seed * 1.7, amp = 0.62 / (k * k) * (i < 8 ? 1.0 : 2.4), ph; float2 d = float2(cos(a), sin(a)); ph = dot(q, d) * k + t * sqrt(k) * 0.62 + float(i) * 1.9;
            float s = sin(ph), c = cos(ph); if (i < 8) { o.lean += d * (amp * k * c); o.bend -= float3(d.x * d.x, d.y * d.y, d.x * d.y) * (amp * k * k * s); }
            o.fine += d * (amp * k * c); k *= i < 8 ? 1.26 : 1.55;
          }
          return o;
        }
        // Sunlight on the ground: where the surface acts as a lens the light is crowded together.
        static float net(Surface s, float depth) {
          float det = (1.0 + depth * s.bend.x) * (1.0 + depth * s.bend.y) - depth * depth * s.bend.z * s.bend.z; return 1.0 / (sqrt(det * det + 0.05));
        }
        float4 effect(FX fx, P p) {
          float2 q = fx.centered() / p.size * 2.3 + float(p.seed) * 5.3; float t = fx.time * p.speed, unit = 2.3 / (fx.size.y * p.size), rough = 0.25 + 1.5 * p.waves, seed = float(p.seed);
          Surface a = surface(q, t, seed), b = surface(q * 1.9 + 20.0, t * 1.4, seed + 3.0);
          float light = net(a, 0.95 * rough) * 0.60 + net(b, 0.75 * rough) * 0.40; light = max(light - 0.55, 0.0); light = light / (1.0 + 0.22 * light); if (p.ground == 2) light *= 0.25;
          // What lies below is seen through the same waves and seems to sway.
          float2 g = q + a.lean * 0.10 * rough + b.lean * 0.03 * rough; float depth = 0.5 + 0.5 * sfbm(float3(g * 0.32, seed), 2);
          float3 base = mixColor(p.water.rgb, p.deep.rgb, clamp(depth * 1.1 - 0.05, 0.0, 1.0));
          if (p.ground == 0) {
            float2 s = g / 0.25, id = floor(s), e = 0.5 - abs(fract(s) - 0.5); float fw = unit / 0.25, line = smoothstep(0.045 + fw, 0.045 - fw, min(e.x, e.y)) * min(0.09 / max(fw, 0.09), 1.0);
            base *= 0.93 + 0.14 * hash12(id + 7.0); base = mix(base, mix(base, float3(1.0), 0.42), line);
          } else if (p.ground == 1) {
            float ripple = snoise(float3(g.x * 1.7 + 0.7 * snoise(float3(g * 0.7, 2.0)), g.y * 8.5 + 2.5 * snoise(float3(g * 0.5, 5.0)), 1.0));
            base *= 1.0 + 0.09 * ripple + 0.05 * (vnoise(g * 90.0) - 0.5) * clamp(0.0033 / unit, 0.0, 1.0);
          }
          float3 c = base * (0.80 + 0.10 * min(light, 3.0)) + p.sun.rgb * light * light * 0.12 * p.light * mix(1.0, 0.7, depth) + p.sun.rgb * light * 0.10 * p.light;
          // The surface itself mirrors the sky, and the sun where it leans just so.
          float2 lean = (a.fine + b.fine * 0.7) * rough; float sky = dot(lean, float2(0.45, 0.80));
          if (p.ground == 2) { c *= 1.0 + 0.95 * clamp(sky, -0.8, 1.2); c += 0.34 * mix(p.water.rgb, p.sun.rgb, 0.6) * smoothstep(0.10, 1.1, sky); } else c += 0.09 * p.sun.rgb * clamp(sky, 0.0, 1.0);
          float wide = 0.040 + unit * 4.0; for (int i = 0; i < 2; i++) {
            float2 off = lean - (i == 0 ? float2(0.27, 0.36) : float2(-0.36, 0.25)) * (0.6 + 0.5 * rough); c += p.sun.rgb * exp(-dot(off, off) / (wide * wide)) * p.glints * 1.9 * min(0.05 / wide, 1.0);
          }
          return premul(clamp(c, 0.0, 1.0), p.water.a);
        }
        """)

    static let network = EffectDef(
        "network", "Network", .generate, kind: .generator,
        about: "Points that drift about and join up with thin lines when they come close, with signals running along them: technology, science, data and the internet.",
        tags: ["plexus", "connections", "technology", "tech", "data", "science", "molecules", "constellation", "ai", "crypto", "corporate", "lines", "nodes", "background", "overlay"],
        params: [
            .px("spacing", "Spacing", 150, 30...1000, "From point to point", slider: 60...400),
            .percent("reach", "Connections", 72, 0...100, "How far apart points may be and still be joined"),
            .percent("size", "Point Size", 100, 0...400, "How large the points are; 0 leaves only the lines", slider: 0...300),
            .px("thickness", "Line Thickness", 2.2, 0.3...20, "How thick the lines between the points are", slider: 0.5...6),
            .number("speed", "Speed", 1, 0...10, .times, "0 stands still", slider: 0...4),
            .percent("signals", "Signals", 35, 0...100, "Sparks of light that run along the lines"),
            .percent("depth", "Depth", 70, 0...100, "A smaller, dimmer net behind"),
            .percent("glow", "Glow", 60, 0...250, "Light around points and lines; 0 is flat"),
            .color("points", "Points", "#BFF3FF", "The color of the points").in("Colors"),
            .color("lines", "Lines", "#3E8BFF", "The color of the lines between them").in("Colors"),
            .color("background", "Background", "#07101F", "Clear it to lay the net over a clip").in("Colors"),
            .seed(),
        ],
        presets: [
            EffectPreset("Constellation", ["points": "#FFFFFF", "lines": "#8E9BD6", "background": "#080A1E", "spacing": 220, "signals": 0, "size": 150, "speed": 0.4, "thickness": 1.2]),
            EffectPreset("Neural", ["points": "#FFE3A8", "lines": "#C23DFF", "background": "#160522", "spacing": 110, "reach": 80, "signals": 100, "glow": 120]),
            EffectPreset("White Paper", ["points": "#1F2A44", "lines": "#7C8CB0", "background": "#F4F6FA", "glow": 0, "signals": 0, "thickness": 2]),
            EffectPreset("Over a Clip", ["points": "#FFFFFF", "lines": "#FFFFFF", "background": "#00000000", "depth": 30, "glow": 40]),
        ],
        passes: glowPasses(),
        animated: true,
        shader: kit + glow + """
        static float2 place(float2 id, float t, float seed) {
          float3 h = hash33(float3(id, seed)), e = hash33(float3(id, seed + 40.0)); return id + 0.5 + 0.40 * float2(sin(t * (0.35 + 0.5 * h.z) + h.x * TAU), sin(t * (0.30 + 0.5 * e.z) + e.x * TAU));
        }
        // A line from a to b, all in cells: its strength fades with its length.
        static float2 joint(float2 g, float2 a, float2 b, float far, float half_, float px, float t, float h, float signals) {
          float2 d = b - a; float len = length(d); if (len > far) return 0.0;
          float s = clamp(dot(g - a, d) / max(len * len, 1e-5), 0.0, 1.0), away = length(g - a - d * s), wide = max(half_, 0.5 * px), k = smoothstep(far, far * 0.55, len);
          float line = clamp((wide - away) / px + 0.5, 0.0, 1.0) * (half_ / wide) * k, run = 0.0;
          if (h < signals * 0.55) { float at = fract(t * (0.35 + 0.5 * h) / max(len, 0.3) + h * 17.0), e = (s - at) * len; run = exp(-away * away / (wide * wide * 5.0)) * exp(-e * e * 60.0) * k; }
          return float2(line, run);
        }
        static float3 layer(FX fx, P p, float2 q, float cell, float t, float seed) {
          float2 g = q / cell, id = floor(g), at[9]; float px = 1.0 / (cell * fx.size.y), half_ = 0.5 * p.thickness / (cell * fx.size.y), far = mix(0.35, 1.75, p.reach), seen = 0.0; float3 o = 0.0;
          for (int i = 0; i < 9; i++) at[i] = place(id + float2(i % 3 - 1, i / 3 - 1), t, seed);
          for (int i = 0; i < 12; i++) {
            // From the point in this cell to its eight neighbors, and across the corners.
            const int A[12] = { 4, 4, 4, 4, 4, 4, 4, 4, 1, 3, 1, 5 }, B[12] = { 0, 1, 2, 3, 5, 6, 7, 8, 3, 7, 5, 7 }; int a = A[i], b = B[i];
            float2 n = id * 2.0 + float2(a % 3 + b % 3, a / 3 + b / 3); float2 l = joint(g, at[a], at[b], far, half_, px, t, hash13(float3(n, seed + float(abs(a - b) == 2 || abs(a - b) == 4))), p.signals);
            o.x = max(o.x, l.x); o.y += l.y;
          }
          for (int i = 0; i < 9; i++) {
            float h = hash13(float3(id + float2(i % 3 - 1, i / 3 - 1), seed + 9.0)), r = 0.030 * p.size * (0.5 + 1.1 * h * h), wide = max(r, 0.6 * px);
            seen = max(seen, clamp((wide - length(g - at[i])) / px + 0.5, 0.0, 1.0) * min(r * r / (wide * wide), 1.0));
          }
          o.z = seen; return o;
        }
        float4 draw(FX fx, P p) {
          float2 q = fx.centered(); float cell = p.spacing / fx.size.y, t = fx.time * p.speed, seed = float(p.seed) * 7.0; float4 o = 0.0;
          for (int i = p.depth > 0.0 ? 1 : 0; i >= 0; i--) {
            float k = i == 0 ? 1.0 : 0.55 * p.depth; float2 drift = t * (i == 0 ? float2(0.010, 0.004) : float2(0.005, 0.003)); float3 l = layer(fx, p, q + drift + float(i) * 3.0, cell * (i == 0 ? 1.0 : 0.56), t, seed + float(i) * 50.0);
            o = over(premul(p.lines.rgb, p.lines.a * l.x * k), o); o = over(premul(p.points.rgb, p.points.a * clamp(l.y, 0.0, 1.0) * k), o); o = over(premul(p.points.rgb, p.points.a * l.z * k), o);
          }
          return o;
        }
        float4 show(FX fx, P p) { return over(glowing(fx, 0, p.glow), premul(p.background)); }
        """)

    static let ninetiesShapes = EffectDef(
        "ninetiesShapes", "Nineties Shapes", .generate, kind: .generator,
        about: "Squiggles, triangles, rings and dots strewn over a bright ground, like a nineties sitcom, a school folder or the carpet of an arcade.",
        tags: ["90s", "80s", "memphis", "pattern", "retro", "geometric", "squiggle", "arcade", "carpet", "bowling", "sitcom", "fun", "colorful", "pop", "background", "90s background"],
        params: [
            .px("spacing", "Spacing", 215, 40...1200, "From shape to shape", slider: 90...500),
            .percent("size", "Size", 100, 20...200, "How large the shapes are", slider: 40...160),
            .percent("amount", "Amount", 88, 0...100, "How many places have a shape"),
            .number("speed", "Speed", 1, 0...10, .times, "How fast they drift and turn; 0 stands still", slider: 0...4),
            .percent("shadow", "Shadow", 80, 0...100, "A hard dark copy beside each shape, as in print"),
            .percent("crumbs", "Crumbs", 70, 0...100, "Small dashes and dots in between"),
            .seed(),
            .color("color1", "Color 1", "#FF4F79", "One of the four colors the shapes come in").in("Colors"),
            .color("color2", "Color 2", "#FFD23F", "One of the four colors the shapes come in").in("Colors"),
            .color("color3", "Color 3", "#1FC8B4", "One of the four colors the shapes come in").in("Colors"),
            .color("color4", "Color 4", "#6B4DE6", "One of the four colors the shapes come in").in("Colors"),
            .color("line", "Dark", "#1D1836", "Shadows and crumbs").in("Colors"),
            .color("background", "Background", "#FDEFE3", "The ground; clear it to strew them over a clip").in("Colors"),
        ],
        presets: [
            EffectPreset("Arcade Carpet", ["background": "#100B26", "line": "#3A2C7A", "color1": "#FF3DCB", "color2": "#F4FF3D", "color3": "#2EF2FF", "color4": "#7C4DFF", "spacing": 150, "shadow": 0]),
            EffectPreset("Mint Diner", ["background": "#BFF0E2", "color1": "#FF7F6B", "color2": "#FFFFFF", "color3": "#FFB3CC", "color4": "#2E6F8E", "line": "#1F3E52"]),
            EffectPreset("School Folder", ["background": "#FFFFFF", "color1": "#E93434", "color2": "#FFC900", "color3": "#1C8CE0", "color4": "#19A65B", "line": "#111111", "spacing": 260]),
            EffectPreset("Lilac Dream", ["background": "#E9DDFF", "color1": "#FF9DD6", "color2": "#FFF3B8", "color3": "#9EE7F5", "color4": "#A98BFF", "line": "#7E63C9", "shadow": 40, "speed": 0.5]),
        ],
        animated: true,
        shader: kit + """
        // Distance to a line `thick` wide that swings `n` times over the length 2, round or with corners.
        static float swing(float2 q, float n, float high, float thick, bool corners) {
          float x = clamp(q.x, -1.0, 1.0), y, slope;
          if (corners) { float a = x * n * 0.5 + 0.25, f = fract(a); y = high * (4.0 * abs(f - 0.5) - 1.0); slope = high * 2.0 * n; }
          else { y = high * sin(x * n * PI); slope = high * n * PI * cos(x * n * PI); }
          return length(float2(max(abs(q.x) - 1.0, 0.0), (q.y - y) / sqrt(1.0 + slope * slope * (corners ? 1.0 : 0.85)))) - thick;
        }
        static float form(float2 q, int kind) {
          switch (kind) {
            case 0: return swing(q, 3.0, 0.24, 0.115, false);
            case 1: return swing(q, 4.0, 0.22, 0.10, true);
            case 2: { q.y -= 0.18; float2 a = float2(abs(q.x), q.y); return abs(max(dot(a, float2(0.866, -0.5)), a.y) - 0.42) - 0.085; }
            case 3: return abs(length(q) - 0.56) - 0.13;
            case 4: { q.y -= 0.18; float2 a = float2(abs(q.x), q.y); return max(dot(a, float2(0.866, -0.5)), a.y) - 0.48; }
            case 5: return max(length(q - float2(0.0, 0.3)) - 0.78, q.y - 0.3);
            case 6: { float2 a = abs(q); return min(max(a.x - 0.62, a.y - 0.17), max(a.x - 0.17, a.y - 0.62)); }
            case 7: return max(length(q) - 0.74, 0.115 - abs(fract(q.y * 3.1 + 0.5) - 0.5) / 3.1 * 1.0);
            default: { float2 g = (fract(q * 2.6) - 0.5) / 2.6, i = floor(q * 2.6); return length(g) - 0.085 + step(1.75, length(i + 0.5)) * 9.0; }
          }
        }
        float4 effect(FX fx, P p) {
          float cell = p.spacing / fx.size.y, t = fx.time * p.speed; float2 q = fx.centered() + t * float2(0.012, 0.007) + float(p.seed) * 3.7, g = q / cell, id = floor(g);
          float px = 1.0 / (cell * fx.size.y); float4 o = premul(p.background), ink[4] = { p.color1, p.color2, p.color3, p.color4 };
          if (p.crumbs > 0.0) {
            float2 s = g * 2.7 + 0.37, n = floor(s); float3 h = hash33(float3(n, 3.0)); float2 e = turn(s - n - 0.5 - (h.xy - 0.5) * 0.5, h.z * 9.0); float small = px * 2.7;
            float d = h.z < 0.5 ? sdBox(e, float2(0.15, 0.030), 0.03) : length(e) - 0.050; if (h.x < p.crumbs * 0.75) { float4 c = h.y < 0.62 ? p.line : ink[int(h.z * 3.999)]; o = over(premul(c) * clamp(0.5 - d / small, 0.0, 1.0), o); }
          }
          for (int i = 0; i < 9; i++) {
            float2 n = id + float2(i % 3 - 1, i / 3 - 1); float3 h = hash33(float3(n, 11.0)), e = hash33(float3(n, 29.0)); if (e.z > p.amount) continue;
            // Every second row is shifted by half, so that the shapes lie loosely.
            float2 at = n + 0.5 + float2(fmod(abs(n.y), 2.0) * 0.5 - 0.25, 0.0) + (h.xy - 0.5) * 0.26 + 0.03 * float2(sin(t * 0.7 + e.x * TAU), cos(t * 0.6 + e.y * TAU));
            float size = 0.36 * p.size * (0.75 + 0.5 * e.x), a = (h.z - 0.5) * TAU + 0.16 * sin(t * (0.5 + 0.4 * e.y) + h.x * TAU) + t * 0.12 * (e.y - 0.5), unit = px / size;
            // All kinds come up equally often, and neighbors differ in kind and color.
            int k = int(fmod(n.x * 4.0 + n.y * 7.0 + floor(h.x * 2.0) * 3.0 + 900.0, 9.0)), c = int(fmod(n.x + n.y * 2.0 + floor(e.y * 1.6) + 400.0, 4.0)); float2 r = (g - at) / size; if (dot(r, r) > 2.6) continue;
            float d = form(turn(r, a), k), low = form(turn(r - 0.115, a), k); o = over(premul(p.line) * clamp(0.5 - low / unit, 0.0, 1.0) * p.shadow, o); o = over(premul(ink[c]) * clamp(0.5 - d / unit, 0.0, 1.0), o);
          }
          return o;
        }
        """)
}
