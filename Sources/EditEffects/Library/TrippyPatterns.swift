import EditCore

/// Colors and patterns that make the eyes swim.
extension TrippyEffects {
    static let hueCycle = EffectDef(
        "hueCycle", "Hue Cycle", .trippy,
        about: "Colors travel around the color wheel, all at once or flowing through light and shadow, across the picture or in rings.",
        tags: ["rainbow", "color shift", "changing colors", "spectrum", "psychedelic", "lsd", "color wheel", "disco", "colorful"],
        params: [
            .number("speed", "Speed", 0.2, -20...20, .none, "Trips around the color wheel per second; 0 stands still", slider: -2...2),
            .choice("by", "Flows Through", "light", [("all", "Everything at Once"), ("light", "Light and Shadow"), ("sweep", "Across the Picture"), ("rings", "Rings"), ("shapes", "Outlines")], "Which way the colors run"),
            .number("spread", "Rainbows", 1.6, -20...20, .none, "How many times all colors fit in from one end to the other", slider: 0...5).when("by", "light", "sweep", "rings", "shapes"),
            .angle("hue", "Start", 0, "Where on the color wheel it starts"),
            .angle("angle", "Direction", 20, "Which way the rainbow lies across the picture").when("by", "sweep"),
            .spot("center", "Center", 50, 50, "The middle of the rings").when("by", "rings"),
            .percent("vivid", "Vividness", 125, 0...300, "100 keeps the picture's own strength of color"),
            .percent("gray", "Color Grays", 45, 0...100, "Gives gray and white parts colors too"),
            .percent("beat", "Beat", 0, 0...100, "Jumps ahead with beat markers and loud sound"),
        ],
        presets: [
            EffectPreset("Whole Wheel", ["by": "all", "speed": 0.25, "gray": 0, "vivid": 110]), EffectPreset("Rainbow Sweep", ["by": "sweep", "spread": 1.2, "gray": 80, "speed": 0.4]),
            EffectPreset("Heat Haze", ["by": "light", "spread": 2.5, "gray": 100, "vivid": 170, "speed": 0.15]), EffectPreset("Ripples", ["by": "rings", "spread": 3, "speed": -0.5, "gray": 60, "beat": 40]),
            EffectPreset("Halo", ["by": "shapes", "spread": 1.5, "gray": 90, "speed": 0.3]),
        ],
        passes: [.blur(scale: 0.5) { _ in 10 }, .blur(scale: 0.25) { _ in 90 }, .run("effect")], animated: true,
        follows: EffectNeed.whenBeat(),
        shader: kit + """
        float4 effect(FX fx, P p) {
          float4 c = fx.src(); float3 l = rgb2oklab(clamp(plain(c), 0.0, 1.0)); float at = 0.0, near = rgb2oklab(plain(fx.pass(0, fx.uv))).x;
          if (p.by == 1) at = near;
          if (p.by == 2) at = dot(fx.centered(), float2(cos(p.angle), sin(p.angle))) / fx.aspect;
          if (p.by == 3) at = -length(fx.centered(p.center));
          if (p.by == 4) at = (near - rgb2oklab(plain(fx.pass(1, fx.uv))).x) * 1.6 + near * 0.25;
          float h = p.hue + TAU * (fx.time * p.speed + p.spread * at + 0.2 * p.beat * hit(fx)), k = length(l.yz);
          // Grays have no hue to turn: they get one, except in the deepest shadows.
          float2 own = turn(l.yz, h) * p.vivid, given = float2(cos(h), sin(h)) * 0.15 * smoothstep(0.0, 0.35, l.x);
          l.yz = own + given * p.gray * smoothstep(0.12, 0.02, k); l.x -= 0.10 * p.gray * smoothstep(0.75, 1.0, l.x) * smoothstep(0.12, 0.02, k);
          return premul(oklab2rgb(l), c.a);
        }
        """)

