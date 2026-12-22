import VFXCore

/// Frames that turn the picture into something printed on paper.
enum PaperEffects {
    /// Metal that they share.
    static let paper = FrameEffects.frames + """
    static float rumple(float2 q) { return vnoise(q) - 0.5; }
    // Fine, uneven grain around 0; q in pixels. In small pictures it fades instead of turning into noise.
    static float grain(FX fx, float2 q) { q /= fx.px; return rumple(q * 0.7) * 0.5 * smoothstep(0.2, 0.9, fx.px) + rumple(q * 0.23 + 7.0) * 0.5 * smoothstep(0.05, 0.4, fx.px); }
    // A photo or video, not a title or cutout: it is solid in all four corners.
    static bool solid(FX fx) { return min(min(fx.src(float2(0.01)).a, fx.src(float2(0.99)).a), min(fx.src(float2(0.01, 0.99)).a, fx.src(float2(0.99, 0.01)).a)) > 0.5; }
    // A soft shadow by the distance to the edge of what throws it: half as dark right at the edge.
    static float fall(float d, float soft) { return 1.0 / (1.0 + exp(clamp(2.0 * d / soft, -20.0, 20.0))); }
    // A sheet of plain paper or card.
    static float3 sheet(FX fx, float2 q, float3 color) { return color * (1.0 + 0.045 * grain(fx, q) + 0.05 * (fbm(q / fx.px / 210.0, 3) - 0.5)); }
    """

