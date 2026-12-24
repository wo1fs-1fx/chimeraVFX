import EditCore

/// The distortions that put a pane of glass in front of the picture.
enum GlassEffects {
    static let all: [EffectDef] = [ribbedGlass, frostedGlass, rainOnGlass, glassTiles, magnifier]

    /// Metal the panes share.
    private static let glass = DistortEffects.bends + """
    // How much each color takes of a sample whose place in the spread is x (-1…1): red bends least, blue most. No spread, no colors.
    static float3 prism(float x, float spread) { return mix(float3(1.0), 0.05 + saturate(1.0 - abs(x - float3(-0.62, 0.0, 0.62)) * 1.6), saturate(spread)); }
    // What is behind the glass. Pictures go on beyond their edge, mirrored; titles (free_) have only their own room there.
    static float4 pane(FX fx, float2 uv, bool free_) { return free_ ? fx.src(uv) : beyond(fx, uv, 2) * (outside(uv) ? firm(fx, uv) : 1.0); }
    // The same for the softened copy that step i made. Near a photo's edge it has mixed with the clear room around the clip, which is undone here.
    static float4 soft(FX fx, int i, float2 uv, bool free_) {
      if (free_) return fx.pass(i, uv);
      float2 at = fx.wrap(uv, 2), d = min(at, 1.0 - at) * fx.size / fx.px; float4 c = fx.pass(i, at) * (outside(uv) ? firm(fx, uv) : 1.0);
      if (fx.margin) c /= mix(1.0, max(c.a, 0.01), firm(fx, at) * smoothstep(200.0, 100.0, min(d.x, d.y)));
      return c;
    }
    // The pane is as large as a photo: beside it stays what was there, a shadow perhaps. Titles may be bent out into the room around them.
    static bool beside(FX fx, bool free_) { return fx.margin && !free_ && outside(fx.uv); }
    """

