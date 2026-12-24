import EditCore

extension PaintEffects {
    static let inkDrawing = EffectDef(
        "inkDrawing", "Ink Drawing", .paint,
        about: "Confident brush and pen lines of varying width with solid blacks, like a page drawn in ink.",
        tags: ["pen", "brush", "lines", "black and white", "manga", "graphic", "drawing", "rotoscope", "line art"],
        params: [
            .px("weight", "Line Weight", 3.8, 0.8...20, "How thick the lines are", slider: 1...12),
            .percent("detail", "Detail", 50, 0...100, "How faint an edge still gets a line"),
            .percent("blacks", "Blacks", 40, 0...100, "How much of the shadows is filled in solid"),
            .percent("wash", "Gray Wash", 0, 0...100, "Thinned ink for the tones in between"),
            .percent("rough", "Dry Brush", 45, 0...100, "Streaky, broken edges where the brush runs dry"),
            .percent("shake", "Shake", 0, 0...100, "The lines tremble, redrawn eight times a second"),
            .color("ink", "Ink", "#0E0E12", "The color of the lines and the black areas"),
            .color("paper", "Paper", "#F8F5EC", "Make it clear to keep only the ink"),
        ],
        presets: [
            EffectPreset("Fine Pen", ["weight": 1.8, "detail": 75, "blacks": 20, "rough": 10]),
            EffectPreset("Bold Brush", ["weight": 8, "detail": 40, "blacks": 60, "rough": 80]),
            EffectPreset("Ink and Wash", ["weight": 3, "blacks": 25, "wash": 75, "rough": 50]),
            EffectPreset("White on Black", ["blacks": 52, "detail": 80, "ink": "#F4F1E8", "paper": "#101014"]),
            EffectPreset("Trembling Line", ["weight": 4, "detail": 60, "shake": 65]),
        ],
        passes: PaintKit.study { $0["weight"] * 1.4 + 5 } + [.run("draw")],
        animated: true, still: { $0["shake"] == 0 },
        showcase: ["weight": 6],
        shader: PaintKit.flow + PaintKit.paper + PaintKit.lines + PaintKit.shaky + """
        float4 field(FX fx, P p) { return drawnField(fx, float2(1, 0), 1.0, negative(p.ink, p.paper)); }
        float4 edges(FX fx, P p) { return across(fx, fx.srcT, p.weight, negative(p.ink, p.paper)); }
        float4 draw(FX fx, P p) {
          float2 q = fx.pos / fx.px, off = tremble(fx, p.shake) + hand(q, 3.0) * 1.5 * fx.px;
          float4 t = fx.pass(5, fx.uv + off / fx.size);
          // Dark places get more black than light ones.
          float more = 0.15 * (around(fx) - 0.45), dark = mix(t.x, fx.pass(3, fx.uv + off / fx.size).w, 0.5) + (negative(p.ink, p.paper) ? -more : more), high = tooth(q, fx.px);
          // Shadows turn black, and edges long before them.
          float ink = 1.12 * dark + mix(3.0, 14.0, p.detail) * (t.y - 0.6 * t.z), mark = 1.12 - 0.95 * p.blacks;
          // Bristles run along the shapes. They were averaged there in steps: two more looks in between, or the edges get teeth like a comb.
          float2 on = shapeAt(fx, fx.pos + off) * traced(fx) / 3.0;
          mark += p.rough * ((t.w + fx.pass(5, fx.uv + (off + on) / fx.size).w + fx.pass(5, fx.uv + (off - on) / fx.size).w - 1.5) * 0.8 + (high - 0.5) * 0.10);
          // In a small preview the finest shapes blend with the paper between them.
          float soft = max(fwidth(ink - mark) * 0.7, 0.02) + (0.04 + 0.13 * p.rough) * (1.0 - fineStreaks(fx)), k = smoothstep(mark - soft, mark + soft, ink);
          // Lines that would be thinner than a pixel get paler instead. The solid blacks stay.
          k = mix(min(k, smoothstep(mark - soft, mark + soft, 1.12 * dark)), k, pow(faint(p.weight), 0.8));
          // Three tones of thinned ink, each with a darker rim.
          float tone = fx.pass(3, fx.uv + (hand(q * 0.7, 9.0) * 6.0 * fx.px + off) / fx.size).w + (vnoise(q / 90.0) - 0.5) * 0.14, wash = 0.0;
          for (int i = 0; i < 3; i++) {
            float inside = (tone - 0.24 - 0.2 * float(i)) / max(fwidth(tone) * fx.px, 2e-3);
            wash += smoothstep(-1.0, 1.0, inside) * (0.15 + 0.10 * exp(-max(inside, 0.0) / 3.0)) * (0.7 + 0.6 * fbm(q / 130.0 + float(i) * 9.0, 3));
          }
          k += (1.0 - k) * clamp(wash * p.wash * (0.85 + 0.3 * (1.0 - high)), 0.0, 1.0);
          return inked(p.ink.rgb, k, p.paper, p.paper.rgb * (1.0 - 0.035 * (1.0 - high)), fx.src(fx.uv + off / fx.size).a);
        }
        """)

