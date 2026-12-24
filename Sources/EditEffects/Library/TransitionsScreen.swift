import EditCore

/// Transitions made of what screens, tapes and film do when something goes wrong, or runs through.
enum TransitionsScreen {
    static let all: [EffectDef] = [glitchCut, rgbSwipe, tapeRoll, tubeOff, staticBurst, filmRoll]

    private static let kit = TransitionKit.shader + """
    // One color channel from each of three samples.
    static float4 channels(float4 r, float4 g, float4 b) { return float4(r.r, g.g, b.b, max3(r.a, g.a, b.a)); }

    """

    static let glitchCut = EffectDef(
        "glitchCut", "Glitch Cut", .transition, kind: .transition,
        about: "The picture breaks into jumping slices, stuck lines and split colors, and when it recovers it is the next one, for tech, games and hard music cuts.",
        tags: ["digital", "error", "rgb split", "slices", "data", "corrupt", "cyber", "gaming", "broken"],
        params: [
            .percent("amount", "Damage", 100, 0...200, "How many slices and blocks jump, and how far"),
            .px("size", "Slice Height", 64, 6...600, "How tall the jumping slices are", slider: 10...200),
            .px("split", "Color Split", 26, 0...300, "How far red and blue drift apart", slider: 0...100),
            .percent("stuck", "Stuck Lines", 45, 0...100, "Slices that freeze into streaks of color"),
            .percent("noise", "Digital Noise", 35, 0...100, "Broken pixels and wrong colors in the damaged parts"),
            .number("rate", "Jumps", 16, 1...60, .hertz, "How often everything jumps, per second", slider: 4...30),
            .seed(),
        ],
        presets: [EffectPreset("Slight Error", ["amount": 45, "stuck": 0, "noise": 15, "split": 16]), EffectPreset("Meltdown", ["amount": 190, "size": 30, "stuck": 90, "noise": 80, "split": 60]), EffectPreset("Big Slabs", ["size": 190, "stuck": 20, "noise": 0, "split": 40])],
        shader: kit + """
        float4 effect(FX fx, P p) {
          float t = within(fx), tick = floor(fx.time * p.rate) + float(p.seed) * 31.0, h0 = hump(t), e = pow(h0, 0.6); if (e <= 0.0) return t < 0.5 ? fx.from(fx.uv) : fx.to(fx.uv);
          // It starts and ends with single hits; between them the picture is still, or whole again. Only around the cut it is broken all the time.
          e *= mix(0.12, 1.0, step(hash11(tick * 3.7 + 0.3), 0.30 + 0.85 * h0)); float2 full = filled(fx), u = fx.uv; float hurt = e * p.amount;
          // Rows of uneven height: some are cut again.
          float y = fx.pos.y / (p.size * 2.5) + hash11(tick * 1.3), cuts = 1.0 + floor(4.0 * hash12(float2(floor(y), tick))), row = floor(y) * 8.0 + floor(fract(y) * cuts); float3 h = hash32(float2(row, tick * 1.7 + 3.0));
          bool torn = h.x < hurt * 0.5; if (torn) u.x += (h.y - 0.5) * abs(h.y - 0.5) * 1.5 * hurt;
          // In a stuck row one column is drawn out to the side.
          bool stuck = h.z > 1.0 - 0.5 * p.stuck * min(hurt, 1.0); if (stuck) u.x = h.y < 0.5 ? max(u.x, h.y + 0.35) : min(u.x, h.y - 0.35);
          // Broken blocks come in clusters.
          float2 cell = floor(fx.pos / (p.size * float2(1.5, 0.5))); float3 b = hash32(cell + tick * 7.3); bool off = b.x < 1.5 * hurt * smoothstep(0.62, 0.9, vnoise(cell * float2(0.16, 0.28) + tick * 3.7)); if (off) u += (b.yz - 0.5) * float2(0.3, 0.2) * e;
          // Each part has its own idea of when the cut is.
          float which = t + ((torn || stuck) ? (h.y - 0.5) * 0.8 : 0.0) * e + (off ? (b.y - 0.5) * 0.9 * e : 0.0), wide = p.split * e * (0.25 + 1.2 * hash11(tick + 0.5) + (torn ? 1.0 : 0.0)) / fx.size.x;
          float4 c = which > 0.5 ? channels(toFar(fx, u + float2(wide, 0.0), full), toFar(fx, u, full), toFar(fx, u - float2(wide, 0.0), full))
                                 : channels(fromFar(fx, u + float2(wide, 0.0), full), fromFar(fx, u, full), fromFar(fx, u - float2(wide, 0.0), full));
          // A few blocks lose their colors or turn them around.
          if (off && b.z > 0.72) c.rgb = b.z > 0.86 ? c.a - c.rgb : c.gbr;
          float2 dot_ = floor(fx.pos / max(3.0 * fx.px, 1.0)); float grain = hash13(float3(dot_, tick)), thin = step(1.0 - 0.012 * hurt, hash12(float2(dot_.y, tick * 2.1)));
          if ((torn && h.z < 0.5) || off) c.rgb += (step(0.6, grain) - 0.4) * p.noise * 0.6 * e * c.a;
          c.rgb = mix(c.rgb, float3(c.a), thin * p.noise * step(0.35, hash12(float2(floor(dot_.x / 24.0), dot_.y + tick))));
          return float4(clamp(c.rgb, 0.0, c.a), c.a);
        }
        """)

