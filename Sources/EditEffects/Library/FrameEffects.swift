import EditCore

enum FrameEffects {
    static let all: [EffectDef] = [FrameSteady.steady, vignette, cinemaBars, fillBars, dropShadow, outline, roundCorners, border, PaperEffects.instantPhoto, filmStrip, neonFrame, splitMirror,
                                    PaperEffects.tapedPhoto, PaperEffects.tornPaper, gridRepeat, viewfinder, PaperEffects.page] + FrameObjects.all + [floorReflection, longShadow, ExpressionControls.controls]

    /// Metal that the frames share: distances to cards and what they cover. Everything is in render pixels.
    static let frames = """
    // How much of a pixel is inside, from its distance to the edge.
    static float cover(float d) { return clamp(0.5 - d, 0.0, 1.0); }
    // The distance to a card with rounded corners; below 0 inside. smooth_ (0…1) lets the corners begin gently, like a pebble.
    static float card(float2 q, float2 half_, float r, float smooth_) {
      float most = min(half_.x, half_.y); r = min(r * (1.0 + 0.5 * smooth_), most); float n = 2.0 + 1.6 * smooth_;
      float2 d = abs(q) - half_ + r, o = max(d, 0.0); float m = max(o.x, o.y);
      return min(max(d.x, d.y), 0.0) + (m > 0.0 ? m * pow(pow(o.x / m, n) + pow(o.y / m, n), 1.0 / n) : 0.0) - r;
    }
    static float4 tint(float4 c, float a) { return float4(c.rgb * c.a, c.a) * a; } // a plain color, ready to lay over something
    // Where along a card's edge the nearest point lies: pixels clockwise from the middle of the top, and the whole way around.
    static float2 lap(float2 q, float2 half_, float r) {
      r = min(r, min(half_.x, half_.y)); float a = half_.x - r, b = half_.y - r, arc = r * PI * 0.5, quarter = a + arc + b, s; float2 p = abs(q);
      if (p.x > a && p.y > b) s = a + r * atan2(p.x - a, p.y - b);
      else if (half_.x - p.x < half_.y - p.y) s = a + arc + clamp(b - p.y, 0.0, b);
      else s = min(p.x, a);
      return float2(q.x >= 0.0 ? (q.y < 0.0 ? s : 2.0 * quarter - s) : (q.y < 0.0 ? 4.0 * quarter - s : 2.0 * quarter + s), 4.0 * quarter);
    }
    """

    /// How many steps, each twice as long as the one before, it takes to get this far. Steps can't know the render size, so this reckons with 4K.
    static func doublings(_ px: Double) -> Int { var n = 1; while Double(1 << n) < px * 2, n < 12 { n += 1 }; return n }

    /// Metal for the distance to the edge of titles and cutouts: every pixel learns where the nearest edge is
    /// by asking its neighbors, first far ones, then nearer and nearer ones. `flood` runs `doublings(reach) + 1` times.
    static let distances = """
    // The step from here to an edge that runs through this pixel. Far away means: not known yet.
    static float4 edgeStep(FX fx) {
      float2 e = fx.texel(); int out_ = fx.margin ? 0 : 1; // where the frame cuts something off is no edge
      float a = fx.src().a, l = fx.src(fx.uv - float2(e.x, 0), out_).a, r = fx.src(fx.uv + float2(e.x, 0), out_).a;
      float u = fx.src(fx.uv - float2(0, e.y), out_).a, d = fx.src(fx.uv + float2(0, e.y), out_).a;
      float2 g = float2(r - l, d - u) * 0.5; float steep = length(g);
      bool in_ = a >= 0.5, here = in_ != (l >= 0.5) || in_ != (r >= 0.5) || in_ != (u >= 0.5) || in_ != (d >= 0.5);
      if (!here || steep < 1e-3) return float4(9000.0, 9000.0, 0.0, 1.0);
      return float4(g / steep * clamp((0.5 - a) / steep, -0.75, 0.75), 0.0, 1.0); // half covered is where the edge is
    }
    static float4 askAround(FX fx, float reach) {
      float jump = max(ceil(reach * exp2(-float(fx.iter + 1))), 1.0); float2 best = 9000.0; float least = 1e9;
      for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
        float2 o = float2(x, y) * jump; float4 t = fx.prev(fx.uv + o / fx.size); float2 s = t.xy + o; float d = dot(s, s);
        if (t.a > 0.5 && d < least) { least = d; best = s; } // there is nothing to learn from beyond the texture
      }
      return float4(best, 0.0, 1.0);
    }
    """

    static let dropShadow = EffectDef(
        "dropShadow", "Drop Shadow", .frame,
        about: "A soft shadow behind titles, cutouts and smaller clips, which lifts them off the picture below.",
        tags: ["shadow", "depth", "lift", "title", "text", "3d", "glow", "cutout"],
        params: [
            .px("distance", "Distance", 26, 0...4000, "How far the shadow falls", slider: 0...200),
            .angle("angle", "Angle", 60, "Where it falls: 0 is right, 90 is straight down").when("distance", over: 0),
            .px("soft", "Softness", 32, 0...1000, "How blurred the shadow is", slider: 0...200),
            .percent("opacity", "Opacity", 72, 0...100, "How dark it is"),
            .color("color", "Color", "#0B0718", "A light color makes it a glow"),
            .percent("spread", "Spread", 0, 0...100, "Makes the shadow fuller and larger"),
            .toggle("only", "Shadow Only", false, "Hides the picture itself"),
        ],
        presets: [
            EffectPreset("Hard", ["soft": 0, "distance": 16, "opacity": 100, "angle": 45]), EffectPreset("Floating", ["distance": 130, "angle": 90, "soft": 130, "opacity": 45]),
            EffectPreset("Close", ["distance": 6, "soft": 14, "opacity": 70, "angle": 90]),
            EffectPreset("Halo", ["distance": 0, "soft": 80, "color": "#FFFFFF", "opacity": 90, "spread": 60]),
        ],
        passes: [.blur(scale: 0.5, input: -1) { $0["soft"] }, .run("effect")],
        margin: { $0["distance"] + $0["soft"] * 1.5 + 2 },
        stage: .cutout,
        showcase: ["distance": 46, "soft": 40, "opacity": 90],
        shader: frames + """
        float4 effect(FX fx, P p) {
          float2 at = fx.uv - float2(cos(p.angle), sin(p.angle)) * p.distance / fx.size;
          float a = mix(fx.src(at, 0).a, fx.prev(at).a, smoothstep(0.5, 3.0, p.soft));
          a = clamp(a * (1.0 + 4.0 * p.spread * p.spread) + a * p.spread, 0.0, 1.0);
          float4 shadow = tint(p.color, a * p.opacity);
          return p.only ? shadow : over(fx.src(), shadow);
        }
        """)

