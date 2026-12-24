import EditCore

/// Soft backgrounds with depth: lava, cloth, smoke, shapes, bubbles, paper, and the snow of an empty channel.
extension GenerateEffects {
    static let lavaLamp = EffectDef(
        "lavaLamp", "Lava Lamp", .generate, kind: .generator,
        about: "Warm glowing blobs that rise, melt together and sink again like wax in a lamp, for a slow retro backdrop.",
        tags: ["metaballs", "blobs", "70s", "retro", "goo", "liquid", "wax", "background", "groovy"],
        params: [
            .percent("amount", "Amount", 60, 5...100, "How many blobs"),
            .percent("size", "Size", 100, 30...250, "How large they are"),
            .number("speed", "Speed", 1, 0...10, .times, "0 stands still", slider: 0...4),
            .percent("glow", "Glow", 70, 0...200, "Light the blobs give off"),
            .color("hot", "Wax, Lit", "#FFC94A", "Near the lamp at the bottom"),
            .color("wax", "Wax", "#F0305A", "Farther up"),
            .color("light", "Liquid, Lit", "#7A2BB8", "Near the lamp at the bottom"),
            .color("dark", "Liquid", "#1B0A3A", "Farther up, where less light gets"),
            .seed(),
        ],
        presets: [
            EffectPreset("Lime", ["hot": "#F2FF7A", "wax": "#3CC94E", "light": "#1D6F7D", "dark": "#06222E"]),
            EffectPreset("Ocean", ["hot": "#B9F6FF", "wax": "#1E8BFF", "light": "#1B3FA8", "dark": "#050E30"]),
            EffectPreset("Milk", ["hot": "#FFFFFF", "wax": "#FFD3DE", "light": "#FF8FB0", "dark": "#C2487A", "glow": 40]),
            EffectPreset("Giant Drops", ["size": 190, "amount": 35, "speed": 0.7]),
        ],
        animated: true,
        shader: kit + """
        // Drops of wax add up to one field, solid where it is above 1. s collects the field, its mean radius and its slope.
        static void drop(thread float4& s, float2 q, float2 at, float2 stretch, float r) {
          float2 d = (q - at) * stretch; float e = r * r / (dot(d, d) + 0.001 * r * r); s += float4(e, e * r, -2.0 * e * e / (r * r) * d * stretch);
        }
        static float4 wax(float2 q, float t, float wide, P p) {
          // Large drops and narrow frames need fewer, or all of it melts into one.
          float4 s = float4(0.0); int n = int(ceil((3.0 + p.amount * 15.0) * clamp(wide / 1.78, 0.45, 1.5) / max(1.0, p.size))); float seed = float(p.seed);
          for (int i = 0; i < n; i++) {
            float3 h = hash31(float(i) * 1.93 + seed * 5.7 + 2.0), k = hash31(float(i) * 3.11 + seed * 2.3 + 40.0);
            // Up fast while warm, a rest at the top, slowly down again: a sine bent by another one. Long while it moves, wide while it rests.
            float a = t * (0.16 + 0.13 * h.y) + k.x * TAU; a += 0.45 * sin(a);
            float2 at = float2((h.x - 0.5) * wide * 1.08 + 0.05 * sin(t * (0.21 + 0.1 * k.z) + h.z * 9.0), -sin(a) * (0.40 + 0.25 * k.y));
            float long_ = sqrt(1.0 + 0.30 * cos(a) * (1.0 + 0.45 * cos(a)));
            drop(s, q, at, float2(long_, 1.0 / long_), p.size * mix(0.045, 0.135, h.z * h.z * 0.8 + 0.2 * k.z));
          }
          // Pools at the top and at the lamp.
          float wave = 0.015 * sin(q.x * 5.0 + t * 0.3) + 0.010 * sin(q.x * 9.0 - t * 0.41);
          drop(s, q, float2(0.0, 0.53 + wave), float2(0.03, 1.0), 0.075 * sqrt(p.size));
          drop(s, q, float2(0.0, -0.54 + wave), float2(0.03, 1.0), 0.060 * sqrt(p.size));
          return s;
        }
        float4 effect(FX fx, P p) {
          float zoom = min(1.0, max(fx.aspect, 0.62)); float2 q = float2(fx.centered().x / zoom, fx.uv.y - 0.5); float t = fx.time * p.speed + 20.0;
          float4 s = wax(q, t, fx.aspect / zoom, p);
          float f = s.x, down = q.y + 0.5, solid = clamp((f - 1.0) / max(length(s.zw * float2(1.0 / zoom, 1.0)) / fx.size.y, 1e-4) + 0.5, 0.0, 1.0);
          float3 hot = toLinear(p.hot.rgb), cold = toLinear(p.wax.rgb), liquid = mix(toLinear(p.dark.rgb), toLinear(p.light.rgb),
              pow(clamp(down, 0.0, 1.0), 1.6)) * (0.75 + 0.35 * exp(-q.x * q.x * 2.0));
          // Light from the wax seeps into the liquid around it.
          float near = clamp(f, 0.0, 1.0); liquid += mix(cold, hot, down * down * 0.6) * (pow(near, 3.0) * 0.50 + near * 0.06) * p.glow;
          // For one drop this slope is exactly that of a ball; where drops melt together it stays smooth.
          float2 lean = -s.zw * (s.y / f) / (2.0 * f * f); lean *= min(1.0, 1.0 / max(length(lean), 1e-4));
          float3 n = float3(lean, sqrt(max(1.0 - dot(lean, lean), 0.0)));
          float under = 0.5 + 0.5 * n.y, heat = clamp(down * down * 0.55 + smoothstep(0.1, 1.0, under) * 0.70 - 0.08, 0.0, 1.0);
          float3 c = mix(cold * 0.60, hot * 1.1, heat) * (0.55 + 0.62 * under);
          c += cold * pow(1.0 - n.z, 2.5) * 0.45 * p.glow + mix(cold, float3(1.0), 0.55)
              * (pow(max(dot(n, normalize(float3(-0.42, -0.60, 0.68))), 0.0), 28.0) * 0.38
              + pow(max(dot(n, normalize(float3(0.55, -0.35, 0.60))), 0.0), 60.0) * 0.12);
          float3 o = mix(liquid, c, solid); o = select(o, 1.0 - 0.35 * exp(-(o - 0.65) / 0.35), o > 0.65);
          return float4(toGamma(o), 1.0);
        }
        """)

