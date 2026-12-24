import EditCore

extension PrintEffects {
    static let paper = EffectDef(
        "paper", "Paper", .print,
        about: "The picture printed on real paper, a new sheet a few times a second: crumpled, folded, plain or cardboard, with fibers, creases that catch the light and ink rubbed off along them.",
        tags: ["crumpled", "creased", "folded", "wrinkled", "cardboard", "texture", "sheet", "stop motion", "old paper", "crumpled paper", "paper texture", "grunge", "crinkled", "letter", "poster", "sheet of paper"],
        params: [
            .percent("relief", "Relief", 60, 0...100, "How deep the creases and folds look"),
            .choice("kind", "Paper", "crumpled", [("crumpled", "Crumpled"), ("folded", "Folded"), ("plain", "Plain"), ("board", "Cardboard")], "What it is printed on"),
            .percent("worn", "Worn Creases", 45, 0...100, "Ink that has rubbed off along the creases").when("kind", "crumpled", "folded", "board"),
            .percent("grain", "Grain", 50, 0...100, "Fibers and unevenness of the paper"),
            .percent("print", "Printed Look", 60, 0...100, "How much the colors sink into the paper"),
            .color("color", "Paper Color", "#F5F0E6"),
            .percent("scale", "Crease Size", 100, 30...300, "From fine crumples to a few big folds").when("kind", "crumpled", "folded", "board"),
            .angle("light", "Light From", -60, "-90 is above, 0 is right").when("kind", "crumpled", "folded", "board"),
            .number("rate", "New Sheets", 8, 0...30, .fps, "How often a second the picture is printed on a fresh sheet, like stop motion; 0 keeps one sheet", slider: 0...15),
            .seed(),
        ],
        presets: [
            EffectPreset("One Sheet", ["rate": 0]),
            EffectPreset("Folded Map", ["kind": "folded", "worn": 70, "relief": 70, "rate": 0]),
            EffectPreset("Fine Print", ["kind": "plain", "grain": 70, "print": 80, "worn": 0]),
            EffectPreset("Cardboard Box", ["kind": "board", "color": "#C9A06C", "print": 85, "worn": 60, "rate": 0]),
            EffectPreset("Thrown Away", ["relief": 100, "worn": 90, "scale": 70]),
        ],
        memory: .held { $0["rate"] }, animated: true, still: { $0["rate"] == 0 },
        shader: PrintMetal.paper + PrintMetal.decay + """

        // A crease is never thinner than a pixel, or it would break into dots in a small picture. It gets fainter there instead.
        static float crease(FX fx) { return max(1.3, 0.75 / fx.px); }
        // `own` is a number for each sheet, 0..1: it decides which way the big creases run.
        static float2 crumpled(FX fx, float2 q, float2 light, float scale, int layers, float own) {
          return crumple(turn(q + jagged(q * 0.014, 3) * 5.0, own * TAU), turn(light, own * TAU), 420.0 * scale, layers, crease(fx));
        }
        // Folded evenly some time ago: panels that lie at slightly different angles, and creases that broke the print, worst where two of them meet.
        static float2 folded(FX fx, float2 q, float2 light, float scale, float own) {
          float2 size = fx.size / fx.px, n = max(2.0, round(size / (float2(480.0, 520.0) * scale))), at = q / size * n,
              tilt = hash22(floor(at) + own * 70.0) * 2.0 - 1.0, sum = float2(0.34 * dot(tilt, light), 0.0);
          for (int i = 0; i < 2; i++) {
            float along = i == 0 ? q.y : q.x, k = i == 0 ? at.x : at.y, line = round(k),
                d = (k - line) * (i == 0 ? size.x / n.x : size.y / n.y) + (vnoise(float2(along * 0.03 + own * 90.0, line * 9.0 + float(i))) - 0.5)
                    * 4.0;
            if (line < 0.5 || line > (i == 0 ? n.x : n.y) - 0.5) continue;
            float side = (fmod(line, 2.0) < 0.5 ? 1.0 : -1.0) * (i == 0 ? light.x : light.y) * sign(d), meets = i == 0 ? at.y : at.x;
            meets = abs(meets - round(meets)) * (i == 0 ? size.y / n.y : size.x / n.x);
            sum.x += side * (0.80 * exp(-abs(d) / 9.0) + 0.34 * exp(-abs(d) / 80.0)) + 0.3 * exp(-abs(d) / 1.3);
            float2 a = float2(along + own * 5000.0, d);
            float wide = 0.9 + 6.0 * smoothstep(0.40, 0.90, vnoise(float2(a.x * 0.017, line + 40.0))) + 11.0 * exp(-meets / 16.0);
            sum.y = max(sum.y, smoothstep(0.10, -0.12, abs(d) / wide - 1.0 + (0.5 - grit(a * float2(0.16, 0.24) + line * 7.0, 4)) * 4.0));
          }
          float2 small = crumpled(fx, q + own * 2000.0, light, scale, 4, own); return float2(sum.x + small.x * 0.28, max(sum.y, small.y * 0.5));
        }

        float4 effect(FX fx, P p) {
          float n = float(p.seed) * 1.7 + 0.2 + (p.rate < 0.01 ? 0.0 : 3.1 * floor(fx.time * p.rate + 0.001)), own = hash11(n + 7.0);
          float2 q = fx.pos / fx.px, moved = q + hash21(n) * 2000.0;
          float2 light = float2(cos(p.light), sin(p.light)) * -1.0; float4 s = fx.src(); float3 c = plain(s); float2 sheet = 0.0;
          if (p.kind == 0) sheet = crumpled(fx, moved, light, p.scale, 6, own); else if (p.kind == 1) sheet = folded(fx, q, light, p.scale, own);
          float slow = fbm(moved * 0.0031, 3) - 0.5, tooth = paperGrain(moved),
              hair = fibers(moved, 30.0, 1.0) - 0.7 * fibers(moved + 13.0, 41.0, 4.0);
          float3 stock = p.color.rgb;
          if (p.kind == 3) {
            // Ribs show through the top sheet; flecks and a few dents.
            float rib = sin(moved.x * TAU / 21.0 + 1.6 * vnoise(moved * 0.004)); float2 dent = crumpled(fx, moved, light, 1.6 * p.scale, 2, own);
            sheet = float2(rib * 0.17 * (0.4 + 1.2 * vnoise(moved * float2(0.004, 0.012))) + dent.x * 0.32, dent.y * 0.8);
            stock *= 1.0 + 0.35 * (grit(moved * float2(0.06, 0.5), 3) - 0.5) - 0.25 * specks(moved, 15.0, 0.35, 2.0); hair *= 2.2;
          }
          float light_ = 1.0 + p.relief * (sheet.x / (1.0 + 0.8 * abs(sheet.x)) * (sheet.x > 0.0 ? 0.90 : 0.80) + 0.12 * slow - 0.05),
              rough = 1.0 + p.grain * (p.kind == 2 ? 1.8 : 1.0) * (0.15 * tooth + 0.05 * hair);
          // Ink sinks in: whites become paper, blacks stay a little open and the tooth of the sheet shows in flat color.
          float3 ink = mix(c, 0.075 + 0.925 * saturateColor(c, 0.9), p.print);
          ink = mix(ink, float3(1.0), p.print * p.grain * 0.30 * smoothstep(0.58, 0.78, grit(moved * 0.45, 3)));
          float3 printed = mix(c * mix(float3(1.0), stock, 0.35), ink * stock, p.print);
          // Crumbs of ink fall off along the creases.
          float crumbs = grit(moved * 0.21, 4),
              gone = p.worn * smoothstep(0.0, 0.22, pow(sheet.y, 0.45) * (0.55 + 0.75 * p.worn) - 1.25 + 1.35 * crumbs) + 0.25 * p.worn * sheet.y;
          printed = mix(printed, stock * 0.97, clamp(gone, 0.0, 1.0) * (p.kind == 1 ? 1.0 : 1.3 / crease(fx)));
          printed = clamp(printed * rough, 0.0, 1.0);
          // Light on a crease brightens colors, but nothing gets whiter than paper.
          return premul(light_ < 1.0 ? printed * light_ : 1.0 - pow(1.0 - printed, float3(light_)), s.a);
        }
        """)

