import EditCore

/// Skies: clouds, northern lights, stars, and the neon horizon.
extension GenerateEffects {
    static let clouds = EffectDef(
        "clouds", "Clouds", .generate, kind: .generator,
        about: "A real-looking sky with drifting clouds, lit by a sun you can place, for backgrounds, time lapses, dream scenes and openings.",
        tags: ["sky", "weather", "sunset", "storm", "heaven", "background", "cumulus", "time lapse"],
        params: [
            .percent("cover", "Cover", 48, 0...100, "How much of the sky is clouded"),
            .percent("size", "Size", 100, 25...400, "How large the clouds are"),
            .number("speed", "Speed", 1, -20...20, .times, "Wind; high values look like a time lapse", slider: 0...8),
            .spot("sun", "Sun", 74, 30, "Where the light comes from"),
            .percent("contrast", "Shadows", 65, 0...100, "How dark the clouds are on their far side"),
            .color("sky", "Sky", "#1F63B8", "High up"),
            .color("horizon", "Horizon", "#BFE0F2", "Low down, and the haze over far clouds"),
            .color("light", "Sunlight", "#FFF3DC", "The sun, and the bright side of the clouds"),
            .seed(),
        ],
        presets: [
            EffectPreset("Golden Hour", ["sky": "#3A5C98", "horizon": "#FFB877", "light": "#FFC98A", "sun": .point(Vec2(30, 74)), "cover": 52, "contrast": 75]),
            EffectPreset("Storm", ["sky": "#2A323E", "horizon": "#76838D", "light": "#C4D0D6", "cover": 76, "contrast": 92, "speed": 2.5,
                "size": 130, "sun": .point(Vec2(35, 62))]),
            EffectPreset("Cotton Candy", ["sky": "#7C7BE8", "horizon": "#FFC2DD", "light": "#FFDDE8", "cover": 58, "contrast": 45, "sun": .point(Vec2(60, 60))]),
            EffectPreset("Moonlit", ["sky": "#050A1C", "horizon": "#1D2C4E", "light": "#A9BEE8", "cover": 50, "contrast": 85, "sun": .point(Vec2(40, 22))]),
        ],
        passes: [.run("march", scale: 0.5), .blur(scale: 0.5) { _ in 4.5 }, .run("sky")],
        assets: [.blueNoise],
        animated: true,
        shader: kit + """
        // The view looks up over a horizon just below the frame; the clouds fill a slab above it.
        static float3 look(FX fx, float2 uv) {
          float zoom = min(1.0, max(fx.aspect, 0.6)); float2 q = (uv - 0.5) * float2(fx.aspect, 1.0) / zoom;
          return normalize(float3(q.x, 0.03 + 0.43 / zoom - q.y * 0.86, 1.0));
        }
        // x is in cloud sizes, with y from 0 at the flat bottoms to 0.75 at the tops.
        static float cloud(float3 x, float cover, int fine) {
          float h = x.y / 0.75; if (h < 0.0 || h > 1.0) return 0.0;
          // Wide fields decide where clouds are, longer across the view than along it, or they would seem to stand upright; puffs with
          // round tops and sharp creases give them their shape.
          float field = 0.62 * snoise(x * float3(0.58, 0.5, 0.95)) + 0.30 * snoise(x * float3(1.35, 1.1, 2.0) + 7.0);
          float d = field + cover * 2.0 - 1.28 - 0.7 * h * h - 0.35 * smoothstep(0.14, 0.0, h);
          if (d < -0.42) return 0.0;
          float puff = 0.0, a = 0.5; float3 y = x * 3.1;
          for (int i = 0; i < fine; i++) { puff += a * (1.0 - 2.2 * abs(snoise(y))); y = y * 2.13 + 3.7; a *= 0.42; }
          d += puff * 0.42; return clamp(d * d * 3.0 + d * 1.1, 0.0, 1.0) * step(0.0, d);
        }
        float4 march(FX fx, P p) {
          float3 dir = look(fx, fx.uv), sun = look(fx, p.sun); if (dir.y < 0.03) return float4(0.0);
          float t = fx.time * p.speed, scale = 1.0 / p.size, thick = 0.75 * p.size;
          float3 move = float3(t * 0.035, 0.0, t * 0.05) + float(p.seed) * float3(17.0, 0.0, 9.0);
          const int N = 26; float a = 1.0 / dir.y, len = thick / dir.y / float(N), dither = fx.auxTile(0, floor(fx.pos * 0.5) / 128.0).r;
          float clear_ = 1.0, lit = 0.0, soft = 0.0, far = 0.0;
          for (int i = 0; i < N && clear_ > 0.03; i++) {
            float z = a + (float(i) + dither) * len; float3 x = (dir * z - float3(0.0, 1.0, 0.0)) * scale + move;
            float d = cloud(x, p.cover, 3); if (d <= 0.0) continue;
            // How much cloud lies between here and the sun.
            float3 s = float3(sun.x, max(sun.y, 0.25), sun.z) * 0.11;
            float shade = cloud(x + s, p.cover, 2) + cloud(x + s * 2.2, p.cover, 1) * 1.2 + cloud(x + s * 4.0, p.cover, 1) * 1.6;
            float k = clear_ * (1.0 - exp(-d * len * scale * 16.0)); clear_ -= k;
            // Light that comes straight through, and light that has been scattered around inside.
            lit += k * exp(-shade * 1.1) * (1.0 - 0.5 * exp(-d * 5.0)); soft += k * exp(-shade * 0.28); far += k * z;
          }
          return float4(lit, soft, far, 1.0 - clear_) / 0.97;
        }
        float4 sky(FX fx, P p) {
          float3 dir = look(fx, fx.uv), sun = look(fx, p.sun); float up = clamp(dir.y, 0.0, 1.0), near = max(dot(dir, sun), 0.0);
          float3 low = toLinear(p.horizon.rgb), high = toLinear(p.sky.rgb), light = toLinear(p.light.rgb);
          float3 c = mix(low, high, pow(smoothstep(0.0, 0.85, up), 0.62));
          float4 m = fx.pass(1, fx.uv);
          if (m.w > 0.002 && m.w < 1.2) {
            // The march sees soft masses only. Fine billows on their underside tear the edges and give the faces a grain.
            float z = (1.0 + 0.2 * p.size) / dir.y, pixel = z / (fx.size.y * p.size); float2 x = dir.xz * z / p.size
                + fx.time * p.speed * float2(0.035, 0.05) + float(p.seed) * float2(17.0, 9.0);
            float n = 0.0, f = 9.0, k = 0.5, edge = m.w * (1.0 - min(m.w, 1.0)) * 4.0;
            for (int i = 0; i < 4; i++) {
              n += k * (0.55 - 1.6 * abs(snoise(float3(x * f, float(i) * 5.0 + fx.time * p.speed * 0.05)))) * clamp(1.7 - f * pixel * 1.5 / dir.y, 0.0, 1.0); f *= 2.1; k *= 0.56;
            }
            float full = clamp(m.w + n * edge * 0.34, 0.0, 1.0); m.x *= 1.0 + n * 0.24; m *= full / m.w;
          }
          float disc = length(fx.centered(p.sun)) / 0.026, open = 1.0 - clamp(m.w, 0.0, 1.0);
          c += light * (4.0 * smoothstep(1.35, 0.7, disc) * open * open + 1.1 * exp(-disc * 0.6) + pow(near, 60.0) * 0.22 + pow(near, 9.0) * 0.10);
          if (m.w > 0.001) {
            m.xyz /= max(m.w, 1e-3); float z = m.z;
            float3 shadow = mix(low, high, 0.45) * mix(0.9, 0.28, p.contrast),
                body = shadow + light * (m.x * (0.78 + 0.6 * pow(near, 8.0)) + m.y * mix(0.55, 0.10, p.contrast));
            float haze = 1.0 - exp(-max(z - 1.6, 0.0) * 0.085);
            c = mix(c, mix(body, mix(c, low, 0.7), haze), min(m.w, 1.0) * (1.0 - 0.7 * haze * haze));
          }
          c = select(c, 1.0 - 0.35 * exp(-(c - 0.65) / 0.35), c > 0.65);   // rolls bright light off softly
          return float4(toGamma(c), 1.0);
        }
        """)
}

