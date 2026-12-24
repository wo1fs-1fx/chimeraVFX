import EditCore

/// Light for titles and cutouts: it follows their shape.
enum LightEdge {
    static let lightSweep = EffectDef(
        "lightSweep", "Light Sweep", .light,
        about: "A band of light glides across a title or picture and makes it flash up, like polished metal or glass.",
        tags: ["shine", "gleam", "gloss", "metal", "logo", "title", "reveal", "shimmer", "glint", "chrome", "shiny", "text shine", "gold", "glare"],
        params: [
            .percent("amount", "Amount", 100, 0...300, "How bright the light is"),
            .choice("timing", "Timing", "repeat", [("repeat", "Again and Again"), ("once", "Once at the Start"), ("hand", "By Hand")], "When the light passes; by hand means with keyframes on Progress"),
            .number("every", "Every", 3, 0.2...60, .seconds, "From one sweep to the next", slider: 0.5...10).when("timing", "repeat"),
            .number("takes", "Takes", 1.4, 0.1...30, .seconds, "How long one sweep takes", slider: 0.2...5).when("timing", "repeat", "once"),
            .percent("progress", "Progress", 50, 0...100, "Where the light is: at 0 and 100 it is just outside").when("timing", "hand"),
            .px("width", "Width", 120, 2...2000, "How wide the band of light is", slider: 10...600),
            .angle("angle", "Angle", 22, "Leans the band; 180 lets it come from the right"),
            .color("color", "Color", "#FFF4E0", "The color of the light"),
            .percent("edges", "Catch Edges", 60, 0...200, "Edges and details flash up most, like on polished metal"),
        ],
        presets: [
            EffectPreset("Metal", ["edges": 160, "width": 70, "amount": 130]),
            EffectPreset("Soft Shimmer", ["width": 420, "amount": 60, "edges": 20, "takes": 2.6, "every": 4]),
            EffectPreset("Thin Blade", ["width": 16, "amount": 220, "edges": 40, "takes": 0.9, "every": 2.4]),
            EffectPreset("Gold", ["color": "#FFB43A", "amount": 150, "width": 150, "edges": 120]),
        ],
        passes: [.blur { _ in 5 }, .run("extent", scale: 0.004), .run("lit", scale: 0.5), .blur(scale: 0.25) { _ in 80 }, .run("effect")],
        animated: true, still: { $0.text("timing") == "hand" }, margin: { _ in 70 }, stage: .cutout, poster: 1.3,
        shader: LightKit.light + """
        // Where the visible part of the picture begins and ends along the way of the light, in picture heights. A small title gets the whole sweep.
        float4 extent(FX fx, P p) {
          float2 dir = float2(cos(p.angle), sin(p.angle)), lohi = float2(1e3, -1e3);
          for (int y = 0; y < 36; y++) for (int x = 0; x < 64; x++) {
            float2 uv = (float2(x, y) + 0.5) / float2(64.0, 36.0); float s = dot((uv - 0.5) * float2(fx.aspect, 1.0), dir);
            if (fx.src(uv).a > 0.1) lohi = float2(min(lohi.x, s), max(lohi.y, s));
          }
          return float4(lohi, 0.0, 1.0);
        }
        // Distance in pixels to the middle of the band.
        static float band(FX fx, P p) {
          float period = max(p.every, p.takes), x = p.timing == 1 ? fx.time / p.takes : p.progress;
          if (p.timing == 0) x = (fract(fx.time / period) * period - min(0.2 * period, period - p.takes)) / p.takes;
          x = saturate(x); x = mix(x, x * x * (3.0 - 2.0 * x), 0.5);
          float2 ends = fx.pass(1, float2(0.5)).xy * fx.size.y + float2(-2.6, 2.6) * p.width;
          return dot(fx.pos - 0.5 * fx.size, float2(cos(p.angle), sin(p.angle))) - mix(ends.x, ends.y, x);
        }
        // The band and a thin second line behind it, as glass with two surfaces throws them. Edges that look towards the light catch it a little earlier and longer.
        static float3 shine(FX fx, P p, float d) {
          float w = p.width * 0.5, a = d / w, b = (d + w * 2.4) / (w * 0.30), main = exp(-a * a) + 0.35 * exp(-b * b), wide = exp(-a * a * 0.35);
          float2 e = float2(cos(p.angle), sin(p.angle)) * 2.5 * fx.px / fx.size, side = min(fx.pos, fx.size - fx.pos) / fx.px;
          float4 u = fx.pass(0, fx.uv + e), v = fx.pass(0, fx.uv - e);
          float edge = 0.7 * max(luma(v.rgb) - luma(u.rgb), 0.0) + 0.5 * max(luma(u.rgb) - luma(v.rgb), 0.0) + max(v.a - u.a, 0.0);
          return toLinear(p.color.rgb) * (main * 0.85 + wide * min(edge * 7.0, 2.5) * smoothstep(2.0, 12.0, min(side.x, side.y)) * p.edges) * p.amount;
        }
        float4 lit(FX fx, P p) { float4 c = fx.src(); return float4(shine(fx, p, band(fx, p)) * c.a * (0.25 + 0.75 * luma(plain(c))), 1.0); }
        float4 effect(FX fx, P p) {
          float d = band(fx, p), a = d / p.width; float4 c = fx.src(); float y = luma(plain(c));
          // On white nothing can get brighter, so a shade runs along with the light.
          c.rgb *= 1.0 - 0.45 * min(p.amount, 1.0) * smoothstep(0.55, 1.0, y) * exp(-a * a * 0.8) * (1.0 - exp(-a * a * 6.0));
          // Most of the light brings out the color that is there; only a little lies on top like a reflection.
          float3 s = shine(fx, p, d); c = premul(toGamma(expose(toLinear(plain(c)), 1.0 + 3.0 * s)), c.a);
          return addLight(lightOn(c, s * (0.10 + 0.5 * y)), fx.pass(3, fx.uv).rgb * 0.75 * room(fx));
        }
        """)

