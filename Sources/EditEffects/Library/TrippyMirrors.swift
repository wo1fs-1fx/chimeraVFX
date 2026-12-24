import EditCore

/// Mirrors, and pictures inside pictures.
extension TrippyEffects {
    static let kaleidoscope = EffectDef(
        "kaleidoscope", "Kaleidoscope", .trippy,
        about: "Mirrors turn the picture into a slowly changing star or an endless floor of tiles, like looking through a kaleidoscope.",
        tags: ["trippy", "mirror", "symmetry", "psychedelic", "hypnotic", "star", "snowflake", "tiles", "festival", "visuals", "vj", "rave"],
        params: [
            .integer("segments", "Segments", 6, 2...24, "Arms of the star").when("mirrors", "star"),
            .choice("mirrors", "Mirrors", "star", [("star", "Star"), ("flowers", "Flowers"), ("triangles", "Triangles"), ("squares", "Squares")], "One star, or a floor of mirrored tiles"),
            .number("zoom", "Zoom", 0.85, 0.2...10, .times, "Size of the pattern and the picture in it", slider: 0.4...3),
            .spot("center", "Center", 50, 50, "The middle of the pattern"),
            .spot("source", "Looks At", 50, 50, "The part of the picture the mirrors see"),
            .angle("angle", "Turn", 0, "Turns the whole pattern"),
            .number("drift", "Drift", 1, 0...20, .times, "How fast the mirrors wander over the picture; 0 stands still", slider: 0...4),
            .percent("glass", "Glass", 40, 0...100, "Facets and fine dark seams, like real mirrors"),
            .percent("beat", "Beat", 0, 0...100, "Pumps with beat markers and loud sound"),
        ],
        presets: [
            EffectPreset("Snowflake", ["segments": 12, "zoom": 1.3]), EffectPreset("Flower Floor", ["mirrors": "flowers", "zoom": 1]),
            EffectPreset("Stained Glass", ["mirrors": "triangles", "glass": 100, "zoom": 1.1]), EffectPreset("On the Beat", ["segments": 8, "beat": 60, "drift": 2]),
        ],
        passes: smaller + [.run("effect")], animated: true, margin: { _ in 500 },
        follows: EffectNeed.whenBeat(),
        shader: kit + far + hexagons + """
        float4 effect(FX fx, P p) {
          float shown = card(fx) * rim(fx, 500.0), t = fx.time * p.drift, zoom = p.zoom * (1.0 + 0.3 * p.beat * hit(fx)), n = float(p.segments), lead = 0.0;
          float2 q = turn(fx.centered(p.center), p.angle) / zoom; float out_ = length(q);
          // Tiles whose edges are mirrors too: a wedge of each repeats without seams.
          if (p.mirrors == 1 || p.mirrors == 2) q = hexagon(q / 0.62) * 0.62;
          if (p.mirrors == 1) n = 6.0;
          if (p.mirrors == 2) { n = 3.0; lead = PI / 6.0; }
          if (p.mirrors == 3) { q -= 0.5 * round(q / 0.5); n = 4.0; }
          float w = PI / n, f = fract((atan2(q.y, q.x) - lead) / (2.0 * w)) * 2.0 - 1.0, a = abs(f) * w, r = length(q);
          float2 s = r * float2(cos(a - w * 0.5), sin(a - w * 0.5)), from = p.source + 0.12 * float2(sin(t * 0.37), sin(t * 0.29 + 1.0)); float shrink = 1.0 / zoom;
          // The mirrors turn over the picture and see it from one end to the other, with the chosen part in the middle of their view. Of a title they see
          // the whole line, so that it shines out from the middle like rays.
          if (fx.margin) { s = turn(s * 2.0, 0.06 * sin(t * 0.23)); from = p.source - float2(0.5 + 0.06 * sin(t * 0.37), 0.0); shrink *= 2.0; } else s = turn(s - float2((p.mirrors == 0 ? 0.45 : 0.18) / max(p.zoom, 0.6), 0.0), 0.5 + t * 0.23);
          float4 c = far(fx, fx.uncentered(s, from), shrink);
          // Each second wedge is one reflection further away; the mirrors meet in a fine dark line.
          float px = r * fx.size.y * zoom, seam = px * sin(min(a, w - a)) / fx.px;
          float side = clamp(px * sin(min(a, w - a)) + 0.5, 0.0, 1.0) * sign(f) * 0.5;
          c.rgb *= 1.0 - p.glass * (0.30 * side + 0.5 * exp(-seam * 0.7) + (p.mirrors == 0 ? 0.0 : 0.25 * smoothstep(0.2, 1.2, out_)));
          return c * shown;
        }
        """)

