import VFXCore

enum DistortEffects {
    static let all: [EffectDef] = [wave, ripple, twirl, bulge, fisheye, lensDistortion, mirror, turbulence, displacementMap, polar, cornerPin, bend,
                                    shake, beatPulse, heatHaze, underwater, pixelStretch, offset, motionTile, liquify, shape3d] + GlassEffects.all

    /// Metal for effects that take several samples: each pixel starts a little further on (0…1), so steps turn into an even, fine grain.
    /// They need `.blueNoise` as their first asset.
    static let stagger = """
    static float stagger(FX fx) { return fx.auxTile(0, floor(fx.pos) / 128.0).r; }
    """

    /// Metal that tells the picture from the room around it, and a photo or video from a title or cutout.
    static let room = """
    static bool outside(float2 uv) { return any(abs(uv - 0.5) > 0.5); }
    // A photo or video is solid in all four corners.
    static bool solid(FX fx) { return min(min(fx.src(float2(0.01)).a, fx.src(float2(0.99)).a), min(fx.src(float2(0.01, 0.99)).a, fx.src(float2(0.99, 0.01)).a)) > 0.5; }
    // A title or cutout with room around it. What lies in the room, a shadow or an outline, belongs to it.
    static bool loose(FX fx) { return fx.margin && !solid(fx); }
    // For effects that keep a photo's straight frame: true in the room around a photo. What an earlier effect drew there, a shadow perhaps, stays
    // as it is. Within the frame the picture then goes on behind its edge, as if there were no room.
    static bool framed(thread FX &fx) { if (!fx.margin || !solid(fx)) return false; fx.margin = outside(fx.uv); return fx.margin; }
    // The picture past its edge: 1 stretched, 2 mirrored, 3 repeated. It never touches the clear room beside it.
    static float4 beyond(FX fx, float2 uv, int edges) { return fx.src(fx.wrap(uv, edges), 1); }
    """

    /// Metal that the effects here share: reading the picture through a bend, and smooth moving noise.
    static let bends = room + """
    // Photos end in a straight edge, titles and cutouts end before it. This tells which, at the edge next to uv: 1 for a photo.
    // Only photos go on beyond their edge, mirrored or stretched; doing that to a title would repeat bits of its letters.
    static float firm(FX fx, float2 uv) {
      float2 d = min(uv, 1.0 - uv) * fx.size, e = uv;
      if (d.x < d.y) e.x = step(0.5, uv.x); else e.y = step(0.5, uv.y);
      return fx.src(e, 1).a;
    }
    // Reads the picture at a bent place. dx and dy say how far `uv` moves to the next pixel: where the bend squeezes the picture more
    // samples are taken, so nothing shimmers. Clips with room around them keep their own clear edge, whatever the edge setting says.
    static float4 bent(FX fx, float2 uv, float2 dx, float2 dy, int edges) {
      int e = fx.margin ? 0 : edges;
      int nx = clamp(int(ceil(length(dx * fx.size) - 0.25)), 1, 6), ny = clamp(int(ceil(length(dy * fx.size) - 0.25)), 1, 6);
      float4 c = 0.0;
      for (int y = 0; y < ny; y++) for (int x = 0; x < nx; x++) {
        float2 at = uv + dx * ((float(x) + 0.5) / float(nx) - 0.5) + dy * ((float(y) + 0.5) / float(ny) - 0.5);
        c += (e == 0 && fx.margin ? fx.src(at) : beyond(fx, at, e)) * ((e == 1 || e == 2) && outside(at) ? firm(fx, at) : 1.0);
      }
      c /= float(nx * ny);
      if (e == 0 && !fx.margin) { // a clean cut along the picture's edge
        float2 d = min(uv, 1.0 - uv) / max(abs(dx) + abs(dy), 1e-6) + 0.5;
        c *= clamp(d.x, 0.0, 1.0) * clamp(d.y, 0.0, 1.0);
      }
      return c;
    }
    static float4 bent(FX fx, float2 uv, int edges) { return bent(fx, uv, dfdx(uv), dfdy(uv), edges); }

    // The same with the colors pulled apart along `spread` (in uv), as cheap glass does: red one way, blue the other.
    static float4 fringed(FX fx, float2 uv, float2 spread, int edges) {
      float2 dx = dfdx(uv), dy = dfdy(uv);
      if (length(spread * fx.size) < 0.2) return bent(fx, uv, dx, dy, edges);
      float4 a = bent(fx, uv - spread, dx, dy, edges), b = bent(fx, uv - spread * 0.5, dx, dy, edges), c = bent(fx, uv, dx, dy, edges);
      float4 d = bent(fx, uv + spread * 0.5, dx, dy, edges), e = bent(fx, uv + spread, dx, dy, edges);
      return float4((a.r * 2.0 + b.r) / 3.0, (b.g + c.g * 2.0 + d.g) / 4.0, (d.b + e.b * 2.0) / 3.0, (a.a + b.a + c.a + d.a + e.a) / 5.0);
    }

    // The angle of a direction, clockwise from straight up: -PI…PI. Exactly sideways is kept away from the 0 that upsets atan2.
    static float bearing(float2 d) { return atan2(d.x, abs(d.y) < 1e-6 ? 1e-6 : -d.y); }

    // Smooth noise made of random slopes, about -1…1. Rounder than value noise, without its grid.
    static float slope(float3 i, float3 f, float3 c) { return dot(hash33(i + c) * 2.0 - 1.0, f - c); }
    static float swell(float3 p) {
      float3 i = floor(p), f = p - i, u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
      float a = mix(mix(slope(i, f, float3(0, 0, 0)), slope(i, f, float3(1, 0, 0)), u.x), mix(slope(i, f, float3(0, 1, 0)), slope(i, f, float3(1, 1, 0)), u.x), u.y);
      float b = mix(mix(slope(i, f, float3(0, 0, 1)), slope(i, f, float3(1, 0, 1)), u.x), mix(slope(i, f, float3(0, 1, 1)), slope(i, f, float3(1, 1, 1)), u.x), u.y);
      return mix(a, b, u.z) * 1.5;
    }
    // Layers of it, each half as large and half as strong, turned a little so they don't line up.
    static float swells(float3 p, int layers) {
      float s = 0.0, a = 1.0, n = 0.0;
      for (int i = 0; i < layers; i++) { s += a * swell(p); n += a * a; a *= 0.5; p = float3(turn(p.xy, 0.6) * 2.03, p.z * 1.4) + 19.7; }
      return s / sqrt(n);
    }
    """

    static let wave = EffectDef(
        "wave", "Wave", .distort,
        about: "Sends waves through the picture: a gentle sway, a flag in the wind or hard zigzags.",
        tags: ["wavy", "flag", "wobble", "sway", "cloth", "warp", "zigzag", "sine", "jelly"],
        params: [
            .px("height", "Height", 38, 0...1000, "How far the picture is pushed", slider: 0...150),
            .px("length", "Length", 480, 4...8000, "From one crest to the next", slider: 40...1600),
            .number("speed", "Speed", 0.4, -20...20, .times, "Waves per second; 0 stands still", slider: 0...3),
            .angle("angle", "Direction", 0, "Where the waves travel"),
            .choice("shape", "Shape", "smooth", [("smooth", "Smooth"), ("uneven", "Uneven"), ("zigzag", "Zigzag"), ("steps", "Steps")], "Uneven waves look like wind and water"),
            .choice("hold", "Hold", "none", [("none", "Nothing"), ("start", "First Side"), ("both", "Both Sides")], "A side that stays still, like a flag on its pole"),
            .percent("folds", "Folds", 0, 0...100, "Light and shadow on the slopes, so it looks like cloth"),
            .edges(),
        ],
        presets: [
            EffectPreset("Gentle", ["height": 12, "length": 900, "speed": 0.2]),
            EffectPreset("Flag", ["height": 46, "length": 620, "speed": 0.8, "angle": 8, "shape": "uneven", "hold": "start", "folds": 75, "edges": "clear"]),
            EffectPreset("Seasick", ["height": 95, "length": 1300, "speed": 0.35, "angle": 90]),
            EffectPreset("Zigzag", ["height": 22, "length": 110, "speed": 0.5, "angle": 90, "shape": "zigzag"]),
            EffectPreset("Broken Slats", ["height": 34, "length": 150, "speed": 0.25, "angle": 90, "shape": "steps"]),
        ],
        animated: true,
        margin: { $0["height"] * 1.1 },
        shader: bends + """
        // How far a wave pushes (-1…1), x waves from the middle.
        static float crest(float x, float t, int shape) {
          float f = fract(x - t);
          if (shape == 1) return 0.55 * sin((x - t) * TAU) + 0.33 * sin((x * 1.62 - t * 1.3) * TAU + 1.7) + 0.22 * sin((x * 2.71 - t * 1.9) * TAU + 4.1);
          if (shape == 2) return 1.0 - abs(fract(f + 0.25) * 4.0 - 2.0);
          if (shape == 3) return f < 0.5 ? 1.0 : -1.0;
          return sin(f * TAU);
        }
        float4 effect(FX fx, P p) {
          float2 dir = float2(cos(p.angle), sin(p.angle)), side = float2(-dir.y, dir.x), q = fx.pos - fx.size * 0.5;
          float along = dot(q, dir), s = clamp(along / dot(abs(dir), fx.size) + 0.5, 0.0, 1.0); // 0 on the side the waves come from, 1 where they go
          float grip = p.hold == 0 ? 1.0 : (p.hold == 1 ? s * (1.6 - 0.6 * s) : sin(s * PI));
          float x = along / p.length, t = fx.time * p.speed;
          // Uneven waves don't run in straight lines.
          if (p.shape == 1) x += 0.12 * sin(dot(q, side) / p.length * 2.3 + t);
          float lift = crest(x, t, p.shape), before = crest(x - 0.25, t, p.shape);
          // Folds of cloth come towards us, which also squeezes the picture along the way.
          float2 push = side * lift * p.height + dir * before * p.height * 0.7 * p.folds;
          float4 c = bent(fx, fx.uv + push * grip / fx.size, p.edges);
          float tilt = (crest(x + 0.04, t, p.shape) - crest(x - 0.04, t, p.shape)) * 2.0 * grip * p.folds;
          c.rgb *= 1.0 + tilt * 0.42 - 0.12 * p.folds * grip;
          c.rgb += c.a * 0.16 * pow(clamp(tilt, 0.0, 1.0), 4.0);
          return c;
        }
        """)

