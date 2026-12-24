import EditCore

/// Looks for titles and cutouts: chrome, gel, foil.
extension Y2KEffects {
    /// A cushion blown up inside the outline, like a balloon letter: a soap film's equation, solved first in wide steps, then in ever finer ones.
    /// Where a stroke is a straight strip, the result is exactly half a pipe. `cushion` is its height squared in reference pixels;
    /// red holds the coarse part and green the rest, so 16-bit numbers are exact enough for clean reflections.
    static func inflatePasses(smooth: Int) -> [Pass] { [.run("inflate", scale: 0.5, times: { _ in 70 }), .run("smoothed", scale: 0.5, times: { _ in smooth })] }
    static let inflate = """
    float4 inflate(FX fx, P p) {
      float a = fx.iter == 0 ? fx.src().a : fx.prev().a; if (a < 0.004) return float4(0.0, 0.0, 0.0, a);
      float2 step_ = max(exp2(7.0 - floor(float(fx.iter) / 10.0)), 2.0 / fx.px) * fx.unit(); float s = 0.0, own = 0.0, wide = step_.x / fx.unit().x;
      if (fx.iter > 0) {
        float4 c = fx.prev(), l = fx.prev(fx.uv - float2(step_.x, 0.0)), r = fx.prev(fx.uv + float2(step_.x, 0.0)), u = fx.prev(fx.uv - float2(0.0, step_.y)), d = fx.prev(fx.uv + float2(0.0, step_.y));
        s = (l.r + l.g + r.r + r.g + u.r + u.g + d.r + d.g) * 0.25; own = c.r + c.g;
      }
      // Going only part of the way keeps neighbors from swinging against each other.
      float h = min(mix(own, s + wide * wide * 0.5, fx.iter == 0 ? 1.0 : 0.78) * a, 40000.0), high = floor(h / 32.0) * 32.0;
      return float4(high, h - high, 0.0, a);
    }
    float4 smoothed(FX fx, P p) {
      float2 e = 2.0 / fx.size; float4 s = fx.prev() * 4.0;
      for (int i = 0; i < 4; i++) { float2 d = i < 2 ? float2(i * 2 - 1, 0) : float2(0, i * 2 - 5); s += fx.prev(fx.uv + d * e) * 2.0 + fx.prev(fx.uv + (d + d.yx * (i < 2 ? 1.0 : -1.0)) * e); }
      float h = (s.r + s.g) / 16.0, high = floor(h / 32.0) * 32.0; return float4(high, h - high, 0.0, s.a / 16.0);
    }
    static float cushion(FX fx, float2 uv) { float4 c = fx.pass(1, uv); return c.r + c.g; }
    // How steep the cushion is, in pixels per pixel, measured over `reach` pixels to each side; endless at the outline, as on a real balloon.
    static float2 steep(FX fx, float2 uv, float reach) {
      float2 e = reach * fx.unit(); float h = cushion(fx, uv);
      return float2(cushion(fx, uv + float2(e.x, 0.0)) - cushion(fx, uv - float2(e.x, 0.0)), cushion(fx, uv + float2(0.0, e.y)) - cushion(fx, uv - float2(0.0, e.y))) / (4.0 * reach * sqrt(max(h, 0.0) + 5.0));
    }

    """