    static let instantPhoto = EffectDef(
        "instantPhoto", "Instant Photo", .frame,
        about: "Turns the picture into an instant photo: a white card with a square window, faded colors, a gloss and your handwriting below.",
        tags: ["instant camera", "white frame", "card", "memory", "caption", "vintage", "scrapbook", "snapshot", "90s", "handwriting"],
        params: [
            .text("caption", "Caption", "best summer ever", "Written on the white strip below"),
            .percent("size", "Size", 88, 5...200, "Height of the card in the frame"),
            .angle("tilt", "Tilt", -4, "How crooked it lies"),
            .percent("fade", "Faded Colors", 45, 0...100, "Milky blacks and a warm cast"),
            .percent("gloss", "Gloss", 45, 0...100, "Light on the shiny surface"),
            .spot("focus", "Show", 58, 50, "The part of the picture that is in the window"),
            .choice("back", "Background", "blur", [("blur", "Blurred Picture"), ("clear", "Clear")], "Clear shows the clip below"),
            .color("card", "Card", "#F7F4EC", "The color of the card around the photo"), .color("ink", "Ink", "#2B2A33", "The color of the handwriting"),
        ],
        presets: [
            EffectPreset("Straight and Clean", ["tilt": 0, "fade": 0, "gloss": 15]),
            EffectPreset("Found in a Drawer", ["fade": 100, "card": "#E9DFC6", "tilt": 7, "gloss": 25, "caption": "1984"]),
            EffectPreset("Black Card", ["card": "#17171A", "ink": "#F2EFE6", "fade": 20, "tilt": 3]), EffectPreset("Loose", ["back": "clear", "size": 78, "tilt": -9]),
        ],
        passes: [.blur(scale: 0.125, input: -1) { _ in 60 }, .run("effect")],
        assets: [.lines { p, _ in
            let caption = p.text("caption"), size: Double = min(84, 1480 / Double(max(caption.count, 1))) // long ones are written smaller
            return [.init(caption, at: Vec2(50, 50), anchor: Vec2(0.5, 0.5), size: size, color: .white, font: "Bradley Hand", weight: 700)]
        }],
        margin: { _ in 90 },
        shader: paper + """
        float4 effect(FX fx, P p) {
          float H = min(fx.size.y, fx.size.x * 1.19) * p.size; float2 q = turn(fx.pos - fx.size * 0.5, -p.tilt), half_ = float2(0.411, 0.5) * H;
          float d = card(q, half_, 0.012 * H, 0.0), side = 0.045 * H; float2 win = float2(half_.x - side), at = q - float2(0.0, -half_.y + side + win.y); // the square window
          float inside = card(at, win, 0.006 * H, 0.0);

          // Paper with a fine grain, a bit brighter where the light comes from.
          float3 paper = sheet(fx, q, p.card.rgb) * (0.985 - 0.035 * (q.x + q.y) / H);
          paper *= 1.0 - 0.10 * smoothstep(0.006 * H, 0.0, abs(d + 0.003 * H)); // its edge
          float4 ink = fx.aux(0, 0.5 + (q - float2(0.0, half_.y - 0.105 * H)) / fx.size * (1000.0 * fx.px / H)); // the writing grows with the card
          paper = mix(paper, p.ink.rgb, ink.a * p.ink.a * (0.86 + 0.14 * vnoise(q / fx.px * 0.35)));

          // The picture: cut to a square, faded, darker towards its border.
          float2 most = fx.size - min(fx.size.x, fx.size.y), from = p.focus * fx.size - fx.size * 0.5; from = clamp(from, -most * 0.5, most * 0.5);
          float k = min(fx.size.x, fx.size.y) / (win.x * 2.0); float2 uv = (from + at * k) / fx.size + 0.5, e = float2(k * 0.25) / fx.size;
          float3 v = plain((fx.src(uv + e, 1) + fx.src(uv - e, 1) + fx.src(uv + float2(e.x, -e.y), 1) + fx.src(uv + float2(-e.x, e.y), 1)) * 0.25);
          float3 old = saturateColor(v, 0.78) * float3(0.86, 0.80, 0.70) + float3(0.13, 0.115, 0.125); old = mix(old, old * old * (3.0 - 2.0 * old), 0.35);
          v = mix(v, old, p.fade); v *= 1.0 - (0.10 + 0.22 * p.fade) * smoothstep(0.75, 1.5, length(at / win));
          // Gloss: a soft window light that crosses the surface.
          float ray = (at.x * 0.62 + at.y * 0.78) / win.x, wide = smoothstep(-1.02, -0.55, ray) * smoothstep(-0.12, -0.42, ray);
          float slim = smoothstep(-0.02, 0.01, ray) * smoothstep(0.14, 0.05, ray); v += (1.0 - v) * (wide * 0.30 + slim * 0.10) * p.gloss;
          v *= 1.0 - 0.45 * smoothstep(-0.02 * H, 0.0, inside) * smoothstep(0.0, -0.9, (at.x + at.y) / win.x); // sunk into the card
          float3 c = mix(paper, v, cover(inside));

          float2 low = q - turn(float2(0.012, 0.028) * H, -p.tilt); float sd = card(low, half_, 0.03 * H, 0.0), shadow = 0.72 * fall(sd, 0.03 * H);
          float4 back = p.back == 0 && !fx.margin ? float4(plain(fx.pass(0, fx.uv)) * 0.62, 1.0) : float4(0.0);
          back = over(float4(0.0, 0.0, 0.0, shadow), back);
          return over(float4(c, 1.0) * cover(d), back);
        }
        """)

