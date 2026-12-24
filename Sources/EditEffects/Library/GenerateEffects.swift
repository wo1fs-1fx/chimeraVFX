import EditCore

/// Pictures made from nothing: backgrounds that fill the frame, and overlays that return alpha to lie over other clips.
/// The larger families have files of their own (Generate….swift).
enum GenerateEffects {
    static let all: [EffectDef] = [
        // Backgrounds
        gradient, meshGradient, clouds, plasma, aurora, starfield, lavaLamp, stripes, checkerboard, dotGrid, gridLines, synthHorizon, tvStatic,
        smokeBackdrop, silk, blobs, bubblesY2K, paperTexture, poolWater, network, neonTunnel, ninetiesShapes,
        // Overlays
        rain, snow, dust, bokehLights, confetti, sparks, fire, fog, lightning, speedLines, audioBars, audioWave, audioRing, codeRain, petals, hearts,
        laserBeams, countdown, progressRing, scribbles, burstShapes, fireworks, discoLights,
    ]

    /// Metal helpers the generators share.
    static let kit = """
    // Gradient noise on a grid of tetrahedra, -1..1: rounder than value noise, for cloth, smoke and clouds. (Simplex noise; the way from
    // corner to corner is that of Ashima Arts' and Stefan Gustavson's webgl-noise, MIT license: see THIRD-PARTY.txt.)
    static float snoise(float3 p) {
      float3 i = floor(p + (p.x + p.y + p.z) / 3.0), a = p - i + (i.x + i.y + i.z) / 6.0;
      float3 big = step(a.yzx, a.xyz), small = 1.0 - big, s1 = min(big, small.zxy), s2 = max(big, small.zxy);
      float3 c[4] = { a, a - s1 + 1.0 / 6.0, a - s2 + 1.0 / 3.0, a - 0.5 }, id[4] = { i, i + s1, i + s2, i + 1.0 };
      float n = 0.0;
      for (int k = 0; k < 4; k++) { float w = max(0.5 - dot(c[k], c[k]), 0.0); w *= w; n += w * w * dot(hash33(id[k]) * 2.0 - 1.0, c[k]); }
      return n * 110.0;
    }
    static float sfbm(float3 p, int octaves) {
      float s = 0.0, a = 0.5; for (int i = 0; i < octaves; i++) { s += a * snoise(p); p = float3(turn(p.xy, 0.7) * 2.03 + 11.7, p.z * 1.31 + 5.1); a *= 0.5; }
      return s;
    }
    // Light over clear: as solid as it is bright, so it glows over other clips and works with every blend mode.
    static float4 lightOver(float3 c) { c = max(c, 0.0); return float4(c, clamp(max3(c.r, c.g, c.b), 0.0, 1.0)); }
    // How much of a pixel `fw` wide is covered by bars `w` wide around every whole number: lines that never shimmer.
    static float bars(float x, float w, float fw) {
      fw = max(fw, 1e-5); float2 e = float2(x - fw * 0.5, x + fw * 0.5) + w * 0.5, i = floor(e) * w + min(fract(e), w);
      return clamp((i.y - i.x) / fw, 0.0, 1.0);
    }
    // One of up to four colors for a position 0..1, mixed in Oklab with their alpha. `soft` 0 has hard steps, 1 flows evenly; fw is a pixel's width.
    static float4 stops(float4 a, float4 b, float4 c, float4 d, int n, float x, float soft, float fw) {
      float4 s[4] = { a, b, c, d }; x = clamp(x, 0.0, 1.0) * float(n - 1); int i = min(int(x), n - 2);
      float f = clamp((x - float(i) - 0.5) / max(soft, fw * float(n - 1)) + 0.5, 0.0, 1.0); f = mix(f, easeInOut(f), 0.6);
      float4 l = s[i], r = s[i + 1]; float al = mix(l.a, r.a, f);
      float3 lab = mix(rgb2oklab(l.rgb) * l.a, rgb2oklab(r.rgb) * r.a, f) / max(al, 1e-4);
      return premul(oklab2rgb(lab), al);
    }
    """

    // MARK: Colors