    static let longShadow = EffectDef(
        "longShadow", "Long Shadow", .frame,
        about: "A straight shadow that reaches far across the picture, or a solid block behind letters: flat posters, icons and retro titles.",
        tags: ["flat design", "extrude", "3d text", "retro", "poster", "icon", "block", "title"],
        params: [
            .px("length", "Length", 620, 0...2000, "How far it reaches", slider: 0...1200),
            .angle("angle", "Angle", 45, "Where it reaches: 0 is right, 90 is straight down"),
            .color("color", "Color", "#2A1F55", "Best a darker shade of what is below").when("paint", "color", "shade"),
            .percent("opacity", "Opacity", 55, 0...100, "How dark it is"),
            .percent("fade", "Fade", 100, 0...100, "Lets the far end disappear"),
            .choice("paint", "Paint", "color", [("color", "One Color"), ("picture", "Colors of the Edge"), ("shade", "Color, Darker Behind")],
                    "Colors of the Edge pulls the picture itself out into a block"),
            .toggle("only", "Shadow Only", false, "Hides the picture itself"),
        ],
        presets: [
            EffectPreset("Flat Icon", ["fade": 0, "length": 1400, "opacity": 26]),
            EffectPreset("Block Letters", ["length": 46, "fade": 0, "opacity": 100, "color": "#E8458B", "paint": "shade"]),
            EffectPreset("Pulled Out", ["length": 260, "fade": 100, "opacity": 100, "paint": "picture", "angle": 20]),
            EffectPreset("Low Sun", ["length": 1100, "angle": 12, "opacity": 50, "color": "#0A0A12"]),
        ],
        // Each step looks back towards the light four times as far as the one before, so a few of them cover any length.
        passes: [.run("reach", times: { (doublings($0["length"] / 2) + 1) / 2 }), .run("effect")],
        margin: { $0["length"] },
        stage: .cutout,
        shader: frames + """
        // Whether looking back towards the light meets the clip at all. There is room on every side of it, but the shadow needs only one.
        static bool shaded(FX fx, float2 way) {
          way = select(way, float2(1e-6), abs(way) < 1e-6); float2 e = 2.0 * fx.texel(), a = (fx.uv + e) / way, b = (fx.uv - 1.0 - e) / way, near = min(a, b), far = max(a, b);
          return max(max(near.x, near.y), 0.0) <= min(min(far.x, far.y), 1.0);
        }
        // x: how covered the thing is that throws the shadow here, y: how far away it is (0…1 of the length).
        float4 reach(FX fx, P p) {
          float2 way = float2(cos(p.angle), sin(p.angle)) * p.length / fx.size, best = 0.0; float most = 0.0, part = exp2(2.0 * float(fx.iter - fx.iters));
          if (!shaded(fx, way)) return float4(0.0, 0.0, 0.0, 1.0);
          for (int i = 0; i < 4; i++) {
            float d = part * float(i); float2 at = fx.uv - way * d, t = fx.iter == 0 ? float2(fx.src(at).a, 0.0) : fx.prev(at).xy; t.y += d;
            float weight = t.x * (1.0 - 0.5 * t.y); if (weight > most) { most = weight; best.y = t.y; } // the nearest thing that covers well
            best.x = max(best.x, t.x);
          }
          return float4(best, 0.0, 1.0);
        }
        float4 effect(FX fx, P p) {
          float2 dir = float2(cos(p.angle), sin(p.angle)); if (!shaded(fx, dir * p.length / fx.size)) return 0.0;
          float4 s = fx.prev(), c = fx.src();
          float4 ink = p.color;
          if (p.paint == 1) { // a little inside the edge, where the colors are full
            float4 sum = 0.0; for (int i = 1; i < 5; i++) sum += fx.src(fx.uv - dir * (s.y * p.length + float(i) * 2.0 * fx.px) / fx.size);
            ink = float4(plain(sum) * (1.0 - 0.35 * s.y), 1.0);
          }
          if (p.paint == 2) ink.rgb *= 1.0 - 0.55 * s.y;
          float4 shadow = tint(ink, s.x * p.opacity * (1.0 - p.fade * s.y));
          return p.only ? shadow : over(c, shadow);
        }
        """)

    static let outline = EffectDef(
        "outline", "Outline", .frame,
        about: "An even line around titles, cutouts and smaller clips, up to very wide ones: stickers, comics and readable captions.",
        tags: ["stroke", "contour", "sticker", "border", "edge", "text", "title", "comic", "cutout"],
        params: [
            .px("width", "Width", 16, 0...600, "How thick the line is", slider: 0...80),
            .color("color", "Color", "#0B0B0F", "The color of the line next to the picture"),
            .choice("place", "Place", "outside", [("outside", "Outside"), ("center", "Centered"), ("inside", "Inside")], "On which side of the edge the line runs"),
            .px("second", "Second Outline", 0, 0...600, "The width of another line next to the first", slider: 0...80),
            .color("secondColor", "Second Color", "#241A3D", "The color of the other line").when("second", over: 0),
            .px("soft", "Softness", 0, 0...300, "Blurs the outer edge", slider: 0...60),
            .px("gap", "Gap", 0, 0...300, "Keeps the line away from the picture", slider: 0...40).when("place", "outside", "inside"),
            .toggle("only", "Outline Only", false, "Hides the picture itself"),
        ],
        presets: [
            EffectPreset("Sticker", ["width": 26, "color": "#FFFFFF", "second": 3, "secondColor": "#00000055"]), EffectPreset("Comic", ["width": 9, "second": 12, "secondColor": "#FFE14A"]),
            EffectPreset("Hollow", ["width": 7, "color": "#FFFFFF", "place": "center", "only": true]),
            EffectPreset("Echo Line", ["width": 5, "gap": 16, "color": "#FF4FA3"]),
            EffectPreset("Soft Glow", ["width": 34, "soft": 60, "color": "#7DE7FF"]),
        ],
        passes: [.run("edges"), .run("flood", times: { doublings($0["width"] + $0["second"] + $0["gap"] + $0["soft"] + 4) + 1 }), .run("effect")],
        margin: { $0["width"] + $0["second"] + $0["gap"] + $0["soft"] + 3 },
        stage: .title,
        shader: frames + distances + """
        float4 edges(FX fx, P p) { return edgeStep(fx); }
        float4 flood(FX fx, P p) { return askAround(fx, p.width + p.second + p.gap + p.soft + 4.0); }
        // A line between two distances from the edge. Its far side can be soft.
        static float line(float d, float from, float to, float soft) {
          if (to <= from) return 0.0;
          return clamp(d - from + 0.5, 0.0, 1.0) * (soft > 0.5 ? smoothstep(to + soft, to - min(soft, to - from), d) : clamp(to - d + 0.5, 0.0, 1.0));
        }
        float4 effect(FX fx, P p) {
          float4 c = fx.src(); float d = min(length(fx.prev().xy), 8000.0) * ((c.a >= 0.5) == (p.place == 2) ? 1.0 : -1.0); // counted away from the edge
          float from = p.place == 1 ? -p.width * 0.5 : p.gap, to = from + p.width;
          // Without a gap the line goes on under the picture's soft edge, so nothing shines through between them.
          float first = p.width > 0.0 ? line(d, p.place != 1 && p.gap <= 0.0 ? -4.0 : from, to, p.second > 0.0 ? 0.0 : p.soft) : 0.0;
          float second = p.second > 0.0 ? line(d, p.width > 0.0 || p.gap > 0.0 ? to - 1.0 : -4.0, to + p.second, p.soft) : 0.0;
          float4 lines = over(tint(p.color, first), tint(p.secondColor, second));
          if (p.place == 0) return p.only ? lines * (1.0 - c.a) : over(c, lines);
          if (p.place == 2) lines *= c.a;
          return p.only ? lines : over(lines, c);
        }
        """)

    static let roundCorners = EffectDef(
        "roundCorners", "Rounded Corners", .frame,
        about: "Rounds the corners of the clip, with an optional border and shadow. Made for picture in picture and app-like layouts.",
        tags: ["radius", "card", "picture in picture", "pip", "mask", "squircle", "border", "webcam", "round edges", "inset"],
        params: [
            .px("radius", "Radius", 90, 0...4000, "How round they are; the largest values make a pill", slider: 0...540),
            .percent("smooth", "Smooth Corners", 60, 0...100, "Lets the curve begin gently instead of all at once"),
            .choice("corners", "Corners", "all", [("all", "All"), ("top", "Top"), ("bottom", "Bottom"), ("left", "Left"), ("right", "Right")], "Which corners are rounded"),
            .percent("size", "Size", 100, 1...100, "Makes the picture smaller, for instance to give a shadow room"),
            .px("border", "Border", 0, 0...400, "A line around the picture", slider: 0...40),
            .color("color", "Border Color", "#FFFFFF", "The color of the line around it").when("border", over: 0),
            .percent("shadow", "Shadow", 0, 0...100, "Falls on what is below, once the picture is smaller than the frame"),
        ],
        presets: [
            EffectPreset("Card", ["size": 86, "radius": 60, "shadow": 65]), EffectPreset("Framed", ["size": 88, "radius": 80, "border": 10, "shadow": 50]),
            EffectPreset("Pill", ["radius": 4000, "smooth": 0]), EffectPreset("Subtle", ["radius": 28]),
        ],
        margin: { $0["border"] + $0["shadow"] * 1.2 },
        showcase: ["size": 86, "border": 10, "shadow": 60],
        shader: DistortEffects.room + frames + """
        float4 effect(FX fx, P p) {
          float2 q = fx.pos - fx.size * 0.5, half_ = fx.size * 0.5 * p.size;
          bool on = p.corners == 0 || (p.corners == 1 && q.y < 0.0) || (p.corners == 2 && q.y > 0.0) || (p.corners == 3 && q.x < 0.0) || (p.corners == 4 && q.x > 0.0);
          float room = fx.margin || p.size < 0.999 ? 0.0 : p.border, d = card(q, half_ - room, on ? p.radius : 0.0, p.smooth); // a border needs its place inside a full frame
          float4 c = fx.src(fx.uv, 1); if (p.size < 0.999) c = fx.src((q / p.size) / fx.size + 0.5, 1);
          float4 back = 0.0;
          if (p.shadow > 0.0) {
            float reach = 70.0 * fx.px, s = card(q - float2(0.0, 16.0 * fx.px), half_ - room, max(on ? p.radius : 0.0, 30.0 * fx.px), p.smooth) - p.border;
            back.a = p.shadow * 0.7 * exp(-max(s + 20.0 * fx.px, 0.0) / reach * 2.2) * (fx.margin || p.size < 0.999 ? 1.0 : 0.0);
          }
          if (p.border > 0.0) back = over(tint(p.color, cover(d - p.border)), back);
          if (p.size > 0.999 && outside(fx.uv) && loose(fx)) return over(fx.src(), back); // the outline or shadow of a title is not part of the card
          return over(c * cover(d), back);
        }
        """)