    static let crackedPaint = EffectDef(
        "crackedPaint", "Cracked Paint", .print,
        about: "An old painting or a painted wall that dried out: a web of cracks, plates with curled edges, flakes that fell off and yellowed varnish.",
        tags: ["craquelure", "old painting", "museum", "antique", "dry", "flaking", "mural", "old", "peeling", "chipped", "cracks", "crackle", "wall", "flaking paint", "decay"],
        params: [
            .percent("cracks", "Cracks", 60, 0...100, "How many cracks there are and how far they gape"),
            .px("size", "Plate Size", 95, 15...800, "From one crack to the next", slider: 30...300),
            .percent("curl", "Curled Edges", 60, 0...100, "How much the edges of the plates stand up and catch the light"),
            .percent("missing", "Missing Flakes", 25, 0...100, "How much paint has fallen off"),
            .percent("varnish", "Old Varnish", 45, 0...100, "A yellow-brown film that darkened over the years"),
            .color("gap", "Crack Color", "#1C140E"),
            .color("under", "Ground Color", "#CDBFA6", "Shows where flakes are missing").when("missing", over: 0),
            .angle("light", "Light From", -135, "-90 is above, 0 is right"),
            .seed(),
        ],
        presets: [
            EffectPreset("Museum Piece", ["size": 60, "cracks": 45, "curl": 40, "missing": 4, "varnish": 80]),
            EffectPreset("Old Mural", ["size": 150, "cracks": 75, "missing": 55, "varnish": 15, "under": "#B9B2A6"]),
            EffectPreset("Desert Floor", ["size": 230, "cracks": 100, "curl": 90, "missing": 0, "varnish": 25, "gap": "#2A1A10"]),
            EffectPreset("Porcelain Glaze", ["size": 80, "cracks": 25, "curl": 0, "missing": 0, "varnish": 0, "gap": "#3A3F45"]),
        ],
        passes: [.run("surface"), .run("effect")],
        shader: PrintMetal.paper + PrintMetal.decay + """

        static float2 place(FX fx, P p) { return fx.pos / fx.px + hash21(float(p.seed) * 1.91 + 0.7) * 2000.0; }

        // r: how high the paint stands (0.5 flat, 0 gone), g: cracks, b: what is left of the paint, a: each plate a shade of its own.
        float4 surface(FX fx, P p) {
          float2 q = place(fx, p), jag = jagged(q * 0.024, 4); float size = p.size / fx.px, fine = size * 0.40, wear = fbm(q * 0.0035 + 8.0, 4);
          float3 big = plates(q / size + jag * 6.5 / size), small = plates(q / fine + jag * 5.0 / fine + 7.0);
          float a = big.x * size, b = small.x * fine, h = hash12(big.yz), open_ = p.cracks * (0.55 + 0.9 * wear);
          float width = open_ * (0.4 + 2.6 * vnoise(q * 0.02 + 3.0)) * min(1.6, 0.6 + size / 180.0),
              split = step(1.0 - 1.15 * p.cracks, hash12(big.yz + 9.0));
          float thin = open_ * (0.25 + 0.9 * vnoise(q * 0.034 + 13.0)),
              crack = max(smoothstep(width + 0.7, width - 0.4, a) * smoothstep(0.0, 0.12, p.cracks),
                  smoothstep(thin + 0.6, thin - 0.3, b) * split * 0.85);
          // Plates curl where they end, some more than others.
          float reach_ = clamp(size * 0.13, 3.0, 26.0),
              high = exp(-max(a - width, 0.0) / reach_) * (0.45 + 0.75 * h) + split * 0.45 * exp(-max(b - thin, 0.0) / (reach_ * 0.5));
          float hold = wear * 0.75 + 0.40 * hash12(small.yz + 5.0) + 0.16 * h + 0.22 * (grit(q * 0.11, 3) - 0.5),
              need = p.missing > 0.001 ? mix(0.30, 0.67, p.missing) : -1.0, left = hold - need,
              paint = clamp(left / max(fwidth(left), 0.002) + 0.5, 0.0, 1.0);
          return float4((0.5 + 0.5 * min(high, 1.0)) * paint, crack, paint, h);
        }

        float4 effect(FX fx, P p) {
          float4 pic = fx.src(), s = fx.pass(0, fx.uv);
          float2 q = place(fx, p), to_light = float2(cos(p.light), sin(p.light)), e = to_light * fx.unit() * 1.3; float3 c = plain(pic);
          // Each plate lies a little differently, so it shines a little differently too.
          c *= 1.0 + 0.16 * p.cracks * (s.a - 0.5); float film = p.varnish * (0.72 + 0.56 * fbm(q * 0.006, 4));
          c = mix(c, (0.05 + 0.90 * c) * float3(0.93, 0.80, 0.52), film * 0.85);
          float slope = fx.pass(0, fx.uv - e).r - fx.pass(0, fx.uv + e).r, rise = clamp(slope * p.curl * 2.6 * s.b, -1.0, 1.0);
          float3 lit = c * (1.0 + 0.75 * rise) + 0.20 * max(rise, 0.0) * (0.4 + c);
          float3 base = p.under.rgb * (0.82 + 0.36 * grit(q * 0.09, 4)) * (1.0 - 0.12 * p.varnish); float shade = fx.pass(0, fx.uv + e * 2.2).b;
          base *= 1.0 - 0.50 * shade * (1.0 - s.b); // the edge of the paint throws a shadow
          lit = mix(lit, p.gap.rgb, s.g * (0.94 - 0.25 * s.a) * s.b); lit = mix(base, lit, s.b); lit *= 1.0 - 0.45 * s.g * (1.0 - s.b);
          return premul(clamp(lit * (1.0 + 0.05 * paperGrain(q)), 0.0, 1.0), pic.a);
        }
        """)

