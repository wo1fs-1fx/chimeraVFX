import EditCore

/// Figures of light: drawn geometry, and sound made visible.
extension TrippyEffects {
    static let sacredGeometry = EffectDef(
        "sacredGeometry", "Sacred Geometry", .trippy,
        about: "Fine glowing figures of circles and stars unfold over the picture, turn slowly and take their light from it.",
        tags: ["flower of life", "star", "hexagram", "mandala", "meditation", "mystic", "lines", "astral", "yoga", "spiritual"],
        params: [
            .percent("unfold", "Unfold", 100, 0...100, "How much of the figure is drawn; keyframe it from 0 to let it draw itself"),
            .choice("figure", "Figure", "flower", [("flower", "Flower"), ("stars", "Nested Stars"), ("cube", "Circles and Lines"), ("rings", "Turning Rings"), ("all", "One After the Other")], "What is drawn"),
            .number("size", "Size", 1, 0.1...6, .times, "How large the figure is", slider: 0.3...2),
            .spot("center", "Center", 50, 50, "The middle of the figure"),
            .px("width", "Line Width", 2.5, 0.5...30, "How thick the lines are", slider: 1...8),
            .color("color", "Color", "#FFC46B", "The color of the light"),
            .percent("rainbow", "Color Range", 30, 0...100, "One color, or all of them across the figure"),
            .number("speed", "Speed", 1, -20...20, .times, "How fast it turns and changes; 0 holds still", slider: 0...4),
            .percent("beat", "Beat", 20, 0...100, "Glows up and grows with beat markers and loud sound"),
        ],
        presets: [
            EffectPreset("Violet Star", ["figure": "stars", "color": "#C9A2FF", "rainbow": 25]), EffectPreset("Blueprint", ["figure": "cube", "color": "#BFE9FF", "rainbow": 0, "width": 1.8, "speed": 0.4]),
            EffectPreset("Rainbow Rings", ["figure": "rings", "rainbow": 100, "size": 1.3, "speed": 1.5]), EffectPreset("Golden Lattice", ["size": 2.4, "color": "#FFC861", "rainbow": 0, "speed": 0.6]),
            EffectPreset("Slow Show", ["figure": "all", "size": 1.1, "rainbow": 60]),
        ],
        passes: [.blur(scale: 0.25) { _ in 50 }, .run("figure"), .blur(scale: 0.25) { 14 + $0["width"] * 5 }, .run("effect")], animated: true, margin: { min(1200, 520 * $0["size"]) },
        follows: EffectNeed.whenBeat(over: 20),
        shader: kit + """
        // x collects the light of the lines, y counts how many shapes a point is in (petals are lit like glass).
        // Lines and the shine around them are never thinner than a pixel, but fainter instead (`full` and `glow`).
        struct Pen { float unit, wide, full, soft, glow, drawn; float2 sum; };
        static void stroke(thread Pen &k, float d, float order) { d = abs(d) / k.unit; k.sum.x = max(k.sum.x, (edge(d - k.wide * 0.5) * k.full + k.glow * exp(-d / k.soft)) * smoothstep(0.0, 0.03, k.drawn - order)); }
        // A circle, drawn all around from its outer side, starting at a moment.
        static void ring(thread Pen &k, float2 q, float2 c, float r, float start) {
          float2 v = q - c; float along = abs(atan2(v.x * c.y - v.y * c.x, dot(v, c) + (length(c) < 1e-4 ? v.y : 0.0))) / PI; stroke(k, length(v) - r, start + 0.28 * along);
          k.sum.y += step(length(v), r) * smoothstep(start + 0.2, start + 0.3, k.drawn);
        }
        static void flower(thread Pen &k, float2 q, float t) {
          q = turn(q, t * 0.05); float r = 1.0 / 3.0;
          for (int y = -2; y <= 2; y++) for (int x = -2; x <= 2; x++) { float2 c = r * float2(float(x) + 0.5 * float(y), 0.8660254 * float(y)); float l = length(c); if (l < 2.05 * r) ring(k, q, c, r, 0.21 * round(l / r * 1.01)); }
          stroke(k, length(q) - 1.0, 0.70); stroke(k, length(q) - 1.045, 0.76);
        }
        static void stars(thread Pen &k, float2 q, float t) {
          const float4 star[4] = { float4(12, 5, 1.0, 1), float4(9, 4, 0.76, -1.3), float4(8, 3, 0.55, 1.7), float4(6, 2, 0.34, -2.2) };
          for (int s = 0; s < 4; s++) {
            float n = star[s].x, m = star[s].y, r = star[s].z, start = 0.6 - 0.2 * float(s); float2 p = turn(q, t * 0.06 * star[s].w);
            for (float i = 0.0; i < n; i += 1.0) {
              float a = TAU * (i + 0.5 * m) / n; float2 u = float2(cos(a), sin(a)); float x = dot(p, float2(-u.y, u.x)), far_ = r * sin(PI * m / n), y = dot(p, u) - r * cos(PI * m / n);
              stroke(k, length(float2(max(abs(x) - far_, 0.0), y)), start + 0.02 + 0.3 * (x / far_ * 0.5 + 0.5));
            }
            stroke(k, length(q) - r, start + 0.36 * fract(atan2(p.y, p.x) / TAU)); k.sum.y += step(length(q), r) * smoothstep(start, start + 0.3, k.drawn);
          }
        }
        static float2 knot(int i, float a) { if (i == 0) return float2(0.0); float b = PI / 3.0 * float((i - 1) % 6) + PI / 6.0; return a * (i > 6 ? 2.0 : 1.0) * float2(cos(b), sin(b)); }
        static void cube(thread Pen &k, float2 q, float t) {
          q = turn(q, -t * 0.04); const float a = 0.4;
          for (int i = 0; i < 13; i++) { float2 c = knot(i, a); ring(k, q, c, a * 0.5, i == 0 ? 0.0 : (i < 7 ? 0.12 : 0.26)); }
          for (int i = 0; i < 13; i++) for (int j = i + 1; j < 13; j++) {
            float2 c = knot(i, a), v = knot(j, a) - c, w = q - c; float l = dot(v, v), h = clamp(dot(w, v) / l, 0.0, 1.0); stroke(k, length(w - v * h), 0.45 + 0.12 * sqrt(l) + 0.3 * h);
          }
        }
        static void rings(thread Pen &k, float2 q, float t) {
          for (int s = 0; s < 2; s++) for (int i = 0; i < 12; i++) {
            float a = TAU * float(i) / 12.0 + t * (s == 0 ? 0.07 : -0.11), r = s == 0 ? 0.5 : 0.31; ring(k, q, r * float2(cos(a), sin(a)), r, 0.04 * float(i) + 0.12 * float(s));
          }
          stroke(k, length(q) - 1.02, 0.7);
        }
        static float grown(FX fx, P p) { return 430.0 * fx.px * p.size * (1.0 + 0.015 * sin(fx.time * p.speed * 0.8) + 0.05 * p.beat * hit(fx)); }
        float4 figure(FX fx, P p) {
          float r = grown(fx, p), t = fx.time * p.speed; float2 q = (fx.uv - p.center) * fx.size / r; Pen k; k.unit = 1.0 / r; k.wide = max(p.width, 1.0); k.full = min(p.width, 1.0); k.soft = max(p.width + 2.0 * fx.px, 1.2); k.glow = 0.25 * min((p.width + 2.0 * fx.px) / 1.2, 1.0); k.drawn = p.unfold * 1.08; k.sum = float2(0.0);
          int which = p.figure;
          if (which == 4) { float x = fract(t / 9.0); which = int(fmod(floor(t / 9.0), 4.0) + 4.0) % 4; k.drawn *= smoothstep(0.0, 0.45, x) * smoothstep(1.0, 0.88, x); }
          if (length(q) < 1.0 + 12.0 * k.wide * k.unit + 0.08) { if (which == 0) flower(k, q, t); if (which == 1) stars(k, q, t); if (which == 2) cube(k, q, t); if (which == 3) rings(k, q, t); }
          float d = length(q), a = atan2(q.y, q.x), petal = 0.5 - 0.5 * cos(PI * k.sum.y), rays = pow(0.5 + 0.5 * cos(a * 24.0 + t * 0.2), 10.0) * exp(-abs(d - 1.0) * 5.0) * smoothstep(1.0, 1.08, d) * smoothstep(0.7, 1.05, k.drawn) * float(which != 2);
          float3 c = hueShift(p.color.rgb, p.rainbow * (t * 0.3 - d * 2.6 - 1.2 * sin(a + t * 0.15))); if (p.rainbow > 0.0) c = saturateColor(c, 1.0 + 0.9 * p.rainbow);
          return float4(max(c, 0.0) * (k.sum.x + 0.10 * petal * smoothstep(1.02, 0.0, d) + 0.16 * rays), k.sum.x);
        }
        float4 effect(FX fx, P p) {
          float4 c = fx.src(), g = fx.pass(1, fx.uv); float near = luma(fx.pass(0, fx.uv).rgb), away = length((fx.uv - p.center) * fx.size) / grown(fx, p), up = 1.0 + 0.9 * p.beat * hit(fx);
          // The picture steps back behind the figure, and lights it up where it is bright.
          float3 light = (g.rgb * (0.65 + 0.7 * near) + fx.prev().rgb * (0.9 + 0.8 * near)) * up + 0.35 * g.a * near;
          c.rgb *= 1.0 - 0.42 * p.unfold * smoothstep(1.5, 0.7, away);
          return float4(blendScreen(min(c.rgb, 1.0), clamp(light, 0.0, 1.0)), max(c.a, min(max3(light.r, light.g, light.b), 1.0)));
        }
        """)

