import EditCore

extension PaintEffects {
    static let brushStrokes = EffectDef(
        "brushStrokes", "Brush Strokes", .paint,
        about: "Rebuilds the picture from separate brush strokes on canvas, big ones first, small ones on the details. Keyframe Painted to paint it in.",
        tags: ["painting", "paint on", "reveal", "acrylic", "dabs", "artistic", "painted", "impressionist", "art", "hand painted"],
        params: [
            .percent("painted", "Painted", 100, 0...100, "How much is painted so far; keyframe it from 0 to 100"),
            .px("size", "Stroke Size", 64, 10...300, "How wide the first, big strokes are", slider: 16...160),
            .percent("detail", "Detail", 60, 0...100, "How many small strokes go on top"),
            .percent("bristles", "Dry Brush", 45, 0...100, "How soon the paint runs out and breaks up into bristle marks"),
            .percent("variety", "Color Variety", 40, 0...100, "How much each stroke's color differs"),
            .percent("thickness", "Thickness", 35, 0...200, "Relief of the paint"),
            .choice("order", "Order", "anywhere", [("anywhere", "Anywhere"), ("down", "Top to Bottom"), ("across", "Left to Right"), ("out", "From the Middle")], "Where painting starts and how it goes on"),
            .color("ground", "Canvas Color", "#E9E1D1", "The bare canvas between strokes"),
        ],
        presets: [
            EffectPreset("Loose Study", ["painted": 45, "size": 90, "detail": 35, "bristles": 70, "order": "out"]),
            EffectPreset("Fine Dabs", ["size": 28, "detail": 80, "bristles": 25, "variety": 30, "thickness": 50]),
            EffectPreset("Bold Acrylic", ["size": 130, "detail": 50, "bristles": 20, "variety": 65, "thickness": 60]),
            EffectPreset("On Black", ["painted": 42, "size": 70, "bristles": 75, "ground": "#101012"]),
        ],
        passes: [
            .run("tensor", scale: 0.5),
            .blur(scale: 0.5) { $0["size"] * 0.25 + 5 },
            .blur(scale: 0.25, input: 0) { $0["size"] * 1.5 + 60 },
            .blur(scale: 0.5, input: -1) { $0["size"] * 0.05 },
            .run("field", scale: 0.5),
            .run("colors", scale: 0.5),
            .run("strokes"),
            .run("light"),
        ],
        shader: PaintKit.flow + PaintKit.calm + PaintKit.dabs + PaintKit.relief + """
        float4 tensor(FX fx, P p) { return tensorAt(fx, fx.uv, 1.5); }
        float4 field(FX fx, P p) {
          return flowField(fx.pass(1, fx.uv).xyz, fx.pass(2, fx.uv).xyz, doubleAngle(-0.7 + 1.6 * (vnoise(fx.pos / fx.px / 500.0 + 5.1) - 0.5)), 0.9);
        }
        float4 colors(FX fx, P p) {
          float4 f = fx.prev(), c = calmColor(fx, fx.passT[3], f, max(p.size * mix(0.3, 0.12, p.detail), 1.5 * fx.px), 200.0);
          return float4(c.rgb, c.a > 0.0 ? smoothstep(0.02, 0.2, f.w) : -1.0);
        }

        struct Stroke { float z; float2 uv; float2 at; float3 rnd; float width; };
        // Keeps the two strokes painted last.
        struct Pile {
          Stroke a, b;
          texture2d<float> colors; float2 origin, uvPerPixel, size; float3 here;
          float width, first, share, small, dry, painted, exact; int order;
          bool wants(float3 rnd) const thread { return first + share * 0.85 * (order == 0 ? rnd.z : 1.0) > b.z; }
          void hit(float2 at, float2 uv, float3 rnd) thread {
            if (all(at == a.at) || all(at == b.at)) return;
            float2 q = at / size;
            float place = order == 1 ? q.y : (order == 2 ? q.x : length(q - 0.5) * 1.42), when = first + share * 0.85 * (order == 0 ? rnd.z : mix(place, rnd.z, 0.35));
            float along = uv.x * 0.5 + 0.5, v = abs(uv.y);
            // The brush is still on its way.
            if (along > (painted - when) / (share * 0.15 + 0.02)) return;
            float bristle = vnoise(float2(uv.y * 5.0 + rnd.x * 90.0, along * 1.5 + rnd.y * 30.0)), end_ = vnoise(float2(uv.y * 4.0, rnd.z * 91.0));
            float u = abs(uv.x) / ((0.7 + 0.3 * end_) * sqrt(1.0 - 0.5 * v * v));
            if (u > 1.0 || bristle < dry * (1.3 * along * along - 0.15)) return;
            float4 c = colors.sample(smpClamp, origin + at * uvPerPixel);
            // Small strokes are only for places with detail.
            if (c.a < small * (0.15 + 0.6 * rnd.x)) return;
            float z = when - exact * length(c.rgb - here) - 0.5 * smoothstep(0.85, 1.0, v) - 0.5 * smoothstep(0.9, 1.0, u);
            Stroke s = { z, uv, at, rnd, width };
            if (s.z > a.z) { b = a; a = s; } else if (s.z > b.z) b = s;
          }
        };
        static float4 paintOf(FX fx, P p, Stroke s, float4 under) {
          if (s.width == 0.0) return under;
          float3 lab = rgb2oklab(fx.pass(5, s.at / fx.size).rgb), rnd = hash32(s.rnd.xy * 733.0);
          float v = abs(s.uv.y), along = s.uv.x * 0.5 + 0.5, lines = s.width / fx.px / 7.0;
          float streak = vnoise(float2(s.uv.y * lines + s.rnd.x * 371.0, along * 1.5 + s.rnd.y * 17.0)), hair = vnoise(float2(s.uv.y * lines * 2.6 + s.rnd.x * 131.0, along * 2.5));
          float bristle = mix(streak, streak * 0.6 + hair * 0.4, smoothstep(0.35, 0.9, fx.px)), ridge = smoothstep(0.6, 0.9, v) * (1.0 - smoothstep(0.9, 1.0, v));
          lab.x *= 1.0 + (rnd.x - 0.5) * 0.36 * p.variety + (streak - 0.5) * 0.16;
          lab.yz = lab.yz * (1.05 + (rnd.y - 0.3) * 0.5 * p.variety) + (rnd.yz - 0.5) * 0.07 * p.variety;
          return float4(oklab2rgb(lab), 0.35 + 0.5 * bristle * (1.0 - 0.4 * along) + 0.4 * ridge);
        }
        float4 strokes(FX fx, P p) {
          float4 base = fx.prev();
          float w = p.size, thread_ = 6.0 * fx.px, cloth = weave(fx.pos / thread_, thread_);
          Pile k;
          k.a = { -9.0, float2(0), float2(0), float3(0), 0 }; k.b = k.a;
          k.colors = fx.passT[5]; k.origin = fx.padO; k.uvPerPixel = fx.padS / fx.size; k.size = fx.size; k.here = base.rgb;
          // Slower at first, when every stroke covers bare canvas.
          k.painted = pow(p.painted, 1.5) * 1.02; k.dry = p.bristles; k.order = p.order;
          // The last strokes first: what they hide needs no drawing.
          if (p.detail > 0.0 && base.a > 0.02) {
            k.width = w * 0.22; k.first = 0.72; k.share = 0.28; k.small = 1.5 - p.detail; k.exact = 2.5;
            scatter(fx, 4, k.width * 0.9, k.width, k.width * 1.6, 0.4, 0.4, 2.0, k);
            k.width = w * 0.48; k.first = 0.42; k.share = 0.33; k.small = 1.25 - p.detail; k.exact = 1.6;
            scatter(fx, 4, k.width * 0.9, k.width, k.width * 1.5, 0.7, 0.4, 1.0, k);
          }
          k.width = w; k.first = 0.0; k.share = 0.45; k.small = 0.0; k.exact = 0.7;
          scatter(fx, 4, w * 0.85, w, w * 1.45, 0.9, 0.4, 0.0, k);
          // Color runs into what the strokes left bare, a while after them.
          float place = p.order == 0 ? 0.5 : (p.order == 1 ? fx.uv.y : (p.order == 2 ? fx.uv.x : length(fx.uv - 0.5) * 1.42));
          float wash = 0.75 * smoothstep(0.1, 0.35, k.painted - 0.3 * place) * step(0.0, base.a);
          float4 bare = float4(mix(p.ground.rgb, base.rgb, wash) * (0.93 + 0.1 * cloth), 0.25 * cloth);
          float top = smoothstep(-0.03, 0.03, k.a.z - k.b.z); float4 c = paintOf(fx, p, k.a, bare);
          return top < 0.999 ? mix(paintOf(fx, p, k.b, bare), c, top) : c;
        }
        float4 light(FX fx, P p) {
          float2 e = max(fx.unit(), fx.texel());
          float4 c = fx.prev(), l = fx.prev(fx.uv - float2(e.x, 0)), r = fx.prev(fx.uv + float2(e.x, 0)), t = fx.prev(fx.uv - float2(0, e.y)), b = fx.prev(fx.uv + float2(0, e.y));
          float2 g = gloss(normalize(float3(-paintSlope(fx, e) * p.thickness * 3.0, 1.0)), lightFrom(-2.2, 1.1), 30.0);
          float3 rgb = c.rgb * 0.6 + (l.rgb + r.rgb + t.rgb + b.rgb) * 0.1;
          float2 over_ = flowAt(fx, 4, fx.pos) * (c.a - 0.55) * p.size * 0.15;
          return premul(clamp(rgb * mix(1.0, g.x, 0.8) + g.y * 0.38 * shineOn(rgb), 0.0, 1.0), fx.src(fx.uv + over_ / fx.size).a);
        }
        """)

