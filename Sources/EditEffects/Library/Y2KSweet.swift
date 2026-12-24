import EditCore

/// Pink, soft and sparkling.
extension Y2KEffects {
    /// Shapes about one unit across, as distances in that unit: 0 circle, 1 heart, 2 star, 3 butterfly, 4 flower.
    static let charms = """
    static float charm(int kind, float2 q) {
      if (kind == 1) return sdHeart(q + float2(0.0, 0.04)) * 0.95;
      if (kind == 2) return sdStar(q, 0.48, 5, 0.62) - 0.04;
      if (kind == 3) {
        // Two pairs of wings around the body, as a radius for every direction; then the body and its feelers.
        q.x = abs(q.x); float a = atan2(q.x, -q.y), up = max(cos((a - 1.00) * 1.60), 0.0), low = max(cos((a - 2.30) * 2.20), 0.0);
        float wings = (length(q) - max(0.02, max(0.56 * pow(up, 0.60), 0.43 * pow(low, 0.60)))) * 0.6;
        return min(wings, min(sdSegment(q, float2(0.0, -0.20), float2(0.0, 0.26)) - 0.030, sdSegment(q, float2(0.0, -0.20), float2(0.12, -0.42)) - 0.012));
      }
      if (kind == 4) { float a = atan2(q.y, q.x), k = cos(a * 5.0 + PI * 0.5); return (length(q) - 0.33 - 0.13 * k) * 0.72; }
      return length(q) - 0.45;
    }

    """

    static let bubblegum = EffectDef(
        "bubblegum", "Bubblegum", .y2k,
        about: "Dips the picture in pink and lilac: soft glowing light, milky shadows, floating stars out of focus and tiny sparkles. Dreamy and sweet, like a pop single of 2003.",
        tags: ["pink", "dreamy", "soft glow", "pastel", "kawaii", "cute", "bokeh", "sparkle", "grade", "y2k", "2000s", "mcbling", "girly", "dreamcore", "soft", "filter", "princess"],
        params: [
            .percent("amount", "Color", 80, 0...100, "How far everything turns sweet"),
            .choice("flavor", "Flavor", "pink", [("pink", "Pink"), ("lilac", "Lilac"), ("peach", "Peach"), ("ice", "Baby Blue")], "The main color"),
            .percent("glow", "Soft Glow", 65, 0...150, "Light spreads like through a dreamy filter"),
            .percent("bokeh", "Floating Shapes", 55, 0...100, "Large soft shapes of light that drift by"),
            .choice("shape", "Shape", "star", [("circle", "Circles"), ("heart", "Hearts"), ("star", "Stars"), ("butterfly", "Butterflies"), ("flower", "Flowers")], "What floats").when("bokeh", over: 0),
            .percent("sparkle", "Sparkles", 60, 0...100, "Tiny stars that twinkle everywhere"),
            .number("speed", "Speed", 1, 0...6, .times, "Drifting and twinkling; 0 stands still", slider: 0...3),
        ],
        presets: [
            EffectPreset("Lilac Dream", ["flavor": "lilac", "glow": 100, "shape": "circle"]),
            EffectPreset("Peach Fuzz", ["flavor": "peach", "bokeh": 35, "shape": "flower", "sparkle": 30]),
            EffectPreset("Frosted Blue", ["flavor": "ice", "sparkle": 100, "shape": "butterfly", "glow": 80]),
            EffectPreset("Only the Color", ["bokeh": 0, "sparkle": 0, "glow": 45]),
        ],
        passes: [.blur(scale: 0.5) { _ in 8 }, .blur(scale: 0.25, input: -1) { _ in 38 }, .run("sweet")], animated: true,
        shader: charms + """
        static float4 floating(FX fx, P p, float2 q, float layer, float size, float3 a, float3 b) {
          // One layer of large shapes: a sparse grid that drifts upward; every shape sways, turns and breathes on its own.
          float t = fx.time * p.speed; q = q / size + float2(layer * 3.7, t * (0.10 + 0.05 * layer)); float2 cell = floor(q); float3 c = 0.0; float w = 0.0;
          for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
            float2 i = cell + float2(x, y); float4 h = float4(hash33(float3(i, layer)), hash12(i + layer * 9.0)); if (h.w > 0.52) continue;
            float2 d = q - i - 0.5 - (h.xy - 0.5) * 0.7 - float2(sin(t * 0.7 + h.z * TAU) * 0.12, 0.0); float r = 0.34 + 0.52 * h.z; d = turn(d, (h.x - 0.5) * 1.1 + sin(t * 0.5 + h.y * TAU) * 0.2) / r;
            float s = charm(p.shape, d), soft = 0.035 + 0.07 * layer; float in_ = smoothstep(soft, -soft, s), rim = in_ * smoothstep(-0.16, 0.0, s);
            float on = 0.45 + 0.55 * sin(t * (0.6 + h.y) + h.x * TAU); c += mix(a, b, h.y) * (in_ * 0.34 + rim * 0.36) * on; w += in_ * on;
          }
          return float4(c, w);
        }
        float4 sweet(FX fx, P p) {
          float4 s = fx.src(); if (s.a < 0.002) return 0.0;
          float3 c = plain(s), near_ = plain(fx.pass(0, fx.uv)), far = plain(fx.pass(1, fx.uv)); float l = luma(c);
          float3 deep, mid, high;
          if (p.flavor == 0) { deep = float3(0.36, 0.10, 0.42); mid = float3(0.98, 0.50, 0.76); high = float3(1.0, 0.94, 0.97); }
          else if (p.flavor == 1) { deep = float3(0.20, 0.13, 0.46); mid = float3(0.72, 0.56, 0.98); high = float3(0.98, 0.95, 1.0); }
          else if (p.flavor == 2) { deep = float3(0.40, 0.13, 0.26); mid = float3(1.0, 0.62, 0.54); high = float3(1.0, 0.97, 0.90); }
          else { deep = float3(0.13, 0.19, 0.48); mid = float3(0.52, 0.76, 1.0); high = float3(0.95, 1.0, 1.0); }
          // Milky contrast, then a wash of color that keeps skin and sky apart.
          float3 soft = mix(c, blendScreen(c, near_ * 0.55), 0.7 * p.glow); float m = clamp(luma(soft) * 0.92 + 0.06, 0.0, 1.0); float3 wash = m < 0.5 ? mix(deep, mid, m * 2.0) : mix(mid, high, m * 2.0 - 1.0);
          float3 tinted = mix(wash, blendSoftLight(clamp(soft, 0.0, 1.0), wash) , 0.30); tinted = mix(tinted, wash * (0.72 + 0.56 * soft / (luma(soft) + 0.12)), 0.35); c = mix(c, tinted, p.amount);
          c = blendScreen(clamp(c, 0.0, 1.0), clamp(far * far * mix(float3(1.0), mid, 0.6) * 0.85 * p.glow, 0.0, 1.0));
          float2 q = (fx.uv - 0.5) * fx.size / fx.px; float3 other = p.flavor == 3 ? float3(0.86, 0.78, 1.0) : float3(0.80, 0.86, 1.0);
          c += (floating(fx, p, q, 0.0, 250.0, high, mid).rgb * 0.75 + floating(fx, p, q, 1.0, 430.0, mid, other).rgb * 0.8) * p.bokeh * (1.0 - 0.45 * c);
          // Tiny sparkles: thin crosses that flare up and are gone.
          float g = 120.0; float2 cell = floor(q / g); float star = 0.0;
          for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
            float2 i = cell + float2(x, y); float2 h = hash22(i + 7.0); float t = fx.time * p.speed * (0.45 + 0.5 * h.x) + h.y * 11.0, n = floor(t), f = fract(t); if (hash13(float3(i, n)) > p.sparkle * 0.62) continue;
            float2 d = abs(q - (i + hash23(float3(i, n + 0.3))) * g) / (g * (0.16 + 0.36 * h.y)); star += (0.0035 / (d.x * d.y + 0.0035)) * smoothstep(1.0, 0.0, length(d)) * pow(max(sin(f * PI), 0.0), 2.0) + exp(-dot(d, d) * 40.0) * sin(f * PI) * 0.6;
          }
          return premul(clamp(c + star, 0.0, 1.0), s.a);
        }
        """)