    static let spectrumWaves = EffectDef(
        "spectrumWaves", "Sound Waves", .trippy,
        about: "The sound becomes visible: every pitch lifts its own part of the picture into glowing rings, water figures, mountain ridges or a trembling circle.",
        tags: ["music", "audio", "spectrum", "equalizer", "visualizer", "reactive", "cymatics", "beat", "waveform", "bass"],
        params: [
            .px("amount", "Amount", 60, 0...600, "How far the sound moves the picture", slider: 0...200),
            .choice("shape", "Shape", "rings", [("rings", "Rings"), ("figures", "Water Figures"), ("ridges", "Ridges"), ("circle", "Circle")], "Low notes are in the middle, high ones outside; the circle shows the waveform"),
            .percent("gain", "Sensitivity", 100, 0...500, "Turn it up for quiet music"),
            .px("spacing", "Spacing", 80, 12...600, "From one ring or ridge to the next", slider: 25...200).when("shape", "rings", "figures", "ridges"),
            .number("size", "Size", 1, 0.1...6, .times, "How far the waves reach", slider: 0.3...2),
            .spot("center", "Center", 50, 50, "Where the waves come from"),
            .percent("light", "Light", 75, 0...100, "Glowing crests"),
            .angle("hue", "Hue", 0, "Turns the colors of the light"),
            .number("speed", "Speed", 1, -20...20, .times, "How fast the waves run outwards", slider: -3...3),
        ],
        presets: [
            EffectPreset("Mountain Ridges", ["shape": "ridges", "amount": 110, "spacing": 42]), EffectPreset("Trembling Halo", ["shape": "circle", "amount": 90, "size": 1.1, "light": 100]),
            EffectPreset("Water Bowl", ["light": 15, "spacing": 60, "amount": 50, "size": 1.4]), EffectPreset("Sound Crystal", ["shape": "figures", "light": 100, "spacing": 150, "amount": 50, "size": 1.2, "hue": 60]),
            EffectPreset("Big Speaker", ["spacing": 190, "amount": 130, "size": 1.5, "light": 45, "hue": -60]),
        ],
        passes: [.run("waves"), .blur(scale: 0.25) { _ in 30 }, .run("effect")], assets: [.sound], animated: true, margin: { min(1000, 600 * $0["size"]) },
        shader: kit + """
        static bool silent(FX fx) { return fx.auxT[0].get_width() < 2; }
        // How loud a pitch is, 0 low ... 1 high. Without any sound the waves still breathe a little.
        static float loud(FX fx, P p, float x) {
          if (silent(fx)) return 0.16 + 0.08 * sin(x * 9.0 - fx.time * 2.0);
          float s = 0.0; for (int k = -2; k <= 2; k++) s += fx.aux(0, float2(clamp(x + float(k) / 64.0, 0.008, 0.992), 0.25)).r * (k == 0 ? 0.3 : (abs(k) == 1 ? 0.22 : 0.13));
          return min(pow(s, 0.8) * p.gain, 1.3);
        }
        // The waveform as a smooth curve; there are only 64 points of it.
        static float swing(FX fx, P p, float x) {
          if (silent(fx)) return 0.08 * sin(x * 31.0 + fx.time * 3.0);
          float t = clamp(x, 0.03, 0.97) * 64.0 - 0.5, f = fract(t), g = 1.0 - f, sum = 0.0;
          float4 w = float4(g * g * g, 4.0 - 6.0 * f * f + 3.0 * f * f * f, 4.0 - 6.0 * g * g + 3.0 * g * g * g, f * f * f) / 6.0;
          for (int k = 0; k < 4; k++) sum += w[k] * fx.aux(0, float2((floor(t) + float(k) - 0.5) / 64.0, 0.75)).r;
          return clamp((sum * 2.0 - 1.0) * p.gain, -1.3, 1.3);
        }
        static float3 tone(P p, float x) { return hsv2rgb(float3(0.92 - 0.72 * x + p.hue / TAU, 0.85, 1.0)); }

        // Height of the waves at `q`, and how loud it is there. Figures are standing waves, like water in a bowl on a loudspeaker: each pitch adds its own symmetry.
        static float2 swell(FX fx, P p, float2 q, float reach, thread const float *pitch) {
          float r = length(q), t = fx.time * p.speed, fade_ = smoothstep(1.0, 0.5, r / reach);
          if (p.shape == 0) { float l = loud(fx, p, r / reach) * fade_ * smoothstep(0.0, 1.1, r / p.spacing); return float2(l * (0.5 + 0.5 * cos(TAU * (r / p.spacing - t * 1.2))), l); }
          const float3 way[5] = { float3(0, 1.4, 1.0), float3(6, 1.0, -0.5), float3(12, 0.9, 0.7), float3(6, 0.62, 1.1), float3(18, 0.7, -0.8) };
          float a = atan2(q.y, q.x) + 0.05 * t, h = 0.0, all_ = 0.0;
          for (int k = 0; k < 5; k++) {
            float n = way[k].x, x = TAU * r / (p.spacing * way[k].y); h += pitch[k] * smoothstep(0.4 * n, 1.1 * n + 0.01, x) * cos(x - t * way[k].z * 1.6) * cos(n * a); all_ += pitch[k];
          }
          return float2(h / max(all_, 0.05), min(all_ * 0.4, 1.0) * fade_);
        }
        static float ridge(FX fx, P p, float x, float line, float reach) {
          float side = abs(x) / reach, v = fbm(float2(x / (90.0 * fx.px) + line * 7.3, fx.time * 1.3 + line), 2); return loud(fx, p, side) * smoothstep(1.0, 0.3, side) * (0.25 + 1.3 * v * v) * p.amount * 2.2;
        }
        // Where the picture of a pixel comes from (xy, in pixels away), how much it is lifted (w), and the light on it.
        static float4 find(FX fx, P p, thread float3 &light) {
          float2 q = (fx.uv - p.center) * fx.size; float reach = 760.0 * fx.px * p.size, r = length(q); light = float3(0.0);
          if (p.shape < 2) {
            float pitch[5]; for (int k = 0; k < 5; k++) pitch[k] = p.shape == 1 ? loud(fx, p, 0.05 + 0.2 * float(k)) * (0.55 + 0.4 * float(k)) + 0.03 : 0.0;
            float e = p.spacing * 0.04; float2 h = swell(fx, p, q, reach, pitch), slope = float2(swell(fx, p, q + float2(e, 0.0), reach, pitch).x, swell(fx, p, q + float2(0.0, e), reach, pitch).x) - h.x;
            if (p.shape == 1) {
              // The light gathers where the water stands still, as sand does on a trembling plate.
              float d = abs(h.x) / max(length(slope) / e, 1e-5) / fx.px, high = smoothstep(0.02, 0.5, h.y);
              light = tone(p, r / reach) * high * (edge(d * fx.px - 1.6 * fx.px) + 0.35 * exp(-d / 6.0) + 0.10 * smoothstep(0.0, 0.8, h.x)); return float4(slope * h.y * 1.6 * p.spacing / (e * PI) * p.amount, 0.0, h.x * high);
            }
            slope *= p.spacing / (e * PI); float up = h.x / max(h.y, 1e-3), high = min(h.y * 1.5, 1.0), shine = max(0.0, -dot(slope, float2(0.45, 0.6)));
            light = tone(p, r / reach) * high * (0.95 * pow(up, 9.0) + 0.22 * up * up) + shine * shine * 0.35 * float3(1.0); return float4(slope * p.amount, 0.0, (up - 0.5) * high);
          }
          if (p.shape == 2) {
            // Ridges, the nearest at the bottom: a pixel belongs to the first one that is as high as it.
            float s = p.spacing, first = ceil((q.y + p.amount * 3.6) / s), high = max(p.amount, 1.0);
            for (int i = 0; i < 24; i++) {
              float line = first - float(i), base = line * s; if (base < q.y - s) break;
              float far_ = smoothstep(1.0, 0.35, abs(base) / (420.0 * fx.px * p.size)), h = ridge(fx, p, q.x, line, reach) * far_, d = q.y - (base - h);
              if (d < -0.5 || d > s + h) continue;
              float e = 2.0 * fx.px, steep = (ridge(fx, p, q.x + e, line, reach) - ridge(fx, p, q.x - e, line, reach)) * far_ / (2.0 * e), w = d / sqrt(1.0 + steep * steep);
              light = tone(p, abs(q.x) / reach) * (edge(abs(w - 1.2 * fx.px) - 1.4 * fx.px) * 1.2 + 0.4 * exp(-w / (7.0 * fx.px))) * smoothstep(0.0, 0.12, h / high); return float4(0.0, -h, 0.0, -0.6 * min(h / high, 1.0));
            }
            return float4(0.0);
          }
          // The waveform bent into a circle; both halves mirror each other so that it closes. Fainter copies run after it.
          float a = abs(atan2(q.x, -q.y)) / PI, bass = loud(fx, p, 0.04), base = reach * 0.42 * (1.0 + 0.12 * bass), sum = 0.0, wide = 0.006;
          float w = swing(fx, p, 0.25 + 0.5 * a) * p.amount, steep = (swing(fx, p, 0.25 + 0.5 * (a + wide)) - swing(fx, p, 0.25 + 0.5 * (a - wide))) * p.amount / (2.0 * wide * PI * max(r, 1.0));
          for (int i = 0; i < 5; i++) { float k = float(i), d = abs(r - base * (1.0 + 0.075 * k) - w * (1.0 - 0.32 * k)) / sqrt(1.0 + steep * steep); sum += (edge(d - (2.2 - 0.3 * k) * fx.px) + 0.3 * exp(-d / (6.0 * fx.px))) * pow(0.55, k); }
          float in_ = smoothstep(1.0, -1.0, (r - base - w) / (3.0 * fx.px)); light = tone(p, 0.5 + 0.5 * cos(a * PI * 2.0 + fx.time * p.speed * 0.7)) * sum * 1.3;
          float2 pull = -q * in_ * (0.10 + 0.5 * bass * min(p.amount / (120.0 * fx.px), 1.0)); return float4(-pull + q / max(r, 1e-3) * (1.0 - in_) * w * 0.5 * exp(-abs(r - base) / (120.0 * fx.px)), 0.0, 0.0);
        }
        float4 waves(FX fx, P p) { float3 l; find(fx, p, l); return float4(l * p.light, 1.0); }
        float4 effect(FX fx, P p) {
          float3 l; float4 f = find(fx, p, l); float2 off = f.xy / fx.size;
          // Waves bend blue light a little more than red.
          float4 c = look(fx, fx.uv - off); if (p.shape < 2) { c.r = look(fx, fx.uv - off * 0.86).r; c.b = look(fx, fx.uv - off * 1.14).b; c.a = max3(c.a, c.r, c.b); }
          float3 near = fx.pass(0, fx.uv).rgb + fx.prev().rgb * 1.2; c.rgb *= (1.0 + 0.5 * f.w) * (1.0 - 0.28 * p.light) * (1.0 + 1.4 * near);
          near = clamp(near, 0.0, 1.0) * rim(fx, min(1000.0, 600.0 * p.size)); return float4(blendScreen(clamp(c.rgb, 0.0, 1.0), near), fx.margin ? max(c.a, max3(near.r, near.g, near.b)) : c.a);
        }
        """)
}
