import EditCore

/// Light that comes through something: a window, leaves, moving water.
enum LightShadows {
    static let windowShadows = EffectDef(
        "windowShadows", "Window Shadows", .light,
        about: "Sunlight falls through a window or leaves onto the picture and leaves soft shadows, as if the scene were a sunny room.",
        tags: ["gobo", "blinds", "leaves", "palm", "plants", "sunlight", "overlay", "noir", "projection", "aesthetic", "cozy", "window light", "shadow", "sunny", "venetian", "tree"],
        params: [
            .percent("amount", "Shadow Strength", 72, 0...100, "How dark the shadows are"),
            .choice("pattern", "Pattern", "blinds", [("blinds", "Blinds"), ("panes", "Window Panes"), ("leaves", "Leaves"), ("palm", "Palm Leaves"), ("slats", "Wooden Slats")], "What the light comes through"),
            .percent("size", "Size", 100, 20...400, "Makes the shadows larger or smaller"),
            .angle("angle", "Slant", -14, "How far the light comes from the side; turns leaves"),
            .spot("position", "Position", 50, 50, "Moves the shadows"),
            .px("softness", "Softness", 16, 0...200, "Soft shadows come from things further away", slider: 0...80),
            .percent("sunlight", "Sunlight", 45, 0...200, "How much the lit parts brighten up"),
            .color("color", "Light Color", "#FFD9A0", "The color of the sunlight"),
            .percent("wind", "Wind", 60, 0...300, "How much the leaves move").when("pattern", "leaves", "palm"),
        ],
        presets: [
            EffectPreset("Morning Window", ["pattern": "panes", "angle": -22, "color": "#FFE2B0", "sunlight": 60]),
            EffectPreset("Dark Detective", ["pattern": "blinds", "amount": 92, "softness": 7, "color": "#E8EEFF", "sunlight": 20, "angle": -18]),
            EffectPreset("Under the Tree", ["pattern": "leaves", "softness": 20, "amount": 62]),
            EffectPreset("Palm Beach", ["pattern": "palm", "color": "#FFD08A", "sunlight": 70, "softness": 13]),
            EffectPreset("Pergola", ["pattern": "slats", "angle": 32, "softness": 10, "sunlight": 55]),
        ],
        passes: [.run("gobo", scale: 0.5), .blur(scale: 0.5, input: 0) { $0["softness"] }, .blur(scale: 0.25, input: 0) { 6 + $0["softness"] * 3.2 }, .run("effect")],
        animated: true, still: { !["leaves", "palm"].contains($0.text("pattern")) || $0["wind"] == 0 },
        shader: LightKit.light + """
        // 1 where `x` is less than `half_` from the middle of its stripe. `e` is how wide the edge is.
        static float bar(float x, float width, float e) { return smoothstep(e, -e, abs(x) - width); }
        // A pointed leaf from (0, 0) to (long_, 0), widest a little before its middle.
        static float leaf(float2 q, float size, float width) {
          float x = q.x / size;
          return abs(q.y) - width * sqrt(max(x, 0.0)) * (1.0 - x) * 2.6 * step(x, 1.0) + max(-x, 0.0) * size + max(x - 1.0, 0.0) * size;
        }
        // A twig with leaves on both sides. Every leaf also trembles by itself.
        static float twig(float2 q, float size, float bend, float t, float id, float wind) {
          float d = 1.0; float2 at = 0.0; float a = 0.0; constexpr int n = 11;
          for (int i = 0; i < n; i++) {
            float k = float(i) / float(n), h = hash12(float2(float(i), id)); a += (bend + wind * 0.030 * sin(t * 1.1 + id + k * 2.0)) * 0.16;
            float2 dir = float2(cos(a), sin(a)); at += dir * size / float(n);
            float side = i % 2 == 0 ? 1.0 : -1.0, la = a + side * (0.95 - 0.45 * k + 0.35 * (h - 0.5)) + wind * 0.10 * sin(t * (1.7 + h) + h * 20.0),
                  ll = size * (0.30 + 0.14 * h) * (1.0 - 0.45 * k);
            d = min(d, leaf(turn(q - at, -la), ll, ll * 0.20)); d = min(d, sdSegment(q, at - dir * size / float(n), at) - 0.0035 * size);
          }
          return d;
        }
        // A palm frond along an arc: leaflets stand in even steps on both sides of the rib and lean towards the tip.
        static float frond(float2 q, float size, float t, float id, float wind) {
          float r = size * 1.5 / (1.0 + 0.10 * wind * sin(t * 0.8 + id)); float2 c = q - float2(0.0, r);
          float along = atan2(c.x, -c.y) * r, side = length(c) - r, u = abs(side), k = along / size;
          float gap = size * 0.052, x = along - u * 0.85 - u * u * 0.5 / size + wind * 0.02 * size * sin(t * 1.3 + k * 5.0 + id) * u / size * 3.0,
                i = floor(x / gap), h = hash12(float2(i, id + sign(side)));
          float reach = size * 0.44 * pow(saturate(sin(PI * saturate(i * gap / size * 0.86 + 0.13))), 0.7) * (0.85 + 0.3 * h), y = u / max(reach, 1e-3);
          float width = gap * 0.40 * sqrt(saturate(1.0 - y)) * (0.35 + 0.65 * smoothstep(0.0, 0.25, y)), d = (abs(x - (i + 0.5 + (h - 0.5) * 0.4) * gap) - width) * 0.75;
          d = i < 0.0 || i * gap > size || y > 1.0 ? 1.0 : d;
          return min(d, max(u - 0.006 * size * (1.2 - k), max(-along, along - size)));
        }
        // How much light gets through at each point.
        float4 gobo(FX fx, P p) {
          float2 q = fx.centered(p.position) / p.size; float e = 1.0 / (fx.size.y * p.size), light = 1.0, t = fx.time;
          if (p.pattern == 2 || p.pattern == 3) {
            q = turn(q, -p.angle); float d = 1.0;
            if (p.pattern == 2) {
              // Where each twig starts, which way it grows (0 right, 1.57 down) and how long it is.
              constexpr array<float4, 7> twigs = {
                float4(-1.02, -0.42, 0.35, 0.86), float4(-0.62, -0.62, 1.05, 0.70), float4(-0.10, -0.64, 0.80, 0.62), float4(0.42, -0.66, 1.35, 0.66),
                float4(1.02, -0.52, 2.35, 0.80), float4(1.06, 0.10, 2.75, 0.62), float4(-1.05, 0.30, -0.15, 0.50) };
              for (int i = 0; i < 7; i++) d = min(d, twig(turn(q - twigs[i].xy, -twigs[i].z), twigs[i].w, hash11(float(i) + 0.3) * 1.4 - 0.5, t, float(i), p.wind));
            } else {
              d = min(frond(turn(q - float2(-1.0, -0.38), -0.05), 1.25, t, 1.0, p.wind), frond(turn(q - float2(0.95, 0.62), -2.75), 1.05, t, 2.0, p.wind));
              d = min(d, frond(turn(q - float2(1.04, -0.36), -3.05), 0.78, t, 3.0, p.wind));
            }
            light = smoothstep(-e, e, d);
          } else {
            // Upright things stay upright in the light on a wall; everything level is slanted.
            float slope = tan(clamp(p.angle, -1.35, 1.35)); float2 w = float2(q.x, q.y + q.x * slope);
            if (p.pattern == 0) {
              float gap = 0.074, i = floor(w.y / gap), h = hash11(i + 40.0), tilt = (h - 0.5) * 0.012 * w.x;
              light = bar(fract(w.y / gap + tilt / gap) * gap - 0.5 * gap, gap * (0.27 + 0.035 * h), e) * (0.86 + 0.14 * hash11(i + 7.0));
              light *= 1.0 - 0.85 * (bar(q.x + 0.52, 0.004, e) + bar(q.x - 0.20, 0.004, e) + bar(q.x - 0.74, 0.004, e));
              light *= bar(q.x + 0.16, 0.036, e) > 0.5 ? 0.0 : 1.0; // the post between two windows
              light *= bar(w.y, 0.58, e);
            } else if (p.pattern == 1) {
              float x = (fract(q.x / 1.02 + 0.5) - 0.5) * 1.02; float2 pane = float2(fract(x / 0.40) - 0.5, fract(w.y / 0.335 + 0.5) - 0.5) * float2(0.40, 0.335);
              light = bar(x, 0.40, e) * bar(w.y, 0.5025, e) * bar(pane.x, 0.186, e) * bar(pane.y, 0.152, e);
            } else {
              float s = q.x * cos(p.angle) + q.y * sin(p.angle), gap = 0.21, i = floor(s / gap), h = hash11(i + 90.0);
              light = bar(fract(s / gap) * gap - (0.5 + 0.10 * (h - 0.5)) * gap, gap * (0.22 + 0.06 * h), e);
            }
          }
          return float4(light);
        }
        float4 effect(FX fx, P p) {
          // Shadows get softer the further away their object is: from left to right.
          float far = smoothstep(-0.2, 1.1, fx.uv.x * 0.8 + fx.uv.y * 0.2), light = mix(fx.pass(1, fx.uv).r, fx.pass(2, fx.uv).r, 0.75 * far * far);
          float4 c = fx.src(); float3 v = toLinear(plain(c)), sun = toLinear(p.color.rgb), dark = float3(0.72, 0.88, 1.18) * pow(1.0 - p.amount, 1.5);
          // The soft edge lets red through first, so it looks warm.
          float3 through = pow(float3(saturate(light)), float3(0.80, 1.0, 1.25));
          return premul(toGamma(mix(v * dark, expose(v, 1.0 + p.sunlight * sun * 1.9), through)), c.a);
        }
        """)