    static let ripple = EffectDef(
        "ripple", "Ripple", .distort,
        about: "Rings spread from a point and fade, as if something fell into water. They can run all the time, once, or on every beat.",
        tags: ["water", "drop", "rings", "pond", "pool", "shockwave", "dream sequence", "flashback", "beat"],
        params: [
            .px("height", "Height", 30, 0...500, "How far the rings push the picture", slider: 0...120),
            .px("length", "Ring Width", 210, 4...4000, "From one ring to the next", slider: 20...600),
            .spot("center", "Center", 50, 50, "Where the rings begin"),
            .px("reach", "Reach", 1300, 10...10000, "How far the rings get before they have faded", slider: 100...2500),
            .number("speed", "Speed", 1.2, -20...20, .times, "Rings per second", slider: 0...6),
            .choice("when", "When", "always", [("always", "Always"), ("start", "Once, at the Start"), ("beat", "On Every Beat")], "Beats are the beat markers on the timeline"),
            .percent("shine", "Shine", 50, 0...100, "Light on the slopes of the rings"),
            .edges(),
        ],
        presets: [
            EffectPreset("Pond", ["height": 18, "length": 80, "reach": 900, "speed": 0.9, "shine": 70]),
            EffectPreset("One Drop", ["height": 56, "length": 240, "reach": 2400, "speed": 2.2, "when": "start", "shine": 70]),
            EffectPreset("Shockwave", ["height": 150, "length": 420, "reach": 2600, "speed": 4, "when": "beat", "shine": 25]),
            EffectPreset("Hypnotic", ["height": 34, "length": 70, "reach": 6000, "speed": 1.5, "shine": 0]),
        ],
        animated: true,
        margin: { $0["height"] },
        follows: { $0.text("when") == "beat" ? [.beats] : [] },
        shader: bends + """
        // The water's height at a distance r. Rings that started at a moment have a front, which has got `far` by now.
        static float ring(float r, P p, float t) {
          float still = smoothstep(0.0, p.length * 0.6, r); // the middle has no direction to be pushed in
          if (p.when == 0) return sin((r / p.length - t * p.speed) * TAU) * exp(-1.5 * r / p.reach) * still;
          float far = (t * abs(p.speed) + (p.when == 2 ? 1.0 : 0.3)) * p.length, x = (far - r) / p.length;
          return sin(x * TAU) * smoothstep(0.0, 0.8, x) * exp(-0.4 * max(x, 0.0) - 1.6 * far / p.reach) * still;
        }
        float4 effect(FX fx, P p) {
          float2 q = fx.pos - p.center * fx.size; float r = length(q), t = p.when == 2 ? fx.beat : fx.time, e = p.length * 0.03;
          float2 out_ = q / max(r, 1e-3);
          float h = ring(r, p, t), steep = (ring(r + e, p, t) - ring(max(r - e, 0.0), p, t)) * 2.6;
          float4 c = bent(fx, fx.uv - out_ * h * p.height / fx.size, p.edges);
          // The slopes that face the light (top left) catch it, the others turn darker.
          float lit = dot(out_, float2(-0.5, -0.86)) * steep * p.shine * min(p.height / p.length * 14.0, 1.0);
          lit = clamp(lit * 1.6, -1.0, 1.0);
          c.rgb *= 1.0 + lit * (lit < 0.0 ? 0.6 : 0.5);
          c.rgb += (c.a - c.rgb * 0.6) * 0.75 * pow(max(lit, 0.0), 9.0);
          return c;
        }
        """)

    static let twirl = EffectDef(
        "twirl", "Twirl", .distort,
        about: "Turns the middle of the picture into a whirlpool. Keyframe the angle to wind it up.",
        tags: ["swirl", "whirl", "spiral", "vortex", "whirlpool", "twist", "spin"],
        params: [
            .angle("angle", "Angle", 210, "How far the middle is turned; negative goes the other way"),
            .percent("size", "Size", 150, 1...1000, "Across, compared with the picture's shorter side"),
            .percent("tight", "Tightness", 30, 0...100, "Keeps the turning near the middle"),
            .spot("center", "Center", 50, 50, "What it turns around"),
            .edges(),
        ],
        presets: [
            EffectPreset("Slight Twist", ["angle": 60, "size": 180, "tight": 0]), EffectPreset("Whirlpool", ["angle": 720, "size": 170, "tight": 45]),
            EffectPreset("Drain", ["angle": -1400, "size": 260, "tight": 85]),
        ],
        shader: bends + """
        float4 effect(FX fx, P p) {
          bool keep = framed(fx); float2 q = fx.centered(p.center); float r = length(q) / (0.5 * p.size * min(fx.aspect, 1.0));
          float a = p.angle * pow(max(1.0 - r, 0.0), mix(1.5, 5.0, p.tight));
          float4 c = bent(fx, fx.uncentered(turn(q, a), p.center), p.edges);
          return keep ? fx.src() : c;
        }
        """)

    static let bulge = EffectDef(
        "bulge", "Bulge", .distort,
        about: "Blows a round part of the picture up like a balloon, or pinches it together with a negative amount.",
        tags: ["pinch", "inflate", "balloon", "sphere", "big eyes", "big head", "fat face", "squeeze", "punch", "lens", "funny face", "squish"],
        params: [
            .percent("amount", "Amount", 60, -100...100, "Above 0 it swells, below 0 it shrinks"),
            .percent("size", "Size", 130, 1...1000, "Across, compared with the picture's shorter side"),
            .spot("center", "Center", 50, 50, "What swells or shrinks"),
            .choice("shape", "Shape", "round", [("round", "Round"), ("picture", "Like the Picture")], "A circle, or an oval as wide as the picture"),
            .edges(),
        ],
        presets: [
            EffectPreset("Balloon", ["amount": 85, "size": 110]), EffectPreset("Pinch", ["amount": -70, "size": 150]),
            EffectPreset("Slight Swell", ["amount": 28, "size": 130, "shape": "picture"]),
        ],
        shader: bends + """
        // Both keep the rim where it is and leave it without a crease. One is the exact opposite of the other.
        static float swelled(float r, float k) { float x = 1.0 - r * r * r; return r * (1.0 - k * x * x); }
        static float pinched(float r, float k) {
          float v = r;
          for (int i = 0; i < 9; i++) { float c = v * v * v, x = 1.0 - c, a = 1.0 - k * x * x; v = clamp(v - (v * a - r) / (a + 6.0 * k * c * x), r, 1.0); }
          return v;
        }
        float4 effect(FX fx, P p) {
          bool keep = framed(fx); float2 q = fx.centered(p.center);
          float2 rim = 0.5 * p.size * (p.shape == 0 ? float2(min(fx.aspect, 1.0)) : float2(fx.aspect, 1.0));
          float r = length(q / rim), k = p.amount > 0.0 ? 0.92 * p.amount : -0.82 * p.amount;
          if (r < 1.0) q *= (p.amount > 0.0 ? swelled(r, k) : pinched(r, k)) / max(r, 1e-5);
          float4 c = bent(fx, fx.uncentered(q, p.center), p.edges);
          return keep ? fx.src() : c;
        }
        """)

    static let fisheye = EffectDef(
        "fisheye", "Fisheye", .distort,
        about: "The look of an extremely wide lens: the middle comes close, lines bow outwards and the corners can fall into the dark.",
        tags: ["wide angle", "skate video", "skateboard", "action camera", "lens", "barrel", "peephole", "door", "round"],
        params: [
            .percent("amount", "Amount", 80, 0...100, "How wide the lens is"),
            .choice("corners", "Corners", "dark", [("filled", "Filled"), ("dark", "Dark"), ("clear", "Clear")], "Filled stretches the picture into them; otherwise the lens is round"),
            .percent("circle", "Lens Circle", 62, -80...150, "How large the round picture is: 0 touches the nearest edges, 100 reaches the corners").when("corners", "dark", "clear"),
            .percent("soft", "Edge Softness", 20, 0...100, "How gently the round picture ends").when("corners", "dark", "clear"),
            .percent("fringe", "Color Fringe", 40, 0...100, "Red and blue rims towards the edge, as real glass has"),
            .percent("zoom", "Zoom", 100, 20...400, "Below 100 more of the picture shows"),
        ],
        presets: [
            EffectPreset("Skate Video", ["amount": 92, "circle": 42, "soft": 10, "fringe": 60]), EffectPreset("Action Camera", ["amount": 75, "corners": "filled", "fringe": 12]),
            EffectPreset("Peephole", ["amount": 100, "circle": -12, "soft": 34, "fringe": 70]),
            EffectPreset("Round Cutout", ["amount": 85, "corners": "clear", "circle": -6, "soft": 0, "fringe": 20]),
        ],
        shader: bends + """
        float4 effect(FX fx, P p) {
          float2 q = fx.centered(); float r = length(q), shorter = 0.5 * min(fx.aspect, 1.0), corner = 0.5 * length(float2(fx.aspect, 1.0));
          bool keep = framed(fx), round_ = p.corners != 0 && solid(fx); // titles have no corners to darken, a circle would only cost them letters
          float rim = round_ ? max(mix(shorter, corner, p.circle), 0.05) : corner, dark = p.corners == 1 ? 1.0 : 0.0;
          float4 rest = p.corners == 2 ? float4(0.0) : fx.src(); // a round picture has no use for a shadow around its old corners
          if (round_ && r > rim * 1.02) return keep ? rest : float4(0.0, 0.0, 0.0, dark);
          // A fisheye draws the angle to a thing as its distance from the middle, a normal lens draws the tangent of the angle.
          // At the rim the two agree, so that nothing from outside the picture is needed.
          float wide = max(p.amount * 1.22, 1e-3), scale = clamp(rim, shorter, corner) / tan(wide) / p.zoom, far = r / rim;
          float2 at = q * (far < 1e-3 ? wide / rim : tan(min(far * wide, 1.45)) / max(r, 1e-5)) * scale;
          float4 c = fringed(fx, fx.uncentered(at, 0.5), at / float2(fx.aspect, 1.0) * p.fringe * 0.026 * far * far, 2);
          if (keep || !round_) return keep ? rest : c;
          // The round picture ends a little later for blue than for red.
          float soft = max(p.soft * 0.5 * rim, 1.5 / fx.size.y);
          float3 in_ = smoothstep(float3(0.0), float3(1.0), (rim * (1.0 + float3(-0.014, 0.0, 0.018) * p.fringe) - r) / soft);
          c.rgb *= in_ * mix(1.0, 0.7, smoothstep(0.35, 1.0, far));
          return float4(c.rgb, mix(c.a * in_.g, 1.0, dark));
        }
        """)

