import EditCore

extension PrintEffects {
    static let photocopy = EffectDef(
        "photocopy", "Photocopy", .print,
        about: "A copy of a copy of a copy: harsh black toner that breaks up into grain, hollow blacks, streaks from a dirty drum and a sheet that never lies straight.",
        tags: ["xerox", "copier", "toner", "zine", "punk", "flyer", "black and white", "stop motion", "copy machine", "photocopier", "flyers", "gig flyer", "grunge", "high contrast", "photocopied"],
        params: [
            .integer("copies", "Generations", 3, 1...12, "How often the copy was copied again; each time it gets harsher and drifts"),
            .percent("contrast", "Contrast", 60, 0...100, "How hard gray turns into black or white"),
            .percent("grain", "Grain", 55, 0...100, "How coarsely gray breaks up"),
            .percent("hollow", "Hollow Blacks", 45, 0...100, "Large black areas come out thin and blotchy in the middle"),
            .percent("dirt", "Dirt", 45, 0...100, "Specks, pinholes and streaks along the page"),
            .angle("skew", "Skew", 0.7, "How crooked the sheet lay", -30...30),
            .number("rate", "New Copies", 6, 0...30, .fps, "How often a second the picture is copied anew; 0 copies every frame onto the same sheet", slider: 0...15),
            .color("ink", "Toner", "#141417"),
            .color("paper", "Paper", "#F3F1EA"),
        ],
        presets: [
            EffectPreset("Punk Flyer", ["copies": 6, "contrast": 85, "grain": 70, "dirt": 70, "skew": -2]),
            EffectPreset("Clean Copy", ["copies": 1, "contrast": 35, "grain": 35, "hollow": 20, "dirt": 15, "skew": 0]),
            EffectPreset("Pink Paper", ["copies": 4, "paper": "#FF9EC4", "ink": "#1A1220"]),
            EffectPreset("Lost Generation", ["copies": 12, "contrast": 75, "hollow": 80, "dirt": 80, "rate": 3]),
        ],
        passes: [.blur(scale: 0.25) { _ in 110 }, .run("original"), .run("copy", times: { Int($0["copies"]) }), .blur(scale: 0.25) { _ in 34 }, .run("sheet")],
        memory: .held { $0["rate"] }, animated: true, still: { $0["rate"] == 0 },
        shader: PrintMetal.cells + PrintMetal.shapes + PrintMetal.paper + """

        static float copyNumber(FX fx, P p) { return p.rate < 0.01 ? 0.0 : floor(fx.time * p.rate + 0.01); }

        // The picture on the glass: gray, lying a little crooked. Past its edge is the lid.
        float4 original(FX fx, P p) {
          float n = copyNumber(fx, p); float3 h = hash31(n + 3.0) - 0.5; bool still = p.rate < 0.01;
          float2 c = fx.uncentered(turn(fx.centered(), -p.skew * (still ? 1.0 : 1.0 + h.z * 0.7) - (still ? 0.0 : h.z * 0.004)), float2(0.5))
              + (still ? 0.0 : 1.0) * h.xy * 5.0 * fx.unit();
          float4 s = fx.src(c); float v = luma(evened(plain(s), luma(plain(fx.pass(0, c))), 0.60, 0.75));
          v = mix(1.0, clamp((v - 0.5) * 1.25 + 0.52, 0.0, 1.0), s.a);
          float2 e = (0.5 - abs(c - 0.5)) * fx.size / fx.px; float d = min(e.x, e.y);
          if (d < 0.0) v = mix(0.18, 0.93, smoothstep(0.0, -26.0, d + 6.0 * vnoise(fx.pos / fx.px * 0.05)));
          return float4(v, s.a, 0.0, 1.0);
        }

        static float2 ring(FX fx, float2 c, float near, float far, float turn_) { // the mean of what lies around, close by and further off
          float2 m = 0.0;
          for (int i = 0; i < 8; i++) {
            float a = (float(i) + turn_) * PI / 4.0; float2 d = float2(cos(a), sin(a)) * fx.unit();
            m += float2(fx.prev(c + d * near).r, fx.prev(c + d * far).r);
          }
          return m / 8.0;
        }
        // One time through the machine: toner spreads, edges harden, gray crumbles into grain and the page moves a hair.
        float4 copy(FX fx, P p) {
          float n = float(fx.iter) + copyNumber(fx, p) * 13.0; float3 h = hash31(n * 1.7 + 11.0) - 0.5; float2 q = fx.pos / fx.px;
          float2 drift = fx.iter == 0 ? float2(0.0) : h.xy * 2.4 + (float2(vnoise(float2(q.y * 0.02, n)), vnoise(float2(q.x * 0.02, n + 9.0))) - 0.5)
                  * 2.0,
              c = fx.uv + drift * fx.unit();
          float v = fx.prev(c).r; float2 m = ring(fx, c, 1.2, 5.0, h.z * 8.0);
          v = mix(v, m.x, 0.55); v += (v - m.y) * 0.35;
          // In small pictures many grains share a pixel. There they come out as the gray they average to, which later copies hardly harden.
          float fine = saturate(fx.px * 1.7); float2 r = turn(q, 0.6 + h.z) * fine + h.xy * 400.0;
          float much = p.grain * (fx.iter == 0 ? 1.5 : 0.35), grain = (vnoise(r * 0.75) * 0.65 + vnoise(r * 1.7) * 0.35 - 0.5) * much * fine;
          float half_ = mix(0.46, 0.10, sqrt(p.contrast)), wide = length(float2(half_, 0.27 * much * sqrt(1.0 - fine * fine)));
          float hard = smoothstep(0.5 - wide, 0.5 + wide, v + grain);
          return float4(fx.iter == 0 ? hard : mix(v, hard, mix(0.45 / float(fx.iters), 1.0, smoothstep(0.3, 0.8, fx.px))), fx.prev(fx.uv).g, 0.0, 1.0);
        }

        float4 sheet(FX fx, P p) {
          float2 q = fx.pos / fx.px; float4 s = fx.pass(2, fx.uv); float n = copyNumber(fx, p), dark = 1.0 - s.r, around_ = 1.0 - fx.pass(3, fx.uv).r;
          // Too much black at once: away from the edges the toner lies thin and lets the paper through in specks and faint bands.
          float inner = p.hollow * smoothstep(0.66, 0.98, around_), band = vnoise(float2(q.x * 0.021 + n * 3.0, q.y * 0.0016)),
              thin = fbm(q * 0.03 + n * 5.0, 3) * 0.6 + band * 0.4;
          dark *= 1.0 - inner * (0.16 * thin + smoothstep(0.80 - 0.42 * thin * inner, 0.95, vnoise(q * 0.85 + n * 17.0) * 0.6
              + vnoise(q * 1.9 + n) * 0.4 + 0.12) * 0.85);
          // The drum: thin lines all the way down the page, light in black and gray on white.
          float line = 0.0, x = q.x;
          for (int i = 0; i < 2; i++) {
            float w = i == 0 ? 90.0 : 23.0, id = floor(x / w); float3 h = hash32(float2(id, float(i) * 31.0 + 5.0));
            float at = (id + 0.15 + 0.7 * h.x) * w + 1.5 * sin(q.y * 0.004 + h.y * 9.0);
            line += step(1.0 - p.dirt * (i == 0 ? 0.75 : 0.35), h.z) * smoothstep(0.6 + 1.8 * h.y, 0.2, abs(x - at))
                * smoothstep(0.25, 0.6, vnoise(float2(q.y * 0.006 + h.x * 90.0, n * 0.37 + id))) * (i == 0 ? 0.8 : 0.45);
          }
          dark = mix(dark, 0.42 - 0.30 * dark, clamp(line, 0.0, 1.0) * 0.75);
          // Specks of toner on white, pinholes in black.
          float2 g = q / 34.0, id = floor(g); float3 h = hash33(float3(id, n));
          float r = (0.6 + 4.0 * pow(h.z, 9.0)) * (1.0 + 0.5 * (vnoise(q * 0.8) - 0.5)), d = length((fract(g) - 0.1 - 0.8 * h.xy) * 34.0);
          float speck = smoothstep(r, r - 0.9, d) * step(1.0 - p.dirt * 0.8, hash13(float3(id.yx, n + 3.0))),
              fine = smoothstep(0.965 - 0.05 * p.dirt, 0.985, vnoise(q * 0.8 + n * 31.0));
          dark = mix(dark, 1.0 - dark, clamp(speck * 0.85 + fine * p.dirt * 0.6, 0.0, 1.0));
          float fog = 0.05 * p.dirt * smoothstep(0.35, 0.8, fbm(q * 0.012 + n, 3)) + 0.02 * p.dirt * vnoise(q * 1.1);
          float3 paper = p.paper.rgb * (1.0 + 0.06 * paperGrain(q)); float3 c = mix(paper, p.ink.rgb, clamp(dark * 0.97 + fog, 0.0, 1.0));
          return premul(c, s.g);
        }
        """)