extension GenerateEffects {
    static let aurora = EffectDef(
        "aurora", "Aurora", .generate, kind: .generator,
        about: "Northern lights, glowing curtains that sway over a starry night above dark hills or a still lake, for calm and magical backgrounds.",
        tags: ["northern lights", "night", "polar", "lake", "background", "magic", "lights in the sky", "night sky"],
        params: [
            .percent("amount", "Brightness", 100, 0...300, "How strong the lights are"),
            .number("speed", "Speed", 1, 0...10, .times, "How fast the curtains move", slider: 0...4),
            .percent("size", "Size", 100, 30...300, "How large the folds are"),
            .percent("rays", "Rays", 60, 0...100, "Fine upright streaks in the curtains"),
            .choice("ground", "Below", "hills", [("none", "Only Sky"), ("hills", "Hills"), ("lake", "Lake")], "What lies under the sky"),
            .color("low", "Lower Edge", "#3DFFA2", "The bright lower rim of the curtains"),
            .color("high", "Upper Part", "#8A4DFF", "What the curtains fade into on their way up"),
            .color("night", "Night", "#071327", "The sky behind them"),
            .seed(),
        ],
        presets: [
            EffectPreset("Lake", ["ground": "lake", "low": "#4DFFC3", "high": "#3F7BFF"]),
            EffectPreset("Crimson", ["low": "#FF6A5A", "high": "#C02BFF", "night": "#12061C", "rays": 80]),
            EffectPreset("Ice", ["amount": 70, "low": "#C6FFF6", "high": "#4AA3FF", "night": "#050B1E", "ground": "none", "size": 150, "speed": 0.6]),
            EffectPreset("Wild", ["amount": 160, "speed": 2.5, "size": 70, "low": "#7DFF6A", "high": "#FF4FC3"]),
        ],
        passes: [.run("curtains", scale: 0.5), .blur(scale: 0.5) { _ in 4 }, .blur(scale: 0.25, input: 0) { _ in 70 }, .run("night")],
        assets: [.blueNoise],
        animated: true,
        shader: kit + """
        static float zoom(FX fx) { return min(1.0, max(fx.aspect, 0.6)); }
        static float2 plane(FX fx, float2 uv) { return (uv - 0.5) * float2(fx.aspect, 1.0) / zoom(fx); }
        static float shore(FX fx, P p) { return (p.ground == 2 ? 0.22 : 0.30) / zoom(fx); }   // where the land or the lake begins
        // Seen from above a curtain is a wandering line; the light rises straight up from it. Looking up through many heights stacks those lines into sheets.
        float4 curtains(FX fx, P p) {
          float2 q = plane(fx, fx.uv); float up = (p.ground == 0 ? 0.06 + 0.46 / zoom(fx) : shore(fx, p) * 0.92) - q.y * 0.92;
          if (up < 0.015) return float4(0.0);
          float3 dir = normalize(float3(q.x * 0.95, up, 1.0)), sum = 0.0, low = toLinear(p.low.rgb), high = toLinear(p.high.rgb);
          float t = fx.time * p.speed, s = float(p.seed) * 13.7, dither = fx.auxTile(0, floor(fx.pos * 0.5) / 128.0).r; const int N = 44, STEP = 6;
          float2 last = 0.0, next = 0.0;
          for (int i = 0; i < N; i++) {
            float h = (float(i) + dither) / float(N), z = (1.0 + h * 1.15) / dir.y; if (z > 14.0) break;
            // The wide bends change slowly on the way up: a few looks are enough, with even steps between them.
            if (i % STEP == 0) {
              for (int k = i == 0 ? 0 : 1; k < 2; k++) {
                float2 y = dir.xz * (1.0 + (float(i + k * STEP) + dither) / float(N) * 1.15) / dir.y / p.size * 0.62 + s; last = next;
                next = 0.45 * float2(snoise(float3(y * 0.55, t * 0.05)), snoise(float3(y * 0.55 + 23.0, t * 0.05)));
              }
            }
            float2 x = dir.xz * z / p.size * 0.62 + s, w = x + mix(last, next, float(i % STEP) / float(STEP)) + float2(t * 0.012, 0.0);
            // wider and fainter far away
            float n = snoise(float3(w * float2(0.42, 0.85), t * 0.035 + 3.0)), line = exp(-n * n * 95.0 / (1.0 + z * z * 0.02)) * exp(-z * 0.16) * 1.15;
            if (line < 0.01) continue;
            // Along the line the light comes and goes, coarsely and in fine rays that run past quickly.
            float patch_ = smoothstep(-0.45, 0.65, snoise(float3(w * 0.8 + 40.0, t * 0.09))),
                ray = 0.5 + 0.5 * snoise(float3(w * 7.5 + float2(t * 0.25, 0.0), t * 0.22));
            float fall = smoothstep(0.0, 0.05, h) * exp(-h * mix(5.2, 2.6, ray * p.rays)) * mix(1.0, 0.35 + 1.3 * ray, p.rays);
            sum += mix(low, high, smoothstep(0.02, 0.55, h + 0.12 * ray)) * line * patch_ * fall;
          }
          return float4(sum * 0.52 * p.amount, 1.0);
        }
        // One star in some of the cells: many faint points, a few bright ones. unit is a pixel, so none gets smaller than that.
        static float3 stars(float2 q, float t, float cell, float unit) {
          float2 g = q / cell, id = floor(g), h = hash22(id + 5.0), d = (fract(g) - 0.2 - 0.6 * h) * cell;
          float r = hash12(id + 91.0), big = pow(r, 24.0), size = max(mix(0.0009, 0.0019, big), unit * 0.6);
          float blink = 0.75 + 0.25 * sin(t * (1.5 + 4.0 * h.x) + h.y * TAU), light = exp(-dot(d, d) / (size * size)) + 0.07 * big * exp(-length(d) / 0.0032);
          return mix(float3(0.72, 0.84, 1.0), float3(1.0, 0.88, 0.74), h.x) * light * smoothstep(0.35, 1.0, r) * (0.12 + 1.5 * big) * blink
              * pow(0.0009 / size, 0.6);
        }
        // Rows of fir trees, each a stack of ragged skirts: how much of this point they cover. y counts from the shore.
        static float firs(float2 q, float pixel) {
          float cover = 0.0;
          for (int l = 0; l < 3; l++) {
            float w = 0.021 + 0.005 * float(l), x = q.x / w + float(l) * 7.4, row = 0.14 + 0.03 * float(l) - 0.045
                * snoise(float3(q.x * 1.1, 2.0 + float(l), 5.0));
            for (int k = -1; k <= 1; k++) {
              float id = floor(x) + float(k), r = hash11(id * 1.7 + float(l) * 31.0), tall = 0.05 + 0.075 * r * r,
                  dx = abs(x - id - 0.5 - 0.5 * (hash11(id + 3.3) - 0.5)) * w, y = q.y - (row - tall);
              float skirt = fract(y / tall * (6.0 + 3.0 * r) + 0.2 * r), wide = max(y, 0.0) * 0.20 * (0.62 + 0.75 * skirt) + 0.0006;
              cover = max(cover, clamp((wide - dx) / pixel + 0.5, 0.0, 1.0) * step(0.0, y));
            }
            cover = max(cover, clamp((q.y - row) / pixel * 0.5 + 0.5, 0.0, 1.0));
          }
          return cover;
        }
        float4 night(FX fx, P p) {
          float2 q = plane(fx, fx.uv), uv = fx.uv; float t = fx.time, land = shore(fx, p), d = q.y - land; bool water = p.ground == 2 && d > 0.0;
          if (water) {
            // The lake shows the sky upside down, pulled into short horizontal ripples.
            float z = 0.05 / (d + 0.02), n = snoise(float3(q.x * z * 5.0, z * 34.0 + t * 0.12, t * 0.3)) + 0.5
                * snoise(float3(q.x * z * 13.0, z * 90.0 - t * 0.2, t * 0.4));
            q.y = land - d; q += n * float2(0.006, 0.020) * smoothstep(0.0, 0.05, d) * (0.5 + 2.0 * d); uv = q * zoom(fx) / float2(fx.aspect, 1.0) + 0.5;
          }
          float3 night_ = toLinear(p.night.rgb), glow = fx.pass(2, uv).rgb, c = night_ * mix(2.2, 0.75, smoothstep(0.25, -0.5, q.y));
          float3 light = fx.pass(1, uv).rgb; float dim = 1.0 / (1.0 + 3.0 * luma(light)), pixel = 1.0 / fx.size.y;
          c += (stars(turn(q, 0.3), t, 0.017, pixel) + stars(turn(q, 1.1) + 3.0, t, 0.041, pixel) * 1.6) * dim;
          c += light + glow * 0.8;
          if (p.ground > 0) {
            float hill = land + 0.025 - 0.14 * fbm(float2(q.x * 1.5 + float(p.seed) * 3.0 + 4.0, 1.7), 7) - 0.05 * smoothstep(0.1, 0.9, abs(q.x));
            c = mix(c, night_ * 0.32 + glow * 0.09, clamp((q.y - hill) / pixel * 0.7 + 0.5, 0.0, 1.0));
          }
          if (p.ground == 1) c = mix(c, night_ * 0.07 + glow * 0.010, firs(float2(q.x + float(p.seed), q.y - land), pixel));
          if (water) c = c * mix(0.72, 0.42, smoothstep(0.0, 0.28, d)) + night_ * 0.15;
          c = 1.0 - exp(-c * 1.25);
          return float4(toGamma(c), 1.0);
        }
        """)
}