    static let lensDistortion = EffectDef(
        "lensDistortion", "Lens Distortion", .distort,
        about: "Bows straight lines like a real lens, with color fringes. Remove takes the bow out of a shot, or puts back what was measured.",
        tags: ["barrel", "pincushion", "chromatic aberration", "fringe", "straighten", "undistort", "correct", "optics"],
        params: [
            .percent("amount", "Amount", 60, -100...100, "Above 0 lines bow outwards (barrel), below 0 inwards (pincushion)"),
            .percent("corners", "Corner Bend", 0, -100...100, "Bends the corners more, or back again"),
            .percent("fringe", "Color Fringe", 40, 0...100, "Red and blue edges that grow away from the middle"),
            .choice("mode", "Mode", "add", [("add", "Add"), ("remove", "Remove")], "Remove undoes the same amount"),
            .toggle("fill", "Fill the Frame", true, "Zooms so that no edge shows"),
            .spot("center", "Center", 50, 50, "Where the lens pointed"),
        ],
        presets: [
            EffectPreset("Old Zoom Lens", ["amount": 28, "fringe": 45]), EffectPreset("Pincushion", ["amount": -70, "fringe": 25]),
            EffectPreset("Toy Lens", ["amount": 85, "corners": 40, "fringe": 100]), EffectPreset("Straighten Wide Shot", ["amount": 30, "fringe": 0, "mode": "remove"]),
            EffectPreset("Fringe Only", ["amount": 0, "fringe": 70]),
        ],
        margin: { abs($0["amount"]) * 2 },
        showcase: ["amount": 75, "corners": 20, "fringe": 100, "fill": false],
        shader: bends + """
        // How far from the middle (1 is the corner) the lens fetches what it shows at r.
        static float through(float r, float2 k) { float r2 = r * r; return r * (1.0 + k.x * r2 + k.y * r2 * r2); }
        static float back(float r, float2 k) {
          float v = r;
          for (int i = 0; i < 9; i++) { float v2 = v * v; v = clamp(v - (through(v, k) - r) / max(1.0 + 3.0 * k.x * v2 + 5.0 * k.y * v2 * v2, 0.15), 0.0, 3.0); }
          return v;
        }
        float4 effect(FX fx, P p) {
          bool keep = framed(fx);
          float2 k = float2(p.amount * (p.amount > 0.0 ? 0.8 : 0.28), p.corners * 0.4);
          if (p.corners < 0.0) k.y = max(k.y, p.corners * (0.92 + 3.0 * k.x) / 5.0); // more would fold the corners over
          // Lines that bow inwards turn back at some distance. That is outside a photo, but not always outside a title: it gets a larger lens, and
          // what is still farther away stays clear.
          float w = 9.0 * k.x * k.x - 20.0 * k.y, low = sqrt(max(w, 0.0)) - 3.0 * k.x, turn_ = w < 0.0 || low <= 0.0 ? 1e3 : sqrt(2.0 / low);
          float2 far = max(p.center, 1.0 - p.center) * float2(fx.aspect, 1.0); float R = length(far), zoom = 1.0; // 1 is the farthest corner
          if (loose(fx)) R *= max(1.15 / through(turn_, k), 1.0);
          float2 q = fx.centered(p.center) / R;
          if (p.fill) {
            // The corner and the middles of the sides: what is fetched there must stay inside the picture.
            float3 edge_ = float3(1.0, far / R);
            for (int i = 0; i < 3; i++) zoom = min(zoom, (p.mode == 0 ? back(edge_[i], k) : through(edge_[i], k)) / edge_[i]);
          }
          float r = length(q) * zoom, s = p.mode == 0 ? through(r, k) : back(r, k);
          float2 at = fx.uncentered(q * (r < 1e-5 ? 1.0 : s / r) * zoom * R, p.center);
          float4 c = fringed(fx, at, (at - p.center) * p.fringe * 0.012 * (p.mode == 0 ? 1.0 : -1.0) * (0.25 + r * r), p.fill ? 1 : 0);
          return keep ? fx.src() : c * step(r, p.mode == 0 ? turn_ : through(turn_, k));
        }
        """)

    static let mirror = EffectDef(
        "mirror", "Mirror", .distort,
        about: "Shows one half of the picture twice, mirrored along a line, or one quarter four times.",
        tags: ["reflect", "symmetry", "flip", "kaleidoscope", "half", "copy"],
        params: [
            .choice("sides", "Mirror", "leftRight", [("leftRight", "Left and Right"), ("topBottom", "Top and Bottom"), ("both", "Both")], "Which way the picture is flipped"),
            .choice("keep", "Keep", "second", [("first", "Left or Top"), ("second", "Right or Bottom")], "The half that is shown twice"),
            .spot("center", "Line at", 50, 50, "Where the two halves meet"),
            .angle("angle", "Turn", 0, "Slants the line"),
        ],
        presets: [
            EffectPreset("Left Half", ["keep": "first"]), EffectPreset("Lake", ["sides": "topBottom", "keep": "first", "center": .point(Vec2(50, 60))]),
            EffectPreset("Four Corners", ["sides": "both"]), EffectPreset("Diagonal", ["angle": 35]),
        ],
        // The mirrored half of a title can reach past the old edge: when the line is off the middle, or slanted.
        margin: { v in
            let line: Vec2 = v.point("center"), off: Double = max(abs(line.x - 50) * 23, abs(line.y - 50) * 13)
            return min(off + (v["angle"].truncatingRemainder(dividingBy: 90) == 0 ? 0 : 400), 1200)
        },
        shader: bends + """
        float4 effect(FX fx, P p) {
          bool keep = framed(fx); float2 q = turn(fx.pos - p.center * fx.size, -p.angle), side = p.keep == 0 ? -abs(q) : abs(q);
          if (p.sides != 1) q.x = side.x;
          if (p.sides != 0) q.y = side.y;
          float4 c = bent(fx, p.center + turn(q, p.angle) / fx.size, 2);
          return keep ? fx.src() : c;
        }
        """)

    static let turbulence = EffectDef(
        "turbulence", "Turbulent Displace", .distort,
        about: "Pushes the picture around with slowly changing noise: melting, smoke, liquid edges, hand-drawn wobble. Great on titles.",
        tags: ["distort", "liquid", "smoke", "organic", "noise", "wobble", "rough edges", "wiggle", "warp", "fire", "melt", "acid"],
        params: [
            .px("amount", "Amount", 70, 0...2000, "How far the picture is pushed", slider: 0...300),
            .px("size", "Size", 360, 4...8000, "How large the bends are", slider: 20...1200),
            .integer("detail", "Detail", 3, 1...6, "Adds smaller bends on top"),
            .choice("kind", "Movement", "free", [("free", "Free"), ("swirls", "Swirls"), ("blobs", "Blobs"), ("sideways", "Sideways"), ("upDown", "Up and Down")], "Which way it pushes"),
            .number("speed", "Speed", 0.3, 0...20, .times, "How fast it changes; 0 stands still", slider: 0...3),
            .edges(),
            .seed(),
        ],
        presets: [
            EffectPreset("Slow Melt", ["amount": 130, "size": 700, "detail": 2, "speed": 0.15]),
            EffectPreset("Liquid", ["amount": 100, "size": 520, "detail": 2, "kind": "swirls", "speed": 0.4]),
            EffectPreset("Rough Edges", ["amount": 9, "size": 26, "detail": 3, "speed": 0]), EffectPreset("Hand Drawn", ["amount": 7, "size": 90, "detail": 2, "speed": 6]),
            EffectPreset("Up in Smoke", ["amount": 240, "size": 520, "detail": 5, "kind": "upDown", "speed": 0.25]),
        ],
        // Half size is plenty for the pushing itself: the smallest bends are many pixels wide.
        passes: [.run("push", scale: 0.5), .run("effect")],
        animated: true,
        margin: { $0["amount"] * 1.35 },
        shader: bends + """
        float4 push(FX fx, P p) {
          float3 q = float3(fx.pos / p.size, fx.time * p.speed) + float3(0.0, 0.0, float(p.seed) * 7.31);
          if (p.kind == 0) return float4(swells(q, p.detail), swells(q + float3(53.1, 17.9, 5.3), p.detail), 0.0, 1.0);
          if (p.kind >= 3) return float4(p.kind == 3 ? swells(q, p.detail) : 0.0, p.kind == 4 ? swells(q, p.detail) : 0.0, 0.0, 1.0);
          // The slope of a hilly surface: along it things gather in blobs, across it they turn in swirls.
          float e = 0.03, h = swells(q, p.detail);
          float2 g = (float2(swells(q + float3(e, 0, 0), p.detail), swells(q + float3(0, e, 0), p.detail)) - h) / e * 0.42;
          return float4(p.kind == 1 ? float2(g.y, -g.x) : g, 0.0, 1.0);
        }
        float4 effect(FX fx, P p) { return bent(fx, fx.uv + fx.prev(fx.uv).xy * p.amount / fx.size, p.edges); }
        """)

