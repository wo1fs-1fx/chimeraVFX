import EditCore

/// Pictures that flow, drip and shimmer.
extension TrippyEffects {
    static let acidWarp = EffectDef(
        "acidWarp", "Acid Warp", .trippy,
        about: "The picture flows like colored liquid: layers of slow swirls push each other around and the colors shift along the current.",
        tags: ["trippy", "acid trip", "lsd", "psychedelic", "liquid", "marble", "swirl", "flow", "warp", "stoned", "high", "colorful"],
        params: [
            .percent("amount", "Amount", 60, 0...300, "How far the picture is dragged along"),
            .px("size", "Swirl Size", 420, 40...3000, "From one swirl to the next", slider: 100...1200),
            .integer("layers", "Layers", 4, 1...7, "Swirls inside swirls: more is finer and more tangled"),
            .number("speed", "Speed", 1, 0...20, .times, "How fast it flows; 0 stands still", slider: 0...4),
            .percent("color", "Color Shift", 55, 0...200, "How far colors wander along the current"),
            .percent("split", "Color Split", 40, 0...200, "Red, green and blue flow a little apart"),
            .percent("gloss", "Gloss", 45, 0...100, "Wet light on the waves"),
            .percent("beat", "Beat", 0, 0...100, "Surges with beat markers and loud sound"),
        ],
        presets: [
            EffectPreset("Slow Syrup", ["amount": 45, "size": 800, "layers": 2, "speed": 0.5, "color": 20]), EffectPreset("Marbled", ["amount": 140, "size": 500, "layers": 6, "color": 40, "split": 10]),
            EffectPreset("Peak", ["amount": 110, "size": 320, "layers": 5, "speed": 2, "color": 130, "split": 100]), EffectPreset("Clear Water", ["amount": 35, "size": 260, "layers": 4, "color": 0, "split": 25, "gloss": 90]),
        ],
        animated: true, margin: { min(1000, $0["amount"] * 0.01 * $0["size"] * (0.5 + 0.003 * $0["beat"])) },
        shader: kit + """
        // Every layer is bent by the ones before it.
        static float2 flow(P p, float2 q, float surge, float t) {
          float f = 1.0;
          for (int i = 0; i < p.layers; i++) { float k = float(i); q += 0.62 * surge / f * float2(sin(q.y * f + t * (1.0 + k * 0.17) + k * 1.9), cos(q.x * f * 0.93 - t * (0.8 + k * 0.23) + k * 2.7)); f *= 1.62; }
          return q;
        }
        float4 effect(FX fx, P p) {
          float t = fx.time * p.speed * 0.45, surge = p.amount * (1.0 + 0.8 * p.beat * hit(fx)), unit = TAU * 0.5 / p.size, split = p.split * 0.10;
          // Straying off a little keeps small swirls from lining up like tiles.
          float2 s = (fx.pos - fx.size * 0.5) * unit, stray = 2.6 * noise2(float3(s * 0.13, t * 0.1)); float4 c = float4(0.0), along = float4(0.0);
          // Strong currents squeeze a lot of picture into one pixel, so four samples each.
          for (int i = 0; i < 4; i++) {
            float2 o = float2(float(i % 2), float(i / 2)) * 0.5 - 0.25, q = flow(p, s + o * unit + stray, surge, t), push = (q - s - stray) / unit, at = fx.uv + o / fx.size; push = (push - o) / fx.size;
            float4 r = look(fx, at + push * (1.0 - split)), g = look(fx, at + push), b = look(fx, at + push * (1.0 + split));
            c += 0.25 * float4(r.r, g.g, b.b, (r.a + g.a + b.a) / 3.0); along[i] = sin(q.x * 0.9 + t) + sin(q.y * 1.1 - t * 0.7);
          }
          float3 v = hueShift(plain(c), p.color * 0.9 * dot(along, float4(0.25))); v = saturateColor(v, 1.0 + 0.35 * min(p.color, 1.0));
          // The current as a wavy surface with light from above.
          float2 slope = float2(along.y + along.w - along.x - along.z, along.z + along.w - along.x - along.y) * p.size / TAU; float3 n = normalize(float3(-slope * 0.55 * min(surge * 2.0, 1.0), 1.0));
          float lit = dot(n, normalize(float3(-0.4, -0.7, 0.8))) - 0.704, shine = pow(max(dot(n, normalize(float3(-0.3, -0.5, 1.0))), 0.0), 60.0) - 0.05;
          v = v * (1.0 + p.gloss * 0.7 * lit) + p.gloss * 0.22 * max(shine, 0.0) * smoothstep(0.0, 0.3, length(slope));
          return premul(v, c.a);
        }
        """)

