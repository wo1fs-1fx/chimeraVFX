import EditCore

extension Y2KEffects {
    static let stickerBooth = EffectDef(
        "stickerBooth", "Photo Booth Stickers", .y2k,
        about: "A sticker photo booth from the mall: bright, soft skin, a pastel frame full of hearts and stars, wiggling stickers, pen doodles and a handwritten line.",
        tags: ["purikura", "photo booth", "kawaii", "cute", "frame", "stickers", "beauty", "pastel", "friends", "y2k", "2000s", "photo", "booth", "hearts", "decorated", "cute frame", "best friends"],
        params: [
            .choice("style", "Frame", "hearts", [("hearts", "Hearts"), ("stars", "Starry"), ("clouds", "Clouds"), ("bubbles", "Bubbles"), ("checks", "Pink Checks")], "The paper around the picture").when("width", over: 0),
            .percent("soft", "Soft Skin", 60, 0...100, "Smooths skin but keeps eyes and hair sharp"),
            .percent("bright", "Brightness", 50, 0...100, "The booth's strong front light"),
            .px("width", "Frame Width", 74, 0...300, "How wide the paper border is", slider: 0...160),
            .percent("stickers", "Stickers", 75, 0...100, "How many stickers are stuck to the corners"),
            .percent("doodles", "Doodles", 70, 0...100, "Pen strokes and sparkles drawn on top"),
            .text("caption", "Caption", "best friends 4ever", "Written at the bottom; empty for none"),
            .number("speed", "Wiggle", 1, 0...5, .times, "How fast stickers wiggle; 0 holds them still"),
        ],
        presets: [
            EffectPreset("Starry Night Out", ["style": "stars", "caption": "Friday night!!"]),
            EffectPreset("Cloud Nine", ["style": "clouds", "caption": "so happy", "stickers": 50]),
            EffectPreset("Bubble Bath", ["style": "bubbles", "caption": "summer 2002"]),
            EffectPreset("Picnic", ["style": "checks", "caption": "", "stickers": 100]),
            EffectPreset("Only the Light", ["width": 0, "stickers": 0, "doodles": 0, "caption": "", "soft": 75, "bright": 65]),
        ],
        passes: [.blur(scale: 0.5) { _ in 6 }, .blur(scale: 0.25, input: -1) { _ in 30 }, .run("booth")],
        assets: [.lines { p, _ in [.init(p.text("caption"), at: Vec2(50, 84), anchor: Vec2(0.5, 0.5), size: 74, font: "Chalkboard SE", weight: 700)] }], animated: true,
        shader: charms + """
        // A sticker: white paper edge, bright fill with a light side and a shine, a soft shadow below.
        static float4 sticker(float4 under, float px, float2 q, int kind, float size, float angle, float3 a, float3 b) {
          float2 d = turn(q, angle) / size; float s = charm(kind, d) * size, k = charm(kind, turn(q - float2(3.0, 7.0), angle) / size) * size;
          under = over(float4(0.0, 0.0, 0.0, 0.26 * smoothstep(12.0, 0.0, k - 5.0)), under); under = over(float4(1.0) * edge((s - 6.5) * px), under);
          float3 c = mix(a, b, clamp(d.y + 0.5, 0.0, 1.0)); c = mix(c, c * 0.80, smoothstep(-0.10, 0.0, s / size)); c = mix(c, float3(1.0), 0.75 * smoothstep(0.055, 0.03, length((d - float2(-0.17, -0.17)) * float2(1.0, 1.5)) - 0.03));
          return over(premul(c, edge(s * px)), under);
        }
        static float3 paper(int style, float2 q, float2 full, float t) {
          float y = q.y / full.y + 0.5, x = q.x / full.x + 0.5;
          if (style == 0) {
            float2 g = q / 58.0; g.x += 0.5 * fmod(floor(g.y) + 100.0, 2.0); float2 f = fract(g) - 0.5; float h = hash12(floor(g)); float3 c = mix(float3(1.0, 0.74, 0.86), float3(1.0, 0.60, 0.79), y);
            return mix(c, h < 0.5 ? float3(1.0, 0.95, 0.98) : float3(1.0, 0.40, 0.66), smoothstep(0.03, -0.03, charm(1, f / 0.52)));
          }
          if (style == 1) {
            float3 c = mix(float3(0.62, 0.52, 0.98), float3(0.42, 0.74, 1.0), clamp(y * 0.7 + x * 0.3, 0.0, 1.0)); float2 g = q / 74.0, i = floor(g), f = fract(g) - 0.5; float2 h = hash22(i); f = turn(f - (h - 0.5) * 0.3, h.x * 2.0) / (0.36 + 0.42 * h.y);
            return mix(c, mix(float3(1.0, 0.97, 0.62), float3(1.0), step(0.5, h.x)), smoothstep(0.04, -0.04, charm(2, f)) * (0.72 + 0.28 * sin(t * 3.0 + h.y * TAU)));
          }
          if (style == 2) { float3 c = mix(mix(float3(1.0, 0.80, 0.90), float3(0.84, 0.80, 1.0), smoothstep(0.0, 0.5, y)), float3(0.72, 0.92, 1.0), smoothstep(0.5, 1.0, y)); float w = fbm(q / 90.0 + float2(t * 0.1, 0.0), 3); return mix(c, float3(1.0), smoothstep(0.52, 0.62, w) * 0.8); }
          if (style == 3) {
            float3 c = mix(float3(0.55, 0.90, 1.0), float3(0.20, 0.62, 0.95), y);
            for (int l = 0; l < 2; l++) {
              float s = l == 0 ? 96.0 : 54.0; float2 g = q / s + float2(float(l) * 3.3, t * (0.16 + 0.1 * float(l))), i = floor(g), h = hash22(i + float(l) * 9.0), f = (fract(g) - 0.5 - (h - 0.5) * 0.35) / (0.22 + 0.24 * h.y); float r = length(f);
              c = mix(c, float3(0.92, 1.0, 1.0), smoothstep(1.05, 0.95, r) * (0.16 + 0.75 * smoothstep(0.55, 1.0, r))); c = mix(c, float3(1.0), smoothstep(0.24, 0.16, length(f - float2(-0.38, -0.42))));
            }
            return c;
          }
          float2 g = fract(q / 60.0); float n = step(0.5, g.x) + step(0.5, g.y); return n > 1.5 ? float3(1.0, 0.45, 0.68) : (n > 0.5 ? float3(1.0, 0.74, 0.86) : float3(1.0, 0.97, 0.99));
        }
        // A pen line: white with a colored edge.
        static float4 pen(float4 under, float px, float d, float3 c) { return over(float4(1.0) * edge((d - 3.6) * px), over(premul(c, edge((d - 7.5) * px)), under)); }
        float4 booth(FX fx, P p) {
          float4 s = fx.src(); float3 c = plain(s), near_ = plain(fx.pass(0, fx.uv)), far = fx.pass(1, fx.uv).rgb;
          // Smooth where little changes, so skin loses its pores and eyelashes stay.
          float3 d = c - near_; c = mix(c, near_ + d * 0.12, p.soft * exp(-dot(d, d) * 55.0)); c = blendScreen(clamp(c, 0.0, 1.0), clamp(far * float3(1.0, 0.93, 0.97) * 0.38 * (0.5 * p.soft + p.bright), 0.0, 1.0));
          c = 1.0 - pow(1.0 - clamp(c, 0.0, 1.0), float3(1.0 + 0.85 * p.bright)); c = mix(c, c * float3(1.0, 0.965, 0.985) + float3(0.02, 0.0, 0.012), p.bright);
          float4 r = premul(c, s.a); float px = fx.px; float2 full = fx.size / px, q = (fx.uv - 0.5) * full, half_ = full * 0.5; float t = fx.time * p.speed, wiggle = floor(t * 2.5);
          if (p.width > 0.5) {
            // The window in the paper, with a scalloped lace edge on some frames.
            float w = p.width / px; float2 in_ = half_ - w; float e = sdBox(q, in_, 46.0); bool lace = p.style == 0 || p.style == 2 || p.style == 4;
            if (lace) {
              // Half circles along the edge, a whole number of them on each side.
              float2 n = max(floor((in_ * 2.0 - 60.0) / 46.0), 1.0), step_ = (in_ * 2.0 - 60.0) / n; float2 a = abs(q); bool side = a.x - in_.x > a.y - in_.y; float along = side ? q.y / step_.y : q.x / step_.x, m = (side ? n.y : n.x); along += fmod(m, 2.0) * 0.5;
              float i = floor(along + 0.5), u = (along - i) * (side ? step_.y : step_.x), v = side ? in_.x - a.x : in_.y - a.y; e = max(e, 25.0 - length(float2(u, v)));
            }
            float cover = edge(-e * px); r = over(float4(0.0, 0.0, 0.0, 0.20 * smoothstep(16.0, 0.0, -e) * (1.0 - cover)), r);
            r = over(premul(paper(p.style, q, full, t), cover), r); float line = abs(e - 9.0) - 2.6; r = over(float4(1.0) * edge(line * px) * cover, r);
          }
          // Doodles: rays, loops and crosses of light in opposite corners.
          float edge_ = max(p.width / px, 24.0); float2 tl = q + half_ - edge_, br = half_ - edge_ - q, tr = float2(br.x, tl.y);
          if (p.doodles > 0.0) {
            float2 j = (hash21(wiggle + 3.0) - 0.5) * 3.0; float3 pink = float3(1.0, 0.36, 0.68), blue = float3(0.36, 0.66, 1.0);
            for (int i = 0; i < 3; i++) { float a = 0.35 + 0.42 * float(i); float2 o = float2(cos(a), sin(a)); r = pen(r, px, sdSegment(tl - float2(118.0, 96.0) + j, o * 52.0, o * (100.0 + 16.0 * float(i % 2))), pink); }
            if (p.doodles > 0.4) { float2 g = br - float2(214.0, 108.0) - j; float x = clamp(g.x, -92.0, 92.0); r = pen(r, px, length(float2(g.x - x, (g.y - sin(x * 0.105) * 15.0) * 0.62)), blue); }
            if (p.doodles > 0.7) { float2 g = tr - float2(210.0, 150.0) + j; float a = atan2(g.y, g.x); r = pen(r, px, abs(length(g) - 26.0 - 4.0 * sin(a * 2.0 + wiggle)), pink); }
          }
          // Stickers sit a little inside the corners: which corner, how far in, what, how large, which way up.
          float count = p.stickers * 10.0; float2 w_ = (hash21(wiggle + 7.0) - 0.5) * 0.22, c_ = half_ - edge_;
          if (count > 0.5) r = sticker(r, px, q - float2(64.0 - c_.x, c_.y - 72.0), 1, 176.0, 0.24 + w_.x, float3(1.0, 0.52, 0.74), float3(0.98, 0.16, 0.48));
          if (count > 1.5) r = sticker(r, px, q - float2(c_.x - 66.0, 62.0 - c_.y), 2, 170.0, -0.22 + w_.y, float3(1.0, 0.93, 0.42), float3(1.0, 0.72, 0.14));
          if (count > 2.5) r = sticker(r, px, q - float2(180.0 - c_.x, c_.y - 32.0), 2, 92.0, -0.35 + w_.y, float3(0.72, 0.90, 1.0), float3(0.30, 0.62, 1.0));
          if (count > 3.5) r = sticker(r, px, q - float2(c_.x - 178.0, 30.0 - c_.y), 1, 88.0, 0.35 + w_.x, float3(1.0, 0.72, 0.90), float3(0.94, 0.36, 0.78));
          if (count > 4.5) r = sticker(r, px, q - float2(c_.x - 60.0, c_.y - 50.0), 3, 156.0, -0.25 + w_.y, float3(0.84, 0.70, 1.0), float3(0.52, 0.36, 0.96));
          if (count > 5.5) { float2 g = q - float2(46.0, 44.0) + c_; r = sticker(r, px, g, 4, 138.0, 0.2 + w_.x, float3(1.0), float3(1.0, 0.80, 0.90)); r = over(premul(float3(1.0, 0.80, 0.24), edge((length(g) - 17.0) * px)), r); }
          if (count > 6.5) r = sticker(r, px, q - float2(c_.x - 38.0, c_.y - 172.0), 1, 76.0, -0.3 + w_.x, float3(1.0, 0.62, 0.62), float3(1.0, 0.26, 0.36));
          if (count > 7.5) r = sticker(r, px, q - float2(38.0 - c_.x, 164.0 - c_.y), 2, 74.0, 0.5 + w_.y, float3(0.76, 1.0, 0.80), float3(0.30, 0.86, 0.60));
          if (count > 8.5) r = sticker(r, px, q - float2(30.0 - c_.x, c_.y - 194.0), 4, 80.0, 0.1 + w_.y, float3(0.88, 0.80, 1.0), float3(0.66, 0.52, 1.0));
          // Sparkles pop up and vanish.
          if (p.doodles > 0.0) for (int i = 0; i < 9; i++) {
            float k = float(i), v = fx.time * max(p.speed, 0.001) * (0.55 + 0.4 * hash11(k)) + hash11(k + 0.5) * 7.0, n = floor(v); float2 o = hash22(float2(k, n)) - 0.5; o = sign(o) * (0.24 + 0.52 * abs(o)) * (full - 2.0 * edge_);
            float2 g = abs(q - o) / (36.0 + 44.0 * hash11(k + n)); float l = pow(sqrt(g.x) + sqrt(g.y), 2.0); r = over(float4(1.0) * smoothstep(1.0, 0.8, l / max(sin(fract(v) * PI), 0.01)) * step(k, p.doodles * 9.0), r);
          }
          // The line written on top, white with a pink rim.
          // In square pictures the caption is as low as the corner stickers, so it gets smaller to fit between them.
          float2 w = mix(float2(0.5, 0.84), fx.uv, 1.0 + 0.22 * smoothstep(1300.0, 1080.0, full.x) * smoothstep(1500.0, 1250.0, full.y));
          float ink_ = fx.aux(0, w).a, rim = ink_; for (int i = 0; i < 16; i++) { float a = float(i) / 16.0 * TAU; float2 o = float2(cos(a), sin(a)) * fx.unit(); rim = max(rim, max(fx.aux(0, w + o * 9.0).a, fx.aux(0, w + o * 4.5).a)); }
          r = over(premul(float3(1.0, 0.30, 0.62), rim), r); return over(float4(1.0) * ink_, r) * (fx.margin ? fx.inside(fx.uv) : 1.0);
        }
        """)
}