    static let silk = EffectDef(
        "silk", "Silk", .generate, kind: .generator,
        about: "Folds of shining satin that flow slowly across the frame, an elegant backdrop for titles, jewelry and invitations.",
        tags: ["cloth", "fabric", "satin", "drapes", "luxury", "elegant", "waves", "background", "wedding"],
        params: [
            .percent("folds", "Folds", 55, 0...100, "How deep and sharp they are"),
            .percent("size", "Size", 100, 25...400, "How wide the folds are"),
            .percent("sheen", "Sheen", 70, 0...150, "How strongly the cloth shines"),
            .number("speed", "Speed", 1, 0...10, .times, "0 stands still", slider: 0...4),
            .angle("angle", "Angle", -28, "Which way the folds run"),
            .color("color", "Cloth", "#B3123E", "The satin itself"),
            .color("shine", "Shine", "#FFC9C2", "The color of the highlights").when("sheen", over: 0),
            .seed(),
        ],
        presets: [
            EffectPreset("Champagne", ["color": "#C9A77C", "shine": "#FFF4DC", "folds": 45]),
            EffectPreset("Midnight", ["color": "#131B4A", "shine": "#8FB2FF", "sheen": 95]),
            EffectPreset("Pearl White", ["color": "#D9D6DA", "shine": "#FFFFFF", "folds": 40, "size": 140, "sheen": 60]),
            EffectPreset("Emerald", ["color": "#04604A", "shine": "#9BFFD8", "angle": 35, "folds": 70]),
            EffectPreset("Black Satin", ["color": "#101013", "shine": "#C9CFDA", "sheen": 110]),
        ],
        animated: true,
        shader: kit + """
        // The height of the cloth: long folds that bend, merge and get pinched, and finer creases running along them.
        static float cloth(float2 q, float t, float folds) {
          float2 w = q + 0.38 * float2(snoise(float3(q * float2(0.35, 0.8), t * 0.10)), snoise(float3(q * float2(0.4, 0.7) + 9.0, t * 0.10)));
          float a = w.y * 2.6 + 1.3 * snoise(float3(w * float2(0.32, 0.55) + 3.0, t * 0.07)), h = sin(a * 1.9 + t * 0.12),
              b = sin(a * 3.7 - w.x * 0.8 + 2.0 * snoise(float3(w * float2(0.3, 0.9), t * 0.08 + 7.0)));
          float pinch = 1.0 - sqrt(h * h + 0.012), crease = 1.0 - sqrt(b * b + 0.02);
          return 0.55 * h + mix(0.12, 0.55, folds) * pinch * 0.8 + (0.10 + 0.34 * folds) * (0.6 * b + 0.5 * crease) * (0.6 + 0.4 * h)
              + 0.05 * folds * snoise(float3(w * float2(1.2, 5.0), t * 0.1));
        }
        float4 effect(FX fx, P p) {
          float t = fx.time * p.speed; float2 q = turn(fx.centered(), -p.angle) / p.size * 1.15 + float(p.seed) * float2(3.7, 1.9); float e = 0.006;
          float h = cloth(q, t, p.folds); float2 g = float2(cloth(q + float2(e, 0), t, p.folds), cloth(q + float2(0, e), t, p.folds)) - h;
          g = turn(g / e, p.angle);
          float3 n = normalize(float3(-g * (0.16 + 0.20 * p.folds), 1.0)), key = normalize(float3(-0.45, -0.65, 0.62)),
              fill = normalize(float3(0.7, 0.35, 0.5)), v = float3(0.0, 0.0, 1.0);
          float3 base = toLinear(p.color.rgb), shine = toLinear(p.shine.rgb);
          // Satin: dark where it turns away, a broad soft gleam and a narrow bright one inside it.
          float lit = max(dot(n, key), 0.0), low = max(dot(n, fill), 0.0), gleam = max(dot(n, normalize(key + v)), 0.0), edge_ = 1.0 - n.z;
          float3 c = base * (0.10 + 0.95 * lit * lit + 0.18 * low); c *= 0.72 + 0.28 * smoothstep(-0.9, 0.8, h);
          c += (base * 0.65 + shine * 0.35) * pow(gleam, 9.0) * 0.55 * p.sheen + shine * pow(gleam, 60.0) * 0.75 * p.sheen
              + (base + shine * 0.12) * pow(max(dot(n, normalize(fill + v)), 0.0), 26.0) * 0.22 * p.sheen + base * edge_ * edge_ * 0.6;
          c = select(c, 1.0 - 0.4 * exp(-(c - 0.6) / 0.4), c > 0.6);
          // A trace of the weave.
          float2 x = turn(fx.pos / max(fx.px, 0.5), 0.6); c *= 1.0 + 0.025 * (hash12(floor(x * float2(0.25, 1.0))) - 0.5);
          return float4(toGamma(c), 1.0);
        }
        """)

