import VFXCore

enum LightFlare {
    static let lensFlare = EffectDef(
        "lensFlare", "Lens Flare", .light,
        about: "A bright light shining into the lens: glow, rays, a rainbow ring, a streak and ghosts that wander through the picture opposite to the light.",
        tags: ["sun", "anamorphic", "ghosts", "starburst", "halo", "sci-fi", "headlight", "optical"],
        params: [
            .percent("amount", "Amount", 100, 0...300, "How bright the flare is"),
            .spot("position", "Position", 31, 45, "Where the light is; keyframe it to follow the sun or a lamp"),
            .toggle("find", "Follow the Brightest Light", false, "Puts the flare on the brightest part of the picture by itself"),
            .percent("size", "Size", 100, 10...400, "Makes the whole flare larger or smaller"),
            .color("color", "Color", "#FFB765", "The color of the light"),
            .percent("rays", "Rays", 60, 0...200, "Fine rays around the light"),
            .percent("ring", "Ring", 40, 0...200, "A rainbow ring around the light"),
            .percent("ghosts", "Ghosts", 100, 0...200, "Colored reflections between the glass of the lens"),
            .percent("streak", "Streak", 35, 0...200, "A long thin line through the light"),
            .percent("react", "React to Picture", 60, 0...100, "The flare fades when something dark is in front of the light"),
        ],
        presets: [
            EffectPreset("Low Sun", ["rays": 90, "ring": 70, "ghosts": 110, "streak": 0, "color": "#FFA24F", "size": 120]),
            EffectPreset("Blue Movie Streak", ["rays": 0, "ring": 0, "ghosts": 45, "streak": 160, "color": "#5F9BFF"]),
            EffectPreset("Rainbow Ring", ["rays": 40, "ring": 180, "ghosts": 20, "streak": 0, "color": "#FFF3E0"]),
            EffectPreset("Old Zoom", ["rays": 30, "ring": 20, "ghosts": 190, "streak": 0, "color": "#FF9D45"]),
            EffectPreset("Starburst", ["rays": 200, "ring": 0, "ghosts": 0, "streak": 30, "color": "#FFE7CC", "size": 150]),
        ],
        passes: [.blur(scale: 0.25) { _ in 34 }, .run("search", scale: 0.02), .run("effect")],
        margin: { _ in 340 },
        shader: LightKit.light + """
        // Where the light is (xy) and how bright the picture is there (z).
        float4 search(FX fx, P p) {
          float2 at = p.position; float best = -1.0;
          if (p.find) for (int y = 0; y < 27; y++) for (int x = 0; x < 48; x++) { float2 c = (float2(x, y) + 0.5) / float2(48.0, 27.0); float4 s = fx.pass(0, c); float v = glare(s.rgb); if (v > best) { best = v; at = c; } }
          float2 out = max(abs(at - 0.5) - 0.5, 0.0); // a light outside the picture can't be covered by anything in it
          return float4(at, max(glare(plain(fx.pass(0, clamp(at, 0.02, 0.98)))), smoothstep(0.0, 0.08, max(out.x, out.y))), 1.0);
        }
        // A ghost: a disc or polygon, `hollow` ones with a bright rim. Red, green and blue are bent differently, so the edge is colored.
        static float3 ghost(float2 d, float r, float corners, float spin, float hollow) {
          float3 v; float a = atan2(d.y, d.x) + spin, s = TAU / max(corners, 1.0);
          float k = corners > 0.5 ? cos(fmod(abs(a) + s * 0.5, s) - s * 0.5) / cos(s * 0.5) : 1.0, soft = max(0.06, 0.003 / r);
          for (int i = 0; i < 3; i++) { float x = length(d) * k / (r * (1.0 + 0.07 * float(1 - i))); v[i] = smoothstep(1.0 + soft, 1.0 - soft, x) * mix(0.55 + 0.45 * exp(-3.0 * x * x), 0.22 + 0.78 * pow(x, 5.0), hollow); }
          return v;
        }
        float4 effect(FX fx, P p) {
          float4 found = fx.pass(1, float2(0.5)); float2 at = found.xy, q = fx.centered(at) / p.size, middle = fx.centered(at) - fx.centered(); // from the light to the center of the picture
          float d = length(q), a = atan2(q.y, q.x) + 0.9 * at.x; float3 tint = toLinear(p.color.rgb), light = 0.0;
          float k = p.amount * mix(1.0, smoothstep(0.25, 0.85, found.z), p.react);
          if (k <= 0.0) return fx.src();
          // The light itself: a hot middle and a wide veil.
          float core = 0.0011 / (d * d + 0.00035), veil = 0.34 * exp(-d * 5.5) + 0.05 * exp(-d * 1.8);
          light += tint * (veil * 0.9 + min(core, 6.0) * 0.55) + min(core * core, 4.0) * 0.4;
          if (p.rays > 0.0) {
            // Needles of different lengths, equally thin along their way, over soft fans of light.
            float3 s = 0.0; for (int n = 0; n < 2; n++) {
              float count = n == 0 ? 14.0 : 46.0, i = floor(a / TAU * count + 0.5), h = hash12(float2(fmod(i + count * 4.0, count), 3.0 + float(n)));
              float off = abs(sin(a - (i + (h - 0.5) * 0.35) * TAU / count)) * d, w = 0.0014 + d * 0.0028, reach = (n == 0 ? 0.06 + 0.16 * h * h : 0.025 + 0.07 * h * h);
              s += exp(-off * off / (w * w)) * exp(-d / reach * float3(0.82, 1.0, 1.25)) * (n == 0 ? 1.4 : 0.9);
            }
            float2 c = float2(cos(a), sin(a)); float fans = pow(vnoise(c * 9.0 + 40.0) * 0.6 + vnoise(c * 27.0 + 7.0) * 0.4, 4.0) * exp(-d * 9.0) * 1.7;
            light += (tint * 0.85 + 0.15) * (s * 1.7 + fans) * p.rays;
          }
          if (p.ring > 0.0) {
            // Red outside, violet inside, brighter towards the center of the picture and slightly broken up.
            float x = (d - 0.30) / 0.035; float2 c = float2(cos(a), sin(a));
            float3 bow = exp(-pow(float3(x - 0.75, x, x + 0.75) * 1.25, 2.0)) * float3(1.0, 0.75, 0.9);
            float side = 0.55 - 0.45 * dot(normalize(q + 1e-5), normalize(middle + 1e-4)) * smoothstep(0.02, 0.2, length(middle));
            light += bow * side * (0.55 + 0.6 * vnoise(c * 16.0)) * 0.20 * p.ring * mix(float3(1.0), tint, 0.4);
          }
          if (p.streak > 0.0) {
            float y = abs(q.y), x = abs(q.x); float3 cold = mix(tint, tint * float3(0.35, 0.65, 1.5), 0.6);
            light += (cold * (exp(-y / 0.0055) * exp(-x * 1.7) * 2.2 + exp(-y / 0.026) * exp(-x * 2.6) * 0.45) + exp(-y / 0.0024) * exp(-x * 2.8) * 1.6) * p.streak;
          }
          if (p.ghosts > 0.0) {
            // Along the line from the light (0) through the center (1) to the other side (2): where, how large, how strong, corners.
            constexpr array<float4, 13> g = { float4(0.30, 0.030, 0.50, 6), float4(0.52, 0.075, 0.16, 6), float4(0.68, 0.014, 0.80, 0), float4(0.86, 0.040, 0.34, 6), float4(1.16, 0.022, 0.70, 0), float4(1.30, 0.110, 0.13, 6), float4(1.46, 0.034, 0.44, 6),
                                              float4(1.63, 0.016, 0.90, 0), float4(1.80, 0.150, 0.11, 0), float4(1.96, 0.060, 0.30, 6), float4(2.16, 0.230, 0.10, 0), float4(2.42, 0.045, 0.38, 6), float4(-0.35, 0.095, 0.13, 6) };
            constexpr array<float3, 5> hues = { float3(1.0, 0.42, 0.10), float3(0.10, 0.75, 0.62), float3(1.0, 0.22, 0.38), float3(0.34, 0.30, 1.0), float3(0.42, 0.85, 0.20) };
            float2 z = fx.centered(); float spread = 0.75 + 0.6 * length(middle);
            for (int i = 0; i < 13; i++)
              light += ghost(z - middle * (g[i].x - 1.0), g[i].y * p.size * spread, g[i].w, 0.5 + at.y, float(i % 3 != 0)) * mix(hues[(i * 3 + i / 5) % 5], tint, 0.35) * g[i].z * 0.55 * p.ghosts;
          }
          return addLight(fx.src(), light * k * room(fx));
        }
        """)
}