    static let border = EffectDef(
        "border", "Border", .frame,
        about: "A frame line around the picture: plain, in two colors, double or dashed, standing still or on the move.",
        tags: ["frame", "stroke", "line", "edge", "dashed", "gradient", "double", "marching ants"],
        params: [
            .px("width", "Width", 26, 0...1000, "How thick the frame is", slider: 0...120),
            .choice("style", "Style", "gradient", [("solid", "Solid"), ("gradient", "Gradient"), ("double", "Double"), ("dashed", "Dashed"), ("corners", "Corners Only")],
                    "Corners Only leaves the sides open, like the marks in a camera"),
            .color("color", "Color", "#FF5F9E", "The color of the line, or where the gradient begins"),
            .color("second", "Second Color", "#6C5CFF", "Where the gradient ends, or the inner line").when("style", "gradient", "double"),
            .px("inset", "Inset", 0, -1000...2000, "How far inside the picture's edge it runs; below 0 around titles and smaller clips", slider: -60...200),
            .px("radius", "Rounding", 0, 0...2000, "Rounds the frame's corners", slider: 0...200),
            .px("dash", "Dash Length", 70, 2...2000, "How long a dash or a corner mark is", slider: 10...300).when("style", "dashed", "corners"),
            .number("speed", "Speed", 0.1, -10...10, .times, "Rounds per second for the gradient, dashes per second", slider: -2...2).when("style", "gradient", "dashed"),
        ],
        presets: [
            EffectPreset("White Line", ["style": "solid", "width": 6, "inset": 46, "color": "#FFFFFF"]),
            EffectPreset("Gallery", ["style": "double", "width": 34, "inset": 0, "color": "#F4EFE4", "second": "#8C7B5A"]),
            EffectPreset("Marching Dashes", ["style": "dashed", "width": 8, "inset": 40, "color": "#FFFFFF", "dash": 44, "speed": 1]),
            EffectPreset("Focus Corners", ["style": "corners", "width": 8, "inset": 70, "color": "#FFFFFF", "dash": 120]),
            EffectPreset("Candy", ["style": "gradient", "width": 44, "radius": 60, "color": "#FFB3E6", "second": "#7AE0FF", "speed": 0.25]),
        ],
        animated: true,
        margin: { max(-$0["inset"], 0) + 2 },
        shader: frames + """
        float4 effect(FX fx, P p) {
          float2 q = fx.pos - fx.size * 0.5, half_ = max(fx.size * 0.5 - p.inset, 1.0);
          float d = card(q, half_, p.radius, 0.0), line = cover(d) * cover(-d - p.width); float4 ink = p.color;
          float2 t = lap(q, half_ - p.width * 0.5, max(p.radius - p.width * 0.5, 0.0)); // along the middle of the line
          if (p.style == 1) {
            // Runs once around and comes back to where it began.
            float2 n = normalize(q / half_); float a = atan2(n.y, n.x) / TAU - p.speed * fx.time; float k = 0.5 + 0.5 * cos(a * TAU);
            ink = float4(mixColor(p.color.rgb, p.second.rgb, k), mix(p.color.a, p.second.a, k));
          }
          else if (p.style == 2) { // a strong line outside, a fine one inside
            line = cover(d) * cover(-d - p.width * 0.5) + cover(d + p.width * 0.8) * cover(-d - p.width); ink = mix(p.color, p.second, step(p.width * 0.65, -d));
          }
          else if (p.style == 3) {
            // A whole number of dashes fits around, so there is no broken one.
            float n = max(round(t.y / (p.dash * 1.7)), 1.0), one = t.y / n, x = (fract(t.x / one - p.speed * fx.time) - 0.5) * one; line *= cover(abs(x) - one * 0.3);
          }
          else if (p.style == 4) { float2 far = half_ - abs(q); line *= cover(max(far.x, far.y) - p.dash); }
          float4 c = fx.src();
          if (p.radius > 0.0 && p.inset <= 0.0 && p.style != 4) c *= cover(d); // nothing of the picture sticks out of a round frame
          return over(tint(ink, line), c);
        }
        """)