    static let smokeBackdrop = EffectDef(
        "smokeBackdrop", "Studio Smoke", .generate, kind: .generator,
        about: "Slow wisps of smoke in front of a soft light on a dark set, the classic backdrop for reveals, logos and product shots.",
        tags: ["fog", "haze", "dark", "studio", "backlight", "mist", "reveal", "product", "background"],
        params: [
            .percent("amount", "Amount", 65, 0...100, "How dense the smoke is"),
            .percent("size", "Size", 100, 25...400, "How large the swirls are"),
            .number("speed", "Speed", 1, 0...10, .times, "0 stands still", slider: 0...4),
            .spot("light", "Light", 50, 42, "Where the lamp behind the smoke is"),
            .percent("spread", "Light Size", 100, 20...400, "How far the light reaches"),
            .color("color", "Light Color", "#8FB4FF", "Close to the lamp"),
            .color("edge", "Outer Color", "#7A3BD6", "Where the light fades"),
            .color("background", "Background", "#05060B", "The dark around the light"),
            .seed(),
        ],
        presets: [
            EffectPreset("Ember", ["color": "#FFB36B", "edge": "#B0261E", "background": "#0A0404", "light": .point(Vec2(50, 80))]),
            EffectPreset("Stage Teal", ["color": "#B8FFF0", "edge": "#0A8F9E", "background": "#020A0D", "light": .point(Vec2(24, 20)), "spread": 150]),
            EffectPreset("White Studio", ["color": "#FFFFFF", "edge": "#8A8F99", "background": "#0B0C0E", "amount": 50]),
            EffectPreset("Thick", ["amount": 100, "size": 160, "spread": 190, "color": "#FF9AD0", "edge": "#3B3BD6"]),
        ],
        passes: [.run("smoke", scale: 0.5), .run("light_")],
        animated: true,
        shader: kit + """
        // Air that turns in eddies: the slope of a noise, turned by a quarter, never piles up.
        static float2 swirl(float2 q, float t) {
          const float e = 0.03; float n = snoise(float3(q, t));
          return float2(snoise(float3(q + float2(0.0, e), t)) - n, n - snoise(float3(q + float2(e, 0.0), t))) / e;
        }
        // Layers of noise from size 1/f down; those finer than a pixel fade out.
        static float layers(float2 q, float f, float k, int n, float t, float pixel) {
          float s = 0.0;
          for (int i = 0; i < n; i++) { s += k * snoise(float3(q * f + 3.0 * f, t * f)) * clamp(1.5 - 4.5 * f * pixel, 0.0, 1.0); f *= 2.07; k *= 0.51; }
          return s;
        }
        // Smoke follows the air. Going back along its way finds where it came from; that stretches soft puffs into threads.
        static float puffs(float2 q, float t) {
          float2 a = q; for (int i = 0; i < 9; i++) a -= swirl(a * 0.8, t * 0.050) * 0.050 + swirl(a * 1.9 + 5.0, t * 0.085 + 3.0) * 0.015;
          float2 wide = max(abs(dfdx(a)), abs(dfdy(a))); float pixel = max(wide.x, wide.y); a.y += t * 0.045;
          return (0.54 + 0.62 * layers(a, 1.15, 0.5, 3, t * 0.04, pixel)) * (0.875 + 1.05 * layers(a, 2.6, 0.30, 5, t * 0.05, pixel));
        }
        float4 smoke(FX fx, P p) {
          float2 q = fx.centered() / p.size + float(p.seed) * 7.7, to = fx.centered(p.light), sum = 0.0; float t = fx.time * p.speed;
          float veil = 0.5 + 0.5 * sfbm(float3(q * 0.8 + float2(40.0, t * 0.03), t * 0.05), 3);
          // The threads would break into beads in a small picture, which has time for four looks into each pixel.
          int n = fx.size.y < 541.0 ? 4 : 1; to = to / max(length(to), 0.1) * 0.05;
          for (int i = 0; i < n; i++) {
            float2 at = q + (n == 1 ? float2(0.0) : (float2(i & 1, i >> 1) - 0.5) / fx.size.y / p.size); sum += float2(puffs(at, t), puffs(at - to, t));
          }
          return float4(sum / float(n), veil, 1.0);
        }
        float4 light_(FX fx, P p) {
          float3 m = fx.pass(0, fx.uv).rgb; float2 q = fx.centered(p.light) / p.spread; float r = length(q);
          float d = smoothstep(0.80 - p.amount * 0.80, 1.45 - p.amount * 0.62, m.x), rim = clamp((m.x - m.y) * 1.6 + 0.5, 0.0, 1.3),
              veil = m.z * m.z * p.amount;
          float3 in_ = toLinear(p.color.rgb), out = toLinear(p.edge.rgb), back = toLinear(p.background.rgb);
          // A small bright core and a wide glow; smoke in front of them shines through, thick smoke most of all.
          float core = exp(-r * r * 11.0), wide = exp(-r * 2.9); float3 lamp = mix(out, in_, clamp(core * 1.2 + wide * 0.30, 0.0, 1.0));
          float3 c = back + lamp * (core * 0.10 + wide * 0.05) + lamp * veil * (core * 0.35 + wide * 0.22)
              + lamp * d * (core * 1.25 + wide * 0.55) * (0.30 + 1.0 * rim);
          return float4(toGamma(1.0 - exp(-c * 1.35)), 1.0);
        }
        """)