    static let gradient = EffectDef(
        "gradient", "Gradient", .generate, kind: .generator,
        about: "A smooth blend of two to four colors in a line, a circle, around a point or as a diamond, for clean backgrounds and color washes.",
        tags: ["background", "ramp", "color", "linear", "radial", "conic", "fade", "vignette"],
        params: [
            .choice("shape", "Shape", "linear", [("linear", "Linear"), ("radial", "Radial"), ("angle", "Angle"), ("diamond", "Diamond")], "Along a line, out from a point, around a point, or as a diamond"),
            .choice("count", "Colors", "3", [("2", "2"), ("3", "3"), ("4", "4")], "How many colors it runs through"),
            .color("color1", "Color 1", "#22185C", "The start: the left, or the middle"),
            .color("color2", "Color 2", "#D43D6B", "The next one; the end when there are two"),
            .color("color3", "Color 3", "#FFC27A", "The next one; the end when there are three").when("count", "3", "4"),
            .color("color4", "Color 4", "#FFF1C9", "The end").when("count", "4"),
            .percent("softness", "Softness", 100, 0...100, "0 gives flat steps with hard edges"),
            .number("drift", "Drift", 0.4, 0...5, .times, "How fast the colors sway; 0 stands still", slider: 0...2),
            .angle("angle", "Angle", 62, "Which way the colors run").when("shape", "linear", "angle", "diamond").in("Position"),
            .spot("center", "Center", 50, 50, "Where the middle of the blend is").in("Position"),
            .percent("size", "Size", 100, 5...400, "How far the colors are spread").in("Position"),
        ],
        presets: [
            EffectPreset("Lagoon", ["shape": "radial", "color1": "#C9FFF0", "color2": "#19A7B8", "color3": "#0B2B57", "center": .point(Vec2(30, 24)), "size": 150]),
            EffectPreset("Hologram", ["shape": "angle", "count": "4", "color1": "#FF8AD1", "color2": "#FFE08A", "color3": "#7DF0E4",
                "color4": "#8F86FF", "center": .point(Vec2(50, 118))]),
            EffectPreset("Studio Gray", ["shape": "radial", "color1": "#FAFAF8", "color2": "#CDD1D6", "color3": "#7F8791",
                "center": .point(Vec2(50, 42)), "size": 130]),
            EffectPreset("Retro Steps", ["shape": "radial", "count": "4", "color1": "#FFE3A3", "color2": "#F59B42", "color3": "#D9482B",
                "color4": "#4A1D2F", "center": .point(Vec2(50, 100)), "size": 120, "softness": 0]),
            EffectPreset("Caption Shade", ["count": "2", "color1": "#00000000", "color2": "#000000E6", "angle": 90, "size": 70,
                "center": .point(Vec2(50, 70)), "drift": 0]),
        ],
        animated: true,
        shader: kit + """
        float4 effect(FX fx, P p) {
          float t = fx.time * p.drift; int n = p.count + 2;
          float2 q = fx.centered(p.center), sway = float2(sin(t * 0.61), cos(t * 0.47)) * min(p.drift * 4.0, 1.0);
          // Soft blends also bend a little; hard steps keep their shape.
          q += min(p.size, 1.0) * (0.05 * sway + 0.06 * p.softness * min(p.drift * 4.0, 1.0)
              * float2(snoise(float3(q * 0.9, t * 0.16)), snoise(float3(q * 0.9 + 9.0, t * 0.16))));
          float a = p.angle + 0.12 * sway.x; float2 d = float2(cos(a), sin(a)), r = turn(q, -a);
          float reach = 0.5 * (abs(d.x) * fx.aspect + abs(d.y)), wide = 0.5 * length(float2(fx.aspect, 1.0)), x;
          if (p.shape == 0) x = r.x / (2.0 * reach * p.size) + 0.5;
          else if (p.shape == 1) x = length(q) / (wide * p.size);
          else if (p.shape == 2) {
            // Around the point and back to the first color, so there is no seam.
            x = fract(atan2(r.y, r.x) / TAU) * float(n); int i = int(x) % n; float4 c[4] = { p.color1, p.color2, p.color3, p.color4 };
            return stops(c[i], c[(i + 1) % n], c[0], c[0], 2, fract(x), p.softness, float(n) / (TAU * max(length(q), 1e-4) * fx.size.y));
          }
          else x = (abs(r.x) + abs(r.y)) / (wide * p.size);
          return stops(p.color1, p.color2, p.color3, p.color4, n, x, p.softness, 1.0 / (wide * p.size * fx.size.y));
        }
        """)