    static let melt = EffectDef(
        "melt", "Melt", .trippy,
        about: "The picture softens, slumps and runs down in glossy drips. Keyframe the amount from 0 to let it melt away.",
        tags: ["drip", "dripping", "melting face", "trippy", "drop", "wax", "paint", "liquefy", "run down", "slime", "surreal", "weird"],
        params: [
            .percent("amount", "Amount", 50, 0...100, "How far it has melted; at 0 the picture is untouched"),
            .px("length", "Drip Length", 620, 0...3000, "How far the longest drips reach", slider: 50...1080),
            .px("width", "Drip Width", 56, 6...240, "How thick the drips are", slider: 12...160),
            .percent("sag", "Sag", 45, 0...100, "How much the whole picture slumps"),
            .percent("drips", "Drips", 70, 0...100, "How many there are"),
            .number("speed", "Creep", 1, 0...20, .times, "How fast new drips form; 0 holds still", slider: 0...4),
            .percent("gloss", "Gloss", 65, 0...100, "Light and shadow that make the drips look thick and wet"),
            .seed(),
        ],
        presets: [
            EffectPreset("Candle", ["amount": 50, "width": 80, "sag": 80, "length": 420, "drips": 60]), EffectPreset("Fresh Paint", ["amount": 60, "width": 24, "sag": 5, "length": 900, "drips": 90]),
            EffectPreset("Slime", ["amount": 60, "width": 130, "sag": 60, "gloss": 100, "length": 700]), EffectPreset("Going, Gone", ["amount": 90, "width": 50, "sag": 100, "length": 1080, "drips": 100]),
        ],
        passes: [.blur(scale: 0.25) { _ in 12 }, .run("loose", scale: 0.25), .run("effect")], animated: true, margin: { min(1600, $0["amount"] * 0.011 * $0["length"] + $0["width"]) },
        shader: kit + """
        // Drips hang from the lower edges of things: where the color below is another one, or nothing.
        float4 loose(FX fx, P p) {
          float2 e = float2(0.0, 11.0 * fx.unit().y); int edges = fx.margin ? 0 : 1; float4 above = fx.prev(fx.uv - e, edges), d = above - fx.prev(fx.uv + e, edges);
          return float4(smoothstep(0.10, 0.42, (length(d.rgb) + max(d.a, 0.0)) * above.a), 0.0, 0.0, 1.0);
        }
        // One drip: `middle` is its axis, `start` the edge it hangs from, `flare` how wide it begins. Gives how far inside it a point is, and where on its
        // round body.
        static float3 drip(float2 at, float middle, float start, float reach, float radius, float flare) {
          float up = at.y - start, tip = reach - up, x = at.x - middle;
          float w = radius * (tip < radius ? sqrt(max(1.0 - pow(1.0 - tip / radius, 2.0), 0.0)) : 1.0) * mix(0.68, 1.0, smoothstep(3.4, 1.0, tip / radius)) + radius * flare * exp(-max(up, 0.0) * 1.6 / radius);
          return float3(tip < 0.0 || up < 0.0 ? -radius : w - abs(x), x / max(w, 1.0), clamp(1.0 - tip / radius, 0.0, 1.0));
        }
        float4 effect(FX fx, P p) {
          // The whole picture stretches downwards, more in some places than in others.
          float t = fx.time * p.speed, broad_ = smoothstep(0.22, 0.75, fbm(float2(fx.pos.x / (p.width * 7.0), p.seed + t * 0.04), 3)), thin = smoothstep(0.25, 0.90, vnoise(float2(fx.pos.x / (p.width * 1.4) + 0.25 * sin(fx.pos.y / (p.width * 3.0)), p.seed * 3.1 + t * 0.07)));
          // Tongues of it run down further, but not the further the lower they are: they would tear.
          float slump = p.amount * p.sag * (0.08 + 0.80 * broad_) + pow(p.amount, 6.0) * p.sag * 0.3, tongue = p.amount * p.sag * thin * (0.35 + 0.65 * broad_) * 0.55 * min(fx.pos.y, 0.45 * fx.size.y);
          float2 at = float2(fx.pos.x, (fx.pos.y - tongue) * (1.0 - min(slump, 0.98))); int edges = fx.margin ? 0 : 1; float4 c = fx.src(at / fx.size, edges);
          float tall = max(p.length, 60.0 * fx.px), top = 1e9, shade = 1.0;
          for (int k = 0; k < 2; k++) {
            float wide = p.width * (k == 0 ? 1.7 : 0.9), cell = at.x / wide + float(k) * 7.3;
            for (int j = -1; j <= 1; j++) for (int up = 0; up < 2; up++) {
              // One drip for each field of a tall grid. It forms, grows, thins out, and a new one forms somewhere else.
              float col = floor(cell) + float(j), shift_ = hash12(float2(col, p.seed + float(k) * 9.0)); float2 id = float2(col, floor(at.y / tall + shift_) - float(up));
              float2 h = hash22(id + float(k) * 17.0 + p.seed * 3.1); float life = h.x * 7.0 + t * (0.05 + 0.08 * h.y), age = fract(life);
              float4 r = float4(hash32(id + floor(life) * 31.0 + float(k) * 3.0), hash12(id * 1.7 + floor(life) * 5.0 + p.seed));
              float radius = p.width * (k == 0 ? 0.36 : 0.19) * (0.65 + 0.7 * r.y) * (1.0 - smoothstep(0.85, 1.0, age)) * smoothstep(0.0, 0.10, age), middle = (col + 0.25 + 0.5 * r.x - float(k) * 7.3) * wide;
              if (r.w > p.drips || radius < 0.5 || abs(at.x - middle) > radius * 2.8) continue;
              float start = 0.0, best = 0.12; const int n = 20;
              for (int m = 0; m < n; m++) {
                float y = (id.y - shift_ + (float(m) + 0.5) / float(n)) * tall; if (y < 0.0 || y > fx.size.y) continue;
                float e = fx.pass(1, float2(middle, y) / fx.size).x * (0.45 + 0.55 * hash12(float2(float(m), r.x * 91.0))); if (e > best) { best = e; start = y; }
              }
              if (start <= 0.0) continue;
              float4 paint = fx.pass(0, float2(at.x, start) / fx.size); float flare = 1.1;
              if (fx.margin) {
                // On titles and cutouts it is solid, begins inside of them and fits the stroke it hangs from.
                start -= 14.0 * fx.px; paint = fx.pass(0, float2(middle, start) / fx.size); if (paint.a < 0.25) continue;
                float a = fx.pass(0, float2(middle - radius, start) / fx.size).a, b = fx.pass(0, float2(middle + radius, start) / fx.size).a;
                middle += radius * 0.6 * (b - a); radius *= 0.55 + 0.45 * smoothstep(0.2, 0.8, max(a, b)); flare *= smoothstep(0.35, 0.8, fx.pass(0, float2(at.x, start) / fx.size).a);
              }
              float reach = (tall * p.amount * (0.15 + 0.95 * r.z * r.z) * (0.25 + 0.75 * smoothstep(0.0, 0.8, age)) + radius) * smoothstep(0.0, 0.05, p.amount) * smoothstep(0.0, 0.12, age);
              float3 d = drip(at, middle, start, reach, radius, flare), below = drip(at - min(radius, 0.4 * reach) * float2(0.35, 0.55), middle, start, reach, radius, flare);
              if (d.x <= -0.5) shade = min(shade, 1.0 - 0.5 * smoothstep(-0.3, 0.6, below.x / radius) * smoothstep(0.1, 1.0, reach / radius));
              if (d.x <= -0.5 || start > top) continue;
              // The color comes from the edge. A rounded body lit from the upper left, with a bright streak and a spot of light at the tip.
              top = start; float body = smoothstep(0.0, radius * 2.5, at.y - start); float4 v = fx.src(float2(at.x, start) / fx.size, edges); float2 q = float2(d.y, d.z);
              // Further down it has mixed to one color, like paint does.
              v = mix(v, float4(plain(paint), 1.0), max(0.9 * smoothstep(0.0, radius * 1.2, at.y - start), fx.margin ? smoothstep(1.0, 0.8, v.a) : 0.0));
              float side = dot(q, float2(0.75, 0.65)), streak = exp(-pow((q.x + 0.40) * 5.0, 2.0)) * smoothstep(1.0, 0.3, q.y) + 0.8 * exp(-dot(q - float2(0.32, 0.55), q - float2(0.32, 0.55)) * 24.0);
              v.rgb = v.rgb * (1.0 + p.gloss * body * (0.15 - 0.65 * smoothstep(0.1, 1.1, side))) + p.gloss * body * streak * (0.16 * v.a + 0.35 * v.rgb);
              c = mix(c * float4(float3(mix(1.0, shade, p.gloss)), 1.0), v, clamp(d.x + 0.5, 0.0, 1.0) * smoothstep(0.5, 3.0, radius / fx.px) * smoothstep(0.98, 0.9, age)); shade = 1.0;
            }
          }
          c.rgb *= mix(1.0, shade, p.gloss);
          return c;
        }
        """)

