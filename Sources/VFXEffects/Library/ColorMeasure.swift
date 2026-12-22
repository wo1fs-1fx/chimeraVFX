import VFXCore

/// Effects that look at the picture first: they measure how bright and colorful it is and correct it to fit.
extension ColorEffects {
    /// Measuring a picture. `ladder` is the step that does it; the effect reads it with `rung`.
    static let measuring = """
    // The picture in small, so that noise and single pixels don't count.
    float4 small(FX fx, P p) { float2 d = 2.0 * fx.texel(); return 0.25 * (fx.src(fx.uv + d) + fx.src(fx.uv - d) + fx.src(fx.uv + float2(d.x, -d.y)) + fx.src(fx.uv - float2(d.x, -d.y))); }
    // Eight tones from the darkest to the brightest: this much of the picture is darker than each of them.
    constant float SHARE[8] = {0.01, 0.06, 0.2, 0.4, 0.6, 0.8, 0.94, 0.99};
    // One of them for 1300 spots of a picture: its brightness (Oklab), the average color there, and how strong colors are there.
    static float4 tone(texture2d<float> t, float2 from, float2 span, int rung) {
      const int W = 48, H = 27; float bins[49], all_ = 0.0; for (int i = 0; i < 49; i++) bins[i] = 0.0;
      for (int k = 0; k < W * H; k++) {
        float4 c = t.sample(smpClamp, from + (float2(k % W, k / W) + 0.5) / float2(W, H) * span); float w = c.a * step(0.004, max3(c.r, c.g, c.b)); // black bars don't count
        float x = clamp(rgb2oklab(plain(c)).x, 0.0, 1.0) * 47.0; int i = int(x); bins[i] += w * (1.0 - fract(x)); bins[i + 1] += w * fract(x); all_ += w;
      }
      if (all_ < 1.0) return float4(-1.0);
      float at = 0.0, sum = 0.0, low_ = 0.0, high_ = 1.0;
      for (int i = 0; i < 49; i++) {
        float a = SHARE[rung] * all_, b = bins[i]; if (sum < a && sum + b >= a) at = (float(i) - 0.5 + (a - sum) / max(b, 1e-4)) / 47.0;
        float l = SHARE[max(rung - 1, 0)] * all_ * step(1.0, float(rung)), h = rung < 7 ? SHARE[rung + 1] * all_ : 2.0 * all_;
        if (sum < l && sum + b >= l) low_ = float(i) / 47.0; if (sum < h && sum + b >= h) high_ = float(i) / 47.0; sum += b;
      }
      float2 mean = 0.0; float strong = 0.0, n = 1e-3, wide = max(max(at - low_, high_ - at), 0.03);
      for (int k = 0; k < W * H; k++) {
        float4 c = t.sample(smpClamp, from + (float2(k % W, k / W) + 0.5) / float2(W, H) * span); float3 v = rgb2oklab(plain(c)); float w = c.a * step(0.004, max3(c.r, c.g, c.b)) * max(1.0 - abs(v.x - at) / wide, 0.0);
        mean += v.yz * w; strong += dot(v.yz, v.yz) * w; n += w;
      }
      mean /= n; return float4(clamp(at, 0.0, 1.0), mean, sqrt(max(strong / n, 0.0)));
    }
    // Row 0: this picture. Row 1: `other`. Only the pixel in the middle of each cell is ever read.
    static bool idle(FX fx) { return any(abs(fract(fx.uv * float2(8.0, 2.0)) - 0.5) / float2(8.0, 2.0) > 0.8 * fwidth(fx.uv)); }
    static float4 rung(FX fx, int step_, int i, int row) { return fx.passT[step_].sample(smpNearest, fx.map(float2((float(i) + 0.5) / 8.0, (float(row) + 0.5) / 2.0))); }

    """

