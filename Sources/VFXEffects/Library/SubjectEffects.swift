import VFXCore

/// Effects that know who or what the picture is about: the `.subject` asset is white there. When nothing is found, everything counts as background.
extension KeyEffects {
    /// Steps 0 to 4 turn the rough subject mask into a clean cutout (`matte`): the colors of the subject and of the background are spread
    /// across its edge, and every pixel there is compared with both.
    static let matteSteps: [Pass] = [.run("subjectColor", scale: 0.25), .blur(scale: 0.25) { _ in 60 }, .run("restColor", scale: 0.25), .blur(scale: 0.25) { _ in 60 }, .run("matte")]
    static let fine = ParamSpec.percent("fine", "Fine Edges", 60, 0...100, "Looks for hair and fur along the edge. Down is smoother")

    static let subjectTools = tools + """
    static bool found(FX fx) { return fx.auxT[0].get_width() > 1; }
    // Masks fade in their last two pixels, which would draw a line where the subject runs out of the frame: those are not used.
    static float maskAt(FX fx, float2 uv) { float2 k = 2.5 / float2(fx.auxT[0].get_width(), fx.auxT[0].get_height()); return found(fx) ? fx.aux(0, clamp(uv, k, 1.0 - k)).r : 0.0; }
    // The least and the most of the mask within r pixels.
    static float2 around(FX fx, float r) {
      float m = maskAt(fx, fx.uv); float2 k = m;
      for (int i = 0; i < 12; i++) { float a = float(i) * TAU / 12.0, s = maskAt(fx, fx.uv + float2(cos(a), sin(a)) * r / fx.size); k = float2(min(k.x, s), max(k.y, s)); }
      return k;
    }
    // The mask averaged over a few pixels: without stairs, and half way right at the edge.
    static float evened(FX fx, float r) {
      float m = maskAt(fx, fx.uv), n = 1.0;
      for (int i = 0; i < 18; i++) { float a = float(i) * 2.39996, k = sqrt((float(i) + 0.5) / 18.0); m += maskAt(fx, fx.uv + float2(cos(a), sin(a)) * k * r / fx.size); n += 1.0; }
      return m / n;
    }

    """

    static let matteTools = subjectTools + """
    float4 subjectColor(FX fx, P p) { float4 c = fx.src(); return float4(plain(c), 1.0) * c.a * smoothstep(0.6, 0.95, around(fx, 12.0 * fx.px).x); }
    float4 restColor(FX fx, P p) { float4 c = fx.src(); return float4(plain(c), 1.0) * c.a * (1.0 - smoothstep(0.05, 0.4, around(fx, 12.0 * fx.px).y)); }
    static float4 cutOut(FX fx, float fine) {
      float4 c = fx.src(), f = fx.pass(1, fx.uv), b = fx.pass(3, fx.uv); float3 v = plain(c), own = plain(f), rest = plain(b), way = own - rest;
      float m = evened(fx, 2.0 * fx.px), wide = evened(fx, 11.0 * fx.px), far = length(way);
      float along = clamp(dot(v - rest, way) / max(far * far, 1e-4), 0.0, 1.0), off = length(v - rest - way * along) / max(far, 0.05);
      // The color decides most right at the edge, and only where the two sides differ and the pixel looks like one or a mix of them.
      float trust = fine * smoothstep(0.08, 0.25, far) * exp(-off * off * 5.0) * smoothstep(0.0, 0.02, min(f.a, b.a));
      float a = mix(m, smoothstep(-0.5, 0.5, (2.0 * wide - 1.0) * 1.6 + (2.0 * along - 1.0) * 0.8), trust);
      // What shines through half-clear parts is taken out of their color.
      float gone = min(1.0 - a, 1.0 - along) * smoothstep(0.0, 0.3, trust); float3 pure = clamp((v - rest * gone) / max(1.0 - gone, 0.05), 0.0, 1.0);
      if (f.a > 1e-3) pure = mix(own, pure, smoothstep(0.0, 0.5, a));
      return premul(pure, a * c.a);
    }

    """

