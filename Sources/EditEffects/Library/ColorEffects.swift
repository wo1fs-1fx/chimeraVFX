import EditCore

/// Corrections and single-purpose color tools. The looks (film, moods, false colors) are in ColorLooks.swift.
enum ColorEffects {
    static let all: [EffectDef] = [
        autoEnhance, colorAdjust, colorWheels, curves, levels, hueSaturation, whiteBalance, colorMatch, dehaze, selectiveColor, colorPop, channelMixer,
        blackWhite, splitTone, duotone, gradientMap, oldPhoto, bleachBypass, crossProcess, fadedFilm, filmTone, tealOrange, dayForNight,
        infrared, thermal, nightVision, invert, posterize, threshold, solarize, lut,
    ]

    /// Shader helpers the color effects share.
    static let tools = """
    // Back into the range of the screen: a color that is too strong moves toward a gray until it fits, so its hue stays.
    static float3 fitted(float3 c) {
      float hi = max3(c.r, c.g, c.b), at = min(luma(c), 0.6);
      if (hi > 1.0) c = at + (c - at) * (1.0 - at) / (hi - at);
      float lo = min3(c.r, c.g, c.b); at = max(luma(c), 0.1);
      return lo < 0.0 ? at + (c - at) * at / (at - lo) : c;
    }
    // Björn Ottosson's Oklab to linear light.
    static float3 lab2linear(float3 c) {
      float3 m = float3(c.x + 0.3963377774 * c.y + 0.2158037573 * c.z, c.x - 0.1055613458 * c.y - 0.0638541728 * c.z, c.x - 0.0894841775 * c.y - 1.2914855480 * c.z);
      m = m * m * m;
      return float3(dot(m, float3(4.0767416621, -3.3077115913, 0.2309699292)), dot(m, float3(-1.2684380046, 2.6097574011, -0.3413193965)), dot(m, float3(-0.0041960863, -0.7034186147, 1.7076147010)));
    }
    static bool offScreen(float3 v) { return min3(v.r, v.g, v.b) < -0.001 || max3(v.r, v.g, v.b) > 1.001; }
    // Oklab to the screen. A color too strong for it keeps its hue and gets paler until it fits, so orange doesn't turn red. A very dark
    // or very bright one comes a little toward the middle, where the screen has more color to give: teal shadows stay teal.
    static float3 lab2rgb(float3 c) {
      c.x = clamp(c.x, 0.0, 1.0); float3 v = lab2linear(c);
      if (offScreen(v)) {
        float3 to = float3(mix(c.x, clamp(c.x, 0.45, 0.75), 0.5), 0.0, 0.0); float lo = 0.0, hi = 1.0;
        for (int i = 0; i < 8; i++) { float k = (lo + hi) * 0.5; if (offScreen(lab2linear(mix(to, c, k)))) hi = k; else lo = k; }
        v = lab2linear(mix(to, c, lo));
      }
      return toGamma(clamp(v, 0.0, 1.0));
    }
    // Rolls bright light off so that `top` ends at white. Nothing changes when top is 1.
    static float shoulder(float x, float top) {
      float t = (x - 0.5) * 2.0, m = max((top - 0.5) * 2.0, 1.0);
      return t <= 0.0 ? x : 0.5 + 0.5 * t * (1.0 + t / (m * m)) / (1.0 + t);
    }
    // The same for colors in linear light: they keep their hue, and turn white when they are far too bright.
    static float3 rollOff(float3 v, float top) {
      float n = max3(v.r, v.g, v.b), s = shoulder(n, top);
      return n < 1e-5 ? v : mix(v * (s / n), float3(s), 1.0 - 1.0 / (1.0 + 0.1 * (n - s) * (n - s)));
    }
    // More contrast (k above 0) bends the tones without clipping them; less moves them toward middle gray.
    static float3 contrasted(float3 v, float k) {
      const float m = 0.46;
      if (k <= 0.0) return m + (v - m) * (1.0 + 0.85 * k);
      float s = exp2(k * 1.35); v = clamp(v, 0.0, 1.0);
      return select(1.0 - (1.0 - m) * pow((1.0 - v) / (1.0 - m), s), m * pow(v / m, s), v < m);
    }
    static float contrasted(float v, float k) { return contrasted(float3(v), k).x; }
    // How much a color belongs to the hues around another one, 0 to 1. Grays belong to none; around a gray, only grays do.
    static float inHues(float3 lab, float3 around, float range, float soft) {
      float c = length(lab.yz);
      if (length(around.yz) < 0.02) return 1.0 - smoothstep(0.02, 0.02 + 0.1 * soft, c);
      float d = abs(atan2(lab.y * around.z - lab.z * around.y, dot(lab.yz, around.yz)));
      return (1.0 - smoothstep(range, range + max(soft, 0.02), d)) * smoothstep(0.008, 0.05, c);
    }

    """

