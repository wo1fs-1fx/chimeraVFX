import EditCore

extension PaintEffects {
    static let pencilSketch = EffectDef(
        "pencilSketch", "Pencil Sketch", .paint,
        about: "A graphite drawing on paper: searching outlines, hatched shadows, the grain of the sheet. The lines can tremble as if drawn anew for every frame.",
        tags: ["drawing", "sketch", "hand drawn", "graphite", "lines", "hatching", "rotoscope", "scribble", "portrait"],
        params: [
            .percent("lines", "Outlines", 65, 0...100, "How dark and complete the contours are"),
            .percent("shading", "Shading", 60, 0...100, "How much graphite goes into the shadows"),
            .px("weight", "Pencil Width", 3.2, 1...14, "A sharp or a blunt pencil", slider: 1.5...9),
            .percent("loose", "Loose Hand", 45, 0...100, "Outlines are drawn more than once and miss a little"),
            .percent("follow", "Follow Shapes", 55, 0...100, "Shading runs along the shapes, or all one way"),
            .percent("grain", "Paper Grain", 60, 0...100, "How rough the paper is"),
            .percent("shake", "Shake", 0, 0...100, "The lines tremble, redrawn eight times a second"),
            .color("pencil", "Pencil Color", "#232428", "Gray is lead; try red or blue for a designer's sketch"),
            .color("paper", "Paper", "#F7F4EC", "Make it clear to keep only the drawing"),
        ],
        presets: [
            EffectPreset("Quick Sketch", ["lines": 85, "shading": 30, "weight": 3.6, "loose": 90, "follow": 15]),
            EffectPreset("Fine Study", ["lines": 55, "shading": 75, "weight": 2, "loose": 15, "follow": 90, "grain": 40]),
            EffectPreset("Blue Pencil", ["lines": 80, "shading": 45, "loose": 70, "pencil": "#2F63C8", "paper": "#FBFBF7"]),
            EffectPreset("White on Black", ["lines": 75, "shading": 65, "weight": 3.6, "pencil": "#F2F0EA", "paper": "#1B1C20"]),
            EffectPreset("Trembling", ["lines": 90, "shading": 45, "loose": 75, "shake": 70]),
        ],
        passes: PaintKit.study { _ in 13 } + [.run("draw")],
        animated: true, still: { $0["shake"] == 0 },
        showcase: ["weight": 11],
        shader: PaintKit.flow + PaintKit.strokes + PaintKit.paper + PaintKit.lines + PaintKit.shaky + """
        float4 field(FX fx, P p) { return drawnField(fx, doubleAngle(-0.84 + 0.3 * (vnoise(fx.pos / fx.px / 260.0) - 0.5)), p.follow, negative(p.pencil, p.paper)); }
        float4 edges(FX fx, P p) { return across(fx, fx.srcT, p.weight * 0.9, negative(p.pencil, p.paper)); }
        struct Graphite {
          texture2d<float> field; float2 origin, uvPerPixel, was; float amount, sum;
          bool wants(float3 rnd) const thread { return true; }
          void hit(float2 at, float2 uv, float3 rnd) thread {
            if (all(at == was)) return;
            was = at;
            // As many strokes as this shadow needs. Where they are not enough, they are pressed harder.
            float need = shadow(field.sample(smpClamp, origin + at * uvPerPixel).w) * amount / 0.34;
            float press = 0.34 * smoothstep(rnd.z - 0.05, rnd.z + 0.05, need * 1.05 - 0.05) * max(1.0, need) * (0.6 + 0.8 * vnoise(float2(uv.x * 3.0, rnd.z * 90.0)));
            sum += press * (1.0 - smoothstep(0.5, 1.0, abs(uv.y))) * smoothstep(-1.0, -0.8, uv.x) * (1.0 - smoothstep(0.3, 1.0, uv.x));
          }
        };
        static float outline(FX fx, P p, float2 off) {
          float2 q = (fx.pos + off) / fx.px;
          float e = fx.pass(5, fx.uv + off / fx.size).y, low = mix(0.030, 0.004, p.lines);
          return smoothstep(low, low + mix(0.08, 0.030, p.lines), e) * (0.55 + 0.9 * vnoise(q / 48.0));
        }
        float4 draw(FX fx, P p) {
          float2 q = fx.pos / fx.px;
          float2 shaken = tremble(fx, p.shake);
          // The same contour, tried twice.
          float2 miss = hand(q, 1.0) * p.loose * 6.0 * fx.px, again = hand(q * 0.8, 21.0) * p.loose * 10.0 * fx.px;
          float line = outline(fx, p, shaken + miss) + 0.7 * smoothstep(0.0, 0.3, p.loose) * outline(fx, p, again - shaken.yx);
          FX at = fx; at.pos += shaken;
          float w = max(p.weight, 1.5), reach = p.weight * 4.0 + 13.0 * fx.px;
          Graphite g;
          g.field = fx.passT[3]; g.origin = fx.padO; g.uvPerPixel = fx.padS / fx.size; g.was = -1e6; g.sum = 0.0;
          // reach / w strokes lie over each other on average, half of each at full strength.
          g.amount = 1.5 * p.shading * w / reach;
          walk(at, 3, w, reach, 1.0, g);
          float mass = p.shading * shadow(fx.pass(3, fx.uv).w);
          // Some of it is rubbed in under the strokes.
          g.sum = mix(0.64 * mass, g.sum, seenApart(p.weight)) + 0.4 * mass; line *= pow(faint(p.weight * 0.9), 1.8);
          float k = 1.0 - exp(-grip(g.sum + 1.9 * line * smoothstep(0.0, 0.25, p.lines), tooth(q, fx.px), p.grain));
          float3 sheet = p.paper.rgb * (1.0 - 0.05 * p.grain * (1.0 - tooth(q, fx.px)));
          return inked(p.pencil.rgb, k * 0.97, p.paper, sheet, fx.src(fx.uv + shaken / fx.size).a);
        }
        """)