    static let cutout = EffectDef(
        "cutout", "Cut Out Subject", .key,
        about: "Finds the person or main thing by itself and removes, darkens or recolors everything behind it. No green screen needed.",
        tags: ["background removal", "remove background", "isolate", "person", "portrait", "transparent", "rotoscope", "remove", "background", "person cutout", "cut", "erase", "without green screen", "replace background"],
        params: [
            .percent("amount", "Amount", 100, 0...100, "How much of the background goes"),
            .choice("background", "Background", "clear", [("clear", "Clear"), ("dark", "Dark"), ("gray", "Gray"), ("tint", "Tinted"), ("color", "Plain Color")], "Clear shows the clip below"),
            .color("color", "Background Color", "#FF4F8B", "The new color behind the subject").when("background", "tint", "color"),
            .px("feather", "Feather", 0, 0...200, "Softens the edge", slider: 0...60),
            .px("shrink", "Shrink Edge", 0, -40...60, "Pulls the edge in, or pushes it out below 0", slider: -10...20),
            fine,
            .toggle("invert", "Remove the Subject", false, "The other way round: the person goes and the background stays"),
        ],
        presets: [
            EffectPreset("Dark Room", ["background": "dark", "amount": 85, "feather": 10]), EffectPreset("Pop Poster", ["background": "color", "color": "#FFD400"]),
            EffectPreset("Tinted World", ["background": "tint", "color": "#4C6BFF"]), EffectPreset("Soft Vignette", ["feather": 90, "shrink": -20, "fine": 0]),
        ],
        passes: matteSteps + [.run("shrunk", times: rounds), .blur { $0["feather"] }, .run("finish")], assets: [.subject],
        shader: matteTools + """
        float4 matte(FX fx, P p) { return cutOut(fx, p.fine); }
        float4 shrunk(FX fx, P p) { return moved(fx, p.shrink); }
        float4 finish(FX fx, P p) {
          float4 own = fx.pass(5, fx.uv), r = p.feather > 0.01 * fx.px ? softened(own, fx.prev()) : own, c = fx.src(); float3 v = plain(c), b = v; float y = luma(v);
          if (p.shrink < 0.0) r = premul(v, min(r.a, c.a)); // Pushed out, the cut shows what really is around the subject.
          if (p.invert) r = premul(v, max(c.a - r.a, 0.0));
          if (p.background == 1) b = v * v * 0.35;
          if (p.background == 2) b = float3(y);
          if (p.background == 3) b = mix(p.color.rgb * p.color.rgb * 0.25, mix(p.color.rgb, float3(1.0), 0.75), y * y * (3.0 - 2.0 * y));
          if (p.background == 4) b = p.color.rgb;
          float a = p.background == 0 ? 1.0 - p.amount : 1.0;
          return r + premul(p.background == 0 ? v : mix(v, b, p.amount), a * max(c.a - r.a, 0.0));
        }
        """)