    static let mandala = EffectDef(
        "mandala", "Mandala", .trippy,
        about: "Nested rings of petals cut from the picture turn against each other around a center.",
        tags: ["kaleidoscope", "flower", "rings", "symmetry", "meditation", "ornament", "hypnotic", "festival", "visuals", "spiritual"],
        params: [
            .integer("rings", "Rings", 5, 1...8, "How many rings of petals; the last one fills the rest of the picture"),
            .integer("petals", "Petals", 8, 3...24, "Petals of the innermost ring; outer rings have more"),
            .number("size", "Size", 1, 0.2...6, .times, "Size of the whole mandala", slider: 0.4...2.5),
            .spot("center", "Center", 50, 50, "The middle of the mandala"),
            .number("speed", "Speed", 1, -20...20, .times, "How fast the rings turn against each other; 0 stands still", slider: 0...4),
            .angle("hue", "Color Steps", 30, "Shifts the colors a little more from ring to ring"),
            .percent("lines", "Lines", 70, 0...100, "Outlines and beads along the petals"),
            .color("line", "Line Color", "#FFE2A8", "Color of the outlines and beads"),
            .percent("beat", "Beat", 0, 0...100, "Rings swell with beat markers and loud sound"),
        ],
        presets: [
            EffectPreset("Lotus", ["rings": 3, "petals": 12, "hue": 12, "lines": 30, "line": "#FFFFFF", "speed": 0.5]),
            EffectPreset("Rose Window", ["rings": 7, "petals": 12, "hue": 45, "lines": 100, "line": "#141018", "size": 1.3]),
            EffectPreset("Acid Bloom", ["rings": 8, "petals": 6, "hue": 75, "speed": 3, "size": 1.6, "beat": 50]),
        ],
        passes: smaller + [.run("effect")], animated: true, margin: { min(1200, 500 * $0["size"]) },
        follows: EffectNeed.whenBeat(),
        shader: kit + far + """
        // A line `half_` reference pixels to each side of 0. Lines thinner than a pixel get fainter instead.
        static float hair(FX fx, float x, float half_) { float w = half_ * fx.px, wide = max(w, 0.5); return edge(abs(x) * fx.px - wide) * w / wide; }
        float4 effect(FX fx, P p) {
          float shown = card(fx), size = p.size * broad(fx); float2 q = fx.centered(p.center) / size; float r = length(q), a = atan2(q.y, q.x), t = fx.time * p.speed, unit = fx.px / (fx.size.y * size);
          // How far inside each ring's outline this pixel is.
          float inside[8], along[8], bead[8], joint[8];
          for (int i = 0; i < 8; i++) {
            float n = float(p.petals * (1 + i / 2)), odd = float(i % 2), at = (float(i) + 1.0) / float(p.rings), w = PI / n;
            float b = a + t * 0.14 * (1.0 - 2.0 * odd) / (1.0 + float(i) * 0.3) + odd * w;
            float x = abs(fract(b / (2.0 * w)) * 2.0 - 1.0);                                  // 1 on the axis of a petal, 0 between two
            float h = mix(sqrt(x), sqrt(max(x * (2.0 - x), 0.0)), odd), swell = 1.0 + 0.1 * p.beat * hit(fx) * (1.0 - at * 0.5), petal = 0.26 * swell / float(p.rings);
            // Towards a slanting outline it is nearer than straight outwards, but only close to it.
            float d = 0.62 * swell * at - petal * (1.0 - h) - r, slope = petal * mix(0.5, 1.0 - x, odd) / max(h, 0.12) / (w * max(r, 0.01)) * exp(-4.0 * abs(d) / petal);
            inside[i] = d / sqrt(1.0 + slope * slope);
            along[i] = (1.0 - x) * w; joint[i] = 0.62 * swell * (at - 0.30 / float(p.rings));  // how far out the beads are
            float2 z = r * float2(cos(x * w), sin(x * w)) - float2(joint[i], 0.0);  // from the gap between petals
            bead[i] = length(z) - 0.055 / float(p.rings);
          }
          int ring = 0;
          while (ring < p.rings - 1 && inside[ring] < 0.0) ring++;
          float i = float(ring), d = inside[ring], b = along[ring]; bool last = ring == p.rings - 1;
          float2 s = turn(r * float2(cos(b), sin(b)), i * 1.7 + 0.4 + t * 0.05), from = 0.5 + 0.16 * float2(sin(i * 2.1 + t * 0.13), cos(i * 1.3 + t * 0.11)); float shrink = 1.0 / size;
          // A title is one line: each petal shows a piece of it, from the first letter in the middle to the last one outside.
          if (fx.margin) { s = 2.4 * r * float2(cos(b), sin(b)); from = float2(0.04 + 0.03 * sin(t * 0.13 + i), 0.5); shrink *= 2.4; }
          float4 c = far(fx, fx.margin ? fx.uncentered(s, from) : fx.wrap(fx.uncentered(s, from), 2), shrink);
          // Made from a title it is a single flower: nothing goes on behind it.
          if (fx.margin && last) shown *= clamp(d / unit * fx.px + 0.5, 0.0, 1.0);
          c.rgb = hueShift(plain(c), p.hue * i) * c.a;
          // Each ring lies on the next one: a soft shadow below it, a little light along its edge.
          if (ring > 0) c.rgb *= 1.0 - 0.65 * exp(inside[ring - 1] * 24.0);
          if (!last) c.rgb *= 1.0 + 0.3 * exp(-d * 28.0);
          float line = last && !fx.margin ? 0.0 : max(hair(fx, d / unit, 1.4), 0.7 * hair(fx, d / unit - 13.0, 0.8) * smoothstep(-0.02, 0.01, (r - joint[ring]) * float(p.rings))); // the inner one ends at the beads
          if (ring > 0) line = max(line, hair(fx, inside[ring - 1] / unit, 1.4));
          if (!last) line = max(line, 0.9 * edge(bead[ring] / unit * fx.px));
          line *= p.lines; c = fx.margin ? mix(c, float4(p.line.rgb, 1.0), line) : float4(mix(c.rgb, p.line.rgb * c.a, line), c.a);
          return c * shown;
        }
        """)