    static let rgbSwipe = EffectDef(
        "rgbSwipe", "RGB Swipe", .transition, kind: .transition,
        about: "The next picture swipes in with its red, green and blue arriving one after the other, so colors split and snap together again.",
        tags: ["chromatic", "color split", "push", "3d glasses", "trendy", "offset"],
        params: [
            .percent("spread", "Color Delay", 45, 0...200, "How far the colors run apart"),
            TransitionKit.direction(180),
            .choice("style", "Style", "push", [("push", "Push"), ("wipe", "Wipe")], "Whether the pictures move, or only their edge"),
            .choice("first", "Leading Color", "red", [("red", "Red"), ("blue", "Blue"), ("green", "Green")], "The color that arrives before the others").when("spread", over: 0),
            .number("snap", "Snap", 1.5, 1...5, .none, "Slow start and end, fast middle"),
            TransitionKit.motionBlur(50),
        ],
        presets: [EffectPreset("Drop", ["angle": 90, "spread": 70]), EffectPreset("Color Curtains", ["style": "wipe", "spread": 60, "angle": 20]), EffectPreset("Tight", ["spread": 15, "snap": 2.6]), EffectPreset("Far Apart", ["spread": 160, "first": "blue"])],
        length: 0.6, shader: kit + """
        // The picture as one color sees it, at its own moment.
        static float4 seen(FX fx, P p, float2 way, float v, float2 full) {
          if (p.style == 1) { float x = dot((fx.uv - 0.5) * fx.size, way) / dot(way, way) + 0.5; return x < v ? fx.to(fx.uv) : fx.from(fx.uv); }
          float2 b = fx.uv - way / fx.size * (v - 1.0); return fx.inside(b) > 0.5 ? fx.to(b) : fromFar(fx, fx.uv - way / fx.size * v, full);
        }
        float4 effect(FX fx, P p) {
          float2 full = filled(fx), d = float2(cos(p.angle), sin(p.angle)), way = p.style == 1 ? d * dot(abs(d), fx.size) : travel(fx, p.angle); if (p.style == 1) way *= 1.002;
          float open = shutter(fx, p.blur) * (1.0 + p.spread) * accentSpeed(fx.progress, p.snap); float4 sum = 0.0;
          float3 order = p.first == 0 ? float3(0.0, 0.5, 1.0) : (p.first == 1 ? float3(1.0, 0.5, 0.0) : float3(0.5, 0.0, 1.0));
          const int N = 14;
          for (int i = 0; i < N; i++) {
            float o = open * ((float(i) + speck(fx)) / float(N) - 0.5); float3 v = clamp(within(fx) * (1.0 + p.spread) - p.spread * order + o, 0.0, 1.0);
            sum += channels(seen(fx, p, way, accent(v.r, p.snap), full), seen(fx, p, way, accent(v.g, p.snap), full), seen(fx, p, way, accent(v.b, p.snap), full));
          }
          return sum / float(N);
        }
        """)