    static let backgroundBlur = EffectDef(
        "backgroundBlur", "Blur Background", .key,
        about: "Keeps the person or main thing sharp and puts everything behind it out of focus, like an expensive lens.",
        tags: ["bokeh", "portrait", "depth of field", "focus", "shallow", "lens blur", "background", "blurry", "blurred", "portrait mode", "video call", "soft background", "field"],
        params: [
            .px("blur", "Blur", 34, 0...200, "How far the background is out of focus", slider: 0...100),
            .choice("style", "Style", "lens", [("lens", "Lens"), ("soft", "Soft")], "Lens turns small lights into round discs"),
            .percent("lights", "Bright Lights", 45, 0...100, "Makes the discs of bright spots glow").when("style", "lens"),
            .percent("brightness", "Brightness Behind", 0, -100...100, "Below 0 darkens the background, above 0 makes it milky"),
            .percent("color", "Color Behind", 0, -100...100, "Less or more color in the background"),
            fine,
        ],
        presets: [
            EffectPreset("Big Discs", ["blur": 70, "lights": 85]), EffectPreset("Video Call", ["style": "soft", "blur": 50]),
            EffectPreset("Milky Dream", ["style": "soft", "blur": 80, "brightness": 45]), EffectPreset("Stage Light", ["blur": 50, "brightness": -60, "color": 20]),
        ],
        // The blur sees the background only: the subject is left out and the gap filled from around it, so it never glows into it.
        // For the lens, `behind` runs four times: the light, the net of the opening, and the two smears between its points.
        passes: matteSteps + [.run("behind", scale: 0.5) { $0.text("style") == "lens" ? 4 : 1 }, .blur(scale: 0.5) { $0.text("style") == "lens" ? 0 : $0["blur"] * 1.4 }, .run("finish")],
        assets: [.subject],
        shader: "constant int NET = 8;\nconstant bool CHANGES = false;\n#define RING 0.22\n" + matteTools + BlurLens.bokeh + """
        float4 matte(FX fx, P p) { return cutOut(fx, p.fine); }
        float opening(P p, float2 q) { return length(q) - 1.0; }
        // Light at half size, without the subject. Lamps get back what the camera clipped: one in the dark a lot, a whole bright street less.
        static float4 light(FX fx, P p) {
          float4 c = 0.0, rest = fx.pass(3, fx.uv); float near = toGamma(glare(toLinear(plain(rest)))), few = max(1.0 - near, 0.0);
          float gain = p.style == 0 ? 160.0 * p.lights * p.lights * few * few / (1.0 + 110.0 * p.lights * near * near) : 0.0; int n = clamp(int(0.5 / fx.px + 0.5), 1, 2);
          for (int i = 0; i < n * n; i++) {
            float2 uv = inCell(i, n, fx, 2.0); float4 s = fx.src(uv); float w = s.a * clamp(1.0 - 2.5 * fx.pass(4, uv).a, 0.0, 1.0);
            c += float4(toLinear(plain(s)) * (1.0 + gain * lamp(toGamma(glare(cell(fx, uv))), near)), 1.0) * w;
          }
          return c / float(n * n);
        }
        float4 behind(FX fx, P p) {
          if (fx.iter == 0) return light(fx, p);
          return fx.iter == 1 ? netted(fx, p, p.blur) : between(fx, p.blur, fx.iter == 2 ? float2(1, 0) : float2(0, 1));
        }
        float4 finish(FX fx, P p) {
          float4 c = fx.src(), s = fx.pass(4, fx.uv), b = fx.prev(); float3 v = b.a > 1e-4 ? plain(asPicture(b)) : plain(c);
          v = max(saturateColor(v, 1.0 + p.color), 0.0); v = p.brightness < 0.0 ? v * (1.0 + 0.85 * p.brightness) : mix(v, float3(1.0), 0.65 * p.brightness);
          return s + premul(v, max(c.a - s.a, 0.0));
        }
        """)

    static let keepSubjectColor = EffectDef(
        "keepSubjectColor", "Subject in Color", .key,
        about: "Leaves the person or main thing in full color while the world behind turns black and white or into two tones.",
        tags: ["color splash", "selective color", "black and white", "isolate", "duotone", "background", "pop"],
        params: [
            .percent("amount", "Amount", 100, 0...100, "How much color the background loses"),
            .choice("rest", "Background", "gray", [("gray", "Black & White"), ("duo", "Two Tones")], "What the world behind turns into"),
            .color("dark", "Dark Tone", "#1B1464", "The color of its shadows").when("rest", "duo"),
            .color("light", "Light Tone", "#FF9EC4", "The color of its lights").when("rest", "duo"),
            .percent("brightness", "Brightness Behind", -15, -100...100, "Darker makes the subject stand out more"),
            .percent("contrast", "Contrast Behind", 10, -100...100, "Harder or softer light and shade in the background"),
            .percent("boost", "Subject Color", 15, -100...100, "Stronger colors on the subject"),
            .px("feather", "Feather", 2, 0...200, "Softens the edge", slider: 0...60),
            .toggle("invert", "Swap", false, "The subject loses its color instead"),
        ],
        presets: [
            EffectPreset("Night Poster", ["rest": "duo", "dark": "#0A0A2A", "light": "#3FD0FF", "brightness": -10]),
            EffectPreset("Bubblegum", ["rest": "duo", "dark": "#7A1FA2", "light": "#FFD1E8", "brightness": 10]),
            EffectPreset("Faded World", ["amount": 75, "brightness": 25, "contrast": -40]), EffectPreset("Gray Person", ["invert": true, "brightness": 0]),
        ],
        passes: matteSteps + [.blur { $0["feather"] }, .run("finish")], assets: [.subject],
        shader: matteTools + """
        float4 matte(FX fx, P p) { return cutOut(fx, 0.6); }
        float4 finish(FX fx, P p) {
          float4 c = fx.src(), s = fx.pass(4, fx.uv); float3 v = plain(c), own = mix(v, plain(s), smoothstep(0.0, 0.3, s.a)); float m = fx.prev().a / max(c.a, 1e-3);
          if (p.invert) { m = 1.0 - m; own = v; }
          float y = clamp((luma(v) - 0.45) * (1.0 + p.contrast * (p.contrast < 0.0 ? 0.75 : 1.0)) + 0.45, 0.0, 1.0); y = pow(y, exp2(-p.brightness * 1.5));
          float3 rest = p.rest == 0 ? float3(y) : oklab2rgb(mix(rgb2oklab(p.dark.rgb), rgb2oklab(p.light.rgb), y));
          return premul(clamp(mix(mix(v, rest, p.amount), saturateColor(own, 1.0 + p.boost), clamp(m, 0.0, 1.0)), 0.0, 1.0), c.a);
        }
        """)

