import EditCore

/// Light that comes and goes.
enum LightFlash {
    static let flicker = EffectDef(
        "flicker", "Flicker", .light,
        about: "The scene is lit by a light that won't stay steady: a lamp with a loose contact, a candle, a failing tube, a broken neon sign or a television.",
        tags: ["lamp", "candle", "fluorescent", "neon", "horror", "bulb", "fire", "tv", "blink", "electric", "spooky", "broken light", "haunted", "power cut", "candlelight", "scary", "flickering"],
        params: [
            .percent("amount", "Amount", 90, 0...100, "How dark it gets when the light fails"),
            .choice("type", "Light", "lamp", [("lamp", "Lamp"), ("candle", "Candle"), ("tube", "Fluorescent Tube"), ("neon", "Broken Neon"), ("tv", "Television")], "What kind of light it is"),
            .number("speed", "Speed", 1, 0...10, .times, "How restless the light is. Fast flicker can trigger seizures in people with photosensitive epilepsy", slider: 0...4),
            .percent("tint", "Light Color", 60, 0...100, "How much the light colors the scene"),
            .color("color", "Neon Color", "#FF2E63", "The color of the sign").when("type", "neon"),
            .percent("falloff", "Falloff", 50, 0...100, "How dark it gets away from the light"),
            .spot("position", "Position", 50, 42, "Where the light is"),
            .seed(),
        ],
        presets: [
            EffectPreset("Candlelight", ["type": "candle", "falloff": 75, "tint": 85]),
            EffectPreset("Horror Hallway", ["type": "tube", "amount": 97, "speed": 1.5, "falloff": 60, "seed": 3]),
            EffectPreset("Motel Sign", ["type": "neon", "tint": 90, "amount": 85, "seed": 4]),
            EffectPreset("Late Night TV", ["type": "tv", "tint": 80, "falloff": 65, "amount": 80]),
        ],
        animated: true,
        stage: .moments,
        shader: LightKit.light + """
        static float wave(float x, float s) { return vnoise(float2(x, s)); }
        static float jump(float x, float s) { return hash12(float2(floor(x), s)); }
        // A contact that is fine most of the time and sometimes crackles.
        static float contact(float t, float s) { return wave(t * 1.1, s) > 0.60 ? step(0.45, jump(t * 15.0, s + 3.0)) : 1.0; }
        float4 effect(FX fx, P p) {
          float t = fx.time * p.speed, s = float(p.seed) * 7.7 + fract(fx.seed) * 50.0, on = 1.0; float2 q = fx.centered(p.position); float3 light = 1.0;
          if (p.type == 0) {
            // A glowing wire cools down slowly and turns orange while it does.
            on = 0.0; for (int i = 0; i < 8; i++) on += contact(t - float(i) * 0.018, s) * exp(-float(i) * 0.35); on /= 3.18;
            on *= 0.94 + 0.06 * wave(t * 9.0, s); light = float3(1.0, 0.80, 0.52) * pow(float3(1.0, 0.55, 0.22), 1.3 * (1.0 - on));
          } else if (p.type == 1) {
            float draft = smoothstep(0.62, 0.85, wave(t * 0.7, s + 9.0));
            on = 0.52 + 0.66 * (wave(t * 3.1, s) * 0.5 + wave(t * 8.3, s + 1.0) * 0.32 + wave(t * 19.0, s + 2.0) * 0.18);
            on -= draft * (0.10 + 0.45 * wave(t * 11.0, s + 5.0));
            q += (float2(wave(t * 2.3, s + 6.0), wave(t * 2.9, s + 7.0)) - 0.5) * 0.16;
            light = float3(1.0, 0.56, 0.21) * pow(float3(1.0, 0.75, 0.5), 1.2 * (1.0 - on)) * 1.5;
          } else if (p.type == 2) {
            // The gas fails to light: hard blinks over a weak glow at the ends of the tube.
            float weak = step(0.58, wave(t * 1.1, s)); on = mix(1.0, step(0.55, jump(t * 19.0, s)) * (0.55 + 0.45 * jump(t * 38.0, s + 1.0)), weak);
            on *= 0.96 + 0.04 * step(0.5, fract(fx.time * 12.0)); light = mix(float3(0.62, 0.58, 1.0), float3(0.80, 1.0, 0.88), on);
          } else if (p.type == 3) {
            float w = min(wave(t * 1.3, s), wave(t * 2.1, s + 11.0) + 0.10), sputter = 1.0 - smoothstep(0.05, 0.08, abs(w - 0.42));
            on = mix(smoothstep(0.41, 0.43, w), step(0.45, jump(t * 24.0, s + 4.0)), sputter);
            on *= 0.90 + 0.10 * jump(t * 30.0, s + 2.0); light = toLinear(p.color.rgb) * 1.5 + 0.08;
          } else {
            // Every cut in the film on the screen changes how bright and how blue the room is.
            float cut = t * 1.4 + 2.0 * wave(t * 0.8, s), level = jump(cut, s); on = 0.10 + 1.35 * level * level + 0.20 * (wave(t * 6.0, s + 8.0) - 0.5);
            light = mix(float3(0.42, 0.62, 1.25), mix(float3(0.85, 0.90, 1.05), float3(1.05, 0.70, 0.85), jump(cut, s + 5.0)), 0.55 * jump(cut, s + 6.0));
          }
          float d = dot(q, q), near = mix(1.0, 1.75 / (1.0 + 7.5 * d), p.falloff);
          float4 c = fx.src(); float3 v = toLinear(plain(c)), k = mix(float3(1.0), light, p.tint) * near * on * 1.12;
          // What is left without the light is a dim, bluish night.
          return premul(toGamma(expose(v, mix(float3(1.0), k + float3(0.018, 0.026, 0.045), p.amount))), c.a);
        }
        """)