    static let opArt = EffectDef(
        "opArt", "Op Art", .trippy,
        about: "The picture turns into bold two-color bands that bulge and bend over its forms and never stop moving.",
        tags: ["hypnotic", "optical illusion", "hypnosis", "spiral", "trippy", "stripes", "black and white", "lines", "checkerboard", "sixties", "60s", "bands", "hypnotize"],
        params: [
            .choice("pattern", "Pattern", "lines", [("lines", "Lines"), ("rings", "Rings"), ("spiral", "Spiral"), ("checks", "Checks")], "What the picture is drawn with"),
            .px("size", "Band Width", 30, 4...400, "One dark and one light band together", slider: 10...140),
            .percent("bend", "Bulge", 70, -300...300, "How far the picture's forms push the bands"),
            .percent("shade", "Shade", 75, 0...100, "Bands get thinner in light and thicker in shadow, so the picture shows"),
            .angle("angle", "Angle", 0, "The direction the bands run in"),
            .number("speed", "Speed", 0.8, -30...30, .none, "Bands per second", slider: -4...4),
            .color("dark", "Dark", "#0B0B10", "Color of the dark bands"),
            .color("light", "Light", "#F6F2E8", "Color of the light bands"),
            .percent("color", "Picture Colors", 0, 0...100, "Fills the light bands with the picture's own colors"),
        ],
        presets: [
            EffectPreset("Pulsing Rings", ["pattern": "rings", "size": 44, "bend": 90, "speed": 1.5]), EffectPreset("Rolling Floor", ["pattern": "checks", "size": 50, "bend": 120, "shade": 35, "angle": 45]),
            EffectPreset("Red Fever", ["pattern": "spiral", "dark": "#1C0B8F", "light": "#FF4326", "size": 50, "speed": 2]), EffectPreset("Fine Engraving", ["size": 14, "bend": 60, "shade": 100, "speed": 0.4, "angle": -20]),
            EffectPreset("Neon Stripes", ["size": 36, "color": 100, "shade": 60, "bend": 110, "dark": "#0A0420"]),
        ],
        passes: [.blur(scale: 0.5) { $0["size"] * 0.5 }, .blur(scale: 0.25) { 24 + $0["size"] }, .run("effect")], animated: true,
        shader: kit + """
        // A wave of two flat halves; `share` of it is 1. Soft by one pixel, and plain gray once the bands are finer than that.
        static float band(float x, float share, float w) {
          float d = share * 0.5 - abs(fract(x) - 0.5); return mix(clamp(d / max(w, 1e-4) + 0.5, 0.0, 1.0), share, smoothstep(0.4, 0.9, w));
        }
        float4 effect(FX fx, P p) {
          float4 c = fx.src(), fine = fx.pass(0, fx.uv); float2 q = turn(fx.pos - fx.size * 0.5, -p.angle) / max(p.size * (p.pattern == 3 ? 1.8 : 1.0), 3.0); float r = length(q), t = fx.time * p.speed;
          // The blurred picture is a landscape; bands are drawn on its hills. Roots make the hills in dark pictures as high as in bright
          // ones, and what stands out from its surroundings counts most.
          float wide = sqrt(luma(fx.pass(1, fx.uv).rgb)), near = sqrt(luma(fine.rgb)), high = p.bend * (3.2 * wide + 1.2 * near + 1.6 * (near - wide)), a = atan2(q.y, q.x) / TAU, b = atan2(-q.y, -q.x) / TAU + 0.5;
          float x = p.pattern == 0 || p.pattern == 3 ? q.y - high : r - high, x2 = x; if (p.pattern == 2) { x += a * 3.0; x2 += b * 3.0; }
          float share = mix(0.5, clamp(pow(luma(plain(fine)), 0.75) * 1.05 + 1.2 * (near - wide), 0.08, 0.92), p.shade), w = min(fwidth(x), fwidth(x2));
          float lit = band(x - t, share, w);
          if (p.pattern == 3) { float y = q.x + high, k = mix(0.5, share, 0.6), o = band(y, k, fwidth(y)), v = band(x - t, k, w); lit = v * o + (1.0 - v) * (1.0 - o); }
          float3 light = mix(p.light.rgb, saturateColor(plain(fine), 1.5) * 1.1 + 0.12, p.color);
          return premul(mix(p.dark.rgb, light, lit), c.a);
        }
        """)