    static let meshGradient = EffectDef(
        "meshGradient", "Mesh Gradient", .generate, kind: .generator,
        about: "Soft pools of five colors that flow into each other like ink in water, the modern background for titles, products and phone screens.",
        tags: ["background", "blur", "blobs", "fluid", "modern", "app", "soft", "flowing", "ink"],
        params: [
            .percent("flow", "Flow", 60, 0...100, "0 keeps round pools, more pulls them into ribbons"),
            .percent("size", "Size", 100, 20...400, "How large the pools are"),
            .number("speed", "Speed", 1, 0...10, .times, "0 stands still", slider: 0...4),
            .percent("grain", "Grain", 12, 0...100, "Fine film grain over the colors"),
            .color("color1", "Color 1", "#1B1240", "The ground the others lie on"),
            .color("color2", "Color 2", "#5B2BE0", "One of the pools that drift over the ground"),
            .color("color3", "Color 3", "#F0468A", "One of the pools that drift over the ground"),
            .color("color4", "Color 4", "#FF9D5C", "One of the pools that drift over the ground"),
            .color("color5", "Color 5", "#5FD4F4", "One of the pools that drift over the ground"),
            .seed(),
        ],
        presets: [
            EffectPreset("Peach Sky", ["color1": "#FFE9DC", "color2": "#FFB59A", "color3": "#F7A8C9", "color4": "#FFD98F", "color5": "#BFD9FF",
                "flow": 45, "grain": 6]),
            EffectPreset("Deep Sea", ["color1": "#031A2B", "color2": "#0B5C78", "color3": "#12A89A", "color4": "#083A66", "color5": "#B6F5C9", "flow": 70]),
            EffectPreset("Lime Soda", ["color1": "#F2F8D8", "color2": "#C8F04A", "color3": "#6FDCA6", "color4": "#FFF06A", "color5": "#2FB6C8",
                "flow": 50, "grain": 8]),
            EffectPreset("Ember", ["color1": "#120608", "color2": "#7A1420", "color3": "#E8452C", "color4": "#FFB03A", "color5": "#3A1140",
                "flow": 80, "grain": 25]),
            EffectPreset("Pearl", ["color1": "#F4F2F0", "color2": "#D9D4E4", "color3": "#F6DCD6", "color4": "#CFE2E6", "color5": "#FFFFFF",
                "flow": 85, "size": 130, "grain": 5]),
        ],
        animated: true,
        shader: kit + """
        float4 effect(FX fx, P p) {
          float t = fx.time * p.speed * 0.085 + 0.4, s = float(p.seed) * 7.31; float2 q = turn(fx.centered() / min(1.0, fx.aspect), 0.42);
          // Each round of swirling bends the next one, which draws the pools out into ribbons.
          float2 w = q / p.size;
          w += p.flow * 0.34 * float2(snoise(float3(w * 0.85 + s, t)), snoise(float3(w * 0.85 + s + 31.7, t)));
          w += p.flow * 0.17 * float2(snoise(float3(w * 1.7 + s + 7.0, t * 1.3)), snoise(float3(w * 1.7 + s + 57.0, t * 1.3)));
          float4 color[5] = { p.color1, p.color2, p.color3, p.color4, p.color5 }; float3 sum = 0.0; float n = 0.0, vivid = 0.0;
          for (int i = 0; i < 5; i++) {
            // Slow noise decides where a color is strong, and a spot that wanders around its own part of the frame keeps it from ever leaving.
            float k = float(i), a = k * 2.513 + s; float2 at = i == 0 ? float2(0.0) : float2(cos(a) * max(fx.aspect, 1.0), sin(a)) * 0.36;
            at += 0.14 * float2(sin(t * 2.3 + a * 2.0), cos(t * 1.9 + a * 3.0)); float2 d = (w * p.size - at) / p.size;
            float g = exp(3.8 * (snoise(float3(w * float2(0.62, 1.15) + k * float2(13.1, 7.7) + s, t * 0.9 + k * 5.0)) + 0.9 * exp(-dot(d, d) * 5.0)));
            float3 lab = rgb2oklab(color[i].rgb); sum += lab * g; vivid += length(lab.yz) * g; n += g;
          }
          // Opposite colors mix to gray; this keeps most of their strength.
          float3 lab = sum / n; lab.yz *= mix(1.0, min(vivid / n / max(length(lab.yz), 1e-3), 2.2), 0.65);
          float3 rgb = oklab2rgb(lab);
          float g = hash13(float3(floor(fx.pos / max(1.0, 1.4 * fx.px)), floor(fx.time * 12.0))) - 0.5;
          return float4(rgb + g * p.grain * 0.35 * (0.35 + rgb * (1.0 - rgb) * 2.6), 1.0);
        }
        """)