    static let tornPaper = EffectDef(
        "tornPaper", "Torn Paper", .frame,
        about: "The picture is torn out of a magazine: a rough white paper edge with fibers and a shadow, around cutouts and whole pictures alike.",
        tags: ["ripped", "collage", "cutout", "scrapbook", "stop motion", "sticker", "magazine", "edge", "paper", "rip"],
        params: [
            .px("width", "Edge Width", 24, 0...300, "How much bare paper shows", slider: 0...100),
            .percent("rough", "Roughness", 60, 0...200, "How wild the tear is"),
            .color("color", "Paper", "#FBF9F3", "White for magazines, yellowish for old newspapers"),
            .percent("shadow", "Shadow", 65, 0...100, "Lifts the paper off what is below"),
            .percent("print", "Printed Look", 35, 0...100, "Paper grain and slightly faded ink on the picture"),
            .number("rate", "Stop Motion", 5, 0...30, .times, "Torn anew this often each second; 0 stands still", slider: 0...12),
            .px("inset", "Inset", 27, 0...2000, "How far inside the frame the paper ends, for pictures that fill it", slider: 0...200),
            .color("back", "Background", "#C9A77C", "Behind pictures that fill the frame. Clear shows the clip below"),
        ],
        presets: [
            EffectPreset("Still and Neat", ["rate": 0, "rough": 30, "width": 14]), EffectPreset("Wild Collage", ["width": 46, "rough": 130, "rate": 8, "print": 80, "back": "#E5484D"]),
            EffectPreset("Black Paper", ["color": "#1B1A1D", "back": "#D9D4C7", "print": 20]),
            EffectPreset("Old Newspaper", ["color": "#E6D8B5", "print": 100, "rate": 0, "back": "#4A4038"]),
        ],
        passes: [.run("edges"), .run("flood", times: { FrameEffects.doublings($0["width"] * 1.5 + 90) + 1 }), .run("effect")],
        animated: true, still: { $0["rate"] == 0 },
        margin: { $0["width"] * 1.5 + $0["rough"] * 0.25 + 60 },
        shader: paper + FrameEffects.distances + """
        float4 edges(FX fx, P p) { return edgeStep(fx); }
        float4 flood(FX fx, P p) { return askAround(fx, p.width * 1.5 + 90.0 * fx.px); }
        // Distances to the end of the print (x) and to the end of the paper (y), below 0 inside. fine 0 leaves out the fibers, for the shadow.
        static float2 tear(FX fx, P p, float2 uv, bool whole, float fine) {
          float2 pos = uv * fx.size, n; float d;
          if (whole) { // a rectangle inside the frame
            float2 q = pos - fx.size * 0.5, o = abs(q) - max(fx.size * 0.5 - p.inset - p.width * 0.72, 2.0); d = min(max(o.x, o.y), 0.0) + length(max(o, 0.0));
            n = (o.x > 0.0 && o.y > 0.0 ? normalize(o) : (o.x > o.y ? float2(1.0, 0.0) : float2(0.0, 1.0))) * sign(q);
          } else {
            float4 way = fx.pass(1, (floor(pos) + 0.5) / fx.size); // exactly one pixel's answer: two opposite ones would cancel out
            float2 s = way.a > 0.5 ? way.xy : float2(4000.0); d = min(length(s), 4000.0) * (fx.src(uv).a >= 0.5 ? -1.0 : 1.0); n = length(s) > 0.01 ? normalize(s) : float2(1.0, 0.0);
          }
          float2 q = pos / fx.px + floor(fx.time * p.rate) * float2(37.7, 91.3) + fx.seed * 100.0;
          float big = rumple(q / max(85.0, p.width / fx.px * 2.6)), mid = rumple(q / 23.0 + 40.0), small = rumple(q / 6.5 + 80.0) * fine;
          // Single fibers stand out across the edge.
          float along = dot(pos / fx.px, float2(-n.y, n.x)), hair = pow(vnoise(float2(along * 0.5, d / fx.px * 0.05 + floor(fx.time * p.rate) * 3.1)), 5.0) * fine;
          float paper_ = d - p.width * clamp(0.72 + 1.1 * big, 0.06, 1.5) - p.rough * fx.px * (9.0 * mid + 3.6 * small + 9.0 * hair);
          // A whole picture tears unevenly too; around a cutout the print keeps its shape.
          if (whole) return float2(d + p.rough * fx.px * (16.0 * rumple(q / 52.0 + 120.0) + 6.0 * rumple(q / 15.0 + 160.0) + 3.0 * small), paper_);
          return float2(d + fx.px * (0.8 + p.rough * 2.0 * max(small + 0.2, 0.0)), max(paper_, d - p.width * 1.5 - 60.0 * fx.px));
        }
        float4 effect(FX fx, P p) {
          bool whole = !fx.margin && solid(fx);
          float2 t = tear(fx, p, fx.uv, whole, 1.0), q = fx.pos; float4 c = fx.src();
          // The bare edge is fluffy: a relief in the light from the top left, darker where the print ends.
          float2 f = q / fx.px / 3.1 + floor(fx.time * p.rate) * 11.0; float relief = fbm(f, 4) - fbm(f + 0.4, 4);
          float deep = clamp(-t.y / max(t.x - t.y, 1.0), 0.0, 1.0); // 0 at the paper's end, 1 at the print
          float3 bare = p.color.rgb * (0.985 + 0.30 * relief + 0.05 * grain(fx, q) - 0.10 * deep * deep - 0.05 * (1.0 - smoothstep(0.0, 0.25, deep)));
          float3 v = plain(c); v = mix(v, saturateColor(v, 0.88) * (float3(0.90) + 0.06 * p.color.rgb) + 0.035 * p.color.rgb, p.print);
          v *= 1.0 + p.print * (0.30 * grain(fx, q) + 0.10 * (fbm(q / fx.px / 60.0, 3) - 0.5));
          float ink = cover(t.x) * c.a, sheet_ = max(cover(t.y), ink);
          float4 out_ = float4(mix(bare, v, ink), 1.0) * sheet_;
          float s = tear(fx, p, fx.uv - float2(5.0, 10.0) * fx.unit(), whole, 0.0).y;
          out_ = over(out_, float4(0.0, 0.0, 0.0, p.shadow * fall(s, 13.0 * fx.px)));
          return whole ? over(out_, tint(float4(sheet(fx, q, p.back.rgb), p.back.a), 1.0)) : out_;
        }
        """)