    static let penHatching = EffectDef(
        "penHatching", "Pen Hatching", .paint,
        about: "Shades the picture with rows of fine pen lines, crossing in up to four directions as it gets darker, like an old engraving or a technical pen drawing.",
        tags: ["cross hatching", "crosshatch", "engraving", "etching", "ink", "lines", "drawing", "shading"],
        params: [
            .px("gap", "Line Spacing", 8.5, 3...40, "How far apart the lines are", slider: 4...24),
            .percent("darkness", "Darkness", 50, 0...100, "How soon the next direction joins in"),
            .integer("directions", "Directions", 4, 1...4, "One set of lines, or up to four that cross"),
            .angle("angle", "Angle", -45, "The direction of the first lines"),
            .percent("bend", "Bend", 35, 0...100, "Lines swell over light and dark as if over a relief"),
            .percent("hand", "Hand Drawn", 45, 0...100, "Wobbling, tapered, lifted lines instead of ruled ones"),
            .percent("outline", "Outlines", 55, 0...100, "Contours around the shapes"),
            .color("ink", "Ink", "#1A1B26", "The color of the pen"),
            .color("paper", "Paper", "#F6F1E4", "Make it clear to keep only the ink"),
        ],
        presets: [
            EffectPreset("Engraving", ["gap": 6, "directions": 2, "bend": 85, "hand": 5, "outline": 20, "angle": -20]),
            EffectPreset("Loose Pen", ["gap": 11, "hand": 100, "outline": 85, "bend": 10]),
            EffectPreset("One Direction", ["gap": 7, "directions": 1, "darkness": 75, "bend": 60, "outline": 30, "hand": 20, "angle": 0]),
            EffectPreset("Blueprint", ["ink": "#DDEBFF", "paper": "#1D4C97", "outline": 80, "hand": 15, "darkness": 40]),
        ],
        passes: PaintKit.study { _ in 9 } + [.run("draw")],
        showcase: ["gap": 22],
        shader: PaintKit.flow + PaintKit.paper + PaintKit.lines + """
        float4 field(FX fx, P p) { return drawnField(fx, float2(1, 0), 1.0, negative(p.ink, p.paper)); }
        float4 edges(FX fx, P p) { return across(fx, fx.srcT, max(p.gap * 0.38, 1.5 * fx.px), negative(p.ink, p.paper)); }
        // Pen line number row at one place along it, both measured in rows: x is where it runs, y how thick it is.
        static float2 penRow(float row, float along, float dark, float loose, float seed) {
          float s = along / mix(60.0, 16.0, loose) + hash12(float2(row, seed)) * 9.0, t = fract(s); float2 rnd = hash22(float2(row, floor(s) + seed * 31.7));
          float y = row + 0.5 + loose * ((vnoise(float2(along / 7.0, row * 7.7 + seed)) - 0.5) * 0.7 + (rnd.x - 0.5) * 0.5 * (t - 0.5) + (rnd.y - 0.5) * 0.35);
          // The pen is lifted now and then, more often in light places.
          float lift = loose * mix(0.45, 0.06, dark), ends = smoothstep(0.0, 0.04 + 0.1 * loose, t) * (1.0 - smoothstep(1.0 - lift - 0.05, 1.0 - lift + 0.02 * loose, t));
          return float2(y, (0.11 + 0.42 * dark) * smoothstep(0.0, 0.12, dark) * mix(1.0, ends * (1.15 - 0.5 * t), step(0.01, loose)));
        }
        // One set of pen lines, gap pixels apart: thicker where it is darker (0..1). Returns how much ink lies here. seen: how much of the lines there is.
        static float penLines(float2 pos, float angle, float gap, float dark, float loose, float seed, float seen) {
          float2 m = turn(pos, -angle), at = m / max(gap, 2.6); float ink = 0.0, tone = 0.0;
          for (int k = -1; k <= 1; k++) {
            float2 r = penRow(floor(at.y) + float(k), at.x, dark, loose, seed) * max(gap, 2.6);
            // Thinner than a pixel: paler instead.
            ink = max(ink, clamp(min(r.y * 0.5 + 0.5 - abs(m.y - r.x), r.y), 0.0, 1.0));
          }
          if (seen >= 1.0) return ink;
          // The rest is the gray that the lines of a large picture make together at this place.
          at = m / gap;
          for (int k = -1; k <= 1; k++) { float2 r = penRow(floor(at.y) + float(k), at.x, dark, loose, seed); tone += max(0.0, 1.0 - abs(at.y - r.x)) * r.y; }
          return mix(tone, ink, seen);
        }
        float4 draw(FX fx, P p) {
          float2 q = fx.pos / fx.px;
          float soft = fx.pass(3, fx.uv).w, wide = around(fx);
          float dark = smoothstep(0.12, 1.0, mix(soft, fx.pass(5, fx.uv).x, 0.6)) * (0.45 + 0.9 * p.darkness), seen = mix(0.3, 1.0, smoothstep(1.6, 3.6, p.gap)), ink = 0.0;
          float2 pos = fx.pos - float2(sin(p.angle), -cos(p.angle)) * p.bend * (soft * 0.6 + 0.4 * wide) * 46.0 * fx.px;
          // Along, across, and the two diagonals between, each from a darker tone on.
          for (int i = 0; i < p.directions; i++) {
            float from = p.directions == 1 ? 0.0 : float(i) * 0.24, a = p.angle + (i == 0 ? 0.0 : (i == 1 ? 1.35 : (i == 2 ? 0.70 : -0.62)));
            float k = clamp((dark - 0.03 - from) / (p.directions == 1 ? 0.9 : 0.42), 0.0, 1.0);
            if (k > 0.0) ink = 1.0 - (1.0 - ink) * (1.0 - penLines(pos, a, p.gap * (1.0 + 0.07 * float(i)), k * (p.directions == 1 ? 1.35 : 0.75), p.hand, 3.0 + float(i) * 7.0, seen));
          }
          float2 off = hand(q, 5.0) * 4.0 * p.hand * fx.unit(); float4 t = fx.pass(5, fx.uv + off);
          float low = mix(0.045, 0.006, p.outline), line = smoothstep(low, low + mix(0.05, 0.02, p.outline), t.y * (0.7 + 0.6 * vnoise(q / 40.0))) * smoothstep(0.0, 0.1, p.outline) * faint(p.gap * 0.38);
          ink += (1.0 - ink) * line;
          return inked(p.ink.rgb, ink * 0.96, p.paper, p.paper.rgb * (0.965 + 0.05 * tooth(q, fx.px)), fx.src(fx.uv).a);
        }
        """)