    static let plasma = EffectDef(
        "plasma", "Plasma", .generate, kind: .generator,
        about: "Endlessly melting bands of color like in early computer demos, a hypnotic backdrop for music, intros and loops.",
        tags: ["background", "psychedelic", "retro", "demo", "trippy", "liquid", "rave", "waves"],
        params: [
            .number("bands", "Bands", 1.6, 0.1...12, .none, "How often the colors repeat", slider: 0.3...5),
            .percent("size", "Size", 100, 10...500, "How large the shapes are"),
            .percent("melt", "Melt", 60, 0...200, "Bends the bands into each other"),
            .percent("shine", "Shine", 45, 0...100, "Light on the bands, as if they were liquid"),
            .number("speed", "Speed", 1, 0...10, .times, "0 stands still", slider: 0...4),
            .color("color1", "Color 1", "#2A0F6B", "The bands run through the four colors in turn"),
            .color("color2", "Color 2", "#FF3D8B", "The bands run through the four colors in turn"),
            .color("color3", "Color 3", "#FFC94D", "The bands run through the four colors in turn"),
            .color("color4", "Color 4", "#18C7C9", "The bands run through the four colors in turn"),
        ],
        presets: [
            EffectPreset("Molten", ["color1": "#1A0505", "color2": "#8E1206", "color3": "#FF6A13", "color4": "#FFE08A", "bands": 1.2, "shine": 60]),
            EffectPreset("Acid", ["color1": "#0C1F0A", "color2": "#B8FF2C", "color3": "#0AA35A", "color4": "#F4FF8A", "bands": 2.6, "melt": 110]),
            EffectPreset("Ice", ["color1": "#0A1C3F", "color2": "#3E8FE0", "color3": "#E9FBFF", "color4": "#7FD6EC", "bands": 1.1, "size": 150, "speed": 0.6]),
            EffectPreset("Ink", ["color1": "#0B0B0D", "color2": "#F5F3EE", "color3": "#0B0B0D", "color4": "#F5F3EE", "bands": 3.2, "melt": 90, "shine": 0]),
        ],
        animated: true,
        shader: kit + """
        static float field(float2 q, float t, float melt) {
          q += melt * 0.35 * float2(sin(q.y * 2.1 + t * 0.7) + 0.5 * sin(q.x * 3.3 - t * 0.9), cos(q.x * 1.9 - t * 0.6) + 0.5 * sin(q.y * 3.7 + t));
          q += melt * 0.18 * float2(sin(q.y * 4.3 - t * 1.1), cos(q.x * 4.7 + t * 0.8));
          float2 a = q - float2(sin(t * 0.31), cos(t * 0.43)) * 0.9;
          return sin(q.x * 1.7 + t) + sin(q.y * 2.3 - t * 0.8) + sin((q.x + q.y) * 1.3 + t * 0.6) + sin(length(a) * 3.1 - t * 1.3);
        }
        float4 effect(FX fx, P p) {
          float t = fx.time * p.speed * 0.7; float2 q = fx.centered() * 3.2 / p.size;
          float v = field(q, t, p.melt), e = 0.012;
          float2 g = float2(field(q + float2(e, 0), t, p.melt), field(q + float2(0, e), t, p.melt)) - v; g /= e;
          float3 c[4] = { rgb2oklab(p.color1.rgb), rgb2oklab(p.color2.rgb), rgb2oklab(p.color3.rgb), rgb2oklab(p.color4.rgb) };
          float x = fract((v * 0.125 + 0.5) * p.bands + t * 0.06) * 4.0; int i = int(x) & 3; float f = fract(x);
          float3 rgb = oklab2rgb(mix(c[i], c[(i + 1) & 3], mix(f, easeInOut(f), 0.7)));
          // The slope of the field lights it from the top left.
          float3 n = normalize(float3(-g * 0.22, 1.0)), h = normalize(float3(-0.5, -0.65, 0.9));
          float lit = dot(n, normalize(float3(-0.5, -0.6, 0.8))), spec = pow(max(dot(n, h), 0.0), 60.0);
          rgb *= mix(1.0, 0.55 + 0.6 * lit, p.shine); rgb += spec * p.shine * 0.55;
          return float4(rgb, 1.0);
        }
        """)

    // MARK: Patterns