    static let neonFrame = EffectDef(
        "neonFrame", "Neon Frame", .frame,
        about: "A glowing line of light races around the edge of the picture and throws its color on it.",
        tags: ["glow", "light", "led", "border", "animated", "laser", "gaming", "stream", "overlay", "cyber"],
        params: [
            .percent("glow", "Glow", 70, 0...200, "How bright and wide the light spreads"),
            .color("color", "Color", "#FF2E9A", "The color of the light itself"), .color("second", "Tail Color", "#3B5BFF", "What it fades to behind it"),
            .number("speed", "Speed", 0.35, -10...10, .times, "Rounds per second", slider: -2...2),
            .integer("lights", "Lights", 2, 1...12, "How many race after each other"),
            .percent("tail", "Tail", 80, 1...100, "How long each light trails; at 100 the ring is closed"),
            .px("width", "Line Width", 9, 1...200, "How thick the glowing line is", slider: 1...40),
            .px("inset", "Inset", 54, -1000...2000, "How far inside the picture's edge it runs; below 0 around titles and smaller clips", slider: -60...200),
            .px("radius", "Rounding", 46, 0...2000, "How round its corners are", slider: 0...300),
        ],
        presets: [
            EffectPreset("Steady Ring", ["speed": 0.15, "tail": 100, "lights": 1, "second": "#FF7A2E"]),
            EffectPreset("Comet", ["lights": 1, "tail": 45, "speed": 0.6, "color": "#BFF6FF", "second": "#1466FF", "glow": 110]),
            EffectPreset("Four Corners", ["lights": 4, "tail": 40, "speed": 0.25, "color": "#B6FF3B", "second": "#00D9A3"]),
            EffectPreset("Slow Fire", ["lights": 3, "tail": 100, "speed": 0.12, "color": "#FFC23B", "second": "#FF2A1F", "width": 12]),
        ],
        // The lit line, then its glow near and far. A real blur, so the light also spreads past its own ends.
        passes: [.run("tube", scale: 0.5), .blur(scale: 0.25) { 14 + $0["width"] * 1.5 + $0["glow"] * 0.2 }, .blur(scale: 0.125, input: 0) { 90 + $0["glow"] * 1.6 }, .run("effect")],
        animated: true,
        margin: { max(-$0["inset"], 0) + 100 + $0["glow"] * 1.6 }, poster: 0.6,
        shader: frames + """
        // Color and strength of the light at a place on the line, and how far (in reference pixels) the line's middle is.
        static float4 light(FX fx, P p, thread float& d) {
          float2 q = fx.pos - fx.size * 0.5, half_ = max(fx.size * 0.5 - p.inset, 2.0), t = lap(q, half_, p.radius);
          d = abs(card(q, half_, p.radius, 0.0)) / fx.px;
          // Behind each light its tail fades; a closed ring flows from one color to the other and back.
          float n = float(p.lights), x = fract((p.speed * fx.time - t.x / t.y) * n), k = 0.5 - 0.5 * cos(x * TAU), lit = 1.0 - 0.45 * k;
          if (p.tail < 0.995) {
            float ahead = (1.0 - x) * t.y / n / fx.px, w = p.width / fx.px * 0.5, near = smoothstep(w + 0.8, w - 0.8, length(float2(ahead, d))); // the front is round
            lit = max(pow(clamp(1.0 - x / p.tail, 0.0, 1.0), 1.4), near); k = smoothstep(0.0, 0.8, x / p.tail) * (1.0 - near);
          }
          return float4(toLinear(mixColor(p.color.rgb, p.second.rgb, k)), lit);
        }
        float4 tube(FX fx, P p) { float d; float4 l = light(fx, p, d); return float4(l.rgb * l.a * smoothstep(1.5, -1.0, d - p.width / fx.px * 0.5), 1.0); }
        float4 effect(FX fx, P p) {
          float d, w = p.width / fx.px * 0.5; float4 l = light(fx, p, d), c = fx.src(); float3 v = toLinear(c.rgb);
          float3 near = fx.pass(1, fx.uv).rgb * (30.0 + w * 3.0) / (w * 2.0 + 2.0), far = fx.pass(2, fx.uv).rgb * (150.0 + p.glow * 100.0) / (w * 2.0 + 2.0);
          float hot = smoothstep(w + 0.8, w - 0.8, d) * clamp(l.a * 1.3, 0.0, 1.0);
          // The picture gets a little darker around the line, as the eye does it with something this bright. The light colors what it
          // falls on and hangs in the air; the line itself is nearly white where it burns strongest.
          float3 air = (near * 0.6 + far * 0.2) * p.glow;
          v *= 1.0 - 0.5 * min(p.glow, 1.0) * (0.3 + 0.7 * exp(-d / 170.0));
          v = v * (1.0 + (near + far * 3.0) * p.glow) + air + l.rgb * 0.05 * smoothstep(w + 1.0, w - 1.0, d);
          v = mix(v, l.rgb * 1.1 + 0.8 * l.a * l.a * l.a, hot);
          float a = max(max(c.a, hot), toGamma(clamp(float3(max3(air.r, air.g, air.b)), 0.0, 1.0)).r);
          return float4(toGamma(clamp(v, 0.0, 1.0)), a);
        }
        """)

    static let vignette = EffectDef(
        "vignette", "Vignette", .frame,
        about: "Darkens or tints the picture towards its edges, which pulls the eye to the middle.",
        tags: ["dark edges", "corners", "lens", "focus", "spotlight", "mood", "cinematic", "shade", "edges"],
        params: [
            .percent("amount", "Amount", 72, 0...100, "How dark the corners get"),
            .percent("size", "Size", 34, 0...150, "How large the clear middle is"),
            .percent("soft", "Softness", 80, 0...200, "How gently it begins"),
            .percent("round", "Roundness", 50, 0...100, "0 follows the frame, 50 is an oval, 100 a circle"),
            .color("color", "Color", "#05030B", "White or a warm tone gives a dream or an old photo"),
            .percent("keep", "Keep Highlights", 25, 0...100, "Bright things stay bright, as in a real lens"),
            .spot("center", "Center", 50, 50, "What stays clear"),
        ],
        presets: [
            EffectPreset("Subtle", ["amount": 45, "size": 45, "soft": 100]), EffectPreset("Spotlight", ["amount": 96, "size": 28, "soft": 36, "round": 100, "keep": 0]),
            EffectPreset("Dreamy White", ["color": "#FFFFFF", "amount": 80, "size": 45, "keep": 0]),
            EffectPreset("Old Photo", ["color": "#2B1503", "amount": 88, "size": 30, "soft": 95, "keep": 10]),
            EffectPreset("Tunnel Vision", ["amount": 100, "size": 12, "soft": 60, "round": 70, "keep": 0]),
        ],
        shader: """
        float4 effect(FX fx, P p) {
          // From a rounded frame to an oval to a circle; 1 is where the corner is.
          float2 q = (fx.uv - p.center) * 2.0, wide = float2(fx.aspect, 1.0) / length(float2(fx.aspect, 1.0)) * 1.41421;
          q *= mix(float2(1.0), wide, max(p.round * 2.0 - 1.0, 0.0)); float n = 2.0 + 6.0 * pow(max(1.0 - p.round * 2.0, 0.0), 1.5);
          float2 a = abs(q); float r = pow(pow(a.x, n) + pow(a.y, n), 1.0 / n) / pow(2.0, 1.0 / n);
          float x = clamp((r - p.size) / max(p.soft, 0.002), 0.0, 1.0), k = p.amount * x * x * (3.0 - 2.0 * x);
          float4 c = fx.src(); float3 v = plain(c);
          k *= 1.0 - p.keep * smoothstep(0.45, 1.0, luma(v)) * 0.8;
          return premul(mix(v, p.color.rgb, k * p.color.a), c.a);
        }
        """)

    static let cinemaBars = EffectDef(
        "cinemaBars", "Cinema Bars", .frame,
        about: "Bars that give the picture a cinema, television, square or phone shape. Keyframe the amount to slide them in.",
        tags: ["letterbox", "widescreen", "black bars", "aspect ratio", "2.39", "pillarbox", "square", "vertical", "film", "cinematic", "video format"],
        params: [
            .choice("ratio", "Shape", "239", [("239", "2.39 : 1, Wide Cinema"), ("200", "2 : 1, Series"), ("185", "1.85 : 1, Cinema"), ("169", "16 : 9"),
                                              ("43", "4 : 3, Old Television"), ("11", "1 : 1, Square"), ("916", "9 : 16, Phone"), ("custom", "Custom")],
                    "The shape that stays open between the bars. In an upright video the cinema shapes take away as much as in a wide one"),
            .number("custom", "Custom Shape", 2.76, 0.1...10, .none, "Width divided by height", slider: 0.4...4).when("ratio", "custom"),
            .percent("amount", "Slide In", 100, 0...200, "0 is open, 100 the chosen shape, 200 completely closed"),
            .color("color", "Color", "#000000", "What the bars are made of; clear colors let the picture shine through"),
            .px("soft", "Softness", 0, 0...600, "Fades their edges", slider: 0...200),
            .angle("angle", "Slant", 0, "Tips the bars"),
        ],
        presets: [
            EffectPreset("Soft Dream", ["ratio": "185", "soft": 120]), EffectPreset("Square on White", ["ratio": "11", "color": "#FFFFFF"]),
            EffectPreset("Old Television", ["ratio": "43"]), EffectPreset("Slanted", ["angle": -7, "ratio": "200"]),
        ],
        shader: frames + """
        float4 effect(FX fx, P p) {
          float ratios[8] = { 2.39, 2.0, 1.85, 16.0 / 9.0, 4.0 / 3.0, 1.0, 9.0 / 16.0, p.custom }, want = ratios[clamp(p.ratio, 0, 7)];
          if (p.ratio < 3 && fx.aspect < 1.0) want *= fx.aspect * 9.0 / 16.0; // a real 2.39 would leave a narrow strip of an upright video
          bool flat = want >= fx.aspect; // bars above and below, or left and right
          float whole = flat ? fx.size.y : fx.size.x, open = 0.5 * (flat ? fx.size.x / want : fx.size.y * want);
          float half_ = p.amount <= 1.0 ? mix(whole * 0.5 + p.soft, open, p.amount) : open * (2.0 - p.amount) - p.soft * (p.amount - 1.0);
          float2 q = turn(fx.pos - fx.size * 0.5, -p.angle); float d = abs(flat ? q.y : q.x) - half_;
          float k = p.soft < 1.0 ? cover(-d) : smoothstep(-p.soft, p.soft, d);
          if (want == fx.aspect && p.amount <= 1.0 && p.angle == 0.0) k = 0.0;
          return mix(fx.src(), float4(p.color.rgb, 1.0), k * p.color.a * fx.inside(fx.uv)); // not in the room a shadow may have made around the picture
        }
        """)