    static let fractalMirror = EffectDef(
        "fractalMirror", "Fractal Mirrors", .trippy,
        about: "Folds the picture between mirrors again and again until it becomes endless, slowly shifting architecture.",
        tags: ["infinite mirror", "fractal", "fold", "symmetry", "architecture", "recursive", "crystal", "geometric", "surreal"],
        params: [
            .integer("folds", "Folds", 4, 1...10, "How often it is folded: more is finer and more intricate"),
            .angle("angle", "Fold Angle", 45, "How each fold is turned against the one before"),
            .number("shrink", "Shrink", 1.25, 1...2, .times, "How much smaller each fold makes the picture"),
            .percent("spread", "Spread", 30, 0...100, "How far apart the mirrors stand"),
            .number("zoom", "Zoom", 1, 0.2...10, .times, "How close you are", slider: 0.4...4),
            .spot("center", "Center", 50, 50, "The point everything is mirrored around"),
            .number("speed", "Speed", 1, 0...20, .times, "How fast the mirrors move; 0 stands still", slider: 0...4),
            .percent("depth", "Depth", 50, 0...100, "Darker folds further back, light along the edges"),
            .percent("beat", "Beat", 0, 0...100, "Mirrors move apart with beat markers and loud sound"),
        ],
        presets: [
            EffectPreset("Cathedral", ["folds": 5, "angle": 60, "shrink": 1.2, "depth": 80]), EffectPreset("Filigree", ["folds": 9, "angle": 22.5, "shrink": 1.12]),
            EffectPreset("Big Shapes", ["folds": 2, "angle": 30, "shrink": 1.1]), EffectPreset("Temple", ["angle": 135, "shrink": 1.3, "spread": 55, "beat": 50]),
        ],
        passes: smaller + [.run("effect")], animated: true, margin: { _ in 500 },
        follows: EffectNeed.whenBeat(),
        shader: kit + far + """
        float4 effect(FX fx, P p) {
          float shown = card(fx) * rim(fx, 500.0), t = fx.time * p.speed; float2 q = fx.centered(p.center) / p.zoom; float k = 1.0, back = 0.0, seam = 1.0;
          float spread = p.spread * (1.0 + 0.25 * p.beat * hit(fx));
          for (int i = 0; i < p.folds; i++) {
            float2 s = smoothstep(-0.5, 0.5, q * fx.size.y * p.zoom / k); back += 2.0 - s.x - s.y;
            seam = min(seam, min(abs(q.x), abs(q.y)) / k);
            q = abs(q) - spread * float2(1.0, 0.62) * (1.0 + 0.2 * sin(t * 0.21 + float(i)));
            q = turn(q, p.angle + 0.12 * sin(t * 0.17 + float(i) * 1.3)) * p.shrink; k *= p.shrink;
          }
          float4 c = far(fx, fx.uncentered(q * 0.8, float2(0.5)), k * 0.8 / p.zoom);
          c.rgb *= 1.0 + p.depth * (0.45 - 0.9 * back / float(p.folds * 2) + 0.6 * exp(-seam * fx.size.y * p.zoom / fx.px * 0.22));
          return c * shown;
        }
        """)

