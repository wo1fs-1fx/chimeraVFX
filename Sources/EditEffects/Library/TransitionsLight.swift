import EditCore

/// Transitions made of light: flashes, burns, leaks and flares that hide the cut.
enum TransitionsLight {
    static let all: [EffectDef] = [flashCut, filmBurnCut, lightLeakCut, lensFlareCut]

    private static let kit = TransitionKit.shader + """
    // Adds light to a picture, as it adds up in a camera: colors run into white. On clear parts it shines on what lies below (taken as a middling gray).
    static float4 lit(float4 c, float3 light) { float below = 0.35 * (1.0 - c.a); float3 b = toLinear(max(c.rgb, 0.0) + below); return float4(toGamma(b + light / (1.0 + max(b + light - 0.8, 0.0) * 0.35)) - below, c.a); }
    // Slow drifting noise in both directions, smooth enough for soft gradients.
    static float2 drift(float2 q, float t) { return float2(vnoise(q + float2(t, -0.6 * t)), vnoise(q + float2(31.7 - 0.7 * t, 9.2 + t))) * 2.0 - 1.0; }

    """

    static let flashCut = EffectDef(
        "flashCut", "Flash", .transition, kind: .transition,
        about: "A camera flash overexposes the picture to white and the next one appears as the light fades, for photos, beats and red-carpet moments.",
        tags: ["white", "camera", "photo", "strobe", "exposure", "paparazzi", "beat"],
        params: [
            .percent("strength", "Strength", 100, 0...200, "How bright it gets"),
            .color("color", "Color", "#FFFFFF", "The color of the light"),
            .percent("when", "Peak", 50, 5...95, "When the flash is brightest, which is also when the picture changes; 50 is on the cut"),
            .number("fade", "Fade", 2.2, 0.5...8, .none, "High values fade quickly at first and linger at the end", slider: 1...5),
            .percent("bloom", "Bloom", 80, 0...300, "Light that spills out of bright parts"),
            .px("radius", "Bloom Size", 90, 4...500, "How far the glow of bright parts reaches", slider: 10...250).when("bloom", over: 0),
        ],
        presets: [EffectPreset("Quick Pop", ["fade": 4, "strength": 80]), EffectPreset("Warm", ["color": "#FFD9A0", "bloom": 140]), EffectPreset("Dreamy", ["fade": 1.4, "bloom": 200, "radius": 180]), EffectPreset("Red Alert", ["color": "#FF2A2A", "bloom": 40])],
        passes: [.run("bright", scale: 0.25), .blur(scale: 0.25, linear: true) { $0["radius"] }, .run("effect")],
        poster: 0.62, length: 0.7, shader: kit + """
        // How much of the flash is there.
        static float flash(FX fx, P p) { float t = within(fx); return t < p.when ? pow(t / p.when, 3.0) : pow((1.0 - t) / (1.0 - p.when), p.fade); }
        static float4 now(FX fx, P p) { return within(fx) < p.when ? fx.from(fx.uv) : fx.to(fx.uv); }
        // Where a film begins or ends, the light comes and goes on the only picture there is.
        static float4 place(FX fx, P p) { return fx.hasFrom() && fx.hasTo() ? now(fx, p) : fx.from(fx.uv) + fx.to(fx.uv); }
        float4 bright(FX fx, P p) { float4 c = place(fx, p); return c * smoothstep(0.25, 0.9, luma(c.rgb)); }
        float4 effect(FX fx, P p) {
          float g = min(flash(fx, p) * p.strength, 1.6); float4 c = now(fx, p); if (g <= 0.0) return c;
          // Overexposure: highlights go first, dark parts last; a veil of light lies over everything.
          float3 color = toLinear(p.color.rgb), x = toLinear(plain(c)); x = x * mix(float3(1.0), color, min(g * 2.0, 1.0)) * exp2(5.5 * g) + color * pow(g, 1.7) * 1.1;
          float over_ = max(max3(x.r, x.g, x.b) - 1.0, 0.0); x = mix(x, max(color, 0.0) * max(max3(x.r, x.g, x.b), 1.0), over_ / (over_ + 2.5));
          float3 spill = toLinear(max(fx.prev(fx.uv).rgb, 0.0)) * color * p.bloom * g * 5.0;
          return float4(toGamma(min(x * place(fx, p).a + spill, 1.0)), c.a);
        }
        """)