    static let tapeRoll = EffectDef(
        "tapeRoll", "Tape Roll", .transition, kind: .transition,
        about: "The picture loses its vertical hold and rolls like on a worn video tape, with a noisy bar, bent edges and bleeding colors, until the next one locks in.",
        tags: ["vhs", "vertical hold", "video", "retro", "analog", "tracking", "80s", "90s"],
        params: [
            .integer("rolls", "Rolls", 3, 1...12, "How many pictures pass"),
            .choice("way", "Direction", "up", [("up", "Up"), ("down", "Down")], "Which way the picture rolls"),
            .percent("tear", "Bending", 60, 0...200, "How far the lines are pulled sideways"),
            .percent("bleed", "Color Bleed", 60, 0...200, "Colors smear and shift against the picture"),
            .percent("noise", "Tape Noise", 60, 0...100, "Grain and white dashes, as on a worn tape"),
            .percent("bar", "Bar", 12, 0...60, "The dark band between two pictures"),
            TransitionKit.motionBlur(70),
            .seed(),
        ],
        presets: [EffectPreset("One Slip", ["rolls": 1, "noise": 35, "tear": 40]), EffectPreset("Worn Out", ["rolls": 5, "tear": 140, "bleed": 150, "noise": 100]), EffectPreset("Clean Roll", ["noise": 0, "tear": 0, "bleed": 0, "bar": 4])],
        passes: [.run("roll"), .run("effect")],
        length: 0.7, shader: kit + """
        // Both ends are calm, all the rest is not.
        static float trouble(FX fx) { float t = within(fx); return smoothstep(0.0, 0.14, t) * smoothstep(1.0, 0.86, t); }
        // Where on the tape a height of the screen is: x how many pictures in, y the place in it (above 1: in the bar).
        static float2 tape(FX fx, P p, float y, float t) {
          float whole = 1.0 + p.bar * trouble(fx), at = p.way == 0 ? y + float(p.rolls) * whole * t : 1.0 - y + float(p.rolls) * whole * t, i = clamp(floor(at / whole), 0.0, float(p.rolls));
          float in_ = at - i * whole; return float2(i, p.way == 0 ? in_ : (in_ > 1.0 ? in_ : 1.0 - in_));
        }
        float4 roll(FX fx, P p) {
          float2 full = filled(fx); float t = within(fx), open = shutter(fx, p.blur); float4 sum = 0.0, bar = float4(float3(0.05), 1.0) * min(full.x, full.y);
          const int N = 16;
          for (int i = 0; i < N; i++) {
            float2 y = tape(fx, p, fx.uv.y, clamp(t + open * ((float(i) + speck(fx)) / float(N) - 0.5), 0.0, 1.0)); bool next = y.x > 0.5 && y.x * 2.0 >= float(p.rolls);
            sum += y.y > 1.0 ? bar : (next ? fx.to(float2(fx.uv.x, y.y), 1) : fx.from(float2(fx.uv.x, y.y), 1));
          }
          return sum / float(N);
        }
        float4 effect(FX fx, P p) {
          float e = trouble(fx), tick = floor(fx.time * 24.0) + float(p.seed) * 17.0, line = floor(fx.pos.y / max(3.0 * fx.px, 1.0)); float2 y = tape(fx, p, fx.uv.y, within(fx)), full = filled(fx);
          // The picture bends most next to the bar.
          float gap = y.y > 1.0 ? 0.0 : min(y.y, 1.0 - y.y), bend = exp(-gap * 9.0) * 0.16 + (vnoise(float2(fx.uv.y * 5.0, fx.time * 9.0 + float(p.seed))) - 0.5) * 0.05 + (hash12(float2(line, tick)) - 0.5) * 0.008;
          float2 at = fx.uv + float2(bend * p.tear * e, 0.0); float shift = 10.0 * p.bleed * e * fx.unit().x;
          float4 c = fx.prev(at, 2);
          // Brightness stays sharp, color arrives late and smeared.
          float3 smear = 0.0; for (int i = 0; i < 5; i++) smear += rgb2yiq(fx.prev(at - float2(shift * (float(i) - 0.5), 0.0), 2).rgb); smear /= 5.0;
          float3 color = rgb2yiq(c.rgb); float k = clamp(p.bleed * 2.0, 0.0, 1.0) * e; c.rgb = max(mix(c.rgb, yiq2rgb(float3(color.x, smear.yz * 1.1)), k), 0.0);
          // White dashes: a few anywhere, many in the bar.
          float2 dash = float2(floor(fx.pos.x / (26.0 * fx.px) + hash12(float2(line, tick)) * 40.0), line); float dense = (y.y > 1.0 ? 0.55 : 0.012 + 0.25 * exp(-gap * 30.0)) * p.noise * e, n = hash13(float3(dash, tick));
          float body = max(c.a, min(full.x, full.y)); c.rgb = mix(c.rgb, float3(0.55 + 0.45 * hash13(float3(dash, tick + 0.5))) * body, step(1.0 - dense, n) * 0.85);
          c.rgb += c.a * (hash13(float3(floor(fx.pos / max(2.0 * fx.px, 1.0)), tick)) - 0.5) * 0.11 * p.noise * e;
          return float4(max(c.rgb, 0.0), c.a);
        }
        """)

