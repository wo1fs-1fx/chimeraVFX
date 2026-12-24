import EditCore

extension PrintEffects {
    static let cutCollage = EffectDef(
        "cutCollage", "Cut-Out Collage", .print,
        about: "The person or main thing, cut out of a magazine with scissors: straight cuts, a white paper edge, printed in black and white, laid on colored paper and moved a little by hand a few times a second. Words are cut out letter by letter.",
        tags: ["scissors", "paper cutout", "magazine", "zine", "scrapbook", "stop motion", "punk", "documentary", "explainer", "ransom note", "mixed media", "rays", "halftone", "sticker", "photo montage", "cut out", "cutout", "cut paper", "outline", "white outline", "torn", "cutout animation", "collage"],
        params: [
            .choice("picture", "Cut-Out", "gray", [("gray", "Black and White"), ("copy", "Hard Photocopy"), ("color", "Own Colors")], "How the cut-out is printed"),
            .percent("dots", "Print Dots", 45, 0...100, "How clearly the dots of the print show"),
            .choice("behind", "Background", "paper", [("paper", "Colored Paper"), ("rays", "Paper Rays"), ("sun", "Paper Sun"), ("picture", "The Picture, Printed"), ("clear", "See-Through")], "See-through shows the clip below"),
            .color("color", "Paper Color", "#F0B52B").when("behind", "paper", "rays", "sun", "picture"),
            .color("second", "Second Paper", "#E2492F", "Every other ray, or the sun").when("behind", "rays", "sun"),
            .px("edge", "White Edge", 18, 0...80, "The paper left around it", slider: 0...50),
            .percent("corners", "Straight Cuts", 55, 0...100, "Down follows every curve, up cuts in long straight lines"),
            .percent("shadow", "Shadow", 60, 0...100, "How dark the shadow on the background is"),
            .number("rate", "Moves a Second", 5, 0...24, .none, "How often it is cut and laid down anew; 0 leaves it alone", slider: 0...12),
        ],
        presets: [
            EffectPreset("Punk Zine", ["picture": "copy", "behind": "picture", "color": "#FF5FA2", "edge": 12, "corners": 80, "dots": 60, "rate": 8]),
            EffectPreset("Sunburst", ["behind": "rays", "color": "#F7E3B5", "second": "#E2492F"]),
            EffectPreset("Old Encyclopedia", ["behind": "sun", "color": "#E9DDC2", "second": "#5E9C94", "dots": 70, "edge": 9, "corners": 40, "rate": 3]),
            EffectPreset("Kitchen Table", ["picture": "color", "behind": "paper", "color": "#7FB3D8", "dots": 25, "edge": 24, "corners": 70]),
            EffectPreset("Only the Cut-Out", ["behind": "clear", "picture": "color", "dots": 20]),
        ],
        // The shape (1) grows by the edge (2) and is softened (3), so that the corners of the cuts can be read from single points of it (4).
        passes: [.run("facts", scale: 0.05), .run("shape"), .run("grown", scale: 0.5) { max(1, Int(($0["edge"] / 7).rounded(.up))) },
                 .blur(scale: 0.5) { 4 + $0["corners"] * 0.8 }, .run("cut"), .blur(scale: 0.5) { _ in 15 }, .run("finish")],
        assets: [.subject], animated: true, still: { $0["rate"] == 0 }, margin: { $0["edge"] * 1.3 + 44 },
        shader: KeyEffects.subjectTools + PrintMetal.screens + PrintMetal.paper + """

        // What there is to cut out. Point 0: the average color, and how much of the clip is filled. Point 1: the middle of the shape, how much of
        // the clip it takes, and its average brightness. Point 2: where it begins, and how much its brightness varies.
        float4 facts(FX fx, P p) {
          int2 t = int2(floor(fx.map(fx.uv) * floor(fx.size / fx.padS * 0.05 + 0.5))); if (t.y > 0 || t.x > 2) return 0.0;
          float4 all = 0.0; for (int i = 0; i < 336; i++) all += fx.src((float2(i % 24, i / 24) + 0.5) / float2(24.0, 14.0)); all /= 336.0; if (t.x == 0) return all;
          bool alone = all.a < 0.94; float3 m = 0.0; float light = 0.0, squares = 0.0, top = 1.0;
          for (int i = 0; i < 336; i++) { float2 at = (float2(i % 24, i / 24) + 0.5) / float2(24.0, 14.0); float4 c = fx.src(at); float w = alone ? c.a : c.a * maskAt(fx, at); float y = luma(plain(c)); m += float3(at, 1.0) * w; light += y * w; squares += y * y * w; if (w > 0.5) top = min(top, at.y); }
          if (t.x == 2) return m.z < 1.0 ? float4(0.0, 1.0, 0.0, 0.0) : float4(top, sqrt(max(squares / m.z - light * light / (m.z * m.z), 0.0)), 0.0, 0.0);
          return m.z < 1.0 ? float4(0.5, 0.5, 0.0, luma(plain(all))) : float4(m.xy / m.z, m.z / 336.0, light / m.z);
        }
        // Titles, logos and keyed people bring their own shape.
        static bool alone(FX fx) { return fx.passT[0].read(uint2(0, 0)).a < 0.94; }
        static float4 found_(FX fx) { return fx.passT[0].read(uint2(1, 0)); }
        float4 shape(FX fx, P p) {
          float4 c = fx.src(); if (alone(fx)) return c;
          if (found_(fx).z > 0.004) return c * smoothstep(0.35, 0.65, evened(fx, 5.0 * fx.px));
          float2 d = (0.5 - abs(fx.uv - 0.5)) * fx.size - 0.075 * min(fx.size.x, fx.size.y); return c * clamp(min(d.x, d.y), 0.0, 1.0); // nobody there: the whole picture is cut out
        }
        float4 grown(FX fx, P p) {
          float r = p.edge / float(fx.iters), a = fx.prev().a; if (r < 0.01) return float4(a);
          for (int i = 0; i < 16; i++) { float t = (float(i) + 0.5 * float(fx.iter % 2)) * TAU / 16.0; a = max(a, fx.prev(fx.uv + float2(cos(t), sin(t)) * r / fx.size).a); }
          return float4(a);
        }

        static float turnOf(FX fx, P p) { return p.rate > 0.0 ? floor(fx.time * p.rate + 0.01) : 0.0; }
        // Laid down again by hand: a little turned, a little off.
        static float2 placed(FX fx, P p) {
          if (p.rate <= 0.0) return fx.uv; float3 h = hash31(turnOf(fx, p) + 3.7) - 0.5;
          return (turn((fx.uv - 0.5) * fx.size, h.z * 0.020) - h.xy * 9.0 * fx.px) / fx.size + 0.5;
        }
        static float2 corner(float2 c, float n) { return c + (mix(hash22(c + 5.3), hash22(c + n * 7.1 + 31.0), 0.45) - 0.5) * 0.66; }
        static float side(float2 a, float2 b, float2 q) { return (b.x - a.x) * (q.y - a.y) - (b.y - a.y) * (q.x - a.x); }
        // Scissors cut straight lines. The picture is laid out in irregular triangles; in each the cut runs straight between the points where the
        // softened shape is half there.
        float4 cut(FX fx, P p) {
          float2 uv = placed(fx, p); float4 own = fx.pass(1, uv); if (p.edge < 0.5 * fx.px) return float4(own.a);
          float n = turnOf(fx, p), g = (12.0 + 105.0 * p.corners) * fx.px, close = own.a; float2 q = uv * fx.size / g, c = floor(q);
          float2 v[16]; for (int i = 0; i < 16; i++) v[i] = corner(c + float2(i % 4 - 1, i / 4 - 1), n);
          float2 A = 0.0, B = 0.0, C = 0.0; bool hit = false;
          for (int i = 0; i < 18 && !hit; i++) {
            int k = i / 2, o = k / 3 * 4 + k % 3; A = v[o]; B = (i & 1) ? v[o + 5] : v[o + 1]; C = (i & 1) ? v[o + 4] : v[o + 5];
            hit = side(A, B, q) >= 0.0 && side(B, C, q) >= 0.0 && side(C, A, q) >= 0.0;
          }
          float a = fx.pass(3, A * g / fx.size).a, b = fx.pass(3, B * g / fx.size).a, d = fx.pass(3, C * g / fx.size).a; float2 e = B - A, f = C - A, h = q - A; float det = max(e.x * f.y - e.y * f.x, 1e-3);
          float2 slope = float2((b - a) * f.y - (d - a) * e.y, (d - a) * e.x - (b - a) * f.x) / det; float s = clamp((a + dot(slope, h) - 0.45) / max(length(slope), 0.02) * g + 0.5, 0.0, 1.0);
          // Nobody cuts into the picture: close to it the scissors follow its shape.
          for (int i = 0; i < 12; i++) { float t = float(i) * TAU / 12.0; close = max(close, fx.pass(1, uv + float2(cos(t), sin(t)) * (0.28 * p.edge + fx.px) / fx.size).a); }
          return float4(max(max(s, smoothstep(0.35, 0.65, close)), smoothstep(0.62, 0.68, fx.pass(3, uv).a))); // and nobody cuts out holes too small for scissors
        }

        // Ink of a print in dots: how much of this pixel it covers.
        static float dotsAt(float2 at, float share, float cell, float angle) { float d = dotDistance(fract(turn(at, angle) / cell) - 0.5, share, 0) * cell; return mix(share, clamp(0.5 - d, 0.0, 1.0), smoothstep(2.0, 4.0, cell)); }
        static float4 backdrop(FX fx, P p, float4 what, float top) {
          if (p.behind == 4) return 0.0;
          float2 q = fx.pos / fx.px, r = fx.pos - what.xy * fx.size; float n = turnOf(fx, p), small = min(fx.size.x, fx.size.y); float3 v = p.color.rgb;
          if (p.behind == 1) { // strips of paper that meet behind it
            constexpr int rays = 22; float k = fract(atan2(r.y, r.x) / TAU + 1.0 + floor(n * 0.5) * 0.004) * float(rays), i = floor(k); float2 cut_ = 0.0; for (int j = 0; j < 2; j++) cut_[j] = i + float(j) + (hash11(fmod(i + float(j), float(rays)) + 0.5) - 0.5) * 0.44;
            float at = k < cut_.x ? i - 1.0 : (k >= cut_.y ? i + 1.0 : i), off = min(abs(k - cut_.x), abs(k - cut_.y)) / float(rays) * TAU * length(r), odd = fmod(at + float(rays), 2.0);
            v = mix(v, p.second.rgb, mix(1.0 - odd, odd, clamp(off + 0.5, 0.0, 1.0))); v *= 1.0 - 0.07 * exp(-off / (5.0 * fx.px)) * step(0.5, odd) + 0.05 * (hash11(at + 9.0) - 0.5);
          } else if (p.behind == 2) { // a disc, not quite round
            constexpr int cuts = 23; float R = 0.40 * small; r.y = fx.pos.y - min(what.y * fx.size.y, top * fx.size.y + 0.42 * R); float2 d = 0.0;
            for (int j = 0; j < 2; j++) {
              float2 e = r - float(j) * float2(5.0, 9.0) * fx.px; float i = floor(fract(atan2(e.y, e.x) / TAU + 1.0) * float(cuts)), t0 = (i + 0.3 * (hash11(fmod(i, float(cuts)) + 2.0) - 0.5)) / float(cuts) * TAU, t1 = (i + 1.0 + 0.3 * (hash11(fmod(i + 1.0, float(cuts)) + 2.0) - 0.5)) / float(cuts) * TAU;
              float2 a = float2(cos(t0), sin(t0)) * R, b = float2(cos(t1), sin(t1)) * R; d[j] = side(a, b, e) / max(length(b - a), 1e-3);
            }
            v *= 1.0 - 0.45 * p.shadow * smoothstep(-9.0, 7.0, d.y / fx.px); v = mix(v, p.second.rgb, clamp(d.x + 0.5, 0.0, 1.0));
          } else if (p.behind == 3) {
            float4 s = fx.src(); float y = clamp(luma(plain(s)) * s.a + 1.0 - s.a, 0.0, 1.0); y = clamp(y * (alone(fx) ? 1.0 : clamp(0.42 / max(luma(plain(fx.passT[0].read(uint2(0, 0)))), 0.05), 0.8, 2.2)), 0.0, 1.0); float share = 0.92 * (1.0 - smoothstep(0.0, 0.95, y));
            v = mix(v, v * v * 0.16, mix(share, dotsAt(fx.pos, share, 8.0 * fx.px, 0.30), 0.35 + 0.65 * p.dots));
          }
          float grain_ = paperGrain(q + 300.0), hair = fibers(q, 46.0, 1.0); float2 m = fx.centered() / max(fx.aspect, 1.0);
          v = v * (1.0 + 0.11 * grain_ - 0.22 * dot(m, m)) + (luma(v) > 0.5 ? -0.05 : 0.07) * hair; return float4(clamp(v, 0.0, 1.0), 1.0) * (fx.margin ? fx.inside(fx.uv) : 1.0);
        }
        float4 finish(FX fx, P p) {
          bool own = alone(fx); float4 what = found_(fx), more = fx.passT[0].read(uint2(2, 0)); float2 uv = placed(fx, p), at = uv * fx.size, q = at / fx.px;
          float inside_ = own || !fx.margin ? 1.0 : fx.inside(fx.uv), there = fx.pass(4, fx.uv).r * inside_; float3 top = 0.0;
          if (there > 0.0) {
          float4 c = fx.pass(1, own ? uv : clamp(uv, 0.002, 0.998)); float3 v = plain(c), ink = float3(0.075, 0.066, 0.070), white = float3(0.960, 0.948, 0.915);
          // Printed so that the middle tones of the cut-out come out in the middle.
          float gain = clamp(0.47 / max(what.w, 0.04), 0.8, 2.6), y = clamp(luma(v) * gain, 0.0, 1.0); y = smoothstep(-0.02, 0.94, y); float flat_ = 1.0 - smoothstep(0.03, 0.10, more.y), share = clamp(1.0 - y + 0.34 * flat_, 0.0, 1.0), noise = paperGrain(q * 1.7), d = dotsAt(at, share, 6.4 * fx.px, 0.7854); float3 print;
          if (p.picture == 0) print = mix(white, ink, mix(share, d, p.dots) * 0.95);
          else if (p.picture == 1) { float k = smoothstep(0.47, 0.55, share + noise * 0.30); print = mix(white, ink, mix(k, max(k * step(0.5, d + share * 0.4), k * 0.86), p.dots) * (0.97 - 0.22 * smoothstep(0.1, 0.5, noise))); }
          else print = clamp(saturateColor(v * mix(1.0, gain, 0.45), 1.12) * (0.97 + (share - d) * p.dots * 0.9) + 0.02, 0.0, 1.0) * white;

          // Bright words would be lost on white paper: they are printed on black.
          float3 rim = own && what.w > 0.72 ? float3(0.10, 0.092, 0.096) : white; if (own && what.w > 0.72 && p.picture < 2) print = white;
          float2 light = float2(1.3, 1.9) * fx.px / fx.size; float lit = fx.pass(4, fx.uv + light).r - fx.pass(4, fx.uv - light).r;
          top = mix(rim * (1.0 + 0.05 * noise), print * (1.0 + 0.05 * noise), c.a); top *= 1.0 + 0.13 * lit * (lit < 0.0 ? 1.6 : 0.6);
          }
          if (there >= 1.0) return float4(clamp(top, 0.0, 1.0), 1.0);

          float4 under = backdrop(fx, p, what, more.x); float2 far = float2(6.0, 11.0) * fx.px / fx.size;
          float dark = p.shadow * inside_ * max(0.68 * fx.pass(5, fx.uv - far).r, 0.45 * fx.pass(4, fx.uv - far * 0.32).r);
          under = float4(under.rgb * (1.0 - dark), max(under.a, under.a + dark * (1.0 - under.a)));
          return over(premul(clamp(top, 0.0, 1.0), there), under);
        }
        """)
}
