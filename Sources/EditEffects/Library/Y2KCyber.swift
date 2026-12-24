import EditCore

extension Y2KEffects {
    static let cyberHud = EffectDef(
        "cyberHud", "Cyber Interface", .y2k,
        about: "Thin technical graphics float over the picture: a turning target with rings and ticks, brackets, rulers, bar codes and running numbers, as in cyber-styled titles and club flyers around 2000.",
        tags: ["hud", "interface", "futuristic", "target", "technical", "numbers", "grid", "sci-fi", "techno", "overlay", "y2k", "2000s", "heads-up display", "display", "club flyer", "flyer", "rave flyer", "robot vision", "cybercore", "targeting", "crosshair", "cyber", "cyberpunk"],
        params: [
            .percent("amount", "Strength", 90, 0...100, "How clearly the lines show"),
            .color("color", "Color", "#C9F6FF", "Color of the lines and numbers"),
            .color("accent", "Second Color", "#FF4FB0", "Color of the parts that move or blink"),
            .spot("target", "Target", 50, 47, "Where the rings are; put them on a face or key frame them to follow something").when("ring", over: 0),
            .px("ring", "Ring Size", 215, 0...900, "Radius of the main ring; 0 for none", slider: 0...500),
            .percent("detail", "Detail", 80, 0...100, "How much there is around the target: first the grid, then more and more small parts"),
            .percent("dim", "Darken Picture", 35, 0...100, "Darkens and tints the picture so that lines stand out"),
            .text("label", "Label", "SYSTEM ONLINE", "Up to 20 letters, written at the top"),
            .number("speed", "Speed", 1, 0...6, .times, "How fast it all moves; 0 stands still", slider: 0...3),
        ],
        presets: [
            EffectPreset("White Blueprint", ["color": "#FFFFFF", "accent": "#FFFFFF", "detail": 55, "dim": 15, "label": "PROJECT 2000"]),
            EffectPreset("Acid Club", ["color": "#C8FF3D", "accent": "#FF7A1F", "label": "ALL NIGHT LONG", "speed": 1.6]),
            EffectPreset("Alarm", ["color": "#FF6A4D", "accent": "#FFE14A", "dim": 60, "label": "WARNING !", "speed": 1.8]),
            EffectPreset("Dream Machine", ["color": "#FFC4F0", "accent": "#8DF7FF", "dim": 25, "label": "I ♥ CYBERSPACE"]),
            EffectPreset("Only the Target", ["detail": 0, "dim": 15]),
        ],
        passes: [.run("lines"), .blur(scale: 0.5) { _ in 7 }, .run("over_")],
        assets: [.glyphs { _ in pixelText("0123456789ABCDEF.%") }, .glyphs { p in pixelText(p.text("label")) }, .glyphs { _ in pixelText("Lock") }], animated: true, margin: { max($0["ring"] * 1.25 + 140, $0["ring"] * 0.92 + 500) },
        shader: ink + """
        // Everything is measured in reference pixels; each part returns how much of a pixel it covers.
        static float seg(float2 q, float2 a, float2 b, float w, float px) { return edge((sdSegment(q, a, b) - w * 0.5) * px); }
        static float block(float2 q, float2 c, float2 h, float px) { return edge(sdBox(q - c, h, 0.0) * px); }
        static float hollow(float2 q, float2 c, float2 h, float r, float w, float px) { return edge((abs(sdBox(q - c, h, r)) - w * 0.5) * px); }
        static float around(float2 q, float a) { float t = (atan2(q.y, q.x) - a) / TAU; return t - floor(t); }
        // A part of a ring that starts at angle a and is `span` of the full turn long.
        static float arc(float2 q, float r, float w, float a, float span, float px) { float l = length(q), t = around(q, a); return edge((abs(l - r) - w * 0.5) * px) * clamp(min(t, span - t) * TAU * l * px + 0.5, 0.0, 1.0); }
        // n short lines around a ring, from radius a to b.
        static float ticks(float2 q, float2 ab, float n, float w, float turned, float px) { float l = length(q), t = around(q, turned) * n; return edge((abs(fract(t + 0.5) - 0.5) / n * TAU * l - w * 0.5) * px) * clamp((l - ab.x) * px + 0.5, 0.0, 1.0) * clamp((ab.y - l) * px + 0.5, 0.0, 1.0); }
        static float arrowhead(float2 q, float s) { return max(-q.x - 0.5 * s, 0.86 * abs(q.y) + 0.5 * q.x - 0.5 * s); }
        // Letters stay readable when their pixels are smaller than those of the picture.
        static float smooth_(FX fx, int i, float2 f, float size) { float w = 1.0 / (size * fx.px); if (w < 0.7) return ink(fx, i, f); float s = 0.0; for (int k = 0; k < 9; k++) s += ink(fx, i, f + (float2(k % 3, k / 3) - 1.0) * w * 0.33); return s / 9.0; }
        // The text of asset i, `size` pixels for each pixel of the font; and one digit.
        static float words(FX fx, float2 q, float size, int i) { float2 f = q / size; return any(f < 0.0) || f.y >= 7.0 ? 0.0 : smooth_(fx, i, f, size); }
        static float digit(FX fx, float2 f, float size, int n) { return smooth_(fx, 0, f + float2(n * 6, 0.0), size); }
        static float percent(FX fx, float2 f) { return any(f < 0.0) || f.x >= 5.0 || f.y >= 7.0 ? 0.0 : digit(fx, f, 3.0, 17); }
        // A number with leading zeros: so many digits before and after the point.
        static float number(FX fx, float2 q, float size, float value, int before, int after) {
          float2 f = q / size; int n = before + (after > 0 ? after + 1 : 0), i = int(floor(f.x / 6.0)); if (f.x < 0.0 || f.y < 0.0 || f.y >= 7.0 || i >= n) return 0.0; f.x -= float(i) * 6.0;
          if (after > 0 && i == before) return digit(fx, f, size, 16); int place = i < before ? before - 1 - i : before - i; return digit(fx, f, size, int(fmod(floor(abs(value) * pow(10.0, -float(place)) + 1e-3), 10.0)));
        }
        // Rows of four letters each that keep changing.
        static float chatter(FX fx, float2 q, float size, int columns, int rows, float t) {
          float2 f = q / size; int2 c = int2(floor(f / float2(6.0, 10.0))); if (any(q < 0.0) || c.x >= columns || c.y >= rows || c.x % 5 == 4) return 0.0; f -= float2(c) * float2(6.0, 10.0); if (f.y >= 7.0) return 0.0;
          float h = hash12(float2(c)); return digit(fx, f, size, int(hash13(float3(float2(c), floor(t * (1.0 + 7.0 * h * h) + h * 9.0))) * 15.99));
        }
        float4 lines(FX fx, P p) {
          float px = fx.px, t = fx.time * p.speed; float2 full = fx.size / px, q = (fx.uv - 0.5) * full; float a = 0.0, b = 0.0, faint = 0.0;
          // Around a title or cutout there is room outside for the frame, which leaves space for the rings.
          float R = p.ring / px; float2 half_ = full * 0.5; if (fx.margin) half_ = mix(max(half_ + 150.0, float2(R * 0.92 + 530.0, R * 1.25 + 130.0)), half_, smoothstep(900.0, 1040.0, min(full.x, full.y))); full = half_ * 2.0;
          // Crosses, with long lines through every third.
          if (p.detail > 0.0 && all(abs(q) < half_)) {
            float2 c = abs(fract(q / 135.0 + 0.5) - 0.5) * 135.0, d = abs(fract(q / 405.0 + 0.5) - 0.5) * 405.0; float k = 0.6 * smoothstep(0.0, 0.25, p.detail);
            faint = max(edge((max(c.x - 8.0, c.y - 0.8)) * px), edge((max(c.y - 8.0, c.x - 0.8)) * px)) * k; faint = max(faint, edge((min(d.x, d.y) - 0.6) * px) * k * 0.34);
            // A line of light wanders down.
            float y = fract(t * 0.11 + 0.32) * (full.y + 260.0) - half_.y; faint = max(faint, k * (0.9 * edge((abs(q.y - y) - 1.0) * px) + 0.20 * smoothstep(-210.0, 0.0, q.y - y) * step(q.y, y)));
          }
          // The target.
          float2 c = (fx.uv - p.target) * fx.size / px; float l = length(c);
          if (R > 4.0 && l < R + 420.0) {
            float s = min(R / 215.0, 1.4), fine = max(s, 0.6);
            a = max(a, edge((abs(l - R) - 1.2) * px)); a = max(a, ticks(c, float2(R + 9.0 * s, R + 18.0 * s), 72.0, 1.8 * fine, t * 0.12, px)); a = max(a, ticks(c, float2(R + 9.0 * s, R + 27.0 * s), 8.0, 2.6 * fine, t * 0.12, px));
            for (int i = 0; i < 3; i++) b = max(b, arc(c, R + 42.0 * s, 9.0 * s, -t * 0.55 + float(i) * TAU / 3.0, 0.13, px));
            a = max(a, arc(c, R + 57.0 * s, 1.8, t * 0.35, 0.56, px)); a = max(a, arc(c, R * 0.70, 2.2, -t * 0.8, 0.34, px)); a = max(a, arc(c, R * 0.70, 2.2, -t * 0.8 + PI, 0.34, px)); faint = max(faint, 0.8 * ticks(c, float2(R * 0.70 - 1.0, R * 0.70 + 6.0 * s), 48.0, 1.6, -t * 0.8, px));
            // Cross hairs, a lock that breathes, and four arrows that point in.
            float2 h = abs(c); float gap = R * 0.10; a = max(a, max(seg(h, float2(gap, 0.0), float2(R * 0.40, 0.0), 2.0, px), seg(h, float2(0.0, gap), float2(0.0, R * 0.40), 2.0, px))); b = max(b, edge((l - 4.5 * fine) * px));
            float lock = R * (0.27 + 0.025 * sin(t * 3.0)); a = max(a, max(seg(h, float2(lock), float2(lock * 0.62, lock), 3.0, px), seg(h, float2(lock), float2(lock, lock * 0.62), 3.0, px)));
            float2 w = turn(c, -t * 0.25 - PI * 0.25); w = abs(w.x) > abs(w.y) ? float2(abs(w.x), w.y) : float2(abs(w.y), w.x); b = max(b, edge(arrowhead(float2(R * 0.86 - w.x, w.y), 15.0 * s) * px));
            // A beam sweeps around like on a radar.
            faint = max(faint, 0.34 * pow(around(c, t * 1.1), 5.0) * step(l, R));
            // A line leads to a note beside the ring, on the side with more room.
            float side = p.target.x < 0.58 ? 1.0 : -1.0; float2 n = float2(c.x * side, c.y), e = float2(0.72, -0.69) * (R + 57.0 * s), k = e + float2(46.0, -46.0); a = max(a, max(seg(n, e, k, 2.0, px), seg(n, k, k + float2(176.0, 0.0), 2.0, px))); b = max(b, edge((length(n - e) - 5.0) * px));
            float2 at = float2(side > 0.0 ? k.x + 6.0 : -k.x - 176.0, k.y); a = max(a, words(fx, c - at - float2(0.0, -32.0), 3.0, 2)); b = max(b, number(fx, c - at - float2(82.0, -32.0), 3.0, floor(37.0 + 60.0 * vnoise(float2(t * 0.7, 3.0))), 2, 0) + percent(fx, (c - at - float2(118.0, -32.0)) / 3.0)); a = max(a, 0.75 * chatter(fx, c - at - float2(0.0, 10.0), 2.0, 14, 2, t));
          }
          // What stands around the edges appears bit by bit with more detail.
          float m = min(54.0, full.x * 0.06); float2 r = half_ - abs(q) - m, tl = q + half_ - m, br = half_ - m - q, tr = float2(br.x, tl.y), bl = float2(tl.x, br.y);
          if (p.detail > 0.02) a = max(a, max(max(seg(r, float2(0.0), float2(62.0, 0.0), 3.0, px), seg(r, float2(0.0), float2(0.0, 62.0), 3.0, px)), max(seg(r, float2(78.0, 0.0), float2(92.0, 0.0), 3.0, px), seg(r, float2(0.0, 78.0), float2(0.0, 92.0), 3.0, px))));
          if (p.detail > 0.15) {
            b = max(b, block(tl, float2(33.0, 35.0), float2(9.0), px) * step(fract(t * 0.8), 0.6)); a = max(a, hollow(tl, float2(33.0, 35.0), float2(13.0), 0.0, 1.6, px)); a = max(a, words(fx, tl - float2(60.0, 24.0), 3.0, 1)); a = max(a, max(block(tl, float2(50.0, 62.0), float2(30.0, 3.0), px), seg(tl, float2(20.0, 65.0), float2(400.0, 65.0), 1.6, px)));
            // Seconds run on the right.
            float2 n = tr - float2(24.0, 24.0); n.x = 7.0 * 30.0 - n.x; a = max(a, number(fx, n, 5.0, t + 0.004, 4, 2));
          }
          if (p.detail > 0.35) {
            // Chevrons march to the right, beside a bar of warning stripes.
            float2 n = tr - float2(24.0, 80.0); float i = floor(n.x / 17.0), x = (fract(n.x / 17.0) - 0.5) * 17.0; if (n.x > 0.0 && i < 6.0) b = max(b, edge((max(abs(x - abs(n.y) * 0.7 + 4.0) - 2.4, abs(n.y) - 9.0)) * px) * (0.25 + 0.75 * pow(fract(-t * 1.4 - i / 6.0 + 1.0), 2.0)));
            a = max(a, block(n, float2(158.0, 0.0), float2(50.0, 8.0), px) * edge((abs(fract((n.x + n.y + t * 12.0) / 16.0) - 0.5) * 16.0 - 4.0) * 0.7 * px)); a = max(a, chatter(fx, tl - float2(20.0, 82.0), 2.0, 19, 3, t) * 0.75);
          }
          if (p.detail > 0.5) {
            // A bar code, and a field of lamps that shows a level.
            float bar = floor(bl.x / 4.0), on = step(0.46, hash11(bar * 0.731 + 4.0)); if (bl.x > 24.0 && bl.x < 232.0) a = max(a, on * clamp((bl.y - 46.0) * px + 0.5, 0.0, 1.0) * clamp((92.0 - bl.y) * px + 0.5, 0.0, 1.0)); a = max(a, chatter(fx, float2(bl.x - 24.0, 38.0 - bl.y), 2.0, 17, 1, 0.3 * t));
            float2 g = float2(br.x - 24.0, br.y - 26.0) / 13.0; float2 i = floor(g); if (all(i >= 0.0) && i.x < 14.0 && i.y < 7.0) { float level = 7.5 * pow(vnoise(float2(i.x * 0.45 + 3.0, t * 1.9)), 1.4) + 0.6, d = length(fract(g) - 0.5) * 13.0; bool lit = i.y < level; float k = edge((d - (lit ? 4.2 : 1.5)) * px); if (lit && i.y > 4.0) b = max(b, k); else a = max(a, k * (lit ? 1.0 : 0.7)); }
          }
          if (p.detail > 0.65) {
            // Rulers run along the left side; an arrow marks the reading.
            float2 n = float2(q.x + half_.x - m, q.y); if (abs(n.y) < 190.0 && full.y > 900.0) {
              float y = n.y + t * 14.0, i = floor(y / 11.0 + 0.5); float long_ = fmod(abs(i), 5.0) < 0.5 ? 22.0 : 11.0, fade = smoothstep(190.0, 120.0, abs(n.y)); a = max(a, seg(float2(n.x, y - i * 11.0), float2(0.0), float2(long_, 0.0), 1.8, px) * fade);
              float j = floor(y / 110.0 + 0.5); a = max(a, number(fx, float2(n.x - 32.0, y - j * 110.0 + 7.0), 2.0, j + 500.0, 3, 0) * fade); b = max(b, edge(arrowhead(float2(n.x + 14.0, n.y), 14.0) * px));
            }
            // Six boxes on the right take turns.
            float2 u = float2(half_.x - m - q.x - 9.0, q.y + 75.0) / 30.0; float i = floor(u.y); if (i >= 0.0 && i < 6.0) { float2 d = float2(u.x * 30.0, (fract(u.y) - 0.5) * 30.0); if (i == fmod(floor(t * 1.3), 6.0)) b = max(b, block(d, float2(0.0), float2(8.0), px)); else a = max(a, hollow(d, float2(0.0), float2(8.0), 0.0, 1.8, px)); }
          }
          if (p.detail > 0.75) {
            // How far the clip is.
            float2 n = float2(q.x, half_.y - m - q.y); float w = min(230.0, half_.x - m - 260.0); if (w > 60.0) { a = max(a, seg(n, float2(-w, 0.0), float2(w, 0.0), 1.8, px)); float i = clamp(floor(n.x / (w * 0.1) + 0.5), -10.0, 10.0); a = max(a, seg(float2(n.x - i * w * 0.1, n.y), float2(0.0), float2(0.0, fmod(abs(i), 5.0) < 0.5 ? 15.0 : 8.0), 1.8, px)); float x = w * (2.0 * clamp(fx.progress, 0.0, 1.0) - 1.0); b = max(b, max(seg(n, float2(-w, 0.0), float2(x, 0.0), 5.0, px), edge(arrowhead(float2(n.y - 21.0, n.x - x) * float2(-1.0, 1.0), 15.0) * px))); }
          }
          float on = max(max(a, b), min(faint, 1.0)); float3 k = mix(p.color.rgb, p.accent.rgb, b / max(max(a, b), 1e-3) * step(1e-3, b)); return premul(k, on) * p.amount;
        }
        float4 over_(FX fx, P p) {
          float4 s = fx.src(), l = fx.pass(0, fx.uv), g = fx.pass(1, fx.uv); float3 c = plain(s), dark = c * 0.38 + p.color.rgb * luma(c) * 0.22; c = mix(c, dark, p.dim); s = premul(c, s.a);
          s.rgb += g.rgb * 0.75 * (1.0 - s.rgb * 0.6); s.a = max(s.a, clamp(luma(g.rgb), 0.0, 1.0)); return over(l, clamp(s, 0.0, 1.0));
        }
        """)
}