    static let streetPoster = EffectDef(
        "streetPoster", "Street Poster", .print,
        about: "The picture pasted on a wall in the street: wrinkles from the wet paste, strips torn off down to older posters and the wall, sun-bleached and rained on.",
        tags: ["wheatpaste", "bill", "ripped", "torn", "urban", "billboard", "wall", "weathered", "street art", "art", "poster wall", "peeling poster", "grunge", "pasted", "concert poster", "layers"],
        params: [
            .percent("torn", "Torn Off", 35, 0...100, "How much of the paper is gone"),
            .percent("wrinkles", "Wrinkles", 55, 0...100, "Ridges that formed when the paste was wet"),
            .percent("fade", "Sun and Rain", 40, 0...100, "Bleached colors, runs and grime"),
            .choice("wall", "Wall", "brick", [("brick", "Brick"), ("concrete", "Concrete"), ("boards", "Wooden Boards"), ("clear", "Nothing")],
                    "What it hangs on; “Nothing” leaves the holes open"),
            .percent("older", "Older Posters", 60, 0...100, "How much of what was pasted before is still there under the tears"),
            .percent("inset", "Wall Around It", 3, 0...30, "How much of the wall shows at the sides"),
            .percent("scale", "Damage Size", 100, 30...300, "From many small tears to a few big ones"),
            .seed(),
        ],
        presets: [
            EffectPreset("Fresh Paste", ["torn": 8, "wrinkles": 80, "fade": 15]),
            EffectPreset("Ripped Down", ["torn": 75, "wrinkles": 60, "fade": 50, "older": 80]),
            EffectPreset("Building Site", ["wall": "boards", "torn": 40, "inset": 8]),
            EffectPreset("Last Summer", ["fade": 95, "torn": 45, "wrinkles": 40, "wall": "concrete"]),
        ],
        passes: [.run("sheet", scale: 0.5), .run("layers"), .blur(scale: 0.25) { _ in 12 }, .run("effect")],
        shader: PrintMetal.paper + PrintMetal.decay + """

        static float2 place(FX fx, P p) { return (fx.pos / fx.px) / p.scale + hash21(float(p.seed) * 2.3 + 0.4) * 2000.0; }
        static float ridge(float n, float sharp) { float t = n * 2.0 - 1.0; return pow(max(1.05 - sqrt(t * t + 0.007), 0.0), sharp); }

        // r: height of the wrinkles, g: how loose the paper is, b: runs, a: clouds.
        float4 sheet(FX fx, P p) {
          float2 q = place(fx, p), w = float2(vnoise(q * 0.0045), vnoise(q * 0.0045 + 30.0)) * 2.0 - 1.0, d = turn(q, 0.35) + w * 60.0;
          float high = ridge(vnoise(d * float2(0.0125, 0.0030)), 9.0) * smoothstep(0.30, 0.65, vnoise(q * 0.0060 + 9.0))
              + 0.7 * ridge(vnoise(turn(d, -0.9) * float2(0.017, 0.0048) + 20.0), 10.0) * smoothstep(0.40, 0.7, vnoise(q * 0.0071 + 19.0))
              + 0.30 * ridge(vnoise(turn(d, 0.5) * float2(0.047, 0.013) + 50.0), 7.0) * smoothstep(0.35, 0.7, vnoise(q * 0.0091 + 29.0))
              + 0.35 * fbm(q * 0.010, 3);
          float loose = fbm((q + w * 40.0) * float2(0.0050, 0.0027) + 60.0, 4);
          return float4(high, loose, drips(q, 120.0, 0.65, 2.0), fbm(q * 0.0052 + 90.0, 5));
        }

        // Paper tears along jagged lines and leaves a rim of its white core. r: the print, g: the print and its rim, b: older posters, a: their rim.
        float4 layers(FX fx, P p) {
          float2 q = place(fx, p), e = (min(fx.uv, 1.0 - fx.uv) - p.inset) * fx.size / fx.px; float4 s = fx.pass(0, fx.uv);
          float2 fray = jagged(q * 0.030, 5); float side = min(e.x, e.y) + fray.x * 2.4 + 1.5 * fray.y;
          float corner = exp(-length(max(e, 0.0)) / 170.0) + 0.6 * exp(-max(min(e.x, e.y), 0.0) / 45.0);
          float loose = s.g + 0.055 * fray.x + 0.20 * corner - 0.04, need = p.torn > 0.001 ? mix(0.79, 0.45, p.torn) : 2.0, left = need - loose,
              soft = max(fwidth(left), 0.0008);
          float rim = 0.006 + 0.060 * smoothstep(0.25, 0.85, vnoise(q * 0.013 + 4.0)) + 0.012 * fray.y,
              open_ = clamp(side / max(fwidth(side), 0.001) + 0.5, 0.0, 1.0);
          float print = clamp((left - max(rim, 0.002)) / soft + 0.5, 0.0, 1.0), paper = clamp(left / soft + 0.5, 0.0, 1.0);
          // Below 0 the older ones are still there.
          float deep = (0.62 - p.older) * 0.75 - (s.a - 0.5) * 1.5 - 0.09 * fray.y - left * 0.6, rough = max(fwidth(deep), 0.0008);
          float old = clamp(0.5 - deep / rough, 0.0, 1.0), oldRim = clamp(0.5 - (deep - 0.05 * vnoise(q * 0.02 + 14.0)) / rough, 0.0, 1.0);
          return float4(print * open_, paper * open_, old * step(0.001, p.older) * step(0.0, side + 14.0),
              oldRim * step(0.001, p.older) * step(0.0, side + 14.0));
        }

        // What hung here before: bills in tired colors, with a big shape and some lines on each.
        static float3 before(float2 q) {
          float2 c = q / float2(560.0, 760.0) + float2(0.0, 0.37 * floor(q.x / 560.0)), i = floor(c), f = c - i;
          float3 h = hash32(i + 6.0), m = hash32(i.yx + 2.0);
          const float3 inks[6] = { float3(0.78, 0.36, 0.28), float3(0.85, 0.70, 0.36), float3(0.32, 0.50, 0.53), float3(0.86, 0.80, 0.70),
              float3(0.36, 0.36, 0.46), float3(0.80, 0.55, 0.52) };
          float3 a = inks[int(h.x * 5.99)], b = inks[int(fract(h.x + 0.2 + 0.6 * h.y) * 5.99)]; float2 d = (f - 0.5) * float2(560.0, 760.0);
          float shape = m.x < 0.45 ? step(length(d - (m.yz - 0.5) * 200.0), 150.0 + 120.0 * h.z) : step(fract((d.x * m.y + d.y) / 170.0), 0.45);
          float row = floor(d.y / 34.0),
              line = step(0.35, fract(d.y / 34.0)) * step(abs(d.x) - 150.0 - 90.0 * hash12(float2(row, h.y)), 0.0) * step(0.62, fract(f.y + h.z))
                  * step(0.22, vnoise(float2(d.x * 0.09, row * 3.0)));
          float3 ink = mix(mix(a, b, shape), h.z > 0.5 ? float3(0.90, 0.86, 0.78) : float3(0.17, 0.16, 0.18), line * 0.9);
          return mix(ink, float3(0.80, 0.76, 0.68), 0.28 + 0.22 * vnoise(q * 0.02));
        }

        float4 effect(FX fx, P p) {
          float2 q = place(fx, p), e = fx.unit() * 1.3, uv = (fx.uv - 0.5) / (1.0 - 2.0 * p.inset) + 0.5;
          float4 s = fx.pass(0, fx.uv), l = fx.pass(1, fx.uv), near = fx.pass(2, fx.uv);
          float4 pic = fx.src(uv, 1); float3 c = plain(pic), stock = float3(0.93, 0.91, 0.86) * (1.0 + 0.10 * paperGrain(q));
          float g = grit(q * 0.16, 4), cloud = smoothstep(0.35, 0.72, s.a); // bleached in patches, printed on cheap paper
          c = mix(c, float3(luma(c)) * float3(0.95, 1.0, 1.04), 0.55 * p.fade); c = mix(c, 0.34 + 0.62 * c, p.fade * (0.45 + 0.55 * cloud));
          c = mix(c, c * stock * 1.05, 0.8);
          float2 far = max(fx.unit(), fx.texel()) * 3.0;
          float slope = fx.pass(0, fx.uv - far).r - fx.pass(0, fx.uv + far).r,
              wet = clamp(-slope * 2.2 * p.wrinkles * 3.0 * fx.unit().x / far.x, -0.60, 0.55);
          float worn = smoothstep(0.55, 1.0, s.r * p.wrinkles + 0.35 * g); c = mix(c, stock, worn * p.fade * 0.8);
          float3 dirty = mix(float3(1.0), float3(0.42, 0.36, 0.30), clamp(p.fade
              * (0.55 * s.b * (0.5 + g) + 0.40 * smoothstep(0.52, 0.82, s.a + 0.7 * (g - 0.5))), 0.0, 0.85));
          float3 paper = mix(stock * (0.86 + 0.24 * grit(q * 0.35, 3)), c, l.r) * (1.0 + wet); paper += 0.07 * max(wet, 0.0);
          float3 bill = mix(stock * 0.94, before(q), l.b) * (1.0 + 0.5 * wet) * (0.88 + 0.2 * g),
              wall = ground(p.wall == 0 ? 5 : (p.wall == 1 ? 2 : 6), fx.pos / fx.px);
          // Dried paste, still showing the strokes of the brush.
          float2 b = turn(q + 14.0 * vnoise(q * 0.012), -0.45);
          float stroke = 0.6 * vnoise(b * float2(0.007, 0.13)) + 0.4 * vnoise(b * float2(0.015, 0.36));
          wall = mix(wall, float3(0.80, 0.77, 0.70), 0.34 * smoothstep(0.38, 0.72, stroke) * smoothstep(0.38, 0.62, s.a) * (0.7 + 0.6 * g));
          wall *= 1.0 - 0.42 * smoothstep(0.05, 0.9, near.a) * (1.0 - l.a);
          float3 under = mix(wall, bill, l.a) * (1.0 - 0.45 * smoothstep(0.05, 0.9, near.g)); float3 all = mix(under, paper, l.g) * dirty;
          float edge_ = fx.pass(1, fx.uv + e).g - fx.pass(1, fx.uv - e).g + 0.6 * (fx.pass(1, fx.uv + e).r - fx.pass(1, fx.uv - e).r);
          all *= 1.0 + 0.30 * max(edge_, 0.0) - 0.40 * max(-edge_, 0.0);
          float there = p.wall == 3 ? max(l.g, l.a) : 1.0; if (p.wall == 3) all = mix(mix(paper, bill, l.a), paper, l.g) * dirty;
          return premul(clamp(all, 0.0, 1.0), pic.a * there);
        }
        """)