    static let tubeOff = EffectDef(
        "tubeOff", "Tube Off/On", .transition, kind: .transition,
        about: "An old television switches off, with the picture collapsing into a bright line and a dot, and switches on again with the next picture.",
        tags: ["tv", "crt", "power off", "switch", "retro", "shut down", "turn on"],
        params: [
            .percent("glow", "Glow", 100, 0...300, "How bright the line and the dot shine"),
            .color("color", "Glow Color", "#CFE6FF", "The last light of the tube"),
            .percent("dark", "Dark Pause", 12, 0...60, "How long the screen stays black in between").when("order", "both"),
            .percent("width", "Line Width", 100, 10...100, "How much of the width the line keeps before it shrinks to a dot"),
            .choice("order", "What Happens", "both", [("both", "Off and On"), ("off", "Off, the Next Is Behind"), ("on", "On over the Old One")], "Off and on again, or only one of them"),
            TransitionKit.backdrop("#000000"),
        ],
        presets: [EffectPreset("Switch Off", ["order": "off"]), EffectPreset("Switch On", ["order": "on"]), EffectPreset("Green Screen", ["color": "#7CFFB0", "glow": 150]), EffectPreset("Long Pause", ["dark": 45])],
        poster: 0.3, length: 0.8, shader: kit + """
        // The picture on its way to nothing: x its width, y its height, z how much of its light is left.
        static float3 squeezed(P p, float u) {
          float y = mix(1.0, 0.004, easeInOut(u / 0.55)), x = mix(1.0, p.width, easeInOut(u / 0.55)) * mix(1.0, 0.004, easeInOut((u - 0.5) / 0.38));
          return float3(x, y, smoothstep(1.0, 0.86, u));
        }
        static float4 tube(FX fx, P p, float u, bool next, float solid) {
          float3 s = squeezed(p, u); float2 q = fx.centered(), half_ = float2(fx.aspect, 1.0) * 0.5 * s.xy; float4 c = 0.0; if (u >= 1.0) return c;
          for (int i = 0; i < 4; i++) { float2 at = (q + float2(0.0, (float(i) - 1.5) * 0.25 / fx.size.y * (1.0 - s.y))) / s.xy / float2(fx.aspect, 1.0) + 0.5; c += next ? fx.to(at) : fx.from(at); }
          c *= 0.25;
          // All its light ends up in a smaller and smaller place.
          float hot = pow(1.0 - s.y, 3.0), d = length(max(abs(q) - half_, 0.0)); c.rgb = mix(c.rgb, p.color.rgb * c.a * 1.6, clamp(hot * 1.1 - 0.1, 0.0, 1.0)) * (1.0 + 0.6 * hot);
          float shine = (0.9 * exp(-d * 60.0) + 0.45 * exp(-d * 11.0) + 0.12 * exp(-d * 3.0)) * hot * p.glow * step(1e-5, d) * max(solid, smoothstep(0.3, 0.05, s.y)) * float(next ? fx.hasTo() : fx.hasFrom());
          return (c + float4(p.color.rgb * shine, 0.0)) * s.z;
        }
        float4 effect(FX fx, P p) {
          float t = within(fx), rest = 0.5 * p.dark; float2 full = filled(fx); float4 back = premul(p.backdrop) * min(full.x, full.y);
          if (p.order == 1) return tube(fx, p, t, false, full.x) + fx.to(fx.uv) * (1.0 - fx.inside(fx.centered() / squeezed(p, t).xy / float2(fx.aspect, 1.0) + 0.5) * squeezed(p, t).z * fx.from(fx.uv, 1).a) * smoothstep(0.0, 0.5, t + full.x);
          if (p.order == 2) { float4 c = tube(fx, p, 1.0 - t, true, full.y); return c + fx.from(fx.uv) * (1.0 - c.a) * smoothstep(1.0, 0.5, t - full.y); }
          float off = t / (0.5 - rest), on_ = (1.0 - t) / (0.5 - rest);
          float4 c = tube(fx, p, min(off, 1.0), false, full.x) + tube(fx, p, min(on_, 1.0), true, full.y); return c + back * (1.0 - min(c.a, 1.0));
        }
        """)

