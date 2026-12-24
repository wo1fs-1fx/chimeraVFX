import EditCore

/// Looks made of color alone: film, prints, moods, false colors and tone tricks.
extension ColorEffects {
    /// More shader helpers, for looks that lay new colors over the brightness of the picture.
    static let paints = tools + """
    // A gray with the hue of a color in its middle tones. Black and white stay clean.
    static float3 toned(float gray, float3 color, float amount) {
      float l = rgb2oklab(float3(gray)).x;
      return lab2rgb(float3(l, rgb2oklab(color).yz * amount * clamp(l * (1.0 - l) * 4.4, 0.0, 1.0)));
    }
    static float3 bend(float3 l, float3 r) { return select(2.0 * l * r / (l + r), float3(0.0), l * r <= 1e-9); }
    // Five colors (in Oklab) at five places, joined by one smooth line that never overshoots them.
    static float3 colorPath(float t, thread float3* c, thread float* at) {
      for (int i = 1; i < 5; i++) at[i] = max(at[i], at[i - 1] + 0.002);
      if (t <= at[0]) return lab2rgb(c[0]);
      if (t >= at[4]) return lab2rgb(c[4]);
      int i = t > at[3] ? 3 : (t > at[2] ? 2 : (t > at[1] ? 1 : 0));
      float3 s[4]; for (int k = 0; k < 4; k++) s[k] = (c[k + 1] - c[k]) / (at[k + 1] - at[k]);
      float3 a = i == 0 ? s[0] : bend(s[i - 1], s[i]), b = i == 3 ? s[3] : bend(s[i], s[i + 1]);
      float h = at[i + 1] - at[i], u = (t - at[i]) / h, v = u * u, w = v * u;
      return lab2rgb((2.0 * w - 3.0 * v + 1.0) * c[i] + (w - 2.0 * v + u) * h * a + (3.0 * v - 2.0 * w) * c[i + 1] + (w - v) * h * b);
    }

    """

    static let blackWhite = EffectDef(
        "blackWhite", "Black & White", .color,
        about: "Turns the picture black and white like a photographer would: you decide how bright each color becomes, how hard the contrast is and whether the grays are toned.",
        tags: ["monochrome", "grayscale", "noir", "desaturate", "sepia", "silver", "bw", "white", "classic", "old movie", "film noir"],
        params: [
            .percent("contrast", "Contrast", 30, -100...100, "Hard or soft grays"),
            .percent("reds", "Reds", 0, -100...100, "How bright red parts become (skin, lips)").in("Colors"),
            .percent("yellows", "Yellows", 0, -100...100, "How bright yellow and orange parts become (skin, sand)").in("Colors"),
            .percent("greens", "Greens", 0, -100...100, "How bright green parts become (leaves)").in("Colors"),
            .percent("cyans", "Cyans", 0, -100...100, "How bright cyan parts become (water)").in("Colors"),
            .percent("blues", "Blues", 0, -100...100, "How bright blue parts become; down makes a dark, dramatic sky").in("Colors"),
            .percent("magentas", "Magentas", 0, -100...100, "How bright pink and purple parts become").in("Colors"),
            .percent("toning", "Toning", 0, 0...100, "How much of the tone color the grays take on").in("Tone"),
            .color("tone", "Tone Color", "#B98A55", "Brown for sepia, blue for a cold print").in("Tone").when("toning", over: 0),
        ],
        presets: [
            EffectPreset("Dark Sky", ["contrast": 45, "reds": 45, "yellows": 40, "greens": -15, "cyans": -70, "blues": -90, "magentas": -30]),
            EffectPreset("Soft Portrait", ["contrast": -5, "reds": 45, "yellows": 30, "blues": -20, "magentas": 20]),
            EffectPreset("Hard Night", ["contrast": 95, "reds": -15, "blues": -40]),
            EffectPreset("Sepia", ["contrast": 15, "toning": 75, "tone": "#B98A55"]),
            EffectPreset("Cold Print", ["contrast": 25, "toning": 55, "tone": "#4F7FB5"]),
        ],
        shader: paints + """
        float4 effect(FX fx, P p) {
          float4 c = fx.src(); float3 v = clamp(plain(c), 0.0, 1.0), h = rgb2hsv(v);
          // Every hue lies between two of the six colors.
          float k[6] = { p.reds, p.yellows, p.greens, p.cyans, p.blues, p.magentas }, x = h.x * 6.0; int i = int(x) % 6;
          float stops = mix(k[i], k[(i + 1) % 6], smoothstep(0.0, 1.0, fract(x))) * 2.2 * smoothstep(0.0, 0.65, h.y) * smoothstep(0.02, 0.15, h.z);
          float y = toGamma(shoulder(luma(toLinear(v)) * exp2(stops), exp2(max(stops, 0.0))));
          return premul(toned(contrasted(y, p.contrast), p.tone.rgb, p.toning), c.a);
        }
        """)