    static let displacementMap = EffectDef(
        "displacementMap", "Displacement Map", .distort,
        about: "Pushes the picture around by another image or video, or by itself: brightness, colors or relief bend it like carved or molten glass.",
        tags: ["map", "refraction", "texture", "glass", "relief", "warp", "push", "liquid", "melt"],
        params: [
            ParamSpec(id: "map", name: "Map", kind: .media, def: "", help: "The image or video that does the pushing. Without one the picture pushes itself"),
            .px("amount", "Amount", 70, -4000...4000, "How far the strongest parts push", slider: -300...300),
            .choice("use", "Push By", "relief", [("relief", "Relief"), ("brightness", "Brightness"), ("colors", "Red and Green")],
                    "Relief: slopes refract like glass. Brightness: bright one way, dark the other. Red pushes sideways, green up and down"),
            .angle("angle", "Direction", 0, "Where bright parts push").when("use", "brightness"),
            .px("smooth", "Smoothing", 20, 0...400, "Softens the map, so the picture bends instead of breaking up", slider: 0...100),
            .percent("shine", "Shine", 60, 0...100, "Light on the map's relief"),
            .edges(),
        ],
        presets: [
            EffectPreset("Carved Glass", ["amount": 110, "smooth": 9, "shine": 100]), EffectPreset("Thick Glass", ["amount": 160, "smooth": 60, "shine": 70]),
            EffectPreset("Push Right", ["use": "brightness", "amount": 160, "smooth": 40, "shine": 0]),
            EffectPreset("Color Driven", ["use": "colors", "amount": 160, "smooth": 50, "shine": 0]),
        ],
        passes: [.run("map", scale: 0.5), .blur(scale: 0.5) { $0["smooth"] }, .run("effect")],
        assets: [.media("map")],
        margin: { abs($0["amount"]) },
        shader: bends + """
        // The map around its neutral gray, so that clear parts push nothing. It goes on past the frame, or the frame itself would push.
        float4 map(FX fx, P p) {
          bool chosen = fx.auxT[0].get_width() > 1, free_ = loose(fx); // otherwise there is only a single clear pixel, and the picture pushes itself
          float2 e = 0.5 * fx.texel(); float4 m = chosen ? fx.aux(0, clamp(fx.wrap(fx.uv, free_ ? 2 : 1), e, 1.0 - e)) : (free_ ? fx.src() : fx.src(fx.uv, 1));
          // Dark is thick glass. Letters and cutouts that push themselves are always thick, whatever their color, and swell like drops.
          bool drops = !chosen && free_ && p.use == 0;
          return float4(m.rgb - 0.5 * m.a, drops ? 0.5 * luma(m.rgb) - 0.75 * m.a : luma(m.rgb) - 0.5 * m.a);
        }
        float4 effect(FX fx, P p) {
          float4 m = fx.prev(fx.uv);
          float2 e = max(p.smooth * 0.5, 1.5) / fx.size;
          float2 g = float2(fx.prev(fx.uv + float2(e.x, 0)).a - fx.prev(fx.uv - float2(e.x, 0)).a, fx.prev(fx.uv + float2(0, e.y)).a - fx.prev(fx.uv - float2(0, e.y)).a);
          // Slopes are compared over the width of the smoothing, so softening the map doesn't flatten the effect.
          g = g * 6.0 / (1.0 + length(g) * 6.0);
          float2 push = p.use == 0 ? g : (p.use == 1 ? float2(cos(p.angle), sin(p.angle)) * m.a * 2.0 : m.rg * 2.0);
          bool keep = p.edges > 0 && framed(fx); // a photo's outline only bends where its edges are clear
          float4 c = bent(fx, fx.uv - push * p.amount / fx.size, p.edges);
          float lit = -dot(g, float2(0.6, 0.8)) * p.shine; // from the top left
          c.rgb *= 1.0 + lit * (lit < 0.0 ? 0.7 : 0.5);
          c.rgb += (c.a - c.rgb) * 0.8 * max(lit, 0.0) * max(lit, 0.0);
          return keep ? fx.src() : c;
        }
        """)

    static let polar = EffectDef(
        "polar", "Polar Coordinates", .distort,
        about: "Rolls the picture up into a little planet or a tunnel, or unrolls something round into a strip. Keyframe the amount to watch it curl up.",
        tags: ["little planet", "tiny planet", "tunnel", "circle", "globe", "unwrap", "panorama", "roll", "360"],
        params: [
            .percent("amount", "Amount", 100, 0...100, "0 is the flat picture, 100 a closed circle"),
            .choice("shape", "Shape", "planet", [("planet", "Little Planet"), ("tunnel", "Tunnel"), ("unroll", "Unroll")],
                    "Planet: the ground is in the middle. Tunnel: the sky is. Unroll goes back"),
            .percent("size", "Size", 68, 2...400, "How large the planet or the tunnel's end is"),
            .angle("turn", "Turn", 0, "Rolls it around"),
            .percent("seam", "Seam Blend", 14, 0...100, "How softly the two ends of the picture meet"),
            .percent("offset", "Slide", 0, -1000...1000, "Moves the picture around the circle"),
        ],
        presets: [
            EffectPreset("Small Planet", ["size": 34, "turn": -20]), EffectPreset("Tunnel", ["shape": "tunnel", "size": 36]),
            EffectPreset("Half Rolled", ["amount": 45]), EffectPreset("Unroll", ["shape": "unroll"]),
        ],
        margin: { max($0["size"] - 50, 0) * 11 + ($0["amount"] < 100 ? 400 : 0) },
        shader: bends + """
        // The picture as a ring: u goes on past its ends (mirrored), v from 0 at the top to 1 at the bottom.
        static float4 strip(FX fx, float2 uv, float2 wide, float slide) {
          if (slide != 0.0) uv.x = fract((uv.x + slide) * 0.5) * 2.0;
          return bent(fx, uv, float2(wide.x, 0.0), float2(0.0, wide.y), 2);
        }
        float4 effect(FX fx, P p) {
          bool free_ = loose(fx), keep = framed(fx);
          float2 q = turn(fx.centered(), -p.turn), px = fx.texel() * float2(fx.aspect, 1.0);
          if (p.shape == 2) {
            float a = (fx.uv.x - 0.5 + p.offset) * TAU + p.turn; float2 dir = float2(sin(a), -cos(a));
            float2 at = fx.uncentered(dir * (1.0 - fx.uv.y) * p.size * 1.2, 0.5);
            float4 c = bent(fx, mix(fx.uv, at, p.amount), 2) * (outside(fx.uv) ? 1.0 - p.amount : 1.0);
            return keep ? fx.src() : c;
          }
          bool tunnel = p.shape == 1; if (tunnel) q.y = -q.y;
          if (keep || p.amount <= 0.0) return fx.src();
          float k = clamp(p.amount, 5e-4, 1.0), arc = k * TAU, ring = fx.aspect / TAU * (1.0 / k - 1.0); // the ground's distance from the circle's middle
          float2 d = q - float2(0.0, mix(0.5, 0.0, k) + ring);
          float r = length(d), a = bearing(d), up = r - ring;
          // Around a planet the sky gets farther and farther away, as on a globe looked at from below. Letters would only smear, they keep their height.
          float s = max(p.size * 0.5, 1e-3), v = mix(up, free_ ? up * 0.5 / s : 2.0 / PI * atan(up / s), k), dv = mix(1.0, free_ ? 0.5 / s : 2.0 / PI * s / (s * s + up * up), k);
          float2 wide = float2(min(1.0 / (arc * max(r, 1e-4)), 40.0), dv) * px.y;
          float2 uv = float2(0.5 + a / arc, 1.0 - v); float2 other = float2(uv.x - sign(a) * TAU / arc, uv.y);
          if (tunnel) { uv.y = v; other.y = v; }
          // A photo with rounded corners is solid at the top and bottom, a title is not. It becomes a round disc, and its ends meet like those of any photo.
          bool disc = free_ && min(fx.src(float2(0.5, 0.01)).a, fx.src(float2(0.5, 0.99)).a) > 0.5; float2 in_ = 1.0;
          if (disc) { fx.margin = false; in_ = clamp(min(uv, 1.0 - uv) / wide + 0.5, 0.0, 1.0); if (k > 0.999) in_.x = 1.0; }
          // Near the seam each side fades halfway into the other. That would only cost a title letters.
          float near = free_ && !disc ? 0.0 : 0.5 * smoothstep(1.0 - p.seam, 1.0, abs(a) / PI) * step(1e-4, p.seam);
          float4 c = strip(fx, uv, wide, p.offset); if (near > 0.001) c = mix(c, strip(fx, other, wide, p.offset), near);
          return c * in_.x * in_.y;
        }
        """)