    static let heartBokeh = EffectDef(
        "heartBokeh", "Heart Bokeh", .y2k,
        about: "Lights turn into glowing hearts, stars or butterflies, as if shot through a paper cutout in front of the lens, with more of them floating softly by.",
        tags: ["hearts", "love", "valentine", "bokeh", "blur", "lights", "stars", "romantic", "dreamy", "y2k", "2000s", "love hearts", "butterflies", "wedding", "blurry lights"],
        params: [
            .percent("amount", "Brightness", 80, 0...200, "How strongly the shapes glow"),
            .choice("shape", "Shape", "heart", [("circle", "Circles"), ("heart", "Hearts"), ("star", "Stars"), ("butterfly", "Butterflies"), ("flower", "Flowers")], "What lights turn into"),
            .px("size", "Size", 84, 8...400, "How large the shapes are", slider: 24...200),
            .percent("above", "Brighter Than", 66, 0...100, "Only lights above this turn into shapes"),
            .percent("soften", "Out of Focus", 45, 0...100, "Blurs the picture behind the shapes"),
            .percent("tint", "Tint", 45, 0...100, "How much of the color is mixed into the lights"),
            .color("color", "Color", "#FF6FAE", "Color of the shapes"),
            .percent("floating", "Floating Shapes", 45, 0...100, "Extra soft ones that drift by"),
            .number("speed", "Speed", 1, 0...6, .times, "Speed of the floating shapes", slider: 0...3).when("floating", over: 0),
        ],
        presets: [
            EffectPreset("Starry City", ["shape": "star", "color": "#FFD36B", "size": 70, "floating": 20]),
            EffectPreset("Butterfly Garden", ["shape": "butterfly", "color": "#B48CFF", "size": 120, "tint": 70, "floating": 70]),
            EffectPreset("Big Crush", ["size": 170, "tint": 80, "soften": 80, "amount": 95]),
            EffectPreset("Only Lights", ["floating": 0, "tint": 0, "soften": 25]),
        ],
        passes: [.blur(scale: 0.5) { _ in 5 }, .run("spots"), .blur(scale: 0.5, linear: true, input: -1) { $0["soften"] * 0.22 }, .run("bokeh")],
        animated: true,
        shader: charms + spots + """
        static float cellOf(FX fx, P p) { return max(p.size * 0.60, 6.0); }
        static float lightOf(float3 c) { return luma(c) * 0.5 + max3(c.r, c.g, c.b) * 0.5; }
        // Only small lights count. Along the border of a bright area, inside of it or on a stripe there is a direction with light on both sides.
        static float worth(FX fx, P p, float2 uv) {
          float l = lightOf(fx.pass(0, uv).rgb), around = 0.0; if (l < p.above * 0.8) return 0.0;
          for (int i = 0; i < 16; i++) {
            float2 e = turn(float2(p.size * (i < 8 ? 0.5 : 0.34), 0.0), (float(i) + (i < 8 ? 0.0 : 0.5)) * PI / 8.0) / fx.size;
            around = max(around, min(lightOf(fx.pass(0, uv + e).rgb), lightOf(fx.pass(0, uv - e).rgb)));
          }
          return smoothstep(p.above * 0.8, min(p.above * 0.8 + 0.35, 1.0), l) * smoothstep(0.12, 0.38, l - around);
        }
        float4 bokeh(FX fx, P p) {
          float4 s = fx.src(); if (s.a < 0.002 && !fx.margin) return 0.0;
          float4 b = p.soften > 0.0 ? fx.pass(2, fx.uv) : s; float3 c = plain(b); float size = cellOf(fx, p); float2 at = fx.map(fx.uv) * fx.size / fx.padS, cell = floor(at / size);
          for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
            float2 i = cell + float2(x, y); float4 spot = spotAt(fx, 1, i); float h = hash12(i + 3.0); if (spot.z < 0.12 + 0.25 * h) continue;
            float2 place = (i + spot.xy) * size; float3 own = plain(fx.pass(0, (place * fx.padS / fx.size - fx.padO) / fx.padS)); own /= max(max3(own.r, own.g, own.b), 0.15);
            float3 light = mix(own, mix(p.color.rgb, float3(1.0), 0.12), p.tint); float2 d = turn((at - place) / (p.size * (0.72 + 0.38 * h)), (hash12(i + 8.0) - 0.5) * 0.5);
            // A blurred light is brightest along its rim.
            float e = charm(p.shape, d), in_ = smoothstep(0.018, -0.018, e), rim = in_ * smoothstep(-0.085, -0.005, e);
            c = blendScreen(clamp(c, 0.0, 1.0), clamp(light * (in_ * 0.50 + rim * 0.42) * smoothstep(0.1, 0.75, spot.z) * p.amount * 1.25, 0.0, 1.0)); c += light * exp(-max(e, 0.0) * 9.0) * (1.0 - in_) * 0.07 * spot.z * p.amount;
          }
          float2 q = (fx.uv - 0.5) * fx.size / fx.px; float t = fx.time * p.speed;
          for (int layer = 0; layer < 2; layer++) {
            float size = layer == 0 ? 230.0 : 400.0; float2 g = q / size + float2(float(layer) * 4.3, t * (0.13 + 0.06 * float(layer))), cell = floor(g);
            for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
              float2 i = cell + float2(x, y); float4 h = float4(hash33(float3(i, float(layer) + 4.0)), hash12(i + 20.0)); if (h.w > p.floating * 0.85) continue;
              float2 d = g - i - 0.5 - (h.xy - 0.5) * 0.7 - float2(sin(t * 0.8 + h.z * TAU) * 0.13, 0.0); d = turn(d, (h.x - 0.5) * 0.9 + 0.2 * sin(t * 0.6 + h.y * TAU)) / (0.30 + 0.50 * h.z);
              float e = charm(p.shape, d), soft = 0.03 + 0.09 * h.y, in_ = smoothstep(soft, -soft, e), rim = in_ * smoothstep(-0.13, 0.0, e), on = 0.5 + 0.5 * sin(t * (0.5 + 0.8 * h.x) + h.y * TAU);
              float3 k = mix(p.color.rgb, mix(p.color.rgb, float3(1.0), 0.6), h.x); c = blendScreen(clamp(c, 0.0, 1.0), k * (in_ * 0.26 + rim * 0.38) * on);
            }
          }
          return premul(clamp(c, 0.0, 1.0), max(b.a, s.a));
        }
        """)
}