    static let ribbedGlass = EffectDef(
        "ribbedGlass", "Ribbed Glass", .distort,
        about: "A pane of fluted glass in front of the picture: every rib shows its own squeezed slice, with soft light along the ribs.",
        tags: ["fluted", "reeded", "glass", "stripes", "refraction", "lines", "modern", "gradient", "privacy glass", "prism"],
        params: [
            .percent("amount", "Refraction", 60, 0...150, "How much wider than itself the slice in each rib is"),
            .px("width", "Rib Width", 72, 2...2000, "From one groove to the next", slider: 8...300),
            .angle("angle", "Angle", 0, "0 is upright, 90 lies flat"),
            .choice("shape", "Shape", "round", [("round", "Round"), ("wave", "Wavy"), ("sharp", "Sharp"), ("steps", "Slanted")],
                    "Round ribs have a dark groove between them, wavy ones flow into each other, sharp ones split the picture in two"),
            .px("soft", "Softness", 14, 0...400, "Blurs what is behind the glass", slider: 0...100),
            .percent("shine", "Light", 60, 0...100, "Highlights and shadows on the ribs"),
            .percent("fringe", "Color Fringe", 45, 0...100, "Rainbow edges where the glass bends most"),
            .percent("uneven", "Unevenness", 12, 0...100, "Hand-made glass: ribs of different strength that wander a little"),
            .px("speed", "Slide", 0, -4000...4000, "Moves the pane sideways, so many pixels each second", slider: -300...300),
        ],
        presets: [
            EffectPreset("Fine Reeds", ["width": 26, "amount": 90, "soft": 8]), EffectPreset("Wide Columns", ["width": 210, "amount": 55, "soft": 22, "shine": 75, "uneven": 0]),
            EffectPreset("Wavy Glass", ["shape": "wave", "width": 130, "amount": 80, "soft": 10, "uneven": 70, "fringe": 60]),
            EffectPreset("Diagonal Prisms", ["shape": "sharp", "width": 90, "angle": 35, "amount": 70, "soft": 4, "fringe": 90]),
            EffectPreset("Soft Gradient", ["shape": "steps", "width": 120, "amount": 120, "soft": 90, "fringe": 20, "shine": 45]),
        ],
        passes: [.blur(scale: 0.5, input: -1) { $0["soft"] }, .blur(scale: 0.125, input: -1) { _ in 150 }, .run("effect")],
        assets: [.blueNoise],
        animated: true, still: { $0["speed"] == 0 },
        margin: { $0["amount"] / 100 * $0["width"] * ($0.text("shape") == "round" ? 3 : 1.5) + $0["soft"] }, // round ribs bend most
        shader: glass + DistortEffects.stagger + """
        // The slope of a rib's surface at s (-1…1 across it).
        static float tilt(float s, int shape) {
          if (shape == 1) return sin(s * PI) * 1.25;
          if (shape == 2) return clamp(s * 14.0, -1.0, 1.0) * 1.1;
          if (shape == 3) return s * 1.3;
          return s / sqrt(1.09 - s * s) * 0.92;
        }
        float4 effect(FX fx, P p) {
          float2 across = float2(cos(p.angle), sin(p.angle)), along = float2(-across.y, across.x), q = fx.pos - fx.size * 0.5; bool free_ = loose(fx);
          float y = dot(q, along) / p.width, x = (dot(q, across) - p.speed * fx.time) / p.width;
          x += p.uneven * 0.55 * swell(float3(x * 0.13, y * 0.11, 3.0));
          // Samples across one pixel, so grooves stay clean; at the same time they fan out in the glass, which parts the colors.
          float px = max(fwidth(x), 1e-5), shift = stagger(fx), a = 0.0; if (beside(fx, free_)) return fx.src();
          float3 sum = 0.0, weight = 0.0; const int n = 12;
          for (int j = 0; j < n; j++) {
            float t = (float(j) + shift) / float(n) * 2.0 - 1.0, xj = x + t * px * 0.6, i = floor(xj), s = (xj - i) * 2.0 - 1.0, k = tilt(s, p.shape);
            float deep = p.amount * p.width * (1.0 + p.uneven * (hash11(i + 7.0) - 0.5));
            float2 uv = fx.uv + across * k * deep * (1.0 + t * 0.22 * p.fringe * min(abs(k), 1.5)) / fx.size;
            float4 c = p.soft < 0.75 ? pane(fx, uv, free_) : soft(fx, 0, uv, free_);
            // Light from the left. What shines on the ribs has the colors of what is around them.
            float3 nrm = normalize(float3(k, 0.0, 1.0)), glow = soft(fx, 1, fx.uv - across * nrm.x * 0.22, free_).rgb;
            float line = pow(saturate(dot(nrm, float3(-0.62, 0.0, 0.785))), 90.0), wide = pow(saturate(dot(nrm, float3(-0.8, 0.0, 0.6))), 7.0);
            float back = pow(saturate(dot(nrm, float3(0.74, 0.0, 0.673))), 60.0);
            float groove = p.shape == 1 ? 0.0 : smoothstep(0.84, 1.0, abs(s)), even = 0.8 + 0.3 * swell(float3(i * 1.7, y * 0.12, 9.0));
            c.rgb *= 1.0 - (saturate(nrm.x) * 0.34 + groove * 0.4) * p.shine;
            c.rgb += (c.a - c.rgb) * clamp((glow * 1.1 + 0.22) * (line * 0.75 + wide * 0.28 + back * 0.3) * even * p.shine, 0.0, 1.0);
            float3 w = prism(t, p.fringe * abs(k) * 1.4);
            sum += c.rgb * w; weight += w; a += c.a;
          }
          return float4(sum / weight, a / float(n));
        }
        """)