    static let strobe = EffectDef(
        "strobe", "Strobe", .light,
        about: "Hard, regular flashes as in a club, or the red and blue ones of a police car; fast flashing can harm people with photosensitive epilepsy, so warn your viewers.",
        tags: ["flash", "club", "party", "blink", "rave", "techno", "stutter", "concert", "blackout", "police", "siren", "emergency", "strobe light", "disco", "lights"],
        params: [
            .percent("amount", "Amount", 100, 0...100, "How strong the flashes are"),
            .choice("mode", "Flash", "dark", [("dark", "Dark in Between"), ("color", "Color"), ("bright", "Overexposed"), ("negative", "Negative"), ("police", "Police Car")], "What the flashes look like"),
            .number("rate", "Rate", 3, 0.1...30, .none, "Flashes per second. More than 3 can trigger seizures in people with photosensitive epilepsy", slider: 0.5...15),
            .percent("share", "On Time", 40, 1...99, "How much of the time the flash is on"),
            .color("color", "Color", "#FFFFFF", "The color of the flash").when("mode", "dark", "color"),
            .percent("soft", "Soft Flashes", 0, 0...100, "From hard switching to a gentle pulse"),
            .percent("random", "Irregular", 0, 0...100, "Skips and shifts flashes at random"),
        ],
        presets: [
            EffectPreset("Club", ["mode": "dark", "rate": 8, "share": 35]),
            EffectPreset("White Flashes", ["mode": "color", "rate": 4, "share": 25, "soft": 30, "amount": 88]),
            EffectPreset("Slow Pulse", ["rate": 1, "share": 60, "soft": 100, "amount": 80]),
            EffectPreset("Lightning", ["mode": "bright", "rate": 5, "share": 20, "random": 100, "soft": 40]),
            EffectPreset("Negative Hits", ["mode": "negative", "rate": 3, "share": 30, "random": 40]),
            EffectPreset("Police Lights", ["mode": "police", "rate": 3, "share": 70, "soft": 30, "amount": 90]),
        ],
        animated: true,
        stage: .moments,
        shader: LightKit.light + """
        float4 effect(FX fx, P p) {
          // A flash lasts at least one frame, or fast ones would fall between two frames.
          float share = clamp(p.rate / max(fx.fps, 1.0), min(p.share, 0.99), 0.99), x = fx.time * p.rate + 0.5 * share, i = floor(x);
          float at = fract(x) - hash12(float2(i, fx.seed)) * p.random * (1.0 - share), ramp = max(p.soft * share * 0.5, 1e-4);
          float on = smoothstep(-1e-4, ramp, at) * (1.0 - smoothstep(share - ramp, share, at)) * step(p.random * 0.6, hash12(float2(i + 0.5, fx.seed + 3.0)) + 1e-3);
          float4 c = fx.src(); float3 g = plain(c), v = toLinear(g);
          if (p.mode == 0) { // a harsh lamp in a dark room: bright, hard and a little pale
            float3 lamp = toLinear(p.color.rgb), lit = expose(mix(float3(luma(v)), v, 0.85), lamp * 2.3 / max(glare(lamp), 0.3)) + 0.02 * lamp;
            return premul(toGamma(mix(v, mix(v * 0.012, lit, on), p.amount)), c.a);
          }
          if (p.mode == 1) return premul(mix(g, max(p.color.rgb, 0.0), on * p.amount * p.color.a), c.a);
          if (p.mode == 2) return premul(toGamma(expose(v, 1.0 + 9.0 * on * p.amount) + 0.10 * on * p.amount * (1.0 - v)), c.a);
          if (p.mode == 3) return premul(mix(g, 1.0 - g, on * p.amount), c.a);
          // Red from the left and blue from the right take turns, and each of them blinks twice.
          float side = fract(i * 0.5) * 2.0, far = side < 0.5 ? fx.uv.x : 1.0 - fx.uv.x; on *= mix(1.0, 0.15, smoothstep(0.16, 0.06, abs(at / share - 0.5)));
          float3 lamp = side < 0.5 ? float3(1.0, 0.008, 0.02) : float3(0.01, 0.07, 1.0), light = lamp * exp(-1.7 * far) * on * 9.0 * p.amount * (0.6 * luma(v) + 0.4 * v + 0.025);
          v *= mix(1.0, 0.45, p.amount); return premul(toGamma(v + (1.0 - v) * (1.0 - exp(-light))), c.a);
        }
        """)

