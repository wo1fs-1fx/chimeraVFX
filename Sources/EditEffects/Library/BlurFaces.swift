import EditCore

extension BlurEffects {
    /// Its asset lists the faces: in the upper row the middle and half of the size of each, below how far it is tilted.
    static let hideFaces = EffectDef(
        "hideFaces", "Hide Faces", .blur,
        about: "Finds every face by itself and covers it with a blur, blocks, a bar or a smiley that stays on it while people move. It can miss a face that is very small, turned away or mostly hidden: watch the clip once before it goes out, and cover the rest with Censor.",
        tags: ["blur face", "blur faces", "face", "anonymous", "privacy", "pixelate face", "censor", "hide", "protect", "kids", "children", "people", "crowd", "witness", "interview", "mosaic", "emoji", "smiley", "automatic", "tracking", "unknown"],
        params: [
            .choice("look", "Look", "blur", [("blur", "Blur"), ("blocks", "Blocks"), ("bar", "Bar Over the Eyes"), ("oval", "Plain Oval"), ("smiley", "Smiley")], "What covers them"),
            .choice("who", "Whose Face", "all", [("all", "Everybody's"), ("main", "Only the Largest"), ("others", "All but the Largest")], "Passers-by go and the one who talks stays with “All but the Largest”"),
            .percent("strength", "Strength", 60, 0...100, "How little is left to see, for near and far faces alike").when("look", "blur", "blocks"),
            .percent("room", "Room Around", 10, -20...100, "Covers more around the face, such as hair and ears"),
            .percent("soft", "Soft Edge", 35, 0...100, "Fades the border out, never into the face").when("look", "blur", "oval"),
            .color("color", "Color", "#000000", "The color of the bar or the oval").when("look", "bar", "oval"),
        ],
        presets: [
            EffectPreset("Pixel Faces", ["look": "blocks"]),
            EffectPreset("Black Bars", ["look": "bar"]),
            EffectPreset("Smileys", ["look": "smiley"]),
            EffectPreset("Only Passers-by", ["who": "others"]),
            EffectPreset("Whole Heads", ["room": 60, "strength": 75]),
        ],
        passes: [.blur(scale: 0.25) { _ in 7 }, .run("once", scale: 0.25), .run("twice", scale: 0.25), .run("effect")],
        assets: [.faces], stage: .face,
        shader: """
        struct Face { float d; float2 middle, r; float tilt; };
        // The nearest face that is to be hidden, and how far its middle is: 1 at the edge of the oval, 1000 when there is none.
        static Face nearest(FX fx, P p, float2 uv) {
          Face f; f.d = 1000.0; f.middle = 0.5; f.r = 1.0; f.tilt = 0.0;
          if (!fx.has(0)) return f;
          for (int i = 0; i < 24; i++) {
            float x = (float(i) + 0.5) / 24.0; float4 b = fx.aux(0, float2(x, 0.25));
            if (b.w <= 0.0) break;
            if ((p.who == 1 && i > 0) || (p.who == 2 && i == 0)) continue;
            float tilt = fx.aux(0, float2(x, 0.75)).x; float2 r = max(b.zw * fx.size * (1.0 + p.room), 1.0);
            float d = length(turn((uv - b.xy) * fx.size, -tilt) / r);
            if (d < f.d) { f.d = d; f.middle = b.xy; f.r = r; f.tilt = tilt; }
          }
          return f;
        }
        // The size of a block, and how far the blur goes: so many of them fit side by side on every face.
        static float grain(P p, Face f) { return 2.0 * f.r.x / mix(15.0, 3.5, p.strength); }
        static float4 smooth_(FX fx, P p) {
          Face f = p.look == 0 ? nearest(fx, p, fx.uv) : nearest(fx, p, float2(-9.0)); float4 sum = fx.prev();
          if (p.look != 0 || f.d > 2.2) return sum;
          float n = 1.0, r = 1.5 * grain(p, f);
          for (int i = 0; i < 40; i++) {
            float a = float(i) * 2.39996, k = sqrt((float(i) + 0.5) / 40.0), w = exp(-2.0 * k * k);
            sum += fx.prev(clamp(fx.uv + float2(cos(a), sin(a)) * k * r / fx.size, 0.0, 1.0)) * w; n += w;
          }
          return sum / n;
        }
        float4 once(FX fx, P p) { return smooth_(fx, p); }
        float4 twice(FX fx, P p) { return smooth_(fx, p); }
        static float4 smile(float2 q, float soft) {
          float3 c = mix(float3(1.0, 0.87, 0.30), float3(0.98, 0.66, 0.13), smoothstep(-0.7, 1.1, q.y));
          c = mix(c, c * 0.82, smoothstep(0.82, 1.0, length(q)));
          float3 dark = float3(0.33, 0.17, 0.06);
          float eyes = length((float2(abs(q.x), q.y) - float2(0.32, -0.24)) / float2(0.115, 0.185)) - 1.0;
          c = mix(c, dark, smoothstep(soft * 7.0, -soft * 7.0, eyes));
          float mouth = max(length(q - float2(0.0, 0.10)) - 0.60, 0.16 - q.y), teeth = max(mouth + 0.05, q.y - 0.32);
          c = mix(c, dark, smoothstep(soft, -soft, mouth)); c = mix(c, float3(1.0), smoothstep(soft, -soft, teeth));
          return float4(c, 1.0) * smoothstep(soft, -soft, length(q) - 1.0);
        }
        float4 effect(FX fx, P p) {
          float4 c = fx.src(); Face f = nearest(fx, p, fx.uv);
          if (f.d > 3.0) return c;
          float2 at = turn((fx.uv - f.middle) * fx.size, -f.tilt); float one = 1.2 / min(f.r.x, f.r.y);
          if (p.look == 2) return over(premul(p.color) * saturate(0.5 - sdBox(at + float2(0.0, 0.26 * f.r.y), f.r * float2(1.06, 0.19), 0.0)), c) * float4(1.0);
          if (p.look == 4) { float r = 1.04 * max(f.r.x, f.r.y); return over(smile(at / r, 1.0 / r) * c.a, c); }
          float k = saturate(1.0 - (f.d - 1.0) / max(one, 0.7 * p.soft));
          if (p.look == 3) return over(premul(p.color) * k, c);
          if (p.look == 0) return k <= 0.0 ? c : mix(c, fx.pass(2, fx.uv), k);
          // Blocks travel with the face. Each is there or not as a whole.
          float s = grain(p, f); float2 cell = (floor(at / s) + 0.5) * s;
          if (length(cell / f.r) > 1.0 + 0.35 * s / min(f.r.x, f.r.y)) return c;
          float4 sum = 0.0;
          for (int i = 0; i < 25; i++) sum += fx.pass(0, clamp(f.middle + turn(cell + (float2(i % 5, i / 5) - 2.0) * 0.2 * s, f.tilt) / fx.size, 0.0, 1.0));
          return sum / 25.0;
        }
        """)
}