    static let frostedGlass = EffectDef(
        "frostedGlass", "Frosted Glass", .distort,
        about: "The picture behind matte glass: soft, a little milky, with a fine grain that catches the light. Can leave the middle clear.",
        tags: ["blur", "matte", "ice", "privacy", "frozen", "window", "bathroom", "shower door", "milky", "panel"],
        params: [
            .px("blur", "Blur", 44, 0...600, "How far things behind the glass melt together", slider: 0...200),
            .percent("grain", "Grain", 55, 0...100, "How rough the surface is"),
            .px("size", "Grain Size", 5, 1...400, "How coarse the surface is", slider: 2...80),
            .choice("surface", "Surface", "fine", [("fine", "Sandblasted"), ("pebbles", "Pebbled"), ("ice", "Ice")], "Fine and even, like bathroom windows, or grown like ice"),
            .percent("frost", "Frost", 16, 0...100, "Turns the glass milky"),
            .color("color", "Tint", "#EAF4FF", "The color of the milky glass"),
            .percent("open", "Clear Middle", 0, 0...100, "Wipes the middle free, so the frost creeps in from the edges"),
        ],
        presets: [
            EffectPreset("Bathroom Window", ["surface": "pebbles", "size": 34, "blur": 16, "grain": 90, "frost": 10]),
            EffectPreset("Frozen Over", ["surface": "ice", "size": 80, "blur": 22, "grain": 100, "frost": 50, "open": 52]),
            EffectPreset("Soft Panel", ["blur": 90, "grain": 14, "size": 2, "frost": 26]), EffectPreset("Smoked Glass", ["blur": 34, "color": "#1B1512", "frost": 52, "grain": 40]),
        ],
        passes: [.blur(scale: 0.5, input: -1) { $0["blur"] }, .run("ice"), .run("effect")],
        margin: { $0["blur"] * 1.5 + $0["size"] },
        shader: glass + """
        // Ice grows in needles, which stand at 60 degrees to each other.
        static float needles(float2 q) {
          float h = 0.0; q += 0.7 * float2(swell(float3(q * 0.3, 1.0)), swell(float3(q * 0.3, 8.0)));
          for (int k = 0; k < 6; k++) {
            float2 r = turn(q * (k < 3 ? 1.0 : 2.1), float(k) * PI / 3.0 + (k < 3 ? 0.0 : 0.4));
            float n = 1.0 - min(abs(swell(float3(r * float2(0.34, 2.3), float(k) * 7.0))) * 1.5, 1.0); n *= n;
            h = max(h, n * n * (0.65 + 0.7 * swell(float3(r * float2(0.5, 0.8), float(k) * 3.0 + 20.0))) * (k < 3 ? 1.0 : 0.75));
          }
          return h;
        }
        // Ice takes long to work out, so its height is made once and the slope is read from it.
        float4 ice(FX fx, P p) { return float4(p.surface == 2 ? needles(fx.pos / p.size) : 0.0, 0.0, 0.0, 1.0); }
        // The slope of the surface: x and y, and how high it is.
        static float3 slopes(FX fx, P p) {
          float2 q = fx.pos / p.size;
          if (p.surface == 0) return float3(swell(float3(q, 1.0)), swell(float3(q, 5.0)), 0.5) * 1.5;
          if (p.surface == 2) {
            float e = 0.06, h = fx.prev().x; float2 s = e * p.size / fx.size, a = fx.prev(fx.uv + float2(s.x, 0.0)).xw, b = fx.prev(fx.uv + float2(0.0, s.y)).xw;
            return float3((float2(a.y > 0.01 ? a.x / a.y : h, b.y > 0.01 ? b.x / b.y : h) - h) / e * 0.45, h); // flat where the room ends
          }
          // Pebbles are little domes that press against each other.
          float2 i = floor(q), f = q - i, at = 0.0; float near = 9.0;
          for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
            float2 g = float2(x, y), d = g + hash22(i + g) - f; float r = dot(d, d);
            if (r < near) { near = r; at = d; }
          }
          return float3(-at * 1.6, 1.0 - sqrt(near));
        }
        float4 effect(FX fx, P p) {
          bool ice = p.surface == 2, free_ = loose(fx); if (beside(fx, free_)) return fx.src();
          float3 n = slopes(fx, p);
          // The frost creeps in from the edges, needles first.
          float2 m = abs(fx.uv - 0.5) * 2.0; if (free_) m.x *= 0.7; // on titles less from the sides, or the first and last letters are lost
          float in_ = length(pow(m, 2.6)) + 0.22 * swells(float3(fx.centered() * 3.4, 4.0), 4) + (ice ? 0.5 * n.z : 0.0);
          float cover = p.open <= 0.0 ? 1.0 : smoothstep(p.open * 1.05, p.open * 1.05 + 0.4, in_);
          float reach = p.surface == 0 ? 6.0 * fx.px + p.blur * 0.55 : p.size * (ice ? 0.35 : 0.9) + p.blur * 0.25;
          float2 uv = fx.uv + n.xy * p.grain * reach * cover / fx.size;
          float4 c = mix(pane(fx, uv, free_), soft(fx, 0, uv, free_), smoothstep(0.0, 0.6, cover) * step(0.5, p.blur));
          float lit = dot(n.xy, float2(-0.6, -0.8)) * p.grain * cover;
          c.rgb *= 1.0 + clamp(lit * (p.surface == 0 ? 0.07 : 0.2), -0.3, 0.3);
          float milk = p.frost * cover * (ice ? 0.55 + 1.1 * n.z : 1.0); milk = min(milk, 1.0) - 0.1 * pow(min(milk, 1.0), 5.0); // even milk glass lets shadows through
          c.rgb = mix(c.rgb, p.color.rgb * c.a, max(milk, 0.0));
          c.rgb += (c.a - c.rgb) * clamp(pow(max(lit, 0.0), 2.0) * (p.surface == 0 ? 0.1 : (ice ? 0.14 : 0.4)), 0.0, 0.8);
          return c;
        }
        """)