    static let coloredPencil = EffectDef(
        "coloredPencil", "Colored Pencil", .paint,
        about: "Layers of colored pencil strokes that follow the shapes, with the white of the paper's grain shining through. Warm and handmade, like a book for children.",
        tags: ["drawing", "crayon", "hand drawn", "coloured", "illustration", "strokes", "paper", "children's book"],
        params: [
            .px("weight", "Pencil Width", 5, 1.5...24, "How wide each stroke is", slider: 2...16),
            .percent("pressure", "Pressure", 60, 0...100, "Lightly tinted paper or heavy, waxy color"),
            .percent("variety", "Color Mix", 50, 0...100, "How many different pencils go into one color"),
            .percent("follow", "Follow Shapes", 75, 0...100, "Strokes run along the shapes, or all one way"),
            .angle("angle", "Stroke Angle", -52, "The way strokes run where no shape leads them"),
            .percent("lines", "Outlines", 40, 0...100, "Darker contours in the picture's own colors"),
            .percent("grain", "Paper Grain", 60, 0...100, "How much white paper shows through"),
            .percent("shake", "Shake", 0, 0...100, "The strokes tremble, redrawn eight times a second"),
            .color("paper", "Paper", "#FBF9F3", "Make it clear to keep only the strokes"),
        ],
        presets: [
            EffectPreset("Light Tint", ["pressure": 25, "lines": 60, "grain": 70, "follow": 40]),
            EffectPreset("Heavy Wax", ["weight": 9, "pressure": 95, "variety": 60, "grain": 50]),
            EffectPreset("Children's Book", ["weight": 7, "pressure": 60, "variety": 80, "lines": 85, "shake": 25]),
            EffectPreset("Fine Points", ["weight": 2.6, "pressure": 70, "variety": 35, "grain": 40]),
        ],
        passes: PaintKit.study { $0["weight"] + 8 } + [.blur(scale: 0.5, input: -1) { $0["weight"] * 0.8 + 1 }, .run("draw")],
        animated: true, still: { $0["shake"] == 0 },
        showcase: ["weight": 14],
        shader: PaintKit.flow + PaintKit.areas + PaintKit.strokes + PaintKit.paper + PaintKit.lines + PaintKit.shaky + """
        float4 field(FX fx, P p) { return drawnField(fx, doubleAngle(p.angle + 0.5 * (vnoise(fx.pos / fx.px / 260.0) - 0.5)), p.follow, false); }
        float4 edges(FX fx, P p) { return across(fx, fx.srcT, p.weight * 0.8 + 0.8 * fx.px, false); }
        // How much of each color a pigment swallows. light: the power that lightens a dark picture.
        static float3 pigment(float3 c, float light, float3 rnd, float variety) {
          float3 lab = lifted(rgb2oklab(c), light);
          lab.yz = turn(lab.yz, (rnd.x - 0.5) * 1.3 * variety) * (1.12 + 0.5 * (rnd.y - 0.4) * variety) + (rnd.yz - 0.5) * 0.10 * variety;
          lab.x += (rnd.z - 0.5) * 0.12 * variety;
          return -log(clamp(oklab2rgb(lab), 0.0, 1.0) * 0.94 + 0.06);
        }
        struct Pencils {
          texture2d<float> colors; float2 origin, uvPerPixel, was; float amount, variety, light; float3 sum;
          bool wants(float3 rnd) const thread { return true; }
          void hit(float2 at, float2 uv, float3 rnd) thread {
            if (all(at == was)) return;
            was = at;
            float4 c = colors.sample(smpClamp, origin + at * uvPerPixel);
            // Every stroke has its own pressure; together they give the picture's color.
            float3 r = fract(rnd * float3(17.3, 71.9, 37.7)); float press = amount * 2.0 * r.x * (0.7 + 0.6 * vnoise(float2(uv.x * 3.0, rnd.z * 90.0)));
            sum += pigment(plain(c), light, r.yzx, variety) * c.a * press * (1.0 - smoothstep(0.55, 1.0, abs(uv.y))) * smoothstep(-1.0, -0.8, uv.x) * (1.0 - smoothstep(0.4, 1.0, uv.x));
          }
        };
        float4 draw(FX fx, P p) {
          float2 q = fx.pos / fx.px;
          float2 shaken = tremble(fx, p.shake);
          FX at = fx; at.pos += shaken;
          float w = max(p.weight, 1.5), reach = p.weight * 4.5 + 7.5 * fx.px;
          Pencils k;
          k.colors = fx.passT[6]; k.origin = fx.padO; k.uvPerPixel = fx.padS / fx.size; k.was = -1e6; k.sum = 0.0; k.variety = p.variety; k.light = exposure(fx);
          float press = mix(0.30, 1.1, p.pressure);
          k.amount = 1.4 * w / reach * press;
          walk(at, 3, w, reach, 1.0, k);
          // A first, even layer under the strokes.
          float2 off = hand(q, 5.0) * 3.0 * fx.px + shaken; float4 own = fx.pass(6, fx.uv + off / fx.size); float3 even = pigment(plain(own), k.light, 0.5, 0.0) * own.a;
          k.sum = mix(even * 0.82 * press, k.sum, seenApart(p.weight)) + even * 0.24 * press;
          float line = smoothstep(mix(0.03, 0.006, p.lines), mix(0.14, 0.055, p.lines), fx.pass(5, fx.uv + off / fx.size).y) * smoothstep(0.0, 0.3, p.lines);
          k.sum += (even * 0.9 + 0.35) * line * (0.5 + vnoise(q / 40.0));
          // Heavier color fills the grain.
          float high = tooth(q, fx.px), dense = max3(k.sum.r, k.sum.g, k.sum.b), seen = mix(1.0, 1.14 * smoothstep(0.06, 0.74, high + 0.32 * min(dense, 1.3)), p.grain);
          float3 left = exp(-k.sum * seen); float cover = 1.0 - min3(left.r, left.g, left.b), a = fx.src(fx.uv + shaken / fx.size).a;
          float3 sheet = p.paper.rgb * (1.0 - 0.05 * p.grain * (1.0 - high));
          // On clear paper the strokes are as opaque as they are dark.
          return mix(float4(max(left - 1.0 + cover, 0.0), cover), float4(sheet * left, 1.0), p.paper.a) * a;
        }
        """)