    /// How bright whole areas are: these four steps find it, following edges (a guided filter), so the detail inside an area keeps its contrast when the area gets brighter or darker.
    /// The effect gets it from the last of them: `dot(k.xy / k.z, float2(luma(v), 1))`.
    static let areaSteps: [Pass] = [.run("measure", scale: 0.25), .blur(scale: 0.25) { _ in 90 }, .run("follow", scale: 0.25), .blur(scale: 0.25) { _ in 60 }]
    static let areas = """
    float4 measure(FX fx, P p) {
      float2 d = fx.texel(); float4 c = 0.25 * (fx.src(fx.uv + d) + fx.src(fx.uv - d) + fx.src(fx.uv + float2(d.x, -d.y)) + fx.src(fx.uv - float2(d.x, -d.y)));
      float y = luma(plain(c)); return float4(y, y * y, 1.0, 1.0) * c.a;
    }
    float4 follow(FX fx, P p) {
      float4 m = fx.prev(); float2 k = m.xy / max(m.z, 1e-3); float v = max(k.y - k.x * k.x, 0.0), a = v / (v + 0.006);
      return float4(a, k.x * (1.0 - a), 1.0, 1.0) * m.z;
    }

    """

    static let colorAdjust = EffectDef(
        "colorAdjust", "Color Adjust", .color,
        about: "The everyday correction for any clip: brighter or darker, warmer or cooler, richer or softer, with highlights that roll off gently instead of clipping.",
        tags: ["brightness", "exposure", "contrast", "temperature", "warm", "cool", "vibrance", "grade", "correction", "fix", "brighten", "darken", "brighter", "darker", "saturation", "moody", "shadows", "highlights", "overexposed", "underexposed"],
        params: [
            .number("exposure", "Exposure", 0, -8...8, .none, "In stops: 1 is twice as much light, -1 half", slider: -3...3).in("Light"),
            .percent("contrast", "Contrast", 0, -100...100, "Pulls bright and dark apart, or together").in("Light"),
            .percent("highlights", "Highlights", 0, -100...100, "Darkens or brightens the bright areas; down brings back skies").in("Light"),
            .percent("shadows", "Shadows", 0, -100...100, "Darkens or brightens the dark areas; up shows what is in them").in("Light"),
            .percent("whites", "Whites", 0, -100...100, "Where the brightest parts end up").in("Light"),
            .percent("blacks", "Blacks", 0, -100...100, "Where the darkest parts end up: down is deeper, up is faded").in("Light"),
            .percent("temperature", "Temperature", 0, -100...100, "Cooler or warmer light").in("Color"),
            .percent("tint", "Tint", 0, -100...100, "Greener or pinker light").in("Color"),
            .percent("vibrance", "Vibrance", 0, -100...100, "Strengthens pale colors most and is careful with skin").in("Color"),
            .percent("saturation", "Saturation", 0, -100...200, "Strength of all colors; -100 is black and white").in("Color"),
        ],
        presets: [
            EffectPreset("Punchy", ["contrast": 28, "shadows": 15, "blacks": -10, "vibrance": 32]),
            EffectPreset("Bring Back Detail", ["highlights": -70, "shadows": 65, "contrast": 10, "vibrance": 20]),
            EffectPreset("Golden Hour", ["exposure": 0.25, "temperature": 45, "tint": 8, "shadows": 20, "vibrance": 25]),
            EffectPreset("Cold Morning", ["temperature": -45, "tint": -4, "contrast": 12, "saturation": -20]),
            EffectPreset("Bright and Airy", ["exposure": 0.6, "contrast": -20, "shadows": 40, "whites": 55, "saturation": -5]),
        ],
        passes: areaSteps + [.run("adjust")],
        showcase: ["exposure": 0.45, "temperature": 45, "contrast": 12, "shadows": 40, "vibrance": 40],
        shader: tools + areas + """
        float4 adjust(FX fx, P p) {
          float4 c = fx.src(), k = fx.prev(); float3 v = plain(c);
          float area = clamp(dot(k.xy / max(k.z, 1e-3), float2(luma(v), 1.0)), 0.0, 1.0);
          v = toLinear(v);
          // The light: warmer is more red and less blue. Gray keeps its brightness.
          float3 light = exp2(p.temperature * float3(0.55, 0.0, -0.85) + p.tint * float3(0.2, -0.3, 0.2));
          v *= light / luma(light) * exp2(p.exposure);
          area = toGamma(toLinear(area) * exp2(p.exposure));
          // Pulled down, white stays nearly white, or skies would turn gray.
          float bright = p.highlights * smoothstep(0.35, 1.0, area) * (p.highlights < 0.0 ? 0.8 - 0.4 * smoothstep(0.85, 1.0, area) : 1.2);
          float dark = p.shadows * pow(1.0 - smoothstep(0.0, 0.65, area), 1.2) * 1.8;
          v *= exp2(bright + dark);
          v = toGamma(rollOff(v, exp2(max(p.exposure, 0.0) + max(p.highlights, 0.0) * 1.2) * max3(light.r, light.g, light.b) / luma(light)));
          v += p.blacks * 0.14 * pow(clamp(1.0 - v, 0.0, 1.0), 4.0) + p.whites * 0.18 * pow(clamp(v, 0.0, 1.0), 4.0);
          // Contrast on each channel alone makes colors stronger, on brightness alone it leaves them dull: half of both.
          float y = max(luma(v), 1e-4); v = mix(v * (contrasted(y, p.contrast) / y), contrasted(v, p.contrast), 0.6);
          float3 lab = rgb2oklab(fitted(v)); float strength = length(lab.yz), skin = smoothstep(0.75, 0.0, abs(atan2(lab.z, lab.y) - 0.95));
          float pale = 1.0 - smoothstep(0.03, 0.26, strength) * 0.85;
          lab.yz *= max(1.0 + p.saturation, 0.0) * max(1.0 + p.vibrance * pale * (p.vibrance > 0.0 ? 1.0 - 0.5 * skin : 1.0), 0.0) * (1.0 - 0.6 * min(bright, 0.0));
          return premul(lab2rgb(lab), c.a);
        }
        """)