    static let rainOnGlass = EffectDef(
        "rainOnGlass", "Rain on Glass", .distort,
        about: "Looking out of a wet window: drops sit on the glass and run down, showing the world upside down, while the picture behind is soft.",
        tags: ["raindrops", "window", "wet", "water", "storm", "drizzle", "steam", "condensation", "sad", "cozy"],
        params: [
            .percent("rain", "Rain", 60, 0...100, "How many drops there are"),
            .percent("size", "Drop Size", 100, 40...250, "How large all the drops are"),
            .number("speed", "Speed", 1, 0...10, .times, "How fast drops run and come and go; 0 leaves them hanging", slider: 0...3),
            .px("blur", "Background Blur", 26, 0...400, "How soft the world behind the glass is", slider: 0...120),
            .percent("mist", "Mist", 16, 0...100, "Steam on the glass, which running drops wipe away"),
            .percent("run", "Running Drops", 60, 0...100, "How many of them run down"),
            .percent("shine", "Shine", 60, 0...100, "Highlights and dark rims of the drops"),
        ],
        presets: [
            EffectPreset("Drizzle", ["rain": 40, "size": 70, "run": 25, "blur": 26, "speed": 0.7]), EffectPreset("Downpour", ["rain": 100, "size": 125, "run": 100, "speed": 2, "blur": 46]),
            EffectPreset("Steamed Up", ["mist": 62, "blur": 70, "run": 80, "rain": 45]), EffectPreset("After the Rain", ["speed": 0, "rain": 85, "run": 35, "mist": 6]),
        ],
        // 0: what is far behind. 1: the picture as small as a drop shows it.
        passes: [.blur(scale: 0.5, input: -1) { $0["blur"] }, .blur(scale: 0.25, input: -1) { _ in 9 }, .run("effect")],
        animated: true,
        margin: { $0["blur"] * 1.5 },
        shader: glass + """
        // Water at a place: x and y say where in its drop (-1…1), z how much water, w how clean the glass has been wiped.
        static float4 wetter(float4 a, float4 b) { return float4(b.z > a.z ? b.xy : a.xy, max(a.z, b.z), max(a.w, b.w)); }
        static float4 drop(float2 d, float r, float soft) {
          float l = length(d) / r; return float4(d / r, smoothstep(1.0, 1.0 - soft / r, l), 0.0);
        }
        // Small drops that hang where they are, grow, and dry up. q counts cells.
        static float4 beads(float2 q, float t, float many, float px, float seed) {
          float2 i = floor(q), f = q - i; float3 h = hash32(i + seed); float life = t * (0.05 + 0.08 * h.x) + h.y, turn_ = floor(life);
          h = hash33(float3(i, turn_ + seed)); life -= turn_;
          if (h.z >= many) return 0.0;
          float r = mix(0.12, 0.38, h.x * h.x) * smoothstep(0.0, 0.08, life) * smoothstep(1.0, 0.7, life);
          float2 d = f - mix(float2(0.4), float2(0.6), hash22(i + turn_ * 3.1 + seed));
          d *= 1.0 + 0.2 * float2(swell(float3(q * 2.1, seed)), swell(float3(q * 2.1, seed + 5.0))); // no drop is quite round
          return r < 0.02 ? 0.0 : drop(d, r, px * 1.5 + 0.02);
        }
        // Drops that run down their column in fits and starts, and what they leave behind. q: x in columns, y as far as x.
        static float4 runners(float2 q, float t, float high, float many, float px, float seed) {
          float i = floor(q.x), x = q.x - i; float3 h = hash31(i * 1.31 + seed); float run = t * (0.07 + 0.07 * h.x) + h.y * 7.0, n = floor(run), f = run - n;
          h = hash32(float2(i, n) + seed);
          if (h.z >= many) return 0.0;
          float y = (f + 0.05 * sin(f * TAU * 3.0 + h.x * 9.0)) * (high + 9.0) - 1.0; // stops and goes on
          float lane = 0.5 + 0.2 * (h.x - 0.5) + 0.13 * sin(q.y * 0.9 + h.y * 20.0) + 0.05 * sin(q.y * 2.7 + h.x * 20.0);
          float2 d = float2(x - lane, q.y - y); float r = mix(0.15, 0.24, h.y);
          float2 shape = d; if (d.y < 0.0) { shape.y *= 0.62; shape.x *= 1.0 + 0.5 * saturate(-d.y / r * 0.6); } // drawn out to the top
          float4 w = drop(shape, r, px * 1.5 + 0.02);
          // The wiped lane closes again with time; beads that broke off sit in it.
          float behind = -d.y; if (behind < 0.0) return w;
          float age = behind / 9.0, wide = r * mix(0.75, 0.35, saturate(age));
          w.w = smoothstep(wide, wide * 0.55, abs(d.x)) * smoothstep(1.0, 0.25, age) * smoothstep(0.0, r, behind);
          float cell = floor(q.y * 2.6), left = hash12(float2(cell, i + n * 7.0 + seed)); float2 b = float2(d.x + (left - 0.5) * 0.09, (q.y * 2.6 - cell - 0.5) / 2.6);
          float small = r * mix(0.2, 0.52, left) * smoothstep(1.0, 0.5, age) * step(0.3, left);
          return behind > r * 1.3 && small > 0.01 ? wetter(w, drop(b, small, px * 1.5 + 0.02)) : w;
        }
        float4 effect(FX fx, P p) {
          float unit = fx.px * p.size, t = fx.time * p.speed + 40.0; float2 q = fx.pos / unit; bool free_ = loose(fx); if (beside(fx, free_)) return fx.src();
          float4 w = 0.0; float many = p.rain;
          w = wetter(w, runners(q / 150.0, t, fx.size.y / unit / 150.0, p.run * min(many * 1.6, 1.0), 1.0 / unit / 150.0, 1.0));
          w = wetter(w, runners(q / 84.0 + 0.37, t * 1.3, fx.size.y / unit / 84.0, p.run * min(many * 1.3, 0.9), 1.0 / unit / 84.0, 9.0));
          // Hanging drops are gone where one has just run past.
          float4 b = beads(q / 92.0, t, many * 0.8, 1.0 / unit / 92.0, 3.0);
          b = wetter(b, beads(turn(q, 0.5) / 47.0, t, many * 0.9, 1.0 / unit / 47.0, 5.0)); b = wetter(b, beads(turn(q, 1.1) / 23.0, t, many, 1.0 / unit / 23.0, 7.0));
          b.z *= 1.0 - w.w; w = wetter(w, b);

          float wiped = max(w.w, 0.0);
          float4 far = mix(soft(fx, 0, fx.uv, free_), soft(fx, 1, fx.uv, free_), wiped * 0.8);
          far.rgb = mix(far.rgb, (0.72 + 0.2 * luma(far.rgb)) * float3(0.93, 0.97, 1.0) * far.a, p.mist * (1.0 - wiped));
          if (w.z <= 0.0) return far;
          // A drop is a strong little lens: the whole surroundings upside down, squeezed most at its rim.
          float l = min(length(w.xy), 1.0), dome = sqrt(max(1.0 - l * l, 0.0));
          float2 look = fx.uv - w.xy * (0.16 + 0.22 * l * l) * float2(1.0 / fx.aspect, 1.0);
          float4 c = soft(fx, 1, look, free_);
          c.rgb *= mix(1.0, (0.5 + 0.62 * smoothstep(0.0, 0.75, dome)) * (1.0 + 0.3 * w.y), p.shine);
          float glint = smoothstep(0.3, 0.1, length(w.xy - float2(-0.36, -0.42))) + 0.45 * smoothstep(0.42, 0.0, length(w.xy - float2(0.25, 0.55)));
          c.rgb += (c.a - c.rgb) * clamp(glint * 0.75 * p.shine, 0.0, 1.0);
          return mix(far, c, w.z);
        }
        """)