    static let fillBars = EffectDef(
        "fillBars", "Fill the Bars", .frame,
        about: "Fills the empty bars around a clip of another shape with a large, soft copy of it: for phone videos in a wide video, and for wide ones in an upright one.",
        tags: ["blurred background", "blur bars", "blurred bars", "remove black bars", "no black bars", "black bars", "blurred sides", "vertical video", "upright", "phone", "portrait", "landscape", "pillarbox", "letterbox", "aspect ratio", "canvas", "backdrop", "blanking fill"],
        params: [
            .px("blur", "Blur", 100, 0...800, "How soft the copy is", slider: 0...250),
            .percent("light", "Brightness", 65, 0...300, "A darker copy lets the clip stand out", slider: 0...130),
            .percent("color", "Saturation", 110, 0...400, "How colorful the copy is; 0 is gray", slider: 0...200),
            .percent("zoom", "Size", 115, 100...2000, "How large the copy is; at 100 it just fills the frame", slider: 100...300),
        ],
        presets: [
            EffectPreset("Bright", ["light": 100, "color": 130]), EffectPreset("Dark", ["light": 28]), EffectPreset("Gray", ["color": 0, "light": 45]),
            EffectPreset("Hardly Blurred", ["blur": 14, "zoom": 140, "light": 55]),
        ],
        passes: [.run("copy", scale: 0.25), .blur(scale: 0.25) { $0["blur"] }, .run("spread", scale: 0.25), .run("effect")], margin: { _ in .infinity }, stage: .upright,
        shader: """
        // What is left of the picture by its crop, as large as it takes to cover the frame. Past its ends it is mirrored, so that the blur always has something to work with.
        // What a mask leaves of it is in the middle, as far as there is enough on that side.
        float4 copy(FX fx, P p) {
          float2 part = max(fx.part.zw - fx.part.xy, 1e-3), size = part * fx.size, large = part * max(fx.whole.x / size.x, fx.whole.y / size.y) * p.zoom;
          float2 reach = 0.5 * fx.whole / fx.size / large, middle = max(reach, min((0.5 * (fx.shown.xy + fx.shown.zw) - fx.part.xy) / part, 1.0 - reach));
          return fx.src(fx.part.xy + fx.wrap(middle + (fx.uv - fx.middle) / large, 2) * part, 2);
        }
        // Where a mask has cut away more than the blur reaches over, the colors of what is left go on, those nearby more than others.
        float4 spread(FX fx, P p) {
          float4 near = fx.prev(fx.uv), sum = 0.0; if (near.a > 0.999) return near;
          for (int i = 0; i < 144; i++) {
            float2 at = fx.middle + ((float2(i % 12, i / 12) + 0.5) / 12.0 - 0.5) * fx.whole / fx.size, d = (at - fx.uv) * fx.size / fx.whole.y;
            float w = 1.0 / (dot(d, d) + 0.002); sum += fx.prev(at) * w * w;
          }
          return sum.a < 1e-4 ? near : near + sum / sum.a * (1.0 - near.a);
        }
        float4 effect(FX fx, P p) {
          float4 c = fx.src(), soft = fx.prev(fx.uv); if (!fx.margin || soft.a < 1e-4) return c; // it fills the frame, so there are no bars; or nothing of it shows
          float3 b = plain(soft); b = clamp(mix(float3(luma(b)), b, p.color) * p.light, 0.0, 1.0);
          return c + float4(b, 1.0) * (1.0 - c.a);
        }
        """)

    static let gridRepeat = EffectDef(
        "gridRepeat", "Grid of Copies", .frame,
        about: "Fills the frame with small copies of the picture: a wall of screens, where each one can run a moment later or in another color.",
        tags: ["wall", "screens", "tiles", "repeat", "pop art", "delay", "mosaic", "security camera", "split screen", "video wall"],
        params: [
            .integer("columns", "Columns", 3, 1...40, "Copies side by side"), .integer("rows", "Rows", 3, 1...40, "Copies on top of each other"),
            .number("delay", "Time Step", 0.1, 0...10, .seconds, "Each copy is this much later than the one before it; after nine copies it begins again", slider: 0...1),
            .percent("hue", "Color Step", 0, -50...50, "Each copy goes this much further around the color wheel"),
            .choice("order", "Order", "rows", [("rows", "Row by Row"), ("middle", "From the Middle"), ("random", "Mixed Up")], "Which copy is next"),
            .toggle("mirror", "Mirrored", false, "Every other copy is flipped"),
            .px("gap", "Gap", 8, 0...400, "Between the copies", slider: 0...60),
            .color("color", "Gap Color", "#0A0A0F", "What shows between the copies").when("gap", over: 0),
        ],
        presets: [
            EffectPreset("Pop Art", ["columns": 2, "rows": 2, "hue": 25, "gap": 0, "delay": 0]),
            EffectPreset("Kaleidoscope Wall", ["columns": 6, "rows": 6, "mirror": true, "gap": 0, "delay": 0.06, "order": "middle"]),
            EffectPreset("Three in a Row", ["columns": 3, "rows": 1, "gap": 14, "delay": 0.25]),
            EffectPreset("Control Room", ["columns": 5, "rows": 5, "gap": 12, "delay": 0.8, "order": "random"]),
        ],
        memory: .frames { p, _, _ in (1...8).map { -Double($0) * p["delay"] } },
        shader: DistortEffects.room + frames + """
        float4 effect(FX fx, P p) {
          bool keep = framed(fx); if (outside(fx.uv)) return keep ? fx.src() : 0.0;
          float2 n = float2(p.columns, p.rows), cell = fx.uv * n, i = clamp(floor(cell), 0.0, n - 1.0), s = cell - i; int k = int(i.y * n.x + i.x);
          if (p.order == 1) k = int(round(length(i + 0.5 - n * 0.5) * 1.6));
          if (p.order == 2) k = int(hash12(i + 3.0) * 97.0);
          float2 box = fx.size / n, d = (min(s, 1.0 - s)) * box; // to the sides of this copy
          if (p.mirror) s = mix(s, 1.0 - s, i - 2.0 * floor(i * 0.5));
          // A copy keeps the picture's shape: what doesn't fit is cut off.
          float zoom = max(box.x / fx.size.x, box.y / fx.size.y); float2 fit = box / (fx.size * zoom);
          int taps = clamp(int(ceil(0.62 / zoom)), 1, 6), moment = k - 9 * (k / 9); float4 c = 0.0; // each sample blends about two pixels each way
          for (int y = 0; y < taps; y++) for (int x = 0; x < taps; x++) {
            float2 o = (float2(x, y) + 0.5) / float(taps) - 0.5, uv = fx.wrap((s - 0.5) * fit + 0.5 + o / (fx.size * zoom), 1);
            c += moment == 0 ? fx.src(uv) : fx.echo(moment - 1, uv);
          }
          c /= float(taps * taps);
          if (p.hue != 0.0) c = premul(clamp(hueShift(plain(c), float(k) * p.hue * TAU), 0.0, 1.0), c.a);
          float half_ = min(p.gap * 0.5, 0.35 * min(box.x, box.y)), in_ = clamp(min(d.x, d.y) - half_ + 0.5, 0.0, 1.0);
          return p.gap > 0.0 ? mix(tint(p.color, 1.0) * (fx.margin ? c.a : 1.0), c, in_) : c;
        }
        """)