    static let rimLight = EffectDef(
        "rimLight", "Rim Light", .light,
        about: "Light from behind draws a bright line along the edge of a person, cutout or title and lifts it off the background.",
        tags: ["backlight", "edge light", "contour", "halo", "outline", "separation", "hair light", "studio", "portrait", "glow around", "hair", "silhouette", "around", "person"],
        params: [
            .percent("amount", "Amount", 140, 0...400, "How bright the light is"),
            .angle("angle", "Direction", -50, "Where the light stands: 0 right, 90 below, -90 above"),
            .px("width", "Width", 12, 1...300, "How far the light reaches in from the edge", slider: 2...120),
            .percent("wrap", "Wrap Around", 35, 0...100, "From only the side that faces the light to the whole outline"),
            .color("color", "Color", "#FFE3BC", "The color of the light"),
            .percent("other", "Other Side", 45, 0...200, "A second light from the opposite side"),
            .color("color2", "Other Color", "#5AA2FF", "The color of the second light"),
            .percent("glow", "Glow", 40, 0...200, "How much the light shines out past the edge"),
            .choice("shape", "Edge Of", "auto", [("auto", "Automatic"), ("clip", "The Clip"), ("subject", "The Person or Subject")], "Which outline is lit; on clips that fill the frame, the main person or thing is found by itself"),
        ],
        presets: [
            EffectPreset("Sunset Behind", ["color": "#FF9A4A", "other": 0, "amount": 160, "width": 22, "wrap": 60, "glow": 90, "angle": -90]),
            EffectPreset("Club Lights", ["color": "#FF2FA8", "color2": "#1FD5FF", "other": 130, "amount": 200, "width": 18, "angle": 0, "glow": 80]),
            EffectPreset("Studio Hairline", ["width": 9, "amount": 160, "other": 25, "glow": 15, "color": "#FFFFFF", "color2": "#FFFFFF"]),
            EffectPreset("Halo", ["wrap": 100, "color": "#CFE4FF", "color2": "#CFE4FF", "other": 100, "glow": 170, "width": 14]),
        ],
        passes: [.run("found", scale: 0.004), .run("mask", scale: 0.5), .blur(scale: 0.5) { $0["width"] },
                 .blur(scale: 0.5, input: 1) { $0["width"] * 0.3 + 1 }, .run("lit"),
                 .blur(scale: 0.25) { 24 + $0["width"] * 1.6 }, .run("effect")],
        assets: [.when({ $0.text("shape") != "clip" }, .subject)], margin: { 40 + $0["width"] * 2 }, stage: .cutout,
        shader: LightKit.light + """
        // 1 when there is a subject to light: chosen by hand, or found on a clip that fills the frame.
        float4 found(FX fx, P p) {
          if (p.shape == 1 || (p.shape == 0 && fx.margin)) return 0.0;
          float most = 0.0; for (int y = 0; y < 16; y++) for (int x = 0; x < 16; x++) most = max(most, fx.aux(0, (float2(x, y) + 0.5) / 16.0).r);
          return step(0.3, most);
        }
        float4 mask(FX fx, P p) { float a = shape(fx, fx.uv); return mix(a, min(a, fx.aux(0, fx.uv).r), fx.pass(0, float2(0.5)).x); }
        // The light on the shape itself. A blurred shape is like a rounded one: its slope says which way the surface looks, its height how close the edge is.
        // Below someone who is cut off by the side of a clip there is nobody to light.
        float4 lit(FX fx, P p) {
          if (fx.inside(fx.uv) == 0.0) return 0.0;
          float m = fx.pass(1, fx.uv).x, soft = fx.pass(2, fx.uv).x, fine = fx.pass(3, fx.uv).x; float2 e = max(p.width * 0.35, fx.px * 1.5) / fx.size;
          float2 slope = float2(fx.pass(2, fx.uv - float2(e.x, 0)).x - fx.pass(2, fx.uv + float2(e.x, 0)).x,
                                fx.pass(2, fx.uv - float2(0, e.y)).x - fx.pass(2, fx.uv + float2(0, e.y)).x);
          float face = dot(slope / max(length(slope), 1e-4), float2(cos(p.angle), sin(p.angle))), w = 1.0 - 1.9 * p.wrap;
          float rim = pow(saturate(2.0 * (1.0 - soft)), 2.2) * 0.55 + pow(saturate(2.0 * (1.0 - fine)), 1.5) * 1.1, solid = smoothstep(0.15, 0.85, m);
          float key = smoothstep(w - 0.55, w + 0.35, face + 0.45), back = smoothstep(w - 0.55, w + 0.35, -face + 0.45) * p.other;
          float3 l = (toLinear(p.color.rgb) * key + toLinear(p.color2.rgb) * back) * rim * solid * (0.45 + 0.9 * luma(plain(fx.src()))) * p.amount * 2.0;
          return float4(l / (1.0 + 0.15 * l), 1.0);
        }
        // The glow lies around the shape and hardly on it: on all of it, black clothes and dark hair would turn gray.
        float4 effect(FX fx, P p) { return addLight(lightOn(fx.src(), fx.pass(4, fx.uv).rgb), fx.pass(5, fx.uv).rgb * p.glow * 1.5 * room(fx) * (1.0 - 0.85 * fx.pass(1, fx.uv).x)); }
        """)