    static let liquidChrome = EffectDef(
        "liquidChrome", "Liquid Chrome", .y2k,
        about: "Turns a title, a cutout or the whole picture into flowing polished metal with a studio reflected in it: sharp horizon, white light panels, slow ripples. The chrome lettering of the early 2000s.",
        tags: ["metal", "silver", "mercury", "3d", "logo", "title", "text", "reflection", "y2k", "2000s", "gold", "chrome type", "club flyer", "flyer", "metallic", "liquid metal", "steel", "letters", "shiny", "melted"],
        params: [
            .percent("round", "Roundness", 85, 0...150, "How far letters and shapes are blown up"),
            .choice("metal", "Metal", "silver", [("silver", "Silver"), ("blue", "Ice Blue"), ("pink", "Pink"), ("gold", "Gold"), ("black", "Black"), ("own", "Own Color")], "What it is made of"),
            .color("color", "Color", "#8A5CFF", "The color of the metal").when("metal", "own"),
            .percent("contrast", "Contrast", 65, 0...100, "Hard edges in the reflection; lower looks brushed"),
            .percent("ripples", "Ripples", 40, 0...100, "Waves that run through the metal"),
            .px("size", "Ripple Size", 260, 40...2000, "From one wave to the next", slider: 80...800).when("ripples", over: 0),
            .percent("relief", "Picture Relief", 50, 0...100, "Light and dark of the picture become hills and valleys"),
            .angle("turn", "Turn Reflection", 0, "Rotates the room that is mirrored"),
            .number("speed", "Speed", 0.5, 0...5, .times, "How fast the metal flows; 0 stands still").when("ripples", over: 0),
        ],
        presets: [
            EffectPreset("Pop Star Pink", ["metal": "pink", "ripples": 25, "round": 100]),
            EffectPreset("Gold Chain", ["metal": "gold", "contrast": 80, "ripples": 20]),
            EffectPreset("Melting Mercury", ["ripples": 100, "size": 420, "speed": 1, "round": 60, "relief": 80]),
            EffectPreset("Frozen Blue", ["metal": "blue", "ripples": 55, "size": 140, "speed": 0.2]),
            EffectPreset("Black Chrome", ["metal": "black", "contrast": 90, "ripples": 30]),
        ],
        passes: inflatePasses(smooth: 3) + [.blur(scale: 0.5, input: -1) { _ in 8 }, .blur(scale: 0.25, input: -1) { _ in 26 }, .run("chrome")],
        animated: true, stage: .title,
        shader: inflate + """
        // The slopes of light and dark inside the picture. The outline of a letter is no slope: the cushion takes care of that.
        static float light(FX fx, int i, float2 uv) { return luma(plain(fx.pass(i, uv))); }
        static float2 slope(FX fx, int i, float2 uv, float2 e) { return float2(light(fx, i, uv + float2(e.x, 0.0)) - light(fx, i, uv - float2(e.x, 0.0)), light(fx, i, uv + float2(0.0, e.y)) - light(fx, i, uv - float2(0.0, e.y))); }
        static float2 hills(FX fx, float2 uv) { return slope(fx, 2, uv, 5.0 * fx.unit()) * 3.0 + slope(fx, 3, uv, 18.0 * fx.unit()) * 3.8; }
        // The room in the mirror, as brightness: a sky that glows at the horizon, a dark floor that catches light further down and dims again at our feet, white panels and a black screen.
        static float room(float3 r, float soft) {
          float y = r.y, sky = mix(1.0, 0.30, pow(clamp(y, 0.0, 1.0), 0.75)), floor_ = 0.03 + 0.92 * smoothstep(0.04, 0.52, -y) * (1.0 - 0.58 * smoothstep(0.50, 1.0, -y));
          float v = mix(floor_, sky, smoothstep(-soft, soft, y - 0.02));
          float panel = smoothstep(soft, -soft, max(abs(r.x + 0.42) - 0.24, abs(y - 0.60) - 0.17)), strip = smoothstep(soft, -soft, max(abs(r.x - 0.60) - 0.05, abs(y - 0.18) - 0.62)), screen = smoothstep(soft, -soft, abs(y - 0.27) - 0.035);
          return max(v * (1.0 - 0.78 * screen), max(panel * 1.12, strip));
        }
        float4 chrome(FX fx, P p) {
          float4 s = fx.src(); if (s.a < 0.002) return 0.0;
          // Inside a picture of its own shape the cushion gives the form; the picture adds relief, and slow waves run through it all.
          float2 q = fx.pos / fx.px, w = noise2(float3(q / p.size * fx.px, fx.time * p.speed)) + 0.45 * noise2(float3(q / p.size * fx.px * 2.3 + 9.0, fx.time * p.speed * 1.4));
          float2 waves = w * p.ripples * 0.34 - hills(fx, fx.uv) * p.relief * 1.5; float soft = mix(0.30, 0.018, sqrt(p.contrast));
          // A whole picture keeps some of its own light and dark, to stay readable.
          float own = fx.margin ? 1.0 : mix(1.0, 0.30 + 1.05 * luma(fx.pass(2, fx.uv).rgb), 0.8 * p.relief);
          float3 low = float3(0.035, 0.04, 0.075), mid = float3(0.50, 0.55, 0.66), high = float3(1.0);
          if (p.metal == 1) { low = float3(0.0, 0.03, 0.17); mid = float3(0.22, 0.50, 0.93); high = float3(0.94, 1.0, 1.0); }
          if (p.metal == 2) { low = float3(0.20, 0.0, 0.12); mid = float3(0.96, 0.36, 0.68); high = float3(1.0, 0.95, 0.98); }
          if (p.metal == 3) { low = float3(0.17, 0.055, 0.0); mid = float3(0.86, 0.56, 0.13); high = float3(1.0, 0.97, 0.78); }
          if (p.metal == 4) { low = float3(0.0); mid = float3(0.07, 0.07, 0.10); high = float3(0.86, 0.90, 1.0); }
          if (p.metal == 5) { low = p.color.rgb * 0.12; mid = p.color.rgb * 0.85; high = mix(p.color.rgb, float3(1.0), 0.88); }
          // Where a stroke folds, a single pixel mirrors half the room, so four places inside it are looked at.
          float3 sum = 0.0;
          for (int i = 0; i < 4; i++) {
            float2 uv = fx.uv + turn(float2(i & 1, i >> 1) - 0.5, 0.46) * 0.56 / fx.size, g = steep(fx, uv, 2.0) * p.round + waves;
            float3 n = normalize(float3(-g.x, g.y, 1.0)), r = float3(2.0 * n.z * n.xy, 2.0 * n.z * n.z - 1.0); r.xy = turn(r.xy, p.turn);
            // Flat parts see another height of the room at every height of the picture, so the horizon runs through the middle of a word.
            r.xy += float2(-0.12, -0.74) * (uv - float2(0.5, 0.52)) * n.z * n.z + w.yx * p.ripples * 0.12;
            // Where the surface turns away it mirrors the dark behind it.
            float v = room(r, soft + 0.006 * length(g)) * mix(1.0, 0.42, pow(1.0 - n.z, 3.0)) * own;
            v = clamp((v - 0.5) * (0.75 + 0.45 * p.contrast) + 0.5, 0.0, 1.0);
            float3 c = v < 0.5 ? mix(low, mid, v * 2.0) : mix(mid, high, v * 2.0 - 1.0);
            // A breath of the opposite color low in the reflection keeps silver from looking gray.
            if (p.metal == 0) c += float3(0.07, 0.015, -0.035) * smoothstep(0.1, -0.7, r.y) * v + float3(-0.03, 0.0, 0.05) * smoothstep(0.1, 0.8, r.y);
            sum += clamp(c, 0.0, 1.0) * 0.25;
          }
          return premul(sum, s.a);
        }
        """)