    static let blobs = EffectDef(
        "blobs", "Soft Shapes", .generate, kind: .generator,
        about: "Rounded shapes in flat colors that float and slowly change form, a friendly modern backdrop that leaves the middle free for titles.",
        tags: ["organic", "flat", "modern", "design", "abstract", "memphis", "paper", "corporate", "background", "liquid"],
        params: [
            .percent("amount", "Amount", 60, 0...100, "How many shapes"),
            .percent("size", "Size", 100, 25...250, "How large the shapes are"),
            .percent("wobble", "Wobble", 60, 0...150, "How far they are from a circle"),
            .number("speed", "Speed", 1, 0...10, .times, "0 stands still", slider: 0...4),
            .percent("shadow", "Shadow", 35, 0...100, "Lifts the shapes off the background like cut paper"),
            .percent("details", "Lines and Dots", 70, 0...100, "Fine outlines and fields of dots"),
            .seed(),
            .color("color1", "Color 1", "#FF6B5E", "One of the four colors the shapes come in").in("Colors"),
            .color("color2", "Color 2", "#FFC145", "One of the four colors the shapes come in").in("Colors"),
            .color("color3", "Color 3", "#2BB3A3", "One of the four colors the shapes come in").in("Colors"),
            .color("color4", "Color 4", "#5B5BD6", "One of the four colors the shapes come in").in("Colors"),
            .color("background", "Background", "#FFF4E6", "The ground behind the shapes; clear it to float them over a clip").in("Colors"),
        ],
        presets: [
            EffectPreset("Night", ["background": "#161433", "color1": "#7C4DFF", "color2": "#FF4F9A", "color3": "#22D3EE", "color4": "#3B2FA8", "shadow": 60]),
            EffectPreset("Sage", ["background": "#F3F1E7", "color1": "#8FA888", "color2": "#D9C6A3", "color3": "#C58B6B", "color4": "#5F7A6B", "details": 40]),
            EffectPreset("Bubblegum", ["background": "#FFE3F1", "color1": "#FF7EB6", "color2": "#FFFFFF", "color3": "#9AD8FF", "color4": "#C9A7FF", "wobble": 30]),
            EffectPreset("Paper Cut", ["background": "#0E5C8C", "color1": "#1478A6", "color2": "#33A3C7", "color3": "#7FD0DF", "color4": "#D8F3F1",
                "shadow": 100, "size": 165, "details": 0]),
        ],
        animated: true,
        shader: kit + """
        // A circle whose edge swells and shrinks in a few slow waves. Returns the distance to it, about right near the edge.
        static float shape(float2 q, float r, float wobble, float3 h, float t) {
          float a = atan2(q.y, q.x), w = 0.0, slope = 0.0, l = length(q);
          for (int k = 2; k < 6; k++) {
            float f = float(k), size = 0.17 / (f - 0.6), ph = h.x * 40.0 * f + h.y * 17.0 + t * (0.32 + 0.11 * f) * (k % 2 == 0 ? 1.0 : -1.0);
            w += size * sin(a * f + ph); slope += size * f * cos(a * f + ph);
          }
          float edge_ = r * (1.0 + wobble * w); return (l - edge_) / sqrt(1.0 + pow(r * wobble * slope / max(l, r * 0.3), 2.0));
        }
        float4 effect(FX fx, P p) {
          float2 q = fx.centered(); float t = fx.time * p.speed, unit = 1.0 / fx.size.y, wide = max(fx.aspect, 0.62), px = 1.0 / 1080.0;
          float4 c = premul(p.background), ink[4] = { p.color1, p.color2, p.color3, p.color4 };
          int n = int(round(p.amount * 15.0));
          for (int i = 0; i < n; i++) {
            float3 h = hash31(float(i) * 2.17 + float(p.seed) * 9.1 + 3.0), k = hash31(float(i) * 1.37 + float(p.seed) * 4.3 + 60.0);
            // Around the frame, large ones over the border and small ones farther in.
            float r = mix(0.30, 0.045, sqrt(h.x)) * (0.8 + 0.4 * k.z), way = (float(i) * 0.381966 + 0.07 * h.y + float(p.seed) * 0.13) * TAU,
                in_ = mix(1.02, 0.62, h.x) + 0.10 * (k.x - 0.5);
            float2 at = float2(cos(way), sin(way)); at /= pow(pow(abs(at.x), 5.0) + pow(abs(at.y), 5.0), 0.2); at *= float2(0.5 * fx.aspect, 0.5) * in_;
            at += 0.022 * float2(sin(t * (0.23 + 0.2 * h.z) + k.y * 9.0), cos(t * (0.19 + 0.2 * k.x) + h.z * 9.0)); r *= p.size * min(wide, 1.2) * 0.95;
            float2 d = q - at; float e = shape(d, r, p.wobble, h, t); float4 a = ink[i % 4], b = ink[(i + 1) % 4];
            float cast = shape(d - float2(0.004, 0.013) * (0.6 + 2.0 * r), r, p.wobble, h, t), soft = 0.010 + 0.09 * r;
            float dark = p.shadow * 0.42 * smoothstep(soft, -soft, cast) * a.a; c = float4(c.rgb * (1.0 - dark), c.a + (1.0 - c.a) * dark);
            // A slight turn of the hue across a shape keeps large ones from looking dead.
            float3 fill = hueShift(a.rgb, -0.32 * clamp(0.5 + dot(d, float2(-0.5, -0.8)) / max(r, 1e-3) * 0.6, 0.0, 1.0));
            c = over(premul(fill, a.a * edge(e / unit)), c);
            // Every third one has an outline beside it, others a field of dots.
            if (p.details > 0.0 && i % 3 == 1) {
              float line = shape(d - 0.16 * r * float2(cos(h.z * TAU), sin(h.z * TAU)), r * 1.06, p.wobble, h, t + 0.6), w = max(2.6 * px, unit);
              c = over(premul(b.rgb, b.a * p.details * clamp((w * 0.5 - abs(line)) / unit + 0.5, 0.0, 1.0)), c);
            }
            if (p.details > 0.0 && i % 3 == 2) {
              float2 s = (q - at * 0.80) / 0.021, g = fract(turn(s, 0.5)) - 0.5, id = turn(s, 0.5) - g; float reach = smoothstep(4.6, 3.6, length(id));
              c = over(premul(b.rgb, b.a * p.details * reach * clamp((0.15 - length(g)) * 0.021 / unit + 0.5, 0.0, 1.0)), c);
            }
          }
          return c;
        }
        """)