    static let autoEnhance = EffectDef(
        "autoEnhance", "Auto Enhance", .color,
        about: "One click for a better picture: measures each frame, then sets light, contrast, white balance and colors to fit, like the magic wand of a photo app.",
        tags: ["magic wand", "automatic", "one click", "improve", "better", "fix", "quality", "pop", "enhance", "hdr", "correct", "exposure", "dark footage", "phone", "make it pop", "bad light", "dull", "brighten", "video quality", "hd", "overexposed", "underexposed"],
        params: [
            .percent("amount", "Amount", 100, 0...150, "Everything together: 0 is the original", slider: 0...100),
            .percent("light", "Light", 60, 0...150, "How far dark, dull and harsh pictures are brought to a good exposure", slider: 0...100).in("What It Does"),
            .percent("cast", "Remove Color Cast", 45, 0...100, "Makes white things white again; sunsets and colored light keep most of their mood").in("What It Does"),
            .percent("color", "Livelier Colors", 45, 0...200, "Strengthens pale colors; those that are strong already stay as they are", slider: 0...100).in("What It Does"),
            .percent("detail", "Detail", 30, 0...150, "Brings out structure without halos", slider: 0...100).in("What It Does"),
            .percent("bias", "Darker or Brighter", 0, -100...100, "If you want it darker or brighter than the measured result").in("Taste"),
        ],
        presets: [
            EffectPreset("Phone Magic", ["light": 75, "color": 90, "detail": 65]),
            EffectPreset("Rescue a Dark Clip", ["light": 110, "bias": 25, "color": 60, "detail": 20]),
            EffectPreset("True White", ["light": 35, "cast": 100, "color": 25, "detail": 15]),
            EffectPreset("Only the Light", ["light": 70, "cast": 0, "color": 0, "detail": 10]),
        ],
        passes: [.run("small", scale: 0.125), .run("ladder", scale: 0.125)] + areaSteps + [.run("effect")],
        showcase: ["light": 75, "color": 70, "detail": 45],
        shader: tools + measuring + areas + """
        // Cells 0 to 7: the tones. Cell 0 of the second row: the color of all that is nearly gray (what tints white things tints them too), and how much of that there is.
        float4 ladder(FX fx, P p) {
          if (idle(fx)) return 0.0;
          int i = int(fx.uv.x * 8.0); float2 a = fx.map(float2(0.0)), b = fx.map(float2(1.0)) - a; if (fx.uv.y < 0.5) return tone(fx.prevT, a, b, i);
          float3 s = 0.0; float all_ = 1e-3;
          for (int k = 0; k < 1296; k++) {
            float4 c = fx.prevT.sample(smpClamp, a + (float2(k % 48, k / 48) + 0.5) / float2(48.0, 27.0) * b); float3 v = rgb2oklab(plain(c)); float w = c.a * smoothstep(0.25, 0.5, v.x); all_ += c.a;
            s += float3(v.yz, 1.0) * w * exp(-dot(v.yz, v.yz) / (0.055 * 0.055 * (0.4 + v.x)));
          }
          return float4(s.xy / max(s.z, 1e-3), smoothstep(0.02, 0.2, s.z / all_), 1.0);
        }
        // The tones of a well exposed picture. Every other one is bent some way toward them.
        constant float GOOD[8] = {0.13, 0.25, 0.4, 0.54, 0.67, 0.79, 0.9, 0.97};
        static float bent(FX fx, float x, float much, float bias) {
          float sum = 0.0, n = 1e-4, wide = 0.0; float at[8]; for (int i = 0; i < 8; i++) at[i] = rung(fx, 1, i, 0).x; if (at[0] < 0.0) return x;
          for (int i = 0; i < 8; i++) {
            wide = 0.05 + 0.5 * (at[min(i + 1, 7)] - at[max(i - 1, 0)]); float w = exp(-0.5 * (x - at[i]) * (x - at[i]) / (wide * wide)), to = GOOD[i] + bias * 0.22 * (1.0 - abs(2.0 * GOOD[i] - 1.0));
            sum += w * clamp(to - at[i], -0.3, 0.32); n += w;
          }
          float d = sum / n * much; return d < 0.0 ? x * (1.0 + d / max(x + 0.15, 0.3)) : x + d * smoothstep(0.0, 0.25, x + 0.06); // black stays black
        }
        float4 effect(FX fx, P p) {
          float4 c = fx.src(), k = fx.prev(), cast = rung(fx, 1, 0, 1); float3 v = plain(c), lab = rgb2oklab(v);
          float area = clamp(dot(k.xy / max(k.z, 1e-3), float2(luma(v), 1.0)), 0.0, 1.0); area = pow(max(toLinear(area), 0.0), 1.0 / 3.0); // Oklab's brightness of a gray
          // The light of the area changes, its detail stays (and gets a little stronger).
          float to = bent(fx, area, 0.75 * p.light * p.amount, p.bias), gain = to / max(area, 0.02), fine = lab.x - area;
          float3 new_ = lab; new_.x = to + fine * min(mix(1.0, gain, 0.6), 2.2) * (1.0 + 0.9 * p.detail * p.amount * exp(-14.0 * fine * fine));
          new_.x = new_.x > 0.9 ? 0.9 + 0.1 * tanh((new_.x - 0.9) / 0.1) : new_.x; new_.yz *= mix(1.0, min(gain, 1.8), 0.7); // brighter light makes colors stronger too
          // Burnt-out white is white under any light, and a blue sky is blue.
          float strong = length(lab.yz); new_.yz -= cast.xy * cast.z * p.cast * p.amount * smoothstep(0.0, 0.4, lab.x) * smoothstep(1.0, 0.93, lab.x) * mix(1.0, 0.3, smoothstep(0.04, 0.15, strong));
          strong = length(new_.yz); float skin = smoothstep(0.75, 0.0, abs(atan2(new_.z, new_.y) - 0.95));
          new_.yz *= 1.0 + p.color * p.amount * 0.9 * smoothstep(0.004, 0.03, strong) * (1.0 - smoothstep(0.05, 0.24, strong)) * (1.0 - 0.5 * skin);
          return premul(lab2rgb(new_), c.a);
        }
        """)