    static let glossyGel = EffectDef(
        "glossyGel", "Glossy Gel", .y2k,
        about: "Makes titles and cutouts look like candy or a wet glass button: deep color above, light glowing through below, and a sharp white shine along the top. A full picture becomes a glossy plate with round corners.",
        tags: ["button", "glass", "candy", "jelly", "water", "bubble", "web 2.0", "title", "text", "3d", "y2k", "2000s", "aero", "web button", "gloss", "shiny", "plastic", "letters", "wet", "logo"],
        params: [
            .color("color", "Color", "#1E8CFF", "The color of the gel"),
            .percent("round", "Roundness", 90, 10...150, "How far shapes are blown up"),
            .percent("shine", "Shine", 85, 0...100, "The white reflection along the top"),
            .percent("glow", "Inner Glow", 70, 0...100, "Light that collects in the lower part"),
            .percent("edge", "Dark Edge", 55, 0...100, "A thin, deep outline"),
            .percent("clear", "See-Through", 15, 0...100, "How much of what is behind shows"),
            .percent("own", "Own Colors", 0, 0...100, "Keeps the colors of the title or picture instead"),
            .percent("shadow", "Shadow", 45, 0...100, "Soft colored shade underneath"),
        ],
        presets: [
            EffectPreset("Cherry", ["color": "#FF1F4B", "shine": 95]),
            EffectPreset("Bubblegum", ["color": "#FF5FB4", "glow": 90, "edge": 35]),
            EffectPreset("Lime", ["color": "#6FE01A", "glow": 85]),
            EffectPreset("Grape", ["color": "#8A3BFF", "edge": 75]),
            EffectPreset("Clear Water", ["color": "#9FE4FF", "clear": 80, "edge": 40, "shine": 100, "shadow": 30]),
        ],
        passes: inflatePasses(smooth: 1) + [.blur(scale: 0.25, input: -1) { _ in 15 }, .run("gel")],
        margin: { $0["shadow"] > 0 ? 70 : 10 }, stage: .title,
        shader: inflate + """
        // A picture that fills the frame: a plate of glass with round corners, bright along its upper half.
        static float4 plate(FX fx, P p) {
          float px = fx.px; float4 s = fx.src(); float2 half_ = fx.size * 0.5 - 40.0 * px, q = fx.pos - fx.size * 0.5; float r = 120.0 * px, d = -sdBox(q, half_, r), dy = -sdBox(q + float2(0.0, 1.0), half_, r) - d;
          float3 own = saturateColor(plain(s), 1.15), c = mix(p.color.rgb * (0.40 + 0.85 * luma(own)), own, mix(0.78, 1.0, p.own)), deep = c * c * 0.62 + c * 0.10, pale = mix(c, float3(1.0), 0.50) + 0.05;
          // Near the rim the plate bends away: k is 1 at the very edge, `up` says how much it faces the light above.
          float k = clamp(1.0 - d / (90.0 * px * p.round), 0.0, 1.0), up = -dy * k; float2 u = q / half_;
          float3 v = mix(c, deep, 0.8 * smoothstep(0.0, 0.9, up)); v = mix(v, pale, clamp(0.75 * smoothstep(-0.1, 1.05, u.y) * exp(-u.x * u.x * 1.6) + 0.55 * smoothstep(0.0, 0.8, -up), 0.0, 1.0) * p.glow); v *= 1.0 - p.edge * (0.50 * k * k * k + 0.5 * smoothstep(7.0 * px, 0.5, d));
          // The shine follows the rim at a small distance and ends in an arc.
          float arc = 0.04 - 0.20 * u.x * u.x, window = edge(18.0 * px - d) * edge((u.y - arc) * half_.y), t = clamp((u.y + 0.96) / (arc + 0.96), 0.0, 1.0); v = mix(v, float3(1.0), window * mix(0.60, 0.11, pow(t, 0.6)) * p.shine);
          float4 top = premul(clamp(v, 0.0, 1.0), s.a * edge(-d) * (1.0 - 0.75 * p.clear * (1.0 - k))); return over(top, premul(deep * 0.4, 0.7 * p.shadow * smoothstep(34.0, -16.0, sdBox(q - float2(0.0, 14.0 * px), half_, r) / px)));
        }
        float4 gel(FX fx, P p) {
          if (!fx.margin) return plate(fx, p);
          // In small previews letters are only a few pixels wide, so there the slope is taken close by.
          float4 s = fx.src(); float2 g = steep(fx, fx.uv, 1.0 + smoothstep(0.10, 0.35, fx.px)) * p.round; float3 n = normalize(float3(-g.x, g.y, 1.0)); float high = sqrt(max(cushion(fx, fx.uv), 0.0)), l = luma(plain(s)), up = n.y;
          float3 c = mix(p.color.rgb * mix(1.0, 0.45 + 0.75 * l, 0.6), plain(s), p.own), deep = c * c * 0.62 + c * 0.10, pale = mix(c, float3(1.0), 0.50) + 0.05;
          // Deep color where light comes in, pale where it gathers after passing through.
          float3 v = mix(c, deep, smoothstep(-0.25, 0.85, up)); float pool = smoothstep(0.0, 0.92, -up) * smoothstep(1.0, 0.80, -up * 0.98); v = mix(v, pale, clamp(pool * 0.95 + 0.20 * smoothstep(0.35, -0.3, up), 0.0, 1.0) * p.glow);
          // The outline: light is lost where the surface turns away.
          v *= 1.0 - p.edge * (0.55 * pow(1.0 - n.z, 2.5) + 0.5 * smoothstep(6.5, 0.5, high));
          // The window: a clean-edged band on the upper side, bright at its top and thinner below; and a small spark beside it.
          float along = clamp((up - 0.12) / 0.74, 0.0, 1.0), window = smoothstep(0.10, 0.17, up) * smoothstep(0.90, 0.72, abs(n.x)) * smoothstep(4.0, 7.5, high);
          v = mix(v, float3(1.0), window * mix(0.26, 0.96, along) * p.shine);
          float3 lamp = normalize(float3(-0.42, 0.48, 0.77)); v += pow(max(dot(n, lamp), 0.0), 140.0) * 0.8 * p.shine + pow(max(dot(n, normalize(float3(0.35, -0.70, 0.62))), 0.0), 26.0) * 0.30 * p.glow;
          float solid = 1.0 - p.clear * (0.80 - 0.45 * pow(1.0 - n.z, 1.5) - 0.7 * window * p.shine) ; float4 top = premul(clamp(v, 0.0, 1.0), s.a * clamp(solid, 0.0, 1.0));
          float shade = fx.pass(2, fx.uv - float2(0.0, 13.0) * fx.unit()).a * p.shadow * 0.75;
          return over(top, premul(deep * 0.55, shade * (1.0 - s.a * 0.6)));
        }
        """)