    static let infiniteZoom = EffectDef(
        "infiniteZoom", "Infinite Zoom", .trippy,
        about: "The picture contains itself again and again, and you fall into it forever, straight or along a spiral.",
        tags: ["droste", "recursive", "loop", "spiral", "endless", "fall", "zoom"],
        params: [
            .number("speed", "Speed", 0.4, -20...20, .none, "Copies passed per second; negative pulls back, 0 stands still", slider: -1...1),
            .percent("size", "Copy Size", 62, 5...95, "How large the next copy is"),
            .integer("spiral", "Spiral", -5, -6...6, "Arms of the spiral; 0 goes straight in"),
            .angle("twist", "Twist", 30, "Each copy is turned by this much"),
            .spot("center", "Center", 50, 50, "Where the copies disappear"),
            .percent("blend", "Blend", 35, 0...100, "How softly the copies melt into each other; 0 shows their frames"),
            .number("position", "Position", 0, -1000...1000, .none, "How many copies deep, to keyframe the fall by hand", slider: 0...10),
            .percent("beat", "Beat", 0, 0...100, "Lurches forward with beat markers and loud sound"),
        ],
        presets: [
            EffectPreset("Gentle Curve", ["spiral": 3, "size": 45, "twist": 0, "speed": 0.25]), EffectPreset("Straight In", ["spiral": 0, "size": 40, "twist": 0, "speed": 0.25]),
            EffectPreset("Picture Frames", ["spiral": 0, "size": 72, "twist": 0, "blend": 0, "speed": 0.8]), EffectPreset("Spiral Stairs", ["spiral": 2, "size": 66, "twist": 0, "blend": 0, "speed": 0.5]),
        ],
        passes: smaller + [.run("effect")], animated: true, margin: { _ in 500 },
        shader: kit + far + """
        static float2 times(float2 a, float2 b) { return float2(a.x * b.x - a.y * b.y, a.x * b.y + a.y * b.x); }
        static float2 cexp(float2 z) { return exp(z.x) * float2(cos(z.y), sin(z.y)); }
        float4 effect(FX fx, P p) {
          float shown = card(fx) * rim(fx, 500.0);
          // One step inwards is a factor and a turn: `grow` in log space. Going once around the middle has to end `spiral` steps
          // further in, which is a power with a complex exponent.
          float2 middle = clamp(p.center, 0.02, 0.98), q = fx.centered(middle), grow = float2(-log(p.size), p.twist);
          float2 power = float2(1.0, 0.0) + times(float2(0.0, float(p.spiral) / TAU), grow);
          float r = max(length(q), 1e-5), fall = p.position + fx.time * p.speed + 0.12 * p.beat * hit(fx);
          float2 z = times(power, float2(log(r), atan2(q.y, q.x))) - grow * fract(fall);
          // How large a frame around the middle has to be to reach a point: 1 on the picture's edge, rounder the softer the blend.
          float2 before = middle * float2(fx.aspect, 1.0), after = (1.0 - middle) * float2(fx.aspect, 1.0);
          float round_ = smoothstep(0.0, 0.3, p.blend), soft = max(p.blend * (1.0 - p.size), 3.0 / fx.size.y), least = fx.margin ? 0.4 : 0.01;
          // From the first copy that could reach this far to larger and larger ones, until nothing below can be seen.
          float reach = length(max(before, after)); if (fx.margin) reach = min(reach, 60.0 * r / length(power));
          float4 c = float4(0.0); float n = ceil((log(reach) - z.x) / grow.x);
          for (int i = 0; i < 100 && c.a < 0.995; i++, n -= 1.0) {
            float2 s = cexp(z + grow * n), e = max(s / after, -s / before); float side = max(e.x, e.y), shrink = length(power) * length(s) / r;
            if (shrink < least) break;
            if (side >= 1.0) continue;
            float m = mix(side, side * pow(pow(e.x / side, 2.6) + pow(e.y / side, 2.6), 1.0 / 2.6), round_);
            // A title has no frame: its copies float over each other, and the largest ones fade away.
            float there = fx.margin ? smoothstep(0.4, 0.8, shrink) : smoothstep(1.0, 1.0 - soft, m);
            if (there > 0.0) c += far(fx, fx.uncentered(s, middle), shrink) * (1.0 - c.a) * there;
          }
          return c * shown;
        }
        """)