extension GenerateEffects {
    static let starfield = EffectDef(
        "starfield", "Starfield", .generate, kind: .generator,
        about: "Stars to fly through, up to a warp jump with long streaks, or a still night sky with the milky way that twinkles and slowly turns.",
        tags: ["space", "galaxy", "milky way", "warp", "hyperspace", "night", "sky", "universe", "background", "stars", "stardust", "cosmos"],
        params: [
            .choice("view", "View", "fly", [("fly", "Fly Through"), ("sky", "Night Sky")], "Race through space, or look up at a calm sky"),
            .percent("amount", "Amount", 75, 0...100, "How many stars"),
            .number("speed", "Speed", 1, -20...20, .times, "How fast you fly, or how fast the sky turns", slider: 0...6),
            .percent("size", "Size", 100, 20...500, "Of the stars"),
            .percent("streak", "Streaks", 30, 0...100, "Stars leave light trails; the more, the faster it feels").when("view", "fly"),
            .percent("milky", "Milky Way", 80, 0...100, "The bright band across the sky").when("view", "sky"),
            .percent("color", "Color", 60, 0...100, "How blue and orange the stars are; 0 is white"),
            .color("glow", "Haze", "#3A2C8C", "Faint colored clouds behind the stars"),
            .color("background", "Background", "#04050D", "The dark between the stars"),
        ],
        presets: [
            EffectPreset("Warp Jump", ["speed": 5, "streak": 100, "amount": 70, "color": 100, "glow": "#1C4BC0"]),
            EffectPreset("Milky Way", ["view": "sky", "amount": 80]),
            EffectPreset("Quiet Night", ["view": "sky", "amount": 45, "milky": 0, "glow": "#1B3A66", "background": "#060C1A"]),
            EffectPreset("Snowy Drift", ["speed": 0.35, "streak": 0, "size": 220, "color": 0, "amount": 40, "glow": "#24324A"]),
        ],
        passes: [.run("haze", scale: 0.25), .run("stars")],
        animated: true,
        shader: kit + """
        static float3 tint(float h, float k) {
          return mix(float3(1.0), h < 0.6 ? float3(0.36, 0.58, 1.0) : float3(1.0, 0.62, 0.32), k * pow(abs(h - 0.6) * 1.7, 0.7));
        }
        // Small stars, at most one in each cell, with sizes and brightness as uneven as in the real sky.
        static float3 far(float2 q, float cell, float seed, P p, float unit, float time) {
          float2 g = q / cell + seed, id = floor(g); float3 e = hash32(id + 3.0);
          float keep = hash12(id + 77.0), big = pow(e.z, 9.0), core = 0.0007 * (1.0 + big) * p.size, size = max(core, unit * 0.7);
          float2 d = (fract(g) - 0.25 - 0.5 * e.xy) * cell; float r = length(d); if (keep > p.amount) return float3(0.0);
          float light = exp(-r * r / (size * size)) + 0.05 * big * exp(-r / (size * 4.0)); light *= smoothstep(0.25, 0.12, r / cell);
          return tint(e.y, p.color) * (0.10 + 1.1 * big) * (0.8 + 0.2 * sin(time * (2.0 + 6.0 * e.x) + e.y * TAU)) * pow(core / size, 1.4) * light;
        }
        // The band of the milky way in the turned sky: x light, y how much dust hides it.
        static float2 band(float2 q) {
          float2 w = q + 0.12 * float2(snoise(float3(q * 1.3, 1.0)), snoise(float3(q * 1.3, 9.0)))
              + 0.03 * float2(snoise(float3(q * 5.0, 3.0)), snoise(float3(q * 5.0, 6.0)));
          float across = w.y + 0.07 * sin(w.x * 2.1), rift = 0.0, a = 0.5;
          float3 x = float3(w * float2(1.7, 3.4), 4.0);
          for (int i = 0; i < 5; i++) { rift += a * (1.0 - abs(snoise(x))); x = float3(turn(x.xy, 0.6) * 2.1, x.z + 5.0); a *= 0.55; }
          float core = exp(-across * across * 26.0), lane = smoothstep(0.74, 1.02, rift + 0.34 * exp(-across * across * 220.0) - 0.05);
          return float2(core * (0.5 + 0.75 * exp(-w.x * w.x * 2.6)) * (0.75 + 0.5 * snoise(float3(w * 3.0, 8.0))), lane);
        }
        float4 haze(FX fx, P p) {
          float t = fx.time * p.speed; float2 q = fx.centered();
          if (p.view == 0) {
            float r = length(q); float n = 0.2 + 0.7 * smoothstep(-1.0, 1.0, sfbm(float3(q * 1.6 / (0.5 + r), t * 0.05), 4));
            return float4(n * exp(-r * 1.6), 0.0, 0.0, 1.0);
          }
          float2 s = turn(q - float2(0.15, -0.9), t * 0.006) + float2(0.15, -0.9), b = band(turn(s, 0.52));
          float n = 0.1 + 0.8 * smoothstep(-1.0, 1.0, sfbm(float3(s * 1.8, 2.0), 4));
          return float4(n * 0.55, b * float2(0.6 + 0.8 * n, 1.0), 1.0);
        }
        float4 stars(FX fx, P p) {
          float2 q = fx.centered(); float t = fx.time * p.speed, unit = 1.0 / fx.size.y; float4 h = fx.pass(0, fx.uv);
          float3 c = toLinear(p.background.rgb), glow = toLinear(p.glow.rgb), sum = 0.0;
          if (p.view == 0) {
            c += glow * h.r * 0.35 * p.glow.a;
            c += (far(turn(q, 0.5), 0.019, 1.0, p, unit, fx.time) * 0.8 + far(turn(q, 1.2), 0.043, 5.0, p, unit, fx.time)) * p.amount;   // too far away to move
            // Each ring of wedges is a set of stars at random depths. A star at depth z shows at r0 / z; with streaks it covers the way it flew.
            float r = max(length(q), 1e-4), a = atan2(q.y, q.x) / TAU; const int N = 14;
            float trail = p.streak * p.streak * 0.16 * clamp(abs(p.speed), 0.3, 4.0) + 0.0015;
            for (int l = 0; l < N; l++) {
              float ring = float(l), n = 26.0 + ring * 5.0, x = (a + hash11(ring * 7.7)) * n;
              for (int k = -1; k <= 1; k++) {
                float id = floor(x) + float(k), w = id - n * floor(id / n); float3 e = hash33(float3(w, ring * 3.1, 7.0));
                if (hash12(float2(w, ring + 50.0)) > p.amount) continue;
                float z = fract(e.x - t * 0.055), r0 = 0.02 + 0.62 * sqrt(e.y), near = r0 / max(z, 1e-3), far = r0 / (z + trail),
                    grow = 0.00075 * p.size * (0.6 + 0.9 * e.z * e.z) / (z + 0.12);
                float side = (x - id - 0.15 - 0.7 * e.z) / n * TAU * r, along = max(max(far - r, r - near), 0.0),
                    head = clamp((r - far) / max(near - far, 1e-4), 0.0, 1.0);
                // Trails get thinner and fainter toward the tail. Stars near the vanishing point wait until their wedge is wide enough for their glow.
                // Thinner than a pixel they fade instead: a line by its width, a dot by its area.
                float thin = grow * mix(1.0, 0.35 + 0.65 * head, p.streak), size = max(thin, unit * 1.15), d2 = side * side + along * along;
                float bright = smoothstep(1.0, 0.5, z) * smoothstep(0.0, 0.03, z) * (0.25 + 1.5 * e.z * e.z * e.z)
                    * pow(thin / size, 2.4 - clamp((near - far) / size * 0.3, 0.0, 1.0))
                    * mix(1.0, 0.12 + 0.88 * head * head, clamp(p.streak * 2.5, 0.0, 1.0)) * smoothstep(3.0, 9.0, TAU * near / n / grow);
                float3 color = tint(fract(e.y * 7.3), p.color);
                sum += bright * (color * exp(-d2 / (size * size)) + color * color * 0.12 * exp(-sqrt(d2) / (size * 2.6)));
              }
            }
            c += sum * 2.2 + glow * exp(-r * 7.0) * p.streak * 0.9;
          } else {
            float2 s = turn(q - float2(0.15, -0.9), t * 0.006) + float2(0.15, -0.9);
            float light = h.g * p.milky, dust = h.b * p.milky;
            c += glow * h.r * 0.20 * p.glow.a + (float3(0.40, 0.40, 0.58) + glow * 0.9) * light * light * 0.40
                + float3(1.0, 0.60, 0.36) * pow(max(light, 0.0), 5.0) * 0.30;
            c *= 1.0 - 0.86 * smoothstep(0.05, 0.6, light) * dust; c += float3(0.30, 0.12, 0.07) * dust * light * light * 0.10;
            for (int l = 0; l < 3; l++) {
              float band_ = 1.0 - 0.8 * dust * smoothstep(0.1, 0.6, light);
              float3 one = far(turn(s, float(l) * 0.9 + 0.2), l == 0 ? 0.0085 : (l == 1 ? 0.015 : 0.034), float(l) * 17.0, p, unit, fx.time);
              sum += one * (l < 2 ? clamp(0.10 + 1.3 * light, 0.0, 1.0) * band_ * 1.4 : 1.0) * smoothstep(0.0, 0.25, p.amount);
            }
            // A few bright ones with fine rays.
            float2 g = s / 0.17 + 51.0;
            for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
              float2 id = floor(g) + float2(x, y); float3 e = hash32(id + 3.0); if (hash12(id + 77.0) > p.amount) continue;
              float2 d = (g - id - e.xy) * 0.17;
              float big = e.z * e.z * e.z, size = max(0.0014 * (1.0 + big) * p.size, unit * 0.85), r = length(d),
                  blink = 0.85 + 0.15 * sin(fx.time * (2.0 + 6.0 * e.x) + e.y * TAU);
              float rays = exp(-abs(d.x) / size * 1.2 - abs(d.y) / (size * 7.0)) + exp(-abs(d.y) / size * 1.2 - abs(d.x) / (size * 7.0));
              sum += tint(e.y, p.color) * (0.15 + 1.6 * big) * blink * (exp(-r * r / (size * size)) + big * (0.16 * rays + 0.05 * exp(-r / (size * 4.0))));
            }
            c += sum * 1.9;
          }
          return float4(toGamma(1.0 - exp(-c * 1.15)), 1.0);
        }
        """)