    static let charcoal = EffectDef(
        "charcoal", "Charcoal", .paint,
        about: "A smudged charcoal drawing: deep, dusty blacks, broad strokes that catch the grain of the paper, highlights lifted out with an eraser.",
        tags: ["drawing", "smudge", "black and white", "expressive", "moody", "life drawing"],
        params: [
            .percent("darkness", "Darkness", 65, 0...100, "How much charcoal is on the paper"),
            .px("size", "Stick Width", 20, 3...70, "How broad the shading strokes are", slider: 5...45),
            .percent("lines", "Outlines", 60, 0...100, "Bold contours over the shading"),
            .percent("smudge", "Smudge", 45, 0...100, "Rubbed with a finger: softer strokes, gray over the paper"),
            .percent("lights", "Lights", 50, 0...100, "Highlights wiped out with an eraser; on darker paper they are drawn with white chalk"),
            .percent("grain", "Paper Grain", 70, 0...100, "How rough the paper is"),
            .percent("shake", "Shake", 0, 0...100, "The drawing trembles, redrawn eight times a second"),
            .color("coal", "Charcoal", "#141316", "The color of the stick: black, or a red-brown chalk"),
            .color("paper", "Paper", "#ECE6DB", "Make it clear to keep only the drawing"),
        ],
        presets: [
            EffectPreset("Life Drawing", ["darkness": 45, "size": 22, "lines": 85, "smudge": 30, "lights": 30]),
            EffectPreset("Deep Black", ["darkness": 95, "size": 20, "lines": 50, "smudge": 60, "lights": 85]),
            EffectPreset("Toned Paper", ["darkness": 55, "lines": 70, "paper": "#B59F82", "lights": 85, "coal": "#1E1512"]),
            EffectPreset("Red Chalk", ["darkness": 60, "size": 10, "smudge": 35, "coal": "#8E3420", "paper": "#F1E6D2"]),
        ],
        passes: PaintKit.study { $0["size"] * 0.5 + 6 } + [.run("draw")],
        animated: true, still: { $0["shake"] == 0 },
        shader: PaintKit.flow + PaintKit.strokes + PaintKit.paper + PaintKit.lines + PaintKit.shaky + """
        float4 field(FX fx, P p) { return drawnField(fx, doubleAngle(-0.8 + 0.6 * (vnoise(fx.pos / fx.px / 300.0) - 0.5)), 0.75, negative(p.coal, p.paper)); }
        float4 edges(FX fx, P p) { return across(fx, fx.srcT, 4.0 * fx.px + p.size * 0.12, negative(p.coal, p.paper)); }
        struct Stick {
          texture2d<float> field; float2 origin, uvPerPixel, was; float amount, chalk, sum, white;
          bool wants(float3 rnd) const thread { return true; }
          void hit(float2 at, float2 uv, float3 rnd) thread {
            if (all(at == was)) return;
            was = at;
            float dark = field.sample(smpClamp, origin + at * uvPerPixel).w, need = shadow(dark) * amount / 0.5;
            // The side of the stick: streaks where it was worn.
            float body = (1.0 - smoothstep(0.7, 1.0, abs(uv.y))) * smoothstep(-1.0, -0.75, uv.x) * (1.0 - smoothstep(0.2, 1.0, uv.x)) * (0.45 + 1.1 * vnoise(float2(uv.y * 3.5 + rnd.z * 70.0, uv.x * 1.2)));
            sum += 0.5 * smoothstep(rnd.z - 0.08, rnd.z + 0.08, need * 1.1 - 0.06) * max(1.0, need) * body;
            white = max(white, chalk * body * smoothstep(rnd.z * 0.6, rnd.z * 0.6 + 0.2, 0.42 - dark * 2.2 + 0.25 * chalk));
          }
        };
        float4 draw(FX fx, P p) {
          float2 q = fx.pos / fx.px, shaken = tremble(fx, p.shake);
          FX at = fx; at.pos += shaken;
          float w = max(p.size, 2.5), reach = w * 2.6 + 8.0 * fx.px;
          Stick s;
          s.field = fx.passT[3]; s.origin = fx.padO; s.uvPerPixel = fx.padS / fx.size; s.was = -1e6; s.sum = 0.0; s.white = 0.0;
          // White chalk only shows on toned paper.
          s.chalk = negative(p.coal, p.paper) ? 0.0 : p.lights * smoothstep(0.80, 0.66, luma(p.paper.rgb));
          s.amount = 1.7 * p.darkness * w / reach * (1.0 - 0.4 * p.smudge);
          walk(at, 3, w, reach, 1.0, s);
          // What the finger spread: even, over the edges, with a trace of its movement.
          float2 way = flowAt(fx, 3, at.pos), swept = at.pos + float2(-way.y, way.x) * (vnoise(q / 9.0) - 0.5) * 14.0 * fx.px;
          float4 t = fx.pass(5, (at.pos + hand(q, 2.0) * 4.0 * fx.px) / fx.size); float dark = fx.pass(3, swept / fx.size).w, cloud = vnoise(q / 60.0) * 0.5 + vnoise(q / 17.0) * 0.5;
          float mass = shadow(dark) * p.darkness, rubbed = p.smudge * (0.9 * mass + 0.22 * p.darkness * around(fx)) * (0.55 + 0.9 * cloud);
          float line = smoothstep(mix(0.05, 0.006, p.lines), mix(0.16, 0.05, p.lines), t.y) * smoothstep(0.0, 0.2, p.lines) * (0.4 + 1.2 * vnoise(q / 55.0 + 9.0));
          float high = tooth(q, fx.px), density = grip(s.sum + 2.4 * line, high, p.grain) + rubbed * (0.8 + 0.4 * high);
          // Under the strokes, the shadows laid in with the flat of the stick.
          density += 0.8 * mass * (0.6 + 0.8 * cloud) * mix(1.0, 2.0 * smoothstep(0.15, 0.95, high + 0.25 * mass), p.grain);
          // The eraser follows the lights, in short wipes.
          float wipe = p.lights * smoothstep(0.30, 0.02, dark + 0.35 * (t.w - 0.5)) * smoothstep(0.15, 0.6, vnoise(q / 40.0 + 5.0) + 0.3);
          float k = (1.0 - exp(-density)) * (1.0 - 0.9 * wipe), white = 1.0 - exp(-grip(s.white * 1.5, high, 0.8));
          float3 sheet = p.paper.rgb * (1.0 - 0.07 * p.grain * (1.0 - high));
          float4 c = inked(p.coal.rgb, k * 0.98, p.paper, sheet, 1.0);
          return over(float4(0.97, 0.96, 0.93, 1.0) * white * (1.0 - k), c) * fx.src(fx.uv + shaken / fx.size).a;
        }
        """)