    static let splitMirror = EffectDef(
        "splitMirror", "Split Panels", .frame,
        about: "Cuts the picture into slanted panels that each look at the same thing from another distance, as in music videos and trailers.",
        tags: ["split screen", "panels", "strips", "diagonal", "music video", "zoom", "comic", "multi", "slices"],
        params: [
            .integer("count", "Panels", 3, 2...6, "How many pieces the frame is cut into"),
            .angle("slant", "Slant", 14, "Tips the cuts", -70...70),
            .percent("zoom", "Zoom Difference", 90, 0...400, "How much closer some of the panels are"),
            .percent("same", "Same Thing", 65, 0...100, "0: every panel shows its own part of the picture. 100: all of them show the middle"),
            .spot("center", "Look At", 50, 50, "What the panels have in common"),
            .px("gap", "Gap", 12, 0...400, "Between the panels", slider: 0...60),
            .color("color", "Gap Color", "#FFFFFF", "What shows between the panels").when("gap", over: 0),
            .choice("turn", "Cuts", "upright", [("upright", "Upright"), ("flat", "Lying")], "Whether the cuts run up and down or across"),
            .number("drift", "Drift", 0.12, 0...5, .hertz, "Lets the panels slowly move closer and away", slider: 0...1),
        ],
        presets: [
            EffectPreset("Lying Strips", ["turn": "flat", "count": 3, "slant": -6]), EffectPreset("Six Slices", ["count": 6, "slant": 20, "gap": 0, "zoom": 140]),
            EffectPreset("Side by Side", ["count": 2, "slant": 0, "same": 100, "zoom": 60, "gap": 6]),
            EffectPreset("Dark Trailer", ["count": 4, "slant": 24, "gap": 22, "color": "#000000", "zoom": 200]),
        ],
        animated: true,
        shader: DistortEffects.room + frames + """
        // What panel i shows at q, pixels from the middle. Lying panels are upright ones with x and y swapped.
        static float4 panel(FX fx, P p, float i, float2 q, float2 size, float wide) {
          float near[6] = { 0.45, 0.0, 1.0, 0.25, 0.75, 0.1 }; // neighbors differ most
          float zoom = (1.0 + p.zoom * near[int(i)]) * (1.05 + 0.05 * sin((fx.time * p.drift + i * 0.37) * TAU));
          float2 mid = float2((i + 0.5) * wide - size.x * 0.5, 0.0), look = p.center * fx.size - fx.size * 0.5; if (p.turn == 1) look = look.yx;
          // The part it shows stays inside the picture as long as it fits.
          float2 reach = float2(wide * 0.5 + abs(tan(p.slant)) * size.y * 0.5, size.y * 0.5) / zoom, room = max(size * 0.5 - reach, 0.0);
          float2 at = clamp(mix(mid, look, p.same), -room, room) + (q - mid) / zoom; if (p.turn == 1) at = at.yx;
          return beyond(fx, at / fx.size + 0.5, 2);
        }
        float4 effect(FX fx, P p) {
          bool keep = framed(fx); if (outside(fx.uv)) return keep ? fx.src() : 0.0;
          float2 q = fx.pos - fx.size * 0.5, size = fx.size; if (p.turn == 1) { q = q.yx; size = size.yx; }
          float n = float(p.count), wide = size.x / n, u = (q.x + tan(p.slant) * q.y) / wide + n * 0.5, i = clamp(floor(u), 0.0, n - 1.0);
          float cut_ = clamp(round(u), 1.0, n - 1.0), d = abs(u - cut_) * wide * cos(p.slant), right = step(cut_, u); // to the nearest cut
          float4 c = panel(fx, p, i, q, size, wide), other = d < 0.5 ? panel(fx, p, cut_ - right, q, size, wide) : c;
          // A little shade on the panel at the right of the cut, as if the other one lay over it.
          float shade = 1.0 - 0.28 * exp(-max(d - p.gap * 0.5, 0.0) / (22.0 * fx.px)); c.rgb *= mix(1.0, shade, right); other.rgb *= mix(shade, 1.0, right);
          return mix(p.gap > 0.0 ? tint(p.color, 1.0) : other, c, clamp(d - p.gap * 0.5 + 0.5, 0.0, 1.0));
        }
        """)

    static let filmStrip = EffectDef(
        "filmStrip", "Film Strip", .frame,
        about: "The picture on a strip of cinema film with sprocket holes and edge numbers, running through the frame.",
        tags: ["film", "cinema", "sprocket", "perforation", "35mm", "negative", "roll", "projector", "vintage", "scroll"],
        params: [
            .number("speed", "Speed", 0.35, -30...30, .times, "Pictures that run by each second", slider: -4...4),
            .percent("stop", "Stop and Go", 60, 0...100, "Holds each picture for a moment before the next one comes").when("speed", over: 0),
            .percent("size", "Picture Size", 72, 10...100, "How large a picture on the film is"),
            .choice("way", "Runs", "up", [("up", "Up and Down"), ("side", "Sideways")], "Which way the film moves"),
            .color("film", "Film", "#1B120C", "Black, brown or orange, as film stocks are"), .color("light", "Light", "#FFF3DC", "Shines through the holes"),
            .toggle("numbers", "Edge Numbers", true, "Counts the pictures along the edges"),
            .percent("wobble", "Wobble", 35, 0...100, "The film sways and the light flickers a little"),
            .number("delay", "Time Step", 0.25, 0...10, .seconds, "How much later each picture on the film was taken", slider: 0...2),
        ],
        presets: [
            EffectPreset("Racing By", ["speed": 6, "stop": 0, "wobble": 80]), EffectPreset("Contact Strip", ["way": "side", "size": 52, "speed": 0.12, "stop": 0]),
            EffectPreset("Orange Film", ["film": "#A2491B", "light": "#FFFFFF"]), EffectPreset("Standing Still", ["speed": 0, "wobble": 10]),
        ],
        passes: [.run("strip"), .run("effect")],
        assets: [.glyphs { _ in (letters: "0123456789A▶", font: "Menlo") }],
        memory: .frames { p, _, _ in (1...3).map { -Double($0) * p["delay"] } },
        animated: true,
        shader: DistortEffects.room + frames + """
        // One sign of the edge print; q runs from 0 to 1 across it.
        static float sign_(FX fx, float2 q, int g) { return any(abs(q - 0.5) > 0.5) ? 0.0 : fx.aux(0, float2((float(g) + clamp(q.x, 0.02, 0.98)) / 12.0, q.y)).a; }
        // How many pictures have run by at this time.
        static float ran(P p, float t) {
          float run = t * p.speed, f = clamp((fract(run) - p.stop) / max(1.0 - p.stop, 0.02), 0.0, 1.0);
          return floor(run) + mix(f, smoothstep(0.0, 1.0, f), min(p.stop * 4.0, 1.0));
        }
        // Across and along the film: the picture's size, and from one picture to the next.
        static float3 sizes(FX fx, P p) { float2 s = fx.size * p.size; if (p.way == 1) s = s.yx; return float3(s, s.y + 0.05 * min(s.x, s.y)); }
        float4 strip(FX fx, P p) {
          bool side = p.way == 1; float t = fx.time; float2 q = fx.pos - fx.size * 0.5;
          // The film sways as it runs; now and then it jumps by a hair.
          float2 sway = float2(vnoise(float2(t * 1.7, 3.0)) - 0.5, vnoise(float2(t * 2.3, 9.0)) - 0.5) * 12.0 + (hash21(floor(t * 24.0)) - 0.5) * 2.4;
          q = turn(q + sway * p.wobble * fx.px, (vnoise(float2(t * 0.9, 5.0)) - 0.5) * 0.008 * p.wobble);
          float3 z = sizes(fx, p); float2 frame_ = fx.size * p.size; float x = side ? q.y : q.x, y = side ? q.x : q.y, A = z.x, L = z.y, pitch = z.z, whole = side ? fx.size.y : fx.size.x;
          float along = y / pitch + ran(p, t), i = round(along), f = (along - i) * pitch; // which picture this is, and pixels from its middle
          float free = (whole - A) * 0.5, room = min(free, 0.24 * A), edge_ = abs(x) - A * 0.5; // from the picture's side outwards

          // The picture itself, each one taken a little later than the last.
          float2 at = side ? float2(f, x) : float2(x, f), uv = at / frame_ + 0.5; int k = int(i) & 3; float2 e = 0.25 / frame_; float4 c = 0.0;
          for (int j = 0; j < 4; j++) { float2 u = fx.wrap(uv + e * float2(j < 2 ? -1.0 : 1.0, j % 2 == 0 ? -1.0 : 1.0), 1); c += (k == 0 ? fx.src(u) : fx.echo(k - 1, u)) * 0.25; }
          float d = card(at, frame_ * 0.5, 0.022 * min(A, L), 0.0); c.rgb *= 1.0 + (hash11(floor(t * 18.0)) - 0.5) * 0.09 * p.wobble;

          // The film: a dark, slightly shiny base with a row of holes along each side.
          float3 base = p.film.rgb * (0.85 + 0.5 * exp(-pow((x / whole + 0.31) * 7.0, 2.0)) + 0.25 * exp(-pow((x / whole - 0.36) * 11.0, 2.0)));
          float holes = max(round(pitch / (0.30 * room + 30.0 * fx.px) * 0.5), 2.0), hp = pitch / holes, hy = (fract((along + 0.5) * holes) - 0.5) * hp;
          float2 hole = float2(min(room * 0.19, hp * 0.42), hp * 0.27); float hd = card(float2(edge_ - room * 0.40, hy), hole, hole.y * 0.45, 0.3);
          float4 out_ = float4(base, 1.0);
          if (p.numbers) {
            // Amber print along the outer edge: a mark and the number of the picture, then the number again with an A.
            float size = min(room * 0.17, 40.0 * fx.px), number = i + 12.0 + 100.0 * ceil(max(-i, 0.0) / 100.0), down = (x - sign(x) * (A * 0.5 + room * 0.79)) / size + 0.5;
            float2 g = float2((side ? f : -f) / size / 0.62, down); // on upright film it reads from below
            float first = L / size / 0.62 * 0.30, a = 0.0; int ten = int(fmod(floor(number / 10.0), 10.0)), one = int(fmod(number, 10.0));
            float g1 = g.x + first, g2 = g.x - first * 0.62; int c1 = int(floor(g1)), c2 = int(floor(g2));
            if (c1 >= 0 && c1 < 4) a = c1 == 1 ? 0.0 : sign_(fx, float2(0.5 + (fract(g1) - 0.5) * 0.62, g.y), c1 == 0 ? 11 : (c1 == 2 ? ten : one));
            if (c2 >= 0 && c2 < 3) a = sign_(fx, float2(0.5 + (fract(g2) - 0.5) * 0.62, g.y), c2 == 0 ? ten : (c2 == 1 ? one : 10));
            out_.rgb = mix(out_.rgb, float3(0.98, 0.66, 0.22), a * 0.85);
          }
          float glow = exp(-max(hd, 0.0) / (0.05 * room + 1.0)); out_.rgb += p.light.rgb * glow * 0.10; // light creeps around the holes
          out_ = mix(out_, tint(p.light, 1.0), max(cover(hd), free > room ? cover(room - edge_) : 0.0));
          out_.rgb *= 1.0 - 0.5 * smoothstep(3.0, 0.0, abs(d) / fx.px) * step(edge_, room * 0.2);
          return mix(out_, over(c, float4(0.0, 0.0, 0.0, 1.0)), cover(d));
        }
        // The faster it runs, the more it smears, as for a real camera.
        float4 effect(FX fx, P p) {
          bool keep = framed(fx); if (outside(fx.uv)) return keep ? fx.src() : 0.0;
          float e = 0.25 / fx.fps, d = (ran(p, fx.time + e) - ran(p, fx.time - e)) * sizes(fx, p).z; int n = clamp(int(abs(d) / 2.0), 1, 40);
          float2 way = (p.way == 1 ? float2(d, 0.0) : float2(0.0, d)) / fx.size; float4 c = 0.0;
          for (int i = 0; i < n; i++) c += fx.prev(fx.uv + way * ((float(i) + 0.5) / float(n) - 0.5), 1);
          return c / float(n);
        }
        """)