    static let synthHorizon = EffectDef(
        "synthHorizon", "Synth Horizon", .generate, kind: .generator,
        about: "A neon grid that runs through glowing mountains toward a striped setting sun, an eighties dream landscape for music videos, titles and loops.",
        tags: ["80s", "retro", "neon", "grid", "sunset", "synthwave", "vaporwave", "drive", "background", "arcade"],
        params: [
            .number("speed", "Speed", 1, -10...10, .times, "How fast you drive", slider: 0...4),
            .percent("hills", "Mountains", 100, 0...250, "How high they are; 0 leaves a flat grid"),
            .percent("sun", "Sun Size", 100, 0...250, "0 takes it away"),
            .percent("glow", "Glow", 70, 0...200, "How much the neon shines"),
            .color("line", "Grid", "#FF3DF2", "The neon lines on the ground and the mountains"),
            .color("sunTop", "Sun Top", "#FFE45C", "The upper half of the sun").when("sun", over: 0),
            .color("sunLow", "Sun Bottom", "#FF2E88", "The lower half of the sun, and its glow"),
            .color("haze", "Horizon", "#B0329A", "The haze above the ground"),
            .color("sky", "Sky", "#0D0524", "The night above"),
        ],
        presets: [
            EffectPreset("Ice Drive", ["line": "#3DE8FF", "sunTop": "#F4FBFF", "sunLow": "#4C7DFF", "haze": "#2A5BB8", "sky": "#030A1E"]),
            EffectPreset("Desert Dusk", ["line": "#FFB23D", "sunTop": "#FFF0B0", "sunLow": "#FF5A2E", "haze": "#C2502E", "sky": "#1A0B14", "sun": 130]),
            EffectPreset("Flat Grid", ["hills": 0, "speed": 1.6, "sun": 120, "line": "#37F5D0", "haze": "#7A2BB0"]),
        ],
        passes: [.run("scene"), .run("bright", scale: 0.5), .blur(scale: 0.5) { _ in 9 }, .blur(scale: 0.25, input: 1) { _ in 70 }, .run("shine")],
        animated: true,
        shader: kit + """
        constant float HORIZON = 0.10;
        // Height of the land at the crossing of two grid lines: a flat road in the middle, rising to jagged mountains on both sides.
        static float land(float2 g, float hills) {
          float away = abs(g.x) - 2.2; return away < 0.0 ? 0.0 : hills * (0.25 + hash12(g + 200.0)) * min(away * 0.32, 2.1) * (0.6 + 0.4 * vnoise(g * 0.23));
        }
        static float height(float2 x, float hills) {
          float2 i = floor(x), f = x - i;
          return mix(mix(land(i, hills), land(i + float2(1, 0), hills), f.x), mix(land(i + float2(0, 1), hills), land(i + 1.0, hills), f.x), f.y);
        }
        float4 scene(FX fx, P p) {
          float2 q = fx.centered() / min(1.0, max(fx.aspect, 0.55));
          float y = HORIZON - q.y, unit = 1.0 / (fx.size.y * min(1.0, max(fx.aspect, 0.55))), go = fx.time * p.speed * 1.6, move = floor(go), part = go - move;
          float3 sky = toLinear(p.sky.rgb), haze = toLinear(p.haze.rgb), line = toLinear(p.line.rgb), c;
          // Sky, stars and sun.
          float up = max(y, 0.0); c = mix(haze * 0.95, sky, smoothstep(0.0, 0.42, up)) + haze * 0.5 * exp(-up * 16.0);
          float2 g = q * 34.0, id = floor(g), e = hash22(id); float st = hash12(id + 9.0); float2 far = (fract(g) - 0.2 - 0.6 * e) / 34.0;
          float size = max(0.0014, unit * 0.7);
          c += step(0.72, st) * exp(-dot(far, far) / (size * size)) * smoothstep(0.08, 0.4, up) * (0.25 + 0.75 * fract(st * 31.0))
              * (0.7 + 0.3 * sin(fx.time * 3.0 + st * 90.0));
          float r = 0.235 * p.sun, shine_ = 0.0; float2 s = float2(q.x, y - r * 0.72);   // shine_: how much of the pixel is a lamp
          if (r > 0.002) {
            float d = length(s) - r, v = clamp((s.y + r) / (2.0 * r), 0.0, 1.0), slot = v * 9.0 - fx.time * 0.12,
                cut = mix(0.62, 0.0, smoothstep(0.02, 0.62, v));
            float gap = abs(fract(slot) - 0.5) * 2.0, wide = unit * 9.0 / r; float open = v > 0.62 ? 1.0 : smoothstep(cut - wide, cut + wide, gap + 1e-3);
            c += mix(toLinear(p.sunLow.rgb), haze, 0.3) * exp(-max(d, 0.0) * 7.0) * 0.45;
            shine_ = clamp(0.5 - d / unit, 0.0, 1.0) * open;
            c = mix(c, toLinear(mixColor(p.sunLow.rgb, p.sunTop.rgb, smoothstep(0.05, 0.85, v))) * 1.25, shine_); shine_ *= 0.6;
          }
          // The land: walk away from the eye from one cross line of the grid to the next until the view ray goes under it.
          float eye = 0.95; float2 dir = float2(q.x, y) / 0.95; float3 hit = float3(0.0, 0.0, -1.0);
          float z0 = 0.02, h0 = eye + dir.y * z0 - height(float2(dir.x * z0, z0 + part + move), p.hills);
          float top = 2.7 * p.hills + 0.01;
          for (int i = 1; i < 48; i++) {
            float z1 = float(i) - part; if (z1 <= z0) continue;
            float x1 = dir.x * z1, line1 = eye + dir.y * z1, gx = floor(x1), f = x1 - gx, row = float(i) + move,
                h1 = line1 - mix(land(float2(gx, row), p.hills), land(float2(gx + 1.0, row), p.hills), f);
            if (h1 < 0.0) {
              float a = z0, b = z1;
              for (int k = 0; k < 7; k++) {
                float m = 0.5 * (a + b); if (eye + dir.y * m - height(float2(dir.x * m, m + go), p.hills) < 0.0) b = m; else a = m;
              }
              hit = float3(dir.x * b, b + go, b); break;
            }
            z0 = z1; if (line1 > top && dir.y >= 0.0) break;
          }
          if (hit.z > 0.0) {
            float2 x = hit.xy, i = floor(x), f = x - i;
            float a = land(i, p.hills), b = land(i + float2(1, 0), p.hills), k = land(i + float2(0, 1), p.hills), l = land(i + 1.0, p.hills);
            float2 slope = float2(mix(b - a, l - k, f.y), mix(k - a, l - b, f.x));
            float3 n = normalize(float3(-slope.x, 1.0, -slope.y)), v = normalize(float3(dir.x, dir.y, 1.0));
            float pixel = unit * hit.z / 0.95, face = max(abs(dot(n, v)), 0.05);
            float2 fw = float2(pixel * (1.0 + abs(dir.x) * abs(v.y) / face * 0.3), pixel / face);
            float2 near = abs(fract(x + 0.5) - 0.5); float w = 0.022, fade = exp(-hit.z * 0.055);
            float on = max(bars(x.x, w, fw.x), bars(x.y, w, fw.y)), halo = 0.030 / (near.x + 0.05) + 0.030 / (near.y + 0.05);
            float3 face_ = sky * 0.7 + haze * 0.09 * smoothstep(0.0, 1.2, height(x, p.hills))
                + toLinear(p.sunLow.rgb) * 0.10 * max(n.z * -0.2 + abs(n.x) * 0.6, 0.0);
            c = mix(haze * 0.62, face_ + line * (on * 1.7 + halo * 0.12 * p.glow), fade); shine_ = on * (0.35 + 0.65 * fade);
          }
          return float4(c, shine_);
        }
        // Only the sun and the lines give off light.
        float4 bright(FX fx, P p) { float4 c = fx.prev(); return float4(c.rgb * c.a, 1.0); }
        float4 shine(FX fx, P p) {
          float3 c = fx.pass(0, fx.uv).rgb + (fx.pass(2, fx.uv).rgb * 0.55 + fx.pass(3, fx.uv).rgb * 0.95) * p.glow;
          return float4(toGamma(1.0 - exp(-c * 1.35)), 1.0);
        }
        """)
}