    static let colorWheels = EffectDef(
        "colorWheels", "Color Wheels", .color,
        about: "Colors the shadows, the middle and the highlights separately, the way films are graded, and sets how bright each of them is.",
        tags: ["grade", "grading", "three-way", "lift gamma gain", "tint", "cinematic", "correction", "color grade", "shadows", "movie"],
        params: [
            .color("shadows", "Shadows", "#FFFFFF", "The color dark parts lean toward; white or gray changes nothing").in("Shadows"),
            .percent("shadowsAmount", "Shadows Amount", 50, 0...200, "How strongly").in("Shadows"),
            .color("midtones", "Midtones", "#FFFFFF", "The color the middle leans toward").in("Midtones"),
            .percent("midtonesAmount", "Midtones Amount", 50, 0...200, "How strongly").in("Midtones"),
            .color("highlights", "Highlights", "#FFFFFF", "The color bright parts lean toward").in("Highlights"),
            .percent("highlightsAmount", "Highlights Amount", 50, 0...200, "How strongly").in("Highlights"),
            .color("overall", "Overall", "#FFFFFF", "The color everything leans toward").in("Overall"),
            .percent("overallAmount", "Overall Amount", 50, 0...200, "How strongly").in("Overall"),
            .percent("lift", "Lift", 0, -100...100, "Darker or brighter shadows").in("Brightness"),
            .number("gamma", "Gamma", 1, 0.2...5, .none, "Darker or brighter middle; 1 changes nothing", slider: 0.4...2.5).in("Brightness"),
            .number("gain", "Gain", 1, 0...8, .none, "Darker or brighter highlights; 1 changes nothing", slider: 0...2).in("Brightness"),
        ],
        presets: [
            EffectPreset("Night City", ["shadows": "#0B5C7A", "shadowsAmount": 70, "highlights": "#FF9A4A", "highlightsAmount": 55, "gamma": 0.92]),
            EffectPreset("Warm Memory", ["shadows": "#7A3B2A", "shadowsAmount": 45, "midtones": "#FFB36B", "midtonesAmount": 35, "lift": 6]),
            EffectPreset("Green Dream", ["shadows": "#0F6B4F", "shadowsAmount": 55, "highlights": "#E8F2A0", "highlightsAmount": 60, "gain": 1.08]),
            EffectPreset("Violet Hour", ["shadows": "#3B2BB8", "shadowsAmount": 60, "midtones": "#C86BFF", "midtonesAmount": 25, "highlights": "#FFC2B0", "highlightsAmount": 60]),
        ],
        showcase: ["shadows": "#0B5C7A", "shadowsAmount": 90, "highlights": "#FF9A4A", "highlightsAmount": 80],
        shader: tools + """
        float4 effect(FX fx, P p) {
          float4 c = fx.src(); float3 v = plain(c) * p.gain;
          v = pow(max(v + p.lift * 0.4 * (1.0 - v), 0.0), 1.0 / p.gamma);
          float top = pow(max(p.gain, 1.0), 1.0 / p.gamma);
          float3 lab = rgb2oklab(toGamma(rollOff(toLinear(v), toLinear(top))));
          float dark = 1.0 - smoothstep(0.12, 0.62, lab.x), bright = smoothstep(0.55, 1.0, lab.x);
          float2 lean = rgb2oklab(p.shadows.rgb).yz * p.shadowsAmount * dark + rgb2oklab(p.midtones.rgb).yz * p.midtonesAmount * (1.0 - dark - bright)
            + rgb2oklab(p.highlights.rgb).yz * p.highlightsAmount * bright + rgb2oklab(p.overall.rgb).yz * p.overallAmount;
          return premul(lab2rgb(float3(lab.x, lab.yz + lean * 0.75)), c.a);
        }
        """)