    static let tapedPhoto = EffectDef(
        "tapedPhoto", "Taped Photo", .frame,
        about: "A paper print with a white border, held by strips of tape and lying a little askew, as in a scrapbook or on a mood board.",
        tags: ["scrapbook", "tape", "washi", "print", "collage", "mood board", "memory", "journal", "sticky"],
        params: [
            .angle("tilt", "Tilt", -3, "How crooked it hangs"),
            .percent("size", "Size", 79, 5...200, "How large the print is in the frame"),
            .px("border", "Border", 24, 0...600, "White paper around the picture", slider: 0...100),
            .choice("tape", "Tape", "corners", [("corners", "Four Corners"), ("two", "Two Corners"), ("top", "Top"), ("none", "None")], "Where it is stuck down"),
            .color("color", "Tape Color", "#F3DFA2D0", "Clear colors let the photo shine through"),
            .choice("pattern", "Pattern", "plain", [("plain", "Plain"), ("stripes", "Stripes"), ("dots", "Dots"), ("grid", "Grid")], "Printed on the tape"),
            .percent("lift", "Lifted Corners", 60, 0...100, "The lower corners come off the page and throw a wider shadow"),
            .color("back", "Background", "#B9AC9A", "Clear shows the clip below"),
        ],
        presets: [
            EffectPreset("Cute Stripes", ["tape": "top", "pattern": "stripes", "color": "#FF9EC4E0", "tilt": 2.5, "back": "#CFE8E4"]),
            EffectPreset("Studio Wall", ["tape": "two", "color": "#17171AF2", "border": 0, "tilt": 0, "back": "#E7E5E1", "lift": 30]),
            EffectPreset("Dotted Journal", ["pattern": "dots", "color": "#8FC7F0E0", "tape": "two", "tilt": 4, "back": "#F2E6CF"]),
            EffectPreset("Loose", ["tape": "none", "tilt": -7, "size": 74, "lift": 100, "back": "#3A3431"]),
        ],
        margin: { _ in 110 },
        shader: paper + """
        // A strip of tape around its own middle: rgb and alpha, ready to lay over.
        static float4 strip_(FX fx, P p, float2 q, float2 half_, float odd) {
          float zig = abs(fract(q.y / fx.px / 7.0 + odd) - 0.5) * 7.0 * fx.px, d = max(abs(q.x) - half_.x + zig, abs(q.y) - half_.y), in_ = cover(d); // cut with a toothed blade
          float2 r = q / fx.px; float3 c = p.color.rgb; float ink = 0.0;
          if (p.pattern == 1) ink = smoothstep(-0.12, 0.12, sin((r.x + r.y) * 0.30));
          if (p.pattern == 2) { float2 g = fract(float2(r.x / 17.0 + 0.5 * floor(r.y / 13.0 + 0.5), r.y / 13.0 + 0.5)) - 0.5; ink = smoothstep(4.6, 3.6, length(g * float2(17.0, 13.0))); }
          if (p.pattern == 3) ink = max(smoothstep(1.3, 0.5, abs(fract(r.x / 14.0) - 0.5) * 14.0), smoothstep(1.3, 0.5, abs(fract(r.y / 14.0 + 0.5) - 0.5) * 14.0));
          c = mix(c, luma(c) > 0.72 ? c * float3(0.70, 0.62, 0.58) : mix(c, float3(1.0), 0.72), ink); // darker on light tape, lighter on dark tape
          // Fibers along the strip, a few wrinkles across it, a bright upper edge.
          float fiber = vnoise(float2(r.x * 0.045 + odd * 30.0, r.y * 0.75)) - 0.5, wrinkle = vnoise(float2(r.x * 0.16 + r.y * 0.05 + odd * 50.0, 2.0)) - 0.5;
          c *= 1.0 + 0.10 * fiber + 0.10 * wrinkle; c += 0.10 * smoothstep(3.0, 0.0, abs(q.y + half_.y - 1.5 * fx.px) / fx.px);
          c *= 1.0 - 0.10 * smoothstep(4.0, 0.0, (half_.y - q.y) / fx.px);
          float a = p.color.a * (0.94 + 0.12 * fiber); float shade = 0.22 * exp(-max(d - 1.0, 0.0) / (3.5 * fx.px)) * (1.0 - in_);
          return over(premul(clamp(c, 0.0, 1.0), clamp(a, 0.0, 1.0) * in_), float4(0.0, 0.0, 0.0, shade));
        }
        float4 effect(FX fx, P p) {
          float2 q = turn(fx.pos - fx.size * 0.5, -p.tilt), half_ = fx.size * 0.5 * p.size, win = max(half_ - p.border, 2.0); float u = fx.px;
          float d = card(q, half_, 2.0 * u, 0.0), in_ = card(q, win, 0.0, 0.0);
          float zoom = max(win.x / fx.size.x, win.y / fx.size.y) * 2.0; float2 uv = q / zoom / fx.size + 0.5, e = 0.25 / zoom / fx.size;
          float4 c = (fx.src(uv + e, 1) + fx.src(uv - e, 1) + fx.src(uv + float2(e.x, -e.y), 1) + fx.src(uv + float2(-e.x, e.y), 1)) * 0.25;
          // Paper all around; the print has a hint of its grain and shines a little at the top left.
          float2 l = q / half_; float3 white = sheet(fx, q, float3(0.975, 0.965, 0.94)); c = over(c, float4(white, 1.0));
          c.rgb *= 1.0 + 0.05 * grain(fx, q); c.rgb += (1.0 - c.rgb) * 0.09 * smoothstep(0.3, -1.6, l.x + l.y);
          float3 v = mix(white, c.rgb, cover(in_)); v *= 1.0 - 0.16 * p.lift * smoothstep(0.55, 1.05, l.y) * smoothstep(0.35, 1.0, abs(l.x)); // lifted corners turn away from the light
          v *= 1.0 - 0.12 * smoothstep(1.6 * u, 0.0, abs(d + 0.8 * u));
          // The shadow is wider where the corners stand off.
          float up = p.lift * min(l.x * l.x, 1.1) * smoothstep(-0.2, 1.0, l.y); float2 low = q - turn(float2(5.0, 9.0) * u, -p.tilt) - float2(0.0, 26.0 * u * up);
          float sd = card(low, half_ - float2(4.0, 2.0) * u, 6.0 * u, 0.0), shadow = 0.62 * fall(sd, (10.0 + 22.0 * up) * u);
          float4 back = fx.margin ? float4(0.0) : tint(float4(sheet(fx, fx.pos, p.back.rgb), p.back.a), 1.0);
          back = over(float4(0.0, 0.0, 0.0, shadow), back);
          float4 out_ = over(float4(v, 1.0) * cover(d), back);
          if (p.tape < 3) {
            float2 long_ = float2(96.0, 27.0) * u;
            for (int i = 0; i < (p.tape == 0 ? 4 : (p.tape == 1 ? 2 : 1)); i++) {
              // Corners in the order top left, bottom right, top right, bottom left; every strip a bit different.
              float odd = hash11(float(i) * 7.3 + fx.seed * 50.0 + 1.0); float2 corner = float2(i == 0 || i == 3 ? -1.0 : 1.0, i == 0 || i == 2 ? -1.0 : 1.0);
              float2 at = corner * (half_ - 12.0 * u); float a = (corner.x * corner.y > 0.0 ? -PI : PI) * 0.25 + (odd - 0.5) * 0.24;
              if (p.tape == 2) { at = float2(0.0, -half_.y - 4.0 * u); a = 0.035; } // one in the middle of the top
              out_ = over(strip_(fx, p, turn(q - at, -a), long_ * float2(0.92 + 0.2 * odd, 1.0), odd), out_);
            }
          }
          return out_;
        }
        """)