    static let sticker = EffectDef(
        "sticker", "Sticker", .key,
        about: "Cuts out the person or main thing with a thick white outline and a small shadow, like a sticker stuck on the clip below. Move Shine to let light glide across it.",
        tags: ["outline", "die cut", "cutout", "stroke", "white border", "scrapbook", "collage", "y2k", "holographic", "white outline", "person", "border", "around"],
        params: [
            .px("outline", "Outline", 18, 0...100, "How wide the border is", slider: 0...50),
            .color("color", "Outline Color", "#FFFFFF", "White looks like paper, black like a comic"),
            .percent("round", "Roundness", 50, 0...100, "Smooths the outline and closes small gaps, as a cutting machine would"),
            .percent("shadow", "Shadow", 55, 0...100, "How dark the shadow is"),
            .px("lift", "Lift", 10, 0...100, "How far it hovers over the clip below", slider: 0...40),
            .percent("shine", "Shine", 0, 0...100, "A band of light, as on a glossy sticker that bends"),
            .percent("at", "Shine Position", 45, 0...100, "Keyframe it from 0 to 100 to let the light pass").when("shine", over: 0),
            .percent("foil", "Rainbow Foil", 0, 0...100, "Turns the border into holographic foil"),
            .choice("shape", "Cut Out", "auto", [("auto", "Automatic"), ("subject", "Subject"), ("clip", "The Clip's Own Shape")],
                    "Automatic keeps the own shape of titles, logos and keyed people, and finds the subject in other clips"),
        ],
        presets: [
            EffectPreset("Glossy", ["shine": 70, "outline": 20]), EffectPreset("Holo Foil", ["foil": 100, "shine": 55, "outline": 24]),
            EffectPreset("Thin Cut", ["outline": 6, "round": 20, "lift": 4, "shadow": 35]), EffectPreset("Comic Black", ["outline": 9, "color": "#0B0B0F", "round": 10, "shadow": 0]),
            EffectPreset("Floating", ["lift": 38, "shadow": 45, "outline": 22]),
        ],
        // The outline is the shape (1) grown (2), then blurred (3) and cut again half way, which rounds its corners. The shadow is a softer copy (4).
        // The shape's own blur (5) tells the paper which colors are next to it.
        passes: [.run("solid", scale: 0.004), .run("shape"), .run("grown", scale: 0.5) { max(1, Int(($0["outline"] / 7).rounded(.up))) },
                 .blur(scale: 0.5) { 2 + $0["round"] * 0.004 * (20 + $0["outline"] * 2) }, .blur(scale: 0.5) { 3 + $0["lift"] * 1.2 }, .blur(scale: 0.5, input: 1) { _ in 9 }, .run("finish")],
        assets: [.subject], margin: { $0["outline"] + $0["round"] * 0.1 + $0["lift"] * 2.2 + 6 }, stage: .cutout,
        shader: subjectTools + """
        constant float2 ACROSS = float2(0.906, 0.423);
        // How much of the clip is filled, and where what is cut out begins and ends along the way of the shine, in picture heights.
        float4 solid(FX fx, P p) {
          float a = 0.0; float2 own = float2(1e3, -1e3), who = own;
          for (int y = 0; y < 27; y++) for (int x = 0; x < 48; x++) {
            float2 uv = (float2(x, y) + 0.5) / float2(48.0, 27.0); float s = dot((uv - 0.5) * float2(fx.aspect, 1.0), ACROSS), c = fx.src(uv).a; a += c / 1296.0;
            if (c > 0.5) { own = float2(min(own.x, s), max(own.y, s)); if (maskAt(fx, uv) > 0.6) who = float2(min(who.x, s), max(who.y, s)); }
          }
          bool all_ = p.shape == 2 || (p.shape == 0 && a < 0.94) || !found(fx); if (who.x > who.y) who = own;
          return float4(all_ ? 1.0 : 0.0, all_ ? own : who, 1.0);
        }
        float4 shape(FX fx, P p) {
          float4 c = fx.src();
          return fx.prev().r > 0.5 ? c : c * smoothstep(0.6, 0.9, evened(fx, 3.5 * fx.px));
        }
        float4 grown(FX fx, P p) {
          float r = p.outline / float(fx.iters), a = fx.prev().a; if (r < 0.01) return float4(a);
          for (int i = 0; i < 16; i++) { float t = (float(i) + 0.5 * float(fx.iter % 2)) * TAU / 16.0; a = max(a, fx.prev(fx.uv + float2(cos(t), sin(t)) * r / fx.size).a); }
          return float4(a);
        }
        // Cut half way: sharp however soft it was.
        static float cutAt(float v, float level) { return clamp((v - level) / max(fwidth(v), 0.004) + 0.5, 0.0, 1.0); }
        float4 finish(FX fx, P p) {
          float2 dir = ACROSS, q = fx.centered(), ends = fx.pass(0, float2(0.5)).yz; if (ends.x > ends.y) ends = 0.0;
          // The shine crosses what is cut out, not the whole picture. On something small it is narrower.
          float reach = 0.5 * (ends.y - ends.x), size = clamp(reach / 0.7, 0.45, 1.0), d = (dot(q, dir) - 0.5 * (ends.x + ends.y) - mix(-1.0, 1.0, p.at) * (reach + 0.25 * size)) / size;
          // Under the light the sticker bends a little, which shifts what is on it.
          float w = 0.085, bump = exp(-d * d / (w * w)); float2 uv = fx.uv + dir * d / w * bump * p.shine * 7.0 * fx.px / fx.size;
          float edge_ = cutAt(fx.pass(3, uv).r, 0.5); float4 c = fx.pass(1, uv);
          float2 f = (fx.uv - 0.5) * fx.size / fx.px / 1080.0; float hue = fract(dot(f, dir) * 2.2 + 0.25 * sin(dot(f, float2(-dir.y, dir.x)) * 9.0) + p.at);
          float3 foil = mix(float3(0.86), rainbow(hue), 0.42) + 0.07 * sin(dot(f, dir) * 60.0), paper = mix(p.color.rgb, foil, p.foil);
          // White letters would vanish on white paper: a print of the paper's color gets a thin shade around it.
          float4 near = fx.pass(5, uv); float alike = (1.0 - smoothstep(0.06, 0.3, distance(near.rgb / max(near.a, 1e-3), paper))) * smoothstep(0.02, 0.5, near.a);
          paper = mix(paper, luma(paper) > 0.4 ? paper * 0.55 : paper + 0.3, alike * 0.8);
          float4 r = over(c, float4(paper, 1.0) * p.color.a * edge_ * (p.outline > 0.05 * fx.px ? 1.0 : 0.0));
          r.rgb = mix(r.rgb, blendSoftLight(clamp(r.rgb, 0.0, 1.0), rainbow(hue)), p.foil * 0.35 * r.a);
          float light = p.shine * (0.55 * bump + 0.35 * exp(-pow((d + 0.02) / 0.016, 2.0)) - 0.16 * exp(-pow((d - 0.13) / 0.07, 2.0)));
          r.rgb = light > 0.0 ? r.rgb + (r.a - r.rgb) * light : r.rgb * (1.0 + light);
          float s = fx.pass(4, fx.uv - float2(0.35, 1.0) * p.lift / fx.size).r; s = smoothstep(0.0, 1.0, s) * p.shadow * (1.0 - r.a);
          return r + float4(0.0, 0.0, 0.0, s);
        }
        """)
}