    static let oilSlick = EffectDef(
        "oilSlick", "Oil Slick", .trippy,
        about: "Thin films of oil shimmer in rainbow bands that flow over the light and dark of the picture.",
        tags: ["iridescent", "rainbow", "gasoline", "petrol", "soap bubble", "soap film", "holographic", "interference", "shimmer"],
        params: [
            .percent("amount", "Amount", 75, 0...100, "How strong the film shines"),
            .number("bands", "Bands", 2, 0.2...12, .none, "How many rainbows fit between thin and thick film", slider: 1...6),
            .px("size", "Swirl Size", 520, 40...4000, "From one swirl of the film to the next", slider: 120...1500),
            .percent("follow", "Follow Picture", 35, 0...100, "Bands run along the light and dark of the picture, or swirl on their own"),
            .number("speed", "Speed", 1, 0...20, .times, "How fast the film flows; 0 stands still", slider: 0...4),
            .choice("on", "Floats On", "all", [("all", "Everything"), ("dark", "Dark Parts"), ("bright", "Bright Parts")], "Which parts of the picture carry the film"),
            .angle("hue", "Hue", 0, "Turns all colors around the wheel"),
            .percent("gloss", "Gloss", 40, 0...100, "Wet highlights on the film"),
            .percent("beat", "Beat", 0, 0...100, "The film ripples with beat markers and loud sound"),
        ],
        presets: [
            EffectPreset("Petrol Puddle", ["on": "dark", "amount": 100, "bands": 3.5, "follow": 30, "gloss": 70]), EffectPreset("Soap Bubble", ["amount": 55, "bands": 2.2, "size": 900, "follow": 20, "gloss": 90]),
            EffectPreset("Contour Rainbow", ["follow": 100, "bands": 5, "speed": 1.5, "amount": 90]), EffectPreset("Mother of Pearl", ["on": "bright", "bands": 1.6, "size": 260, "amount": 90]),
            EffectPreset("Beetle Wings", ["on": "dark", "bands": 2.5, "size": 300, "hue": 180, "follow": 80, "gloss": 70, "amount": 100]),
        ],
        passes: [.blur(scale: 0.25) { _ in 30 }, .run("effect")], animated: true,
        follows: EffectNeed.whenBeat(),
        shader: kit + """
        // How thick the film is: dents and bulges pushed around by their own flow.
        static float film(FX fx, P p, float2 uv) {
          float2 w = uv * fx.size / p.size; float t = fx.time * p.speed * 0.09;
          float2 a = float2(fbm(float3(w * 1.3, t), 3), fbm(float3(w * 1.3 + 9.2, t + 3.0), 3)), b = float2(vnoise(float3(w * 2.0 + a * 3.6, t * 1.3)), vnoise(float3(w * 2.0 + a * 3.6 + 4.1, t * 1.7)));
          return mix(fbm(float3(w * 1.5 + b * 2.2, t), 3) * 1.5 - 0.25, luma(fx.prev(uv, 2).rgb) * 1.15 + 0.35 * a.x, p.follow) + 0.10 * p.beat * hit(fx) * sin(length(fx.centered(float2(0.5))) * 40.0 - fx.beat * 18.0);
        }
        float4 effect(FX fx, P p) {
          // On titles and cutouts the film is a foil: finer, and hardly anything shows through.
          float shown = card(fx), foil = fx.margin ? 1.0 : 0.0; p.size *= 1.0 - 0.6 * foil;
          float2 e = 5.0 * fx.unit(); float t = fx.time * p.speed;
          float4 around = float4(film(fx, p, fx.uv + float2(e.x, 0)), film(fx, p, fx.uv - float2(e.x, 0)), film(fx, p, fx.uv + float2(0, e.y)), film(fx, p, fx.uv - float2(0, e.y)));
          float h = dot(around, float4(0.25)); float2 slope = float2(around.x - around.y, around.z - around.w) * p.size / (10.0 * fx.px);
          // Light bounces off the top and the bottom of the film; where the two meet out of step a color goes missing. Thick films wash
          // out, so a plain rainbow keeps them colorful.
          float path = 0.34 + h * p.bands * 0.55 + 0.04 * sin(t * 0.3); float3 c = float3(0.0);
          for (int i = 0; i < 9; i++) {
            float l = 0.40 + 0.0325 * float(i), x = float(i) / 8.0;
            c += max(float3(1.0 - abs(x - 0.80) * 3.4, 1.0 - abs(x - 0.50) * 3.6, 1.0 - abs(x - 0.18) * 4.2), 0.0) * (0.5 - 0.5 * cos(TAU * path / l));
          }
          c = mix(c / float3(2.35, 2.25, 1.95), rainbow(path * 1.15 + 0.1), 0.56 + 0.24 * foil); c = clamp(saturateColor(c, 1.25), 0.0, 1.0);
          // Petrol has teal where a plain rainbow is grass green.
          c = hueShift(c + max(c.g - max(c.r, c.b), 0.0) * float3(0.05, -0.18, 0.75), p.hue);
          // Titles and cutouts keep their outline; the film bends only what is inside.
          float4 s = look(fx, fx.uv + clamp(slope, -6.0, 6.0) * p.amount * 0.0025), o = fx.src(); float3 v = mix(plain(o), plain(s), s.a); float k = luma(v);
          float on = p.amount * max(p.on == 0 ? 1.0 : (p.on == 1 ? smoothstep(0.65, 0.15, k) : smoothstep(0.25, 0.65, k)), 0.8 * foil); on = mix(on, 1.0 - (1.0 - on) * (1.0 - on), foil);
          float3 n = normalize(float3(-slope * 0.16, 1.0)); float shine = pow(max(dot(n, normalize(float3(-0.25, -0.45, 1.0))), 0.0), 70.0);
          // The film shines in its own colors, as light as the picture below, which still shows through a little.
          float3 lit = c * mix(0.28 + 0.98 * k, 0.70 + 0.50 * k, foil) + v * (0.22 - 0.17 * foil);
          return premul(mix(v, lit, on) + p.gloss * on * shine * 0.45, o.a * shown);
        }
        """)