    static let paletteKnife = EffectDef(
        "paletteKnife", "Palette Knife", .paint,
        about: "Broad, flat slabs of thick paint laid on with a knife, with sharp ridges where each stroke ends. Bold and abstract.",
        tags: ["impasto", "painting", "slabs", "thick", "abstract", "texture"],
        params: [
            .px("size", "Knife Width", 92, 16...400, "How wide the slabs are", slider: 24...220),
            .percent("detail", "Detail", 50, 0...100, "How many smaller slabs keep to the picture's shapes"),
            .percent("thickness", "Thickness", 60, 0...200, "How high the ridges stand"),
            .percent("mixing", "Mixed Paint", 50, 0...100, "Streaks of neighboring color within a slab"),
            .percent("turn", "Loose Angle", 45, 0...100, "How freely the knife turns"),
            .percent("richness", "Richness", 45, 0...150, "Deeper, more varied color"),
            .angle("light", "Light Angle", -125, "Where the light comes from; -90 is above"),
            .seed(),
        ],
        presets: [
            EffectPreset("Heavy Slabs", ["size": 180, "detail": 30, "thickness": 100, "mixing": 70, "turn": 60]),
            EffectPreset("Small Blade", ["size": 48, "detail": 70, "thickness": 45, "turn": 30]),
            EffectPreset("Smooth Spread", ["size": 130, "detail": 55, "thickness": 25, "mixing": 90, "turn": 15, "richness": 25]),
        ],
        passes: [
            .run("tensor", scale: 0.5),
            .blur(scale: 0.5) { $0["size"] * 0.25 + 5 },
            .blur(scale: 0.25, input: 0) { $0["size"] * 1.2 + 60 },
            .blur(scale: 0.5, input: -1) { $0["size"] * 0.05 },
            .run("field", scale: 0.5),
            .run("colors", scale: 0.5),
            .run("slabs"),
            .run("light"),
        ],
        shader: PaintKit.flow + PaintKit.calm + PaintKit.dabs + PaintKit.relief + """
        float4 tensor(FX fx, P p) { return tensorAt(fx, fx.uv, 1.5); }
        float4 field(FX fx, P p) {
          return flowField(fx.pass(1, fx.uv).xyz, fx.pass(2, fx.uv).xyz, doubleAngle(-0.5 + 2.4 * (vnoise(fx.pos / fx.px / 420.0 + p.seed * 3.1) - 0.5)), 0.9);
        }
        float4 colors(FX fx, P p) {
          float4 f = fx.prev(), c = calmColor(fx, fx.passT[3], f, max(p.size * mix(0.3, 0.12, p.detail), 1.5 * fx.px), 200.0);
          return float4(c.rgb, c.a > 0.0 ? smoothstep(0.02, 0.2, f.w) : -1.0);
        }

        struct Slab { float z; float2 uv; float2 at; float3 rnd; float width; };
        struct Pile {
          Slab a, b;
          texture2d<float> colors; float2 origin, uvPerPixel; float3 here;
          float width, lift, small, exact;
          bool wants(float3 rnd) const thread { return rnd.z + lift > b.z; }
          void hit(float2 at, float2 uv, float3 rnd) thread {
            // The blade leaves nearly straight edges.
            float side = abs(uv.y) + 0.10 * vnoise(float2(uv.x * 2.5 + rnd.x * 50.0, uv.y > 0.0 ? 3.0 : 8.0)), end_ = abs(uv.x) + 0.16 * vnoise(float2(uv.y * 3.0 + rnd.y * 50.0, uv.x > 0.0 ? 3.0 : 8.0));
            if (max(side, end_) > 1.0) return;
            float4 c = colors.sample(smpClamp, origin + at * uvPerPixel);
            if (c.a < small * (0.1 + 0.55 * rnd.x)) return;
            Slab s = { rnd.z + lift - exact * length(c.rgb - here), float2(uv.x * end_ / max(abs(uv.x), 1e-3), uv.y * side / max(abs(uv.y), 1e-3)), at, rnd, width };
            if (s.z > a.z) { b = a; a = s; } else if (s.z > b.z) b = s;
          }
        };
        static float4 paintOf(FX fx, P p, Slab s, float4 under) {
          if (s.width == 0.0) return under;
          float2 d = flowAt(fx, 4, s.at); float px = s.width * 0.5 / fx.px, v = abs(s.uv.y), along = s.uv.x * 0.5 + 0.5;
          float3 rnd = hash32(s.rnd.xy * 733.0);
          // Paint that was not mixed through: streaks of what lies to the side.
          float streak = vnoise(float2(s.uv.y * px / 14.0 + rnd.x * 90.0, along * 0.7 + rnd.y * 9.0)), scrape = vnoise(float2(s.uv.y * px / 3.0 + rnd.x * 40.0, along * 2.0));
          float3 c = fx.pass(5, s.at / fx.size).rgb, beside = fx.pass(5, (s.at + (float2(-d.y, d.x) * s.uv.y + d * (rnd.x - 0.5) * 2.0) * s.width) / fx.size).rgb;
          float3 lab = mix(rgb2oklab(c), rgb2oklab(beside), p.mixing * smoothstep(0.45, 0.75, streak));
          lab.x *= 1.0 + ((rnd.x - 0.5) * 0.30 + (streak - 0.5) * 0.14 + (along - 0.5) * 0.12) * (0.4 + p.richness);
          lab.yz = lab.yz * (1.0 + 0.5 * p.richness) + (rnd.yz - 0.5) * 0.06 * p.richness;
          // Flat in the middle; paint piles up along the sides and where the blade lifts off.
          float sides = exp(-pow((1.0 - v) * px / 4.0, 2.0)) * (0.35 + 0.65 * rnd.y), lip = exp(-pow((1.0 - s.uv.x) * px / 6.0, 2.0));
          return float4(oklab2rgb(lab), (0.45 + 0.5 * lab.x) * (0.3 + 0.25 * along + 0.10 * scrape + 0.55 * max(sides, lip)));
        }
        float4 slabs(FX fx, P p) {
          float4 base = fx.prev();
          float w = p.size;
          Pile k;
          k.a = { -9.0, float2(0), float2(0), float3(0), 0 }; k.b = k.a;
          k.colors = fx.passT[5]; k.origin = fx.padO; k.uvPerPixel = fx.padS / fx.size; k.here = base.rgb;
          float kind = 7.0 * float(p.seed);
          if (base.a > 0.02) {
            k.width = w * 0.3; k.lift = 1.1; k.small = mix(4.0, 0.4, sqrt(p.detail)); k.exact = 5.0;
            scatter(fx, 4, k.width * 0.95, k.width, k.width * 1.0, p.turn * 0.8, 0.0, kind + 2.0, k);
            k.width = w * 0.55; k.lift = 0.6; k.small = mix(2.2, 0.3, sqrt(p.detail)); k.exact = 3.0;
            scatter(fx, 4, k.width * 0.95, k.width, k.width * 1.05, p.turn, 0.0, kind + 1.0, k);
          }
          k.width = w; k.lift = 0.0; k.small = 0.0; k.exact = 0.6 + 2.0 * p.detail;
          scatter(fx, 4, w * 0.8, w, w * 1.1, p.turn * 1.4, 0.0, kind, k);
          float4 under = float4(base.rgb, 0.2);
          float top = smoothstep(-0.02, 0.02, k.a.z - k.b.z); float4 c = paintOf(fx, p, k.a, under);
          return top < 0.999 ? mix(paintOf(fx, p, k.b, under), c, top) : c;
        }
        float4 light(FX fx, P p) {
          float2 e = max(fx.unit(), fx.texel());
          float4 c = fx.prev(), l = fx.prev(fx.uv - float2(e.x, 0)), r = fx.prev(fx.uv + float2(e.x, 0)), t = fx.prev(fx.uv - float2(0, e.y)), b = fx.prev(fx.uv + float2(0, e.y));
          float3 from = lightFrom(p.light, 1.0);
          float2 g = gloss(normalize(float3(-paintSlope(fx, e) * p.thickness * 3.2, 1.0)), from, 24.0);
          float behind = 0.0;
          for (int i = 1; i <= 3; i++) behind = max(behind, (fx.prev(fx.uv + from.xy * float(i) * 3.0 * e).a - c.a) * (1.2 - 0.25 * float(i)));
          float3 rgb = c.rgb * 0.6 + (l.rgb + r.rgb + t.rgb + b.rgb) * 0.1;
          rgb = rgb * mix(1.0, g.x, 0.8) * (1.0 - 0.45 * clamp(behind * p.thickness * 1.6, 0.0, 1.0)) + g.y * 0.55 * (0.3 + c.a) * shineOn(rgb);
          float2 over_ = flowAt(fx, 4, fx.pos) * (c.a - 0.45) * p.size * 0.12;
          return premul(clamp(rgb, 0.0, 1.0), fx.src(fx.uv + over_ / fx.size).a);
        }
        """)