    static let page = EffectDef(
        "page", "Folded Poster", .frame,
        about: "The picture is a printed poster that was folded and opened again: creases, worn ink, soft light and slightly curled corners.",
        tags: ["poster", "fold", "crease", "paper", "texture", "wrinkle", "vintage", "print", "map", "flyer", "worn"],
        params: [
            .percent("depth", "Creases", 60, 0...200, "How deep the folds are"),
            .integer("columns", "Panels Across", 4, 1...12, "How often it was folded from side to side"),
            .integer("rows", "Panels Down", 2, 1...12, "How often it was folded from top to bottom"),
            .percent("wear", "Worn Ink", 45, 0...100, "The print breaks along the folds and at the edges"),
            .percent("grain", "Paper Grain", 45, 0...200, "Roughness of the paper in the print"),
            .angle("light", "Light From", -125, "0 is right, -90 is above"),
            .percent("curl", "Curled Corners", 45, 0...100, "Corners that come off the wall and throw a shadow"),
            .percent("size", "Size", 91, 10...100, "Below 100 it hangs on a wall"),
            .color("back", "Wall", "#B8B4AE", "Clear shows the clip below"),
        ],
        presets: [
            EffectPreset("Full Frame", ["size": 100, "curl": 0]), EffectPreset("Old Map", ["columns": 6, "rows": 4, "wear": 85, "depth": 100, "grain": 110, "back": "#5B4A3A"]),
            EffectPreset("Folded Once", ["columns": 2, "rows": 1, "wear": 10, "curl": 20, "depth": 45]),
            EffectPreset("Out of the Tube", ["columns": 1, "rows": 1, "curl": 100, "wear": 0, "size": 84, "back": "#D8CFC4"]),
        ],
        margin: { _ in 80 },
        shader: paper + """
        // How far a corner has come off the wall, 0…1, and the way out to it.
        static float3 lifted(float2 q, float2 half_, float R, float curl) {
          float2 s = float2(q.x < 0.0 ? -1.0 : 1.0, q.y < 0.0 ? -1.0 : 1.0), o = (abs(q) - half_) * 0.7071;
          float k = s.x > 0.0 ? (s.y > 0.0 ? 1.0 : 0.72) : (s.y > 0.0 ? 0.62 : 0.4); // the lower right one most
          float r = R * k * curl; return float3(r > 1.0 ? max(1.0 + (o.x + o.y) / r, 0.0) * k * curl : 0.0, s * 0.7071);
        }
        // No fold is as straight as a ruler.
        static float waver(float x) { return rumple(x / 42.0) * 3.2 + rumple(x / 9.0 + 30.0) * 1.1; }
        static float2 waver(float2 q, float u) { return q + float2(waver(q.y / u), waver(q.x / u + 4000.0)) * u; }
        // The height of the sheet in reference pixels: folds go up and down in turn, panels are never quite flat.
        static float height_(FX fx, P p, float2 q, float2 half_) {
          float2 n = float2(p.columns, p.rows), g = (waver(q, fx.px) / half_ * 0.5 + 0.5) * n, i = clamp(floor(g), 0.0, n - 1.0), near = clamp(round(g), 1.0, max(n - 1.0, 1.0));
          float2 d = abs(g - near) * half_ * 2.0 / n / fx.px + (1.0 - step(1.5, n)) * 1e4; float up = fmod(near.x + i.y, 2.0) * 2.0 - 1.0, over_ = fmod(near.y + i.x, 2.0) * 2.0 - 1.0;
          float2 mid = smoothstep(1.0, 0.0, d / (half_ / n / fx.px)); up *= mid.x; over_ *= mid.y; // halfway to the next fold it is flat again
          float sharp = 1.6 * smoothstep(0.1, 0.7, fx.px);
          // Where two folds cross, the sheet is pressed flat.
          float2 ridge = (11.0 * exp(-d / 34.0) + sharp * exp(-d / 3.0)) * (1.0 - exp(-d.yx / 22.0)), r = q / fx.px;
          return p.depth * (up * ridge.x + over_ * ridge.y + 9.0 * rumple(r / 190.0) + 1.6 * rumple(r / 37.0));
        }
        float4 effect(FX fx, P p) {
          float2 half_ = fx.size * 0.5 * (fx.margin ? 1.0 : p.size), q = fx.pos - fx.size * 0.5; float u = fx.px, R = 300.0 * u; bool wall = !fx.margin && p.size < 0.999;
          float2 light = float2(cos(p.light), sin(p.light)); float curl = fx.margin || wall ? p.curl : p.curl * 0.6;
          // Seen from the front, a corner that bends towards us moves inwards.
          float3 up = lifted(q, half_, R, curl); float2 at = q + up.yz * up.x * up.x * 34.0 * u;
          float2 n = float2(p.columns, p.rows), g = (waver(at, u) / half_ * 0.5 + 0.5) * n, lean = hash22(clamp(floor(g), 0.0, n - 1.0) + 11.0) - 0.5; // every panel leans its own way
          float h = height_(fx, p, at, half_); float2 slope = float2(height_(fx, p, at + float2(u, 0.0), half_), height_(fx, p, at + float2(0.0, u), half_)) - h + lean * 0.16 * p.depth;
          float2 uv = at / half_ * 0.5 + 0.5; float4 c = fx.src(uv - slope * 2.2 * u / fx.size, 1);
          float3 v = plain(c); float2 r = at / u;
          // Ink: matt, with the paper's grain in it.
          v = mix(v, v * 0.94 + 0.045, min(p.grain, 1.0)); v *= 1.0 + p.grain * (0.16 * grain(fx, at) + 0.07 * (fbm(r / 70.0, 3) - 0.5));
          // Where it was folded the ink has come off, most of all where folds cross.
          float2 d = abs(g - clamp(round(g), 1.0, max(n - 1.0, 1.0))) * half_ * 2.0 / n / u + (1.0 - step(1.5, n)) * 1e4;
          float rough = vnoise(r * 0.33) * 0.6 + vnoise(r * 0.11 + 5.0) * 0.4, line = min(d.x, d.y), cross_ = length(d), rim = -max(abs(at.x) - half_.x, abs(at.y) - half_.y) / u;
          float thick = p.wear * (1.0 + 4.2 * rough * rough), here = smoothstep(0.86 - 0.62 * p.wear, 1.0 - 0.5 * p.wear, rough + 0.22);
          float bare = clamp((thick - line) * u + 0.5, 0.0, 1.0) * min(thick * u * 2.0, 1.0) * here;
          bare = max(bare, smoothstep(0.0, 3.0, p.wear * 15.0 * rough - cross_)); bare = max(bare, 0.9 * clamp((p.wear * 7.0 * rough * rough - rim) * u, 0.0, 1.0));
          v = mix(v, sheet(fx, at, float3(0.93, 0.915, 0.885)), clamp(bare, 0.0, 1.0) * 0.9);
          // Light: the slopes of the sheet, its curled corners, and a soft lamp.
          float shade = -dot(slope, light) * 0.72 - dot(up.yz, light) * up.x * 0.30; v = v * (1.0 + shade) + max(shade, 0.0) * 0.10;
          v *= 1.0 + 0.10 * dot(q / fx.size, light) * 2.0;
          float in_ = clamp(0.5 - max(abs(at.x) - half_.x, abs(at.y) - half_.y), 0.0, 1.0);
          float4 out_ = premul(clamp(v, 0.0, 1.0), c.a * (fx.margin || wall ? in_ : 1.0));
          if (!fx.margin && !wall) return out_;
          // The wall, and a shadow that widens under the lifted corners.
          float2 low = q + light * (7.0 + 24.0 * up.x) * u; float sd = card(low, half_ - 26.0 * up.x * up.x * u, 3.0 * u, 0.0);
          float4 back = wall ? tint(float4(sheet(fx, fx.pos, p.back.rgb) * (1.0 + 0.16 * dot(q / fx.size, light)), p.back.a), 1.0) : float4(0.0);
          return over(out_, over(float4(0.0, 0.0, 0.0, solid(fx) ? 0.68 * fall(sd, (9.0 + 28.0 * up.x) * u) : 0.0), back));
        }
        """)
}