    static let cornerPin = EffectDef(
        "cornerPin", "Corner Pin", .distort,
        about: "Drags the picture by its four corners in true perspective: onto a screen, a sign or a wall. Straighten does the opposite.",
        tags: ["perspective", "distort", "screen replacement", "skew", "four corners", "keystone", "billboard", "quad"],
        params: [
            .spot("topLeft", "Top Left", 12, 14, "Where the picture's top left corner goes"), .spot("topRight", "Top Right", 94, 3, "Where its top right corner goes"),
            .spot("bottomRight", "Bottom Right", 94, 97, "Where its bottom right corner goes"), .spot("bottomLeft", "Bottom Left", 12, 86, "Where its bottom left corner goes"),
            .choice("mode", "Mode", "pin", [("pin", "Pin"), ("straighten", "Straighten")], "Pin moves the picture's corners there. Straighten pulls the marked part to the whole frame"),
            .px("soft", "Soft Edge", 0, 0...400, "Fades the borders", slider: 0...60).when("mode", "pin"),
        ],
        presets: [
            EffectPreset("Flat", ["topLeft": .point(Vec2(0, 0)), "topRight": .point(Vec2(100, 0)), "bottomRight": .point(Vec2(100, 100)), "bottomLeft": .point(Vec2(0, 100))]),
            EffectPreset("Opening Titles", ["topLeft": .point(Vec2(36, 24)), "topRight": .point(Vec2(64, 24)), "bottomRight": .point(Vec2(112, 104)), "bottomLeft": .point(Vec2(-12, 104))]),
            EffectPreset("Turned Right", ["topLeft": .point(Vec2(6, 3)), "topRight": .point(Vec2(88, 16)), "bottomRight": .point(Vec2(88, 84)), "bottomLeft": .point(Vec2(6, 97))]),
        ],
        // How far the farthest corner is outside, on a frame of the usual width.
        margin: { v in
            let spots: [Vec2] = ["topLeft", "topRight", "bottomRight", "bottomLeft"].map { v.point($0) }
            let out: [Double] = spots.map { max(-$0.x, $0.x - 100, -$0.y, $0.y - 100, 0) }
            return (out.max() ?? 0) * 19.2 + 2
        },
        shader: bends + """
        static float cross2(float2 a, float2 b) { return a.x * b.y - a.y * b.x; }
        // The matrix that takes the unit square to four corners, in perspective.
        static float3x3 corners4(float2 a, float2 b, float2 c, float2 d) {
          float2 s = a - b + c - d, e = b - c, f = d - c; float n = cross2(e, f); n = abs(n) < 1e-6 ? 1e-6 : n;
          float g = cross2(s, f) / n, h = cross2(e, s) / n;
          return float3x3(float3(b - a + g * b, g), float3(d - a + h * d, h), float3(a, 1.0));
        }
        // What an earlier effect drew around a photo, a shadow perhaps, without a trace of the photo itself.
        static float4 aside(FX fx, float2 uv) {
          float2 o = uv - 0.5, over = (abs(o) - 0.5) * fx.size, away = 0.5 + sign(o) * max(abs(o), 0.5 + 0.5 / fx.size);
          return fx.margin ? fx.src(select(uv, away, over > 0.0 || over == max(over.x, over.y))) : 0.0;
        }
        float4 effect(FX fx, P p) {
          float3x3 m = corners4(p.topLeft, p.topRight, p.bottomRight, p.bottomLeft);
          if (p.mode == 1) { float3 h = m * float3(fx.uv, 1.0); return bent(fx, h.xy / h.z, 1); }
          // Its inverse, but for a factor whose sign tells the front from the back.
          float3x3 back = transpose(float3x3(cross(m[1], m[2]), cross(m[2], m[0]), cross(m[0], m[1])));
          float3 h = back * float3(fx.uv, 1.0) * sign(dot(m[0], cross(m[1], m[2])));
          float2 uv = h.xy / (abs(h.z) < 1e-7 ? 1e-7 : h.z), dx = dfdx(uv), dy = dfdy(uv);
          if (h.z <= 0.0) return 0.0;
          if (p.soft < 0.5 && loose(fx)) return bent(fx, uv, dx, dy, 0);
          float4 rest = p.soft < 0.5 ? aside(fx, uv) : 0.0;
          fx.margin = false; // the edge of a photo is cut here instead, by the pixels to each side, measured where they are drawn
          float4 c = bent(fx, clamp(uv, 0.0, 1.0), dx, dy, 1);
          float2 wide = max(float2(length(float2(dx.x, dy.x)), length(float2(dx.y, dy.y))), 1e-7), d = min(uv, 1.0 - uv) / wide;
          float2 k = p.soft < 0.5 ? clamp(d + 0.5, 0.0, 1.0) : smoothstep(float2(0.0), float2(1.0), d / p.soft);
          return mix(rest, c, k.x * k.y);
        }
        """)

    static let bend = EffectDef(
        "bend", "Bend", .distort,
        about: "Bends the whole picture along a curve: titles on an arc, a rising wave, a narrow waist, or wrapped around a column.",
        tags: ["arc", "arch", "curve", "curved text", "text on a curve", "warp", "cylinder", "squeeze", "rainbow", "roll", "funhouse mirror", "carnival", "funny"],
        params: [
            .angle("amount", "Bend", 70, "How far it is bent: 360 closes an arc to a circle. Negative goes the other way", -360...360),
            .choice("style", "Style", "arc", [("arc", "Arc"), ("arch", "Arch"), ("fan", "Fan"), ("rise", "Rise"), ("waist", "Waist"), ("column", "Column")],
                    "Arc turns the sides, Arch only lifts them, Fan keeps the bottom straight, Rise is an S, Waist narrows the middle, Column wraps it around a cylinder"),
            .choice("axis", "Along", "width", [("width", "Width"), ("height", "Height")], "Which side of the picture is bent"),
            .percent("zoom", "Zoom", 100, 10...400, "Makes up for what the bend pushes out of the frame"),
            .edges(),
        ],
        presets: [
            EffectPreset("Rainbow", ["amount": 180, "zoom": 82, "edges": "clear"]), EffectPreset("Smile", ["amount": -60]),
            EffectPreset("Rise", ["style": "rise", "amount": 90]), EffectPreset("Hourglass", ["style": "waist", "amount": 110]),
            EffectPreset("Column", ["style": "column", "amount": 170, "edges": "clear"]), EffectPreset("Funhouse Mirror", ["style": "waist", "axis": "height", "amount": -150]),
        ],
        margin: { min(abs($0["amount"]) * 8, 640) },
        shader: bends + """
        float4 effect(FX fx, P p) {
          bool tall = p.axis == 1; float2 q = fx.centered() / p.zoom, size = float2(fx.aspect, 1.0);
          if (tall) { q = q.yx; size = size.yx; }
          float a = p.amount, k = a / PI, way = a < 0.0 ? -1.0 : 1.0, shade = 1.0, round_ = 1e6;
          float x = q.x / size.x * 2.0, lift = size.x * 0.25 * k; // x is -1…1 across the picture
          if (abs(a) < 1e-3) {}
          else if (p.style == 0) {
            // The line through the middle keeps its length and becomes part of a circle. The whole arc stays in the middle of the frame.
            float r = size.x / abs(a), top = r + size.y * 0.5, end = cos(min(abs(a) * 0.5, PI)), low = (end > 0.0 ? max(r - size.y * 0.5, 0.0) : top) * end;
            float2 d = float2(q.x, q.y * way - (top + low) * 0.5); // from the circle's middle
            q = float2(bearing(d) * r, (r - length(d)) * way); round_ = TAU * r;
          }
          else if (p.style == 1) q.y -= lift * (x * x - 0.5);
          else if (p.style == 2) q.y -= lift * (x * x - 0.5) * (0.5 - q.y / size.y);
          else if (p.style == 3) q.y += lift * sin(clamp(x, -1.0, 1.0) * PI * 0.5);
          else if (p.style == 4) q.y /= max(1.0 - 0.8 * tanh(k) * (0.5 + 0.5 * cos(clamp(x, -1.0, 1.0) * PI)), 0.05);
          else {
            // Seen from the front, the sides of a column turn away: they get narrower, smaller and darker.
            float half_ = clamp(abs(a) * 0.5, 0.01, PI * 0.5), r = size.x * 0.5 / half_, s = q.x / r;
            float t = asin(clamp(s, -1.0, 1.0)), z = cos(t), near = 1.0 - (1.0 - z) * 0.28 * way;
            q = float2(t * r, q.y / near); shade = mix(1.0, 0.35 + 0.65 * z, 0.8);
            if (abs(s) > 1.0) q.x = size.x * 4.0;
          }
          // Where the circle closes, q jumps once around: that is no real step from pixel to pixel.
          float2 dx = dfdx(q), dy = dfdy(q); dx.x -= round_ * round(dx.x / round_); dy.x -= round_ * round(dy.x / round_);
          if (tall) { q = q.yx; dx = dx.yx; dy = dy.yx; }
          float2 wide = float2(fx.aspect, 1.0);
          float4 c = bent(fx, fx.uncentered(q, 0.5), dx / wide, dy / wide, p.style == 5 && abs(q.x) > size.x * 2.0 ? 0 : p.edges);
          return float4(c.rgb * shade, c.a);
        }
        """)

