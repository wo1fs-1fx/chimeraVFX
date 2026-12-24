import EditCore

extension PrintEffects {
    static let scan = EffectDef(
        "scan", "Flatbed Scan", .print,
        about: "The picture moves on a flatbed scanner while the light passes under it: parts bend, slip and smear into streaks with rainbow edges, and every pass gives a new scan.",
        tags: ["scanner", "drag", "smear", "stretch", "scanography", "photocopier", "zine", "light bar", "scanned", "scanner art", "photo scan", "warped", "copier", "scan glitch", "distorted"],
        params: [
            .percent("drag", "Movement", 55, 0...100, "How far the page is pushed and turned while it is scanned"),
            .percent("smear", "Smears", 55, 0...100, "Parts that travel along with the light and stretch into streaks"),
            .percent("fringe", "Rainbow Edges", 55, 0...100, "Red, green and blue are read one after the other, so they come apart where the page moves"),
            .percent("lamp", "Light", 65, 0...100, "The bright bar that moves over the picture"),
            .number("speed", "Speed", 0.3, 0...4, .times, "Scans per second; 0 stops the light", slider: 0...1.5),
            .percent("dust", "Dust and Lines", 35, 0...100, "Hairs and specks on the glass, thin lines from dirt on the sensor"),
            .choice("lid", "Around the Page", "white", [("white", "White Lid"), ("dark", "Open Lid, Dark"), ("none", "Nothing, Fill the Frame")], "What shows where the page doesn't reach"),
            .choice("direction", "Direction", "down", [("down", "Downwards"), ("right", "To the Right")], "The way the light travels"),
            .seed(),
        ],
        presets: [
            EffectPreset("Slow Hand", ["drag": 90, "smear": 20, "speed": 0.15]),
            EffectPreset("Stuck Page", ["drag": 20, "smear": 100, "fringe": 80]),
            EffectPreset("Office Copy", ["drag": 8, "smear": 0, "fringe": 25, "lamp": 90, "dust": 70, "speed": 0.4]),
            EffectPreset("Open Lid", ["lid": "dark", "direction": "right", "fringe": 90, "drag": 70]),
        ],
        passes: [.run("hand"), .run("effect")], animated: true, still: { $0["speed"] == 0 }, margin: { $0["drag"] * 1.2 },
        shader: PrintMetal.paper + PrintMetal.decay + """

        // The smaller of the two, rounded where they meet: one of Inigo Quilez' smooth minimums (MIT license): see THIRD-PARTY.txt.
        static float softMin(float a, float b) { return 0.5 * (a + b - sqrt((a - b) * (a - b) + 0.004)); }
        // How the page has been moved when the light is at `s`: x along the scan, y sideways (both in reference pixels), z turned.
        // `run` is the number of the scan.
        static float3 moved(P p, float s, float size, float run) {
          float3 m = 0.0; float2 r = float2(run * 7.31 + float(p.seed) * 3.17, s / size);
          for (int i = 0; i < 4; i++) { // stuck: the page goes along with the light, so one row is read again and again. Then it catches up.
            float3 h = hash32(float2(r.x, float(i) * 5.3 + 1.0));
            float at = 0.05 + (float(i) + 0.1 + 0.6 * h.x) * 0.25,
                l = (0.03 + 0.19 * h.y * h.y) * step(h.z, 0.35 + 0.6 * p.smear) * min(p.smear * 1.9, 1.7);
            if (l < 0.002) continue;
            float t = (r.y - at) / l; m.x -= l * size * max(0.0, softMin(t, 1.0 - (t - 1.0) * 1.5) + 0.02 * step(0.0, t));
          }
          float busy = smoothstep(0.34, 0.62, vnoise(float2(r.y * 2.6 + 3.0, r.x))), push = vnoise(float2(r.y * 3.1, r.x + 20.0)) - 0.5,
              tremble = vnoise(float2(s / 34.0, r.x + 40.0)) - 0.5 + 0.25 * (vnoise(float2(s / 9.0, r.x + 50.0)) - 0.5);
          m.y = p.drag * busy * (push * 300.0 + tremble * 34.0); m.z = p.drag * busy * (vnoise(float2(r.y * 2.2, r.x + 30.0)) - 0.5) * 0.45;
          // Now and then a bump against the table.
          for (int i = 0; i < 2; i++) {
            float3 h = hash32(float2(r.x + 9.0, float(i) * 3.7)); float t = r.y - (float(i) + h.x) * 0.5;
            if (t > 0.0) m.y += p.drag * (h.y - 0.5) * 190.0 * exp(-t / (0.03 + 0.07 * h.z));
          }
          return m;
        }

        // Which scan this is (whole part) and how far it has come.
        static float turns(FX fx, P p) { return fx.time * p.speed + 0.28; }
        // The movement only depends on the row, so it is worked out once for each: in the first two columns for the scan that is running,
        // in the next two for the last one.
        float4 hand(FX fx, P p) {
          int column = int(floor(fx.pos.x)); if (column < 0 || column > 3) return 0.0;
          float size = (p.direction == 1 ? fx.size.x : fx.size.y) / fx.px;
          return float4(moved(p, fx.uv.y * size, size, floor(turns(fx, p)) - float(column / 2)), 1.0);
        }

        float4 effect(FX fx, P p) {
          bool side = p.direction == 1; float2 q = fx.pos / fx.px, full = fx.size / fx.px; if (side) { q = q.yx; full = full.yx; }
          float bar = (fract(turns(fx, p)) * 1.24 - 0.12) * full.y, last = step(bar, q.y); // before the light it is still the last scan
          float room = p.lid == 2 ? 0.0 : 15.0, apart = p.fringe * 11.0; float2 page = full - 2.0 * room, middle = full * 0.5; float4 c = 0.0;
          for (int i = 0; i < 3; i++) { // one color after the other, each a little later
            float late = float(i - 1) * apart; float2 sum = 0.0;
            for (int k = 0; k < 2; k++) {
              float s = q.y + late + (float(k) - 0.5) * 0.5 / fx.px; float3 m = fx.pass(0, float2((1.0 + 2.0 * last) / fx.size.x, s / full.y)).xyz;
              float2 at = turn(float2(q.x, s - late + m.x) - middle, m.z) + middle + float2(m.y, 0.0);
              float2 u = (at - room) / page, out = max(abs(u - 0.5) - 0.5, 0.0) * page; if (side) u = u.yx;
              float4 v = p.lid == 2 ? fx.src(u, 2) : fx.src(clamp(u, 0.001, 0.999));
              float off = max(out.x, out.y), on = p.lid == 2 ? 1.0 : smoothstep(0.7, -0.1, off);
              float lid = p.lid == 0 ? 0.90 - 0.42 * exp(-off / 7.0) : 0.035; sum += float2(mix(lid * v.a, v[i], on), v.a);
            }
            c[i] = sum.x * 0.5; c.a += sum.y / 6.0;
          }
          float3 color = plain(c);
          // The glass: hairs, specks, thin lines where dirt sits on the sensor, and rows that came out a little brighter or darker.
          float hair = fibers(q + 40.0 * float(p.seed), 210.0, 7.0), speck = specks(q, 60.0, 0.32, 9.0), row = hash11(floor(q.y)) - 0.5;
          float x = q.x / 17.0, line = 0.0; float3 h = hash32(float2(floor(x), 3.0 + float(p.seed)));
          if (h.x > 0.90)
            line = smoothstep(1.4, 0.4, abs((fract(x) - 0.5) * 17.0)) * (0.3 + 0.7 * h.z) * (0.55 + 0.45 * vnoise(float2(q.y * 0.01, x)));
          float3 tint = h.y < 0.4 ? float3(1.0, -0.3, -0.3) : (h.y < 0.7 ? float3(-0.3, 0.8, 0.2) : float3(0.9));
          color += p.dust * (0.16 * line * tint + 0.035 * row);
          color = mix(color, float3(0.93), p.dust * 0.50 * max(hair * step(0.6, hash12(floor(q / 210.0) + 2.0)), speck));
          color = (color - 0.5) * (1.0 + 0.10 * p.dust) + 0.5 + 0.015 * p.dust;
          // The light: a white bar with a soft glow, its edges in colors.
          float d = q.y - bar;
          float3 e = abs(d + float3(-3.0, 0.0, 3.0)), glow = smoothstep(9.0, 5.0, e) + 0.55 * exp(-abs(d) / 16.0) + 0.30 * exp(-abs(d) / 90.0);
          color = 1.0 - (1.0 - clamp(color, 0.0, 1.0)) * (1.0 - clamp(glow * p.lamp * float3(0.90, 0.98, 1.0), 0.0, 1.0));
          return premul(clamp(color, 0.0, 1.0), c.a);
        }
        """)
}
