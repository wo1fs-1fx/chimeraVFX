import EditCore

extension Y2KEffects {
    /// Finds one good spot for a sparkle in every cell of a grid. A step at full size keeps one texel per cell, packed into its corner:
    /// xy: where in the cell, z: how good the spot is, w: how bright. The effect says how large cells are (`cellOf`) and what counts (`worth`).
    static let spots = """
    static float cellOf(FX fx, P p);
    static float worth(FX fx, P p, float2 uv);
    float4 spots(FX fx, P p) {
      float2 full = fx.size / fx.padS, room = float2(fx.srcT.get_width(), fx.srcT.get_height()), c = floor(fx.map(fx.uv) * room); float size = cellOf(fx, p);
      if (any(c * size > full + size)) return 0.0;
      float3 best = float3(0.5, 0.5, 0.0);
      for (int i = 0; i < 49; i++) {
        float2 o = (float2(i % 7, i / 7) + hash23(float3(c, float(i)))) / 7.0; float w = worth(fx, p, ((c + o) * size / full - fx.padO) / fx.padS) * (0.75 + 0.25 * hash13(float3(c, float(i) + 60.0)));
        if (w > best.z) best = float3(o, w);
      }
      return float4(best, 1.0);
    }
    static float4 spotAt(FX fx, int step_, float2 c) { return any(c < 0.0) ? float4(0.0) : fx.passT[step_].read(uint2(c)); }
    // Every sparkle lives for a moment, rests, and comes back somewhere else in its life: x brightness, y how far into its life, z which life.
    static float3 life(float2 cell, float time, float rest) {
      float2 h = hash22(cell + 5.0); float span = 0.7 + 1.1 * h.x, t = time / span + h.y * 9.0, n = floor(t), f = fract(t); float on = step(rest, hash12(cell + n * 1.7 + 31.0));
      return float3(on * pow(max(sin(f * PI), 0.0), 1.6), f, n);
    }

    """