    static let curves = EffectDef(
        "curves", "Curves", .color,
        about: "Bends the tones with a curve for the whole picture and one each for red, green and blue: raise a part of the curve to brighten the tones there.",
        tags: ["rgb curves", "tone curve", "contrast", "brightness", "grade", "s-curve", "correction"],
        params: [
            .curve("all", "All", "Brightness: left is dark, right is bright"),
            .curve("red", "Red", "Up adds red, down adds cyan"),
            .curve("green", "Green", "Up adds green, down adds pink"),
            .curve("blue", "Blue", "Up adds blue, down adds yellow"),
            .toggle("keepColors", "Keep Colors", false, "The first curve changes only the brightness, so contrast doesn't make colors stronger"),
        ],
        presets: [
            EffectPreset("Soft Contrast", ["all": .curve([Vec2(0, 0), Vec2(0.25, 0.17), Vec2(0.75, 0.84), Vec2(1, 1)])]),
            EffectPreset("Matte", ["all": .curve([Vec2(0, 0.13), Vec2(0.28, 0.27), Vec2(0.72, 0.76), Vec2(1, 0.94)])]),
            EffectPreset("Slide Film", ["all": .curve([Vec2(0, 0), Vec2(0.22, 0.15), Vec2(0.7, 0.8), Vec2(1, 1)]), "red": .curve([Vec2(0, 0), Vec2(0.3, 0.26), Vec2(0.7, 0.78), Vec2(1, 1)]),
                                        "blue": .curve([Vec2(0, 0.12), Vec2(0.5, 0.48), Vec2(1, 0.86)])]),
            EffectPreset("Turned Over", ["all": .curve([Vec2(0, 0.05), Vec2(0.45, 0.95), Vec2(0.7, 0.35), Vec2(1, 1)])]),
        ],
        showcase: ["all": .curve([Vec2(0, 0), Vec2(0.25, 0.12), Vec2(0.7, 0.9), Vec2(1, 1)])],
        shader: tools + """
        float4 effect(FX fx, P p) {
          float4 c = fx.src(); float3 v = clamp(plain(c), 0.0, 1.0);
          if (p.keepColors) { float y = max(luma(v), 1e-4); v = fitted(v * (fx.curve(p.all, y) / y) + fx.curve(p.all, 0.0) * (1.0 - smoothstep(0.0, 0.05, y))); }
          else v = float3(fx.curve(p.all, v.r), fx.curve(p.all, v.g), fx.curve(p.all, v.b));
          return premul(float3(fx.curve(p.red, v.r), fx.curve(p.green, v.g), fx.curve(p.blue, v.b)), c.a);
        }
        """)