    static let splitTone = EffectDef(
        "splitTone", "Split Tone", .color,
        about: "Gives bright parts one tint and dark parts another, such as warm light over blue shadows, for an instant mood.",
        tags: ["grade", "tint", "cinematic", "warm highlights", "cool shadows", "mood", "moody", "aesthetic", "cyberpunk", "shadows"],
        params: [
            .percent("amount", "Amount", 60, 0...150, "How strong the tints are"),
            .color("highlights", "Highlights", "#FFB45E", "Tint of the bright parts"),
            .color("shadows", "Shadows", "#0E6A8C", "Tint of the dark parts"),
            .percent("balance", "Balance", 0, -100...100, "Left gives more of the picture to the shadows' tint, right to the highlights'"),
            .percent("color", "Original Color", 70, 0...150, "How much of the picture's own color stays under the tints"),
        ],
        presets: [
            EffectPreset("Amber and Ink", ["highlights": "#FFA84A", "shadows": "#1B2F6B", "amount": 80, "color": 45]),
            EffectPreset("Rose and Moss", ["highlights": "#FF9FB2", "shadows": "#2F5B3C", "amount": 75]),
            EffectPreset("Mint and Plum", ["highlights": "#A8F0D0", "shadows": "#5B2A6E", "amount": 80, "color": 50]),
            EffectPreset("Old Print", ["highlights": "#F3D9A8", "shadows": "#5A3A24", "amount": 90, "color": 10]),
        ],
        shader: tools + """
        float4 effect(FX fx, P p) {
          float4 c = fx.src(); float3 lab = rgb2oklab(clamp(plain(c), 0.0, 1.0));
          float k = smoothstep(0.25, 0.9, lab.x + p.balance * 0.35);
          float2 tint = mix(rgb2oklab(p.shadows.rgb).yz, rgb2oklab(p.highlights.rgb).yz, k) * p.amount * (1.0 - 0.45 * smoothstep(0.85, 1.0, lab.x));
          return premul(lab2rgb(float3(lab.x, lab.yz * p.color + tint)), c.a);
        }
        """)