    static let holoFoil = EffectDef(
        "holoFoil", "Holographic Foil", .y2k,
        about: "Shiny rainbow foil like on trading cards and stickers: bands of color slide over silver while tiny facets flash. Covers a title or cutout, or shimmers over a picture.",
        tags: ["iridescent", "rainbow", "sticker", "trading card", "prism", "hologram", "shiny", "metallic", "title", "y2k", "2000s", "holo", "metal foil", "foil sticker", "trading cards", "shimmer", "chrome", "holographic"],
        params: [
            .percent("amount", "Foil", 80, 0...100, "How much of the surface is foil instead of picture"),
            .choice("pattern", "Pattern", "squares", [("smooth", "Smooth"), ("ice", "Cracked Ice"), ("squares", "Prism Squares"), ("glitter", "Fine Glitter"), ("stars", "Stars"), ("lines", "Light Pillars"), ("hearts", "Hearts")], "What is pressed into the foil"),
            .px("size", "Pattern Size", 110, 6...600, "Size of one facet or shape", slider: 12...240)
                .when("pattern", "ice", "squares", "glitter", "stars", "lines", "hearts"),
            .px("bands", "Rainbow Width", 620, 60...6000, "From one red to the next", slider: 150...2000),
            .percent("color", "Color", 75, 0...100, "From plain silver to full rainbow"),
            .percent("flash", "Flashes", 65, 0...100, "Facets that light up as the foil turns"),
            .percent("print", "Printed Picture", 80, 0...100, "How much of the picture's own color is printed on the foil"),
            .angle("angle", "Angle", 30, "The way the rainbow runs"),
            .number("speed", "Speed", 0.5, 0...5, .times, "How fast the foil is tilted; 0 holds it still"),
        ],
        presets: [
            EffectPreset("Trading Card", ["pattern": "stars", "amount": 70, "size": 80]),
            EffectPreset("Cracked Ice", ["pattern": "ice", "size": 90, "color": 90, "print": 45]),
            EffectPreset("Soft Pearl", ["pattern": "smooth", "color": 45, "flash": 20, "bands": 1100, "print": 30]),
            EffectPreset("Wrapping Paper", ["pattern": "hearts", "size": 80, "color": 85, "print": 20]),
            EffectPreset("Pillars", ["pattern": "lines", "size": 26, "angle": 0, "bands": 420, "print": 60]),
        ],
        passes: [.blur(scale: 0.5) { _ in 2.5 }, .run("foil")],
        animated: true, stage: .title,
        shader: """
        // Every facet leans its own way. xy: the lean, z: a number of its own, w: how near its edge, in pixels.
        static float4 facet(FX fx, P p, float2 q) {
          float s = max(p.size, 2.0);
          if (p.pattern == 1) {
            float4 c = cells(q / s, 1.0); float2 h = hash22(c.zw + 3.0), n = q / s - c.zw - 0.5;
            // Long splinters inside each piece, like ice that has been struck.
            float a = h.x * TAU, k = floor(dot(n, float2(cos(a), sin(a))) * (2.0 + 3.0 * h.y)); return float4((mix(hash22(c.zw + 31.0), hash22(c.zw + k * 7.0), 0.45) * 2.0 - 1.0) * 0.8, h.y, (c.y - c.x) * s * 0.5);
          }
          if (p.pattern == 2) {
            float2 g = q / s, i = floor(g), f = fract(g) - 0.5; float2 t = abs(f.x) > abs(f.y) ? float2(sign(f.x), 0.0) : float2(0.0, sign(f.y));
            float flip = fmod(abs(i.x + i.y), 2.0) * 2.0 - 1.0; return float4(t * flip, hash12(i * 4.0 + t), min(abs(abs(f.x) - abs(f.y)) * 0.7, 0.5 - max(abs(f.x), abs(f.y))) * s);
          }
          if (p.pattern == 3) { float2 i = floor(q / max(s * 0.11, max(1.2, 2.4 * fx.px))); float3 h = hash32(i); return float4(h.xy * 2.0 - 1.0, h.z, 9.0); }
          if (p.pattern == 4 || p.pattern == 6) {
            float2 g = q / s; g.x += 0.5 * fmod(floor(g.y), 2.0); float2 i = floor(g), f = fract(g) - 0.5; float2 h = hash22(i); f = turn(f, p.pattern == 4 ? (h.x - 0.5) * 1.2 : 0.0);
            float r = 0.27 + 0.13 * h.y, d = p.pattern == 4 ? (sdStar(f, r, 5, 0.58) - 0.012) : sdHeart(f / (r * 1.7)) * r * 1.7;
            // A shape has a lit and a shaded half to each of its rays.
            float ray = p.pattern == 4 ? floor((atan2(f.x, -f.y) / TAU + 0.5) * 10.0) : step(0.0, f.x) + 2.0; return d < 0.0 ? float4(hash22(i + ray * 3.1) * 2.0 - 1.0, h.x, -d * s) : float4(float2(-0.2, 0.1), 0.5, d * s);
          }
          if (p.pattern == 5) { float i = floor(q.x / max(s * 0.5, 1.0)), h = hash11(i + 7.0); return float4(h * 2.0 - 1.0, 0.0, hash11(i + 90.0), 9.0); }
          return float4(0.0, 0.0, 0.5, 9.0);
        }
        float4 foil(FX fx, P p) {
          float4 s = fx.src(); if (s.a < 0.002) return 0.0;
          float2 e = 2.0 * fx.unit(), q = fx.pos; float3 own = plain(s); float l = luma(own);
          // Print and outline are pressed into the foil a little, so colors break along edges.
          float2 dent = float2(luma(fx.pass(0, fx.uv + float2(e.x, 0.0)).rgb) - luma(fx.pass(0, fx.uv - float2(e.x, 0.0)).rgb), luma(fx.pass(0, fx.uv + float2(0.0, e.y)).rgb) - luma(fx.pass(0, fx.uv - float2(0.0, e.y)).rgb));
          float4 f = facet(fx, p, q); float t = fx.time * p.speed; float2 tilt = float2(sin(t * 1.3), cos(t * 0.9 + 0.6)), dir = float2(cos(p.angle), sin(p.angle));
          float2 warp = noise2(float3(q / fx.px / 520.0, t * 0.25)), lean = f.xy * 0.62 + dent * 1.4 + warp * 0.35;
          float phase = dot(q, dir) / p.bands + dot(lean, float2(0.42, 0.34)) + dot(tilt, dir) * 0.42 + 0.10 * l + dot(q, f.xy) / max(p.size, 2.0) * 0.09;
          // Bright silver, with the light and shade of a sheet that is not quite flat.
          float sheen = 0.5 + 0.5 * cos(TAU * (phase * 0.5 + warp.x * 0.5 + 0.1)), metal = 0.60 + 0.36 * sheen * sheen + 0.16 * f.x * tilt.x + 0.10 * f.y;
          float3 rain = 0.56 + 0.44 * cos(TAU * (phase + float3(0.02, 0.33, 0.62))); rain = mix(rain, rain * rain * 1.2 + 0.10, 0.5);
          float3 c = float3(metal) * mix(float3(0.96, 0.98, 1.04), rain * 1.36 + 0.10, p.color);
          // A facet flashes when it leans exactly toward the light.
          float aim = dot(normalize(float3(lean, 1.0)), normalize(float3(-tilt * 0.55 + (f.z - 0.5) * 0.5, 1.0))), hit = pow(clamp(aim, 0.0, 1.0), p.pattern == 0 ? 40.0 : 90.0);
          c += (0.35 + 0.65 * mix(float3(1.0), rain * 1.2, 0.35 * p.color)) * hit * hit * p.flash * (p.pattern == 0 ? 0.30 : 0.75);
          // Thin bright seams between the facets, and one soft glare that sweeps across.
          c += smoothstep(1.6, 0.0, f.w / fx.px) * 0.22 * p.flash; float g = fract(dot(q / fx.size, normalize(float2(1.0, 0.45))) * 0.7 - t * 0.22); c += exp(-pow((g - 0.5) * 9.0, 2.0)) * 0.30 * p.flash;
          // Ink lies on the foil: dark parts stay dark, colors tint the shine, and only white paper shows it bare. Titles and
          // cutouts are meant to be foil themselves, so they get a thinner print.
          float print = p.print * (fx.margin ? 0.5 : 1.0), ink = print * (1.0 - smoothstep(0.80, 1.0, min(own.r, min(own.g, own.b)))); c = mix(c, c * (own * 1.05 + 0.10) + own * 0.42, ink); c *= mix(1.0, smoothstep(-0.2, 0.45, l), 0.6 * print);
          return premul(clamp(mix(own, c, p.amount), 0.0, 1.0), s.a);
        }
        """)
}