    static let bubblesY2K = EffectDef(
        "bubblesY2K", "Glass Bubbles", .generate, kind: .generator,
        about: "Glossy see-through bubbles, thin rings and sparkles rising over a shining gradient, the look of early 2000s wallpapers and music shows.",
        tags: ["y2k", "2000s", "aqua", "gloss", "glossy", "spheres", "web 2.0", "aero", "shiny", "background", "water"],
        params: [
            .percent("amount", "Amount", 60, 0...100, "How many bubbles"),
            .percent("size", "Size", 100, 30...250, "How large the bubbles are"),
            .number("speed", "Speed", 1, 0...10, .times, "0 stands still", slider: 0...4),
            .percent("gloss", "Gloss", 100, 0...150, "Reflections on the glass"),
            .percent("rings", "Rings", 60, 0...100, "Thin bright rings among the bubbles; 0 has none"),
            .percent("sparkle", "Sparkles", 60, 0...150, "Little stars that flash up; 0 has none"),
            .color("top", "Background Top", "#0A5BD8", "At the upper edge of the frame"),
            .color("bottom", "Background Bottom", "#7FF0FF", "At the lower edge of the frame"),
            .color("tint", "Glass", "#BDF4FF", "The color of the bubbles"),
            .seed(),
        ],
        presets: [
            EffectPreset("Pink Pop", ["top": "#FF3D9A", "bottom": "#FFD0EC", "tint": "#FFE1F2"]),
            EffectPreset("Lime Fizz", ["top": "#1F9E2C", "bottom": "#E9FF7A", "tint": "#F2FFC2", "amount": 80]),
            EffectPreset("Chrome Lilac", ["top": "#5A4BC4", "bottom": "#E6DCFF", "tint": "#FFFFFF", "rings": 100, "sparkle": 120]),
            EffectPreset("Tangerine", ["top": "#FF6A00", "bottom": "#FFE66B", "tint": "#FFF1C9", "size": 140, "amount": 45]),
        ],
        animated: true,
        shader: kit + """
        // One ball of glass, q in units of its radius: clear in the middle, tinted toward the rim, a window on top and light gathered at the bottom.
        static float4 glass(float2 q, float unit, float3 tint, float3 deep, float gloss, float blurry) {
          float r = length(q), body = smoothstep(1.0 + blurry, 1.0 - blurry - unit, r); if (r > 1.0 + blurry) return float4(0.0);
          float z = sqrt(max(1.0 - r * r, 0.0)), rim = pow(clamp(1.0 - z, 0.0, 1.0), 2.2), low = smoothstep(-0.1, 1.0, q.y);
          float3 c = mix(deep, tint, 0.35 + 0.65 * low * low); float a = 0.16 + 0.55 * rim + 0.20 * low * low * (1.0 - rim);
          // Light that went through the ball lands inside the far edge.
          float gather = exp(-pow(length(q - float2(0.12, 0.40)) / 0.42, 2.0)); c = mix(c, float3(1.0), gather * 0.55 * min(gloss, 1.0));
          a += gather * 0.30 * gloss;
          // The window: a broad oval that fades downward, and a small hot spot.
          float2 w = (q - float2(-0.06, -0.50)) / float2(0.66, 0.40);
          float s = blurry + 0.05, window = smoothstep(1.0 + s, 1.0 - s, length(w)) * mix(0.10, 0.88, smoothstep(0.75, -1.0, w.y)),
              spot = smoothstep(1.0 + s * 3.0, 0.3, length((turn(q - float2(-0.46, -0.52), 0.8)) / float2(0.13, 0.075)));
          float edge_ = smoothstep(0.90, 0.985, r) * smoothstep(1.02, 0.985, r) * (0.35 + 0.65 * abs(q.y));
          float shine = clamp((window * 0.85 + spot + edge_ * 0.75) * gloss, 0.0, 1.0);
          c = mix(c, float3(1.0), shine); a = max(clamp(a, 0.0, 0.92), shine) * body; return premul(c, a);
        }
        static float star(float2 d, float size) {
          d = abs(d) / size; float r = length(d);
          return (exp(-d.x * 9.0 - d.y * 1.5) + exp(-d.y * 9.0 - d.x * 1.5)) * smoothstep(3.0, 0.0, r) + 0.9 * exp(-r * r * 7.0);
        }
        float4 effect(FX fx, P p) {
          float2 q = fx.centered(); float t = fx.time * p.speed, unit = 1.0 / fx.size.y, seed = float(p.seed) * 13.7;
          // The backdrop: a gradient with a lit corner, slanting beams and broad glossy waves.
          float3 deep = p.top.rgb; float v = clamp(fx.uv.y + 0.10 * sin(fx.uv.x * 3.0 + t * 0.12), 0.0, 1.0);
          float3 c = mixColor(p.top.rgb, p.bottom.rgb, smoothstep(0.0, 1.0, v));
          float2 sun = q - float2(-0.32 * fx.aspect, -0.62);
          float a = atan2(sun.x, sun.y), fan = snoise(float3(a * 5.0, 0.0, t * 0.10)) + 0.6 * snoise(float3(a * 12.0, 4.0, t * 0.14));
          c = blendScreen(c, float3(clamp(0.5 + fan, 0.0, 1.0) * 0.22 * exp(-length(sun) * 1.1) + 0.42 * exp(-dot(sun, sun) * 3.0)));
          for (int i = 0; i < 3; i++) {
            float k = float(i), y = 0.20 + 0.10 * k + (0.07 + 0.03 * k) * sin(q.x * (2.2 - 0.4 * k) + t * (0.20 + 0.07 * k) + k * 2.1 + seed) - q.y;
            float w = smoothstep(-unit, unit, -y); c = mix(c, blendScreen(c, mix(p.bottom.rgb, float3(1.0), 0.4)), w * 0.30 * exp(-max(-y, 0.0) * 9.0));
          }
          // Rings: pairs of thin lines, some of them broken, that slowly grow.
          for (int i = 0; i < 6; i++) {
            float3 h = hash31(float(i) * 3.3 + seed + 5.0); if (h.z > p.rings * 1.1) continue; float2 d = q - float2((h.x - 0.5) * fx.aspect, h.y - 0.5) * 1.05;
            float r = (0.07 + 0.20 * h.z * h.z + 0.012 * sin(t * 0.5 + h.x * 9.0)) * p.size, l = length(d),
                turn_ = atan2(d.y, d.x) + t * (0.15 + 0.2 * h.y) * (i % 2 == 0 ? 1.0 : -1.0);
            float thin = max(0.0022, unit), one = clamp((thin - abs(l - r)) / unit + 0.5, 0.0, 1.0),
                two = clamp((0.010 * p.size - abs(l - r * 0.84)) / unit + 0.5, 0.0, 1.0) * smoothstep(-0.2, 0.3, sin(turn_ * float(1 + i % 3)));
            c = mix(c, float3(1.0), (one * 0.65 + two * 0.28) * (0.55 + 0.45 * sin(turn_ + 1.0)));
          }
          float4 o = float4(c, 1.0);
          // Bubbles in three depths, the far ones small and soft.
          for (int l = 0; l < 3; l++) {
            float cell = (l == 0 ? 0.13 : (l == 1 ? 0.24 : 0.46)) * p.size;
            float2 g = (q + float2(seed + float(l) * 3.1, t * (0.018 + 0.022 * float(l)))) / cell, id = floor(g);
            for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
              float2 i2 = id + float2(x, y); float3 h = hash32(i2 + float(l) * 31.0), k = hash32(i2 + 71.0 + float(l) * 17.0);
              if (h.z > p.amount * 0.95) continue;
              float r = mix(0.12, 0.46, k.x * k.x);
              float2 at = i2 + 0.5 + (h.xy - 0.5) * (1.0 - r) + float2(0.08 * sin(t * (0.5 + k.y) + k.z * TAU), 0.0), d = (g - at) / r;
              float squash = 1.0 + 0.025 * sin(t * (1.1 + k.z) + h.x * 9.0);
              o = over(glass(d * float2(squash, 1.0 / squash), unit / (cell * r), p.tint.rgb, deep, p.gloss, l == 0 ? 0.16 : 0.0) * (l == 0 ? 0.75 : 1.0), o);
            }
          }
          // Sparkles that flash one after another.
          float light = 0.0; float2 g = (q + seed) / 0.21, id = floor(g);
          for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
            float2 i2 = id + float2(x, y); float3 h = hash32(i2 + 9.0);
            float turn_ = t * (0.35 + 0.3 * h.z) + h.x * 5.0, on = fract(turn_), flash = pow(max(sin(on * PI), 0.0), 3.0);
            float2 at = i2 + 0.15 + 0.7 * hash22(i2 + floor(turn_) * 7.0);
            light += star((g - at) * 0.21, 0.040 * (0.4 + h.y)) * flash * step(hash12(i2 + floor(turn_) * 3.0), 0.55);
          }
          o.rgb = o.rgb + (1.0 - o.rgb) * min(light * p.sparkle, 1.0);
          return o;
        }
        """)