    static let glassTiles = EffectDef(
        "glassTiles", "Glass Blocks", .distort,
        about: "A wall of thick glass blocks: each one shows its own bent piece of the picture, with light in its edges.",
        tags: ["bricks", "tiles", "squares", "wall", "refraction", "mosaic", "80s", "bathroom", "cube", "insect eye", "fly eye", "lenses"],
        params: [
            .percent("amount", "Refraction", 65, -100...150, "How much each block bends the picture; negative turns it over"),
            .px("size", "Block Size", 180, 6...4000, "From one joint to the next", slider: 30...540),
            .px("gap", "Gap", 7, 0...400, "The joint between the blocks", slider: 0...60),
            .color("color", "Joint Color", "#1A2024", "What shows between the blocks"),
            .percent("round", "Rounding", 22, 0...100, "How round the corners are"),
            .percent("ripple", "Wavy Surface", 45, 0...100, "Old glass is never quite flat"),
            .px("blur", "Blur", 6, 0...200, "Softens what is behind the glass", slider: 0...60),
            .percent("shine", "Light", 65, 0...100, "Highlights and shadows on the edges"),
            .percent("tint", "Green Edges", 40, 0...100, "Thick glass looks green"),
        ],
        presets: [
            EffectPreset("Small Mosaic", ["size": 64, "gap": 3, "ripple": 10, "amount": 80]),
            EffectPreset("Old Bathhouse", ["size": 230, "gap": 16, "color": "#C9C6BD", "ripple": 100, "blur": 10, "tint": 75]),
            EffectPreset("Clear Cubes", ["size": 270, "gap": 0, "round": 4, "ripple": 0, "blur": 0, "tint": 0, "amount": 110]),
            EffectPreset("Candy", ["amount": -46, "size": 120, "ripple": 0, "round": 60, "gap": 9]),
            EffectPreset("Upside Down", ["amount": -100, "size": 240, "ripple": 10, "round": 35]),
            EffectPreset("Insect Eye", ["amount": 150, "size": 124, "gap": 5, "round": 100, "ripple": 0, "blur": 0, "tint": 0, "color": "#07070A"]),
        ],
        passes: [.blur(scale: 0.5, input: -1) { $0["blur"] }, .blur(scale: 0.125, input: -1) { _ in 90 }, .run("effect")],
        margin: { abs($0["amount"]) / 100 * $0["size"] + $0["blur"] },
        shader: glass + """
        float4 effect(FX fx, P p) {
          bool sharp = p.blur < 0.75, free_ = loose(fx); if (beside(fx, free_)) return fx.src();
          // Whole blocks, centered, so that the wall ends evenly on all sides.
          float2 q = (fx.pos - fx.size * 0.5) / p.size + 0.5, i = floor(q), s = (q - i) * 2.0 - 1.0; float px = 2.0 / p.size;
          float2 mid = i * p.size / fx.size + 0.5;
          float gap = p.gap / p.size, r = p.round * (1.0 - gap); float2 half_ = max(1.0 - gap, 0.02); float d = sdBox(s, half_, r); // 0 on the block's rim, negative inside
          // The surface: a pillow that falls off steeply near the rim, plus the waves of the glass.
          float rim = saturate(1.0 + d / 0.34), steep = rim * rim * rim; float e = 0.01;
          float2 out_ = float2(sdBox(s + float2(e, 0), half_, r) - sdBox(s - float2(e, 0), half_, r), sdBox(s + float2(0, e), half_, r) - sdBox(s - float2(0, e), half_, r));
          out_ = normalize(out_ + s * 1e-3 + 1e-6);
          float3 w = float3(s * 0.9 + hash22(i) * 40.0, 1.0); float2 wave = float2(swell(w), swell(w + 7.7)) * p.ripple;
          float2 push = s * 0.55 + out_ * steep * 0.8 + wave * 0.55; float power = p.amount * (p.amount < 0.0 ? 4.0 : 1.6);
          float2 uv = mid + (s + push * power) * 0.5 * p.size / fx.size;
          float2 fringe = out_ * steep * 0.05 * p.size / fx.size * abs(p.amount);
          float4 c = sharp ? pane(fx, uv, free_) : soft(fx, 0, uv, free_);
          float3 lo = (sharp ? pane(fx, uv - fringe, free_) : soft(fx, 0, uv - fringe, free_)).rgb, hi = (sharp ? pane(fx, uv + fringe, free_) : soft(fx, 0, uv + fringe, free_)).rgb;
          c.rgb = float3(lo.r, c.g, hi.b);
          float3 glow = soft(fx, 1, uv, free_).rgb;
          c.rgb = mix(c.rgb, glow, steep * 0.45 * step(0.5, p.blur));
          c.rgb *= mix(float3(1.0), float3(0.72, 0.98, 0.86), p.tint * (0.35 + 0.65 * rim));
          // Light from the top left on the outer edge, and back from the opposite inner one.
          float side = dot(out_, float2(-0.55, -0.83)), lip = smoothstep(-0.13, -0.02, d) * smoothstep(px, -px, d), inner = smoothstep(0.1, 0.0, abs(d + 0.24));
          c.rgb *= 1.0 - p.shine * (steep * 0.42 * saturate(-side + 0.35) + inner * 0.16 * saturate(side));
          float light = lip * (saturate(side) * 0.85 + 0.12) + (inner * 0.3 + lip * 0.25) * saturate(-side);
          light += 0.1 * smoothstep(0.5, 0.0, abs(s.x + s.y * 0.6 + 0.55)) * (1.0 - rim); // a band across the whole block
          c.rgb += (c.a - c.rgb) * clamp(light * (0.55 + glow * 0.7) * p.shine, 0.0, 1.0);
          if (free_) c *= smoothstep(0.02, 0.22, fx.pass(1, fx.uv).a); // blocks far from a title would only catch stray bits of it
          float block = smoothstep(px, -px, d);
          float3 joint = p.color.rgb * (0.75 + 0.35 * saturate(d / max(gap, 0.01)));
          return p.gap > 0.0 ? mix(float4(joint * p.color.a, p.color.a) * (free_ ? 0.0 : c.a), c, block) : c; // a title has no wall around it, so nothing shows between its blocks
        }
        """)

