import EditCore

/// Footage for trying things out: a harbor at dusk with someone looking at it. Drawn by a shader, so it is ours to change in
/// any way and needs no file. Effects show what they do on it.
enum SampleFootage {
    static let city = EffectDef(
        "sampleCity", "City at Dusk", .generate, kind: .generator,
        about: "A moving picture to try effects and titles on when there is no footage yet: a harbor city at sunset, with someone in headphones looking at it.",
        tags: ["placeholder", "sample", "test", "demo", "footage", "stand-in", "skyline", "sunset", "harbor", "person", "neon"],
        params: [
            .choice("show", "Show", "all", [("all", "Everything"), ("city", "Only the City"), ("person", "Only the Person"), ("matte", "The Person as a Matte")], "Without the background, the person can stand in front of anything"),
            .percent("sway", "Moves", 0, 0...100, "The person goes from side to side: something to follow for trails, echoes and motion blur").when("show", "all", "person", "matte"),
            .toggle("night", "Cool Night", false, "The same place in teal and blue").when("show", "all", "city", "person"),
            .toggle("mirror", "Mirrored", false, "Swaps left and right"),
        ],
        presets: [EffectPreset("Teal Night", ["night": true, "mirror": true]), EffectPreset("Only the City", ["show": "city"]), EffectPreset("Person Cut Out", ["show": "person"])],
        passes: [.run("scene")], animated: true,
        shader: """
        static float3 evening(float2 q) { // The light in the air. q: x from -0.9 to 0.9, y from 0 (horizon) up
          float h = clamp(q.y * 1.75, 0.0, 1.0);
          float3 c = mix(float3(1.0, 0.60, 0.33), float3(0.93, 0.33, 0.45), smoothstep(0.0, 0.26, h));
          c = mix(c, float3(0.45, 0.20, 0.55), smoothstep(0.18, 0.55, h));
          c = mix(c, float3(0.09, 0.09, 0.27), smoothstep(0.45, 1.0, h));
          return c + float3(1.0, 0.50, 0.22) * exp(-length(q - float2(-0.34, 0.115)) * 5.5) * 0.55;
        }
        static float3 sky(float2 q, float time, float3 sun) {
          float3 c = mix(evening(q), sun, smoothstep(0.077, 0.073, length(q - float2(-0.34, 0.115))));
          float n = fbm(float3(q.x * 2.4 + time * 0.012, q.y * 9.0, time * 0.02), 5);
          float k = smoothstep(0.50, 0.72, n) * smoothstep(0.02, 0.12, q.y) * smoothstep(0.62, 0.30, q.y);
          float3 lit = mix(float3(1.0, 0.55, 0.42), float3(0.36, 0.20, 0.44), smoothstep(0.08, 0.42, q.y));
          c = mix(c, lit, k * 0.75);
          float2 g = q * 70.0; float2 id = floor(g); float st = hash12(id);
          float tw = 0.6 + 0.4 * sin(time * 3.0 + st * 60.0);
          c += step(0.965, st) * smoothstep(0.16, 0.0, length(fract(g) - 0.3 - 0.4 * hash22(id))) * smoothstep(0.26, 0.5, q.y) * tw * 0.9;
          return c;
        }
        static float ridge(float x, float s, float seed) { return fbm(float2(x * s + seed, seed), 5); }
        static float3 city(float2 q, float3 c, float time) {
          float m1 = 0.02 + 0.20 * ridge(q.x, 2.2, 3.7), m2 = 0.00 + 0.15 * ridge(q.x, 3.6, 9.1);
          // (Hazy, but the sun doesn't shine through them.)
          float3 air = evening(q);
          c = mix(c, mix(air, float3(0.56, 0.27, 0.47), 0.85), smoothstep(0.003, -0.003, q.y - m1));
          c = mix(c, mix(air, float3(0.33, 0.17, 0.38), 0.9), smoothstep(0.003, -0.003, q.y - m2));
          for (int l = 0; l < 2; l++) {
            float w = l == 0 ? 0.042 : 0.066, x = q.x + float(l) * 0.37; float id = floor(x / w), f = fract(x / w);
            float r = hash11(id * 3.17 + float(l) * 91.0), side = smoothstep(-0.12, 0.5, (id + 0.5) * w - float(l) * 0.37);
            float h = (l == 0 ? 0.05 + 0.14 * r : 0.03 + 0.17 * r * r) * mix(0.55, 1.45, side);
            float in_ = step(q.y, h) * step(0.04, f) * step(f, 0.98);
            float3 wall = l == 0 ? float3(0.17, 0.11, 0.27) : float3(0.075, 0.06, 0.15);
            wall += float3(0.30, 0.12, 0.08) * smoothstep(0.25, 0.04, f) * 0.6;
            float2 win = float2(f * (l == 0 ? 5.0 : 7.0), q.y / 0.0125), wi = floor(win), wf = fract(win);
            float on = step(0.62, hash13(float3(wi, id + float(l) * 7.0))), blink = step(0.02, hash13(float3(wi, id + floor(time * 0.5))));
            float3 lamp = mix(float3(1.0, 0.78, 0.42), float3(0.45, 0.90, 1.0), step(0.78, hash13(float3(wi.yx, id))));
            wall = mix(wall, lamp, on * blink * step(0.25, wf.x) * step(wf.x, 0.8) * step(0.3, wf.y) * step(wf.y, 0.8) * step(q.y, h - 0.012) * (l == 0 ? 0.65 : 0.95));
            c = mix(c, wall, in_);
          }
          // Neon signs on the tall buildings.
          float2 a = q - float2(0.47, 0.265); float ring = abs(length(a) - 0.052), tri = abs(sdStar(float2(a.x, -a.y), 0.030, 3, 0.0));
          float hum = 0.93 + 0.07 * sin(time * 40.0) * step(0.8, hash11(floor(time * 9.0)));
          c += (float3(1.0, 0.20, 0.72) * (smoothstep(0.0055, 0.002, ring) + 0.0022 / (ring + 0.006)) + float3(0.25, 0.95, 1.0) * (smoothstep(0.0055, 0.002, tri) + 0.0012 / (tri + 0.006))) * hum;
          return c;
        }
        static float3 view(float2 q, float time, float3 sun) { return city(q, sky(q, time, sun), time); }
        // Someone from behind, in a hooded jacket, with headphones. Returns distance (negative inside) and what part it is.
        static float2 person(float2 q, float time) {
          q -= float2(0.24, 0.02 + 0.002 * sin(time * 1.6));
          float2 h = q - float2(0.0, 0.055); h = turn(h, 0.06 * sin(time * 0.7));
          float hair = length(h / float2(0.86, 1.0)) - 0.098;
          float cups = min(sdBox(h - float2(-0.090, 0.012), float2(0.016, 0.034), 0.014), sdBox(h - float2(0.090, 0.012), float2(0.016, 0.034), 0.014));
          float band = max(abs(length(h - float2(0.0, 0.002)) - 0.108) - 0.0085, -(0.0 - h.y) - 0.02);
          float neck = sdBox(q - float2(0.0, 0.165), float2(0.040, 0.05), 0.02);
          float hood = length((q - float2(0.0, 0.205)) / float2(1.75, 1.0)) - 0.062;
          float2 b = q - float2(0.0, 0.50); float body = sdBox(b, float2(0.215, 0.27), 0.13);
          float d = hair, m = 0.0;
          if (neck < d) { d = neck; m = 1.0; }
          if (body < d) { d = body; m = 2.0; }
          if (hood < d) { d = hood; m = 3.0; }
          if (band < d || band < 0.0) { d = min(d, band); m = band < 0.0 ? 4.0 : m; }
          if (cups < 0.0) { d = min(d, cups); m = 5.0; } else if (cups < d) { d = cups; m = 5.0; }
          return float2(d, m);
        }
        float4 scene(FX fx, P p) {
          // As high as the frame, and wide enough for wide ones: tall frames show the middle, where the person stands.
          float wide = max(fx.aspect, 1.7778), look = fx.aspect < 1.7 ? 0.24 * smoothstep(1.7, 0.9, fx.aspect) : 0.0;
          float2 q = float2((fx.uv.x - 0.5) * (fx.aspect < 1.7 ? fx.aspect : wide), (fx.uv.y - 0.5) * (fx.aspect > 1.7778 ? wide / fx.aspect : 1.0));
          q.x = (p.mirror ? -q.x : q.x) + look;
          float aa = 1.2 / fx.size.y, t = fx.time;
          float2 at = q - float2(p.sway * 0.46 * sin((t - 1.0) * 3.0), 0.0);
          float2 man = person(at, t); float inside = smoothstep(aa, -aa, man.x);
          if (p.show == 3) return float4(inside);
          float horizon = 0.12; float3 c;
          if (q.y < horizon) c = view(float2(q.x, horizon - q.y), t, float3(1.0, 0.93, 0.72));
          else {
            float d = q.y - horizon, z = 0.10 / (d + 0.02);
            float2 w = float2(q.x * z * 6.0, z * 7.0 + t * 0.5);
            float2 n = float2(vnoise(float3(w * float2(1.0, 2.2), t * 0.7)) - 0.5, fbm(float3(w * float2(1.6, 4.0), t), 3) - 0.5);
            float2 r = float2(q.x + n.x * 0.05 * (0.3 + d * 3.0), abs(d * 0.92 + n.y * 0.10 * (0.15 + d)));
            c = view(r, t, float3(1.55, 0.98, 0.66)) * float3(0.62, 0.55, 0.74) + float3(0.02, 0.02, 0.07);
            float glit = smoothstep(0.60, 0.80, vnoise(float3(w * float2(2.6, 5.0), t * 1.4)));
            c += float3(1.0, 0.62, 0.34) * glit * exp(-abs(q.x + 0.34) * (9.0 - d * 14.0)) * 0.9;
            c *= 1.0 - 0.45 * smoothstep(0.12, 0.40, d);
          }
          // The person, lit from the left by the sun and from the right by the neon.
          float3 cloth[6] = { float3(0.085, 0.055, 0.075), float3(0.55, 0.34, 0.28), float3(0.40, 0.25, 0.62), float3(0.33, 0.20, 0.53), float3(0.90, 0.90, 0.93), float3(0.93, 0.93, 0.96) };
          float e = 0.004; float2 g = float2(person(at + float2(e, 0), t).x - person(at - float2(e, 0), t).x, person(at + float2(0, e), t).x - person(at - float2(0, e), t).x) / (2.0 * e);
          float edge_ = smoothstep(-0.055, 0.0, man.x), fold = fbm(float2(at.x * 14.0 + q.y * 5.0, q.y * 11.0), 4);
          float3 b = cloth[int(man.y)] * (0.55 + 0.35 * fold + 0.25 * smoothstep(0.4, -0.2, q.y));
          if (int(man.y) == 0) b += 0.07 * fbm(float2(at.x * 120.0 + sin(q.y * 30.0), q.y * 9.0), 3);
          b += float3(1.0, 0.52, 0.28) * edge_ * edge_ * max(0.0, -g.x) * 1.05 + float3(0.95, 0.25, 0.75) * edge_ * edge_ * max(0.0, g.x) * 0.55 + float3(0.9, 0.5, 0.5) * edge_ * edge_ * max(0.0, -g.y) * 0.25;
          // A small patch on the back of the jacket: three lit dots.
          float2 z = at - float2(0.24, 0.40); float dots = min(min(length(z - float2(0.0, -0.030)), length(z - float2(-0.030, 0.022))), length(z - float2(0.030, 0.022))) - 0.0105;
          if (man.y == 2.0) b = mix(b, float3(0.93, 0.86, 1.0), smoothstep(aa, -aa, dots));
          if (p.night) { c = hueShift(c, -1.75) * float3(0.95, 1.03, 1.05); b = hueShift(b, -1.75) * float3(0.95, 1.03, 1.05); }
          if (p.show == 1) return float4(clamp(c, 0.0, 1.0), 1.0);
          if (p.show == 2) return float4(clamp(b, 0.0, 1.0) * inside, inside);
          return float4(clamp(mix(c, b, inside), 0.0, 1.0), 1.0);
        }
        """)
}