    static let duotone = EffectDef(
        "duotone", "Duotone", .color,
        about: "Redraws the picture in two colors, one for the dark parts and one for the bright parts, like a bold poster or album cover.",
        tags: ["two color", "poster", "album cover", "tint", "monotone", "brand color", "two-tone", "aesthetic", "bold", "cyberpunk"],
        params: [
            .color("dark", "Dark Color", "#111A70", "Replaces black"),
            .color("light", "Light Color", "#FF86A0", "Replaces white"),
            .percent("contrast", "Contrast", 60, -100...100, "How clearly the two colors are separated"),
            .percent("balance", "Balance", 0, -100...100, "More of the dark or more of the light color"),
            .toggle("swap", "Swap", false, "Exchanges the two colors, like a negative"),
        ],
        presets: [
            EffectPreset("Coral Night", ["dark": "#141B4D", "light": "#FF7F6B"]), EffectPreset("Lemon Violet", ["dark": "#4A148C", "light": "#FFE94A"]),
            EffectPreset("Mint Plum", ["dark": "#3D0C45", "light": "#8CFFD2"]), EffectPreset("Hot Pink Cobalt", ["dark": "#1220A8", "light": "#FF6AC1"]),
            EffectPreset("Acid", ["dark": "#0B2B26", "light": "#C6FF3D"]), EffectPreset("Peach Wine", ["dark": "#4F0F2E", "light": "#FFD3B0"]),
            EffectPreset("Ice Midnight", ["dark": "#0A1230", "light": "#B8ECFF"]), EffectPreset("Cream Forest", ["dark": "#123524", "light": "#FFF1CF"]),
            EffectPreset("Red Alert", ["dark": "#16060A", "light": "#FF3B30"]), EffectPreset("Orange Teal", ["dark": "#003B49", "light": "#FFA24D"]),
            EffectPreset("Bubblegum", ["dark": "#5B4BDB", "light": "#FFC4E4", "contrast": 15]), EffectPreset("Blueprint", ["dark": "#0B3C91", "light": "#EAF4FF"]),
        ],
        shader: tools + """
        float4 effect(FX fx, P p) {
          float4 c = fx.src(); float y = clamp((rgb2oklab(clamp(plain(c), 0.0, 1.0)).x - 0.12) / 0.84, 0.0, 1.0);
          y = contrasted(pow(y, exp2(-p.balance * 1.5)), p.contrast); if (p.swap) y = 1.0 - y;
          // Opposite hues turn gray halfway: the mix gets its strength back.
          float3 a = rgb2oklab(p.dark.rgb), b = rgb2oklab(p.light.rgb), m = mix(a, b, y); float strong = length(m.yz), want = mix(length(a.yz), length(b.yz), y);
          m.yz *= mix(1.0, max(want / max(strong, 0.01), 1.0), 0.7 * smoothstep(0.0, 0.06, strong));
          return premul(lab2rgb(m), c.a);
        }
        """)

    static let gradientMap = EffectDef(
        "gradientMap", "Gradient Map", .color,
        about: "Replaces the brightness of the picture with five colors of your choice, from black to white, blended smoothly; good for posters, album art and dream worlds.",
        tags: ["recolor", "palette", "false color", "tritone", "poster", "colorize"],
        params: [
            .color("color1", "Darkest", "#0B0A2E", "What black turns into").in("Colors"), .color("color2", "Dark", "#274BA8", "The color of dark parts").in("Colors"),
            .color("color3", "Middle", "#1FB5A8", "The color of the middle tones").in("Colors"), .color("color4", "Bright", "#F9D65C", "The color of bright parts").in("Colors"),
            .color("color5", "Brightest", "#FFF7E3", "What white turns into").in("Colors"),
            .percent("place1", "Darkest", 0, 0...100, "Everything darker than this has the first color").in("Where They Sit"),
            .percent("place2", "Dark", 22, 0...100, "The brightness that gets the second color").in("Where They Sit"),
            .percent("place3", "Middle", 45, 0...100, "The brightness that gets the third color").in("Where They Sit"),
            .percent("place4", "Bright", 70, 0...100, "The brightness that gets the fourth color").in("Where They Sit"),
            .percent("place5", "Brightest", 100, 0...100, "Everything brighter than this has the last color").in("Where They Sit"),
        ],
        presets: [
            EffectPreset("Sunset", ["color1": "#160B39", "color2": "#6B1D7A", "color3": "#E0405E", "color4": "#FF9A3D", "color5": "#FFF0B8"]),
            EffectPreset("Pastel Arcade", ["color1": "#2A1A5E", "color2": "#7B4FD8", "color3": "#FF7AC6", "color4": "#8BE8F5", "color5": "#FFFFFF"]),
            EffectPreset("Toxic", ["color1": "#050B07", "color2": "#0F4D2E", "color3": "#3FBF3A", "color4": "#D4FF3A", "color5": "#FBFFE0"]),
            EffectPreset("Deep Sea", ["color1": "#020817", "color2": "#073B5C", "color3": "#0E8C9B", "color4": "#7FE0D0", "color5": "#F4FFF8"]),
            EffectPreset("Candy Stripe", ["color1": "#1B1464", "color2": "#FF3D7F", "color3": "#2B2BD6", "color4": "#FFD23F", "color5": "#FFF5F0", "place2": 25, "place3": 45, "place4": 68]),
        ],
        shader: paints + """
        float4 effect(FX fx, P p) {
          float4 c = fx.src();
          float3 k[5] = { rgb2oklab(p.color1.rgb), rgb2oklab(p.color2.rgb), rgb2oklab(p.color3.rgb), rgb2oklab(p.color4.rgb), rgb2oklab(p.color5.rgb) };
          float at[5] = { p.place1, p.place2, p.place3, p.place4, p.place5 };
          return premul(colorPath(clamp(luma(plain(c)), 0.0, 1.0), k, at), c.a);
        }
        """)