    static let moire = EffectDef(
        "moire", "Moiré", .trippy,
        about: "The picture is woven from two sets of fine lines that slide over each other; where they interfere, large shimmering waves run along its shapes.",
        tags: ["interference", "lines", "optical illusion", "shimmer", "silk", "op art", "grating", "weave", "illusion"],
        params: [
            .percent("amount", "Amount", 90, 0...100, "How strong the lines are"),
            .choice("pattern", "Pattern", "rings", [("lines", "Lines"), ("rings", "Rings"), ("rays", "Rays")], "How the lines run"),
            .px("pitch", "Line Spacing", 16, 6...200, "From one line to the next", slider: 8...60),
            .number("cross", "Crossing", 4, -45...45, .none, "How far the two sets are apart: less makes fewer and larger waves", slider: 0...12),
            .percent("follow", "Follow Picture", 70, 0...300, "Light and dark push one set of lines, so the waves run along the picture's shapes"),
            .number("speed", "Speed", 1, -20...20, .times, "How fast the lines slide over each other", slider: -4...4),
            .choice("blend", "Lines Are", "split", [("split", "Halves of the Light"), ("ink", "Ink"), ("light", "Light")], "Halves: each set shows the picture through its own color"),
            .color("first", "First Lines", "#FF2F7E", "Color of one set of lines"),
            .color("second", "Second Lines", "#1CE8EA", "Color of the other set"),
        ],
        presets: [
            EffectPreset("Black Silk", ["blend": "ink", "pattern": "lines", "pitch": 12, "cross": 3, "follow": 90, "first": "#0D0524", "second": "#0D0524"]),
            EffectPreset("Sunset Weave", ["pattern": "lines", "first": "#FF5A1F", "second": "#5B6BFF", "pitch": 22, "cross": 5, "follow": 110]),
            EffectPreset("Laser Net", ["blend": "light", "pitch": 18, "follow": 120, "first": "#FF2BD6", "second": "#21F3FF"]), EffectPreset("Sunburst", ["pattern": "rays", "pitch": 30, "cross": 6, "speed": 0.6, "first": "#FFB300", "second": "#7A2BFF"]),
        ],
        passes: [.blur(scale: 0.5) { 6 + $0["pitch"] * 0.6 }, .run("effect")], animated: true,
        shader: kit + """
        // Where a set of lines is at `q` (in spacings), and how much of that falls on a pixel.
        static float2 set(float2 q, int pattern, float rays) {
          if (pattern == 0) return float2(q.x, fwidth(q.x));
          if (pattern == 1) { float r = length(q); return float2(r, fwidth(r)); }
          float a = atan2(q.y, q.x) / TAU * rays; return float2(a, rays / (TAU * max(length(q), 1e-3)) * fwidth(q.x + q.y) * 0.7);
        }
        static float grate(float2 x, float half_) { float w = max(x.y, 0.02); return mix(clamp((half_ - abs(fract(x.x) - 0.5)) / w + 0.5, 0.0, 1.0), half_ * 2.0, smoothstep(0.35, 0.8, w)); }
        float4 effect(FX fx, P p) {
          float4 c = fx.src(); float3 v = plain(c); float t = fx.time * p.speed, high = luma(plain(fx.prev())), pitch = max(p.pitch, 3.0), rays = round(clamp(1500.0 * fx.px / pitch, 8.0, 300.0)), far_ = p.cross * PI / 180.0;
          float2 q = (fx.pos - fx.size * 0.5) / pitch, away = float2(cos(t * 0.31), sin(t * 0.23)) * far_ * (p.pattern == 1 ? 620.0 : 200.0) * fx.px / pitch;
          float2 a = set(p.pattern == 0 ? turn(q, 0.35 + 0.02 * sin(t * 0.2)) : q - away, p.pattern, rays);
          float2 b = set(p.pattern == 0 ? turn(q, 0.35 + far_ * (1.0 + 0.4 * sin(t * 0.27))) * 1.03 : q + away, p.pattern, rays);
          b.x += p.follow * 2.4 * high + (p.pattern == 1 ? 0.4 : 0.15) * t; b.y += fwidth(p.follow * 2.4 * high);
          // `wave` is 1 where the sets run in step: the large waves that the eye sees from afar.
          float half_ = p.blend == 0 ? 0.25 : (p.blend == 1 ? 0.17 : 0.15), one = grate(a, half_), two = grate(b, half_), wave = 0.5 + 0.5 * cos(TAU * (a.x - b.x));
          if (p.blend == 0) { float3 lit = v * (p.first.rgb * one + p.second.rgb * two) * 1.95 / max(luma(p.first.rgb + p.second.rgb), 0.35); return premul(mix(v, lit / (1.0 + 0.35 * max3(lit.r, lit.g, lit.b)), p.amount), c.a); }
          one *= p.amount; two *= p.amount;
          if (p.blend == 2) return premul(blendScreen(v * (1.0 - 0.88 * p.amount), mix(p.second.rgb, p.first.rgb, wave) * min(one + two, 1.0) * (0.45 + 0.9 * high)), c.a);
          // Ink on the picture, which is lit brighter so that it is as light as before where the lines lie on top of each other.
          v = mix(v, (1.0 - pow(1.0 - clamp(v, 0.0, 1.0), 2.6)) * (0.75 + 0.25 * wave), p.amount);
          return premul(v * mix(float3(1.0), p.first.rgb, one) * mix(float3(1.0), p.second.rgb, two), c.a);
        }
        """)