    static let stripes = EffectDef(
        "stripes", "Stripes", .generate, kind: .generator,
        about: "Moving stripes, straight, chevron, zigzag, wavy or as rays bursting from a point, for bold flat backgrounds from the seventies to today.",
        tags: ["background", "pattern", "lines", "chevron", "zigzag", "sunburst", "rays", "retro", "wavy", "70s"],
        params: [
            .choice("shape", "Shape", "straight", [("straight", "Straight"), ("chevron", "Chevron"), ("zigzag", "Zigzag"), ("wavy", "Wavy"), ("rays", "Rays")], "Straight, bent into arrows, zigzags or waves, or as rays from a point"),
            .px("size", "Width", 90, 2...2000, "Of one stripe; rays get their number from it", slider: 10...300),
            .angle("angle", "Angle", 45, "Which way the stripes lean"),
            .number("speed", "Speed", 0.4, -10...10, .times, "Stripes per second; negative goes the other way", slider: -3...3),
            .percent("shade", "Shade", 25, 0...100, "Soft shadows, as if each stripe lay over the next"),
            .percent("bend", "Bend", 50, 0...100, "How deep the zigzags and waves are; how much rays twist").when("shape", "chevron", "zigzag", "wavy", "rays"),
            .spot("center", "Center", 50, 50, "Where the rays or chevrons meet"),
            .choice("count", "Colors", "3", [("2", "2"), ("3", "3"), ("4", "4")], "How many colors take turns"),
            .color("color1", "Color 1", "#F6E7C8", "The first stripe").in("Colors"),
            .color("color2", "Color 2", "#EE7B30", "The second stripe").in("Colors"),
            .color("color3", "Color 3", "#C8352B", "The third stripe").when("count", "3", "4").in("Colors"),
            .color("color4", "Color 4", "#1F3A4D", "The fourth stripe").when("count", "4").in("Colors"),
        ],
        presets: [
            EffectPreset("Sunburst", ["shape": "rays", "count": "2", "color1": "#FFD35C", "color2": "#FF9F3D", "size": 120, "bend": 0,
                "center": .point(Vec2(50, 62)), "speed": 0.25, "shade": 0]),
            EffectPreset("Seventies Waves", ["shape": "wavy", "count": "4", "color1": "#F3E2B8", "color2": "#E9A23B", "color3": "#C8502B",
                "color4": "#5B2A1E", "size": 74, "angle": 90, "bend": 70]),
            EffectPreset("Candy Swirl", ["shape": "rays", "count": "3", "color1": "#FFFFFF", "color2": "#FF5FA2", "color3": "#7BE0F2", "size": 150,
                "bend": 80, "speed": 0.8]),
            EffectPreset("Zigzag", ["shape": "zigzag", "count": "2", "color1": "#17181C", "color2": "#F5F4F0", "size": 60, "angle": 90, "shade": 0]),
            EffectPreset("Caution", ["count": "2", "color1": "#FFC400", "color2": "#17171A", "size": 130, "speed": 0.6, "shade": 0]),
        ],
        animated: true,
        shader: kit + """
        float4 effect(FX fx, P p) {
          int n = p.count + 2; float px = fx.size.y; float2 q = fx.centered(p.center), r = turn(q, -p.angle);
          float w = max(p.size, 1.0) / px, x, pixel;   // stripe width and one pixel, in units of the picture's height
          if (p.shape == 4) {
            float around = max(1.0, round(TAU * 0.5 / (w * float(n)))) * float(n), d = max(length(q), 1e-4);
            x = (atan2(r.y, r.x) / TAU + p.bend * p.bend * 0.9 * log2(d + 0.02)) * around;
            pixel = around / (TAU * d * px) * sqrt(1.0 + pow(p.bend * p.bend * 8.2, 2.0));
          } else {
            float period = w * 4.0, slope = 0.0, push = 0.0;
            if (p.shape == 1) { push = abs(r.y) * p.bend * 2.0; slope = p.bend * 2.0; }
            if (p.shape == 2) { push = abs(fract(r.y / period) - 0.5) * period * p.bend * 2.0; slope = p.bend * 2.0; }
            if (p.shape == 3) { period *= 2.6; push = sin(r.y / period * TAU) * period * 0.16 * p.bend * 2.0; slope = cos(r.y / period * TAU) * p.bend * 2.0; }
            x = (r.x + push) / w; pixel = sqrt(1.0 + slope * slope) / (w * px);
          }
          x -= fx.time * p.speed;
          float4 c[4] = { premul(p.color1), premul(p.color2), premul(p.color3), premul(p.color4) };
          float f = fract(x), m = fmod(floor(x), float(n)); int i = int(m < 0.0 ? m + float(n) : m);
          // Each stripe lies in the shadow of the one before it. Neighbors share the pixels along their edge.
          float shade = p.shade * smoothstep(0.35, 0.1, pixel);
          float3 dark = 1.0 - shade * (exp(-float3(1.0, f, 0.0) * 5.0) * 0.55 + (float3(1.0, f, 0.0) - 0.5) * -0.12);
          float4 left = c[(i + n - 1) % n], here = c[i], right = c[(i + 1) % n]; left.rgb *= dark.x; here.rgb *= dark.y; right.rgb *= dark.z;
          float4 o = f < 0.5 ? mix(left, here, clamp(0.5 + f / pixel, 0.0, 1.0)) : mix(right, here, clamp(0.5 + (1.0 - f) / pixel, 0.0, 1.0));
          // Stripes finer than a pixel become their mean color.
          float4 mean = 0.0; for (int k = 0; k < n; k++) mean += c[k] / float(n);
          return mix(o, mean, smoothstep(0.6, 1.6, pixel));
        }
        """)