    static let oldPhoto = EffectDef(
        "oldPhoto", "Old Photo Tone", .color,
        about: "The brown, faded tones of a print from an old album, with yellowed paper that has aged unevenly toward its edges.",
        tags: ["sepia", "vintage", "antique", "album", "brown", "aged", "memory", "old", "yellowed", "history", "grandparents"],
        params: [
            .percent("fade", "Fading", 30, 0...100, "Blacks turn brown and lose their depth"),
            .color("ink", "Tone", "#6B4226", "Color of the dark parts"),
            .color("paper", "Paper", "#F2E2BF", "Color of the bright parts"),
            .percent("uneven", "Uneven Aging", 45, 0...100, "Pale, yellow patches that grow in from the edges"),
            .percent("color", "Original Color", 8, 0...100, "Leaves some of the picture's color, like a hand-colored print"),
            .percent("contrast", "Contrast", 30, -100...100, "Hard or soft tones"),
        ],
        presets: [
            EffectPreset("Brown Album", ["fade": 25, "ink": "#4A2712", "paper": "#F7E3B5", "uneven": 25, "contrast": 35, "color": 0]),
            EffectPreset("Left in the Sun", ["fade": 80, "uneven": 85, "paper": "#F6E7C8", "contrast": 0, "color": 18]),
            EffectPreset("Hand Colored", ["fade": 30, "color": 55, "uneven": 30]),
            EffectPreset("Blue Print", ["ink": "#12396B", "paper": "#EAF1F2", "fade": 20, "uneven": 30, "color": 0, "contrast": 30]),
        ],
        shader: paints + """
        float4 effect(FX fx, P p) {
          float4 c = fx.src(); float3 v = clamp(plain(c), 0.0, 1.0);
          // Early film hardly saw red: skies are bright, lips and skin dark.
          float y = contrasted(pow(toGamma(dot(toLinear(v), float3(0.14, 0.52, 0.34))), 0.85), p.contrast);
          float2 q = fx.pos / fx.px; float2 near = min(q, fx.size / fx.px - q);
          float edge_ = exp(-min(near.x, near.y) / 170.0) + 0.35 * exp(-length(near) / 260.0);
          float age = clamp(p.uneven * (edge_ * 1.1 + 0.5) * smoothstep(0.2, 0.8, fbm(q / 520.0 + 7.0, 4) + edge_ * 0.3), 0.0, 1.0);
          y = mix(y, 0.30 + 0.66 * y, age * 0.75);
          float3 ink = mix(p.ink.rgb * 0.22, p.ink.rgb, p.fade), paper = mix(p.paper.rgb, p.paper.rgb * float3(1.0, 0.93, 0.76), age);
          float3 k[5] = { rgb2oklab(ink), rgb2oklab(mix(ink, p.ink.rgb, 0.6)), rgb2oklab(mixColor(p.ink.rgb, paper, 0.42)), rgb2oklab(mixColor(p.ink.rgb, paper, 0.74)), rgb2oklab(paper) };
          float at[5] = { 0.0, 0.2, 0.48, 0.72, 0.98 }; float3 lab = rgb2oklab(colorPath(y, k, at));
          lab.yz += rgb2oklab(v).yz * p.color * (1.0 - 0.6 * age);
          return premul(lab2rgb(lab), c.a);
        }
        """)