    static let fax = EffectDef(
        "fax", "Fax", .print,
        about: "The picture after a trip through a phone line: coarse black dots on shiny thermal paper, torn and repeated lines, and the sender's line on top.",
        tags: ["office", "thermal", "document", "1-bit", "message", "transmission", "fax machine", "paper", "1980s", "scan", "phone line", "office machine"],
        params: [
            .percent("noise", "Line Trouble", 35, 0...100, "Rows that tear, smear, repeat or drop out"),
            .px("size", "Dot Size", 2.6, 1...20, "Rows are almost twice as high as the dots are wide", slider: 1...10),
            .percent("contrast", "Contrast", 45, 0...100, "Harder or softer before the dots are made"),
            .percent("fade", "Faded Paper", 30, 0...100, "Thermal print pales and the paper turns brown"),
            .percent("received", "Received", 100, 0...100, "How much of the page has arrived; keyframe it to print the picture line by line"),
            .number("rate", "New Pages", 8, 0...30, .fps, "How often a second another page comes out; 0 sends every frame of the video", slider: 0...15),
            .text("header", "Top Line", "FROM: 555 0134     TO: 555 0199     PAGE 01/01", "What the sending machine prints along the top; empty for none"),
            .seed(),
        ],
        presets: [
            EffectPreset("Office", ["noise": 15, "fade": 10]),
            EffectPreset("Bad Line", ["noise": 90, "contrast": 60]),
            EffectPreset("Found in a Drawer", ["fade": 90, "noise": 40]),
            EffectPreset("Coarse", ["size": 5, "noise": 30]),
        ],
        passes: [.blur(scale: 0.25) { _ in 110 }, .run("scan", scale: 0.5), .run("dots", scale: 0.5, times: { _ in 64 }), .run("page")],
        // The sender's line, and a black block in the corner that tells the shader there is one.
        assets: [.blueNoise, .lines { p, _ in p.text("header").isEmpty ? [] : [
            .init(p.text("header"), at: Vec2(50, 0.8), anchor: Vec2(0.5, 0), size: 26, font: "Menlo", weight: 700),
            .init("█", at: Vec2(0, 0), size: 40, color: .black, font: "Menlo")] }],
        memory: .held { $0["rate"] }, animated: true, still: { $0["rate"] == 0 },
        shader: PrintMetal.cells + PrintMetal.shapes + PrintMetal.diffusion + PrintMetal.paper + """

        static Cells faxGrid(FX fx, P p) { return cellGrid(fx, p.size * float2(1.0, 1.7), 2.0); }
        // Another one for every page.
        static float pageSeed(FX fx, P p) { return float(p.seed) + 3.7 * fmod(floor(fx.time * p.rate + 0.01), 997.0); }
        // Three random numbers for what goes wrong in a row, and which row of the page it is.
        static float4 trouble(FX fx, P p, Cells g, int2 t, float seed) {
          int2 rows = exactly(t.y + g.first.y, g.size.y, p.size * 1.7); float row = float(rows.x);
          return float4(rows.x > rows.y ? float3(1.0) : hash32(float2(row, pageSeed(fx, p) + seed)), row);
        }

        // One texel for each dot: how light the picture is there.
        float4 scan(FX fx, P p) {
          Cells g = faxGrid(fx, p); int2 t = texelOf(fx, 0.5); if (!isCell(g, t)) return 0.0;
          // Trouble comes in bursts: a row is pushed along, or the one above is printed again.
          float4 h = trouble(fx, p, g, t, 7.0); int2 from_ = t;
          float burst = smoothstep(0.62 - 0.35 * p.noise, 0.9 - 0.3 * p.noise, vnoise(float2(h.w * 0.045, pageSeed(fx, p) * 3.1)));
          if (h.x < p.noise * 0.55 * burst) from_.y -= int(1.0 + h.y * 5.0);
          if (h.z < p.noise * 0.35 * burst) from_.x += int((h.y - 0.5) * 90.0 * p.size / g.size.x);
          float2 uv = cellMiddle(fx, g, from_); float4 c = cellColor(fx, g, clamp(from_, 0, g.count - 1));
          float v = luma(evened(plain(c), luma(plain(fx.pass(0, uv))), 0.56, 0.6)); v = clamp((v - 0.5) * (1.0 + p.contrast * 1.6) + 0.52, 0.0, 1.0);
          return float4(v, c.a, burst, 1.0);
        }
        float4 dots(FX fx, P p) {
          Cells g = faxGrid(fx, p); int2 t = texelOf(fx, 0.5); if (!isCell(g, t)) return 0.0;
          bool mine = isTurn(fx, t); if (!mine && fx.iter > 0) return waiting(fx, t, 0.0);
          float v = cellRead(fx.passT[1], g, t).r, noise = fx.auxTile(0, (float2(t) + 0.5) / 128.0).r, start = likely(v, noise);
          if (!mine) return waiting(fx, t, start);
          float x = v + arriving(fx, t, start, true).x, i = step(0.5 + (noise - 0.5) * 0.15, x); return float4(float3(x - i), i);
        }
        float4 page(FX fx, P p) {
          Cells g = faxGrid(fx, p); int2 t = cellAt(fx, g); float2 q = fx.pos / fx.px; float4 s = cellRead(fx.passT[1], g, t);
          float dark = 1.0 - cellRead(fx.passT[2], g, t).a, burst = s.b;
          // The sender's line stands on white, in dots of half the size to stay readable.
          bool header = fx.aux(1, float2(10.0, 24.0) * fx.unit()).a > 0.5;
          if (header && cellMiddle(fx, g, t).y * fx.size.y < 46.0 * fx.px) {
            float2 fine = max(1.0, round(g.size.x * 0.5)); dark = step(0.45, fx.aux(1, (floor(fx.pos / fine) + 0.5) * fine / fx.size).r);
          }
          // Lost rows: some stay white, some smear to the right from where the line broke.
          float4 h = trouble(fx, p, g, t, 91.0); float x = cellMiddle(fx, g, t).x;
          if (h.x < p.noise * 0.30 * burst && x > h.y)
            dark = h.z < 0.5 ? 0.0 : step(0.45, hash12(float2(floor(x * fx.size.x / p.size / (3.0 + 40.0 * h.z)), h.w)));
          // The print head heats round dots that run into each other a little.
          float2 in = fract(fx.pos / g.size) - 0.5;
          dark *= 1.0 - 0.28 * mix(0.34, smoothstep(0.30, 0.62, length(in)), smoothstep(2.0, 4.0, g.size.x));
          float arrived = step(cellMiddle(fx, g, t).y, p.received * 1.0001); dark *= arrived;
          float cloud = fbm(q * 0.0042 + float(p.seed), 4), old = p.fade * (0.55 + 0.6 * smoothstep(0.35, 0.7, cloud));
          float3 paper = mix(float3(0.945, 0.94, 0.925), float3(0.87, 0.80, 0.66), old * 0.8) * (1.0 + 0.035 * paperGrain(q));
          // Curled from the roll: soft bands of light across the page.
          paper *= 1.0 + 0.030 * sin(fx.uv.y * 9.0 + 0.6 + 0.4 * sin(fx.uv.x * 3.0)) + 0.012 * sin(fx.uv.y * 23.0 + 2.0);
          float3 ink = mix(float3(0.13, 0.13, 0.17), float3(0.42, 0.33, 0.33), old * 0.75);
          return premul(clamp(mix(paper, ink, clamp(dark, 0.0, 1.0) * (0.95 - 0.30 * old)), 0.0, 1.0), fx.src().a);
        }
        """)