    static let levels = EffectDef(
        "levels", "Levels", .color,
        about: "Sets which tone becomes black and which becomes white, and how bright the middle is; the quick cure for flat, hazy or too dark clips.",
        tags: ["black point", "white point", "brightness", "gamma", "contrast", "haze", "correction"],
        params: [
            .percent("black", "Black Point", 0, 0...100, "Everything darker than this becomes black"),
            .percent("white", "White Point", 100, 0...100, "Everything brighter than this becomes white"),
            .number("middle", "Middle", 1, 0.1...10, .none, "Above 1 brightens the middle, below 1 darkens it", slider: 0.3...3),
            .percent("darkest", "Darkest", 0, 0...100, "How dark black ends up: raise it for a faded look"),
            .percent("brightest", "Brightest", 100, 0...100, "How bright white ends up"),
            .choice("channel", "Channel", "all", [("all", "All"), ("red", "Red"), ("green", "Green"), ("blue", "Blue")], "Change one color channel alone to add or remove a tint"),
        ],
        presets: [
            EffectPreset("Clear Haze", ["black": 9, "white": 90, "middle": 1.05]),
            EffectPreset("Lift the Dark", ["middle": 1.6]),
            EffectPreset("Faded", ["darkest": 14, "brightest": 93]),
            EffectPreset("Hard", ["black": 22, "white": 76]),
        ],
        showcase: ["middle": 1.7, "black": 4, "white": 82],
        shader: """
        float4 effect(FX fx, P p) {
          float4 c = fx.src(); float3 v = plain(c);
          float3 w = clamp((v - p.black) / max(p.white - p.black, 0.002), 0.0, 1.0);
          w = mix(float3(p.darkest), float3(p.brightest), pow(w, 1.0 / p.middle));
          return premul(p.channel == 0 ? w : select(v, w, int3(1, 2, 3) == p.channel), c.a);
        }
        """)

