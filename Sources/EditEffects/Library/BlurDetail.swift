import EditCore

/// Tools that work on detail: smoother skin, less noise, more or less sharpness and local contrast. They keep edges where they are.
enum BlurDetail {
    static let all: [EffectDef] = [smoothSkin, reduceNoise, sharpen, clarity]

    static let smoothSkin = EffectDef(
        "smoothSkin", "Smooth Skin", .blur,
        about: "Evens out skin on faces and in close-ups the way makeup does, and leaves eyes, hair, lips and everything else sharp.",
        tags: ["beauty", "retouch", "face", "blemish", "makeup", "portrait", "soften skin", "filter", "glow up", "wrinkles", "acne", "pimples", "beautify", "selfie", "soft"],
        params: [
            .percent("amount", "Amount", 50, 0...100, "How much spots and wrinkles are evened out"),
            .px("size", "Size", 16, 2...80, "The size of the spots that disappear; more for close-ups", slider: 4...50),
            .percent("texture", "Keep Texture", 55, 0...100, "Brings back fine pores, so skin doesn't look like plastic"),
            .percent("even", "Even Color", 30, 0...100, "Calms redness and blotches"),
            .color("tone", "Skin Tone", "#C98F70", "Pick it from the face when the wrong parts are treated"),
            .percent("range", "Range", 50, 0...100, "How different from the skin tone a color may be"),
            .toggle("show", "Show Treated Parts", false, "Shows in white what counts as skin"),
        ],
        presets: [
            EffectPreset("Light Touch", ["amount": 30, "texture": 75, "even": 15]),
            EffectPreset("Camera Ready", ["amount": 65, "texture": 35, "even": 40]),
            EffectPreset("Glamour", ["amount": 90, "size": 24, "texture": 15, "even": 65]),
        ],
        passes: [.blur(scale: 0.5) { $0["size"] }, .run("squares", scale: 0.5), .blur(scale: 0.5) { $0["size"] }, .run("fit", scale: 0.5), .blur(scale: 0.5) { $0["size"] },
                 .run("tones", scale: 0.25), .blur(scale: 0.25) { $0["size"] * 8 }, .run("effect")],
        stage: .face, showcase: ["amount": 100, "size": 24, "even": 85, "texture": 15, "range": 65],
        shader: """
        // How much a color looks like skin: close to the chosen tone in hue and color strength, and not much darker (hair often has the same hue).
        static float skin(P p, float3 v) {
          float3 a = rgb2oklab(v), b = rgb2oklab(p.tone.rgb);
          float turnBy = atan2(a.z * b.y - a.y * b.z, a.y * b.y + a.z * b.z), more = length(a.yz) - length(b.yz);
          float d = length(float2(turnBy / (0.35 + 0.7 * p.range), more / ((more > 0.0 ? 0.05 : 0.03) + 0.06 * p.range)));
          return smoothstep(1.25, 0.65, d) * smoothstep(0.52 - 0.3 * p.range, 0.68 - 0.3 * p.range, a.x / b.x);
        }
        // Every patch of the picture is described as "k times itself plus a flat color" (a guided filter): k is near 1 at edges and near 0 on smooth skin.
        float4 squares(FX fx, P p) { float4 c = fx.src(); float3 v = plain(c); return float4(v * v * c.a, c.a); }
        float4 fit(FX fx, P p) {
          float3 m = plain(fx.pass(0, fx.uv)), v = max(plain(fx.prev()) - m * m, 0.0);
          float spread = (v.r + v.g + v.b) / 3.0, limit = 0.015 + 0.15 * p.amount, k = smoothstep(0.0, 1.0, spread / (spread + limit * limit));
          return float4(m * (1.0 - k), k);
        }
        // The color of all the skin nearby, for evening out red cheeks and blotches.
        float4 tones(FX fx, P p) { float3 m = plain(fx.pass(0, fx.uv)); return float4(m, 1.0) * skin(p, m); }
        float4 effect(FX fx, P p) {
          float4 c = fx.src(), f = fx.pass(4, fx.uv), wide = fx.prev(); float3 v = plain(c), m = plain(fx.pass(0, fx.uv));
          float on = max(skin(p, m), 0.6 * skin(p, v)) * smoothstep(0.0, 0.3, skin(p, mix(v, m, 0.5))) * (1.0 - 0.8 * smoothstep(0.15, 0.4, luma(m) - luma(v)));
          if (p.show) return premul(float3(on), c.a);
          float3 s = rgb2oklab(v * f.a + f.rgb), w = rgb2oklab(plain(wide));
          // Large parts that are clearly redder than the skin around them are lips.
          float lips = smoothstep(0.02, 0.045, rgb2oklab(m).y - w.y); on *= 1.0 - 0.85 * lips;
          s = mix(s, float3(mix(s.x, w.x, 0.12), w.yz), 0.85 * p.even * (1.0 - lips) * smoothstep(0.01, 0.1, wide.a));
          s = oklab2rgb(s);
          // The finest detail: this pixel against its close neighbors.
          float3 near = 0.0; for (int i = 0; i < 8; i++) { float a = float(i) * TAU / 8.0; near += plain(fx.src(fx.uv + float2(cos(a), sin(a)) * 2.2 * fx.unit())); }
          s += (v - near / 8.0) * p.texture_ * (1.0 - f.a);
          return premul(mix(v, s, on), c.a);
        }
        """)