    static let feltMarker = EffectDef(
        "feltMarker", "Felt Marker", .paint,
        about: "Colors the picture in with broad felt markers: flat, see-through strokes side by side, darker where they overlap, in a limited set of bright inks.",
        tags: ["marker", "felt tip", "drawing", "illustration", "hand drawn", "storyboard", "layout"],
        params: [
            .px("size", "Marker Width", 34, 8...140, "How broad each stroke is", slider: 12...90),
            .percent("overlap", "Overlaps", 55, 0...100, "How dark it gets where two strokes meet"),
            .percent("ragged", "Ragged Ends", 50, 0...100, "How far strokes run over the shapes or stop short of them"),
            .integer("tones", "Tones", 5, 2...10, "How many steps from the lightest to the darkest marker"),
            .percent("color", "Color", 50, -100...100, "Brighter or quieter inks"),
            .angle("angle", "Stroke Angle", -24, "The way the strokes run"),
            .percent("liner", "Fineliner", 55, 0...100, "Dark outlines drawn over the marker"),
            .color("paper", "Paper", "#FDFCF8", "What stays white"),
        ],
        presets: [
            EffectPreset("Storyboard", ["color": -100, "tones": 4, "liner": 90, "size": 42]),
            EffectPreset("Bright Kids", ["size": 26, "color": 100, "ragged": 85, "overlap": 75, "liner": 70, "tones": 4]),
            EffectPreset("Design Sketch", ["size": 60, "color": 10, "ragged": 70, "overlap": 45, "liner": 80, "angle": -62]),
            EffectPreset("No Lines", ["liner": 0, "tones": 6, "size": 28]),
        ],
        passes: [
            .run("tensor", scale: 0.5),
            .blur(scale: 0.5) { $0["size"] * 0.12 + 7 },
            .blur(scale: 0.5, input: -1) { $0["size"] * 0.05 + 1 },
            .run("areas", scale: 0.5),
            .run("edges"),
            .run("trace"),
            .run("draw"),
        ],
        shader: PaintKit.flow + PaintKit.calm + PaintKit.paper + PaintKit.lines + """
        // Flat areas of color.
        float4 areas(FX fx, P p) {
          float4 t = fx.pass(1, fx.uv), c = calmColor(fx, fx.prevT, flowField(t.xyz, t.xyz, float2(1, 0), 1.0), max(p.size * 0.28, 1.5 * fx.px), 200.0);
          return premul(c.rgb, step(0.0001, c.a));
        }
        float4 edges(FX fx, P p) { return across(fx, fx.srcT, 3.0 * fx.px, false); }
        // The marker closest to a color: how much light it lets through.
        static float3 inkOf(float3 c, float tones, float color, float shift) {
          float3 lab = rgb2oklab(c);
          float level = clamp((lab.x - 0.16) / 0.80, 0.0, 1.0) * tones + shift; lab.x = 0.36 + 0.64 * clamp((floor(level) + 0.5) / tones, 0.0, 1.0);
          float chroma = length(lab.yz), hue = atan2(lab.z, lab.y) / TAU * 18.0; hue = (round(hue) + 0.3 * (hue - round(hue))) / 18.0 * TAU;
          lab.yz = float2(cos(hue), sin(hue)) * chroma * (color < 0.0 ? 1.0 + color : 1.0 + 0.9 * color);
          return clamp(oklab2rgb(lab), 0.03, 1.0);
        }
        // One layer of strokes side by side. xyz: how much light the ink swallows, w: how many strokes lie here.
        static float4 layer(FX fx, P p, float angle, float seed, float from) {
          float2 m = turn(fx.pos, -angle); float w = p.size, row0 = floor(m.y / w); float4 sum = 0.0;
          for (int k = -1; k <= 1; k++) {
            float row = row0 + float(k), r = hash12(float2(row, seed)), y = m.y - (row + 0.5 + (r - 0.5) * 0.16 + (vnoise(float2(m.x / fx.px / 200.0, row * 5.3 + seed)) - 0.5) * 0.14) * w;
            // A little wider than their distance, so they overlap.
            float inside = w * 0.56 - abs(y);
            if (inside < -0.5) continue;
            // Each stroke takes its color from along its middle, and runs over the shapes or stops short.
            float slide = ((hash12(float2(row, seed + 3.0)) - 0.5) + 0.3 * (vnoise(float2(y / w * 3.0, row * 3.1)) - 0.5)) * p.ragged * 1.5 * w;
            float2 at = turn(float2(m.x + slide, m.y - y * p.ragged * 0.55), angle);
            float4 c = fx.pass(3, at / fx.size);
            if (c.a < 0.5 || luma(plain(c)) > from) continue;
            float3 ink = inkOf(plain(c), float(p.tones), p.color, (vnoise(at / fx.px / 120.0) - 0.5) * 0.25);
            // The lightest tone is the paper.
            if (min3(ink.r, ink.g, ink.b) > 0.82) continue;
            // Fibers leave streaks, ink gathers along the sides.
            float streak = vnoise(float2(m.x / fx.px / 260.0 + r * 30.0, y / fx.px / max(1.8, 1.2 / fx.px))) - 0.5, rim = exp(-max(inside, 0.0) / (1.8 * fx.px));
            sum += float4(-log(ink) * (1.0 + 0.16 * streak + 0.14 * rim), 1.0) * clamp(inside + 0.5, 0.0, 1.0);
          }
          return sum;
        }
        float4 draw(FX fx, P p) {
          float2 q = fx.pos / fx.px;
          float4 first = layer(fx, p, p.angle, 1.0, 2.0);
          // Shadows get a second go, another way.
          float4 second = layer(fx, p, p.angle + 0.9, 5.0, 0.38);
          float3 ink = first.rgb / max(first.w, 1.0) * (1.0 + 0.5 * p.overlap * max(first.w - 1.0, 0.0)) + second.rgb / max(second.w, 1.0) * p.overlap * 0.22 * second.w;
          float4 t = fx.pass(5, fx.uv + hand(q, 4.0) * 3.0 * fx.unit());
          float low = mix(0.035, 0.004, p.liner), line = smoothstep(low, low + mix(0.06, 0.03, p.liner), t.y) * smoothstep(0.0, 0.1, p.liner);
          return premul(p.paper.rgb * exp(-ink) * (1.0 - 0.94 * line) * (0.985 + 0.03 * tooth(q, fx.px)), fx.src().a);
        }
        """)

