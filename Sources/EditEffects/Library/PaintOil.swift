import EditCore

extension PaintEffects {
    static let oilPaint = EffectDef(
        "oilPaint", "Oil Paint", .paint,
        about: "Turns the picture into an oil painting: flowing strokes that follow its shapes, thick paint that catches the light, canvas underneath.",
        tags: ["painting", "brush", "impasto", "canvas", "artistic", "strokes", "starry", "swirls", "impressionist", "classic", "art", "portrait", "hand painted"],
        params: [
            .px("size", "Stroke Size", 30, 6...200, "How wide the big strokes are", slider: 8...100),
            .percent("detail", "Detail", 60, 0...100, "How closely the strokes keep to the picture"),
            .percent("flow", "Follow Shapes", 80, 0...100, "How much the strokes run along the shapes instead of their own way"),
            .percent("swirl", "Swirl", 25, 0...200, "Bends the strokes into waves, then into eddies"),
            .percent("thickness", "Thickness", 45, 0...200, "How thick the paint lies, with ridges that catch the light"),
            .angle("light", "Light Angle", -125, "Where the light comes from; -90 is above"),
            .percent("canvas", "Canvas", 35, 0...100, "How much the weave shows through thin paint"),
            .percent("richness", "Richness", 40, 0...150, "Deeper, more varied color"),
            .percent("boil", "Boil", 0, 0...100, "Moves the strokes slowly, like a painting made again for every frame"),
        ],
        presets: [
            EffectPreset("Classic Oil", ["size": 24, "detail": 75, "thickness": 40, "canvas": 45]),
            EffectPreset("Thick Knife", ["size": 80, "detail": 55, "swirl": 10, "thickness": 120, "canvas": 0, "richness": 60]),
            EffectPreset("Soft Portrait", ["size": 18, "detail": 85, "swirl": 5, "thickness": 18, "canvas": 60, "richness": 25]),
            EffectPreset("Swirling Night", ["size": 26, "detail": 50, "flow": 55, "swirl": 140, "thickness": 70, "canvas": 15, "richness": 100]),
            EffectPreset("Miniature", ["size": 10, "detail": 95, "thickness": 22, "canvas": 30]),
            EffectPreset("Living Paint", ["size": 40, "detail": 50, "swirl": 50, "boil": 50]),
        ],
        passes: [
            .run("tensor", scale: 0.5),
            .blur(scale: 0.5) { $0["size"] * 0.4 + 4 },
            .blur(scale: 0.25, input: 0) { $0["size"] * 3 + 40 },
            .blur(scale: 0.5, input: -1) { $0["size"] * (0.11 - $0["detail"] * 0.0007) },
            .run("field", scale: 0.5),
            .run("colors", scale: 0.5),
            .run("strokes"),
            .run("light"),
        ],
        animated: true, still: { $0["boil"] == 0 },
        showcase: ["size": 48],
        shader: PaintKit.flow + PaintKit.calm + PaintKit.strokes + PaintKit.relief + """
        float4 tensor(FX fx, P p) { return tensorAt(fx, fx.uv, 1.5); }
        float4 field(FX fx, P p) {
          float4 f = flowField(fx.pass(1, fx.uv).xyz, fx.pass(2, fx.uv).xyz, eddies(fx.pos / fx.px / 430.0 + 3.7, -0.45, p.swirl), p.flow);
          // A hand is never quite parallel.
          float sway = (vnoise(fx.pos / (p.size * 3.0) + 9.1) - 0.5) * 0.9 * (1.0 - 0.75 * f.z);
          f.xy = turn(f.xy, 2.0 * sway);
          return f;
        }
        // The colors to paint with. w: how much detail there is, below zero where there is nothing to paint.
        float4 colors(FX fx, P p) {
          float4 f = fx.prev();
          float r = p.size * mix(0.5, 0.22, p.detail) * mix(1.0, 0.4, smoothstep(0.1, 0.5, f.w));
          float4 c = calmColor(fx, fx.passT[3], f, max(r, 1.5 * fx.px), 300.0);
          return float4(c.rgb, c.a > 0.0 ? smoothstep(0.015, 0.16, f.w) : -1.0);
        }

        struct Stroke { float z, slope; float2 uv, at; float rnd, width; };
        // How much of a stroke's half width its edge takes: never less than the pixels can show.
        static float rim(float width) { return clamp(3.6 / width, 0.15, 0.5); }
        // Keeps the two strokes that lie on top.
        struct Pile {
          Stroke a, b;
          texture2d<float> colors; float2 origin, uvPerPixel; float3 here;
          float width, lift, fuss, exact, clock;
          // Boiling reorders the strokes: each rises to the top and sinks again.
          float rank(float3 rnd) const thread { return abs(fract(rnd.z * 0.5 + clock) * 2.0 - 1.0) + lift; }
          bool wants(float3 rnd) const thread { return rank(rnd) + fuss > b.z; }
          void hit(float2 at, float2 uv, float3 rnd) thread {
            if (all(at == a.at) || all(at == b.at)) return;
            // No two strokes are equally broad.
            float own = 0.52 + 0.48 * fract(rnd.z * 57.3), v = abs(uv.y) / own, w = width * own;
            if (v > 1.0) return;
            uv.y /= own;
            // Ragged ends, each bristle a little different.
            float u = abs(uv.x) / ((0.62 + 0.38 * vnoise(float2(uv.y * 4.0, rnd.z * 91.0))) * sqrt(1.0 - 0.6 * v * v));
            if (u > 1.0) return;
            float4 c = colors.sample(smpClamp, origin + at * uvPerPixel);
            if (c.a < 0.0) return;
            // Strokes of a color that doesn't fit here lose, so the picture's shapes stay clear.
            // At its sides and ends it sinks below the others, so steeply (in ranks per pixel).
            float edge = rim(w), slope = max(0.02, 2.0 * max(step(1.0 - edge, v) / edge, step(0.88, u) / 0.36) / w);
            // Nearly the same color is close enough. If not, every stroke would win right at its own start and lose next to it, and the paint would lie in beads.
            float other = length(c.rgb - here); other *= other / (other + 0.08);
            Stroke s = { rank(rnd) + fuss * c.a - exact * other - smoothstep(1.0 - edge, 1.0, v) - smoothstep(0.88, 1.0, u), slope, uv, at, rnd.z, w };
            if (s.z > a.z) { b = a; a = s; } else if (s.z > b.z) b = s;
          }
        };
        // Color of a stroke, and in w how high its paint stands.
        static float4 paintOf(FX fx, P p, Stroke s, float4 under) {
          if (s.width == 0.0) return under;
          float2 d = flowAt(fx, 4, s.at); float3 rnd = hash31(s.rnd * 733.0), more = hash31(s.rnd * 351.0 + 5.0);
          // Drawn one way or the other: thick where the brush is set down, thin where it lifts off.
          float run = more.x < 0.5 ? s.uv.x : -s.uv.x, v = abs(s.uv.y), y = s.uv.y * s.width * 0.5 / fx.px, x = s.uv.x * s.width * 3.5 / fx.px;
          // A brush picks up what lies beside it.
          float3 c = fx.pass(5, s.at / fx.size).rgb, beside = fx.pass(5, (s.at + float2(-d.y, d.x) * s.uv.y * s.width * 0.5) / fx.size).rgb;
          c = mix(c, beside, 0.7 * exp(-8.0 * length(c - beside)));
          // Furrows of the bristles, coarse and fine.
          float fine = smoothstep(0.35, 0.9, fx.px), broad = 3.2 + 0.05 * s.width / fx.px;
          float streak = vnoise(float2(y / broad + s.rnd * 371.0, x / 120.0 + s.rnd * 17.0)), hair = vnoise(float2(y / 2.3 + s.rnd * 131.0, x / 70.0));
          float bristle = mix(streak, streak * 0.55 + hair * 0.45, fine), edge = rim(s.width);
          // Paint pushed aside, more to one side than to the other.
          float ridge = smoothstep(0.55 - edge, 1.0 - edge, v) * (1.0 - smoothstep(1.0 - edge, 1.0, v)) * (0.62 + 0.55 * s.uv.y * (more.y < 0.5 ? 1.0 : -1.0));
          float3 lab = rgb2oklab(c);
          lab.x *= 1.0 + ((rnd.x - 0.5) * 0.24 + (streak - 0.5) * 0.22) * (0.4 + p.richness);
          lab.yz = lab.yz * (1.0 + 0.45 * p.richness) + (rnd.yz - 0.5) * (0.012 + 0.055 * p.richness);
          // A painter's darks are never black.
          lab.x += 0.09 * p.richness * exp(-7.0 * max(lab.x, 0.0));
          // Light colors are laid on thick, darks are thin and let the canvas through. A small brush holds less paint.
          float thick = (0.42 + 0.62 * lab.x) * mix(0.5, 1.0, smoothstep(5.0, 26.0, s.width / fx.px)) * (1.0 - 0.32 * smoothstep(-0.3, 1.0, run));
          return float4(oklab2rgb(lab), thick * (0.24 * rnd.y + 0.72 * bristle + 0.40 * ridge));
        }
        float4 strokes(FX fx, P p) {
          float4 base = fx.prev();
          float w = p.size;
          Pile k;
          // Where no stroke comes close to the color, the finest dabs do.
          k.a = { -0.9, 0, float2(0), float2(0), 0, 0 }; k.b = k.a;
          k.colors = fx.passT[5]; k.origin = fx.padO; k.uvPerPixel = fx.padS / fx.size; k.here = base.rgb;
          k.exact = (2.3 + 11.0 * p.detail) * 0.6 / (0.22 + luma(base.rgb)); k.clock = fx.time * p.boil * 0.4;
          k.width = w * 1.25; k.lift = 0.0; k.fuss = 0.0;
          walk(fx, 4, k.width, w * 3.3, 0.0, k);
          // Small strokes on top where there is detail.
          k.width = w * 0.46; k.lift = -0.7; k.fuss = 1.0;
          walk(fx, 4, k.width, w * 1.6, 1.0, k);
          float4 under = float4(base.rgb, 0.2);
          // A pixel or two of both where two strokes meet.
          float edge = 1.1 * max(k.a.slope, k.b.slope), top = smoothstep(-edge, edge, k.a.z - k.b.z); float4 c = paintOf(fx, p, k.a, under);
          if (top < 0.999) c = mix(paintOf(fx, p, k.b, under), c, top);
          // Thick paint fills the weave, and the brush leaves more on some places than on others.
          float thread_ = 6.5 * fx.px, bare = 0.35 + 0.65 * smoothstep(0.30, 0.70, vnoise(fx.pos / fx.px / 85.0 + 7.0));
          c.a += 0.55 * p.canvas * (weave(fx.pos / thread_, thread_) - 0.45) * bare * exp(-5.0 * c.a);
          return c;
        }
        float4 light(FX fx, P p) {
          float2 e = max(fx.unit(), fx.texel());
          float4 c = fx.prev(), l = fx.prev(fx.uv - float2(e.x, 0)), r = fx.prev(fx.uv + float2(e.x, 0)), t = fx.prev(fx.uv - float2(0, e.y)), b = fx.prev(fx.uv + float2(0, e.y));
          float3 from = lightFrom(p.light, 1.1), n = normalize(float3(-paintSlope(fx, e) * p.thickness * 3.3, 1.0));
          float2 g = gloss(n, from, 30.0);
          // Ridges keep the light off what lies behind them.
          float behind = clamp((max(fx.prev(fx.uv + from.xy * 3.0 * e).a, fx.prev(fx.uv + from.xy * 6.0 * e).a - 0.03) - c.a) * p.thickness * 1.3, 0.0, 1.0);
          float3 rgb = c.rgb * 0.56 + (l.rgb + r.rgb + t.rgb + b.rgb) * 0.11;
          rgb = rgb * mix(1.0, g.x, 0.75) * (1.0 - 0.35 * behind) + g.y * 0.55 * (0.25 + c.a) * shineOn(rgb);
          // On titles and cutouts the brush runs a little over the edge.
          float2 over_ = flowAt(fx, 4, fx.pos) * (c.a - 0.45) * p.size * 0.35;
          return premul(clamp(rgb, 0.0, 1.0), fx.src(fx.uv + over_ / fx.size).a);
        }
        """)
}