    static let viewfinder = EffectDef(
        "viewfinder", "Viewfinder", .frame,
        about: "The view through a video camera while it records: corner marks, a red REC dot, running time, battery, sound level and focus box.",
        tags: ["rec", "camera", "recording", "camcorder", "overlay", "hud", "vlog", "display", "timecode", "found footage"],
        params: [
            .color("color", "Color", "#FFFFFF", "The color of all marks and words"),
            .text("label", "Label", "4K  24p", "Small text at the bottom left"),
            .toggle("rec", "Recording", true, "A blinking red dot and running time"),
            .percent("battery", "Battery", 64, 0...100, "Turns red when it is nearly empty"),
            .choice("guides", "Guide Lines", "cross", [("none", "None"), ("cross", "Center Cross"), ("thirds", "Thirds"), ("both", "Both")], "Help lines to compose with"),
            .toggle("focus", "Focus Box", true, "Hunts for a moment, then turns green"), .spot("at", "Focus At", 63.5, 57, "What the focus box marks").when("focus", "true"),
            .toggle("meter", "Sound Level", true, "Bars that move with the sound"),
            .percent("size", "Size", 100, 30...300, "How large marks and words are; more for small screens"),
        ],
        presets: [
            EffectPreset("Just the Marks", ["rec": false, "focus": false, "meter": false, "label": ""]),
            EffectPreset("Night Watch", ["color": "#8CFF9E", "label": "NIGHT  +18 dB", "battery": 9, "guides": "none"]),
            EffectPreset("Photographer", ["rec": false, "meter": false, "guides": "both", "label": "1/250   f 2.8   ISO 400"]), EffectPreset("Large, for Phones", ["size": 170]),
        ],
        passes: [.run("marks"), .run("effect")],
        assets: [.lines { p, clock in
            let k: Double = p["size"] / 100, size: Double = 34 * k, on = p.bool("rec"), ink = p.color("color")
            let frames = Int((clock * 24).rounded(.down)), s = max(frames, 0) / 24
            func two(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }
            let time: String = two(s / 3600) + ":" + two(s / 60 % 60) + ":" + two(s % 60) + ":" + two(max(frames, 0) % 24)
            var all: [EffectAsset.Line] = [.init(p.text("label"), at: Vec2(6, 91.5), anchor: Vec2(0, 1), size: size, color: ink, font: "Menlo")]
            if on {
                all.append(.init("  REC", at: Vec2(6, 8.5), size: size, color: ink, font: "Menlo"))
                all.append(.init(time, at: Vec2(50, 8.5), anchor: Vec2(0.5, 0), size: size, color: ink, font: "Menlo"))
            }
            return all
        }],
        animated: true,
        showcase: ["size": 165],
        shader: frames + """
        // Four corners of a box, as long as `arm`.
        static float corners(float2 q, float2 half_, float arm, float w) {
          float2 near = half_ - abs(q); return cover(abs(card(q, half_, 0.0, 0.0)) - w * 0.5) * step(near.x, arm) * step(near.y, arm);
        }
        static float bar(float2 q, float2 half_) { return cover(card(q, half_, 0.0, 0.0)); }
        // Everything the display shows, over nothing.
        float4 marks(FX fx, P p) {
          float u = fx.px * p.size, w = max(2.6 * u, 1.0); float2 q = fx.pos - fx.size * 0.5, half_ = fx.size * float2(0.46, 0.45); // the frame marks
          float ink = corners(q, half_, 58.0 * u, w), t = fx.time;
          if (p.guides == 1 || p.guides == 3) { // a cross that is open in the middle
            float2 a = abs(q), arm = float2(12.0 * u, w * 0.4); ink = max(ink, bar(a - float2(26.0 * u, 0.0), arm) + bar(a - float2(0.0, 26.0 * u), arm.yx));
          }
          if (p.guides >= 2) ink = max(ink, 0.45 * max(cover(abs(abs(q.x) - fx.size.x / 6.0) - w * 0.25), cover(abs(abs(q.y) - fx.size.y / 6.0) - w * 0.25)));
          // Battery at the top right: a case, a cap and as many cells as are left.
          float2 b = fx.pos - fx.size * float2(0.94, 0.085) + float2(38.0, -17.0) * u; float full = p.battery * 4.0;
          ink = max(ink, max(cover(abs(card(b, float2(32.0, 15.0) * u, 4.0 * u, 0.0)) - w * 0.45), bar(b - float2(36.5 * u, 0.0), float2(2.5, 6.0) * u)));
          float from = b.x + 28.0 * u, cell = floor(from / (14.0 * u)); bool on = cell >= 0.0 && cell < clamp(ceil(full), 1.0, 4.0);
          float cells = on ? bar(float2(from - (cell + 0.5) * 14.0 * u, b.y), float2(5.4, 10.5) * u) : 0.0, low = step(p.battery, 0.151);
          float red = cells * low * step(fract(t * 1.2), 0.6); ink = max(ink, cells * (1.0 - low)); // the last one blinks
          // Two rows of level bars at the bottom right, green to red.
          float3 color = p.color.rgb; float green = 0.0;
          if (p.meter) {
            float2 m = fx.pos - fx.size * float2(0.94, 0.915) + float2(210.0, 26.0) * u; float n = floor(m.x / (10.5 * u)), row = floor(m.y / (13.0 * u));
            float level = clamp(fx.loud * 1.05 + 0.06 * (vnoise(float2(t * 9.0, row * 7.0)) - 0.5), 0.02, 1.0) * 20.0;
            if (n >= 0.0 && n < 20.0 && row >= 0.0 && row < 2.0) {
              float one = bar(float2(m.x - (n + 0.5) * 10.5 * u, m.y - (row + 0.5) * 13.0 * u), float2(3.6, 4.2) * u), on = step(n, level);
              ink = max(ink, one * (on > 0.0 ? (n > 13.0 ? 0.0 : 0.95) : 0.25)); green = one * on * step(13.5, n) * step(n, 17.5); red = max(red, one * on * step(17.5, n));
            }
          }
          // The focus box hunts for a moment every few seconds, then it has it and turns green.
          float lock = 0.0, focus = 0.0;
          if (p.focus) {
            float c = fmod(t + 1.6, 5.0), hunt = 1.0 + 0.16 * exp(-c * 5.0) * cos(c * 16.0); lock = smoothstep(0.75, 0.8, c) * smoothstep(3.2, 3.0, c);
            focus = corners(fx.pos - p.at * fx.size, float2(132.0, 112.0) * u * hunt, 32.0 * u, w * 1.15);
          }
          if (p.rec) { float2 r = fx.pos - fx.size * float2(0.06, 0.085) - float2(15.0, 20.5) * u; red = max(red, cover(length(r) - 12.0 * u) * step(fract(t), 0.6)); }
          float4 c = over(fx.aux(0, fx.uv) * p.color.a, tint(p.color, clamp(ink, 0.0, 1.0)));
          c = over(tint(float4(mix(p.color.rgb, float3(0.35, 1.0, 0.45), lock), p.color.a), focus), c);
          c = over(tint(float4(1.0, 0.8, 0.25, 1.0), green), c);
          return over(tint(float4(1.0, 0.2, 0.18, 1.0), red), c);
        }
        float4 effect(FX fx, P p) {
          float shade = 0.0; // a thin soft shadow keeps it readable on bright pictures
          for (int i = 0; i < 8; i++) shade += fx.prev(fx.uv + (float2(cos(float(i) * PI * 0.25), sin(float(i) * PI * 0.25)) * 2.4 - float2(0.6, 1.0)) * p.size * fx.unit()).a;
          return over(fx.prev(), over(float4(0.0, 0.0, 0.0, min(shade * 0.075, 0.6)), fx.src()));
        }
        """)