    static let staticBurst = EffectDef(
        "staticBurst", "Static Burst", .transition, kind: .transition,
        about: "A burst of television snow swallows the picture and clears up on the next one, as if someone changed the channel.",
        tags: ["snow", "tv", "noise", "channel", "signal", "interference", "analog"],
        params: [
            .percent("amount", "Snow", 100, 0...100, "How completely it covers the picture"),
            .px("grain", "Grain", 4, 1...60, "Size of the flakes", slider: 1...16),
            .percent("hold", "Length", 25, 0...90, "How long the snow stays at its fullest"),
            .percent("tear", "Tearing", 50, 0...200, "How far the lines jump sideways"),
            .percent("color", "Color Noise", 15, 0...100, "Tints the snow in random colors"),
            .percent("light", "Brightness", 100, 20...200, "How bright the snow is"),
            .seed(),
        ],
        presets: [EffectPreset("Quick Zap", ["hold": 0, "tear": 90]), EffectPreset("Colorful", ["color": 90, "grain": 6]), EffectPreset("Half There", ["amount": 60, "hold": 40]), EffectPreset("Coarse", ["grain": 12, "light": 130])],
        poster: 0.32, shader: kit + """
        float4 effect(FX fx, P p) {
          float t = within(fx), k = clamp(min(t, 1.0 - t) / max(0.5 - 0.5 * p.hold, 0.02), 0.0, 1.0); if (k <= 0.0) return t < 0.5 ? fx.from(fx.uv) : fx.to(fx.uv);
          float2 full = filled(fx); float tick = floor(fx.time * 30.0) + float(p.seed) * 13.0, line = floor(fx.pos.y / max(p.grain, 1.0));
          // The lines jump, whole bands of them together.
          float band = vnoise(float2(fx.uv.y * 7.0, tick * 0.73)), jump = (band - 0.5) * 0.3 * smoothstep(0.35, 0.75, abs(band - 0.5) * 2.0 + 0.4 * k) + (hash12(float2(line, tick)) - 0.5) * 0.02;
          float2 u = fx.uv + float2(jump * p.tear * k, 0.0); float4 a = fromFar(fx, u, full), b = toFar(fx, u, full);
          // Flakes are wider than high, and no two rows line up.
          float2 cell = float2(floor(fx.pos.x / max(p.grain * 1.8, 1.0) + hash12(float2(line, tick * 0.31)) * 9.0), line); float3 h = hash33(float3(cell, tick)); float n = h.x * h.x * (3.0 - 2.0 * h.x);
          float roll = 0.8 + 0.35 * vnoise(float2(fx.uv.y * 2.2 - fx.time * 5.0, 3.0)); float3 snow = mix(float3(n), hash33(float3(cell, tick + 0.5)), p.color * 0.8) * roll * p.light;
          float cover = clamp(k * 1.7 - 0.7 * mix(h.y, vnoise(float2(fx.uv.y * 11.0, tick * 1.9)), 0.6), 0.0, 1.0) * p.amount;
          float turn_ = step(h.z * 0.3 + 0.35, t), place = covered(fx, a.a, b.a, turn_); float4 c = mix(a, b, turn_); return float4(mix(c.rgb, snow * place, cover), mix(c.a, place, cover));
        }
        """)