    static let hueSaturation = EffectDef(
        "hueSaturation", "Hue & Saturation", .color,
        about: "Turns all colors around the color circle, makes them stronger or paler, or gives the whole picture a single hue; keyframe the hue for a color cycle.",
        tags: ["color shift", "hue rotate", "vivid", "desaturate", "colorize", "tint", "correction", "change color", "rainbow", "vibrant", "faded"],
        params: [
            .angle("hue", "Hue", 0, "Turns every color by this much; 180° is the opposite color"),
            .percent("saturation", "Saturation", 0, -100...300, "-100 is black and white, 100 twice as strong"),
            .percent("brightness", "Brightness", 0, -100...100, "Toward black or white"),
            .toggle("colorize", "One Color", false, "Gives everything the color below"),
            .color("color", "Color", "#3E7BFF", "Its hue and strength color the whole picture").when("colorize", "true"),
        ],
        presets: [
            EffectPreset("Vivid", ["saturation": 55]), EffectPreset("Opposite", ["hue": 180]), EffectPreset("Pale", ["saturation": -55, "brightness": 12]),
            EffectPreset("All Blue", ["colorize": true, "color": "#3E7BFF"]), EffectPreset("Third Turn", ["hue": 120, "saturation": 20]),
        ],
        showcase: ["hue": -75, "saturation": 20],
        shader: tools + """
        float4 effect(FX fx, P p) {
          float4 c = fx.src(); float3 lab = rgb2oklab(clamp(plain(c), 0.0, 1.0));
          // One color: strongest in the middle tones, so black and white stay clean.
          if (p.colorize) lab.yz = rgb2oklab(p.color.rgb).yz * clamp(lab.x * (1.0 - lab.x) * 4.0, 0.0, 1.0);
          lab.yz = turn(lab.yz, p.hue) * (1.0 + p.saturation);
          float b = p.brightness; lab = b > 0.0 ? mix(lab, float3(1.0, 0.0, 0.0), b) : lab * (1.0 + b);
          return premul(lab2rgb(lab), c.a);
        }
        """)

    static let whiteBalance = EffectDef(
        "whiteBalance", "White Balance", .color,
        about: "Removes a color cast: pick something in the picture that should be white or gray, and the light is corrected so that it is.",
        tags: ["temperature", "warm", "cold", "cool", "color cast", "neutral", "eyedropper", "gray point", "correction", "yellow light", "orange", "blue", "fix", "white", "indoor"],
        params: [
            .color("neutral", "Should Be Gray", "#F2CFA4", "Pick this from the picture: a wall, paper, a white shirt"),
            .percent("strength", "Strength", 100, 0...150, "100 makes the picked color fully neutral"),
            .percent("warmth", "Warmth", 0, -100...100, "Cooler or warmer on top of that, to taste"),
        ],
        presets: [
            EffectPreset("Candlelight", ["neutral": "#F5A85B", "strength": 85]), EffectPreset("Open Shade", ["neutral": "#C3D3EA"]), EffectPreset("Green Tubes", ["neutral": "#D9E8C4"]),
        ],
        showcase: ["neutral": "#B0A0E0"],
        shader: tools + """
        float4 effect(FX fx, P p) {
          float4 c = fx.src(); float3 v = plain(c), n = max(toLinear(p.neutral.rgb), 0.01);
          float3 light = pow(clamp(luma(n) / n, 0.1, 10.0), p.strength) * exp2(p.warmth * float3(0.45, 0.0, -0.7));
          light /= luma(light);
          // Parts the camera burned out hold no color to correct: they stay white.
          light = mix(light, float3(1.0), smoothstep(0.82, 1.0, min3(v.r, v.g, v.b)));
          return premul(toGamma(rollOff(toLinear(v) * light, max3(light.r, light.g, light.b))), c.a);
        }
        """)

    /// A first step for effects that choose parts of the picture by their hue: they read the color to go by from `fx.pass(0, fx.uv)`.
    static let evenHues = Pass.run("hues", scale: 0.5) { _ in 2 }
    static let hues = """
    // Video stores color in coarse blocks. Averaged over what looks alike around it, a thing is one color and keeps its outline.
    float4 hues(FX fx, P p) {
      bool first = fx.iter == 0; float3 v = first ? plain(fx.src()) : fx.prev().rgb; float4 sum = float4(v, 1.0) * 0.5;
      for (int i = 0; i < 16; i++) {
        float a = float(i) * 2.39996, k = sqrt((float(i) + 0.5) / 16.0) * (first ? 8.0 : 24.0); float2 uv = fx.uv + float2(cos(a), sin(a)) * k * fx.unit();
        float4 s = first ? fx.src(uv) : fx.prev(uv); float3 o = first ? plain(s) : s.rgb, d = o - v; sum += float4(o, 1.0) * s.a * exp(-dot(d, d) * 60.0);
      }
      return float4(sum.rgb / sum.a, 1.0);
    }

    """