    static let psychedelicPoster = EffectDef(
        "psychedelicPoster", "Psychedelic Poster", .trippy,
        about: "The picture becomes a concert poster of the late sixties: flat vibrating colors, soft rounded shapes and contour bands that flow around them.",
        tags: ["trippy", "sixties", "60s", "seventies", "70s", "poster", "posterize", "flat", "complementary", "groovy", "hippie", "acid", "festival", "colorful"],
        params: [
            .choice("palette", "Colors", "ballroom", [("ballroom", "Ballroom"), ("acid", "Acid"), ("garden", "Red and Green"), ("ocean", "Electric Blue"), ("sunset", "Orange and Teal")], "The inks of the poster"),
            .integer("levels", "Levels", 5, 2...6, "How many flat colors the picture is made of"),
            .px("round", "Roundness", 16, 2...120, "Melts small details into soft shapes", slider: 4...60),
            .percent("bands", "Bands", 75, 0...100, "Contour lines that flow around the shapes"),
            .px("width", "Band Width", 34, 8...300, "From one contour line to the next", slider: 12...120).when("bands", over: 0),
            .number("speed", "Speed", 1, -20...20, .times, "How fast the bands flow; negative flows inwards", slider: -4...4).when("bands", over: 0),
            .percent("ink", "Outlines", 80, 0...100, "Dark lines between the colors"),
            .angle("hue", "Hue", 0, "Turns all colors around the wheel"),
            .percent("beat", "Beat", 0, 0...100, "Bands jump outwards with beat markers and loud sound"),
        ],
        presets: [
            EffectPreset("Cut Paper", ["bands": 0, "ink": 0, "palette": "sunset", "round": 26]), EffectPreset("Acid Lime", ["palette": "acid", "bands": 100, "width": 24, "speed": 2, "beat": 40]),
            EffectPreset("Garden Party", ["palette": "garden", "levels": 4, "width": 50]), EffectPreset("Moonlit Water", ["palette": "ocean", "levels": 6, "round": 10, "bands": 60]),
        ],
        passes: [.blur(scale: 0.5) { $0["round"] }, .blur(scale: 0.25) { 60 + $0["round"] * 3 }, .run("even", scale: 0.02), .run("effect")], animated: true,
        follows: EffectNeed.whenBeat(),
        shader: kit + """
        static float3 poster(int palette, float i) {
          const float3 all[30] = {
            float3(0.11, 0.03, 0.27), float3(0.44, 0.06, 0.78), float3(0.93, 0.06, 0.36), float3(1.00, 0.40, 0.00), float3(1.00, 0.78, 0.00), float3(1.00, 0.95, 0.78),
            float3(0.06, 0.02, 0.36), float3(0.00, 0.42, 1.00), float3(1.00, 0.06, 0.60), float3(0.45, 0.95, 0.08), float3(0.98, 1.00, 0.10), float3(1.00, 1.00, 0.94),
            float3(0.02, 0.18, 0.16), float3(0.00, 0.55, 0.33), float3(0.96, 0.12, 0.10), float3(1.00, 0.34, 0.46), float3(1.00, 0.70, 0.76), float3(1.00, 0.96, 0.86),
            float3(0.06, 0.00, 0.20), float3(0.21, 0.04, 0.68), float3(0.10, 0.36, 1.00), float3(0.05, 0.82, 0.95), float3(1.00, 0.16, 0.62), float3(1.00, 0.90, 0.96),
            float3(0.04, 0.11, 0.18), float3(0.00, 0.42, 0.46), float3(0.02, 0.70, 0.66), float3(0.98, 0.36, 0.08), float3(1.00, 0.67, 0.16), float3(1.00, 0.94, 0.80) };
          return all[palette * 6 + clamp(int(i), 0, 5)];
        }
        // How much to lift a dark picture or calm a bright one, so that every picture uses all levels; and how much of it is clear (titles, cutouts).
        float4 even(FX fx, P p) { float2 sum = float2(1e-3); for (int k = 0; k < 24; k++) { float4 c = fx.pass(1, (float2(float(k % 6), float(k / 6)) + 0.5) / float2(6.0, 4.0)); sum += float2(luma(c.rgb), c.a); } return float4(mix(0.8, clamp(log(0.42) / log(clamp(sum.x / sum.y, 0.05, 0.9)), 0.4, 1.8), 0.6), smoothstep(0.95, 0.7, sum.y / 24.0), 0.0, 1.0); }
        // Brightness of the melted picture, some pixels away. It melts further where there is no edge, so noise draws no ragged lines.
        static float tone(FX fx, float gamma, float2 off) {
          float2 uv = fx.uv + off * fx.texel(); float fine = luma(plain(fx.pass(0, uv))), soft = luma(plain(fx.pass(1, uv)));
          return smoothstep(0.02, 0.92, pow(mix(soft, fine, smoothstep(0.015, 0.075, abs(fine - soft))), gamma));
        }
        // Color of a level. The darkest and the lightest carry the bands, and all of them in a title, which may have a single color.
        static float3 flat(P p, float level, float n, float wave, float clear) {
          float i = round(level * 5.0 / max(n - 1.0, 1.0)); float3 c = poster(p.palette, i);
          if (level < 0.5) return mix(c, poster(p.palette, 1.0), wave);
          return level > n - 1.5 ? mix(c, poster(p.palette, 4.0), wave) : mix(c, poster(p.palette, i < 2.5 ? i + 2.0 : i - 1.0), wave * clear);
        }
        float4 effect(FX fx, P p) {
          float n = float(p.levels), k = fx.pass(2, float2(0.5)).r, clear = fx.pass(2, float2(0.5)).g, t = fx.time * p.speed, unit = 420.0 * fx.px / p.width;
          // Bands run along the contours of a much softer picture, bent by a slow swell.
          // (Looked at from four places: it was melted at a quarter of the size, and its steps would show in the flattest parts.)
          float2 o = 2.0 * fx.texel(); float4 melted = 0.25 * (fx.pass(1, fx.uv + o) + fx.pass(1, fx.uv - o) + fx.pass(1, fx.uv + float2(o.x, -o.y)) + fx.pass(1, fx.uv + float2(-o.x, o.y)));
          float y = unit * (sqrt(luma(plain(melted))) + 0.6 * fbm(float3(fx.pos / fx.px / 420.0, t * 0.06), 2)) - t * 0.7 - 1.2 * p.beat * hit(fx), v = fwidth(y);
          float wave = clamp((0.25 - abs(fract(y) - 0.5)) / max(v, 0.008 / fx.px) + 0.5, 0.0, 1.0) * p.bands * smoothstep(0.8, 0.3, v);
          // The brightest and the darkest tone as far around as an outline reaches: it is drawn where a step lies between them. (How far away the step is
          // can't be told from the slope alone: a ridge that just doesn't reach it would get a line of its own.)
          float reach = 2.4 * fx.px + 0.2, here = tone(fx, k, 0.0), hi = here, lo = here; float4 g[2];
          for (int i = 0; i < 8; i++) { float v = tone(fx, k, turn(float2(reach, 0.0), float(i) * PI * 0.25)); g[i / 4][i % 4] = v; hi = max(hi, v); lo = min(lo, v); }
          float slope = length(float2(g[0].x - g[1].x, g[0].z - g[1].z)) * n / (2.0 * reach), w = max(slope, 0.0016 / fx.px), x = here * n, step_ = clamp(round(x), 1.0, n - 1.0);
          // The two flat colors on either side of the nearest step, mixed over the width of a pixel.
          float3 c = mix(flat(p, step_ - 1.0, n, wave, clear), flat(p, step_, n, wave, clear), clamp((x - step_) / w + 0.5, 0.0, 1.0));
          float steep = (hi - lo) * n / (2.0 * reach), line = clamp(min(hi * n - step_, step_ - lo * n) / max(steep, 0.0016 / fx.px) + 0.5, 0.0, 1.0) * smoothstep(0.0002, 0.001, steep * fx.px);
          c = mix(c, poster(p.palette, 0.0) * 0.5, p.ink * line);
          return premul(hueShift(c, p.hue), fx.src().a);
        }
        """)
}