    static let filmRoll = EffectDef(
        "filmRoll", "Film Roll", .transition, kind: .transition,
        about: "The view steps back to show a strip of film with its frame lines and holes, which races on to the next picture and stops there.",
        tags: ["film strip", "reel", "cinema", "sprockets", "projector", "analog", "slides"],
        params: [
            .integer("frames", "Frames", 5, 1...24, "How many frames run past"),
            .choice("way", "Direction", "up", [("up", "Up"), ("down", "Down"), ("left", "Left"), ("right", "Right")], "Which way the film runs"),
            .percent("back", "Step Back", 22, 0...150, "Shows the edges of the film while it runs"),
            .percent("line", "Frame Line", 7, 0...40, "Space between two frames"),
            .color("film", "Film", "#17120F", "The film around the pictures"),
            .color("light", "Light", "#FFF0D8", "Shines through the holes").when("back", over: 0),
            TransitionKit.motionBlur(120),
        ],
        presets: [EffectPreset("One Frame", ["frames": 1, "back": 10]), EffectPreset("Slide Strip", ["way": "left", "frames": 3, "back": 40, "line": 14]), EffectPreset("Racing", ["frames": 14, "back": 30]), EffectPreset("Negative", ["film": "#7A3410", "light": "#FFFFFF", "back": 35])],
        length: 0.9, curve: "smooth", shader: kit + """
        float4 effect(FX fx, P p) {
          float2 full = filled(fx); float solid = min(full.x, full.y), t = within(fx), e = easeInOut(min(min(t, 1.0 - t) * 5.0, 1.0)), open = shutter(fx, p.blur), n = float(p.frames); bool up = p.way < 2; float dir = p.way % 2 == 0 ? 1.0 : -1.0;
          // Along the strip a frame is 1 long; across it is `wide`. The strip has edges with holes on both sides.
          float2 q = (fx.uv - 0.5) * (1.0 + p.back * e); float along = up ? q.y : q.x, across = up ? q.x : q.y, wide = up ? fx.aspect : 1.0 / fx.aspect, whole = 1.0 + p.line * e, edge_ = 0.115;
          float4 sum = 0.0, film = premul(p.film) * solid, light = premul(p.light) * solid; float soft = (1.0 + p.back * e) / (up ? fx.size.y : fx.size.x), off = (abs(across) - 0.5) * wide;
          const int N = 28;
          for (int i = 0; i < N; i++) {
            float y = along * dir + 0.5 + n * whole * clamp(t + open * ((float(i) + speck(fx)) / float(N) - 0.5), 0.0, 1.0) + 0.5 * (whole - 1.0), k = floor(y / whole), in_ = y - k * whole - 0.5 * (whole - 1.0); k = clamp(k, 0.0, n);
            float4 c = film; bool next = k > 0.5 && k * 2.0 >= n;
            if (off > 0.0) {
              // Four holes to a frame, with round corners.
              float2 h = float2(off - edge_ * 0.5, (fract(y / whole * 4.0) - 0.5) * whole * 0.25); float hole = clamp(0.5 - sdBox(h, float2(edge_ * 0.24, whole * 0.066), 0.016) / soft, 0.0, 1.0);
              c = mix(film, light, hole); if (off > edge_) c = mix(c, float4(film.rgb * (0.22 + 0.45 * exp(-(off - edge_) * 9.0)), film.a), clamp((off - edge_) / soft, 0.0, 1.0));
            } else if (in_ >= 0.0 && in_ <= 1.0) { float a = (in_ - 0.5) * dir + 0.5; float2 at = up ? float2(across + 0.5, a) : float2(a, across + 0.5); c = over(next ? fx.to(at) : fx.from(at), film * step(1e-4, e)); }
            sum += c;
          }
          return sum / float(N);
        }
        """)
}