    static let filmBurnCut = EffectDef(
        "filmBurnCut", "Film Burn Cut", .transition, kind: .transition,
        about: "Glowing orange light burns across the picture as at the end of a film reel, turns white, and clears up on the next shot.",
        tags: ["burn", "light leak", "reel", "super 8", "analog", "orange", "fire", "vintage"],
        params: [
            .percent("heat", "Heat", 100, 20...200, "How strongly it burns"),
            .color("color", "Color", "#FF6414", "The glow; it runs from a dark tone of this to white"),
            .angle("angle", "Comes From", 180, "The side it starts at: 0 right, 90 below, 180 left"),
            .px("size", "Size of Patches", 620, 60...3000, "Large patches are calm, small ones restless", slider: 150...1500),
            .percent("flicker", "Flicker", 45, 0...100, "The light jumps from frame to frame, as in a projector"),
            .seed(),
        ],
        presets: [EffectPreset("Slow Embers", ["heat": 70, "flicker": 15, "size": 1000]), EffectPreset("Blue Ice", ["color": "#2A7BFF"]), EffectPreset("Magenta Leak", ["color": "#FF2A8C", "size": 900, "angle": 0]), EffectPreset("Jumpy Reel", ["flicker": 100, "size": 380, "heat": 130])],
        poster: 0.4, length: 0.9, shader: kit + """
        float4 effect(FX fx, P p) {
          float t = within(fx), env = smoothstep(0.0, 0.5, t) * smoothstep(1.0, 0.5, t); float4 a = fx.from(fx.uv), b = fx.to(fx.uv); float turn_ = smoothstep(0.47, 0.53, t); float4 c = mix(a, b, turn_); if (env <= 0.0) return c;
          float2 d = float2(cos(p.angle), sin(p.angle)), q = (fx.pos - fx.size * 0.5) / p.size, push = drift(q * 0.9 + float(p.seed) * 3.7, fx.time * 0.8);
          // Large patches with finer, licking edges; the side it comes from is ahead.
          float ahead = dot((fx.uv - 0.5) * fx.size, d) / dot(abs(d), fx.size), big = fbm(q + push * 0.6 + float2(fx.time * 0.5, float(p.seed) * 7.3), 3), fine = fbm(q * 3.2 + push * 1.8 - float2(fx.time * 1.6, 4.0), 3);
          float jump = p.flicker * (hash11(floor(fx.time * 24.0) + float(p.seed) * 11.0) - 0.5) * 0.7 * env, hot = env * 2.0 - 1.0 + jump + (big - 0.5) * 2.6 + (fine - 0.5) * 0.7 + ahead * 2.6 * (1.0 - env) + (p.heat - 1.0) * env;
          // From nothing through a deep glow and the color itself to white.
          float3 mid = toLinear(p.color.rgb), deep = mid * mid * 0.4 + mid * 0.04, gold = pow(max(mid, 1e-3), float3(0.3)) * 1.5;
          float3 glow = mix(float3(0.0), deep, smoothstep(-0.5, 0.0, hot)); glow = mix(glow, mid * 1.2, smoothstep(-0.05, 0.4, hot)); glow = mix(glow, gold, smoothstep(0.35, 0.95, hot)); glow = mix(glow, float3(2.6), smoothstep(0.85, 1.7, hot));
          // The light first adds to the picture, then replaces it: that is where the cut is.
          glow *= smoothstep(0.0, 0.12, env); c.rgb *= 1.0 + 0.9 * smoothstep(-0.2, 0.8, hot) * env;
          float place = covered(fx, a.a, b.a, turn_); float4 r = lit(c, glow * place); r.rgb = mix(r.rgb, toGamma(min(glow, 1.0)) * place, smoothstep(0.72, 0.96, env)); return r;
        }
        """)