    static let chalk = EffectDef(
        "chalk", "Chalkboard", .paint,
        about: "Draws the picture with chalk on a dusty blackboard: grainy lines, lights filled in with the side of the chalk, smears where it was wiped.",
        tags: ["blackboard", "school", "drawing", "hand drawn", "board", "menu"],
        params: [
            .percent("lines", "Lines", 75, 0...100, "How complete and bright the outlines are"),
            .percent("fill", "Fill", 60, 0...100, "How much the lights are filled in"),
            .px("weight", "Chalk Width", 7, 2...30, "A sharp edge or a worn piece of chalk", slider: 2.5...18),
            .percent("color", "Colored Chalk", 70, 0...100, "White chalk only, or the picture's colors"),
            .percent("dust", "Dust", 50, 0...100, "Smears of chalk that was wiped off before"),
            .percent("shake", "Shake", 15, 0...100, "The lines tremble, redrawn eight times a second"),
            .color("board", "Board", "#24342D", "Make it clear to keep only the chalk"),
        ],
        presets: [
            EffectPreset("White Lines", ["fill": 0, "color": 0, "lines": 100]),
            EffectPreset("Blackboard", ["color": 0, "fill": 60, "board": "#1D1F22", "dust": 65]),
            EffectPreset("Rainbow Chalk", ["weight": 9, "fill": 75, "color": 100, "dust": 30]),
            EffectPreset("Lively", ["shake": 70, "weight": 7]),
        ],
        passes: PaintKit.study { $0["weight"] * 0.8 + 6 } + [.blur(scale: 0.5, input: -1) { $0["weight"] * 0.8 + 2 }, .run("draw")],
        animated: true, still: { $0["shake"] == 0 },
        shader: PaintKit.flow + PaintKit.strokes + PaintKit.paper + PaintKit.lines + PaintKit.shaky + """
        float4 field(FX fx, P p) { return drawnField(fx, doubleAngle(-0.75 + 0.5 * (vnoise(fx.pos / fx.px / 300.0) - 0.5)), 0.45, true); }
        float4 edges(FX fx, P p) { return across(fx, fx.srcT, p.weight * 0.8, true); }
        // How much chalk goes where: on the lights, and on bright colors when there is colored chalk.
        static float lit(float light, float4 c, float color) { float3 v = plain(c); return c.a * pow(max(0.0, light + 0.55 * color * (max3(v.r, v.g, v.b) - min3(v.r, v.g, v.b)) - 0.14) / 0.82, 1.2); }
        struct Sides {
          texture2d<float> field, colors; float2 origin, uvPerPixel, was; float amount, color; float4 sum;
          bool wants(float3 rnd) const thread { return true; }
          void hit(float2 at, float2 uv, float3 rnd) thread {
            if (all(at == was)) return;
            was = at;
            float4 c = colors.sample(smpClamp, origin + at * uvPerPixel);
            float need = lit(field.sample(smpClamp, origin + at * uvPerPixel).w, c, color) * amount;
            float press = smoothstep(rnd.z - 0.08, rnd.z + 0.08, need * 1.1 - 0.06) * max(0.6, need) * (0.5 + vnoise(float2(uv.y * 3.0 + rnd.z * 70.0, uv.x * 1.2)));
            sum += float4(plain(c), 1.0) * press * (1.0 - smoothstep(0.75, 1.0, abs(uv.y))) * smoothstep(-1.0, -0.85, uv.x) * (1.0 - smoothstep(0.4, 1.0, uv.x));
          }
        };
        // Chalk only comes in light colors.
        static float3 stick(float3 c, float color) {
          float3 lab = rgb2oklab(c); float chroma = length(lab.yz);
          lab.yz *= min(0.15, 0.03 + 1.2 * chroma) / max(chroma, 1e-3) * smoothstep(0.004, 0.03, chroma);
          return mix(float3(0.94, 0.94, 0.90), clamp(oklab2rgb(float3(mix(0.80, 0.95, lab.x), lab.yz)), 0.0, 1.0), color);
        }
        float4 draw(FX fx, P p) {
          float2 q = fx.pos / fx.px, shaken = tremble(fx, p.shake);
          FX at = fx; at.pos += shaken;
          float w = max(p.weight * 2.0, 2.5), reach = w * 3.0;
          Sides s;
          s.field = fx.passT[3]; s.colors = fx.passT[6]; s.origin = fx.padO; s.uvPerPixel = fx.padS / fx.size; s.was = -1e6; s.sum = 0.0; s.amount = p.fill; s.color = p.color;
          walk(at, 3, w, reach, 1.0, s);
          float2 off = shaken + hand(q, 1.0) * 5.0 * fx.px; float4 t = fx.pass(5, fx.uv + off / fx.size), own = fx.pass(6, fx.uv + off / fx.size);
          float line = smoothstep(mix(0.05, 0.003, p.lines), mix(0.14, 0.026, p.lines), t.y) * smoothstep(0.0, 0.2, p.lines) * (0.5 + 1.0 * vnoise(q / 45.0));
          // A board has a finer grain than paper, and chalk slips over it.
          float high = 0.65 * tooth(q, fx.px) + 0.35 * tooth(q * 1.7 + 50.0, fx.px);
          float fill = grip(s.sum.w * 0.5 + 0.55 * p.fill * lit(fx.pass(3, fx.uv + off / fx.size).w, own, p.color), high, 1.0), k = 1.0 - exp(-fill - grip(1.7 * line, high + 0.08, 0.9));
          float3 color = stick(mix(plain(own), s.sum.rgb / max(s.sum.w, 1e-4), smoothstep(0.0, 0.5, s.sum.w) * (1.0 - line)), p.color);
          // Wide, soft smears of a wiped board, and dust that fell off the lines.
          float2 m = turn(q, 0.3); m.y += 160.0 * vnoise(m / 600.0);
          float swept = fbm(float2(m.x / 600.0, m.y / 26.0) + 3.0, 4), cloud = fbm(q / 300.0 + 7.0, 4);
          float dust = p.dust * 0.42 * smoothstep(0.30, 0.95, cloud * 0.65 + swept * 0.35) * (0.7 + 0.6 * high);
          float a = fx.src(fx.uv + shaken / fx.size).a;
          float3 board = mix(p.board.rgb * (0.92 + 0.16 * high), float3(0.80, 0.83, 0.80), dust);
          float4 c = float4(board, 1.0) * p.board.a;
          return over(premul(color, k * 0.93), c) * a;
        }
        """)