    static let shake = EffectDef(
        "shake", "Camera Shake", .distort,
        about: "Makes the camera move as if someone held it, the ground shook or something exploded. No edges show.",
        tags: ["handheld", "shaky", "earthquake", "impact", "wiggle", "jitter", "tremble", "explosion", "hit", "beat", "documentary"],
        params: [
            .percent("amount", "Amount", 100, 0...500, "Strength of everything together; keyframe this one"),
            .px("move", "Movement", 26, 0...1000, "How far the picture moves", slider: 0...150),
            .angle("turn", "Rotation", 1, "How far it tilts", 0...45),
            .percent("zoom", "Zoom", 3, 0...100, "How much it moves in and out"),
            .number("speed", "Frequency", 2.5, 0...60, .hertz, "Moves per second: slow ones sway smoothly, fast ones tremble", slider: 0...20),
            .percent("blur", "Motion Blur", 60, 0...300, "Smears fast moves, as a real shutter does"),
            .choice("when", "When", "always", [("always", "Always"), ("start", "Once, at the Start"), ("beat", "On Every Beat")], "A single hit fades out"),
            .number("fade", "Fade", 0.5, 0.02...20, .seconds, "How long a hit lasts", slider: 0.05...3).when("when", "start", "beat"),
            .choice("edges", "Edges", "zoom", [("zoom", "Zoom In"), ("mirror", "Mirror"), ("clear", "Clear")], "How the borders are kept out of sight. Titles and smaller clips just move"),
        ],
        presets: [
            EffectPreset("Handheld", ["move": 20, "turn": 0.9, "zoom": 2, "speed": 0.9, "blur": 40]),
            EffectPreset("Earthquake", ["move": 60, "turn": 2.2, "zoom": 6, "speed": 8, "blur": 110]),
            EffectPreset("Impact", ["move": 120, "turn": 4, "zoom": 18, "speed": 11, "blur": 130, "when": "start", "fade": 0.7]),
            EffectPreset("Beat Kick", ["move": 60, "turn": 2, "zoom": 10, "speed": 9, "when": "beat", "fade": 0.35]),
            EffectPreset("Seasick", ["move": 90, "turn": 7, "zoom": 8, "speed": 0.35, "blur": 0]),
        ],
        // The first step works out the way the camera takes while the shutter is open, from left to right in a tiny picture.
        passes: [.run("way", scale: 0.02), .run("effect")],
        assets: [.blueNoise],
        animated: true,
        margin: { $0["amount"] / 100 * ($0["move"] * 1.2 + $0["turn"] * 16 + $0["zoom"] * 6) },
        showcase: ["move": 80, "turn": 4, "speed": 6, "blur": 130],
        follows: { $0.text("when") == "beat" ? [.beats] : [] },
        shader: stagger + """
        static float4 stop_(float i, float seed) { return float4(hash22(float2(i, seed)), hash22(float2(i + 0.5, seed + 9.7))) * 2.0 - 1.0; }
        // A smooth way through random stops, one per unit of time: x, y, turn and zoom.
        static float4 wander(float t, float seed) {
          float i = floor(t), f = t - i; float4 a = stop_(i - 1.0, seed), b = stop_(i, seed), c = stop_(i + 1.0, seed), d = stop_(i + 2.0, seed);
          return b + 0.5 * f * (c - a + f * (2.0 * a - 5.0 * b + 4.0 * c - d + f * (3.0 * (b - c) + d - a)));
        }
        static float hit(FX fx, P p, float late) {
          if (p.when == 0) return p.amount;
          float t = (p.when == 1 ? fx.time : fx.beat) + late;
          return p.amount * exp(-3.5 * max(t, 0.0) / p.fade);
        }
        float4 way(FX fx, P p) {
          float late = (fx.uv.x - 0.5) * p.blur / fx.fps, t = (fx.time + late) * p.speed, s = floor(fx.seed), rough = 0.7 * p.speed / (p.speed + 4.0);
          float4 w = (wander(t, s) + 0.4 * wander(t * 2.3 + 5.0, s + 31.0) + rough * wander(t * 5.7 + 9.0, s + 57.0)) / (1.4 + rough);
          return w * hit(fx, p, late);
        }
        float4 effect(FX fx, P p) {
          float k = hit(fx, p, 0.0), a = p.turn * k; float2 half_ = fx.size * 0.5, room = 1.0 - min(p.move * k / half_, 0.7);
          // Large enough that a corner never comes inside, at the farthest it can go.
          float2 need = (cos(a) + sin(abs(a)) * half_.yx / half_) / room; float grow = p.edges == 0 && !fx.margin ? max(need.x, need.y) * (1.0 + p.zoom * k) : 1.0;
          // How far a pixel in a corner travels. A tremble turns back on its way, so the pieces are added up.
          float far = 0.0; float4 from = fx.prev(float2(0.02, 0.5));
          for (int i = 1; i <= 4; i++) {
            float4 to = fx.prev(float2(0.02 + 0.24 * float(i), 0.5)), step_ = abs(to - from); from = to;
            far += length(step_.xy) * p.move + length(half_) * (step_.z * p.turn + step_.w * p.zoom);
          }
          int n = p.blur > 0.0 ? clamp(int(far / 2.0) + 1, 1, 32) : 1; float shift = n > 1 ? stagger(fx) : 0.5; float4 c = 0.0;
          for (int i = 0; i < n; i++) {
            float4 w = fx.prev(float2((float(i) + shift) / float(n), 0.5));
            float2 q = turn((fx.pos - half_) / (grow * (1.0 + w.w * p.zoom)), w.z * p.turn) + w.xy * p.move + half_;
            c += fx.src(q / fx.size, fx.margin || p.edges == 2 ? 0 : 2);
          }
          return c / float(n);
        }
        """)

    static let beatPulse = EffectDef(
        "beatPulse", "Beat Pulse", .distort,
        about: "Punches in on every beat and settles again, with a smear of split colors. The quickest way to make a cut dance to the music.",
        tags: ["zoom", "punch", "music", "bounce", "bass drop", "bass", "rgb split", "bpm", "rhythm", "pump", "sound reactive"],
        params: [
            .percent("amount", "Punch", 14, -50...200, "How far it zooms in; negative zooms out"),
            .number("fade", "Settle", 0.35, 0.02...5, .seconds, "How long it takes to settle", slider: 0.05...1.5),
            .px("split", "Color Split", 12, 0...400, "Pulls red and blue apart towards the edges", slider: 0...80),
            .percent("blur", "Zoom Blur", 45, 0...200, "Smears the punch outwards"),
            .px("shake", "Kick", 0, 0...400, "Throws the picture to a random side", slider: 0...80),
            .percent("flash", "Flash", 0, 0...200, "Brightens the hit"),
            .choice("follow", "Follow", "beats", [("beats", "Beat Markers"), ("tempo", "Steady Tempo"), ("loud", "Loudness")],
                    "Beat markers come from the timeline: put them there by hand or let the app find them in the music. Without any, choose a steady tempo"),
            .number("tempo", "Tempo", 120, 10...400, .none, "Beats per minute", slider: 60...200).when("follow", "tempo"),
            .spot("center", "Center", 50, 50, "What it zooms in on"),
        ],
        presets: [
            EffectPreset("Gentle", ["amount": 5, "split": 3, "blur": 15, "fade": 0.5]), EffectPreset("Club", ["amount": 22, "split": 26, "blur": 80, "flash": 35, "fade": 0.4]),
            EffectPreset("Kick Drum", ["amount": 9, "split": 14, "blur": 40, "shake": 34, "fade": 0.25]), EffectPreset("Breathing", ["amount": 12, "split": 0, "blur": 20, "follow": "loud"]),
            EffectPreset("Steady Bounce", ["amount": 11, "split": 0, "blur": 0, "fade": 0.55, "follow": "tempo"]),
        ],
        assets: [.blueNoise],
        animated: true,
        margin: { abs($0["amount"]) * 6 + $0["split"] + $0["shake"] },
        follows: { ["beats": [.beats], "loud": [.sound]][$0.text("follow")] ?? [] },
        shader: stagger + """
        float4 effect(FX fx, P p) {
          float len = 60.0 / p.tempo, beat = p.follow == 1 ? fract(fx.time / len) * len : fx.beat;
          float k = p.follow == 2 ? pow(fx.loud, 1.6) : exp(-3.5 * beat / p.fade); k = k < 0.002 ? 0.0 : k;
          float number = p.follow == 1 ? floor(fx.time / len) : floor((fx.time - fx.beat) * 20.0 + 0.5);
          float2 kick = (hash21(number + fx.seed) * 2.0 - 1.0) * p.shake * k / fx.size, q = fx.uv - p.center;
          // Every sample is a step farther into the zoom; red is taken from the near ones, blue from the far ones.
          float zoom = 1.0 + p.amount * k, smear = p.amount * p.blur * k * 0.8, split = p.split * k / (0.5 * length(fx.size));
          int n = clamp(int((abs(smear) + split * 2.0) * length(q * fx.size) / 2.0) + 1, 1, 32); float shift = n > 1 ? stagger(fx) : 0.5;
          float3 sum = 0.0, weight = 0.0; float alpha = 0.0;
          for (int i = 0; i < n; i++) {
            float x = (float(i) + shift) / float(n) * 2.0 - 1.0;
            float4 c = fx.src(p.center + q / (zoom + x * smear) * (1.0 + x * split) - kick, fx.margin ? 0 : 2);
            float3 w = n > 1 ? 0.04 + saturate(1.0 - abs(x - float3(-0.66, 0.0, 0.66)) * 1.5) : float3(1.0);
            if (split <= 0.0) w = 1.0;
            sum += c.rgb * w; weight += w; alpha += c.a;
          }
          float3 rgb = sum / weight;
          return float4(rgb * (1.0 + p.flash * k * 1.2), alpha / float(n));
        }
        """)

    static let heatHaze = EffectDef(
        "heatHaze", "Heat Haze", .distort,
        about: "Air shimmering over a hot road, a fire or a jet engine. It rises from the bottom or fills the picture.",
        tags: ["hot air", "hot", "desert", "mirage", "shimmer", "fire", "summer", "air", "road", "wave"],
        params: [
            .px("amount", "Amount", 24, 0...300, "How far the air bends the picture", slider: 0...80),
            .px("size", "Size", 80, 4...2000, "How large the shimmering is", slider: 20...400),
            .number("speed", "Speed", 1, 0...10, .times, "How fast the air rises", slider: 0...4),
            .percent("reach", "Reach", 75, 1...200, "How high it rises from the bottom; above 100 it is everywhere"),
            .percent("blur", "Softness", 40, 0...100, "Blurs what is behind the hottest air"),
        ],
        presets: [
            EffectPreset("Desert Road", ["amount": 34, "size": 55, "reach": 55, "speed": 1.4, "blur": 60]), EffectPreset("Everywhere", ["amount": 14, "size": 80, "reach": 200]),
            EffectPreset("Furnace", ["amount": 60, "size": 130, "reach": 130, "speed": 2.2, "blur": 70]),
        ],
        passes: [.run("air", scale: 0.5), .blur(scale: 0.5, input: -1) { $0["amount"] * 0.7 }, .run("effect")],
        animated: true,
        margin: { $0["amount"] },
        showcase: ["amount": 80, "size": 170, "reach": 130, "blur": 25],
        shader: bends + """
        // Rising air: x and y are the push, z how thick it is. Its bubbles are wider than high, and small ones rise faster.
        float4 air(FX fx, P p) {
          float2 q = fx.pos / p.size * float2(0.75, 1.5); float t = fx.time * p.speed;
          float2 a = float2(swell(float3(q + float2(0.0, t * 1.5), t * 0.5)), swell(float3(q + float2(37.0, t * 1.5), t * 0.5 + 9.0)));
          float2 b = float2(swell(float3(q * 2.3 + float2(5.0, t * 4.1), t)), swell(float3(q * 2.3 + float2(71.0, t * 4.1), t + 4.0)));
          float drift = 0.75 + 0.5 * swell(float3(q * 0.23 + float2(0.0, t * 0.5), t * 0.2));
          float hot = p.reach >= 1.999 ? 1.0 : smoothstep(0.0, 1.0, clamp((fx.uv.y - 1.0) / p.reach + 1.0, 0.0, 1.0));
          return float4((a + b * 0.55) * float2(1.0, 0.7), abs(a.x + b.y * 0.5) + 0.35, 1.0) * float4(float3(hot * drift), 1.0);
        }
        float4 effect(FX fx, P p) {
          float4 a = fx.pass(0, fx.uv); float2 uv = fx.uv + a.xy * p.amount / fx.size;
          return mix(bent(fx, uv, 2), fx.prev(uv, fx.margin ? 0 : 2), clamp(a.z * 1.3, 0.0, 1.0) * p.blur);
        }
        """)