    static let reduceNoise = EffectDef(
        "reduceNoise", "Reduce Noise", .blur,
        about: "Cleans grain and colored specks out of dark or high-ISO footage while edges stay crisp.",
        tags: ["denoise", "grain", "clean", "iso", "low light", "speckles", "grainy", "noisy", "fix", "remove", "night", "static"],
        params: [
            .percent("amount", "Brightness Noise", 45, 0...100, "Smooths light and dark specks; too much looks like wax"),
            .percent("color", "Color Noise", 60, 0...100, "Smooths red, green and blue specks; can usually be high"),
            .px("size", "Grain Size", 2, 0.5...12, "The size of the specks", slider: 0.5...6),
            .percent("detail", "Keep Detail", 35, 0...100, "Leaves more of the fine texture in busy parts"),
        ],
        presets: [
            EffectPreset("Light", ["amount": 25, "color": 45]),
            EffectPreset("Night Shot", ["amount": 70, "color": 90, "size": 3, "detail": 20]),
            EffectPreset("Color Only", ["amount": 0, "color": 80]),
        ],
        passes: [.blur { $0["size"] * 1.5 }, .run("tint", scale: 0.5), .run("effect")],
        stage: .noisy, showcase: ["amount": 75, "color": 90, "size": 3],
        shader: """
        // Neighbors are averaged when they look alike in a slightly blurred copy, where the noise can't fool the comparison.
        static float3 ycc(float3 c) { return float3(dot(c, float3(0.25, 0.5, 0.25)), c.r - c.b, c.g - 0.5 * (c.r + c.b)); }
        static float3 rgb(float3 y) { float a = y.x - 0.5 * y.z; return float3(a + 0.5 * y.y, y.x + 0.5 * y.z, a - 0.5 * y.y); }
        static float2 spiral(int i, int n) { float a = float(i) * 2.39996; return float2(cos(a), sin(a)) * sqrt((float(i) + 0.5) / float(n)); }
        // Color specks are wide and eyes are bad at sharp color, so color is averaged far and at half size.
        float4 tint(FX fx, P p) {
          float3 g = ycc(plain(fx.pass(0, fx.uv))); float2 sum = 0.0; float n = 0.0, s = 0.03 + 0.17 * p.color;
          for (int i = 0; i < 40; i++) {
            float2 o = spiral(i, 40) * p.size * (3.0 + 7.0 * p.color) / fx.size;
            float4 q = fx.pass(0, fx.uv + o); float3 h = ycc(plain(q)), d = (h - g) * float3(1.0, 0.7, 0.7);
            float w = exp(-dot(d, d) / (s * s)) * q.a; sum += h.yz * w; n += w;
          }
          return float4(n > 0.0 ? sum / n : g.yz, 0.0, 1.0);
        }
        float4 effect(FX fx, P p) {
          float4 c = fx.src(); if (c.a <= 0.0) return c;
          float3 v = ycc(plain(c)), g = ycc(plain(fx.pass(0, fx.uv))); float sum = v.x, n = 1.0, s = 0.008 + 0.10 * p.amount;
          for (int i = 1; i < 44; i++) {
            float2 o = spiral(i, 44) * p.size * 2.6 / fx.size; float4 q = fx.src(fx.uv + o); float3 d = (ycc(plain(fx.pass(0, fx.uv + o))) - g) * float3(1.0, 0.5, 0.5);
            float w = exp(-dot(d, d) / (s * s)) * q.a; sum += ycc(plain(q)).x * w; n += w;
          }
          float y = mix(v.x, sum / n, smoothstep(0.0, 0.15, p.amount));
          float busy = smoothstep(0.3 * s, 1.5 * s, abs(v.x - y)); y = mix(y, v.x, p.detail * busy);
          float2 k = mix(v.yz, fx.pass(1, fx.uv).xy, smoothstep(0.0, 0.15, p.color));
          return premul(rgb(float3(y, k)), c.a);
        }
        """)