    static let pastel = EffectDef(
        "pastel", "Pastel", .paint,
        about: "Soft, powdery strokes of pastel on rough colored paper, laid over each other in broken color. Glowing and gentle.",
        tags: ["chalk", "crayon", "soft", "drawing", "impressionist", "powder", "colored paper"],
        params: [
            .px("size", "Stroke Width", 14, 3...80, "How broad the strokes are", slider: 5...50),
            .percent("detail", "Detail", 60, 0...100, "How closely the strokes keep to the picture"),
            .percent("variety", "Broken Color", 50, 0...100, "Neighboring strokes of different hues that mix in the eye"),
            .percent("blend", "Blend", 35, 0...100, "Rubbed with a finger, under the strokes"),
            .percent("grain", "Paper Shows", 55, 0...100, "How much of the paper's grain stays free"),
            .percent("follow", "Follow Shapes", 65, 0...100, "Strokes run along the shapes, or all one way"),
            .color("paper", "Paper", "#6B6470", "The colored paper; make it clear to keep only the pastel"),
            .seed(),
        ],
        presets: [
            EffectPreset("On Black", ["size": 16, "grain": 75, "variety": 60, "blend": 15, "paper": "#121216"]),
            EffectPreset("Soft Bloom", ["size": 26, "detail": 45, "blend": 90, "grain": 35, "variety": 35, "paper": "#E8DCCB"]),
            EffectPreset("Bold Strokes", ["size": 38, "detail": 50, "variety": 85, "blend": 20, "paper": "#3D3550"]),
            EffectPreset("Fine Portrait", ["size": 8, "detail": 85, "variety": 30, "blend": 55, "grain": 40, "paper": "#8C7F73"]),
        ],
        passes: [
            .run("tensor", scale: 0.5),
            .blur(scale: 0.5) { $0["size"] * 0.5 + 6 },
            .blur(scale: 0.5, input: -1) { $0["size"] * (0.5 - $0["detail"] * 0.004) + 1 },
            .run("field", scale: 0.5),
            .run("draw"),
        ],
        shader: PaintKit.flow + PaintKit.strokes + PaintKit.paper + """
        float4 tensor(FX fx, P p) { return tensorAt(fx, fx.uv, 1.5); }
        float4 field(FX fx, P p) {
          float3 t = fx.pass(1, fx.uv).xyz;
          return flowField(t, t, doubleAngle(-0.85 + 0.7 * (vnoise(fx.pos / fx.px / 280.0 + float(p.seed)) - 0.5)), p.follow);
        }
        struct Stroke { float z; float2 uv; float2 at; float3 rnd; };
        struct Pile {
          Stroke a, b; texture2d<float> colors; float2 origin, uvPerPixel; float3 here; float lift, exact, gaps;
          bool wants(float3 rnd) const thread { return rnd.z + lift > b.z - 0.4 && fract(rnd.z * 37.7) > gaps; }
          void hit(float2 at, float2 uv, float3 rnd) thread {
            if (all(at == a.at) || all(at == b.at)) return;
            float4 c = colors.sample(smpClamp, origin + at * uvPerPixel);
            if (c.a < 0.3) return;
            float end_ = 0.75 + 0.25 * vnoise(float2(uv.y * 3.0, rnd.z * 91.0));
            if (abs(uv.x) > end_) return;
            // Light strokes come last.
            Stroke s = { rnd.z + lift + 0.4 * luma(c.rgb) - exact * length(plain(c) - here) - 0.6 * smoothstep(0.7, 1.0, abs(uv.y)), uv, at, rnd };
            if (s.z > a.z) { b = a; a = s; } else if (s.z > b.z) b = s;
          }
        };
        // One stroke over what is there: powder on the high spots of the paper, more in the middle of the stroke.
        static float4 lay(FX fx, Stroke s, float4 under, float high, float grain, float variety) {
          if (s.z < -8.0) return under;
          float3 lab = rgb2oklab(plain(fx.pass(2, s.at / fx.size))), r = fract(s.rnd * float3(31.7, 57.1, 83.3));
          lab.yz = turn(lab.yz, (r.x - 0.5) * 1.6 * variety) * (1.12 + 0.6 * (r.y - 0.3) * variety) + (r.yz - 0.5) * 0.11 * variety;
          lab.x = lab.x * (1.0 + (r.z - 0.42) * 0.34 * variety) + 0.03;
          float press = 0.55 + 0.8 * vnoise(float2(s.uv.y * 2.2 + r.x * 40.0, s.uv.x * 1.6 + r.y * 9.0)) - 0.8 * pow(abs(s.uv.y), 3.0) - 0.35 * smoothstep(0.1, 1.0, s.uv.x);
          float need = mix(-0.25, 1.02 - 0.6 * press, grain), k = smoothstep(need - 0.17, need + 0.17, high) * smoothstep(-0.25, 0.1, press) * 0.94;
          return over(premul(clamp(oklab2rgb(lab), 0.0, 1.0), k), under);
        }
        float4 draw(FX fx, P p) {
          float2 q = fx.pos / fx.px;
          float4 own = fx.pass(2, fx.uv);
          Pile k;
          k.a = { -9.0, float2(0), float2(0), float3(0) }; k.b = k.a;
          k.colors = fx.passT[2]; k.origin = fx.padO; k.uvPerPixel = fx.padS / fx.size; k.here = plain(own); k.exact = 1.0 + 3.0 * p.detail;
          // Rough paper is left free between some strokes.
          k.gaps = 0.75 * p.grain * p.grain;
          float w = max(p.size, 2.5), layer = float(p.seed) * 3.0;
          k.lift = 0.0; walk(fx, 3, w, w * 2.8, layer, k);
          // Narrower ones where they fit better.
          k.lift = -0.35; k.exact += 1.0; walk(fx, 3, max(w * 0.5, 2.0), w * 2.0, layer + 1.0, k);
          float high = tooth(q * 1.25, fx.px);
          float4 c = float4(p.paper.rgb * (0.93 + 0.14 * high), 1.0) * p.paper.a;
          c = over(premul(plain(own), own.a * p.blend * (0.55 + 0.45 * high) * (0.7 + 0.6 * vnoise(q / 70.0))), c);
          c = lay(fx, k.b, c, high, p.grain, p.variety);
          c = lay(fx, k.a, c, mix(high, tooth(q * 1.25 + 9.0, fx.px), 0.5), p.grain, p.variety);
          float2 off = hand(q, 3.0) * 3.0 * fx.unit();
          return c * fx.src(fx.uv + off).a;
        }
        """)
}