    static let bling = EffectDef(
        "bling", "Bling Sparkles", .y2k,
        about: "Sharp little stars flash on jewelry, chrome, water, eyes and every other bright spot, like in music videos and glossy ads of the early 2000s.",
        tags: ["sparkle", "twinkle", "glint", "star", "shine", "diamond", "jewelry", "flare", "y2k", "2000s", "rhinestones", "diamonds", "sparkles", "ice", "iced out", "mcbling", "blingee", "gems", "glitter", "shining"],
        params: [
            .percent("amount", "Amount", 60, 0...100, "How many sparkles flash at once"),
            .px("size", "Size", 170, 10...800, "The largest sparkles, from tip to tip", slider: 30...400),
            .choice("shape", "Shape", "star", [("star", "Four Points"), ("cross", "Long Cross"), ("burst", "Eight Points"), ("six", "Six Points")], "The form of a sparkle"),
            .choice("place", "Where", "bright", [("bright", "Bright Spots"), ("edges", "Edges"), ("all", "Anywhere")], "What sparkles"),
            .percent("above", "Brighter Than", 60, 0...100, "Leaves darker places alone").when("place", "bright"),
            .color("color", "Color", "#FFFFFF", "The light around the white core"),
            .percent("glow", "Glow", 55, 0...150, "A soft halo behind each sparkle"),
            .number("speed", "Speed", 1, 0...6, .times, "How fast they twinkle; 0 holds them", slider: 0...3),
            .seed(),
        ],
        presets: [
            EffectPreset("Diamond Ring", ["size": 280, "shape": "burst", "amount": 80, "above": 64]),
            EffectPreset("Pop Princess", ["color": "#FF7AD1", "amount": 80, "size": 150, "glow": 110]),
            EffectPreset("Gold Dust", ["color": "#FFC94A", "size": 56, "amount": 100, "above": 35, "speed": 1.6]),
            EffectPreset("Chrome Edges", ["place": "edges", "shape": "cross", "size": 240, "color": "#9FD0FF", "amount": 80]),
        ],
        passes: [.run("spots"), .run("sparkle")], animated: true, margin: { $0["size"] * 0.6 }, showcase: ["amount": 90, "size": 270, "glow": 90],
        shader: spots + """
        static float cellOf(FX fx, P p) { return max(max(p.size * 0.52, 40.0 * fx.px), 4.0); }
        static float worth(FX fx, P p, float2 uv) {
          // The border of a picture that fills the frame is no edge.
          int out_ = fx.margin ? 0 : 1; float4 c = fx.src(uv, out_); float l = max3(c.r, c.g, c.b) * 0.6 + luma(c.rgb) * 0.4; if (any(uv != clamp(uv, 0.0, 1.0)) && !fx.margin) return 0.0;
          if (p.place == 2) return c.a * hash12(uv * 977.0);
          float2 e = 5.0 * fx.unit(); float4 x = fx.src(uv + float2(e.x, 0.0), out_), y = fx.src(uv + float2(0.0, e.y), out_), z = fx.src(uv - e, out_);
          float change = max(max(abs(l - luma(x.rgb)), abs(l - luma(y.rgb))), abs(l - luma(z.rgb))) + max(max(abs(c.a - x.a), abs(c.a - y.a)), abs(c.a - z.a));
          return p.place == 1 ? c.a * smoothstep(0.08, 0.5, change) : smoothstep(p.above, min(p.above + 0.25, 1.001), l) * (0.55 + 0.45 * smoothstep(0.0, 0.3, change));
        }
        // How bright a sparkle is at q, measured in its own size (tips at 1). The spikes are thin, get thinner outward and end in a point.
        static float spike(float2 q, float long_, float thick) { float x = abs(q.x) / long_, y = abs(q.y); return x < 1.0 ? smoothstep(1.0, 0.35, y / (thick * pow(1.0 - x, 1.7) + 0.0035)) * (1.0 - 0.3 * x) : 0.0; }
        static float star(int shape, float2 q) {
          float r = length(q), v = exp(-r * r * 260.0) * 1.2;
          if (shape == 0) { float2 a = abs(q) / 0.72; float k = pow(pow(a.x, 0.46) + pow(a.y, 0.46), 1.0 / 0.46); return v + max(smoothstep(1.0, 0.86, k), 0.9 * max(spike(q, 1.0, 0.012), spike(q.yx, 1.0, 0.012))); }
          if (shape == 1) return v + max(spike(q, 1.0, 0.045), spike(q.yx, 1.0, 0.045));
          if (shape == 3) return v + max(spike(q.yx, 1.0, 0.075), max(spike(turn(q, PI / 6.0), 0.8, 0.065), spike(turn(q, -PI / 6.0), 0.8, 0.065)));
          return v + max(max(spike(q, 1.0, 0.085), spike(q.yx, 1.0, 0.085)), max(spike(turn(q, PI / 4.0), 0.56, 0.060), spike(turn(q, -PI / 4.0), 0.56, 0.060)));
        }
        float4 sparkle(FX fx, P p) {
          float4 s = fx.src(); float size = cellOf(fx, p), core = 0.0, white = 0.0, halo = 0.0; float2 at = fx.map(fx.uv) * fx.size / fx.padS, cell = floor(at / size);
          for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
            float2 c = cell + float2(x, y); float4 spot = spotAt(fx, 0, c); if (spot.z < 0.03) continue;
            float3 l = life(c + p.seed * 3.7 + fract(fx.seed * 0.137) * 50.0, fx.time * p.speed + 0.35, 1.0 - p.amount * 0.9 * (0.4 + 0.6 * spot.z)); if (l.x < 0.01) continue;
            // A glint goes by growing and shrinking; it is always as bright as light.
            float h = hash12(c + l.z * 5.0), r = p.size * 0.5 * (0.32 + 0.68 * h * sqrt(h)) * (0.10 + 0.90 * l.x); float2 q = turn((at - (c + spot.xy) * size) / max(r, 1.0), (l.y - 0.5) * 0.35);
            float d = length(q), v = star(p.shape, q) * min(l.x * 6.0, 1.0); core += v; white += v * (0.18 + 0.82 * exp(-d * d * 26.0)); halo += (exp(-d * d * 7.0) * 0.62 + exp(-d * 3.4) * 0.34) * l.x;
          }
          white /= max(core, 1e-3); core = min(core, 1.0); float3 light = p.color.rgb * halo * p.glow * 0.8; float3 c = s.rgb + light * (1.0 - s.rgb * 0.5); c = mix(c, mix(p.color.rgb, float3(1.0), white), core);
          return float4(clamp(c, 0.0, 1.0), clamp(max(s.a, max(core, luma(light))), 0.0, 1.0));
        }
        """)

