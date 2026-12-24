import EditCore

/// Drawn by hand, or looking like it: speed lines, comic bursts and scribbles.
extension GenerateEffects {
    static let speedLines = EffectDef(
        "speedLines", "Speed Lines", .generate, kind: .generator,
        about: "Sharp comic rays that shoot toward a point or race past sideways and flicker from drawing to drawing, for impact, speed or shock.",
        tags: ["manga", "anime", "comic", "action", "focus", "impact", "zoom", "rush", "rays", "overlay", "fight", "motion lines"],
        params: [
            .percent("amount", "Amount", 65, 0...100, "How many lines"),
            .choice("mode", "Direction", "focus", [("focus", "To a Point"), ("side", "Sideways")], "Rays around a point, or lines that race past"),
            .spot("focus", "Focus", 50, 50, "Where they all point").when("mode", "focus"),
            .angle("angle", "Angle", 0, "Which way the lines race").when("mode", "side"),
            .percent("open", "Clear Middle", 48, 0...100, "How much stays free"),
            .percent("thickness", "Thickness", 45, 5...100, "How thick the lines are"),
            .percent("ragged", "Uneven", 60, 0...100, "How differently long the lines are"),
            .number("rate", "Flicker", 12, 0...30, .none, "New drawings per second; 0 stands still"),
            .color("color", "Color", "#FFFFFF", "Black looks printed, white looks like light"),
            .seed(),
        ],
        presets: [
            EffectPreset("Black Ink", ["color": "#0B0B0F", "thickness": 60, "amount": 80]),
            EffectPreset("Total Shock", ["amount": 100, "thickness": 95, "open": 30, "color": "#0B0B0F", "ragged": 45, "rate": 10]),
            EffectPreset("Sideways Rush", ["mode": "side", "open": 58, "amount": 80, "thickness": 38]),
            EffectPreset("Fine Focus", ["thickness": 14, "amount": 90, "open": 58, "ragged": 90]),
        ],
        animated: true,
        shader: kit + """
        // One sheet of wedges. Whole numbers of x are lines (n of them around, 0 for no end), fw is a pixel in x.
        // y runs from the clear middle (0) to the rim (1).
        static float wedges(float x, float y, float fw, float n, P p, float seed) {
          float i = floor(x), id = n > 0.0 ? fmod(i + n, n) : i; float3 h = hash33(float3(id, seed, 3.0)), e = hash33(float3(id, seed, 9.0));
          if (h.x > p.amount) return 0.0;
          float from = h.y * p.ragged * 0.85, grow = clamp((y - from) / (1.0 - from * 0.6), 0.0, 1.0),
              w = 0.5 * p.thickness * mix(0.25, 1.0, h.z) * pow(grow, 0.8), mid = 0.5 + (e.x - 0.5) * (1.0 - 2.0 * w), at = x - i;
          return y > from ? clamp((min(at + 0.5 * fw, mid + w) - max(at - 0.5 * fw, mid - w)) / fw, 0.0, 1.0) : 0.0;
        }
        float4 effect(FX fx, P p) {
          float seed = floor(fx.time * p.rate) * 7.0 + float(p.seed) * 31.0, o = 0.0;
          if (p.mode == 0) {
            // The rim is the frame with rounded corners, seen from the focus, so there are lines on all sides even when it lies in a corner.
            // The clear middle has the same shape.
            float2 q = fx.centered(p.focus), room = max(select(p.focus, 1.0 - p.focus, q > 0.0) * float2(fx.aspect, 1.0), 0.06),
                dir = q / max(length(q), 1e-5) / room;
            dir = abs(dir * dir * dir);
            float rim = pow(max(dir.x + dir.y, 1e-6), -1.0 / 3.0), hole = p.open * rim, y = (length(q) - hole) / (1.1 * rim - hole),
                a = atan2(q.y, q.x) / TAU + 0.5, fw = 1.0 / (TAU * max(length(q) * fx.size.y, 1.0));
            for (int k = 0; k < 3; k++) { float n = k == 0 ? 64.0 : (k == 1 ? 118.0 : 214.0); o = max(o, wedges(a * n, y, fw * n, n, p, seed + float(k))); }
          } else {
            float2 q = turn(fx.centered(), -p.angle);
            float reach = 0.5 * (abs(cos(p.angle)) * fx.aspect + abs(sin(p.angle))), high = 0.5 * (abs(sin(p.angle)) * fx.aspect + abs(cos(p.angle)));
            // Above and below the middle they run all the way across.
            float row = clamp(q.y / high, -1.0, 1.0), inner = mix(-1.0, 0.95, clamp(1.25 * p.open * sqrt(1.0 - row * row), 0.0, 1.0));
            for (int k = 0; k < 4; k++) {
              float n = k < 2 ? 34.0 : 78.0, side = k % 2 == 0 ? 1.0 : -1.0;
              o = max(o, wedges(q.y * n + 500.0, (side * q.x / reach - inner) / (1.0 - inner), n / fx.size.y, 0.0, p, seed + float(k)));
            }
          }
          return premul(p.color) * o;
        }
        """)