    static let magnifier = EffectDef(
        "magnifier", "Magnifier", .distort,
        about: "A round magnifying glass over one spot, with a rim and a shadow. Keyframe the spot to look around; use it to show details.",
        tags: ["magnifying glass", "loupe", "zoom", "lens", "detail", "callout", "highlight", "search", "tutorial", "circle", "enlarge"],
        params: [
            .number("zoom", "Zoom", 2, 0.1...40, .times, "How much larger things look", slider: 1...8),
            .spot("center", "Center", 50, 50, "Where the glass is held"),
            .percent("size", "Size", 58, 10...120, "Across, compared with the picture's shorter side"),
            .percent("curve", "Curvature", 45, 0...100, "How much the glass bends the picture near its rim"),
            .px("rim", "Rim", 14, 0...400, "How thick the metal around it is", slider: 0...60),
            .color("color", "Rim Color", "#E9ECEF", "The color of the metal around the glass"),
            .percent("shadow", "Shadow", 60, 0...100, "Lifts the glass off the picture"),
            .percent("shine", "Shine", 45, 0...100, "Reflections on the glass and the rim"),
            .percent("dim", "Dim the Rest", 0, 0...100, "Darkens everything around the glass"),
        ],
        presets: [
            EffectPreset("Clean Callout", ["curve": 0, "rim": 6, "color": "#FFFFFF", "shine": 0, "shadow": 45, "dim": 25]),
            EffectPreset("Brass Loupe", ["color": "#C99A3F", "rim": 30, "curve": 65, "shine": 80]),
            EffectPreset("Water Drop", ["rim": 0, "curve": 100, "size": 44, "zoom": 1.7, "shine": 90, "shadow": 80]),
            EffectPreset("Spy Glass", ["dim": 92, "size": 86, "zoom": 2.4, "rim": 22, "color": "#1B1B1D"]),
        ],
        // The glass may hang over the edge.
        margin: { v in
            let at: Vec2 = v.point("center"), near: Double = min(at.x, 100 - at.x, at.y, 100 - at.y), over: Double = v["size"] * 0.7 - near
            return over > 0 ? over * 10.8 + v["rim"] : 0
        },
        shader: glass + """
        // Smooth and sharp enlarging: a curve through four pixels each way instead of a straight line between two, read with 9 samples.
        // (After Matt Pettineo, MIT license: see THIRD-PARTY.txt.)
        static float4 enlarged(FX fx, float2 uv, int edges) {
          float2 q = uv * fx.size - 0.5, i = floor(q), f = q - i;
          float2 a = f * (-0.5 + f * (1.0 - 0.5 * f)), b = 1.0 + f * f * (1.5 * f - 2.5), c = f * (0.5 + f * (2.0 - 1.5 * f)), d = f * f * (0.5 * f - 0.5), m = b + c;
          float2 x[3] = { i - 0.5, i + 0.5 + c / m, i + 2.5 }, w[3] = { a, m, d }; float4 s = 0.0;
          for (int y = 0; y < 3; y++) for (int k = 0; k < 3; k++) s += fx.src(float2(x[k].x, x[y].y) / fx.size, edges) * w[k].x * w[y].y;
          return clamp(s, 0.0, max(s.a, 0.0));
        }
        float4 effect(FX fx, P p) {
          float2 at = p.center * fx.size, q = fx.pos - at; float R = 0.5 * p.size * min(fx.size.x, fx.size.y), r = length(q), d = r - R;
          float4 c = fx.src(); float band = max(p.rim, 0.0);
          // The shadow falls down and gets wider with the size of the glass.
          float2 low = q - float2(0.03, 0.085) * R; float dark = p.shadow * 0.62 * exp(-max(length(low) - R - band, 0.0) / (R * 0.075));
          c = float4(c.rgb * (1.0 - p.dim * 0.92) * (1.0 - dark), mix(c.a, 1.0, dark));
          float x = clamp(r / R, 0.0, 1.0), z = p.zoom / (1.0 + p.curve * (p.zoom * 1.3) * pow(x, 6.0) * 0.8); // the zoom fades towards the rim
          float2 uv = p.center + q / z / fx.size, spread = q / R * p.curve * pow(x, 4.0) * 0.006 * R / fx.size * 2.0;
          float2 dx = dfdx(uv), dy = dfdy(uv); if (d > band + 1.0) return c;
          int edges = fx.margin ? 0 : 2; float4 g = p.zoom > 1.15 ? enlarged(fx, uv, edges) : bent(fx, uv, dx, dy, edges);
          if (p.curve > 0.0 && x > 0.4) { g.r = fx.src(uv - spread, edges).r * 0.75 + g.r * 0.25; g.b = fx.src(uv + spread, edges).b * 0.75 + g.b * 0.25; }
          float2 n = q / max(r, 1e-3); float lit = dot(n, float2(-0.55, -0.83));
          g.rgb *= 1.0 - p.curve * 0.5 * pow(x, 9.0) - 0.22 * p.shine * smoothstep(0.75, 1.0, x);
          // A window reflected at the top left and a thin light on the opposite side.
          float win = smoothstep(0.62, 0.68, x) * smoothstep(0.93, 0.86, x) * smoothstep(0.86, 0.93, lit), low_ = smoothstep(0.8, 0.95, x) * smoothstep(0.6, 1.0, -lit);
          g = mix(g, float4(1.0), clamp((win * 0.55 + low_ * 0.4 + 0.1 * smoothstep(0.35, -0.75, (q.y + q.x * 0.35) / R) * smoothstep(1.0, 0.94, x)) * p.shine, 0.0, 1.0));
          float inside = clamp(0.5 - d, 0.0, 1.0); c = mix(c, g, inside);
          if (band > 0.0) {
            // The rim is a ring of metal, round like a wire.
            float t = clamp(d / band, 0.0, 1.0) * 2.0 - 1.0, up = sqrt(max(1.0 - t * t, 0.0)); float light = dot(normalize(float3(n * t, up + 0.15)), normalize(float3(-0.5, -0.72, 0.62)));
            float3 metal = p.color.rgb * mix(1.0, 0.42 + 0.72 * saturate(light) + 0.18 * saturate(-lit * t), min(p.shine * 1.6, 1.0)) + pow(saturate(light), 26.0) * p.shine * 0.8;
            c = mix(c, float4(clamp(metal, 0.0, 1.0), 1.0), clamp(d + 0.5, 0.0, 1.0) * clamp(band - d + 0.5, 0.0, 1.0) * p.color.a);
          }
          return c;
        }
        """)
}
