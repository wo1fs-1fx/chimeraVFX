import VFXCore

extension PaintEffects {
    static let oilPaint = EffectDef(
        "oilPaint", "Oil Paint", .paint,
        about: "Turns the picture into an oil painting: flowing strokes that follow its shapes, thick paint that catches the light, canvas underneath.",
        tags: ["painting", "brush", "impasto", "canvas", "artistic", "strokes"],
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
        static float rim(float width) { return clamp(3.2 / width, 0.15, 0.5); }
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
            // Ragged ends, each bristle a little different.
            float v = abs(uv.y), u = abs(uv.x) / ((0.62 + 0.38 * vnoise(float2(uv.y * 4.0, rnd.z * 91.0))) * sqrt(1.0 - 0.6 * v * v));
            if (u > 1.0) return;
            float4 c = colors.sample(smpClamp, origin + at * uvPerPixel);
            if (c.a < 0.0) return;
            // Strokes of a color that doesn't fit here lose, so the picture's shapes stay clear.
            // At its sides and ends it sinks below the others, so steeply (in ranks per pixel).
            float edge = rim(width), slope = max(0.02, 2.0 * max(step(1.0 - edge, v) / edge, step(0.88, u) / 0.36) / width);
            Stroke s = { rank(rnd) + fuss * c.a - exact * length(c.rgb - here) - smoothstep(1.0 - edge, 1.0, v) - smoothstep(0.88, 1.0, u), slope, uv, at, rnd.z, width };
            if (s.z > a.z) { b = a; a = s; } else if (s.z > b.z) b = s;
          }
        };
        // Color of a stroke, and in w how high its paint stands.
        static float4 paintOf(FX fx, P p, Stroke s, float4 under) {
          if (s.width == 0.0) return under;
          float2 d = flowAt(fx, 4, s.at);
          float v = abs(s.uv.y), y = s.uv.y * s.width * 0.5 / fx.px, x = s.uv.x * s.width * 3.5 / fx.px;
          // A brush picks up what lies beside it.
          float3 c = fx.pass(5, s.at / fx.size).rgb, beside = fx.pass(5, (s.at + float2(-d.y, d.x) * s.uv.y * s.width * 0.5) / fx.size).rgb;
          c = mix(c, beside, 0.7 * exp(-8.0 * length(c - beside)));
          float fine = smoothstep(0.35, 0.9, fx.px), broad = 3.0 + 0.085 * p.size / fx.px;
          float streak = vnoise(float2(y / broad + s.rnd * 371.0, x / 90.0 + s.rnd * 17.0)), hair = vnoise(float2(y / 2.4 + s.rnd * 131.0, x / 60.0));
          float bristle = mix(streak, streak * 0.6 + hair * 0.4, fine), edge = rim(s.width), ridge = smoothstep(0.6 - edge, 1.0 - edge, v) * (1.0 - smoothstep(1.0 - edge, 1.0, v));
          float3 lab = rgb2oklab(c), rnd = hash31(s.rnd * 733.0);
          lab.x *= 1.0 + ((rnd.x - 0.5) * 0.22 + (streak - 0.5) * 0.18) * (0.4 + p.richness);
          lab.yz = lab.yz * (1.0 + 0.45 * p.richness) + (rnd.yz - 0.5) * 0.05 * p.richness;
          // Light colors are laid on thick, darks are thin and let the canvas through. A small brush holds less paint.
          float thick = (0.4 + 0.65 * lab.x) * mix(0.55, 1.0, smoothstep(6.0, 28.0, s.width / fx.px));
          return float4(oklab2rgb(lab), thick * (0.30 * rnd.y + 0.45 * bristle + 0.45 * ridge));
        }
        float4 strokes(FX fx, P p) {
          float4 base = fx.prev();
          float w = p.size;
          Pile k;
          // Where no stroke comes close to the color, the finest dabs do.
          k.a = { -0.9, 0, float2(0), float2(0), 0, 0 }; k.b = k.a;
          k.colors = fx.passT[5]; k.origin = fx.padO; k.uvPerPixel = fx.padS / fx.size; k.here = base.rgb;
          k.exact = (1.5 + 8.0 * p.detail) * 0.6 / (0.25 + luma(base.rgb)); k.clock = fx.time * p.boil * 0.4;
          k.width = w; k.lift = 0.0; k.fuss = 0.0;
          walk(fx, 4, w, w * 3.0, 0.0, k);
          // Small strokes on top where there is detail.
          k.width = w * 0.42; k.lift = -0.7; k.fuss = 1.0;
          walk(fx, 4, w * 0.42, w * 1.7, 1.0, k);
          float4 under = float4(base.rgb, 0.2);
          // One pixel of both where two strokes meet.
          float edge = 0.8 * max(k.a.slope, k.b.slope); float4 c = mix(paintOf(fx, p, k.b, under), paintOf(fx, p, k.a, under), smoothstep(-edge, edge, k.a.z - k.b.z));
          // Thick paint fills the weave.
          float thread_ = 7.0 * fx.px;
          c.a += p.canvas * weave(fx.pos / thread_, thread_) * exp(-6.0 * c.a);
          return c;
        }
        float4 light(FX fx, P p) {
          float2 e = max(fx.unit(), fx.texel());
          float4 c = fx.prev(), l = fx.prev(fx.uv - float2(e.x, 0)), r = fx.prev(fx.uv + float2(e.x, 0)), t = fx.prev(fx.uv - float2(0, e.y)), b = fx.prev(fx.uv + float2(0, e.y));
          float4 lt = fx.prev(fx.uv - e), rb = fx.prev(fx.uv + e), rt = fx.prev(fx.uv + float2(e.x, -e.y)), lb = fx.prev(fx.uv + float2(-e.x, e.y));
          // The slope over three rows, so that the edges of strokes catch the light without steps.
          float2 slope = (float2(r.a - l.a, b.a - t.a) * 2.0 + float2(rt.a + rb.a - lt.a - lb.a, lb.a + rb.a - lt.a - rt.a)) * 0.27 * sqrt(min(1.0, fx.px));
          float3 from = lightFrom(p.light, 1.1), n = normalize(float3(-slope * p.thickness * 2.6, 1.0));
          float2 g = gloss(n, from, 36.0);
          // Ridges keep the light off what lies behind them.
          float behind = clamp((fx.prev(fx.uv + from.xy * 4.0 * e).a - c.a) * p.thickness * 1.5, 0.0, 1.0);
          float3 rgb = c.rgb * 0.44 + (l.rgb + r.rgb + t.rgb + b.rgb) * 0.1 + (lt.rgb + rt.rgb + lb.rgb + rb.rgb) * 0.04;
          rgb = rgb * mix(1.0, g.x, 0.75) * (1.0 - 0.35 * behind) + g.y * 0.45 * (0.25 + c.a);
          // On titles and cutouts the brush runs a little over the edge.
          float2 over_ = flowAt(fx, 4, fx.pos) * (c.a - 0.45) * p.size * 0.35;
          return premul(clamp(rgb, 0.0, 1.0), fx.src(fx.uv + over_ / fx.size).a);
        }
        """)
}