    static let lightLeakCut = EffectDef(
        "lightLeakCut", "Light Leak Cut", .transition, kind: .transition,
        about: "Soft, warm light spills in from the side and drifts across the frame while one picture dissolves into the next, dreamy for weddings, travel and memories.",
        tags: ["leak", "soft", "warm", "wedding", "dream", "glow", "analog", "sun"],
        params: [
            .percent("light", "Light", 100, 0...250, "How bright the leak gets"),
            .color("first", "First Color", "#FF7A2E", "Every patch of light is a mixture of the two"),
            .color("second", "Second Color", "#FF3D7F", "Every patch of light is a mixture of the two"),
            .angle("angle", "Direction", 20, "Which way the light drifts"),
            .percent("size", "Softness", 100, 30...300, "Large values make wide, foggy light"),
            .percent("lead", "Light Leads", 60, 0...100, "How much the picture changes where the light passes, instead of everywhere at once"),
            .seed(),
        ],
        presets: [EffectPreset("Golden Hour", ["first": "#FFB23E", "second": "#FF6A2A", "light": 130]), EffectPreset("Cool Haze", ["first": "#3EA8FF", "second": "#9A5BFF", "angle": 160]), EffectPreset("Thin Streaks", ["size": 45, "light": 160]), EffectPreset("Subtle", ["light": 45])],
        length: 1, shader: kit + """
        float4 effect(FX fx, P p) {
          float t = within(fx), env = smoothstep(0.0, 0.45, t) * smoothstep(1.0, 0.55, t); float2 q = turn(fx.centered(), -p.angle), wide = 0.5 * abs(float2(cos(p.angle), sin(p.angle))) * float2(fx.aspect, 1.0); float half_ = wide.x + wide.y;
          // Wide clouds of light and one narrow beam cross the frame at their own speed. Slow noise bends their edges.
          float3 light = 0.0; float all = 0.0; q += drift(q * 1.1 + float(p.seed) * 5.0, fx.time * 0.4) * 0.16;
          for (int i = 0; i < 5; i++) {
            float3 h = hash31(float(i) * 7.3 + float(p.seed) * 3.1 + 0.7), g = hash31(float(i) * 3.9 + float(p.seed) * 5.3 + 9.0); bool beam = i == 4;
            float2 size = beam ? float2(0.10 + 0.08 * h.y, 1.1) : float2(0.28 + 0.34 * h.y, 0.55 + 0.5 * g.x); size.x *= p.size; size.y *= mix(1.0, p.size, 0.5);
            float at = mix(-half_ - size.x * 0.5, half_ + size.x * 0.5, t * (0.8 + 0.4 * h.x) + (h.z - 0.5) * 0.5); float2 b = turn(q - float2(at, (g.y - 0.5) * 0.9), (g.z - 0.5) * 0.9) / size; float k = exp(-dot(b, b) * 1.4) * (beam ? 0.8 : 1.0);
            light += toLinear(mixColor(p.first.rgb, p.second.rgb, h.x)) * k * 0.95 + float3(1.0, 0.86, 0.7) * k * k * k * 0.42; all += k;
          }
          float dust = 0.8 + 0.4 * fbm(q * 1.8 + float(p.seed) * 2.0, 3), turn_ = smoothstep(0.0, 1.0, (t - 0.5) * 2.4 + 0.5 + (min(all, 1.6) - 0.8) * 0.6 * p.lead * env); if (t <= 0.0 || t >= 1.0) turn_ = t;
          float4 a = fx.from(fx.uv), b = fx.to(fx.uv), c = mix(a, b, turn_); c.rgb *= 1.0 + 0.35 * env * min(p.light, 1.0); return lit(c, light * dust * p.light * env * 1.15 * covered(fx, a.a, b.a, turn_));
        }
        """)