    static let wornTee = EffectDef(
        "wornTee", "Worn T-Shirt Print", .print,
        about: "A thick print on a T-shirt after a hundred washes: cracked, rubbed off in places so the knit shows through, on soft folds of cloth.",
        tags: ["shirt", "fabric", "cloth", "merch", "plastisol", "cracked", "textile", "band tee", "washed", "vintage", "t-shirts", "distressed", "cracked print", "tee", "clothing", "faded"],
        params: [
            .percent("wear", "Wear", 48, 0...100, "How cracked and rubbed off the print is"),
            .percent("wash", "Washed Out", 35, 0...100, "How pale the colors have become"),
            .color("shirt", "Shirt", "#26262B").when("full", "true"),
            .choice("skip", "Shirt Shows In", "dark", [("dark", "Dark Parts"), ("bright", "Bright Parts"), ("none", "Worn Spots Only")],
                    "Which parts of the picture get no ink, as on real shirts"),
            .percent("folds", "Folds", 45, 0...100, "Soft waves of the cloth"),
            .percent("fabric", "Fabric", 60, 0...100, "How clearly the knit shows"),
            .px("knit", "Knit Size", 6, 3...60, "How coarse the cloth is", slider: 3...20).when("fabric", over: 0),
            .percent("inset", "Shirt Around It", 6, 0...40, "Room between the print and the sides"),
            .toggle("full", "Show the Shirt", true, "Off keeps only the print, with holes where it is worn"),
            .seed(),
        ],
        presets: [
            EffectPreset("Band Merch", ["wear": 70, "wash": 45, "shirt": "#17171A"]),
            EffectPreset("Summer Camp", ["shirt": "#E8E2D2", "skip": "bright", "wash": 50, "wear": 60]),
            EffectPreset("Brand New", ["wear": 4, "wash": 0, "folds": 35]),
            EffectPreset("Thrift Store Blue", ["shirt": "#2F4E77", "wear": 90, "wash": 70]),
        ],
        passes: [.run("cloth", scale: 0.25), .run("effect")],
        shader: PrintMetal.paper + PrintMetal.decay + """

        static float2 place(FX fx, P p) { return fx.pos / fx.px + hash21(float(p.seed) * 1.13 + 0.9) * 2000.0; }

        // r: soft folds as height, g: where the print is worn, b: a finer version of it.
        float4 cloth(FX fx, P p) {
          float2 q = place(fx, p), w = float2(vnoise(q * 0.0021), vnoise(q * 0.0021 + 40.0)) * 2.0 - 1.0, d = turn(q, 0.5) + w * 190.0;
          float t = vnoise(d * float2(0.0046, 0.0012)) * 2.0 - 1.0, s = vnoise(turn(d, 0.8) * float2(0.0082, 0.0024) + 9.0) * 2.0 - 1.0;
          return float4(1.25 * (1.0 - sqrt(t * t + 0.02)) + 0.55 * (1.0 - sqrt(s * s + 0.02))
              + 0.7 * vnoise(q * 0.0031 + 4.0), fbm(q * 0.0042 + 20.0, 4), fbm(q * 0.021, 3), 1.0);
        }

        // Rows of little V's. x: how high the thread lies, y: 1 on the thread, 0 in the gaps between the columns.
        static float2 stitches(float2 q, float size) {
          float2 k = q / float2(size, size * 0.82);
          float across = abs(fract(k.x) - 0.5) * 2.0, up = fract(k.y + across * 0.55 + 0.02 * sin(k.x * 3.0)), leg = 1.0 - abs(up * 2.0 - 1.0);
          return float2(pow(leg, 0.7) * (0.55 + 0.45 * sin(clamp(across, 0.0, 1.0) * PI)),
              smoothstep(0.0, 0.35, 1.0 - across) * smoothstep(0.0, 0.22, across));
        }

        float4 effect(FX fx, P p) {
          float2 q = place(fx, p), uv = (fx.uv - 0.5) / (1.0 - 2.0 * p.inset) + 0.5; float4 s = fx.pass(0, fx.uv);
          // Where a stitch gets too small to draw, the knit fades to its average.
          float2 bent = q + float2(vnoise(q * 0.011), vnoise(q * 0.011 + 5.0)) * 7.0 + s.r * 9.0, yarn = stitches(bent, p.knit / fx.px);
          float seen = p.fabric * smoothstep(2.0, 4.0, p.knit), high = mix(0.49, yarn.x, seen), gap = mix(0.72, yarn.y, seen);
          float2 e = fx.unit() * 9.0;
          float slope = fx.pass(0, fx.uv + e).r - fx.pass(0, fx.uv - e).r, soft = 1.0 + p.folds * clamp(slope * 3.6, -0.55, 0.5),
              fuzz = grit(q * 0.42, 3);
          float3 shirt = p.shirt.rgb * (0.78 + 0.42 * high) * (0.72 + 0.28 * gap) * (0.93 + 0.14 * fuzz);
          shirt = mix(shirt, shirt * 0.86 + 0.07, p.wash * 0.8);
          float4 pic = fx.src(uv, 1); float3 c = plain(pic); float l = luma(c), jitter = 0.12 * (fuzz - 0.5) + 0.10 * (0.5 - high) * seen;
          float ink = p.skip == 0 ? smoothstep(0.05, 0.19, l + jitter) : (p.skip == 1 ? smoothstep(0.93, 0.80, l + jitter) : 1.0);
          float2 side = (0.5 - p.inset - abs(fx.uv - 0.5)) * fx.size / fx.px + 1.6 * (jagged(q * 0.05, 3));
          ink *= p.inset > 0.001 ? smoothstep(-0.6, 0.6, min(side.x, side.y)) : 1.0;
          // The print is a skin: it breaks into small plates where the cloth stretched, and those come off one by one.
          float worn = clamp((s.g - 0.5) * 2.4 + 0.5 + 0.30 * (s.b - 0.5), 0.0, 1.0), much = p.wear * (0.22 + 1.15 * worn);
          float2 jag = jagged(q * 0.05, 3);
          float3 big = plates(q / float2(34.0, 21.0) + jag * 0.26), small = plates(q / float2(13.0, 9.0) + jag * 0.34 + 3.0);
          float a = big.x * 24.0, b = small.x * 10.0;
          float wide = 2.0 * smoothstep(0.08, 1.05, much + 0.30 * (vnoise(q * 0.03) - 0.5)), thin = 1.2 * smoothstep(0.55, 1.15, much);
          float broken = max(smoothstep(wide + 0.5, wide - 0.5, a) * step(0.02, wide),
              smoothstep(thin + 0.4, thin - 0.4, b) * step(0.02, thin) * 0.9);
          float hold = 1.06 - much * 0.62 - 0.46 * hash12(small.yz + 2.0) * smoothstep(0.1, 0.6, p.wear)
              - 0.34 * (grit(q * 0.12, 3) - 0.35) * smoothstep(0.0, 0.4, p.wear);
          broken = max(broken, smoothstep(0.31, 0.25, hold));
          float rubbed = clamp(much * 1.25 - 0.55, 0.0, 1.0);
          broken = max(broken, rubbed * smoothstep(0.66 - 0.40 * rubbed, 0.20, high * 0.7 + fuzz * 0.5 - 0.1)); ink *= 1.0 - broken;
          c = mix(c, mix(float3(l), c, 0.72) * 0.80 + 0.13, p.wash);
          float3 print = c * (1.0 - p.fabric * (0.20 * (1.0 - high) + 0.10 * (1.0 - gap))) + 0.02;
          float full = p.full ? 1.0 : 0.0, a_ = ink * pic.a; float3 all = mix(shirt, print, p.full ? a_ : 1.0) * soft;
          return premul(clamp(all, 0.0, 1.0), max(full, a_));
        }
        """)
}