    static let floorReflection = EffectDef(
        "floorReflection", "Floor Reflection", .frame,
        about: "The picture stands on a shiny floor and is mirrored in it. Titles and smaller clips throw their reflection into the room below them.",
        tags: ["mirror", "reflect", "glossy", "product", "water", "table", "presentation", "gloss", "shiny"],
        params: [
            .percent("amount", "Strength", 70, 0...100, "How shiny the floor is"),
            .px("reach", "Reach", 320, 1...4000, "How far the reflection goes before it is gone", slider: 20...800),
            .px("gap", "Gap", 4, -500...1000, "Between the picture and its reflection; below 0 brings a title down to the floor", slider: -120...80),
            .px("blur", "Blur", 22, 0...300, "Grows with the distance, as on a satin floor", slider: 0...80),
            .px("ripple", "Ripples", 0, 0...300, "Turns the floor into water", slider: 0...60),
            .percent("size", "Picture Size", 70, 10...100, "Makes room for the floor when the picture fills the frame"),
            .color("floor", "Room", "#0B0B11", "What is around a picture that fills the frame"),
        ],
        presets: [
            EffectPreset("Still Lake", ["ripple": 16, "blur": 12, "amount": 75, "reach": 520, "gap": 0]), EffectPreset("White Studio", ["floor": "#EDEDF0", "amount": 38, "reach": 220]),
            EffectPreset("Black Mirror", ["blur": 0, "amount": 90, "reach": 700, "gap": 2, "size": 62, "floor": "#000000"]),
        ],
        passes: [.blur(scale: 0.5, input: -1) { $0["blur"] }, .blur(scale: 0.125, input: -1) { _ in 220 }, .run("effect")],
        animated: true,
        margin: { $0["reach"] + max($0["gap"], 0) + 4 },
        shader: frames + """
        float4 effect(FX fx, P p) {
          bool full = !fx.margin; float k = full ? p.size : 1.0; float2 q = fx.pos - float2(fx.size.x * 0.5, 0.0), size = fx.size * k;
          float top = full ? (fx.size.y - size.y) * 0.32 : 0.0, base = top + size.y; // where the picture stands
          float2 uv = float2(q.x / size.x + 0.5, (q.y - top) / size.y); float2 px = 1.0 / size;
          float4 back = 0.0;
          if (full) {
            // The room: the picture lights up the wall around it and the floor in front of it.
            float2 out_ = max(abs(float2(q.x, fx.pos.y - top - size.y * 0.5)) - size * 0.5, 0.0) / fx.size.y; bool floor_ = q.y > base;
            float3 glow = fx.pass(1, clamp(float2(uv.x, floor_ ? 2.0 - uv.y : uv.y), 0.0, 1.0)).rgb * (floor_ ? 0.40 * exp(-out_.x * 6.0 - out_.y * 5.0) : 0.55 * exp(-length(out_) * 9.0));
            back = float4(p.floor.rgb + glow * (1.0 - p.floor.rgb), 1.0);
          }
          float d = q.y - base - p.gap;
          if (d > -0.5) {
            float x = clamp(d / p.reach, 0.0, 1.0), t = fx.time; float2 at = float2(uv.x, 1.0 - d / size.y);
            // Ripples get wider towards us.
            float2 r = float2(q.x, d) / fx.px; float down = r.y / (6.0 + 30.0 * x);
            float waves = sin(down * 2.2 - t * 2.4 + 2.0 * vnoise(float2(r.x / 160.0, t * 0.5))) + 0.6 * sin(down * 3.7 - t * 3.3 + r.x * 0.012);
            at += float2(waves * 0.8, waves * 0.35) * p.ripple * (0.25 + 0.75 * x) * px;
            float in_ = clamp(min(at.x, 1.0 - at.x) * size.x + 0.5, 0.0, 1.0);
            float4 near = fx.src(at, 0), soft = fx.pass(0, at); if (full) { near = fx.src(at) * in_; soft *= in_; }
            float4 c = mix(near, soft, p.blur > 0.5 ? smoothstep(0.0, 0.45, x) : 0.0) * p.amount * pow(1.0 - x, 1.7) * step(0.0, at.y);
            back = over(c * clamp(d + 0.5, 0.0, 1.0), back);
          }
          if (!full) return over(fx.src(), back);
          float in_ = cover(card(fx.pos - float2(fx.size.x * 0.5, top + size.y * 0.5), size * 0.5, 0.0, 0.0)); float2 e = px * 0.25; uv = clamp(uv, 0.0, 1.0);
          float4 c = (fx.src(uv + e) + fx.src(uv - e) + fx.src(uv + float2(e.x, -e.y)) + fx.src(uv + float2(-e.x, e.y))) * 0.25;
          return over(c * in_, back);
        }
        """)
}