    static let liquidLight = EffectDef(
        "liquidLight", "Liquid Light Show", .trippy,
        about: "Colored oil and water float over the picture as in a 1960s light show: glowing cells with bright rims grow, merge and burst.",
        tags: ["psychedelic", "trippy", "oil", "water", "sixties", "60s", "lava lamp", "blobs", "bubbles", "projection", "tie dye"],
        params: [
            .percent("amount", "Amount", 80, 0...100, "How much of the picture is dyed"),
            .px("size", "Cell Size", 300, 40...2000, "How large the drops of color are", slider: 80...900),
            .percent("bubbles", "Bubbles", 60, 0...100, "Small cells swimming in the large ones"),
            .choice("dyes", "Dyes", "sixties", [("sixties", "Hot Mix"), ("lagoon", "Lagoon"), ("lava", "Lava"), ("candy", "Candy"), ("ink", "Two Inks")], "The colors of the liquids"),
            .percent("rims", "Rims", 70, 0...100, "Bright and dark lines where the liquids meet"),
            .percent("lens", "Refraction", 50, 0...100, "Cells bend the picture like drops of water"),
            .number("speed", "Speed", 1, 0...20, .times, "How fast the liquids move; 0 stands still", slider: 0...4),
            .percent("beat", "Beat", 30, 0...100, "Cells swell with beat markers and loud sound"),
            .seed(),
        ],
        presets: [
            EffectPreset("Slow Lava", ["dyes": "lava", "size": 480, "bubbles": 20, "speed": 0.6, "amount": 90]), EffectPreset("Lagoon", ["dyes": "lagoon", "size": 240, "bubbles": 80]),
            EffectPreset("Just the Glass", ["amount": 25, "lens": 100, "rims": 90, "size": 220]), EffectPreset("Ballroom", ["dyes": "candy", "size": 380, "beat": 100, "speed": 1.8]),
        ],
        passes: [.run("effect")], animated: true,
        follows: EffectNeed.whenBeat(over: 30),
        shader: kit + """
        static float3 dye(int set, float h) {
          const float3 all[25] = {
            float3(1.00, 0.10, 0.46), float3(1.00, 0.44, 0.02), float3(1.00, 0.80, 0.05), float3(0.02, 0.70, 0.78), float3(0.36, 0.06, 0.82),
            float3(0.03, 0.86, 0.72), float3(0.02, 0.40, 1.00), float3(0.20, 0.12, 0.80), float3(0.62, 1.00, 0.82), float3(1.00, 0.30, 0.66),
            float3(1.00, 0.08, 0.02), float3(1.00, 0.40, 0.02), float3(1.00, 0.76, 0.08), float3(0.66, 0.00, 0.22), float3(0.34, 0.00, 0.44),
            float3(1.00, 0.42, 0.76), float3(0.36, 0.88, 1.00), float3(1.00, 0.92, 0.36), float3(0.64, 0.40, 1.00), float3(0.40, 1.00, 0.62),
            float3(1.00, 0.16, 0.20), float3(0.04, 0.24, 0.86), float3(1.00, 0.30, 0.14), float3(0.06, 0.52, 0.92), float3(0.94, 0.90, 0.80) };
          return all[set * 5 + clamp(int(h * 5.0), 0, 4)];
        }
        // Drops that merge: x is how deep inside the liquid a point is (0 on its rim), yz the slope there; the color is what flows together.
        // Swarms drift through: in some places drops grow, in others they shrink away. `swarm` 0 is an even spread.
        static float3 drops(float2 q, float t, float seed, float large, float share, float swarm, int set, thread float3 &color) {
          float2 i = floor(q); float sum = 0.0; float2 slope = float2(0.0); float3 c = float3(0.0);
          for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
            float2 id = i + float2(x, y); float4 h = float4(hash22(id + seed * 7.1), hash22(id * 1.3 + 40.0 + seed));
            if (h.w > share) continue;
            float grown = swarm > 0.0 ? smoothstep(0.0, 0.2, share * smoothstep(0.40, 0.62, vnoise(float3(id * swarm, t * 0.09 + seed * 5.0))) - h.w) : 1.0; if (grown <= 0.0) continue;
            float2 d = q - id - 0.5 - 0.3 * sin(t * (0.25 + 0.4 * h.yx) + TAU * h.xy); float r = min(large * grown * (swarm > 0.0 ? 0.30 + 0.95 * h.z * h.z * h.z : 0.5 + 0.7 * h.z) * (1.0 + 0.10 * sin(t * 0.7 + h.x * 20.0)), 1.2), k = max(1.0 - dot(d, d) / (r * r), 0.0);
            sum += k * k * k; slope -= 6.0 * k * k * d / (r * r); c += k * k * k * log(dye(set, fract(h.x * 3.7 + h.y)) + 0.02);
          }
          color = exp(c / max(sum, 1e-4)); return float3(sum - 0.22, slope);
        }
        float4 effect(FX fx, P p) {
          float t = fx.time * p.speed, push = p.beat * hit(fx); float2 w = fx.centered(float2(0.5)) * fx.size.y / p.size + p.seed * 3.7;
          // Small drops hold together: they are carried along, but hardly bent.
          float2 small = w + 0.30 * noise2(float3(w * 0.30, t * 0.10)); w += 0.40 * noise2(float3(w * 0.55, t * 0.10)) + 0.13 * noise2(float3(w * 1.7, t * 0.16));
          // The liquid everything swims in, then large cells, smaller ones and bubbles on top. Dyes take light away.
          float n = fbm(float3(w * 0.45, t * 0.05), 3) * 1.5 - 0.25, m = clamp(n, 0.0, 0.999) * 4.0; int set = p.dyes;
          float3 light = exp(mix(log(dye(set, (floor(m) + 0.5) / 5.0) + 0.02), log(dye(set, (floor(m) + 1.5) / 5.0) + 0.02), smoothstep(0.25, 0.75, fract(m)))), glow = float3(0.0); float2 bend = float2(0.0);
          for (int l = 0; l < 3; l++) {
            float zoom = l == 0 ? 1.0 : (l == 1 ? 2.3 : 6.0), px = p.size / zoom, share = l == 0 ? 0.85 : p.bubbles * (l == 1 ? 0.75 : 1.2); float3 c;
            float3 d = drops((l == 0 ? w : small) * zoom + float(l) * 11.3, t * (1.0 + 0.4 * float(l)), p.seed + float(l), (l == 2 ? 0.62 : 0.95) * (1.0 + 0.22 * push), share, l == 0 ? 0.0 : (l == 1 ? 0.39 : 0.27), set, c);
            float steep = length(d.yz), e = d.x / max(steep, 0.35) * px, in_ = clamp(e / fx.px * 0.7 + 0.5, 0.0, 1.0);
            float wide = max((l == 0 ? 5.0 : (l == 1 ? 4.0 : 2.5)) * fx.px, 1.0), dark = exp(-abs(e) / wide * 1.2), bright = exp(-pow((e - wide * 1.9) / wide, 2.0)) + 0.35 * exp(-max(e, 0.0) / (wide * 5.0)) * in_;
            // Thin at the rim and so lighter; the rim gathers the light and leaves a dark line outside.
            light = mix(light, pow(max(c, 0.0), 0.65 + 0.55 * smoothstep(0.0, 0.9, d.x)), in_ * (l == 2 ? 0.75 : 0.95)) * (1.0 - 0.65 * p.rims * dark);
            glow = glow * (1.0 - in_ * 0.8) + p.rims * bright * (c * 0.6 + 0.4) * (l == 2 ? 0.55 : 0.7); bend += in_ * d.yz * (l == 0 ? 1.0 : 0.6) * exp(-max(d.x, 0.0) * 1.5);
          }
          // Titles and cutouts keep their outline; the liquid bends only what is inside.
          float4 s = look(fx, fx.uv - bend * p.lens * p.size * 0.10 / fx.size), o = fx.src(); float3 v = mix(plain(o), plain(s), s.a);
          float3 shown = light * (0.26 + 1.05 * v) + glow * (0.35 + 0.65 * luma(v));
          return premul(mix(v + glow * 0.5, shown, p.amount), o.a);
        }
        """)