    static let tvStatic = EffectDef(
        "tvStatic", "TV Static", .generate, kind: .generator,
        about: "The snow of an old television without a signal, alone or over color bars or a blue screen, for glitches, scares and retro breaks.",
        tags: ["noise", "snow", "no signal", "analog", "broadcast", "color bars", "test card", "blue screen", "retro", "horror"],
        params: [
            .percent("snow", "Snow", 100, 0...100, "How much of the picture is noise"),
            .choice("behind", "Signal", "none", [("none", "None"), ("bars", "Color Bars"), ("blue", "Blue Screen")], "What shows through when the snow gets less"),
            .px("size", "Grain Size", 3, 1...30, "Height of one line of noise", slider: 1...12),
            .percent("color", "Color Noise", 12, 0...100, "Colored specks in the snow"),
            .percent("lines", "Scan Lines", 35, 0...100, "The dark lines of a picture tube"),
            .percent("roll", "Rolling Band", 50, 0...100, "A lighter band wanders through the picture"),
            .percent("shake", "Jitter", 20, 0...100, "Lines slip sideways now and then").when("behind", "bars"),
            .number("rate", "Changes", 30, 1...60, .none, "New patterns per second"),
        ],
        presets: [
            EffectPreset("Color Bars", ["behind": "bars", "snow": 10, "shake": 8]),
            EffectPreset("Blue Screen", ["behind": "blue", "snow": 12, "roll": 80]),
            EffectPreset("Weak Channel", ["behind": "bars", "snow": 62, "shake": 90, "color": 50]),
            EffectPreset("Rainbow Snow", ["color": 100, "size": 4]),
        ],
        animated: true,
        shader: kit + """
        // Noise on one line of the picture: soft along the line, as a tuner that can't change faster would give it.
        static float3 line(float x, float row, float now) {
          float i = floor(x), f = smoothstep(0.0, 1.0, x - i); return mix(hash33(float3(i, row, now)), hash33(float3(i + 1.0, row, now)), f);
        }
        // White, yellow, cyan, green, magenta, red, blue: the bits of 7, 6, 5… switch green, red and blue on.
        static float3 bar(int v) { return float3((v & 2) != 0, (v & 4) != 0, (v & 1) != 0) * 0.75; }
        static float3 card(float2 uv) {
          float x = clamp(uv.x, 0.0, 0.9999) * 7.0, f = smoothstep(0.965, 1.0, fract(x)), w = uv.x * 5.6; int i = int(x), j = min(i + 1, 6);
          const float3 black = 0.04;
          if (uv.y < 0.67) return mix(bar(7 - i), bar(7 - j), f);
          if (uv.y < 0.75) return mix(i % 2 == 0 ? bar(i + 1) : black, j % 2 == 0 ? bar(j + 1) : black, f);
          if (w > 4.0 && w < 4.6) return w < 4.2 ? 0.0 : (w < 4.4 ? 0.04 : 0.09);
          return w < 1.0 ? float3(0.0, 0.13, 0.30) : (w < 2.0 ? float3(1.0) : (w < 3.0 ? float3(0.20, 0.0, 0.42) : black));
        }
        float4 effect(FX fx, P p) {
          float now = floor(fx.time * p.rate) + 3.0, cell = max(p.size, 1.0), row = floor(fx.pos.y / cell);
          float2 uv = fx.uv; float slip = snoise(float3(uv.y * 7.0, now * 0.37, 2.0)), tear = pow(max(snoise(float3(uv.y * 2.3, now * 0.11, 7.0)), 0.0), 3.0);
          float shift = p.shake * (0.0035 * (hash12(float2(row, now)) - 0.5) + 0.010 * slip * abs(slip) + 0.10 * tear * snoise(float3(uv.y * 40.0, now, 1.0)));
          uv.x += shift;
          float3 n = line(fx.pos.x / (cell * 1.35) + hash12(float2(row, now)) * 9.0, row, now),
              wide = line(fx.pos.x / (cell * 4.0) + hash12(float2(row, now + 9.0)) * 9.0, row + 7000.0, now);
          float v = clamp((n.x * 0.72 + wide.x * 0.28 - 0.5) * 2.3 + 0.44, 0.0, 1.0); v = v * v * (3.0 - 2.0 * v);
          // Faint ghosts of a picture that isn't there: slow vertical bars and patches of light.
          float ghost = 0.10 * snoise(float3(fx.uv.x * 6.0 + 3.0 * sin(fx.time * 0.3), 1.0, fx.time * 0.5))
              + 0.12 * snoise(float3(fx.uv.x * 1.6, fx.uv.y * 2.6, fx.time * 0.7));
          v *= 0.86 + ghost;
          float3 tint = (float3(wide.y, wide.z, n.y) - 0.5) * 1.5, snow = v + tint * (0.25 + 0.75 * v) * p.color;
          float3 sig = p.behind == 1 ? card(uv) : (p.behind == 2 ? float3(0.03, 0.08, 0.86) : float3(0.03));
          float k = p.behind == 0 ? p.snow : clamp(p.snow * (1.0 + 0.5 * slip), 0.0, 1.0) * mix(0.75, 1.0, p.snow);
          float3 c = mix(sig, sig * (1.0 - k) + snow * mix(1.0, 0.9, k), k);
          // The band: hum from the mains that is never quite in step with the picture.
          float y = fract(fx.uv.y * 0.8 - fx.time * 0.19), band = smoothstep(0.0, 0.16, y) * smoothstep(0.42, 0.20, y);
          c = c * (1.0 + (0.45 * band - 0.14) * p.roll) + 0.05 * band * p.roll;
          // Too fine to show, the lines leave their average behind.
          float gap = 4.0 * fx.px, lines_ = 0.5 + 0.5 * cos(fx.pos.y / gap * TAU) * smoothstep(1.6, 3.0, gap); c *= 1.0 - p.lines * 0.62 * lines_;
          float2 e = fx.uv * 2.0 - 1.0; c *= 1.0 - 0.11 * dot(e * e, e * e);
          return float4(clamp(c, 0.0, 1.0), 1.0);
        }
        """)