    static let selectiveColor = EffectDef(
        "selectiveColor", "Selective Color", .color,
        about: "Changes one range of colors and leaves the rest alone: another hue for a dress, a deeper sky, calmer greens.",
        tags: ["secondary", "color replace", "change color", "hue range", "qualifier", "sky", "swap", "recolor", "replace", "shirt", "dress", "eyes", "paint"],
        params: [
            .color("color", "Color", "#E0427F", "Pick it from the picture: colors like this one are changed"),
            .angle("hue", "New Hue", -100, "Turns the chosen colors around the color circle", -360...360),
            .percent("saturation", "Saturation", 0, -100...200, "Stronger or paler"),
            .percent("brightness", "Brightness", 0, -100...100, "Brighter or darker"),
            .number("range", "Range", 40, 0...180, .degrees, "How different a color may be and still count").in("Range"),
            .number("softness", "Softness", 25, 0...120, .degrees, "How gradually the change fades out next to the range").in("Range"),
            .toggle("show", "Show Range", false, "Shows what is chosen in color, the rest dark").in("Range"),
        ],
        presets: [
            EffectPreset("Deeper Sky", ["color": "#4F8FD9", "hue": 8, "saturation": 45, "brightness": -25, "range": 38]),
            EffectPreset("Autumn Leaves", ["color": "#5E8F32", "hue": -70, "saturation": 35, "range": 26, "softness": 18]),
            EffectPreset("Calm Greens", ["color": "#5DA03C", "hue": 12, "saturation": -50, "range": 40]),
            EffectPreset("Red to Blue", ["color": "#E03224", "hue": -125, "range": 26]),
        ],
        passes: [evenHues, .run("effect")],
        shader: tools + hues + """
        float4 effect(FX fx, P p) {
          float4 c = fx.src(); float3 lab = rgb2oklab(clamp(plain(c), 0.0, 1.0));
          float k = inHues(rgb2oklab(clamp(fx.pass(0, fx.uv).rgb, 0.0, 1.0)), rgb2oklab(p.color.rgb), p.range, p.softness);
          if (p.show) return premul(lab2rgb(mix(float3(lab.x * 0.35, 0.0, 0.0), lab, k)), c.a);
          float3 to = float3(lab.x, turn(lab.yz, p.hue) * (1.0 + p.saturation));
          to = p.brightness > 0.0 ? mix(to, float3(1.0, 0.0, 0.0), p.brightness * 0.7) : to * (1.0 + p.brightness * 0.8);
          return premul(lab2rgb(mix(lab, to, k)), c.a);
        }
        """)

    static let colorPop = EffectDef(
        "colorPop", "Color Pop", .color,
        about: "Keeps one color and turns everything else gray, so a red coat or a yellow taxi stands out.",
        tags: ["splash", "one color", "isolate", "leave color", "black and white", "selective", "except", "red", "only", "keep color"],
        params: [
            .color("color", "Color to Keep", "#F0453C", "Pick it from the picture"),
            .number("range", "Range", 30, 0...180, .degrees, "How different a color may be and still stay"),
            .number("softness", "Softness", 24, 0...120, .degrees, "How gradually colors turn gray next to the range"),
            .percent("rest", "Color of the Rest", 0, 0...100, "How much color everything else keeps"),
            .percent("boost", "Boost", 25, 0...150, "Makes the kept color stronger"),
            .percent("contrast", "Gray Contrast", 15, -100...100, "Harder or softer grays"),
        ],
        presets: [
            EffectPreset("Red", ["color": "#F0453C"]), EffectPreset("Yellow", ["color": "#F5C518", "range": 22]), EffectPreset("Blue", ["color": "#2F7FE8", "range": 34]),
            EffectPreset("Green", ["color": "#3FA34D", "range": 34]), EffectPreset("Pink and Purple", ["color": "#D94FC4", "range": 34]),
        ],
        passes: [evenHues, .run("effect")],
        shader: tools + hues + """
        float4 effect(FX fx, P p) {
          float4 c = fx.src(); float3 v = clamp(plain(c), 0.0, 1.0), lab = rgb2oklab(v);
          float k = inHues(rgb2oklab(clamp(fx.pass(0, fx.uv).rgb, 0.0, 1.0)), rgb2oklab(p.color.rgb), p.range, p.softness);
          float3 rest = saturateColor(float3(contrasted(v, p.contrast)), p.rest), keep = lab2rgb(float3(lab.x, lab.yz * (1.0 + p.boost)));
          return premul(mixColor(rest, keep, k), c.a);
        }
        """)