    static let receipt = EffectDef(
        "receipt", "Receipt Printer", .print,
        about: "Printed on a roll of thermal paper: blue-black dots, stripes where the print head is worn, and a band that fades out where the roll ran dry.",
        tags: ["thermal", "ticket", "label", "till", "dither", "1-bit", "shop", "receipts", "cash register", "shopping", "thermal printer", "printer", "bill"],
        params: [
            .percent("heat", "Darkness", 80, 0...100, "How hot the print head is"),
            .px("size", "Dot Size", 3.5, 1...30, "Large dots look like a cheap label printer", slider: 1...12),
            .percent("fade", "Faded Band", 45, 0...100, "A stretch where the print goes pale"),
            .percent("worn", "Worn Head", 40, 0...100, "White lines where dots are dead, and uneven rows"),
            .percent("creases", "Creases", 35, 0...100, "Pressed-in folds and scuffs from a pocket"),
            .number("rate", "New Prints", 8, 0...30, .fps, "How often a second the picture is printed anew; 0 prints every frame of the video", slider: 0...15),
            .color("ink", "Print Color", "#23233A"),
            .color("paper", "Paper", "#F6F5F0"),
            .seed(),
        ],
        presets: [
            EffectPreset("Fresh Roll", ["heat": 95, "fade": 10, "worn": 15, "creases": 5]),
            EffectPreset("Back Pocket", ["fade": 80, "worn": 50, "creases": 90]),
            EffectPreset("Pink Roll", ["paper": "#FFC4D6", "ink": "#3A1430"]),
            EffectPreset("Shipping Label", ["size": 6, "fade": 0, "worn": 70, "creases": 20, "ink": "#121214"]),
        ],
        passes: [.blur(scale: 0.25) { _ in 110 }, .run("shrink", scale: 0.5), .run("dots", scale: 0.5, times: { _ in 64 }), .run("roll")],
        assets: [.blueNoise], memory: .held { $0["rate"] }, animated: true, still: { $0["rate"] == 0 },
        shader: PrintMetal.cells + PrintMetal.shapes + PrintMetal.diffusion + PrintMetal.paper + """

        float4 shrink(FX fx, P p) {
          Cells g = cellGrid(fx, p.size, 2.0); int2 t = texelOf(fx, 0.5); if (!isCell(g, t)) return 0.0;
          float4 c = cellColor(fx, g, t); float v = luma(evened(plain(c), luma(plain(fx.pass(0, cellMiddle(fx, g, t)))), 0.55, 0.6));
          return float4(clamp((v - 0.5) * 1.5 + 0.52, 0.0, 1.0), c.a, 0.0, 1.0);
        }
        float4 dots(FX fx, P p) {
          Cells g = cellGrid(fx, p.size, 2.0); int2 t = texelOf(fx, 0.5); if (!isCell(g, t)) return 0.0;
          bool mine = isTurn(fx, t); if (!mine && fx.iter > 0) return waiting(fx, t, 0.0);
          float v = 0.0; for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) v += cellRead(fx.passT[1], g, t + int2(x, y)).r;
          float c = cellRead(fx.passT[1], g, t).r; v = clamp(c + (c - v / 9.0) * 0.9, 0.0, 1.0);
          float noise = fx.auxTile(0, (float2(t) + 0.5) / 128.0).r, start = likely(v, noise); if (!mine) return waiting(fx, t, start);
          float x = v + arriving(fx, t, start, true).x, i = step(0.5 + (noise - 0.5) * 0.12, x); return float4(float3(x - i), i);
        }
        float4 roll(FX fx, P p) {
          Cells g = cellGrid(fx, p.size, 2.0); int2 t = cellAt(fx, g); float2 q = fx.pos / fx.px; float seed = float(p.seed) * 7.3, print = fmod(floor(fx.time * p.rate + 0.01), 997.0);
          // Heat spreads: each dot is round and touches its neighbors.
          float dark = 0.0, spread = 0.0; float2 in = fx.pos / g.size - float2(t + g.first);
          for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
            float on = 1.0 - cellRead(fx.passT[2], g, t + int2(x, y)).a; if (abs(x) + abs(y) == 1) spread += 0.09 * on;
            dark = max(dark, on * smoothstep(0.80, 0.52, length(in - 0.5 - float2(x, y))));
          }
          if (g.size.x < 2.5) dark = max(1.0 - cellRead(fx.passT[2], g, t).a, spread); // too small to be round: only as dark as they would be
          int2 cols = exactly(t.x + g.first.x, g.size.x, p.size); float dead = 0.0, row = float(exactly(t.y + g.first.y, g.size.y, p.size).x);
          for (int i = cols.x; i <= cols.y; i++) dead = max(dead, step(1.0 - p.worn * 0.05, hash12(float2(float(i), seed))));
          float head = 1.0 - 0.9 * dead - 0.35 * p.worn * smoothstep(0.55, 0.9, vnoise(float2(float(cols.x) * 0.07, seed)));
          float feed = 1.0 - p.worn * 0.35 * smoothstep(0.5, 0.95, vnoise(float2(row * 0.33, seed + 4.0 + 5.3 * print)))
              - 0.7 * p.worn * step(0.985, hash12(float2(row, seed + 9.0 + print)));
          float across = fx.uv.y + 0.07 * (vnoise(float2(fx.uv.x * 4.0, seed)) - 0.5), place = 0.50 + 0.25 * sin(0.45 * print + TAU * hash11(seed + 2.0)),
              pale = p.fade * exp(-pow((across - place) / 0.17, 2.0));
          pale = max(pale, p.fade * 0.75 * smoothstep(0.62, 0.8, fbm(q * 0.006 + seed, 3)));
          // A slip that was folded into a pocket: long creases with light on one side and shade on the other,
          // crumbly and white where the coating cracked.
          float crease = 0.0, shade = 0.0, crumbs = vnoise(q * 0.42) + 0.5 * vnoise(q * 0.9 + 7.0) - 0.75;
          for (int i = 0; i < 4; i++) {
            float3 h = hash31(float(i) * 3.1 + seed + 20.0); float a = (h.x - 0.5) * 0.9 + (i % 2 == 0 ? 0.0 : 1.35);
            float2 dir = float2(-sin(a), cos(a));
            float d = dot(q - fx.size / fx.px * float2(h.y, h.z), dir) + (vnoise(q * 0.012 + float(i) * 9.0) - 0.5) * 26.0,
                k = step(float(i) * 0.22, p.creases) * smoothstep(0.18, 0.45, vnoise(dot(q, float2(dir.y, -dir.x)) * 0.006 + h.xy * 50.0));
            crease = max(crease, k * smoothstep(1.15, 0.45, abs(d) / ((1.2 + 3.0 * p.creases) * (0.5 + vnoise(q * 0.05 + float(i) * 5.0)))
                - 1.3 * crumbs));
            shade += k * (exp(-abs(d - 6.0) / 10.0) - exp(-abs(d + 6.0) / 10.0));
          }
          float ink = clamp(dark * head * feed * (1.0 - 0.93 * pale) * (0.35 + 0.65 * p.heat) * (0.93 + 0.14 * vnoise(q * 0.35)), 0.0, 1.0)
              * (1.0 - 0.92 * crease * smoothstep(0.0, 0.3, p.creases));
          float scuff = p.creases * 0.10 * smoothstep(0.55, 0.85, fbm(q * float2(0.05, 0.4) + seed, 3));
          float3 paper = p.paper.rgb * (1.0 + 0.030 * paperGrain(q) + 0.018 * sin(fx.uv.y * 11.0 + seed) - scuff * 0.5);
          return premul(clamp(mix(paper, p.ink.rgb, ink) * (1.0 + 0.16 * shade * p.creases), 0.0, 1.0), fx.src().a);
        }
        """)
}