    static let bleachBypass = EffectDef(
        "bleachBypass", "Bleach Bypass", .color,
        about: "Hard contrast and drained colors with a silvery sheen, as if the bleach was left out when the film was developed; made for war, crime and grit.",
        tags: ["silver", "gritty", "desaturated", "contrast", "war", "thriller", "metallic", "moody", "harsh", "grit", "crime"],
        params: [
            .percent("silver", "Silver", 80, 0...100, "How much black and white is laid over the color"),
            .percent("contrast", "Contrast", 30, -50...100, "Deeper blacks and brighter whites"),
            .percent("color", "Color Left", 55, 0...100, "How much color survives"),
            .percent("cold", "Cold or Warm", -15, -100...100, "Steel blue on the left, dust yellow on the right"),
            .percent("brightness", "Brightness", 0, -100...100, "Darker or brighter, before the hard contrast"),
        ],
        presets: [
            EffectPreset("Steel", ["silver": 90, "color": 30, "cold": -60]), EffectPreset("Desert War", ["silver": 75, "color": 50, "cold": 55, "contrast": 40]),
            EffectPreset("Light Touch", ["silver": 45, "contrast": 10, "color": 80, "cold": 0]), EffectPreset("Street Grit", ["silver": 100, "contrast": 65, "color": 40, "cold": 10]),
        ],
        shader: tools + """
        float4 effect(FX fx, P p) {
          float4 c = fx.src(); float3 v = toLinear(max(plain(c), 0.0)) * exp2(p.brightness * 1.5);
          // The silver left in the film is a second, black and white picture on top: it darkens what is dark and hardly touches the bright.
          float y = luma(v), k = 0.42 * p.silver, silver = pow((y + 0.006) / 0.13, k);
          v = mix(float3(y), v, p.color) * silver;
          float3 light = exp2(p.cold * float3(0.28, 0.05, -0.42)); v *= light / luma(light);
          v = contrasted(toGamma(rollOff(v, pow(1.0 / 0.13, k) * exp2(max(p.brightness, 0.0) * 1.5))), p.contrast);
          return premul(v, c.a);
        }
        """)

    static let crossProcess = EffectDef(
        "crossProcess", "Cross Process", .color,
        about: "Slide film developed in the wrong chemicals: glowing yellow-green highlights, blue shadows, loud colors and hard contrast.",
        tags: ["xpro", "slide film", "film", "analog", "green", "retro", "fashion", "90s", "aesthetic", "wrong colors"],
        params: [
            .percent("strength", "Strength", 75, 0...100, "How far the colors slide"),
            .color("highlights", "Highlights", "#F4F29A", "What white turns into"),
            .color("shadows", "Shadows", "#0A2A5C", "What black turns into"),
            .percent("contrast", "Contrast", 45, -50...100, "The wrong chemicals make it hard; down is gentler"),
            .percent("color", "Color", 25, -100...100, "Louder or quieter colors"),
        ],
        presets: [
            EffectPreset("Lime Summer", ["highlights": "#EFFF8A", "shadows": "#063A4A", "strength": 90]),
            EffectPreset("Magenta Slip", ["highlights": "#FFE0C2", "shadows": "#4A0F5E", "color": 15]),
            EffectPreset("Aqua Fashion", ["highlights": "#D6FFF0", "shadows": "#12235A", "contrast": 60, "color": 5]),
            EffectPreset("Expired Roll", ["highlights": "#FFD9A0", "shadows": "#1F4A3A", "contrast": 10, "color": -10, "strength": 85]),
        ],
        shader: tools + """
        float4 effect(FX fx, P p) {
          float4 c = fx.src(); float3 v = clamp(plain(c), 0.0, 1.0);
          float3 lo = p.shadows.rgb * 0.75 * p.strength, hi = mix(float3(1.0), p.highlights.rgb, p.strength);
          // Every channel gets its own curve: the steeper the less room it has between its new black and white.
          float3 w = float3(contrasted(v.r, p.contrast + 0.25 * p.strength), contrasted(v.g, p.contrast + 0.1 * p.strength), contrasted(v.b, p.contrast * 0.6 - 0.1 * p.strength));
          float3 lab = rgb2oklab(lo + (hi - lo) * w); lab.yz *= 1.0 + p.color;
          return premul(lab2rgb(lab), c.a);
        }
        """)