    static let checkerboard = EffectDef(
        "checkerboard", "Checkerboard", .generate, kind: .generator,
        about: "Checks that scroll, warp like a flag, a ball or a whirl, or run to the horizon as a glossy floor, for nineties and two-thousands backdrops.",
        tags: ["background", "pattern", "checks", "chess", "floor", "ska", "y2k", "90s", "racing", "tiles"],
        params: [
            .choice("shape", "Shape", "wavy", [("flat", "Flat"), ("wavy", "Wavy"), ("bulge", "Bulge"), ("swirl", "Swirl"), ("floor", "Floor"), ("tunnel", "Tunnel")], "What the checks are bent into"),
            .px("size", "Size", 110, 4...2000, "Of one square", slider: 20...400),
            .percent("warp", "Warp", 50, 0...100, "How strongly it is bent").when("shape", "wavy", "bulge", "swirl"),
            .angle("angle", "Angle", 0, "Turns the checks"),
            .number("speed", "Speed", 0.5, -10...10, .times, "Squares per second", slider: -3...3),
            .color("color1", "Color 1", "#F4F1EC", "Every other check"),
            .color("color2", "Color 2", "#15151A", "The checks in between"),
            .color("sky", "Distance", "#FF8CC8", "The color far away").when("shape", "floor", "tunnel"),
            .percent("horizon", "Horizon", 42, 0...90, "How far down the floor begins").when("shape", "floor"),
        ],
        presets: [
            EffectPreset("Dream Floor", ["shape": "floor", "color1": "#FFFFFF", "color2": "#2C2350", "sky": "#FF9AD5", "size": 150]),
            EffectPreset("Pink Whirl", ["shape": "swirl", "color1": "#FF6FB5", "color2": "#FFE3F1", "warp": 60, "size": 90]),
            EffectPreset("Disco Tunnel", ["shape": "tunnel", "color1": "#B9FF3C", "color2": "#16121F", "sky": "#16121F", "size": 140, "speed": 1.5]),
            EffectPreset("Finish Line", ["shape": "flat", "size": 135, "speed": 0]),
            EffectPreset("Big Ball", ["shape": "bulge", "color1": "#FFD84A", "color2": "#2A3CE0", "warp": 80, "size": 80]),
        ],
        animated: true,
        shader: kit + """
        // The mean of a checkerboard over one pixel (fw wide), so it turns gray instead of shimmering when it gets fine.
        static float checks(float2 x, float2 fw) {
          float2 s = float2(bars(x.x * 0.5, 0.5, fw.x * 0.5), bars(x.y * 0.5, 0.5, fw.y * 0.5)) * 2.0 - 1.0; return 0.5 + 0.5 * s.x * s.y;
        }
        float4 effect(FX fx, P p) {
          float2 q = fx.centered(); float w = max(p.size, 2.0) / fx.size.y, t = fx.time, go = t * p.speed, shade = 1.0, flat_ = 1.0; float2 x;
          if (p.shape == 4) {
            float h = p.horizon - 0.5, d = q.y - h;
            float z = 1.0 / max(d, 1e-4); x = turn(float2(q.x * z, z), p.angle) * 0.5 / (w * 3.2) + float2(0.0, go);
            float2 fw = 0.5 / (w * 3.2) * (float2(z, z * z) + abs(q.x) * float2(z * z, 0.0)) / fx.size.y; fw = abs(turn(fw, p.angle)) + 1e-4;
            float haze = exp(-max(d, 0.0) * 9.0);
            float4 c = mix(premul(p.color2), premul(p.color1), checks(x, fw));
            // A glossy floor: it mirrors the light sky more and more toward the horizon.
            c = mix(c, premul(p.sky), clamp(haze + 0.10, 0.0, 1.0));
            float up = clamp(-d / max(h + 0.5, 0.05), 0.0, 1.0);
            float4 above = premul(p.sky); above.rgb = mix(above.rgb, above.rgb * above.rgb * 0.55, up * up * (3.0 - 2.0 * up));
            above.rgb += (1.0 - above.rgb) * 0.55 * exp(-up * 9.0) * p.sky.a; c.rgb += (1.0 - c.rgb) * 0.55 * exp(-max(d, 0.0) * 22.0) * p.sky.a;
            return mix(above, c, clamp(d * fx.size.y + 0.5, 0.0, 1.0));
          }
          if (p.shape == 5) {
            float r = max(length(q), 1e-4), around = max(2.0, round(0.9 / w)) * 2.0;
            x = float2((atan2(q.y, q.x) + p.angle) / TAU * around, 0.28 / (r * w) + go);
            float2 fw = float2(around / (TAU * r), 0.28 / (r * r * w)) / fx.size.y;
            float4 c = mix(premul(p.color2), premul(p.color1), checks(x, fw)); return mix(c, premul(p.sky), smoothstep(0.42, 0.02, r));
          }
          float2 b = q;
          if (p.shape == 1) {
            b += p.warp * 0.12 * float2(sin(q.y * 5.0 + t * 0.9 * p.speed * 2.0) + 0.5 * sin(q.x * 7.0 - t * p.speed),
                cos(q.x * 4.2 - t * 0.7 * p.speed * 2.0) + 0.5 * sin(q.y * 8.0 + t * p.speed));
            shade = 1.0 + p.warp * 0.35 * (cos(q.y * 5.0 + t * 0.9 * p.speed * 2.0) * 0.6 - sin(q.x * 4.2 - t * 0.7 * p.speed * 2.0) * 0.6); }
          float ball = 0.0;
          if (p.shape == 2) {
            float r = length(q) / 0.44, k = p.warp, s = length(q - float2(0.03, 0.05)) / 0.44; ball = clamp((1.0 - r) * 0.44 * fx.size.y + 0.5, 0.0, 1.0);
            if (ball > 0.0) {
              float z = sqrt(max(1.0 - r * r, 0.0)); b = q * mix(1.0, (r > 1e-3 ? asin(min(r, 1.0)) / r : 1.0) * 0.68 / (0.35 + 0.65 * z), k);
              shade = mix(1.0, 0.45 + 0.75 * z - 0.35 * (q.x + q.y), k);
            }
            if (ball < 1.0) flat_ = 1.0 - 0.5 * k * smoothstep(1.22, 0.92, s);
          }
          if (p.shape == 3) b = turn(q, p.warp * 5.0 * exp(-length(q) * 2.6) * (1.0 + 0.1 * sin(t * 0.7)));
          x = turn(b, -p.angle) / w + float2(go, 0.0);
          float4 c = mix(premul(p.color2), premul(p.color1), checks(x, fwidth(x))); c.rgb *= clamp(shade, 0.0, 1.6);
          if (p.shape == 2) {
            x = turn(q, -p.angle) / w + float2(go, 0.0); float4 behind = mix(premul(p.color2), premul(p.color1), checks(x, float2(1.0 / (w * fx.size.y))));
            behind.rgb *= flat_;
            c = mix(behind, c, ball);
          }
          return c;
        }
        """)