    static let underwater = EffectDef(
        "underwater", "Underwater", .distort,
        about: "Sinks the picture into the sea: slow refraction, blue-green depth, shafts of light from the surface and drifting specks.",
        tags: ["sea", "ocean", "dive", "aquarium", "deep", "water", "swimming", "god rays", "caustics", "blue"],
        params: [
            .percent("depth", "Depth", 55, 0...100, "How much water is in between: reds go first, then the light"),
            .px("sway", "Refraction", 20, 0...300, "How far the water bends the picture", slider: 0...80),
            .percent("rays", "Light Shafts", 65, 0...200, "Sunlight falling in from above"),
            .percent("web", "Dancing Light", 60, 0...200, "The net of light that waves throw on things"),
            .percent("specks", "Specks", 45, 0...100, "Small things that float by"),
            .color("color", "Water", "#0C86A8", "The color far things take on").when("depth", over: 0),
            .number("speed", "Speed", 1, 0...10, .times, "How fast everything sways", slider: 0...3),
        ],
        presets: [
            EffectPreset("Lagoon", ["depth": 34, "color": "#19C2BC", "web": 130, "rays": 45, "specks": 20]),
            EffectPreset("Deep Sea", ["depth": 95, "color": "#0A4A7E", "rays": 50, "web": 10, "specks": 90, "sway": 14]),
            EffectPreset("Swamp", ["depth": 80, "color": "#5E7A2A", "rays": 45, "web": 25, "specks": 100]),
            EffectPreset("Just the Bend", ["depth": 0, "rays": 0, "web": 0, "specks": 0, "sway": 34]),
        ],
        // Light needs no detail, so it is drawn small. The soft copy of the picture is what gets lost in the water.
        passes: [.run("light", scale: 0.25), .blur(scale: 0.25) { _ in 5 }, .blur(scale: 0.5, input: -1) { 4 + $0["depth"] * 0.22 }, .run("effect")],
        animated: true,
        margin: { $0["sway"] },
        shader: bends + """
        static float2 swayed(FX fx, P p) {
          float3 q = float3(fx.pos / fx.px / 330.0, fx.time * p.speed * 0.32);
          return fx.uv + float2(swells(q * float3(1, 1.5, 1), 2), swells(q * float3(1, 1.5, 1) + float3(31.0, 7.0, 3.0), 2)) * p.sway / fx.size;
        }
        // The net of light under waves: bright where two wandering cells meet, brightest where three do.
        static float net(float2 p, float t) {
          float2 i = floor(p), f = p - i; float a = 9.0, b = 9.0;
          for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
            float2 g = float2(x, y), h = hash22(i + g); float d = length(g + 0.5 + 0.38 * sin(t * (0.6 + 0.5 * h.yx) + h * TAU * 2.0) - f);
            if (d < a) { b = a; a = d; } else b = min(b, d);
          }
          return exp(-9.0 * (b - a)) * (0.35 + a);
        }
        // x: shafts, y: the net.
        float4 light(FX fx, P p) {
          float t = fx.time * p.speed; float2 q = fx.centered();
          // The sun is above the frame. Seen from it, shafts are bright directions that slowly open and close.
          float2 d = q - float2(-0.28 * fx.aspect, -1.0); float a = atan2(d.x, d.y), far = length(d);
          float s = swell(float3(a * 6.0, 3.0, t * 0.12)) + 0.75 * swell(float3(a * 15.0, 8.0, t * 0.2)) + 0.35 * swell(float3(a * 37.0, 1.0, t * 0.3));
          float shaft = smoothstep(-0.25, 1.0, s) * smoothstep(1.75, 0.45, far) * (0.8 + 0.3 * swell(float3(q * 2.5, t * 0.3))) + 0.35 * exp(-3.0 * max(far - 0.4, 0.0));
          float2 w = fx.pos / fx.px / 150.0 * float2(0.8, 1.15); w += 0.45 * float2(swell(float3(w * 0.6, t * 0.35)), swell(float3(w * 0.6 + 9.0, t * 0.35)));
          float n = net(w, t); return float4(shaft, n * 0.75 + n * net(w * 1.7 + 5.0, t * 1.3) * 1.6, 0.0, 1.0);
        }
        // Soft dots in cells of `size`, each drifting on its own way.
        static float dots(FX fx, float size, float t, float many) {
          float2 q = fx.pos / fx.px / size + float2(t * 0.03, -t * 0.05), i = floor(q); float3 h = hash32(i + size);
          if (h.z > many) return 0.0;
          float2 at = 0.5 + 0.28 * float2(sin(t * (0.3 + h.x) + h.y * 40.0), cos(t * (0.25 + h.y) + h.x * 40.0));
          float r = mix(0.018, 0.055, h.x * h.x), d = length(fract(q) - at);
          return smoothstep(r * 1.8, r * 0.3, d) * mix(1.0, 0.35, h.x) * (0.7 + 0.3 * sin(t * 0.7 + h.y * 30.0));
        }
        float4 effect(FX fx, P p) {
          float2 uv = swayed(fx, p); float t = fx.time * p.speed;
          float4 c = mix(bent(fx, uv, 2), fx.pass(2, uv), 0.4 * p.depth), l = fx.pass(1, uv);
          float3 v = plain(c), water = p.color.rgb, tint = water / max(max3(water.r, water.g, water.b), 0.01), sun = mix(float3(1.0), tint, 0.5);
          // The net falls on things, so it follows their brightness and is strongest near the ground.
          v *= 1.0 + sun * l.y * p.web * mix(0.4, 2.1, smoothstep(0.0, 0.8, fx.uv.y));
          // Water takes red away first; what it takes comes back as its own color, brighter towards the surface.
          float3 keep = exp(-p.depth * (2.4 - 2.0 * tint) * mix(0.75, 1.3, fx.uv.y));
          v = v * keep + water * (1.0 - keep) * mix(1.25, 0.4, smoothstep(-0.05, 1.05, fx.uv.y)) * (1.0 - 0.45 * p.depth);
          v = blendScreen(clamp(v, 0.0, 1.0), clamp(sun * l.x * p.rays * 0.5, 0.0, 1.0));
          float specks = dots(fx, 70.0, t, 0.8) * 0.8 + dots(fx, 160.0, t * 0.8, 0.6) * 0.7 + dots(fx, 380.0, t * 0.6, 0.5) * 0.35;
          v += sun * specks * p.specks * (0.3 + 0.9 * l.x + 0.3 * v);
          return premul(v, c.a);
        }
        """)

    static let pixelStretch = EffectDef(
        "pixelStretch", "Pixel Stretch", .distort,
        about: "Pulls the pixels along a line out into long stripes of color. Looks great on people and cars; keyframe the line to wipe it in.",
        tags: ["smear", "drag", "stripes", "slit scan", "glitch", "speed", "streak", "stretch", "graphic"],
        params: [
            .percent("length", "Length", 100, 0...100, "How far the stripes reach; after that the picture goes on"),
            .spot("center", "Line at", 62, 50, "Everything beyond this line is stretched out of it"),
            .angle("angle", "Direction", 0, "Where the stripes run: 0 is right, 90 is down"),
            .percent("bend", "Bend", 0, -200...200, "Lets the stripes flow away in a curve"),
            .choice("sides", "Sides", "one", [("one", "One"), ("both", "Both")], "Both stretches away from a part in the middle"),
            .px("keep", "Middle", 300, 0...8000, "The part that stays between the two sides", slider: 0...1920).when("sides", "both"),
            .px("soft", "Smooth", 3, 0...200, "Melts fine stripes into broad ones", slider: 0...40),
            .percent("fade", "Fade", 0, 0...100, "Lets the stripes fade into the picture"),
        ],
        presets: [
            EffectPreset("Flow", ["bend": 70, "soft": 5]), EffectPreset("Down", ["angle": 90, "center": .point(Vec2(50, 55))]), EffectPreset("Barcode", ["sides": "both", "keep": 0]),
            EffectPreset("Fast Lane", ["angle": 180, "fade": 80, "center": .point(Vec2(55, 50))]), EffectPreset("Slice", ["sides": "both", "keep": 420, "soft": 2]),
        ],
        margin: { $0["length"] * 8 },
        shader: """
        float4 effect(FX fx, P p) {
          float2 dir = float2(cos(p.angle), sin(p.angle)), side = float2(-dir.y, dir.x), q = fx.pos - p.center * fx.size;
          float d = dot(q, dir), way = 1.0, reach = dot(abs(dir), fx.size) * p.length;
          if (p.sides == 1) { way = d < 0.0 ? -1.0 : 1.0; d = abs(d) - p.keep * 0.5; }
          float4 c = fx.src();
          if (d <= -0.5) return c;
          // How far along its stripe a pixel is, from 0 at the line to 1 where it ends.
          float x = clamp(d / max(reach, 1.0), 0.0, 1.0), flow = p.bend * 0.5 * dot(abs(side), fx.size) * (0.5 - 0.5 * cos(x * PI)) * way;
          float2 at = q - dir * way * max(d, 0.0) - side * flow; float4 s = 0.0; float n = 0.0;
          for (int i = -5; i <= 5; i++) { float w = exp(-0.12 * float(i * i)); s += fx.src(p.center + (at + side * float(i) * p.soft * 0.4) / fx.size, fx.margin ? 0 : 1) * w; n += w; }
          float k = clamp(d + 0.5, 0.0, 1.0) * clamp(reach - d + (p.length > 0.999 && !fx.margin ? 1e6 : 0.5), 0.0, 1.0) * (1.0 - p.fade * smoothstep(0.0, 1.0, x));
          return mix(c, s / n, k);
        }
        """)