    static let innerGlow = EffectDef(
        "innerGlow", "Inner Glow", .light,
        about: "The inside of a title or cutout glows, from its edge inwards or from its middle outwards; on a clip that fills the frame, the edges of the frame glow.",
        tags: ["neon", "inside", "edge glow", "title", "text", "aura", "energy", "contour"],
        params: [
            .percent("amount", "Amount", 100, 0...300, "How strong the glow is"),
            .px("size", "Size", 46, 1...500, "How far the glow reaches in", slider: 2...200),
            .color("color", "Color", "#2FE0FF", "The color of the glow"),
            .choice("from", "From", "edge", [("edge", "The Edge"), ("middle", "The Middle")], "Where the glow is brightest"),
            .percent("firm", "Firmness", 25, 0...100, "From a soft fade to a solid border"),
            .percent("pulse", "Pulse", 0, 0...100, "Lets the glow breathe"),
            .number("speed", "Pulse Speed", 0.6, 0...10, .times, "Breaths per second", slider: 0...3).when("pulse", over: 0),
        ],
        presets: [
            EffectPreset("Hot Edge", ["color": "#FF5A1F", "size": 60, "amount": 150]),
            EffectPreset("Neon Fill", ["color": "#FF3DBB", "size": 24, "firm": 60, "amount": 160]),
            EffectPreset("From Within", ["from": "middle", "color": "#FFE08A", "size": 90, "amount": 130]),
            EffectPreset("Breathing", ["pulse": 80, "color": "#7DFFB0", "size": 80]),
        ],
        passes: [.run("solid", scale: 0.5), .blur(scale: 0.5) { $0["size"] }, .blur(scale: 0.5, input: 0) { $0["size"] * 0.3 }, .run("effect")],
        animated: true, still: { $0["pulse"] == 0 || $0["speed"] == 0 }, margin: { $0["size"] }, stage: .cutout,
        shader: LightKit.light + """
        float4 solid(FX fx, P p) { return float4(shape(fx, fx.uv)); }
        // How much of the blurred shape is left here. A picture that fills the frame counts as cut out along the frame.
        static float left(FX fx, float blurred, float radius) {
          if (fx.margin) return blurred;
          float4 d = 1.0 / (1.0 + exp(-3.4 * float4(fx.pos, fx.size - fx.pos) / radius)); return blurred * d.x * d.y * d.z * d.w;
        }
        float4 effect(FX fx, P p) {
          float4 c = fx.src(); float r = max(p.size, 1.0), wide = left(fx, fx.pass(1, fx.uv).x, r), near = left(fx, fx.pass(2, fx.uv).x, r * 0.3);
          // Edge: brightest right at the outline, with a long soft tail. Middle: the other way round.
          float k = p.from == 0 ? 0.65 * saturate(2.0 - 2.0 * wide) + 0.5 * pow(saturate(2.0 - 2.0 * near), 1.5) : saturate(2.0 * wide - 1.0) * 1.1;
          k = mix(k * k, smoothstep(0.12, 0.45, k), p.firm) * mix(1.0, 0.5 + 0.5 * sin(fx.time * p.speed * TAU), p.pulse) * p.amount;
          if (p.from == 1) k *= 0.35 + 1.1 * luma(plain(c)); // light from inside brings out what is drawn there instead of covering it
          // White takes on the color, dark parts light up in it, and the strongest light turns pale.
          float3 tint = toLinear(p.color.rgb); c.rgb *= mix(float3(1.0), toGamma(tint), saturate(k * 1.2));
          return lightOn(c, tint * k * 1.5 + 0.22 * min(k * k, 1.5));
        }
        """)
}