    static let canvas = EffectDef(
        "canvas", "Canvas Texture", .paint,
        about: "Weaves canvas into the picture and lights it from the side; the picture itself stays as it is. Good on top of any painting effect.",
        tags: ["linen", "fabric", "weave", "texture", "paper", "print", "cloth"],
        params: [
            .percent("depth", "Depth", 55, 0...200, "How deep the weave is"),
            .px("size", "Thread Size", 7, 2.5...40, "How coarse the canvas is", slider: 3...24),
            .percent("rough", "Irregular", 45, 0...100, "Threads of different thickness, slubs and knots"),
            .angle("light", "Light Angle", -125, "Where the light comes from; -90 is above"),
            .percent("worn", "Worn Paint", 0, 0...100, "Color rubbed off the high threads, down to the cloth"),
            .color("cloth", "Cloth Color", "#E3D8C3", "What shows where the paint is worn off").when("worn", over: 0),
        ],
        presets: [
            EffectPreset("Fine Linen", ["size": 4.5, "depth": 100, "rough": 70]),
            EffectPreset("Coarse Burlap", ["size": 16, "depth": 90, "rough": 90]),
            EffectPreset("Old Banner", ["size": 8, "depth": 60, "worn": 60, "rough": 60]),
        ],
        passes: [.run("cloth"), .run("light")],
        showcase: ["depth": 160, "size": 34],
        shader: PaintKit.relief + """
        // The height of the threads in w.
        float4 cloth(FX fx, P p) {
          float thread_ = max(p.size, 2.0); float2 q = fx.pos / thread_;
          // Threads wander, and swell where the yarn was thick.
          q += p.rough * 0.5 * (float2(vnoise(float2(q.x * 0.5, q.y / 26.0)), vnoise(float2(q.x / 26.0, q.y * 0.5) + 40.0)) - 0.5);
          float slub = max(pow(vnoise(float2(q.x / 14.0, floor(q.y) * 3.7)), 5.0), pow(vnoise(float2(floor(q.x) * 3.7 + 9.0, q.y / 14.0)), 5.0));
          float fiber = vnoise(q * float2(1.3, 6.0)) + vnoise(q * float2(6.0, 1.3) + 7.0) - 1.0;
          float h = weave(q, thread_) * (1.0 + 0.9 * p.rough * slub) + 0.16 * fiber * p.rough * smoothstep(4.0, 9.0, thread_);
          return float4(0, 0, 0, h);
        }
        float4 light(FX fx, P p) {
          // A small picture looks further than it should: what the height changes there counts for less.
          float2 way = fx.unit() * clamp(p.size / fx.px / 7.0, 0.7, 2.0), e = max(way, fx.texel());
          float h = fx.prev().w, k = p.depth * clamp(sqrt(p.size / 7.0), 0.0, 1.0);
          float2 slope = float2(fx.prev(fx.uv + float2(e.x, 0)).w - fx.prev(fx.uv - float2(e.x, 0)).w, fx.prev(fx.uv + float2(0, e.y)).w - fx.prev(fx.uv - float2(0, e.y)).w) * way / e;
          float2 g = gloss(normalize(float3(-slope * k * 1.1, 1.0)), lightFrom(p.light, 1.0), 14.0);
          float4 c = fx.src();
          // Threads too fine to be seen in a small preview give their average.
          float middle = 1.135 - 0.75 * p.worn, wide = mix(0.5, 0.115, smoothstep(2.0, 5.0, p.size));
          float bare = p.worn * smoothstep(middle - wide, middle + wide, h + 0.35 * fbm(fx.pos / fx.px / 90.0, 4));
          float3 rgb = mix(plain(c), p.cloth.rgb, bare);
          // The holes between threads are dark, and light catches the threads.
          rgb = rgb * mix(1.0, g.x, 0.85) * (1.0 - 0.34 * k * smoothstep(0.35, 0.0, h)) + (0.10 * g.y + 0.035 * (h - 0.4)) * k;
          // Threads too fine to be seen leave the picture as dark as they would make it together.
          rgb *= mix(1.0 - 0.11 * k, 1.0, pow(smoothstep(2.4, 4.8, p.size), 2.7));
          return premul(clamp(rgb, 0.0, 1.0), c.a);
        }
        """)
}