    static let beatFlash = EffectDef(
        "beatFlash", "Beat Flash", .light,
        about: "The picture lights up on every beat marker of the timeline and fades until the next one; without beat markers nothing happens.",
        tags: ["music", "rhythm", "pulse", "kick", "bpm", "flash", "zoom", "drop", "edit", "beat sync", "on beat", "flashing", "audio", "sync"],
        params: [
            .percent("amount", "Amount", 100, 0...300, "How strong the flash is"),
            .choice("style", "Style", "bright", [("bright", "Brighter"), ("white", "White"), ("color", "Color"), ("rays", "Zoom Glow")], "What happens on the beat"),
            .number("decay", "Fade Time", 0.45, 0.02...5, .seconds, "How long the flash takes to fade", slider: 0.05...2),
            .color("color", "Color", "#FF3DBB", "The color of the flash").when("style", "color"),
            .percent("punch", "Punch", 4, 0...50, "The picture jumps closer on the beat"),
            .spot("center", "Center", 50, 50, "Where the picture jumps to and where the glow comes from"),
        ],
        presets: [
            EffectPreset("White Hit", ["style": "white", "decay": 0.3, "punch": 0]),
            EffectPreset("Pink Pulse", ["style": "color", "decay": 0.6, "amount": 90]),
            EffectPreset("Zoom Glow", ["style": "rays", "punch": 9, "decay": 0.5, "amount": 130]),
            EffectPreset("Subtle Breath", ["amount": 35, "punch": 2, "decay": 0.8]),
        ],
        passes: [.run("bright", scale: 0.5), .run("steps", scale: 0.5), .run("fill", scale: 0.5), .blur(scale: 0.25, input: 0) { _ in 130 }, .run("effect")],
        animated: true, margin: { 150 + $0["punch"] * 12 },
        stage: .moments,
        follows: { _ in [.beats] },
        shader: LightKit.light + """
        constant int LONG = 40;
        // 1 on the beat, then fading. Without beat markers it stays 0.
        static float hit(FX fx, P p) { return exp(-4.6 * fx.beat / max(p.decay, 0.01)); }
        static float2 closer(FX fx, P p, float2 uv) { return (uv - p.center) / (1.0 + p.punch * hit(fx, p)) + p.center; }
        float4 bright(FX fx, P p) { return asLight(fx.src(closer(fx, p, fx.uv)), p.style == 3 ? 9.0 : 4.0); }
        // Zoom glow: the picture rushes outwards and its bright parts leave streaks, which pull back while the beat fades.
        // Long steps first, then the gaps between them.
        static float2 way(FX fx, P p, float t) { return (fx.uv - p.center) * exp(-t * min(hit(fx, p) * p.amount, 1.4)) + p.center; }
        float4 steps(FX fx, P p) {
          if (p.style != 3) return 0.0;
          float4 c = 0.0; float n = 0.0;
          for (int i = 0; i < LONG; i++) {
            float t = (float(i) + 0.5) / float(LONG) * 1.3 - 0.3, w = t > 0.0 ? (1.0 - t) * exp(-1.6 * t) : 1.0 + t / 0.3;
            c += around(fx, way(fx, p, t)) * w; n += w;
          }
          return c / n;
        }
        float4 fill(FX fx, P p) {
          float4 c = 0.0;
          for (int i = -5; i <= 5; i++) { float x = float(i) / 6.0; c += around(fx, way(fx, p, x * 1.3 / float(LONG))) * (1.0 - abs(x)); }
          return c / 6.0;
        }
        float4 effect(FX fx, P p) {
          float e = hit(fx, p), k = e * p.amount; float4 c = fx.src(closer(fx, p, fx.uv)); if (k < 0.002) return c;
          float3 v = toLinear(plain(c)), soft = fx.pass(3, fx.uv).rgb * room(fx);
          if (p.style == 0) return addLight(premul(toGamma(expose(v, 1.0 + 2.4 * k)), c.a), soft * 0.45 * k);
          // White burns out the bright parts first, as when a camera flash hits.
          if (p.style == 1) return premul(toGamma(mix(expose(v, 1.0 + 7.0 * k), float3(1.0), saturate(k * k * 0.92))), c.a);
          float3 tint = toLinear(p.color.rgb);
          if (p.style == 2) { // a colored lamp: it lights what is there and leaves a little of itself in the shadows
            float3 lamp = tint / max(glare(tint), 0.25); v = mix(v, luma(v) * (0.25 + lamp), 0.5 * saturate(k));
            return addLight(lightOn(premul(toGamma(expose(v, 1.0 + 2.6 * lamp * k)), c.a), lamp * 0.05 * k), lamp * soft * 0.5 * k);
          }
          c = mix(c, asPicture(fx.pass(2, fx.uv)) * room(fx), 0.85 * saturate(k));
          return addLight(premul(toGamma(expose(toLinear(plain(c)), 1.0 + 0.6 * k)), c.a), soft * 0.35 * k);
        }
        """)
}