    static let sharpen = EffectDef(
        "sharpen", "Sharpen", .blur,
        about: "Makes edges and fine detail in soft or enlarged footage crisper, without bright outlines and without sharpening noise.",
        tags: ["crisp", "detail", "unsharp mask", "focus", "clear", "blurry", "fix", "unblur", "deblur", "hd", "soft footage", "quality"],
        params: [
            .percent("amount", "Amount", 100, 0...400, "How much crisper"),
            .px("radius", "Radius", 2.4, 0.5...20, "The width of the edges it works on; more for soft footage", slider: 0.5...8),
            .percent("threshold", "Threshold", 6, 0...100, "Leaves differences smaller than this alone, so noise stays calm"),
            .percent("halo", "Allow Outlines", 0, 0...100, "Lets edges overshoot into bright and dark outlines, for a hard video look"),
        ],
        presets: [
            EffectPreset("Soft Footage", ["amount": 160, "radius": 5]),
            EffectPreset("Fine Detail", ["amount": 130, "radius": 1.2, "threshold": 3]),
            EffectPreset("Cheap Camcorder", ["amount": 260, "radius": 3.5, "halo": 100]),
        ],
        passes: [.blur { $0["radius"] }, .run("effect")],
        stage: .close, showcase: ["amount": 260, "radius": 3.5],
        shader: """
        float4 effect(FX fx, P p) {
          float4 c = fx.src(); float3 v = plain(c); float y = luma(v), d = y - luma(plain(fx.prev()));
          d *= smoothstep(0.0, 1.0, abs(d) / (p.threshold * 0.12 + 1e-4) - 0.3);
          // The darkest and brightest neighbors: an edge may get steeper between them, but hardly go beyond.
          float lo = y, hi = y; float2 r = max(p.radius * 0.6, 1.0) / fx.size;
          for (int i = 0; i < 8; i++) {
            float a = float(i) * TAU / 8.0; float4 q = fx.src(fx.uv + float2(cos(a), sin(a)) * r); if (q.a <= 0.5) continue;
            float k = luma(plain(q)); lo = min(lo, k); hi = max(hi, k);
          }
          float room = min((hi - lo) * 0.35, 0.045) + p.halo * p.halo;
          return premul(max(v + clamp(y + d * p.amount * 1.6, lo - room, hi + room) - y, 0.0), c.a);
        }
        """)

    static let clarity = EffectDef(
        "clarity", "Clarity", .blur,
        about: "More punch and depth in textures, skies and faces without changing the overall brightness; below zero it gives a soft, creamy look.",
        tags: ["local contrast", "structure", "punch", "texture", "definition", "dehaze", "hdr", "pop", "crisp", "gritty"],
        params: [
            .percent("amount", "Clarity", 60, -100...100, "Contrast in the shapes of the picture; below 0 softens them"),
            .percent("texture", "Texture", 15, -100...100, "The same for fine detail like fabric, leaves and skin"),
            .px("radius", "Size", 70, 10...300, "How large the shapes are that get more contrast", slider: 20...160),
            .percent("protect", "Protect Extremes", 60, 0...100, "Works mostly on middle tones, so highlights and shadows keep their detail"),
            .percent("color", "Color", 20, -100...100, "More or less color along with it"),
        ],
        presets: [
            EffectPreset("Gritty", ["amount": 100, "texture": 80, "protect": 30, "color": -45]),
            EffectPreset("Creamy", ["amount": -70, "texture": -45, "color": 5]),
            EffectPreset("Landscape", ["amount": 75, "texture": 35, "color": 40]),
        ],
        passes: [.run("stats", scale: 0.5), .blur(scale: 0.25) { $0["radius"] }, .run("fit", scale: 0.25),
                 .blur(scale: 0.25) { $0["radius"] * 0.6 }, .blur(scale: 0.5, input: 0) { _ in 7 }, .run("effect")],
        showcase: ["amount": 100, "texture": 60, "color": 40],
        shader: """
        // The large shapes of the picture with their edges intact (a guided filter): what differs from them is the local contrast.
        float4 stats(FX fx, P p) { float4 c = fx.src(); float y = luma(plain(c)); return float4(y, y * y, 1.0, 1.0) * c.a; }
        float4 fit(FX fx, P p) {
          float4 m = fx.prev(); m /= max(m.a, 1e-4); float v = max(m.y - m.x * m.x, 0.0), k = v / (v + 0.022);
          return float4(m.x * (1.0 - k), k, 0.0, 1.0);
        }
        float4 effect(FX fx, P p) {
          float4 c = fx.src(), f = fx.pass(3, fx.uv), t = fx.pass(4, fx.uv); float3 v = plain(c); float y = luma(v);
          float shape = y * f.y + f.x, fine = y - t.x / max(t.a, 1e-4);
          float mid = mix(1.0, 4.0 * y * (1.0 - y), p.protect);
          fine = fine / (1.0 + abs(fine) * 6.0);
          float z = y + ((y - shape) * p.amount * (p.amount > 0.0 ? 1.5 : 0.85) + fine * p.texture_ * (p.texture_ > 0.0 ? 1.4 : 0.9)) * mid;
          z = clamp(z, 0.0, max(y, 1.0));
          // Half as a factor and half as a shift, so colors neither burn nor fade.
          v = mix(v + z - y, v * (z + 0.02) / (y + 0.02), 0.5);
          return premul(clamp(saturateColor(v, 1.0 + 0.8 * p.color * abs(p.amount)), 0.0, 1.0), c.a);
        }
        """)
}