    static let fadedFilm = EffectDef(
        "fadedFilm", "Faded Film", .color,
        about: "Milky blacks, soft whites and gentle, slightly warm colors, like a print that has hung on the wall for years; calm and nostalgic.",
        tags: ["matte", "washed out", "vintage", "nostalgic", "soft", "indie", "lifted blacks", "aesthetic", "film look", "retro", "analog", "pastel", "90s", "old film"],
        params: [
            .percent("fade", "Fade", 55, 0...100, "How milky the blacks get"),
            .color("haze", "Fade Color", "#3A4463", "The tint of the lifted blacks"),
            .percent("warmth", "Warmth", 25, -100...100, "Cooler or warmer light"),
            .percent("color", "Color", -20, -100...100, "Paler or stronger colors"),
            .percent("contrast", "Contrast", 10, -100...100, "Of the picture under the fade"),
        ],
        presets: [
            EffectPreset("Dusty Rose", ["haze": "#5A3348", "warmth": 20, "color": -15, "fade": 60]), EffectPreset("Sea Air", ["haze": "#274F58", "warmth": -25, "color": -25]),
            EffectPreset("Attic Find", ["haze": "#4F3B22", "warmth": 60, "color": -35, "fade": 75]), EffectPreset("Barely There", ["fade": 25, "color": -10, "warmth": 10]),
        ],
        shader: tools + """
        float4 effect(FX fx, P p) {
          float4 c = fx.src(); float3 light = exp2(p.warmth * float3(0.32, 0.02, -0.5)); light /= luma(light);
          float3 v = contrasted(toGamma(rollOff(toLinear(max(plain(c), 0.0)) * light, max3(light.r, light.g, light.b))), p.contrast);
          float3 lab = rgb2oklab(v); lab.yz *= 1.0 + p.color; v = lab2rgb(lab);
          // Black dye fades first; white paper yellows and loses a little of its brightness.
          float3 lo = p.haze.rgb * p.fade * 0.95, hi = mix(float3(1.0), float3(0.97, 0.94, 0.87), p.fade);
          return premul(lo + (hi - lo) * v, c.a);
        }
        """)