    static let dotGrid = EffectDef(
        "dotGrid", "Dots", .generate, kind: .generator,
        about: "Rows of dots whose size swells in waves, a lively flat backdrop for titles, product shots and explainers.",
        tags: ["background", "pattern", "halftone", "polka", "points", "wave", "ripple", "modern"],
        params: [
            .percent("wave", "Wave", 80, 0...100, "How much the size changes"),
            .choice("pattern", "Pattern", "ripple", [("ripple", "Ripple"), ("sweep", "Sweep"), ("drift", "Drift")], "Rings from the middle, a diagonal front, or slow clouds").when("wave", over: 0),
            .choice("shape", "Shape", "circle", [("circle", "Circle"), ("square", "Square"), ("diamond", "Diamond"), ("plus", "Plus"), ("ring", "Ring")], "What every dot looks like"),
            .px("spacing", "Spacing", 44, 4...1000, "From dot to dot", slider: 12...160),
            .percent("size", "Size", 70, 2...140, "The largest dots; 100 makes them touch"),
            .number("speed", "Speed", 1, -10...10, .times, "0 stands still", slider: 0...4).when("wave", over: 0),
            .color("color1", "Dots", "#FF5A3C", "The large dots"),
            .color("color2", "Small Dots", "#6A4BFF", "Dots shift toward this color as they shrink").when("wave", over: 0),
            .color("background", "Background", "#120F1D", "The ground; clear it to lay the dots over a clip"),
        ],
        presets: [
            EffectPreset("Newsprint", ["color1": "#1A1A1A", "color2": "#1A1A1A", "background": "#F3EEE2", "pattern": "drift", "spacing": 26, "size": 120]),
            EffectPreset("Mint Tiles", ["color1": "#0E4F4A", "color2": "#7FD8C4", "background": "#C9F2E5", "shape": "diamond", "pattern": "sweep",
                "spacing": 60, "size": 120]),
            EffectPreset("Plus Signs", ["color1": "#FFFFFF", "color2": "#8FA3FF", "background": "#2438D6", "shape": "plus", "pattern": "drift",
                "spacing": 54, "wave": 60]),
            EffectPreset("Polka", ["color1": "#FFFFFF", "color2": "#FFFFFF", "background": "#F2557A", "wave": 0, "spacing": 90, "size": 45, "speed": 0]),
        ],
        animated: true,
        shader: kit + """
        float4 effect(FX fx, P p) {
          float w = max(p.spacing, 3.0); float2 u = (fx.pos - fx.size * 0.5) / w; float4 out = premul(p.background);
          float t = fx.time * p.speed;
          // Large dots can reach over the next cell's border, so the neighbors are drawn too.
          for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
            float2 id = floor(u) + float2(x, y), c = (id + 0.5) * w / (1080.0 * fx.px), d = (u - id - 0.5) * w; float v;
            if (p.pattern == 0) v = 0.5 + 0.5 * cos(length(c) * 13.0 - t * 2.6);
            else if (p.pattern == 1) v = 0.5 + 0.5 * cos((c.x + c.y * 0.6) * 7.0 - t * 2.4 + 0.8 * sin(c.y * 4.0 + t * 0.5));
            else v = smoothstep(-0.55, 0.6, snoise(float3(c * 1.9, t * 0.22)) + 0.35 * snoise(float3(c * 4.0 + 7.0, t * 0.3)));
            float k = mix(1.0, v, p.wave), r = 0.5 * w * p.size * k, s;
            if (p.shape == 0) s = length(d) - r;
            else if (p.shape == 1) s = sdBox(d, float2(r * 0.88), r * 0.12);
            else if (p.shape == 2) s = (abs(d.x) + abs(d.y) - r * 1.15) * 0.7071;
            else if (p.shape == 3) s = min(sdBox(d, float2(r, r * 0.3), r * 0.1), sdBox(d, float2(r * 0.3, r), r * 0.1));
            else s = abs(length(d) - r * 0.78) - r * 0.2;
            float4 dot_ = premul(mixColor(p.color2.rgb, p.color1.rgb, k), mix(p.color2.a, p.color1.a, k));
            out = mix(out, dot_, edge(s) * smoothstep(0.0, 0.7, r));
          }
          return out;
        }
        """)