    static let paperTexture = EffectDef(
        "paperTexture", "Paper Backdrop", .generate, kind: .generator,
        about: "A sheet of real-looking paper, fine, brown, rough or crumpled, as a warm base for collages, titles and cut-out animation.",
        tags: ["texture", "kraft", "cardboard", "crumpled", "watercolor", "parchment", "collage", "craft", "stop motion", "background"],
        params: [
            .choice("kind", "Kind", "crumpled", [("fine", "Fine"), ("kraft", "Brown"), ("rough", "Rough"), ("crumpled", "Crumpled")], "Smooth, like packing paper, like watercolor paper, or creased all over"),
            .percent("texture", "Texture", 100, 0...200, "How strongly the surface shows"),
            .percent("size", "Texture Size", 100, 25...400, "How large the fibers and creases are"),
            .choice("fold", "Folds", "none", [("none", "None"), ("half", "Once"), ("quarter", "Twice"), ("eighth", "Three Times")], "Creases of a sheet that was folded"),
            .percent("shade", "Darker Edges", 35, 0...100, "How much darker the paper gets toward the corners"),
            .angle("light", "Light From", -125, "Where the light comes from"),
            .number("change", "Changes", 0, 0...24, .none, "New sheets per second, for a stop-motion look; 0 keeps one", slider: 0...12),
            .color("color", "Paper", "#F1E9D8", "The paper before light and shade"),
            .seed(),
        ],
        presets: [
            EffectPreset("Kraft", ["kind": "kraft", "color": "#C39A6B"]),
            EffectPreset("Watercolor Sheet", ["kind": "rough", "color": "#FAF8F2", "shade": 12]),
            EffectPreset("Old Map", ["kind": "fine", "fold": "eighth", "color": "#DDBB82", "shade": 90, "texture": 160]),
            EffectPreset("Black Card", ["kind": "fine", "color": "#232326", "texture": 150]),
            EffectPreset("Stop Motion", ["kind": "crumpled", "color": "#7FC4D9", "change": 8, "texture": 80]),
        ],
        passes: [.run("relief"), .run("lit")],
        animated: true, still: { $0["change"] == 0 },
        shader: kit + """
        // Crumpled paper is a sheet folded over and over, each time across another line and smaller. Every fold tilts one side up and the other
        // down and mirrors what comes after it, so creases stay straight and meet as in real paper. Returns the slope and how worn the creases are.
        static float3 crumple(float2 q, float seed) {
          float2 s = float2(0.0), row1 = float2(1.0, 0.0), row2 = float2(0.0, 1.0); float gap = 0.55, k = 0.20, worn = 0.0;
          for (int i = 0; i < 11; i++) {
            float2 h = hash21(float(i) * 3.7 + seed); float a = h.x * PI; float2 n = float2(cos(a), sin(a));
            q += 0.30 * gap * noise2(float3(q / gap * 0.55, seed + float(i) * 2.3));
            float d = dot(q, n) / gap + h.y * 7.0, cell = floor(d), f = d - cell, side = fmod(cell, 2.0) == 0.0 ? 1.0 : -1.0, near = min(f, 1.0 - f);
            // Steep at the crease, easing off away from it, then turned back to how the sheet lies.
            float deep = k * (0.35 + 0.95 * hash12(float2(cell, float(i) + seed))) * (0.32 + 1.1 * exp(-near * 7.0));
            s += side * deep * float2(n.x * row1.x + n.y * row2.x, n.x * row1.y + n.y * row2.y); worn += deep * exp(-near * near * gap * gap / 3e-6);
            if (side < 0.0) {
              q -= n * (2.0 * f - 1.0) * gap; float2 r1 = row1 - 2.0 * n.x * (n.x * row1 + n.y * row2), r2 = row2 - 2.0 * n.y * (n.x * row1 + n.y * row2);
              row1 = r1; row2 = r2;
            }
            gap *= 0.79; k *= 0.95;
          }
          return float3(s, worn);
        }
        // Short bent fibers strewn about, one or two in each cell; dark ones count down, pale ones up.
        static float fibers(float2 q, float cell, float thick) {
          float2 g = q / cell, id = floor(g); float s = 0.0;
          for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
            float2 i = id + float2(x, y); float3 h = hash32(i + 5.0), k = hash32(i + 77.0); float2 d = turn(g - i - h.xy, h.z * TAU);
            float len = mix(0.25, 0.85, k.x); d.y += (d.x * d.x * 1.6 - 0.1) * (k.y - 0.5);
            float away = length(float2(max(abs(d.x) - len * 0.5, 0.0), d.y)) * cell;
            s += smoothstep(thick, thick * 0.2, away) * (k.z > 0.45 ? -1.0 : 0.8) * (0.4 + 0.6 * h.x);
          }
          return s;
        }
        static float3 slope(float2 r, float f, int n) {
          float a = fbm(r * f, n); return float3(fbm(r * f + float2(0.4, 0.0), n) - a, fbm(r * f + float2(0.0, 0.4), n) - a, a);
        }
        // xy: the slope of the surface, z: lighter or darker pulp, w: worn creases
        float4 relief(FX fx, P p) {
          float sheet = float(p.seed) * 1.37 + (p.change > 0.0 ? floor(fx.time * p.change) * 5.3 : 0.0);
          float2 q = fx.centered() / p.size + hash21(sheet + 1.0) * 40.0, r = fx.pos / fx.px / p.size + hash21(sheet + 2.0) * 900.0;
          float fine = clamp(fx.px * 1.6, 0.25, 1.0); float3 tooth = slope(r, 0.42, 3) * fine; float2 s = tooth.xy * (p.kind == 0 ? 0.9 : 0.5);
          float pulp = (fbm(r * 0.006, 4) - 0.5) * 0.14, worn = 0.0;
          if (p.kind == 0) pulp += fibers(r, 34.0, 1.1) * 0.022 * fine;
          if (p.kind == 1) {
            pulp += (fibers(r, 19.0, 1.4) * 0.16 + fibers(r + 300.0, 43.0, 2.0) * 0.19) * fine + (fbm(float2(r.x * 0.012, r.y * 0.45), 3) - 0.5) * 0.12 * fine
                + (fbm(r * 0.02, 3) - 0.5) * 0.12;
          }
          if (p.kind == 2) { float3 a = slope(r, 0.115, 2); s += a.xy * 1.25 * clamp(fx.px * 3.0, 0.3, 1.0); pulp += (a.z - 0.5) * 0.05; }
          if (p.kind == 3) { float3 c = crumple(q, sheet); s += c.xy * 0.42; worn = c.z * 1.6; }
          return float4(s, pulp, worn);
        }
        float4 lit(FX fx, P p) {
          float2 e = 0.35 / fx.size;
          float4 m = (fx.prev(fx.uv + e) + fx.prev(fx.uv - e) + fx.prev(fx.uv + float2(e.x, -e.y)) + fx.prev(fx.uv + float2(-e.x, e.y))) * 0.25;
          float sheet = float(p.seed) * 1.37;
          float2 to = float2(cos(p.light), sin(p.light)); float shade = dot(m.xy, to) * -1.0; shade *= shade > 0.0 ? 0.55 : 1.0;
          shade /= 1.0 + 0.9 * abs(shade); float3 base = p.color.rgb;
          // Folds: one side of the crease catches the light, the other loses it, and the ridge is worn pale.
          float2 parts = p.fold == 0 ? float2(1.0) : (p.fold == 1 ? float2(2.0, 1.0) : (p.fold == 2 ? float2(2.0, 2.0) : float2(4.0, 2.0)));
          float ridge = m.w * 0.55;
          for (int i = 0; i < 2; i++) {
            float n = parts[i], along = i == 0 ? fx.uv.y : fx.uv.x, x = fx.uv[i] * n + 0.010 * (vnoise(float2(along * 9.0, sheet)) - 0.5), near = round(x);
            if (near < 0.5 || near > n - 0.5) continue;
            float d = (x - near) / n * (i == 0 ? fx.aspect : 1.0) * 1080.0, up = fmod(near + float(i), 2.0) < 0.5 ? 1.0 : -1.0;
            shade -= 0.16 * up * clamp(d, -1.0, 1.0) * exp(-abs(d) / 70.0) * to[i] + 0.12 * exp(-abs(d + 2.0 * up) / 3.5);
            ridge += exp(-d * d / 4.0) * (0.25 + 0.75 * vnoise(float2(along * 70.0, near * 5.0 + sheet))) * clamp(fx.px * 1.6, 0.35, 1.0);
          }
          float3 c = base * (1.0 + (shade + m.z) * p.texture_) + (shade + m.z) * p.texture_ * 0.07;
          c = mix(c, mix(base, float3(1.0), 0.5), clamp(ridge * 0.45 * min(p.texture_, 1.5), 0.0, 0.8));
          float2 v = fx.uv * 2.0 - 1.0;
          float dark = smoothstep(0.25, 1.75, dot(v, v) * (0.85 + 0.5 * fbm(fx.centered() * 2.2 + sheet, 3)) + pow(max(abs(v.x), abs(v.y)), 14.0) * 0.45);
          c *= mix(float3(1.0), float3(0.62, 0.50, 0.38), dark * p.shade);
          return premul(clamp(c, 0.0, 1.0), p.color.a);
        }
        """)
}
