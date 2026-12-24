import EditCore

/// Patterns that grow by themselves, as on the skin of fish, brain corals and zebras.
extension TrippyEffects {
    static let livingPatterns = EffectDef(
        "livingPatterns", "Living Patterns", .trippy,
        about: "The picture grows a living skin: glowing mazes, spots and stripes that crawl and join, like corals, tropical fish and fingerprints.",
        tags: ["maze", "labyrinth", "leopard print", "animal print", "zebra", "coral", "turing", "organic", "worms", "skin", "stripes", "spots", "brain", "psychedelic"],
        params: [
            .px("size", "Size", 34, 8...400, "From one line of the pattern to the next", slider: 14...120),
            .percent("thick", "Thickness", 0, -100...100, "Thinner lines that end in dots, or thicker ones with holes"),
            .percent("follow", "Follow Picture", 60, 0...100, "How much light and shade decide where lines are thick, thin or break up into dots"),
            .choice("colors", "Colors", "rainbow", [("rainbow", "Glowing"), ("own", "From the Picture"), ("two", "Two Colors")], "What the pattern is painted with"),
            .color("ink", "Lines", "#101018", "The color of the lines").when("colors", "two"),
            .color("paper", "Between", "#F6F1E7", "The color between the lines").when("colors", "two"),
            .percent("relief", "Relief", 60, 0...100, "Rounds the lines and lets them shine as if they were wet"),
            .number("speed", "Speed", 1, 0...20, .times, "How fast it crawls and changes; 0 holds it still", slider: 0...4),
            .seed(),
        ],
        presets: [
            EffectPreset("In Its Own Colors", ["colors": "own", "size": 28, "follow": 75]),
            EffectPreset("Zebra", ["colors": "two", "size": 62, "relief": 0, "follow": 45, "speed": 0.6]),
            EffectPreset("Fingerprint", ["colors": "two", "size": 24, "relief": 0, "follow": 85, "ink": "#1C2A4A", "speed": 0.4]),
            EffectPreset("Brain Coral", ["colors": "two", "size": 54, "relief": 100, "follow": 30, "thick": 20, "ink": "#FF9E8A", "paper": "#5A1230"]),
            EffectPreset("Poison Frog", ["colors": "two", "size": 70, "relief": 85, "follow": 90, "thick": 10, "ink": "#0C0D14", "paper": "#19C8FF"]),
        ],
        // 0: the picture's light, softened. 1: a rough start for the pattern. 2: it sorts itself into lines, each round once across and once down.
        passes: [.blur(scale: 0.5, input: -1) { max($0["size"], 20) * 0.22 }, .run("start", scale: 0.5), .run("grow", scale: 0.5, times: { _ in 22 }), .blur(scale: 0.125, input: -1) { _ in 40 }, .run("effect", input: 2)],
        animated: true, still: { $0["speed"] == 0 },
        shader: kit + """
        // Lines closer together than the picture can show are drawn further apart.
        static float gap(FX fx, P p) { return max(p.size, 6.8); }
        static float bright(FX fx, float2 uv) { float4 c = fx.pass(0, uv); return pow(max(luma(plain(c)), 0.0), 0.8) * c.a + 0.5 * (1.0 - c.a); }
        float4 start(FX fx, P p) {
          float g = gap(fx, p); float3 q = float3(fx.pos / g * 1.25, fx.time * p.speed * 0.22 + float(p.seed) * 7.0); float2 e = 0.35 * g / fx.size;
          float n = vnoise(q) + 0.6 * vnoise(q * 1.9 + 11.0) - 0.8, l = bright(fx, fx.uv), round_ = 0.25 * (bright(fx, fx.uv + float2(e.x, 0)) + bright(fx, fx.uv - float2(e.x, 0)) + bright(fx, fx.uv + float2(0, e.y)) + bright(fx, fx.uv - float2(0, e.y)));
          return float4(n * 0.8 + (l - round_) * 9.0 * p.follow, 0.0, (l - 0.42) * p.follow - 0.24 * p.thick, 1.0);
        }
        float4 grow(FX fx, P p) {
          bool down = (fx.iter & 1) == 1; float s = 0.175 * gap(fx, p), a = 0.0, b = 0.0, na = 0.0, nb = 0.0; float4 own = fx.prev(); float2 dir = down ? float2(0, 1) : float2(1, 0);
          float step_ = max(s * 0.62, 1.0);
          for (int i = -8; i <= 8; i++) {
            float x = float(i) * step_; float2 v = fx.prev(fx.uv + dir * x / fx.size).xy; float wa = exp(-0.5 * x * x / (s * s)), wb = exp(-0.5 * x * x / (2.56 * s * s));
            a += v.x * wa; b += (down ? v.y : v.x) * wb; na += wa; nb += wb;
          }
          a /= na; b /= nb;
          if (!down) return float4(a, b, own.zw);
          return float4(tanh(5.5 * (a - b) + 1.15 * own.z), 0.0, own.z, 1.0);
        }
        float4 effect(FX fx, P p) {
          float4 own = fx.src(); float s = fx.prev(fx.uv).x; float2 e = max(gap(fx, p) * 0.06, 1.0) / fx.size;
          float2 g = float2(fx.prev(fx.uv + float2(e.x, 0)).x - fx.prev(fx.uv - float2(e.x, 0)).x, fx.prev(fx.uv + float2(0, e.y)).x - fx.prev(fx.uv - float2(0, e.y)).x) * 0.5;
          float soft = max(length(g) / max(e.x * fx.size.x, 1.0), 0.02), line = clamp(0.5 - s / soft * 0.8, 0.0, 1.0);
          float3 v = plain(own), wide = plain(fx.pass(3, fx.uv)), top, low;
          if (p.colors == 0) {
            float t = fx.time * p.speed, h = 0.9 * vnoise(float3(fx.centered() * 1.6, t * 0.10)) + 0.55 * luma(wide) + t * 0.03;
            top = oklab2rgb(float3(0.74 + 0.13 * cos(h * TAU - 1.95) + 0.10 * (luma(wide) - 0.4), 0.20 * float2(cos(h * TAU), sin(h * TAU)))); low = top * top * 0.12 + 0.015; // yellow has to be bright, or it turns to mud
          } else if (p.colors == 1) { float3 lab = rgb2oklab(mix(wide, v, 0.6)); top = oklab2rgb(float3(0.62 + 0.36 * lab.x, lab.yz * 1.5)); low = oklab2rgb(float3(0.10 + 0.32 * lab.x, lab.yz * 1.1)); }
          else { top = p.ink.rgb; low = p.paper.rgb; }
          float3 c = mix(low, top, line);
          float3 n = normalize(float3(g * 1.6, 1.0)); float lit = dot(n, normalize(float3(-0.5, -0.7, 0.9))), gloss = pow(max(dot(n, normalize(float3(-0.35, -0.5, 1.5))), 0.0), 40.0);
          c *= mix(1.0, 0.55 + 0.62 * lit, p.relief * line); c += gloss * p.relief * line * 0.35;
          return premul(clamp(c, 0.0, 1.0), own.a);
        }
        """)
}