    static let filmTone = EffectDef(
        "filmTone", "Film Tone", .color,
        about: "The rich look of a cinema print: deep colors, soft shoulders in the light, gently cool shadows and warm highlights; put it last on any clip that looks too digital.",
        tags: ["cinematic", "movie", "print film", "analog", "grade", "rich", "celluloid", "film look", "look", "hollywood"],
        params: [
            .percent("density", "Density", 60, 0...100, "Strong colors get deeper and darker instead of brighter"),
            .percent("contrast", "Contrast", 45, -50...100, "How steep the middle of the film's curve is"),
            .percent("warm", "Warm Highlights", 50, 0...100, "Bright parts lean toward gold"),
            .percent("cool", "Cool Shadows", 50, 0...100, "Dark parts lean toward teal"),
            .percent("highlights", "Highlight Softness", 60, 0...100, "Bright colors turn pale and roll off instead of glaring"),
            .percent("fade", "Soft Blacks", 15, 0...100, "Black never gets quite black"),
            .number("exposure", "Exposure", 0, -4...4, .none, "In stops, before the film", slider: -2...2),
        ],
        presets: [
            EffectPreset("Golden Matinee", ["warm": 95, "cool": 25, "density": 65, "exposure": 0.2]),
            EffectPreset("Night Print", ["contrast": 60, "cool": 95, "warm": 35, "density": 75, "exposure": -0.35]),
            EffectPreset("Soft Romance", ["contrast": 10, "fade": 55, "highlights": 95, "density": 35, "exposure": 0.25]),
            EffectPreset("Saturated Epic", ["density": 100, "contrast": 65, "highlights": 35, "fade": 0]),
        ],
        shader: tools + """
        float4 effect(FX fx, P p) {
          float4 c = fx.src(); float3 v = toLinear(max(plain(c), 0.0)) * exp2(p.exposure);
          // Dyes subtract light: what sets a color apart is that it lets less of the others through. Worked out in stops.
          float3 d = log2(v + 0.0015); float m = dot(d, float3(0.3, 0.5, 0.2)); float3 e = d - m;
          float strong = max3(e.r, e.g, e.b) - min3(e.r, e.g, e.b);
          d = m + e * (1.0 + 0.28 * p.density) - p.density * 0.16 * strong / (1.0 + 0.18 * strong);
          v = toGamma(rollOff(max(exp2(d) - 0.0015, 0.0), exp2(max(p.exposure, 0.0))));
          // One curve for each layer of the film, a little apart, so the ends pick up a tint.
          v = contrasted(v * 0.985, p.contrast * 0.75);
          float3 lab = rgb2oklab(v); float l = lab.x, bright = smoothstep(0.45, 0.95, l), dark = 1.0 - smoothstep(0.10, 0.55, l);
          lab.yz *= 1.0 - p.highlights * 0.7 * smoothstep(0.68, 1.0, l) - 0.25 * dark;
          lab.yz += p.warm * float2(0.010, 0.040) * bright * (1.0 - 0.35 * smoothstep(0.9, 1.0, l)) + p.cool * float2(-0.022, -0.028) * dark * smoothstep(0.0, 0.2, l + 0.06);
          lab.x = mix(lab.x, 0.17 + 0.83 * lab.x, p.fade * (1.0 - smoothstep(0.0, 0.6, l))) - 0.015 * p.highlights * smoothstep(0.85, 1.0, l);
          return premul(lab2rgb(lab), c.a);
        }
        """)

    static let tealOrange = EffectDef(
        "tealOrange", "Teal & Orange", .color,
        about: "The blockbuster grade: skin and lamps glow orange while shadows and backgrounds turn teal, so people stand out.",
        tags: ["cinematic", "blockbuster", "action", "grade", "skin", "complementary", "teal", "moody", "hollywood", "movie", "film look"],
        params: [
            .percent("amount", "Amount", 65, 0...100, "How far colors are pulled toward the pair"),
            .color("warm", "Warm Color", "#FF9247", "Reds, oranges and yellows gather here; skin should stay believable"),
            .color("cool", "Cool Color", "#0A8CA3", "Greens, blues and shadows gather here"),
            .percent("shadows", "Cool Shadows", 55, 0...100, "Tints gray shadows as well"),
            .percent("balance", "Balance", 0, -100...100, "Which colors in between go to which side"),
            .percent("contrast", "Contrast", 25, -50...100, "Harder or softer light and shade"),
        ],
        presets: [
            EffectPreset("Subtle", ["amount": 35, "shadows": 30, "contrast": 10]), EffectPreset("Action Poster", ["amount": 95, "shadows": 85, "contrast": 50]),
            EffectPreset("Desert Sky", ["warm": "#FFB05A", "cool": "#2C8FBF", "amount": 70, "balance": 25]),
            EffectPreset("Neon Alley", ["warm": "#FF5E6C", "cool": "#1273C4", "amount": 80, "shadows": 80, "contrast": 35]),
        ],
        shader: tools + """
        float4 effect(FX fx, P p) {
          float4 c = fx.src(); float3 lab = rgb2oklab(contrasted(clamp(plain(c), 0.0, 1.0), p.contrast));
          float2 a = lab.yz, warm = rgb2oklab(p.warm.rgb).yz, cool = rgb2oklab(p.cool.rgb).yz; warm /= max(length(warm), 0.02); cool /= max(length(cool), 0.02); float strong = length(a);
          float2 dir = a / max(strong, 1e-4);
          // Each color moves toward the nearer end of the pair and keeps its strength.
          float side = smoothstep(-0.75, 0.75, dot(dir, warm) - dot(dir, cool) + p.balance * 0.8);
          float2 to = mix(cool, warm, side) * strong * (1.0 + 0.15 * p.amount);
          a = mix(a, to, p.amount * 0.85 * smoothstep(0.0, 0.03, strong));
          // Grays: shadows go cool, the light a little warm.
          float gray = 1.0 - smoothstep(0.02, 0.12, strong) * 0.75, dark = 1.0 - smoothstep(0.15, 0.62, lab.x);
          a += (cool * 0.075 * dark * p.shadows + warm * 0.022 * smoothstep(0.5, 0.95, lab.x)) * gray * p.amount * 1.4;
          return premul(lab2rgb(float3(lab.x, a)), c.a);
        }
        """)