    static let dreamSmear = EffectDef(
        "dreamSmear", "Dream Smear", .trippy,
        about: "Bright parts of the picture smear away along soft invisible currents, like wet paint or a fading dream.",
        tags: ["dreamy", "trippy", "flow", "smudge", "trail", "wind", "haze", "feedback", "ethereal", "ink", "smoke"],
        params: [
            .number("length", "Length", 2.4, 0.05...4, .seconds, "How long a smear lives", slider: 0.1...4),
            .choice("what", "Smears", "bright", [("bright", "Bright Parts"), ("dark", "Dark Parts")], "What the currents carry away"),
            .percent("threshold", "Threshold", 42, 0...100, "Only parts brighter (or darker) than this smear; 0 smears everything"),
            .px("flow", "Flow", 390, 0...3000, "How far the currents carry it in a second", slider: 0...800),
            .px("size", "Swirl Size", 380, 30...4000, "From one swirl of the currents to the next", slider: 80...1200),
            .angle("drift", "Wind", -90, "The direction everything also drifts in").when("wind", over: 0),
            .percent("wind", "Wind Strength", 25, 0...100, "How much the wind blows everything one way"),
            .angle("hue", "Color Drift", 40, "How far colors shift in a second on the way"),
            .percent("haze", "Haze", 40, 0...100, "A soft glow over everything, and smears dissolve like smoke instead of running like paint"),
        ],
        presets: [
            EffectPreset("Rising Souls", ["length": 3, "flow": 420, "size": 240, "wind": 75, "threshold": 50, "haze": 60]), EffectPreset("Painted Air", ["length": 1, "flow": 420, "size": 200, "wind": 0, "threshold": 10, "hue": 0, "haze": 0]),
            EffectPreset("Ink in Water", ["what": "dark", "length": 2.5, "flow": 200, "size": 300, "drift": 90, "threshold": 60, "hue": 0, "haze": 12]), EffectPreset("Fever", ["length": 3.5, "flow": 560, "size": 500, "hue": 150, "haze": 60]),
        ],
        passes: [.blur(scale: 0.25) { _ in 40 }, .run("effect")], memory: .feedback(warmup: { Int($0["length"] * 40) }), animated: true, margin: { min(700, $0["length"] * $0["flow"] * 0.8) },
        shader: kit + loop + """
        static float current(FX fx, P p, float2 at) { return fbm(float3(at / p.size, fx.time * 0.12), 2); }
        static float4 hazy(FX fx, P p, float4 c, float2 uv) { float4 g = fx.prev(uv); return mix(c, float4(blendScreen(c.rgb, g.rgb * 0.55), max(c.a, g.a * 0.55)), p.haze); }
        static float join(P p, float4 c) { return p.threshold <= 0.0 ? 1.0 : smoothstep(p.threshold - 0.10, p.threshold + 0.12, max3(c.r, c.g, c.b)); }
        // A smear hardly brighter than what is below lies over it like a thin veil, a much brighter one covers it. And back.
        static float4 cover(float4 more, float thin) { more = max(more, 0.0); return more * more / (more + thin); }
        static float4 uncover(float4 seen, float thin) { seen = max(seen, 0.0); return 0.5 * (seen + sqrt(seen * seen + 4.0 * seen * thin)); }
        float4 effect(FX fx, P p) {
          bool dark = p.what == 1; float4 now = flip(hazy(fx, p, fx.src(), fx.uv), dark);
          // Along the contour lines of a noise nothing piles up and nothing tears.
          float e = p.size * 0.06; float2 v = float2(current(fx, p, fx.pos + float2(0, e)) - current(fx, p, fx.pos - float2(0, e)), current(fx, p, fx.pos - float2(e, 0)) - current(fx, p, fx.pos + float2(e, 0))) * 7.0;
          v = v * (1.0 - p.wind * 0.6) + p.wind * float2(cos(p.drift), sin(p.drift));
          // Taken a little softer every time, so that no smear keeps a hard front; from other sides every time, so that no pattern builds up.
          // What stands out from the picture is smear already; the picture itself only joins it where it is bright enough.
          float2 from = fx.uv - v * p.flow / fx.fps / fx.size, soft = 5.0 * p.haze * sqrt(60.0 / fx.fps) * fx.unit(); float4 s = float4(0.0); float thin = 0.15 * p.haze + 1e-3;
          for (int i = 0; i < 4; i++) {
            float2 at = from + turn(float2(float(i % 2), float(i / 2)) * 2.0 - 1.0, fx.frame * 2.4) * soft; float4 was = flip(hazy(fx, p, fx.before(at), at), dark), more = uncover(flip(fx.last(at), dark) - was, thin);
            s += 0.25 * max((was + more) * smoothstep(0.01, 0.05, max3(more.r, more.g, more.b)), was * join(p, was));
          }
          // It fades to what is below, so that a white smear gets thin and never gray.
          s = premul(hueShift(plain(s), p.hue / fx.fps), s.a);
          return flip(now + cover((s - now) * pow(0.06, 1.0 / max(p.length * fx.fps, 1.0)), thin), dark);
        }
        """)
}