    static let burstShapes = EffectDef(
        "burstShapes", "Comic Burst", .generate, kind: .generator,
        about: "A comic explosion with spikes or puffy clouds, printed dots and an outline that pops up behind a title, a price or a sound word.",
        tags: ["explosion", "starburst", "pow", "boom", "sticker", "badge", "comic", "pop art", "sale", "title", "overlay", "fight", "bang"],
        params: [
            .percent("size", "Size", 64, 5...200, "How large it is"),
            .choice("shape", "Shape", "spikes", [("spikes", "Spikes"), ("cloud", "Cloud")], "A sharp bang, or a puffy cloud"),
            .spot("position", "Position", 50, 50, "The middle of the burst"),
            .seed(),
            .integer("points", "Points", 17, 5...60, "How many spikes or puffs it has").in("Shape"),
            .percent("depth", "Depth", 34, 3...80, "How deep the notches go").when("shape", "spikes").in("Shape"),
            .percent("uneven", "Uneven", 60, 0...100, "0 is a clean star or badge").in("Shape"),
            .percent("wide", "Width", 150, 50...300, "Wider than high, to fit words").in("Shape"),
            .percent("dots", "Printed Dots", 60, 0...100, "Rows of dots that grow toward the rim, as in a printed comic").in("Print"),
            .px("outline", "Outline", 12, 0...80, "The drawn line around both shapes", slider: 0...40).in("Print"),
            .percent("shadow", "Shadow", 60, 0...100, "A hard black shadow to one side").in("Print"),
            .number("pop", "Pops Up In", 0.35, 0...3, .seconds, "0 is there at once").in("Motion"),
            .number("boil", "Flicker", 5, 0...24, .none, "New drawings per second; 0 stands still").when("uneven", over: 0).in("Motion"),
            .color("color1", "Rim", "#FF4326", "The large shape").in("Colors"),
            .color("color2", "Middle", "#FFD91A", "The small shape inside, the place for your words").in("Colors"),
            .color("line", "Lines", "#17120F", "The color of the outline").when("outline", over: 0).in("Colors"),
        ],
        presets: [
            EffectPreset("Cloud Boom", ["shape": "cloud", "points": 11, "color1": "#9BD8FF", "color2": "#FFFFFF", "dots": 80, "wide": 140, "uneven": 70]),
            EffectPreset("Sticker", ["points": 28, "depth": 10, "uneven": 0, "wide": 100, "size": 52, "color1": "#FF2E63", "color2": "#FF2E63",
                "dots": 0, "line": "#FFFFFF", "outline": 14, "boil": 0]),
            EffectPreset("Wild Flash", ["points": 26, "depth": 55, "uneven": 100, "color1": "#7A2BFF", "color2": "#3DF5E6", "size": 78, "boil": 10]),
            EffectPreset("Pop Art Pink", ["color1": "#FF5FA8", "color2": "#FFF06A", "line": "#22123A", "dots": 100, "points": 14, "depth": 42]),
        ],
        animated: true,
        shader: kit + """
        // Point k of a burst: its angle (in parts of the circle times n), its length, and where the notch after it lies.
        // Now and then they are drawn anew, a little different.
        static float3 point_(P p, float k, float n, float frame, float extra) {
          float id = fmod(k + 4.0 * n, n), seed = float(p.seed) * 9.7 + extra;
          float3 h = mix(hash32(float2(id, seed)), hash32(float2(id, seed + frame * 3.1 + 50.0)), 0.22) - 0.5;
          return float3(k + h.x * 0.7 * p.uneven, 1.0 - 0.42 * p.uneven * (h.y + 0.5), k + 0.5 + h.z * 0.3 * p.uneven);
        }
        static float2 round_(float a, float n) { a *= TAU / n; return float2(cos(a), sin(a)); }
        // Distance to a burst with the half size `half_` in pixels: negative inside, and with sharp corners when it is grown.
        static float burst(float2 q, float2 half_, P p, float frame, float extra) {
          float n = float(p.points), a = atan2(q.y / half_.y, q.x / half_.x), d = 1e9;
          if (p.shape == 1) {
            // Puffs side by side along an oval, which is filled too.
            float skew = 0.5 * (half_.x - half_.y) / (half_.x + half_.y), r = min(0.62 * TAU * 0.5 * (half_.x + half_.y) / n, 0.5 * min(half_.x, half_.y));
            float2 oval = half_ - r; float i = floor((a - skew * sin(2.0 * a)) / TAU * n + 0.5);
            for (float k = i - 2.0; k <= i + 2.0; k += 1.0) {
              float3 o = point_(p, k, n, frame, extra); float t = (k + 0.6 * (o.x - k)) * TAU / n; t += skew * sin(2.0 * t);
              d = min(d, length(q - float2(cos(t), sin(t)) * oval) - r * mix(1.0, 0.55 + 0.9 * o.y, p.uneven));
            }
            return min(d, (length(q / oval) - 1.0) * min(oval.x, oval.y));
          }
          // Spikes: each is the space between two lines from its tip to the notches beside it. Those left and right of here matter.
          a *= n / TAU; float i = floor(a); if (point_(p, i, n, frame, extra).x > a) i -= 1.0; else if (point_(p, i + 1.0, n, frame, extra).x <= a) i += 1.0;
          float3 before = point_(p, i - 2.0, n, frame, extra), o = point_(p, i - 1.0, n, frame, extra); float low = (1.0 - p.depth) * cos(PI / n);
          for (float k = i - 1.0; k <= i + 2.0; k += 1.0) {
            float3 next = point_(p, k + 1.0, n, frame, extra); if (n > 8.0 || k == i || k == i + 1.0) {
              float2 tip = round_(o.x, n) * half_ * o.y, e = normalize(round_(o.z, n) * half_ * min(o.y, next.y) * low - tip),
                  f = normalize(tip - round_(before.z, n) * half_ * min(o.y, before.y) * low);
              d = min(d, max(dot(q - tip, float2(e.y, -e.x)), dot(q - tip, float2(f.y, -f.x))));
            }
            before = o; o = next;
          }
          return d;
        }
        float4 effect(FX fx, P p) {
          float t = clamp(fx.time / max(p.pop, 0.001), 0.0, 1.0), scale = 1.0 - exp(-5.5 * t) * cos(t * 7.0); if (p.pop < 0.01 || t >= 1.0) scale = 1.0;
          if (scale < 0.02) return float4(0.0);
          float side = min(fx.size.x, fx.size.y * 1.4), frame = floor(fx.time * p.boil), low = 0.5 * p.size * side * scale;
          float2 half_ = low * float2(sqrt(p.wide), 1.0 / sqrt(p.wide)), q = fx.centered(p.position) * fx.size.y; float line = p.outline * scale;
          float d = burst(q, half_, p, frame, 0.0), in = burst(q, half_ * (p.shape == 1 ? 0.74 : 0.70), p, frame, 5.0);
          float4 rim = premul(p.color1), mid = premul(p.color2), ink = premul(p.line);
          // Printed dots: the rim color runs into the middle in dots that get smaller, and shades the rim itself a little.
          float cell = max(low * 0.052, 3.0); float2 g = turn(q, 0.52) / cell;
          float dot_ = length(fract(g) - 0.5), away = length(q / half_), size_ = 0.62 * sqrt(clamp((away - 0.30) / 0.42, 0.0, 1.0)) * p.dots;
          float4 inner = mix(mid, rim, clamp((size_ - dot_) * cell + 0.5, 0.0, 1.0) * step(0.02, size_));
          float dark = 0.50 * sqrt(clamp((away - 0.55) / 0.6, 0.0, 1.0)) * p.dots;
          rim.rgb *= 1.0 - 0.20 * clamp((dark - dot_) * cell + 0.5, 0.0, 1.0) * step(0.02, dark);
          float thin = line * 0.18, seam = clamp(min(in + 0.5, thin) - max(in - 0.5, -thin), 0.0, 1.0);
          float4 o = over(ink * seam, mix(rim, inner, edge(in))) * edge(d); o = over(o, ink * edge(d - line) * step(0.1, line));
          float2 s = q - 0.085 * low * float2(0.8, 1.0);
          return over(o, float4(0.0, 0.0, 0.0, 1.0) * edge(burst(s, half_, p, frame, 0.0) - line) * p.shadow * 0.8);
        }
        """)