    static let dayForNight = EffectDef(
        "dayForNight", "Day for Night", .color,
        about: "Turns daylight into moonlight: darker, bluer and paler, with a black sky, while warm lamps and windows keep glowing.",
        tags: ["night", "moonlight", "american night", "blue", "dark", "evening", "moon", "scary", "night scene"],
        params: [
            .percent("darkness", "Darkness", 65, 0...100, "How deep the night is"),
            .color("moon", "Moonlight", "#7FA6E8", "Color of the light"),
            .percent("sky", "Dark Sky", 60, 0...100, "Darkens bright areas in the upper part of the picture"),
            .percent("color", "Color Left", 30, 0...100, "Little light, little color: how much is still seen"),
            .percent("lamps", "Keep Lamps", 90, 0...100, "Lamps, windows and signs go on shining: warm spots that are much brighter than what is around them"),
            .percent("contrast", "Contrast", 25, -50...100, "Harder moonlight"),
        ],
        presets: [
            EffectPreset("Full Moon", ["darkness": 50, "moon": "#A9C4F5", "contrast": 40, "color": 20]), EffectPreset("Pitch Dark", ["darkness": 95, "sky": 90, "lamps": 100]),
            EffectPreset("Green Night", ["moon": "#7FD0B8", "color": 20, "darkness": 70]), EffectPreset("Blue Hour", ["darkness": 35, "moon": "#6F8FF0", "sky": 25, "color": 55, "contrast": 0]),
        ],
        passes: [.run("meter", scale: 0.02), .run("light", scale: 0.25), .blur(scale: 0.25) { _ in 80 }, .run("effect")],
        shader: tools + meter + """
        float4 light(FX fx, P p) { float4 c = fx.src(); return float4(luma(toLinear(clamp(plain(c), 0.0, 1.0))) * c.a, 0.0, 0.0, c.a); }
        float4 effect(FX fx, P p) {
          float4 c = fx.src(); float3 v = clamp(plain(c), 0.0, 1.0), w = toLinear(v), moon = max(toLinear(p.moon.rgb), 0.02); moon /= luma(moon);
          // In the dark the eye sees blue-green best and hardly any color.
          float y = dot(w, float3(0.08, 0.57, 0.35));
          float3 night = mix(float3(y), w, p.color) * moon;
          float high = smoothstep(0.85, 0.05, fx.uv.y), sky = smoothstep(0.18, 0.75, y) * (0.35 + 0.65 * high) * p.sky;
          // A bright day has further to go than a dark one.
          float day = clamp(fx.pass(0, float2(0.5)).x / 0.5, 0.3, 1.2);
          night = contrasted(toGamma(night * exp2(-3.7 * p.darkness * day - 2.4 * sky)), p.contrast);
          float4 around = fx.prev(); float stands = luma(w) / (around.r / max(around.a, 1e-3) + 0.015);
          float lamp = smoothstep(2.2, 4.5, stands) * smoothstep(0.45, 0.9, max(v.r, v.g)) * smoothstep(-0.02, 0.25, v.r - v.b) * p.lamps;
          return premul(mixColor(fitted(night), v * float3(1.0, 0.93, 0.82), lamp), c.a);
        }
        """)
}