    static let waterLight = EffectDef(
        "waterLight", "Water Light", .light,
        about: "Moving nets of light dance over the picture, as at the bottom of a pool or on a wall next to water.",
        tags: ["caustics", "pool", "underwater", "sea", "ripples", "reflection", "summer", "aquarium", "shimmer", "ocean", "swimming", "water"],
        params: [
            .percent("amount", "Amount", 100, 0...300, "How bright the nets of light are"),
            .px("size", "Size", 210, 20...2000, "How large the meshes are", slider: 60...600),
            .percent("sharpness", "Sharpness", 65, 0...100, "From soft waves of light to thin bright lines"),
            .number("speed", "Speed", 1, 0...10, .times, "How fast the water moves; 0 freezes it", slider: 0...4),
            .color("color", "Light Color", "#DDF7FF", "The color of the light"),
            .percent("water", "Under Water", 25, 0...100, "Turns the picture blue-green, as if it lay under water"),
            .px("wobble", "Wobble", 5, 0...100, "Bends the picture along with the waves", slider: 0...30),
            .percent("tilt", "Lies Flat", 0, 0...100, "0 falls on a wall, 100 lies on the ground and gets smaller towards the horizon"),
        ],
        presets: [
            EffectPreset("Pool Floor", ["water": 60, "tilt": 70, "amount": 130, "size": 260]),
            EffectPreset("Deep Sea", ["water": 100, "amount": 90, "size": 380, "sharpness": 35, "speed": 0.6, "wobble": 9]),
            EffectPreset("On the Wall", ["water": 0, "wobble": 0, "color": "#FFE9C4", "amount": 110, "size": 260]),
            EffectPreset("Fine Glitter", ["size": 90, "sharpness": 90, "amount": 140, "wobble": 2, "speed": 1.5]),
        ],
        animated: true, still: { $0["speed"] == 0 },
        shader: LightKit.light + """
        // Twelve waves: direction times wave number, and height. Longer waves are higher and travel faster, as on real water.
        constexpr constant array<float3, 12> waves = {
          float3(0.921, 0.389, 1.000), float3(-1.102, 0.392, 0.855), float3(0.641, -1.209, 0.731), float3(0.403, 1.550, 0.624),
          float3(-1.572, -1.019, 0.534), float3(2.162, -0.364, 0.456), float3(-1.578, 2.022, 0.390), float3(-0.237, -2.992, 0.333),
          float3(2.569, 2.394, 0.285), float3(-4.108, -0.035, 0.243), float3(3.572, -3.217, 0.208), float3(-0.539, 5.598, 0.178) };
        // Light that falls through waves onto a floor at `depth`. It is bright where neighboring rays bunch up: one over how much the waves stretch the light there.
        // xyz: red, green and blue, which water bends by different amounts; `push` is the slope of the water above.
        static float3 net(float2 floor_, float t, float depth, thread float2& push) {
          float2 x = floor_; float3 bend = 0.0;
          // The rays that arrive here left the surface somewhere else: a few steps find the place.
          for (int k = 0; k < 4; k++) {
            float2 slope = 0.0; bend = 0.0;
            for (int i = 0; i < 12; i++) {
              float2 w = waves[i].xy; float a = waves[i].z, y = dot(w, x) + t * 1.25 / sqrt(a) + float(i) * 1.7, s, c; s = sincos(y, c);
              slope += w * (a * a * c); bend -= float3(w.x * w.x, w.x * w.y, w.y * w.y) * (a * a * s);
            }
            push = slope; x = mix(x, floor_ - depth * slope, k == 0 ? 1.0 : 0.7);
          }
          // Below zero the light has folded over itself, so it stays bright there.
          float3 d = depth * float3(0.93, 1.0, 1.07), j = 1.0 + d * (bend.x + bend.z) + d * d * (bend.x * bend.z - bend.y * bend.y);
          return 1.0 / (0.5 * (j + sqrt(j * j + 0.012)) + 0.05);
        }
        float4 effect(FX fx, P p) {
          float2 q = fx.centered(); float flat_ = 1.0 / (1.0 + 1.35 * p.tilt * (q.y - 0.5)), far = 1.0 / flat_; q = float2(q.x, q.y * mix(1.0, 1.6, p.tilt)) * flat_;
          float2 push; float3 light = net(q * fx.size.y / p.size * 2.6, fx.time * p.speed, mix(0.10, 0.36, p.sharpness), push);
          float4 c = fx.src(fx.uv + push * p.wobble * far / fx.size, fx.margin ? 0 : 2); float3 v = toLinear(plain(c)), tint = toLinear(p.color.rgb);
          v *= pow(float3(0.18, 0.72, 0.86), 1.3 * p.water);
          light = (light - 1.0) * smoothstep(0.35, 0.7, far);
          // It falls on the picture: bright things show it most, dark ones a little.
          c = premul(toGamma(expose(v, max(1.0 + light * tint * p.amount * 0.7, 0.35))), c.a);
          return lightOn(c, max(light, 0.0) * tint * p.amount * 0.03);
        }
        """)
}