    static let scribbles = EffectDef(
        "scribbles", "Scribbles", .generate, kind: .generator,
        about: "Hand-drawn circles, underlines, arrows, hearts, crowns and other marks that wobble like a flip book, one around something or many all over the frame.",
        tags: ["doodle", "hand drawn", "marker", "chalk", "boil", "sketch", "arrow", "circle", "underline", "music video", "overlay", "highlight", "notes"],
        params: [
            .percent("draw", "Drawn", 100, 0...100, "How much of it is there; keyframe this to draw it on"),
            .number("in", "Draws Itself In", 0.6, 0...10, .seconds, "At the start of the clip; 0 is there at once", slider: 0...3),
            .choice("shape", "Shape", "circle", [
                ("mix", "Mixed"), ("circle", "Circle"), ("underline", "Underline"), ("arrow", "Arrow"), ("cross", "Cross"), ("check", "Check Mark"),
                ("star", "Star"), ("heart", "Heart"), ("crown", "Crown"), ("box", "Box"), ("zigzag", "Zigzag"), ("loops", "Loops"), ("spiral", "Spiral"),
                ("rays", "Rays"), ("scratch", "Scratch Out"), ("exclaim", "Exclamation Mark"), ("smile", "Smile"),
            ], "What is drawn; Mixed takes turns"),
            .choice("layout", "Where", "one", [("one", "One"), ("around", "Around the Edges"), ("all", "All Over")], "One mark where you want it, or many at once"),
            .integer("count", "How Many", 14, 2...30, "How many marks there are").when("layout", "around", "all"),
            .spot("position", "Position", 50, 50, "The middle of the mark").when("layout", "one"),
            .percent("size", "Size", 60, 3...200, "Many are drawn smaller than one"),
            .number("wide", "Width", 130, 20...500, .percent, "To stretch a circle or a line around words", slider: 30...300).when("layout", "one"),
            .angle("angle", "Angle", 0, "Turns the mark").when("layout", "one"),
            .seed(),
            .px("thickness", "Thickness", 11, 1...100, "How thick the pen is", slider: 2...40).in("Hand"),
            .integer("strokes", "Strokes", 2, 1...4, "How often the pen goes over it").in("Hand"),
            .percent("wobble", "Wobble", 50, 0...200, "How shaky the hand is").in("Hand"),
            .number("boil", "Redrawn", 8, 0...24, .none, "Times per second; 0 stands still").in("Hand"),
            .percent("dry", "Dry Pen", 35, 0...100, "Lets the ground show through the strokes").in("Hand"),
            .color("color", "Color", "#FFFFFF", "The color of the pen").in("Hand"),
        ],
        presets: [
            EffectPreset("Red Pen", ["color": "#FF2A2A", "thickness": 9, "dry": 0, "wobble": 35]),
            EffectPreset("Doodles Around", ["shape": "mix", "layout": "around", "size": 46, "count": 14, "thickness": 7, "strokes": 1, "in": 1.2]),
            EffectPreset("Yellow Underline", ["shape": "underline", "color": "#FFE100", "size": 70, "wide": 260, "position": .point(Vec2(50, 66)),
                "thickness": 14, "strokes": 1]),
            EffectPreset("Chalk Hearts", ["shape": "heart", "layout": "all", "count": 12, "size": 57, "thickness": 12, "dry": 85, "color": "#FFB9CF", "strokes": 2]),
            EffectPreset("Crown", ["shape": "crown", "color": "#FFD21F", "size": 32, "position": .point(Vec2(50, 28)), "thickness": 13]),
        ],
        passes: [.run("trace", scale: 0.5), .run("draw")],
        animated: true,
        shader: kit + """
        constant int DOTS = 121, PARTS = 12, STEP = 10;   // points to a stroke, looked at in 12 parts of 10
        // Along a line through corners, all edges in the same time.
        static float2 corners(constant float2* c, int edges, float s) {
          s = clamp(s, 0.0, 1.0) * float(edges); int i = min(int(s), edges - 1); return mix(c[i], c[i + 1], s - float(i));
        }
        constant float2 TICK[] = { {-0.92, 0.05}, {-0.32, 0.72}, {0.95, -0.85} };
        constant float2 HEAD[] = { {0.50, -0.46}, {1.0, 0.0}, {0.42, 0.40} };
        constant float2 STAR[] = { {-0.60, 0.86}, {0.0, -1.0}, {0.62, 0.84}, {-0.98, -0.28}, {0.98, -0.34}, {-0.66, 0.90} };
        constant float2 CROWN[] = { {-0.86, 0.62}, {-1.0, -0.42}, {-0.44, 0.14}, {0.02, -0.80}, {0.45, 0.12}, {1.0, -0.48}, {0.88, 0.60} };
        constant float2 BOX[] = { {-1.0, -0.96}, {1.0, -1.0}, {0.97, 1.0}, {-1.0, 0.97}, {-1.03, -1.06} };
        // Where the pen is after the part s of a drawing about 2 wide and high. z counts how often it was lifted, w runs 0..1 along each piece.
        static float4 pen(int shape, float s) {
          float n = shape == 3 || shape == 4 || shape == 8 || shape == 15 ? 2.0 : (shape == 13 ? 10.0 : (shape == 16 ? 3.0 : 1.0)),
              k = min(floor(s * n), n - 1.0), f = s * n - k;
          float2 o = 0.0;
          switch (shape) {
            case 1: { float a = -2.0 + s * TAU * 1.16; o = float2(cos(a), sin(a)) * (0.93 + 0.13 * s); break; }
            case 2: o = float2(-cos(s * PI * 3.0) * (1.0 - 0.10 * s), (s - 0.5) * 0.34 + 0.05 * sin(s * PI * 3.0)); break;
            case 3: {
              float a = 1.0 - f; if (k > 0.5) o = corners(HEAD, 2, f);
              else o = a * a * float2(-1.0, 0.55) + 2.0 * a * f * float2(-0.15, -0.65) + f * f * float2(0.97, 0.0); break;
            }
            case 4: o = k < 0.5 ? mix(float2(-0.84, -0.90), float2(0.88, 0.84), f) : mix(float2(0.86, -0.92), float2(-0.86, 0.90), f); break;
            case 5: o = corners(TICK, 2, s); break;
            case 6: o = corners(STAR, 5, s); break;
            case 7: {
              float a = (s * 1.04 - 0.02) * TAU, c = cos(a);
              o = float2(pow(abs(sin(a)), 3.0) * sign(sin(a)), -(13.0 * c - 5.0 * cos(2.0 * a) - 2.0 * cos(3.0 * a) - cos(4.0 * a)) / 15.0 - 0.12); break;
            }
            case 8: o = k < 0.5 ? corners(CROWN, 6, f) : mix(float2(-0.90, 0.80), float2(0.92, 0.76), f); break;
            case 9: o = corners(BOX, 4, s); break;
            case 10: { float t = s * 10.0, w = fract(t); o = float2(s * 2.0 - 1.0, 0.36 * (int(t) % 2 == 0 ? 1.0 - 2.0 * w : 2.0 * w - 1.0)); break; }
            case 11: { float a = s * TAU * 5.0; o = float2(s * 1.7 - 0.85 + 0.19 * sin(a), -0.36 * cos(a)); break; }
            case 12: { float a = s * TAU * 3.3; o = float2(cos(a), sin(a)) * (0.06 + 0.94 * s); break; }
            case 13: { float a = (k + 0.25) * TAU / 10.0; o = float2(cos(a), sin(a)) * mix(0.60, 1.0, f); break; }
            case 14: {
              float t = s * 30.0, i = min(floor(t), 29.0), side = fmod(i, 2.0) * 2.0 - 1.0; float2 a = hash21(i + 3.0) - 0.5, b = hash21(i + 4.0) - 0.5;
              a = float2(-0.06 * side + 0.10 * a.x, side * (0.52 + 0.4 * a.y)); b = float2(0.06 * side + 0.10 * b.x, -side * (0.52 + 0.4 * b.y));
              o = float2(s * 1.8 - 0.9, 0.0) + mix(a, b, t - i); break;
            }
            case 15: o = k < 0.5 ? float2(0.05 - 0.08 * f, mix(-0.98, 0.38, f)) : float2(-0.03, 0.84) + 0.05 * float2(cos(f * TAU), sin(f * TAU)); break;
            default: {
              float a = mix(2.85, 0.25, f); if (k > 1.5) o = float2(cos(a) * 0.72, sin(a) * 0.66 + 0.06);
              else o = float2(k < 0.5 ? -0.36 : 0.38, mix(-0.55, -0.22, f));
            }
          }
          return float4(o, k, f);
        }
        // One of the drawings: its middle in pixels, half its size, its angle, and its shape.
        struct Mark { float2 at, half_; float angle; int shape; float start; };
        static Mark mark(FX fx, P p, int i) {
          Mark m; float side = min(fx.size.x, fx.size.y), f = float(i);
          float3 h = hash31(f * 3.7 + float(p.seed) * 11.0 + 5.0), e = hash31(f * 2.3 + float(p.seed) * 17.0 + 90.0); m.shape = p.shape; m.start = 0.0;
          if (p.shape == 0) { int list[10] = { 6, 7, 4, 11, 8, 10, 1, 13, 12, 16 }; m.shape = list[(i + int(p.seed) * 3) % 10]; }
          if (p.layout == 0) {
            m.at = p.position * fx.size; m.half_ = 0.5 * p.size * side * float2(sqrt(p.wide), 1.0 / sqrt(p.wide)); m.angle = p.angle; return m;
          }
          m.half_ = 0.175 * p.size * side * (0.75 + 0.5 * h.z); m.angle = (e.x - 0.5) * 0.9; m.start = f / float(p.count) * 0.7;
          if (p.layout == 1) {
            // Along the rim of the frame, at even steps, a little in and out.
            float2 r = fx.size * 0.5 - side * (0.10 + 0.07 * h.y), c; float t = fract((f + 0.35 * (h.x - 0.5)) / float(p.count)) * 4.0 * (r.x + r.y);
            if (t < 2.0 * r.x) c = float2(t - r.x, -r.y);
            else if ((t -= 2.0 * r.x) < 2.0 * r.y) c = float2(r.x, t - r.y);
            else if ((t -= 2.0 * r.y) < 2.0 * r.x) c = float2(r.x - t, r.y);
            else c = float2(-r.x, r.y - (t - 2.0 * r.x));
            m.at = fx.size * 0.5 + c;
          } else m.at = fract(float2(0.7548777, 0.5698403) * (f + 0.5 + float(p.seed) * 3.0) + (h.xy - 0.5) * 0.08) * fx.size;
          return m;
        }
        // Point j of one stroke of a drawing: place in pixels, pressure, and which piece it belongs to.
        static float4 dot_(FX fx, P p, Mark m, int i, int stroke, int j) {
          float s = float(j) / float(DOTS - 1), again = float(min(stroke, 1)),
              frame = floor(fx.time * p.boil) * 3.0 + float(stroke) * 17.0 + float(i) * 5.0 + float(p.seed) * 2.0;
          float4 o = pen(m.shape, s);
          // A slow drift of the hand, and a finer tremble that only a shaky one has; each time over the line it lands a little beside the last.
          float3 at = float3(o.xy * 0.62 + o.z * 3.0, frame * 7.7);
          float2 slip = hash22(float2(frame, 3.0)) - 0.5, shake = float2(snoise(at), snoise(at + 30.0)) * 0.105
              + float2(snoise(at * float3(5.0, 5.0, 1.0) + 9.0), snoise(at * float3(5.0, 5.0, 1.0) + 40.0)) * 0.020 * p.wobble;
          float2 q = (turn(o.xy, slip.y * again * (m.shape == 14 ? 0.7 : 0.12)) * (1.0 + slip.x * 0.10 * again) + slip * 0.07 * again) * m.half_
              + shake * p.wobble * 1.6 * mix(min(m.half_.x, m.half_.y), max(m.half_.x, m.half_.y), 0.3);
          float press = mix(0.35, 1.0, smoothstep(0.0, 0.10, o.w) * smoothstep(1.0, 0.82, o.w)) * (0.86 + 0.34 * snoise(float3(s * 5.0, frame, 2.0)));
          if (m.shape == 15 && o.z > 0.5) press = 1.4;   // the dot under an exclamation mark
          return float4(turn(q, m.angle) + m.at, press, o.z);
        }
        // All points one after the other, then for each part of a stroke a circle around it, so that a pixel can skip what is far away.
        float4 trace(FX fx, P p) {
          // Counted along the rows of the texture, which has clear room around a title or a smaller clip.
          float2 rows = max(floor(round(fx.size / fx.padS) * 0.5 + 0.5), 1.0), cell = floor(fx.map(fx.uv) * rows);
          int n = int(cell.y) * int(rows.x) + int(cell.x), strokes = p.strokes * (p.layout == 0 ? 1 : p.count), first = strokes * DOTS;
          if (n < first) { int i = n / DOTS / p.strokes; return dot_(fx, p, mark(fx, p, i), i, n / DOTS % p.strokes, n % DOTS); }
          n -= first; if (n >= strokes * PARTS) return float4(0.0);
          int i = n / PARTS / p.strokes; Mark m = mark(fx, p, i); float2 lo = 1e9, hi = -1e9;
          for (int j = 0; j <= STEP; j++) { float2 q = dot_(fx, p, m, i, n / PARTS % p.strokes, n % PARTS * STEP + j).xy; lo = min(lo, q); hi = max(hi, q); }
          return float4((lo + hi) * 0.5, length(hi - lo) * 0.5, 0.0);
        }
        float4 draw(FX fx, P p) {
          texture2d<float> t = fx.passT[0]; int across = t.get_width(), all = across * t.get_height(), first = p.strokes * (p.layout == 0 ? 1 : p.count) * DOTS;
          float full = p.draw * (p.in > 0.01 ? min(fx.time / p.in, 1.0) : 1.0), o = 0.0, half_ = 0.5 * max(p.thickness, 1.0);
          for (int i = 0; i < (p.layout == 0 ? 1 : p.count); i++) {
            Mark m = mark(fx, p, i); float drawn = clamp((full - m.start) / (1.0 - m.start) * (p.layout == 0 ? 1.0 : 2.0), 0.0, 1.0);
            if (drawn <= 0.0 || length(fx.pos - m.at) > length(m.half_) * (1.1 + 0.35 * p.wobble) + half_ * 2.0) continue;
            for (int k = 0; k < p.strokes; k++) {
              float last = drawn * float(DOTS - 1), best = 1e9; float2 where_ = 0.0;
              for (int part = 0; part < PARTS && float(part * STEP) < last; part++) {
                int c = first + (i * p.strokes + k) * PARTS + part, n = (i * p.strokes + k) * DOTS + part * STEP; if (c >= all) break;
                float4 around = t.read(uint2(c % across, c / across)); if (length(fx.pos - around.xy) > around.z + half_ * 1.6 + 1.0) continue;
                float4 a = t.read(uint2(n % across, n / across));
                for (int j = 1; j <= STEP; j++) {
                  float4 b = t.read(uint2((n + j) % across, (n + j) / across)); float left = last - float(part * STEP + j - 1); if (left <= 0.0) break;
                  if (b.w == a.w) {
                    float2 e = (b.xy - a.xy) * min(left, 1.0), q = fx.pos - a.xy;
                    float f = clamp(dot(q, e) / max(dot(e, e), 1e-6), 0.0, 1.0), away = length(q - e * f) - half_ * mix(a.z, b.z, f);
                    if (away < best) { best = away; where_ = float2(float(part * STEP + j) + f, dot(q, float2(-e.y, e.x)) / max(length(e) * half_, 1e-4)); }
                  }
                  a = b;
                }
              }
              // A dry pen leaves streaks along the stroke, more toward its rims.
              float grain = 0.62 * vnoise(float2(where_.x * 0.28, where_.y * 3.0 + float(i * 4 + k) * 7.0))
                  + 0.38 * vnoise(fx.pos / fx.px * 0.33 + float(k) * 9.0), ink = smoothstep(-0.10, 0.10, grain - p.dry * (0.52 + 0.22 * where_.y * where_.y));
              o = max(o, edge(best) * mix(1.0, ink, step(0.001, p.dry)));
            }
          }
          return premul(p.color) * o;
        }
        """)
}