    static let gridLines = EffectDef(
        "gridLines", "Grid", .generate, kind: .generator,
        about: "A thin technical grid, flat or in perspective, with brighter lines every few cells, for blueprints, tech intros and data scenes.",
        tags: ["background", "lines", "blueprint", "technical", "perspective", "floor", "hud", "cyber", "mesh", "notebook", "graph paper"],
        params: [
            .choice("view", "View", "flat", [("flat", "Flat"), ("floor", "Floor"), ("room", "Floor and Ceiling")], "Seen from the front, as a floor, or as a floor and a ceiling"),
            .px("spacing", "Spacing", 45, 4...1000, "Size of the small cells", slider: 12...200),
            .px("thickness", "Thickness", 2, 0.2...60, "Of the bright lines", slider: 0.5...10),
            .integer("every", "Bright Line Every", 4, 1...20, "Cells between two bright lines"),
            .percent("marks", "Marks", 80, 0...100, "Small crosses where bright lines meet"),
            .percent("fade", "Fade", 60, 0...100, "Lets the grid die away toward the edges, or the distance"),
            .number("speed", "Speed", 0.3, -20...20, .times, "Cells per second", slider: -4...4),
            .color("color", "Lines", "#7FB8FF", "The color of all lines"),
            .color("background", "Background", "#081226", "The ground; clear it to lay the grid over a clip"),
        ],
        presets: [
            EffectPreset("Blueprint", ["color": "#DCEBFF", "background": "#1B4FA8", "fade": 20, "speed": 0]),
            EffectPreset("Paper", ["color": "#8FB1C9", "background": "#FAF8F2", "marks": 0, "fade": 0, "speed": 0, "every": 5]),
            EffectPreset("Run", ["view": "floor", "color": "#3DFFC0", "background": "#03120E", "speed": 2, "spacing": 70, "thickness": 2.5]),
            EffectPreset("Data Hall", ["view": "room", "color": "#FF5C7A", "background": "#0D0509", "speed": 1.2, "spacing": 60, "thickness": 2]),
        ],
        animated: true,
        shader: kit + """
        float4 effect(FX fx, P p) {
          float h = fx.size.y, w = max(p.spacing, 3.0) / h, go = fx.time * p.speed, near = 1.0, n = float(p.every); float2 q = fx.centered(), x, fw;
          float2 frame = q / float2(max(fx.aspect, 1.0), max(1.0 / fx.aspect, 1.0)); float middle = exp(-length_squared(frame) * 5.0);
          if (p.view == 0) { x = q / w - float2(go, go * 0.5); fw = float2(1.0 / (w * h)); near = 1.0 - p.fade * smoothstep(0.12, 0.66, length(frame)); }
          else {
            // A floor one unit below the eye; a pixel covers more and more of it toward the horizon.
            float d = p.view == 1 ? q.y + 0.12 : abs(q.y), z = 1.0 / max(d, 1e-4), k = 0.13 / w;
            x = float2(q.x * z, z) * k + float2(n * 0.5, go); fw = (float2(z, z * z) + float2(abs(q.x) * z * z, 0.0)) * k / h;
            near = step(0.0, d) * mix(1.0, smoothstep(0.0, 0.34, d), p.fade); middle = exp(-abs(d) * 7.0) * exp(-q.x * q.x * 1.2);
          }
          float thick = p.thickness / max(p.spacing, 3.0); float2 b = x / n, bw = fw / n, wide = float2(thick / n);
          float small = max(bars(x.x, thick * 0.7, fw.x), bars(x.y, thick * 0.7, fw.y)), big = max(bars(b.x, wide.x, bw.x), bars(b.y, wide.y, bw.y));
          float2 c = abs(fract(b + 0.5) - 0.5), arm = smoothstep(0.42, 0.32, c.yx * n),
              on = float2(bars(b.x, wide.x * 2.2, bw.x), bars(b.y, wide.y * 2.2, bw.y)) * arm;
          // The bright lines glow a little.
          float2 o = c / (wide * 3.0 + bw); float halo = 0.22 / (1.0 + o.x * o.x) + 0.22 / (1.0 + o.y * o.y);
          float k = clamp((max(max(small * 0.34, big * 0.9), max(on.x, on.y) * p.marks * 1.6) + halo * smoothstep(1.0, 0.2, max(bw.x, bw.y) * 3.0)) * near,
              0.0, 1.0);
          float4 back = premul(p.background); back.rgb += p.color.rgb * middle * 0.16 * p.fade * back.a;
          return over(premul(p.color) * k, back);
        }
        """)
}