    static let colorMatch = EffectDef(
        "colorMatch", "Color Match", .color,
        about: "Gives the clip the colors and the light of another image or video: copy the mood of a film still, or make two cameras look alike.",
        tags: ["match", "copy", "transfer", "grade", "same", "reference", "mood", "steal", "look", "multicam", "consistent", "shot", "two clips", "clips", "cameras", "movie", "film"],
        params: [
            ParamSpec(id: "from", name: "Take Colors From", kind: .media, def: "", help: "An image or video from your media; nothing changes until you choose one"),
            .percent("amount", "Colors", 85, 0...100, "How much of its colors the clip takes on"),
            .percent("light", "Light", 50, 0...100, "How much of its brightness and contrast the clip takes on"),
            .percent("rich", "Color Strength", 100, 0...200, "Paler or richer than in the other picture"),
            .percent("clean", "Clean Black & White", 40, 0...100, "Keeps the darkest and brightest parts free of color"),
        ],
        presets: [
            EffectPreset("Full Match", ["amount": 100, "light": 100, "clean": 0]),
            EffectPreset("Only Its Colors", ["amount": 100, "light": 0]),
            EffectPreset("Just a Hint", ["amount": 40, "light": 20]),
        ],
        passes: [.run("small", scale: 0.125), .run("ladder", scale: 0.125), .run("effect")],
        assets: [.media("from")],
        shader: tools + measuring + """
        // Row 0: the tones of this picture, row 1 those of the other one.
        float4 ladder(FX fx, P p) {
          if (idle(fx) || !fx.has(0)) return float4(-1.0);
          int i = int(fx.uv.x * 8.0); float2 a = fx.map(float2(0.0)); return fx.uv.y < 0.5 ? tone(fx.prevT, a, fx.map(float2(1.0)) - a, i) : tone(fx.auxT[0], float2(0.0), float2(1.0), i);
        }
        float4 effect(FX fx, P p) {
          float4 c = fx.src(), a[8], b[8]; for (int i = 0; i < 8; i++) { a[i] = rung(fx, 1, i, 0); b[i] = rung(fx, 1, i, 1); }
          if (a[0].x < 0.0 || b[0].x < 0.0 || c.a <= 0.0) return c;
          // Each tone of this picture goes where the same tone of the other one is: shadows take the color of its shadows, skies that of its skies.
          float3 lab = rgb2oklab(plain(c)); float light = 0.0, n = 1e-5, was = 0.0, is = 0.0; float2 from = 0.0, to = 0.0;
          for (int i = 0; i < 8; i++) {
            float wide = 0.03 + 0.5 * (a[min(i + 1, 7)].x - a[max(i - 1, 0)].x), w = exp(-0.5 * (lab.x - a[i].x) * (lab.x - a[i].x) / (wide * wide)) + 1e-5;
            light += w * (b[i].x - a[i].x); from += w * a[i].yz; to += w * b[i].yz; was += w * a[i].w; is += w * b[i].w; n += w;
          }
          float x = clamp(lab.x + light / n * p.light, 0.0, 1.0), much = clamp((is + 0.01 * n) / (was + 0.01 * n), 0.35, 2.2);
          // A tone's own color moves as a whole; what differs from it keeps its difference, stronger or weaker like in the other picture.
          float2 v = (lab.yz - from / n) * mix(1.0, much, 0.7) + to / n; v *= p.rich * (1.0 - p.clean * (1.0 - smoothstep(0.02, 0.3, x) * smoothstep(1.0, 0.82, x)));
          return premul(lab2rgb(float3(x, mix(lab.yz, v, p.amount))), c.a);
        }
        """)