    static let tunnel = EffectDef(
        "tunnel", "Tunnel", .trippy,
        about: "You fly through a tunnel whose walls are the picture: round, square or star-shaped, straight or winding.",
        tags: ["fly", "wormhole", "vortex", "corridor", "warp speed", "hyperspace", "trippy", "3d", "vj", "visuals", "rave"],
        params: [
            .number("speed", "Speed", 1, -20...20, .times, "How fast you fly; negative flies backwards, 0 stands still", slider: -3...3),
            .choice("shape", "Shape", "round", [("round", "Round"), ("square", "Square"), ("star", "Star")], "What the tunnel looks like from the front"),
            .integer("around", "Pictures Around", 2, 1...12, "How often the picture goes around the walls"),
            .angle("twist", "Twist", 40, "How far the walls turn on the way in"),
            .percent("bend", "Bend", 50, 0...100, "The tunnel winds from side to side"),
            .number("width", "Width", 1, 0.2...5, .times, "A narrow pipe or a wide hall", slider: 0.4...2),
            .color("end", "End Color", "#0A0614", "What waits in the distance"),
            .percent("fog", "Fog", 45, 0...100, "How soon the distance takes over"),
            .percent("beat", "Beat", 0, 0...100, "A ring of light shoots down the tunnel on every beat"),
        ],
        presets: [
            EffectPreset("Flying Star", ["shape": "star", "around": 5, "twist": 60, "speed": 2, "end": "#FFF4E0", "beat": 60]), EffectPreset("Corridor", ["shape": "square", "around": 4, "twist": 0, "bend": 0, "speed": 0.6]),
            EffectPreset("Wormhole", ["around": 3, "twist": 120, "bend": 100, "speed": 2.5, "fog": 30]), EffectPreset("Into the Light", ["around": 2, "twist": 15, "bend": 20, "end": "#FFE9C8", "fog": 65, "speed": 0.7]),
        ],
        passes: smaller + [.run("effect")], animated: true, margin: { _ in 500 },
        follows: { $0["beat"] > 0 ? [.beats] : [] },
        shader: kit + far + """
        // How close to the wall a point of the cross-section is: 0 in the middle, 1 on it.
        static float wall(float2 s, int shape) {
          float2 a = abs(s);
          if (shape == 1) return pow(pow(a.x, 16.0) + pow(a.y, 16.0), 1.0 / 16.0);
          return length(s) / (shape == 0 ? 1.0 : mix(0.70, 1.30, smoothstep(0.0, 1.0, abs(fract(atan2(s.x, -s.y) / TAU * 5.0) * 2.0 - 1.0))));
        }
        // Where the wall is around the tunnel, -0.5...0.5 from the middle of the floor.
        static float along(float2 s, int shape) {
          float2 a = abs(s);
          if (shape != 1) return atan2(s.x, s.y) / TAU;
          return (a.y > a.x ? (s.y > 0.0 ? s.x / a.y : sign(s.x) * (4.0 - a.x / a.y)) : sign(s.x) * (2.0 - s.y / a.x)) / 8.0;
        }
        static float2 path(float z, float k) { return k * float2(sin(z * 0.31) + 0.5 * sin(z * 0.17 + 1.0), cos(z * 0.23) + 0.4 * sin(z * 0.41)); }
        // What a ray from the camera hits, and how far away: walks along the ray until it meets the wall. The camera looks along the
        // tunnel, which bends away further in.
        static float4 ray(FX fx, P p, float2 q, float width, thread float &z) {
          float flown = fx.time * p.speed * 1.6, bend = p.bend * 1.2; float2 from = path(flown, bend), ahead = path(flown + 1.0, bend) - from, s = float2(0.0);
          float step_ = (p.shape == 2 ? 0.5 : 0.95) / (length(q) + 0.5 * bend + 0.02); z = 0.1;
          for (int i = 0; i < 60 && z < 60.0; i++) {
            s = turn(q * z - path(flown + z, bend) + from + ahead * z, p.twist * 0.2 * (z + flown));
            float gap = 1.0 - wall(s, p.shape); z += gap * step_;
            if (gap < 0.0015) break;
          }
          // The wall is seen at a slant, so far more of it falls on a pixel lengthwise than across.
          float n = float(p.around), high = TAU / n / fx.aspect, wide = z * 1.7 / (width * high), long_ = wide * max(z, 1.0);
          float2 at = float2(along(s, p.shape) * n + (p.around % 2 == 0 ? 0.5 : 0.0), -(z + flown) / high);
          int taps = clamp(int(long_ / wide), 1, 8); float4 c = float4(0.0);
          for (int i = 0; i < taps; i++) c += far(fx, fx.wrap(at + float2(0.0, ((float(i) + 0.5) / float(taps) - 0.5) * long_ / fx.size.y), 2), max(wide, long_ / float(taps)));
          c /= float(taps);
          float ring = p.beat * exp(-pow((z + 0.6 - fx.beat * 16.0) / (0.35 + fx.beat * 3.0), 2.0)) * exp(-fx.beat * 2.5);
          c.rgb = c.rgb * (1.0 + 1.3 * ring) + 0.25 * ring * c.a;
          return mix(fx.margin ? float4(0.0) : float4(p.end.rgb, 1.0) * p.end.a, c, exp(-pow(z * p.fog * 0.28, 1.5)));
        }
        float4 effect(FX fx, P p) {
          float shown = card(fx) * rim(fx, 500.0), width = p.width * broad(fx), z, y; float2 q = fx.centered() * 1.7 / width; float4 c = ray(fx, p, q, width, z);
          // Where a near wall ends in front of a far one, a pixel sees both.
          if (fwidth(z) > 0.12 * z) {
            c = float4(0.0); for (int i = 0; i < 4; i++) c += ray(fx, p, q + (float2(float(i % 2), float(i / 2)) - 0.5) * 0.85 / (width * fx.size.y), width, y) * 0.25;
          }
          return c * shown;
        }
        """)
}