    static let pointillism = EffectDef(
        "pointillism", "Dots of Paint", .paint,
        about: "Paints the picture with dots of pure color that the eye mixes from a distance: warm next to cool, a color next to its opposite.",
        tags: ["pointillism", "dots", "dabs", "neo impressionist", "painting", "stipple", "impressionist"],
        params: [
            .px("size", "Dot Size", 17, 4...120, "How big the dots are", slider: 5...50),
            .percent("split", "Color Split", 55, 0...100, "How far the dots move away from the picture's color, to purer and opposite ones"),
            .percent("density", "Density", 85, 10...100, "How much of the canvas is covered"),
            .percent("stretch", "Dab Length", 35, 0...100, "Round dots, or short dabs that follow the shapes"),
            .percent("relief", "Relief", 30, 0...100, "How much the dots stand out from the canvas"),
            .color("ground", "Canvas Color", "#EFE6D2", "What shows between the dots"),
            .seed(),
        ],
        presets: [
            EffectPreset("Fine", ["size": 8, "split": 45]),
            EffectPreset("Big Dabs", ["size": 34, "split": 60, "stretch": 70, "relief": 70]),
            EffectPreset("Vivid", ["size": 18, "split": 100, "density": 95]),
            EffectPreset("Airy", ["size": 14, "density": 46, "split": 40, "ground": "#F3EADA"]),
            EffectPreset("On Dark", ["size": 16, "density": 60, "ground": "#15131C"]),
        ],
        passes: [
            .run("tensor", scale: 0.5),
            .blur(scale: 0.5) { $0["size"] * 0.8 + 5 },
            .blur(scale: 0.25, input: 0) { $0["size"] * 4 + 50 },
            .run("field", scale: 0.5),
            .blur(scale: 0.5, input: -1) { $0["size"] * 0.35 },
            .run("dots"),
        ],
        shader: PaintKit.flow + PaintKit.relief + """
        float4 tensor(FX fx, P p) { return tensorAt(fx, fx.uv, 1.5); }
        float4 field(FX fx, P p) { return flowField(fx.pass(1, fx.uv).xyz, fx.pass(2, fx.uv).xyz, eddies(fx.pos / fx.px / 500.0, 0.4, 0.3), 0.9); }
        // The color of one dot: around the picture's own, purer, and now and then the opposite one. On average the eye gets the picture back.
        static float3 dotColor(float3 c, float3 rnd, float split) {
          float3 lab = rgb2oklab(c);
          float chroma = length(lab.yz), hue = atan2(lab.z, lab.y);
          // Light tends to yellow and orange, shadow to blue and violet.
          float2 sunny = float2(cos(1.25), sin(1.25)), shade = float2(cos(-1.45), sin(-1.45)), tint = mix(shade, sunny, smoothstep(0.35, 0.75, lab.x));
          float2 to;
          float k = rnd.x;
          if (k < 0.55) to = turn(lab.yz, (rnd.y - 0.5) * 1.5 * split) * (1.0 + 0.7 * split);
          else if (k < 0.84) to = lab.yz * (1.0 + 0.3 * split) + tint * split * 0.11;
          else to = mix(lab.yz, -float2(cos(hue), sin(hue)) * (0.05 + 0.6 * chroma), split);
          return clamp(oklab2rgb(float3(lab.x + (rnd.z - 0.5) * 0.16 * split + 0.02 * split, to)), 0.0, 1.0);
        }
        float4 dots(FX fx, P p) {
          float cell = max(p.size, 3.0), thread_ = 5.0 * fx.px;
          // The canvas is toned with the picture's colors, more where dots leave little of it.
          float4 here = fx.pass(4, fx.uv);
          float3 rgb = mix(p.ground.rgb, plain(here), 0.92 * smoothstep(0.35, 0.95, p.density) * step(0.01, here.a)) * (0.92 + 0.12 * weave(fx.pos / thread_, thread_));
          float a = 0.0;
          float3 from = lightFrom(-2.2, 1.0);
          for (int l = 0; l < 4; l++) {
            float2 shift = float2(0.37, 0.61) * float(l) + 0.13, home = floor(fx.pos / cell + shift);
            float best = -1.0; float2 q = 0.0, at = 0.0; float3 rnd = 0.0; float r0 = 1.0;
            for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
              float2 id = home + float2(x, y); float3 h = hash32(id + float(l) * 37.1 + float(p.seed) * 11.3);
              if (h.z < best || fract(h.z * 71.3) > p.density) continue;
              float2 o = (id + 0.5 + (h.xy - 0.5) * 0.7 - shift) * cell, to = fx.pos - o;
              float2 d = flowAt(fx, 3, o);
              to = float2(dot(to, d) / (1.0 + 0.55 * p.stretch), dot(to, float2(-d.y, d.x)) * (1.0 + 0.45 * p.stretch));
              float r = cell * (0.44 + 0.16 * h.x), wobble = 1.0 + 0.09 * sin(atan2(to.y, to.x) * 3.0 + h.y * TAU) + 0.06 * sin(atan2(to.y, to.x) * 5.0 + h.x * 20.0);
              if (length(to) < r * wobble + 0.5) { best = h.z; q = to / (r * wobble); at = o; rnd = h; r0 = r; }
            }
            if (best < 0.0) continue;
            float4 t = fx.pass(4, at / fx.size);
            float cover = clamp((1.0 - length(q)) * r0 + 0.5, 0.0, 1.0) * smoothstep(0.35, 0.65, t.a);
            float3 dab = dotColor(plain(t), fract(rnd * float3(13.7, 91.1, 47.3)), p.split);
            // A flat dome with bristle marks.
            float m = length(q), mark = vnoise(float2(q.y * 3.5 + rnd.x * 9.0, q.x * 0.8)) - 0.5;
            float2 slope = q * pow(m, 3.0) * 1.6 + float2(0.0, mark * 0.7);
            float2 g = gloss(normalize(float3(slope * p.relief, 1.0)), from, 20.0);
            dab = dab * mix(1.0, g.x, 0.8) + g.y * 0.4 * p.relief;
            rgb = mix(rgb, dab, cover); a = max(a, cover);
          }
          // Titles and cutouts: dots of the picture on nothing.
          return premul(clamp(rgb, 0.0, 1.0), max(a, smoothstep(0.45, 0.55, here.a)));
        }
        """)
}