    static let channelMixer = EffectDef(
        "channelMixer", "Channel Mixer", .color,
        about: "Builds the red, green and blue of the picture from parts of each other, for color swaps, two-color film looks and custom black and white.",
        tags: ["rgb", "swap channels", "color matrix", "false color", "two-strip"],
        params: [
            .percent("redFromRed", "Red", 100, -200...200, "Red taken from the picture's red").in("Red Is Made Of"),
            .percent("redFromGreen", "Green", 0, -200...200, "Red taken from the picture's green").in("Red Is Made Of"),
            .percent("redFromBlue", "Blue", 0, -200...200, "Red taken from the picture's blue").in("Red Is Made Of"),
            .percent("greenFromRed", "Red", 0, -200...200, "Green taken from the picture's red").in("Green Is Made Of"),
            .percent("greenFromGreen", "Green", 100, -200...200, "Green taken from the picture's green").in("Green Is Made Of"),
            .percent("greenFromBlue", "Blue", 0, -200...200, "Green taken from the picture's blue").in("Green Is Made Of"),
            .percent("blueFromRed", "Red", 0, -200...200, "Blue taken from the picture's red").in("Blue Is Made Of"),
            .percent("blueFromGreen", "Green", 0, -200...200, "Blue taken from the picture's green").in("Blue Is Made Of"),
            .percent("blueFromBlue", "Blue", 100, -200...200, "Blue taken from the picture's blue").in("Blue Is Made Of"),
        ],
        presets: [
            EffectPreset("Two-Color Film", ["greenFromGreen": 60, "greenFromBlue": 40, "blueFromGreen": 65, "blueFromBlue": 35, "redFromRed": 110, "redFromGreen": -10]),
            EffectPreset("Red and Blue Swapped", ["redFromRed": 0, "redFromBlue": 100, "blueFromRed": 100, "blueFromBlue": 0]),
            EffectPreset("Around the Circle", ["redFromRed": 0, "redFromGreen": 100, "greenFromGreen": 0, "greenFromBlue": 100, "blueFromBlue": 0, "blueFromRed": 100]),
            EffectPreset("Cleaner Colors", ["redFromRed": 130, "redFromGreen": -20, "redFromBlue": -10,
                                            "greenFromRed": -10, "greenFromGreen": 125, "greenFromBlue": -15, "blueFromRed": -5, "blueFromGreen": -25, "blueFromBlue": 130]),
        ],
        showcase: ["redFromRed": 0, "redFromBlue": 100, "blueFromRed": 100, "blueFromBlue": 0],
        shader: tools + """
        float4 effect(FX fx, P p) {
          float4 c = fx.src(); float3 v = plain(c);
          return premul(fitted(float3(dot(v, float3(p.redFromRed, p.redFromGreen, p.redFromBlue)), dot(v, float3(p.greenFromRed, p.greenFromGreen, p.greenFromBlue)),
                                      dot(v, float3(p.blueFromRed, p.blueFromGreen, p.blueFromBlue)))), c.a);
        }
        """)
}