    static let offset = EffectDef(
        "offset", "Offset", .distort,
        about: "Slides the picture sideways or up and lets it come back in on the other side, once or endlessly.",
        tags: ["scroll", "scrolling background", "loop", "wrap", "shift", "slide", "endless", "conveyor", "pan"],
        params: [
            .number("speed", "Speed", 20, -2000...2000, .percent, "How much of the picture goes by each second; 0 stands still", slider: -200...200),
            .angle("angle", "Direction", 180, "Where it moves: 180 is left, 270 is up").when("speed", over: 0),
            .percent("x", "Shift Right", 0, -10000...10000, "A fixed shift; keyframe it for moves of your own"), .percent("y", "Shift Down", 0, -10000...10000, "The same, up and down"),
            .choice("wrap", "Joins", "tile", [("tile", "Repeat"), ("mirror", "Mirror")], "Mirrored copies meet without a seam"),
            .percent("blur", "Motion Blur", 50, 0...300, "Smears it along the way").when("speed", over: 0),
        ],
        presets: [
            EffectPreset("Endless Left", ["speed": 12, "wrap": "mirror"]), EffectPreset("Slot Machine", ["speed": 420, "angle": 90, "blur": 120]),
            EffectPreset("Half Over", ["speed": 0, "x": 50, "blur": 0]),
        ],
        assets: [.blueNoise],
        animated: true,
        showcase: ["x": 58, "y": 32],
        shader: bends + stagger + """
        float4 effect(FX fx, P p) {
          float2 go = float2(cos(p.angle), sin(p.angle)) * p.speed, uv = fx.uv - float2(p.x, p.y) - go * fx.time, smear = go / fx.fps * 0.5 * p.blur;
          bool keep = framed(fx); if (outside(fx.uv)) return keep ? fx.src() : 0.0;
          int edges = p.wrap == 0 ? 3 : 2, n = clamp(int(length(smear * fx.size) / 2.0) + 1, 1, 32); float shift = n > 1 ? stagger(fx) : 0.5;
          float4 c = 0.0;
          for (int i = 0; i < n; i++) c += beyond(fx, uv + smear * ((float(i) + shift) / float(n) - 0.5), edges);
          return c / float(n);
        }
        """)

    static let motionTile = EffectDef(
        "motionTile", "Tile", .distort,
        about: "Repeats the picture over the whole frame, smaller, like wallpaper. Mirrored tiles join without seams.",
        tags: ["repeat", "wallpaper", "pattern", "motion tile", "tiles", "copies", "grid", "mosaic", "loop", "duplicate"],
        params: [
            .percent("size", "Size", 40, 2...400, "How large each copy is"),
            .toggle("mirror", "Mirrored", true, "Every other copy is flipped, so the edges fit"),
            .percent("phase", "Shift Rows", 0, -1000...1000, "Moves every other row sideways; 50 is like bricks"),
            .choice("along", "Shift Along", "rows", [("rows", "Rows"), ("columns", "Columns")], "Whether rows move sideways or columns move up and down").when("phase", over: 0),
            .angle("turn", "Turn", 0, "Turns the whole pattern"),
            .number("speed", "Speed", 0, -1000...1000, .percent, "Copies that go by each second", slider: -200...200),
            .angle("angle", "Direction", 180, "Where the copies move").when("speed", over: 0),
            .spot("center", "Center", 50, 50, "Where the first copy sits"),
        ],
        presets: [
            EffectPreset("Bricks", ["mirror": false, "phase": 50, "size": 30]), EffectPreset("Wallpaper", ["size": 14, "turn": 30]),
            EffectPreset("Moving Rows", ["size": 34, "speed": 25, "phase": 50]), EffectPreset("Zoomed Out", ["size": 72]),
        ],
        passes: [.run("small", scale: 0.25), .run("effect")],
        animated: true, still: { $0["speed"] == 0 },
        shader: bends + """
        // Tiny copies are taken from a small version of the picture. That is faster, and they don't shimmer.
        float4 small(FX fx, P p) {
          if (p.size > 0.25) return 0.0;
          float2 e = fx.texel(); return (fx.src(fx.uv + e, 1) + fx.src(fx.uv - e, 1) + fx.src(fx.uv + float2(e.x, -e.y), 1) + fx.src(fx.uv + float2(-e.x, e.y), 1)) * 0.25;
        }
        float4 effect(FX fx, P p) {
          float2 q = turn(fx.pos - p.center * fx.size, -p.turn) / fx.size / p.size + 0.5 - float2(cos(p.angle), sin(p.angle)) * p.speed * fx.time;
          float2 dx = dfdx(q), dy = dfdy(q); // before the jumps between rows
          bool keep = framed(fx); if (outside(fx.uv)) return keep ? fx.src() : 0.0;
          fx.margin = false; // copies fit together without the room around the picture
          float row = floor(p.along == 0 ? q.y : q.x), push = p.phase * (row - 2.0 * floor(row * 0.5));
          if (p.along == 0) q.x += push; else q.y += push;
          if (p.size > 0.25) return p.mirror ? bent(fx, fx.wrap(q, 2), dx, dy, 1) : bent(fx, q, dx, dy, 3);
          int n = clamp(int(ceil(0.155 / p.size)), 1, 6); float4 c = 0.0;
          for (int y = 0; y < n; y++) for (int x = 0; x < n; x++) c += fx.prev(q + dx * ((float(x) + 0.5) / float(n) - 0.5) + dy * ((float(y) + 0.5) / float(n) - 0.5), p.mirror ? 2 : 3);
          return c / float(n * n);
        }
        """)

    static let liquify = EffectDef(
        "liquify", "Liquid Swirls", .distort,
        about: "Turns the picture into slowly flowing oil: it is carried along by curling currents and shines a little.",
        tags: ["oil", "marble", "flow", "curl", "fluid", "melt", "lava lamp", "psychedelic", "paint"],
        params: [
            .px("amount", "Amount", 170, 0...3000, "How far the currents carry the picture", slider: 0...600),
            .px("size", "Size", 420, 10...6000, "How large the swirls are", slider: 60...1400),
            .integer("detail", "Detail", 2, 1...4, "Adds small swirls to the large ones"),
            .number("speed", "Speed", 0.25, 0...10, .times, "How fast the currents change", slider: 0...2),
            .percent("shine", "Shine", 35, 0...100, "Light on the thick places"),
            .seed(),
        ],
        presets: [
            EffectPreset("Calm", ["amount": 80, "size": 700, "detail": 1, "speed": 0.15, "shine": 15]), EffectPreset("Marble", ["amount": 520, "size": 380, "detail": 2, "shine": 20]),
            EffectPreset("Oil Slick", ["amount": 330, "size": 260, "detail": 3, "speed": 0.35, "shine": 80]),
        ],
        passes: [.run("current", scale: 0.5), .run("effect")],
        animated: true,
        margin: { min($0["amount"] * 1.5, 1000) },
        shader: bends + """
        // Currents run along the lines of equal height of a hilly map, so they turn and never pile up. z is the height.
        float4 current(FX fx, P p) {
          float3 q = float3(fx.pos / p.size, fx.time * p.speed + float(p.seed) * 5.17); float e = 0.02, h = swells(q, p.detail);
          float2 g = (float2(swells(q + float3(e, 0, 0), p.detail), swells(q + float3(0, e, 0), p.detail)) - h) / e;
          return float4(float2(g.y, -g.x) * 0.5, h, 1.0);
        }
        float4 effect(FX fx, P p) {
          // Follows the current backwards to where this drop of the picture came from.
          float2 at = fx.uv, step_ = p.amount / fx.size / 20.0;
          for (int i = 0; i < 20; i++) { float2 half_ = at + fx.prev(at, 2).xy * step_ * 0.5; at += fx.prev(half_, 2).xy * step_; }
          float4 c = bent(fx, at, 2);
          float2 e = fx.unit() * 5.0;
          float2 g = float2(fx.prev(fx.uv + float2(e.x, 0)).z - fx.prev(fx.uv - float2(e.x, 0)).z, fx.prev(fx.uv + float2(0, e.y)).z - fx.prev(fx.uv - float2(0, e.y)).z);
          // The strands of color stand up a little too, which is what makes it look thick.
          float l = luma(c.rgb); g = g * p.size / fx.px * 0.13 + clamp(float2(dfdx(l), dfdy(l)) / fx.px, -0.25, 0.25) * 1.5;
          float3 n = normalize(float3(-g, 1.0));
          float lit = dot(n, normalize(float3(-0.5, -0.7, 0.8))), gloss = pow(max(dot(n, normalize(float3(-0.3, -0.45, 1.4))), 0.0), 60.0);
          c.rgb *= mix(1.0, 0.62 + 0.56 * lit, p.shine);
          c.rgb += (c.a - c.rgb) * gloss * p.shine * 0.45;
          return c;
        }
        """)
}