    static let lensFlareCut = EffectDef(
        "lensFlareCut", "Flare Sweep", .transition, kind: .transition,
        about: "A bright light with a long horizontal streak sweeps across the lens and leaves the next picture behind it, for titles, trailers and sport.",
        tags: ["lens flare", "anamorphic", "sweep", "light", "trailer", "shine", "sci-fi"],
        params: [
            .percent("light", "Brightness", 100, 0...300, "How strong the flare is"),
            .color("color", "Color", "#7FB4FF", "The streak and the glow; the middle is nearly white"),
            TransitionKit.direction(0),
            .percent("height", "Path", 0, -100...100, "Moves the light's path off the middle"),
            .percent("streak", "Streak", 100, 0...300, "Length and strength of the horizontal line"),
            .percent("ghosts", "Reflections", 70, 0...200, "Colored discs that move against the light"),
            .px("softness", "Edge Softness", 160, 2...1500, "Width of the blend between the pictures behind the light", slider: 10...600),
        ],
        presets: [EffectPreset("Sunrise", ["color": "#FFB057", "height": -30, "ghosts": 120]), EffectPreset("Thin Blue Line", ["streak": 240, "ghosts": 0, "light": 80]), EffectPreset("Back Again", ["angle": 180, "color": "#C79BFF"]), EffectPreset("Rising", ["angle": -90, "color": "#9CFFE0"])],
        length: 0.8, shader: kit + """
        float4 effect(FX fx, P p) {
          float t = within(fx), env = smoothstep(0.0, 0.16, t) * smoothstep(1.0, 0.84, t), soft = p.softness / fx.size.y; float2 q = fx.centered(), d = float2(cos(p.angle), sin(p.angle)), half_ = float2(fx.aspect, 1.0) * 0.5;
          float wide = dot(abs(d), half_) + soft + 0.02, s = mix(-wide, wide, t), x = dot(q, d) - s; float4 c = mix(fx.from(fx.uv), fx.to(fx.uv), smoothstep(soft, -soft, x));
          if (env <= 0.0) return c;
          float2 n = float2(-d.y, d.x), at = d * s * 0.94 + n * p.height * dot(abs(n), half_), v = q - at; float r = length(v), a = atan2(v.y, v.x); float3 tint = toLinear(p.color.rgb), white = mix(tint, float3(1.0), 0.75);
          // The light itself, its rays, and a curtain of light along the edge between the pictures.
          float3 light = white * (2.6 * exp(-r * r * 260.0) + 0.75 * exp(-r * 11.0)) + tint * (0.55 * exp(-r * 3.6) + 0.10 * exp(-r * 1.3));
          float rays = pow(0.5 + 0.5 * cos(a * 6.0 + 0.6), 30.0) * (0.6 + 0.4 * cos(a * 5.0 + 1.0)) + 0.5 * pow(0.5 + 0.5 * cos(a * 17.0 + 2.1), 14.0) * (0.5 + 0.5 * cos(a * 7.0 + 4.0)); light += white * rays * 0.4 * exp(-r * 6.0) * smoothstep(0.0, 0.05, r);
          light += tint * 0.42 * exp(-x * x / (soft * soft * 0.5 + 0.0009)) * exp(-abs(dot(v, n)) * 1.3);
          // The streak lies level, whatever way the light goes.
          float far = abs(v.x) / max(p.streak, 0.3); light += p.streak * (white * 2.2 * exp(-abs(v.y) * 210.0) * exp(-far * 1.7) + tint * 1.3 * exp(-abs(v.y) * 48.0) * exp(-far * 1.1) + tint * 0.22 * exp(-abs(v.y) * 11.0) * exp(-far * 1.6));
          // Reflections between the lenses: on the line through the middle, on the other side of it.
          const float4 ghost[6] = { float4(0.42, 0.045, 0.6, 0.0), float4(0.74, 0.085, 0.35, 0.33), float4(1.12, 0.14, 0.22, 0.62), float4(1.55, 0.06, 0.6, 0.12), float4(-0.45, 0.028, 0.8, 0.5), float4(2.05, 0.24, 0.16, 0.8) };
          for (int i = 0; i < 6; i++) {
            float4 g = ghost[i]; float2 w = q + at * g.x; float k = length(w) / g.y, disc = smoothstep(1.0, 0.94, k) * (0.25 + 0.75 * k * k), rim = exp(-pow((k - 0.98) * 14.0, 2.0));
            light += mix(tint, rainbow(g.w + k * 0.12), 0.65) * (disc * 0.55 + rim * 0.4) * g.z * p.ghosts;
          }
          float ring = exp(-pow((r - 0.36) * 26.0, 2.0)); light += rainbow((r - 0.36) * 7.0 + 0.55) * ring * 0.07 * p.ghosts;
          return lit(c, light * env * p.light);
        }
        """)
}
