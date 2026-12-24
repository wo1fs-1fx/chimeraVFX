import EditCore

extension RetroEffects {
    /// A picture tube: beams draw lines of light that get wider as they get brighter, a mask splits them into red, green and blue phosphor,
    /// and thick curved glass spreads the light. Lines and mask keep the picture's brightness and fade out where pixels can't show them.
    static let crt = EffectDef(
        "crt", "CRT Screen", .retro,
        about: "Shows the picture on an old tube screen, with glowing scan lines, a phosphor mask and curved glass.",
        tags: ["tv", "television", "monitor", "scanlines", "arcade", "phosphor", "tube", "retro", "80s", "90s", "game", "curved", "old tv", "lines", "scan lines", "computer monitor", "video game", "retro tv", "1980s"],
        params: [
            .percent("scanlines", "Scan Lines", 70, 0...100, "How dark it gets between the lines the beam draws"),
            .integer("lines", "Line Count", 240, 40...1080, "240 is a television or an arcade game, 480 and more a monitor, 80 a close-up"),
            .choice("type", "Tube", "slot", [("slot", "Slot Mask"), ("grille", "Aperture Grille"), ("dots", "Dot Mask"), ("green", "Green Phosphor"), ("amber", "Amber Phosphor"), ("white", "White Phosphor")],
                    "How red, green and blue are laid out, or a tube with a single color"),
            .percent("mask", "Mask", 60, 0...100, "How clearly the phosphor pattern shows").when("type", "slot", "grille", "dots"),
            .percent("glow", "Glow", 50, 0...200, "Light that spreads in the glass"),
            .percent("curve", "Curvature", 45, 0...100, "Bulging glass with round corners; 0 is flat and fills the frame"),
            .percent("fringes", "Color Fringes", 35, 0...200, "Red and blue drift apart towards the corners, like a tube that needs adjusting")
                .when("type", "slot", "grille", "dots"),
            .percent("flicker", "Flicker", 25, 0...100, "An unsteady picture with a soft band that rolls through it"),
            .percent("reflection", "Reflection", 25, 0...100, "A window mirrored in the glass"),
        ],
        presets: [
            EffectPreset("Living Room TV", ["scanlines": 60, "lines": 240, "type": "slot", "mask": 70, "glow": 70, "curve": 80, "fringes": 55, "flicker": 30, "reflection": 70]),
            EffectPreset("Arcade", ["scanlines": 95, "lines": 240, "type": "slot", "mask": 75, "glow": 120, "curve": 25, "fringes": 20, "flicker": 10, "reflection": 10]),
            EffectPreset("Studio Monitor", ["scanlines": 80, "lines": 480, "type": "grille", "mask": 60, "glow": 25, "curve": 8, "fringes": 5, "flicker": 5, "reflection": 0]),
            EffectPreset("Computer Monitor", ["scanlines": 45, "lines": 400, "type": "dots", "mask": 60, "glow": 35, "curve": 35, "fringes": 25, "flicker": 15, "reflection": 35]),
            EffectPreset("Worn Out", ["scanlines": 65, "lines": 240, "type": "slot", "mask": 60, "glow": 150, "curve": 70, "fringes": 180, "flicker": 85, "reflection": 30]),
            EffectPreset("Extreme Close-up", ["scanlines": 90, "lines": 72, "type": "slot", "mask": 100, "glow": 60, "curve": 0, "fringes": 15, "flicker": 10, "reflection": 0]),
            EffectPreset("Green Monitor", ["type": "green", "scanlines": 85, "lines": 300, "glow": 110, "curve": 45, "flicker": 20, "reflection": 35]),
            EffectPreset("Amber Monitor", ["type": "amber", "scanlines": 85, "lines": 300, "glow": 110, "curve": 45, "flicker": 20, "reflection": 35]),
        ],
        passes: [.run("signal"), .blur(scale: 0.5, input: 0) { 5 + $0["glow"] * 0.10 }, .blur(scale: 0.25, input: 0) { 40 + $0["glow"] * 0.5 }, .run("tube")],
        animated: true,
        margin: { 10 + ($0["glow"] > 0 ? 60 + $0["glow"] * 0.8 : 0) },
        // Small pictures can't show 240 lines.
        showcase: ["lines": 66, "scanlines": 95, "mask": 85, "glow": 75, "curve": 65, "reflection": 45],
        shader: """
        // Linear light, as sharp along a line as such a line can be, and averaged over its height.
        float4 signal(FX fx, P p) {
          float pitch = 1080.0 / float(p.lines) * fx.px; float2 s = float2(0.32, 0.30) * pitch / fx.size; float4 c = 0.0; float n = 0.0;
          for (int y = -1; y <= 1; y++) for (int x = -2; x <= 2; x++) { float w = exp(-0.5 * float(x * x)); c += toLinear(fx.src(fx.uv + float2(x, y) * s)) * w; n += w; }
          return c / n;
        }
        // Stripes with an average of 1 and soft edges, blurred by the size of a pixel (`fine`: pixels per stripe period), so they can't shimmer.
        static float stripe(float phase, float fine) {
          float c = cos(phase * TAU), q = exp(-6.0 / (fine * fine)); // a Gaussian of 0.55 pixels
          return 1.0 + 1.5 * q * c + 0.6 * pow(q, 4.0) * (2.0 * c * c - 1.0);
        }
        static float3 phosphor(int type, float2 at, float fine) { // at: in triads
          float3 rgb = float3(0.5, 1.5, 2.5) / 3.0;
          if (type == 1) { float x = at.x; return float3(stripe(x - rgb.x, fine), stripe(x - rgb.y, fine), stripe(x - rgb.z, fine)); }
          if (type == 2) { // dots: every other row is shifted by half a triad
            float y = at.y / 0.577, x = at.x + 0.5 * fmod(abs(floor(y)), 2.0), row = 1.0 - 0.75 * exp(-6.0 / (fine * fine * 0.333)) * cos(y * TAU);
            return float3(stripe(x - rgb.x, fine), stripe(x - rgb.y, fine), stripe(x - rgb.z, fine)) * row;
          }
          // slots: stripes with gaps, staggered from column to column
          float y = at.y * 0.5 + 0.5 * fmod(abs(floor(at.x)), 2.0), q = exp(-6.0 / (fine * fine * 4.0)), c = cos(y * TAU);
          return float3(stripe(at.x - rgb.x, fine), stripe(at.x - rgb.y, fine), stripe(at.x - rgb.z, fine)) * (1.0 - 0.52 * q * c - 0.22 * q * (2.0 * c * c - 1.0));
        }
        float4 tube(FX fx, P p) {
          float high = fx.size.y / fx.px, bend = p.curve, t = fx.time;
          float2 half_ = float2(fx.aspect, 1.0) * 0.5, n = fx.centered() / half_; float r2 = dot(n, n) * 0.5;
          n *= 1.0 + bend * float2(0.055, 0.075) * n.yx * n.yx; // bulging glass
          float2 q = n * half_, uv = n * 0.5 + 0.5; float corner = (0.015 + 0.085 * bend) * step(0.001, bend), d = sdBox(q, half_, corner);

          float count = high * float(p.lines) / 1080.0, per = fwidth(uv.y * count), depth = p.scanlines * smoothstep(0.72, 0.42, per);
          float2 beam = mix(float2(0.26, 0.48), float2(0.15, 0.31), p.scanlines); bool mono = p.type > 2; float3 gray = float3(0.25, 0.65, 0.10), tint = 1.0;
          if (mono) tint = p.type == 3 ? float3(0.13, 1.15, 0.27) : (p.type == 4 ? float3(1.20, 0.56, 0.05) : float3(0.98, 1.08, 1.20));
          // Red and blue land beside green, most of all in the corners.
          float2 apart = p.fringes * fx.unit() * (float2(0.6, -0.3) + 4.0 * n * abs(n) * float2(1.0, 0.6));
          float3 light; float alpha = 0.0;
          for (int c = 0; c < 3; c++) {
            float2 at = uv + (mono ? 0.0 : float(1 - c)) * apart; float y = at.y * count, v = 0.0;
            for (int k = -1; k <= 1; k++) {
              float row = floor(y) + float(k) + 0.5; float4 s = fx.pass(0, float2(at.x, row / count)); float i = mono ? dot(s.rgb, gray) : s[c];
              // The beam gets wider with its strength; the energy stays the same.
              float w = mix(beam.x, beam.y, sqrt(saturate(i))), e = y - row; w = sqrt(w * w + 0.25 * per * per);
              v += i * exp(-0.5 * e * e / (w * w)) / (w * 2.5066);
            }
            float4 s = fx.pass(0, at); light[c] = mix(mono ? dot(s.rgb, gray) : s[c], v, depth); alpha = max(alpha, s.a);
          }
          if (!mono) {
            float triad = 1080.0 / float(p.lines) * fx.px, fine = triad / max(fwidth(uv.x * fx.size.x), 0.001);
            float3 m = phosphor(p.type, float2((uv.x - 0.5) * fx.size.x / triad, uv.y * count), fine);
            // The brightest parts fill in, so nothing gets darker.
            float3 room = clamp((1.0 / max(light, 1e-3) - 1.0) / 2.0, 0.22, 1.0);
            light *= mix(1.0, m, room * p.mask * smoothstep(1.8, 3.4, fine));
          }
          // Light that wanders in the glass, close by and far.
          float4 near = fx.pass(1, uv), far = fx.pass(2, uv), inner = fx.pass(2, clamp(uv, 0.07, 0.93));
          if (mono) { near.rgb = dot(near.rgb, gray); far.rgb = dot(far.rgb, gray); inner.rgb = dot(inner.rgb, gray); }
          float3 glow = (near.rgb * 0.22 + far.rgb * float3(0.20, 0.17, 0.16)) * p.glow;
          // A badly adjusted tube also mixes up its colors in places; an unsteady supply makes it flicker, and filming it shows a rolling band.
          float3 all = tint * (1.0 + (mono ? 0.0 : max(0.0, p.fringes - 0.6) * 0.75 * saturate(r2 * 2.0)) * (float3(vnoise(n * 1.3 + 3.1), vnoise(n * 1.3 + 17.7), vnoise(n * 1.3 + 41.9)) - 0.5));
          float beat = 0.55 * (hash11(floor(t * 24.0)) - 0.5) + 0.35 * sin(t * 47.0), roll = fract(uv.y * 0.8 + t * 0.21);
          all *= 1.0 + p.flicker * (0.10 * beat + 0.30 * (smoothstep(0.0, 0.35, roll) * smoothstep(0.75, 0.35, roll) - 0.35));
          all *= mix(1.0, 1.0 - 0.55 * r2 * r2, saturate(bend * 1.6));
          light *= all * (1.0 - 0.16 * min(p.glow, 1.0)); glow *= all;

          // Glass: a tall window somewhere in the room, bent by the bulge. Only on a whole picture, not on letters.
          float solid = smoothstep(0.5, 0.85, inner.a);
          float2 g = (q - float2(-0.33 * fx.aspect, -0.20)) * (1.0 + 1.3 * dot(q, q)); g.x += g.y * 0.22;
          float bars = smoothstep(0.0, 0.016, abs(g.x)) * smoothstep(0.0, 0.016, abs(abs(g.y) - 0.055));
          float pane = smoothstep(0.022, -0.022, sdBox(g, float2(0.082, 0.165), 0.02)) * (0.4 + 0.6 * bars) * smoothstep(0.24, -0.20, g.y);
          float sheen = exp(-3.0 * length(q - float2(-0.35 * fx.aspect, -0.45)));
          float3 window = (pane * float3(0.110, 0.132, 0.156) + sheen * float3(0.040, 0.044, 0.056) + 0.005) * p.reflection * solid;

          float3 halo = toGamma(glow), o = toGamma(light / max(alpha, 1e-3) + glow + window) * alpha + halo * (1.0 - alpha);
          float a = saturate(mix(max3(halo.r, halo.g, halo.b), 1.0, alpha));
          if (bend > 0.0) { // the dark frame around the tube, lit a little by the picture
            float3 rim = toGamma(inner.rgb * tint * 0.10 * exp(-max(d, 0.0) * 34.0) * smoothstep(0.0, 0.006, d) + 0.0012);
            float frame = (1.0 - edge(d * fx.size.y)) * solid;
            o = mix(o * mix(1.0, smoothstep(0.002, -0.014, d), solid), rim, frame); a = mix(a, 1.0, frame);
          }
          return float4(o, a) * mix(1.0, fx.inside(fx.uv), solid);
        }
        """)
}