    static let glitter = EffectDef(
        "glitter", "Glitter", .y2k,
        about: "Covers a title, a cutout or the bright parts of a picture with loose glitter: thousands of tiny flakes that catch the light one after another.",
        tags: ["sparkle", "sequin", "craft", "shimmer", "disco", "glam", "gold", "text", "y2k", "2000s", "sparkles", "rhinestones", "sequins", "party", "letters", "bling", "glittery"],
        params: [
            .percent("amount", "Coverage", 90, 0...100, "How densely the flakes lie"),
            .px("size", "Flake Size", 12, 2...120, "Size of the largest flakes", slider: 4...40),
            .choice("place", "Where", "all", [("all", "Everywhere"), ("bright", "Bright Parts"), ("dark", "Dark Parts")], "What is covered"),
            .choice("color", "Glitter Color", "own", [("own", "From the Picture"), ("silver", "Silver"), ("gold", "Gold"), ("pink", "Hot Pink"), ("rainbow", "Rainbow"), ("custom", "Own Color")], "What the flakes are made of"),
            .color("tint", "Color", "#7A5CFF", "Color of the flakes").when("color", "custom"),
            .percent("flash", "Flashes", 70, 0...100, "How brightly single flakes light up"),
            .percent("stars", "Star Glints", 50, 0...100, "The brightest flashes get little crosses of light"),
            .number("speed", "Speed", 1, 0...6, .times, "How fast the light wanders over the flakes", slider: 0...3),
        ],
        presets: [
            EffectPreset("Gold Glitter", ["color": "gold", "flash": 80]),
            EffectPreset("Hot Pink Glam", ["color": "pink", "size": 14, "stars": 80]),
            EffectPreset("Disco Rainbow", ["color": "rainbow", "size": 20, "flash": 90]),
            EffectPreset("Glitter in the Light", ["place": "bright", "color": "own", "size": 7, "amount": 100, "stars": 90]),
        ],
        // Room for the crosses of light, which reach past the edge of a letter.
        animated: true, margin: { $0["stars"] > 0 ? 6 + max($0["size"] * 6, 34) * 0.75 : 0 }, stage: .title,
        shader: """
        // How bright a place counts. A word has no bright and dark parts of its own: there the light falls in slowly drifting patches.
        static float lit(FX fx, P p, float2 at, float l) { return fx.margin ? mix(l, 0.5, 0.6) + 0.75 * (vnoise(float3(at / (105.0 * fx.px), fx.time * p.speed * 0.25 + 4.0)) - 0.46) : l; }
        // One layer of flakes: its color, and how much of the pixel is covered.
        static float4 flakes(FX fx, P p, float size, float salt, float cover, thread float &glint) {
          float2 q = fx.pos / size + salt; float4 c = cells(q, 0.85); float2 id = c.zw; float3 h = hash32(id + salt), g = hash32(id * 1.7 + 11.0 + salt);
          if (h.x >= cover) return 0.0;
          float2 mid = (id + hash22(id) * 0.85 + 0.075 - salt) * size / fx.size; float3 own = plain(fx.src(mid)); float l = luma(own);
          float part = 1.0; if (p.place != 0) { float b = lit(fx, p, mid * fx.size, l); part = p.place == 1 ? smoothstep(0.45, 0.62, b) : smoothstep(0.42, 0.25, b); } if (part < h.y) return 0.0;
          float3 base = p.color == 0 ? own : (p.color == 1 ? float3(0.70, 0.74, 0.82) : (p.color == 2 ? float3(0.95, 0.67, 0.20) : (p.color == 3 ? float3(0.98, 0.20, 0.58) : (p.color == 4 ? 0.12 + 0.88 * hsv2rgb(float3(g.x, 0.75, 1.0)) : p.tint.rgb))));
          // A picture stays readable through colored glitter; titles and cutouts are covered evenly.
          if (p.color != 0) base *= fx.margin ? 0.72 + 0.42 * l : 0.20 + 1.05 * l;
          // Each flake lies at its own angle; the light goes round slowly and finds one after the other.
          float t = fx.time * p.speed; float2 lean = g.xy * 2.0 - 1.0, lamp = 0.9 * float2(cos(t * 0.9 + g.z * 1.3), sin(t * 1.15 + g.z * 2.1)); float d = length(lean - lamp), hit = exp(-d * d * 22.0);
          float light = p.place == 0 ? 0.0 : 0.55, shade = mix(0.44 + 0.90 * h.z * h.z + 0.25 * sin(t * 2.0 + g.x * TAU), 1.05, light); float3 v = base * shade;
          v += (mix(base, float3(1.0), 0.72) + 0.22 * (rainbow(g.y + hit) - 0.5)) * hit * 1.5 * p.flash; glint = max(glint, hit * step(0.55, h.z));
          // Dark gaps between flakes; faint ones where only parts are covered, or they would look like dirt.
          return float4(clamp(v, 0.0, 1.0) * mix(0.38 + light, 1.0, smoothstep(0.02, 0.16, c.y - c.x)), 1.0);
        }
        float4 effect(FX fx, P p) {
          float4 s = fx.src(); if (s.a < 0.002 && p.stars <= 0.0) return 0.0;
          float size = max(p.size, 1.6), none = 0.0, star = 0.0; float3 own = plain(s), c = mix(own, own * 0.55, 0.6 * p.amount * (p.place == 0 ? 1.0 : 0.0));
          if (s.a >= 0.002) {
            float4 low = flakes(fx, p, max(size * 0.45, 1.3), 3.0, p.amount * 1.02, none); c = mix(c, low.rgb, low.a);
            float4 mid = flakes(fx, p, size * 0.72, 17.0, p.amount * 0.72, none); c = mix(c, mid.rgb, mid.a);
            float4 top = flakes(fx, p, size, 41.0, p.amount * 0.38, none); c = mix(c, top.rgb, top.a);
          }
          // Little crosses on a few flakes, each for a blink.
          if (p.stars > 0.0) {
            float g = max(size * 6.0, 34.0 * fx.px); float2 cell = floor(fx.pos / g);
            for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
              float2 i = cell + float2(x, y), o = hash22(i + 3.0); float t = fx.time * p.speed * (0.7 + 0.6 * o.x) + o.y * 7.0, n = floor(t), f = fract(t); float2 at = (i + hash23(float3(i, n))) * g;
              if (hash13(float3(i, n + 0.5)) > p.stars * p.amount * 0.8) continue; float4 u = fx.src(at / fx.size); float l = p.place == 0 ? 0.0 : lit(fx, p, at, luma(plain(u))); if (u.a < 0.5 || (p.place == 1 && l < 0.55) || (p.place == 2 && l > 0.35)) continue;
              float2 q = abs(fx.pos - at) / (g * (0.35 + 0.65 * o.x)); float k = pow(max(sin(f * PI), 0.0), 3.0); star += (0.0035 / (q.x * q.y + 0.0035)) * smoothstep(0.75, 0.0, length(q)) * k * 1.2 + exp(-dot(q, q) * 30.0) * k * 0.5;
            }
          }
          return over(float4(min(star, 1.0)), premul(clamp(c, 0.0, 1.0), s.a));
        }
        """)
}