    static let dehaze = EffectDef(
        "dehaze", "Dehaze", .color,
        about: "Sees through haze, mist, smog and dirty air: far things get back their contrast and color while near ones stay as they are. Turned down it makes the mist thicker.",
        tags: ["haze", "fog", "mist", "smog", "clear", "drone", "landscape", "underwater", "milky", "washed out", "contrast", "remove", "foggy", "hazy", "misty", "smoky", "clean"],
        params: [
            .percent("amount", "Amount", 65, -100...100, "Above 0 clears the air, below 0 adds more of the mist that is there"),
            .percent("sky", "Protect Sky", 50, 0...100, "Keeps skies and thick clouds from getting dark and blotchy"),
            .percent("bright", "Brighten", 35, 0...100, "Cleared pictures get darker; this gives the light back"),
            .percent("color", "Colors", 15, -100...100, "Paler or richer colors where the haze was"),
        ],
        presets: [
            EffectPreset("Drone Shot", ["amount": 60, "sky": 70, "color": 30]),
            EffectPreset("Through the Fog", ["amount": 100, "sky": 10, "bright": 55, "color": 45]),
            EffectPreset("Under Water", ["amount": 85, "sky": 20, "bright": 50, "color": 25]),
            EffectPreset("Thicker Mist", ["amount": -70, "color": 0]),
        ],
        // Haze lifts even the darkest color of every spot. How far it does tells how much haze there is, and following the edges of the picture (a guided filter) gives it clean outlines.
        passes: [.run("veil", scale: 0.25), .blur(scale: 0.25) { _ in 70 }, .run("trace", scale: 0.25), .blur(scale: 0.25) { _ in 40 }, .run("air", scale: 0.125), .run("effect", input: 3)],
        showcase: ["amount": 100, "sky": 20, "color": 45],
        shader: tools + measuring + """
        float4 veil(FX fx, P p) {
          float2 d = fx.texel(), uv = clamp(fx.uv, 1.5 * d, 1.0 - 1.5 * d); // the room around a smaller clip is like its border
          float low_ = 9.0; for (int k = 0; k < 25; k++) { float4 c = fx.src(uv + (float2(k % 5, k / 5) - 2.0) * 5.0 * fx.unit()); if (c.a > 0.5) low_ = min(low_, min3(c.r, c.g, c.b) / c.a); } if (low_ > 1.0) low_ = 0.0;
          float y = luma(plain(0.25 * (fx.src(uv + d) + fx.src(uv - d) + fx.src(uv + float2(d.x, -d.y)) + fx.src(uv - float2(d.x, -d.y))))); return float4(y, low_, y * y, y * low_);
        }
        float4 trace(FX fx, P p) { float4 m = fx.prev(); float a = (m.w - m.x * m.y) / (max(m.z - m.x * m.x, 0.0) + 0.004); return float4(a, m.y - a * m.x, 0.0, 1.0); }
        // The color of the haze itself: that of the spots with the most of it.
        float4 air(FX fx, P p) {
          if (any(abs(fx.uv - 0.5) > 0.8 * fwidth(fx.uv))) return 0.0;
          float4 s = 1e-4; for (int k = 0; k < 1296; k++) { float2 at = (float2(k % 48, k / 48) + 0.5) / float2(48.0, 27.0); float4 c = fx.src(at); float w = pow(saturate(fx.pass(0, at).y), 5.0) * c.a; s += float4(plain(c), 1.0) * w; }
          float3 lab = rgb2oklab(s.rgb / s.a); lab.yz *= min(1.0, 0.06 / max(length(lab.yz), 1e-4)); return float4(lab2rgb(lab), 1.0); // haze is pale; what is colorful is the light of a sunset
        }
        float4 effect(FX fx, P p) {
          float4 c = fx.src(); float3 v = plain(c), air_ = max(fx.passT[4].sample(smpNearest, fx.map(float2(0.5))).rgb, 0.05); float2 k = fx.prev().xy;
          float thick = clamp((k.x * luma(v) + k.y) / min3(air_.r, air_.g, air_.b), 0.0, 1.0), through = 1.0 - 0.95 * abs(p.amount) * thick;
          if (p.amount < 0.0) { float3 lab = rgb2oklab(mix(air_, v, through)); lab.yz *= 1.0 + p.color * thick; return premul(lab2rgb(lab), c.a); }
          through = max(through, mix(0.12, 0.6, p.sky * smoothstep(0.6, 0.95, thick)));
          float3 d = v - air_; v = air_ + d / mix(float3(through), float3(1.0), 0.9 * step(0.0, d)); // what is brighter than the haze shines through it already
          float gain = 1.0 + 1.6 * p.bright * p.amount * thick * (1.0 - thick) + 0.5 * p.bright * p.amount * thick;
          float y = max(luma(v), 0.0), up = y > 0.001 ? (1.0 - pow(1.0 - min(y, 1.0), gain)) / y : 1.0; // brighter, but white stays white
          float3 lab = rgb2oklab(fitted(v * up)); lab.yz *= 1.0 + p.color * 1.5 * thick; return premul(lab2rgb(lab), c.a);
        }
        """)
}
