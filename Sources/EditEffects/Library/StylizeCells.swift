import EditCore

/// Pictures made of uneven pieces that fit its shapes: tiles, crystals, glass, triangles.
extension StylizeEffects {
    static let tileMosaic = EffectDef(
        "tileMosaic", "Tile Mosaic", .stylize,
        about: "Lays the picture in small ceramic tiles with grout between them. The rows of tiles bend along the shapes, like an old floor or a church wall.",
        tags: ["tiles", "ceramic", "roman", "byzantine", "floor", "wall", "grout", "stone", "bathroom", "tesserae"],
        params: [
            .px("size", "Tile Size", 24, 8...200, "How big the tiles are", slider: 12...80),
            .percent("grout", "Grout", 12, 2...50, "How wide the gaps between the tiles are"),
            .percent("follow", "Follow Shapes", 80, 0...100, "How closely the rows of tiles run along outlines; none is a straight grid"),
            .percent("variety", "Variety", 45, 0...100, "How much the color changes from tile to tile"),
            .percent("shine", "Shine", 50, 0...100, "Uneven tiles that catch the light"),
            .angle("light", "Light", -125, "Where the light comes from; -90 is above"),
            .color("filler", "Grout Color", "#8E867B", "What the gaps are filled with"),
        ],
        presets: [
            EffectPreset("Roman Floor", ["size": 20, "grout": 18, "shine": 12, "variety": 60, "filler": "#B9AD98"]),
            EffectPreset("Bathroom", ["size": 40, "follow": 0, "grout": 9, "shine": 85, "variety": 12, "filler": "#F2F2F0"]),
            EffectPreset("Dark Glass", ["size": 26, "grout": 12, "shine": 90, "filler": "#15161A"]),
            EffectPreset("Fine Work", ["size": 14, "grout": 15]),
        ],
        passes: [
            .run("turns", scale: 0.5), .blur(scale: 0.25) { $0["size"] * 1.8 + 6 }, .blur(scale: 0.25, input: 0) { $0["size"] * 8 + 60 },
            .run("anchors", scale: 0.25), .run("lay", scale: 0.25, times: { _ in 18 }), .run("settle", scale: 0.25, times: { _ in 9 }), .blur(scale: 0.5, input: -1) { $0["size"] * 0.4 }, .run("tiles"),
        ],
        showcase: ["size": 46],
        shader: PaintKit.flow + grid + """
        // Every spot of the picture has a square grid of its own, turned like the outlines near it. Neighbors shift their grids step by step until they agree,
        // so that whole rows of tiles line up and bend. (A square turned by a quarter is the same square: turns are kept as four times the angle.)
        static float2 twice(float2 v) { return float2(v.x * v.x - v.y * v.y, 2.0 * v.x * v.y) / max(length(v), 1e-5); }
        float4 turns(FX fx, P p) { float4 t = tensorAt(fx, fx.uv, 2.0); return float4(twice(float2(t.y - t.x, -2.0 * t.z)), t.x + t.y, 1.0); }

        struct Grid { float2 at, d; };  // the middle of one of its tiles in pixels, the way they are turned
        static float2 side(float2 d) { return float2(-d.y, d.x); }
        static int2 texelOf(FX fx, texture2d<float> t, float2 pos) { return int2(floor(fx.map(pos / fx.size) * float2(t.get_width(), t.get_height()))); }
        static float2 middleOf(FX fx, texture2d<float> t, int2 i) { return ((float2(i) + 0.5) / float2(t.get_width(), t.get_height()) - fx.padO) / fx.padS * fx.size; }
        static Grid gridAt(FX fx, texture2d<float> t, int2 i) {
          i = clamp(i, 0, int2(t.get_width(), t.get_height()) - 1); float4 v = t.read(uint2(i)); return Grid { middleOf(fx, t, i) + v.xy, v.zw };
        }
        static float2 nearest(Grid g, float2 x, float s) { float2 o = x - g.at; return g.at + s * (g.d * round(dot(o, g.d) / s) + side(g.d) * round(dot(o, side(g.d)) / s)); }
        static float size_(P p) { return max(p.size, 5.0); }

        static float2 turnAt(FX fx, P p) {
          float2 v = fx.pass(1, fx.uv).xy + 0.5 * fx.pass(2, fx.uv).xy;
          return halfAngle(halfAngle(v * p.follow + float2(0.003 + 0.5 * pow(1.0 - p.follow, 3.0), 0.0)));
        }
        // Where outlines run near here: how far away one is along each of the two sides of the tiles, and how much it counts. Gaps should run along it, not through tiles.
        float4 anchors(FX fx, P p) {
          float s = size_(p); float2 d = turnAt(fx, p); float4 found = 0.0;
          for (int a = 0; a < 2; a++) {
            float2 e = a == 0 ? d : side(d); float3 m = 0.0;
            for (int i = -6; i <= 6; i++) { float o = float(i) / 6.0 * 0.8, k = fx.pass(0, (fx.pos + e * o * s) / fx.size).z; k *= k; m += k * float3(1.0, o, o * o); }
            float mid = m.y / max(m.x, 1e-6), wide = m.z / max(m.x, 1e-6) - mid * mid;
            found[a] = mid * s; found[a + 2] = p.follow * smoothstep(0.1, 1.0, m.x) * smoothstep(0.16, 0.04, wide);
          }
          return found;
        }
        // The way to the nearest whole number, but none from halfway between two: like that nothing ever jumps from one side to the other.
        static float2 home(float2 l) { return sin(l * TAU) / TAU; }
        float4 lay(FX fx, P p) {
          float s = size_(p);
          // All start from one straight grid, so that calm places have nothing to agree on.
          if (fx.iter == 0) return float4(nearest(Grid { fx.size * 0.5, float2(1.0, 0.0) }, fx.pos, s) - fx.pos, turnAt(fx, p));
          // Big blocks agree first, then smaller and smaller ones.
          texture2d<float> t = fx.prevT; int2 own = texelOf(fx, t, fx.pos); int k = max(1, int(exp2(max(2.0, 7.0 - float((fx.iter - 1) / 2))) * fx.px * 0.25 + 0.5));
          int2 here = min(own / k * k + k / 2, int2(t.get_width(), t.get_height()) - 1); Grid g = gridAt(fx, t, here); float2 x = middleOf(fx, t, here), push = 0.0; float n = 0.15;
          for (int j = -1; j <= 1; j++) for (int i = -1; i <= 1; i++) {
            int2 there = here + int2(i, j) * k;
            if ((i == 0 && j == 0) || any(there < 0) || any(there >= int2(t.get_width(), t.get_height()))) continue;
            Grid o = gridAt(fx, t, there); float2 m = 0.5 * (x + middleOf(fx, t, there)), e = nearest(o, m, s) - nearest(g, m, s);
            float2 l = home(float2(dot(e, g.d), dot(e, side(g.d))) / s);
            float w = i == 0 || j == 0 ? 1.0 : 0.6; push += w * s * (g.d * l.x + side(g.d) * l.y); n += w;
          }
          g.at += push / n;
          float4 a = fx.passT[3].read(uint2(here));
          if (fx.iter < 11) { float2 o = x - g.at, l = home((float2(dot(o, g.d), dot(o, side(g.d))) + a.xy) / s - 0.5) * a.zw * 0.8 * s; g.at += g.d * l.x + side(g.d) * l.y; }
          return float4(nearest(g, fx.pos, s) - fx.pos, t.read(uint2(own)).zw);
        }
        // The tile at x. Asking again at its middle gives all of its pixels the same answer.
        static Grid tileAt(FX fx, texture2d<float> t, float2 x, float s) {
          Grid g = gridAt(fx, t, texelOf(fx, t, x)); g.at = nearest(g, x, s);
          for (int i = 0; i < 2; i++) { float2 c = g.at; g = gridAt(fx, t, texelOf(fx, t, c)); g.at = nearest(g, c, s); }
          return g;
        }
        // From here on every spot only keeps the middle and the turn of one tile. Where the grids of neighbors don't fit together there are several nearly on top of
        // each other: those agree on the one with the highest rank. In the last rounds each spot takes the nearest of the tiles that are left.
        static float rank(Grid g, float s) { return vnoise(g.at / s * 3.1 + 17.0) + 0.1 * dot(g.at / s, float2(0.37, 1.0)) + 0.4 * dot(g.d, float2(0.6, 0.8)); }
        static Grid kept(FX fx, texture2d<float> t, float2 x) { return gridAt(fx, t, texelOf(fx, t, x)); }
        static bool nearer(Grid h, Grid g, float2 x, float s) { return distance(h.at, g.at) < 0.3 * s ? rank(h, s) > rank(g, s) : distance(h.at, x) < distance(g.at, x); }
        float4 settle(FX fx, P p) {
          float s = size_(p); if (fx.iter == 0) { Grid g = tileAt(fx, fx.prevT, fx.pos, s); return float4(g.at - fx.pos, g.d); }
          Grid own = kept(fx, fx.prevT, fx.pos), g = own; bool last = fx.iter > 5;
          for (int i = 0; i < 24; i++) {
            Grid h = kept(fx, fx.prevT, (last ? fx.pos : own.at) + turn(own.d, (float(i) + 0.5 * float(i / 8)) * PI * 0.25) * (0.28 + 0.27 * float(i / 8)) * s);
            if (last ? nearer(h, g, fx.pos, s) : distance(h.at, own.at) < 0.52 * s && rank(h, s) > rank(g, s)) g = h;
          }
          return float4(g.at - fx.pos, g.d);
        }
        // How deep inside a tile x is, in tiles: x from its nearest side, y from the next one, zw the way to the nearest side.
        // The sides are its own four, or the middle between it and a neighbor that came too close; near: what else was found around here.
        static float4 depth(FX fx, Grid g, float2 x, float s, float2 near[5]) {
          float2 o = x - g.at, l = float2(dot(o, g.d), dot(o, side(g.d))) / s, q = 0.5 - abs(l), out = q.x < q.y ? g.d * sign(l.x) : side(g.d) * sign(l.y); float a = min(q.x, q.y), b = max(q.x, q.y);
          // Where it expects neighbors, closer in between, and what was found around here.
          for (int i = 0; i < 21; i++) {
            float r = i < 8 ? (i % 2 == 0 ? 1.0 : 1.414) : 0.62; float2 to = (i < 16 ? kept(fx, fx.passT[5], g.at + turn(g.d, (float(i) + (i < 8 ? 0.0 : 0.5)) * PI * 0.25) * r * s).at : near[i - 16]) - g.at; float far = length(to);
            if (far < 0.35 * s || far > 1.3 * s) continue;
            float e = (0.5 * far - dot(o, to / far)) / s;
            if (e < a) { b = a; a = e; out = to / far; } else b = min(b, e);
          }
          return float4(a, b, out);
        }
        float4 tiles(FX fx, P p) {
          // Close to an edge the grids of both sides are asked, and the tile whose middle is nearer is the one: edges are straight then, wherever grids meet.
          float s = size_(p), beside = max(0.3 * s, 6.0 * fx.px); Grid g = kept(fx, fx.passT[5], fx.pos); float2 near[5]; near[4] = g.at; float2 first = g.d;
          for (int i = 0; i < 4; i++) {
            Grid h = kept(fx, fx.passT[5], fx.pos + turn(first, (float(i) + 0.5) * PI * 0.5) * beside * 1.2); near[i] = h.at;
            if (nearer(h, g, fx.pos, s)) g = h;
          }
          float4 in = depth(fx, g, fx.pos, s, near);
          float2 o = fx.pos - g.at, l = float2(dot(o, g.d), dot(o, side(g.d))) / s, out = in.zw;
          // Random numbers from the place of the tile, which hardly differs between its pixels, and not much between a small picture and a large one.
          float2 c = g.at / s * 1.2 + 40.0; float3 rnd = float3(vnoise(c), vnoise(c + 31.7), vnoise(c + 77.1)) - 0.5;
          float gap = p.grout * 0.5 * (1.0 + 0.5 * rnd.x), round_ = 0.10, r = gap + round_, deep = in.x < r && in.y < r ? r - length(r - in.xy) : in.x; deep -= gap;
          float2 light = float2(cos(p.light), sin(p.light)); float fine = smoothstep(4.0, 10.0, s);
          float4 t = cellColor(fx, 6, g.at); float3 lab = rgb2oklab(plain(t));
          lab.x *= 1.0 + 0.45 * p.variety * rnd.y; lab.yz = turn(lab.yz, 0.8 * p.variety * rnd.z) * (1.05 + 0.6 * p.variety * rnd.x); float3 rgb = clamp(oklab2rgb(lab), 0.0, 1.0);
          // Each tile sits a little askew, so one is brighter than the next, and some flash.
          float2 tilt = float2(rnd.z, rnd.x) * 2.0; float facing = dot(tilt, light), across = dot(l, light);
          rgb *= 1.0 + p.shine * fine * (0.45 * facing + 0.30 * across);
          // Tiles too small to show all that are as bright as they would be together.
          rgb += p.shine * mix(0.08, 0.35 * pow(clamp(0.5 + facing + 0.5 * across, 0.0, 1.0), 6.0) + 0.03, fine);
          float rim = smoothstep(0.10, 0.0, deep) * fine, turned = dot(out, light);
          rgb = turned > 0.0 ? mix(rgb, float3(1.0), rim * turned * (0.12 + 0.4 * p.shine)) : rgb * (1.0 + rim * turned * 0.5);
          float3 fill = p.filler.rgb * (0.80 + 0.3 * vnoise(fx.pos / max(1.6 * fx.px, 1.0))) * (1.0 - 0.45 * mix(0.8, smoothstep(0.05, -0.02, deep + 0.05 * turned + 0.03), fine));
          return premul(clamp(mix(fill, rgb, clamp(deep * s + 0.5, 0.0, 1.0)), 0.0, 1.0), fx.src().a);
        }
        """)

    static let crystallize = EffectDef(
        "crystallize", "Crystallize", .stylize,
        about: "Breaks the picture into cut crystals that catch the light, each showing the color behind it.",
        tags: ["crystals", "gems", "facets", "diamond", "ice", "frost", "voronoi", "cells", "glass", "gemstone"],
        params: [
            .px("size", "Crystal Size", 64, 6...500, "How big the crystals are", slider: 12...180),
            .percent("facets", "Facets", 55, 0...100, "How strongly the cut sides catch the light; none leaves flat cells"),
            .percent("edges_", "Bright Edges", 35, 0...100, "Thin lines of light along the edges"),
            .percent("detail", "Clearness", 25, 0...100, "How much of the picture is seen through the crystals, instead of one color each"),
            .percent("uneven", "Uneven", 85, 0...100, "None is a neat grid of squares"),
            .angle("light", "Light", -125, "Where the light comes from; -90 is above"),
            .seed(),
        ],
        presets: [
            EffectPreset("Flat Cells", ["facets": 0, "edges_": 0, "detail": 0, "size": 34]),
            EffectPreset("Big Gems", ["size": 130, "facets": 85, "edges_": 55, "detail": 35]),
            EffectPreset("Frost", ["size": 20, "facets": 45, "edges_": 60, "detail": 60]),
            EffectPreset("Rough Glass", ["size": 70, "facets": 45, "edges_": 15, "detail": 100]),
        ],
        passes: [.blur(scale: 0.5) { $0["size"] * 0.45 }, .run("effect")],
        shader: grid + """
        static float2 seedAt(float2 cell, P p) { return cell + 0.5 + (hash22(cell + float(p.seed) * 7.3 + 60.0) - 0.5) * p.uneven; }
        float4 effect(FX fx, P p) {
          float size = max(p.size, 3.0), fine = smoothstep(5.0, 14.0, size); float2 q = (fx.pos - fx.size * 0.5) / size, home = floor(q), own = 0.0, id = 0.0; float least = 1e9;
          for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
            float2 c = home + float2(x, y), at = seedAt(c, p); float d = dot(at - q, at - q);
            if (d < least) { least = d; own = at; id = c; }
          }
          // The side of the crystal this looks out of: r is how far from its middle (0) to that side (1) we are. second is the next one, which it meets in a ridge.
          float r = -1e9, second = -1e9, side = 1e9; float2 slope = 0.0, slope2 = 0.0, next = 0.0;
          for (int y = -2; y <= 2; y++) for (int x = -2; x <= 2; x++) {
            if (x == 0 && y == 0) continue;
            float2 at = seedAt(id + float2(x, y), p), g = (at - own) / (0.5 * dot(at - own, at - own)); float k = dot(q - own, g);
            if (k > r) { second = r; slope2 = slope; r = k; slope = g; next = at; } else if (k > second) { second = k; slope2 = g; }
            side = min(side, (1.0 - k) / length(g));
          }
          float2 light = float2(cos(p.light), sin(p.light)), middle = fx.size * 0.5, out = normalize(slope); float3 rnd = hash32(id + 3.0), cut = hash32(id + floor(out * 7.0) + 11.0);
          // A flat table on top, with sloping sides around it down to the rim. Each looks into the picture at another place.
          float pixel = 1.0 / size, table = rnd.x < 0.25 ? 0.0 : 0.25 + 0.4 * rnd.x, toTable = (r - table) / length(slope), facet = p.facets > 0.0 ? clamp(toTable / pixel + 0.5, 0.0, 1.0) : 0.0;
          float2 bend = mix((rnd.yz - 0.5) * 0.4, out * (cut.x - 0.3) * 1.2, facet) * p.facets;
          float4 flat_ = cellColor(fx, 0, (own + bend) * size + middle), clear_ = fx.src((q + (q - own) * -0.25 * p.facets + bend) * size / fx.size + 0.5, 2), c = mix(flat_, clear_, p.detail);
          if (side * size < 0.5) c = mix(mix(cellColor(fx, 0, next * size + middle), c, p.detail), c, 0.5 + side * size);
          float3 rgb = plain(c); float facing = dot(out, light);
          float lit = mix(0.5 * (rnd.x - 0.45) + 0.25 * dot(q - own, light), 0.55 * facing + 0.45 * (cut.y - 0.5) + 0.25 * (r - 0.6) * facing, facet) * p.facets;
          rgb = lit > 0.0 ? 1.0 - (1.0 - rgb) * (1.0 - 0.6 * lit) + rgb * lit * 0.45 : rgb * (1.0 + 0.95 * lit);
          // A few sides send the light straight back.
          rgb += p.facets * facet * (0.25 + 0.75 * rgb) * mix(0.03, smoothstep(0.88, 0.97, cut.z) * smoothstep(-0.2, 0.8, facing), fine) * 0.7;
          // Light in the edges: along the rim, and fainter on the ridges and around the table.
          float line = 1.1 * max(fx.px, 0.7) * pixel, thin = min(1.0, fx.px / 0.7), ridge = abs(r - second) / max(length(slope - slope2), 1e-4), rim = smoothstep(line, 0.0, side);
          float inner = p.facets > 0.0 ? max(facet * smoothstep(line, 0.0, ridge), smoothstep(line, 0.0, abs(toTable)) * step(0.01, table)) : 0.0;
          rgb = mix(rgb, 1.0 - (1.0 - rgb) * 0.3, p.edges_ * thin * max(rim, inner * (0.35 + 0.5 * cut.x)));
          return premul(clamp(rgb, 0.0, 1.0), fx.src().a);
        }
        """)

    static let stainedGlass = EffectDef(
        "stainedGlass", "Stained Glass", .stylize,
        about: "Turns the picture into a church window: pieces of glowing colored glass that follow its shapes, held by dark lead.",
        tags: ["window", "church", "cathedral", "lead", "glass", "leaded", "medieval", "panes"],
        params: [
            .px("size", "Glass Size", 78, 16...500, "How big the pieces are", slider: 30...220),
            .px("lead", "Lead", 8, 1...60, "How wide the lead between the pieces is", slider: 3...24),
            .percent("follow", "Follow Shapes", 70, 0...100, "How closely the lead runs along the outlines of the picture"),
            .percent("glow", "Glow", 55, 0...100, "Daylight behind the window, brighter in the middle, spilling over the lead"),
            .percent("color", "Color", 60, 0...100, "How deep the colors of the glass are"),
            .percent("texture_", "Old Glass", 50, 0...100, "Streaks, ripples and bubbles in the glass"),
            .color("metal", "Lead Color", "#1B1C20", "The metal strips that hold the panes"),
            .seed(),
        ],
        presets: [
            EffectPreset("Cathedral", ["size": 62, "lead": 9, "color": 85, "glow": 65, "texture_": 60]),
            EffectPreset("Modern", ["size": 150, "lead": 7, "texture_": 10, "color": 50, "follow": 40]),
            EffectPreset("Tiny Panes", ["size": 40, "lead": 5]),
            EffectPreset("Copper and Milk Glass", ["metal": "#8A4F2C", "lead": 6, "texture_": 85, "color": 30]),
        ],
        passes: [
            .blur(scale: 0.5) { $0["size"] * 0.2 + 3 }, .run("seeds", scale: 0.25), .run("tones", scale: 0.25), .run("pieces", scale: 0.5), .run("seams"),
            .blur { $0["lead"] * 0.75 + 1 }, .blur(scale: 0.25, linear: true, input: -1) { _ in 70 }, .run("window"),
        ],
        shader: grid + """
        static float size_(P p) { return max(p.size, 10.0); }
        static float3 labAt(FX fx, float2 pos) { return rgb2oklab(plain(cellColor(fx, 0, pos))); }
        // One seed for each cell of a grid, where the picture is calm, so that every piece gets a color of its own instead of a mix of two.
        // Each cell has its favorite places, in an order of its own. How much each counts changes gradually, so that pieces glide when the picture moves, and never jump.
        float4 seeds(FX fx, P p) {
          float size = size_(p); float2 cell = floor((fx.pos - fx.size * 0.5) / size); float3 sum = 0.0; int first = int(hash12(cell + 0.7 + float(p.seed)) * 9.0), step_ = hash12(cell + 4.3 + float(p.seed)) < 0.5 ? 2 : 5;
          for (int i = 0; i < 9; i++) {
            float2 o = (float2(i % 3, i / 3) - 1.0) * 0.34 + (hash22(cell * 3.1 + float(i) + float(p.seed) * 5.7) - 0.5) * 0.34, at = (cell + 0.5 + o) * size + fx.size * 0.5; float e = 0.16 * size;
            float4 a = cellColor(fx, 0, at + float2(e, 0)) - cellColor(fx, 0, at - float2(e, 0)), b = cellColor(fx, 0, at + float2(0, e)) - cellColor(fx, 0, at - float2(0, e));
            // Beside the letters of a title there is no color.
            float d = dot(a, a) + dot(b, b) + 0.006 + 2.0 * (1.0 - cellColor(fx, 0, at).a); sum += float3(o, 1.0) * exp2(-2.0 * float((i * step_ + first) % 9)) / (d * d);
          }
          return float4(sum.xy / sum.z, 0.0, 1.0);
        }
        static float4 cellData(FX fx, int i, float2 cell, float size) { return fx.passT[i].sample(smpNearest, fx.map((cell + 0.5) * size / fx.size + 0.5)); }
        static float2 seedOf(FX fx, float2 cell, float size) { return (cell + 0.5 + cellData(fx, 1, cell, size).xy) * size + fx.size * 0.5; }
        float4 tones(FX fx, P p) {
          float size = size_(p); float2 at = seedOf(fx, floor((fx.pos - fx.size * 0.5) / size), size); float4 c = cellColor(fx, 0, at);
          // A piece that only touches a letter takes the color of what is near.
          if (c.a < 0.6) for (int k = 0; k < 24; k++) c += cellColor(fx, 0, at + turn(float2(sqrt((float(k) + 0.5) / 24.0) * 1.1 * size, 0.0), float(k) * 2.39996));
          return float4(rgb2oklab(plain(c)), 1.0);
        }
        // Which seed a spot belongs to: a near one, but rather one of the same color. w: by how much it wins, 0 where two pieces meet.
        float4 pieces(FX fx, P p) {
          float size = size_(p); float2 home = floor((fx.pos - fx.size * 0.5) / size), id = home; float least = 1e9, second = 1e9; float3 own = labAt(fx, fx.pos);
          for (int y = -2; y <= 2; y++) for (int x = -2; x <= 2; x++) {
            float2 cell = home + float2(x, y), at = seedOf(fx, cell, size), o = (fx.pos - at) / size; float3 e = cellData(fx, 2, cell, size).xyz - own;
            float d = dot(o, o) + 24.0 * p.follow * p.follow * min(dot(e, e), 0.05);
            if (d < least) { second = least; least = d; id = cell; } else second = min(second, d);
          }
          return float4(id, 0.0, min(second - least, 4.0));
        }
        // That map is smaller than the picture. Between its spots the winning margin changes evenly, so that edges run straight and not in steps.
        struct Near { float2 piece[4]; float margin[4], share[4]; };
        static Near nearAt(FX fx, float2 uv) {
          texture2d<float> t = fx.passT[3]; float2 n = float2(t.get_width(), t.get_height()), x = fx.map(uv) * n - 0.5, i = floor(x), f = x - i; Near near;
          for (int k = 0; k < 4; k++) {
            float2 c = float2(k & 1, k >> 1), w = mix(1.0 - f, f, c); float4 v = t.read(uint2(clamp(i + c, 0.0, n - 1.0))); near.piece[k] = v.xy; near.margin[k] = v.w; near.share[k] = w.x * w.y;
          }
          return near;
        }
        // How far inside a piece that is: 0 at its edge, negative beyond it.
        static float within(Near near, float2 piece) { float sum = 0.0; for (int k = 0; k < 4; k++) sum += (all(abs(near.piece[k] - piece) < 0.5) ? near.margin[k] : -near.margin[k]) * near.share[k]; return sum; }
        static float2 pieceAt(FX fx, float2 uv) {
          Near near = nearAt(fx, uv); float2 piece = near.piece[0]; float most = within(near, piece);
          for (int k = 1; k < 4; k++) { float m = within(near, near.piece[k]); if (m > most) { most = m; piece = near.piece[k]; } }
          return piece;
        }
        // Thin lines, two and a half pixels wide, where pieces meet and around letters and cutouts.
        float4 seams(FX fx, P p) {
          float2 e = 1.0 / fx.size, x = float2(e.x, 0.0), y = float2(0.0, e.y), piece = pieceAt(fx, fx.uv);
          float2 slope = float2(within(nearAt(fx, fx.uv + x), piece) - within(nearAt(fx, fx.uv - x), piece), within(nearAt(fx, fx.uv + y), piece) - within(nearAt(fx, fx.uv - y), piece));
          float away = abs(within(nearAt(fx, fx.uv), piece)) / max(0.5 * length(slope), 1e-5), rim = max(abs(fx.src(fx.uv - e).a - fx.src(fx.uv + e).a), abs(fx.src(fx.uv + x - y).a - fx.src(fx.uv - x + y).a));
          return max(clamp(1.75 - away, 0.0, 1.0), min(1.0, 1.5 * rim));
        }
        // How high the lead stands: 1 in the middle of a line, 0 at its edges. Blurring the thin seams makes lines of even width with round corners.
        static float leadAt(FX fx, P p, float2 uv) {
          float sigma = 0.5 * (p.lead * 0.75 + fx.px), peak = 2.5 / (sigma * 2.5066), v = fx.pass(5, uv).r / peak;
          float d2 = -2.0 * log(clamp(v, 1e-4, 1.0)) * sigma * sigma, w = 0.5 * max(p.lead, 1.8); return v < 0.002 ? -9.0 : 1.0 - d2 / (w * w);
        }
        float4 window(FX fx, P p) {
          float size = size_(p); float2 piece = pieceAt(fx, fx.uv); float2 q = fx.pos / fx.px; float3 rnd = hash32(piece + 71.0 + float(p.seed));
          float a = fx.src().a; float3 lab = cellData(fx, 2, piece, size).xyz;
          // Glass has deep, even colors, and each piece comes from another sheet.
          lab.x = (0.17 + 0.82 * lab.x) * (0.93 + 0.14 * rnd.x); lab.yz = turn(lab.yz, (rnd.y - 0.5) * 0.16) * (0.75 + 0.75 * p.color) + lab.yz / max(length(lab.yz), 0.02) * 0.03 * p.color;
          float turned = rnd.z * TAU; float2 s = turn(q, turned);
          // Streaks run one way in each piece, bent by slow waves. Ripples in the surface shift them.
          float2 wave = noise2(float3(s / 55.0, rnd.x * 9.0)) * 14.0; float streak = fbm((s + wave) / float2(150.0, 13.0) + rnd.xy * 50.0, 3) - 0.5, ripple = vnoise((s + wave * 0.5) / float2(26.0, 9.0) + 7.0) - 0.5;
          lab.x *= 1.0 + p.texture_ * (0.62 * streak + 0.16 * ripple); lab.yz *= 1.0 - p.texture_ * 0.7 * streak;
          float3 c = toLinear(clamp(oklab2rgb(lab), 0.0, 1.0));
          float4 dot_ = cells(q / 30.0, 0.9); float bubble = hash12(dot_.zw + 9.0) > 0.6 ? smoothstep(0.075, 0.05, dot_.x) - 0.9 * smoothstep(0.055, 0.02, dot_.x) : 0.0; c *= 1.0 + 0.7 * p.texture_ * bubble * smoothstep(0.4, 0.9, fx.px);
          float2 o = fx.centered(float2(0.5, 0.42)) / float2(max(fx.aspect, 1.0), max(1.0 / fx.aspect, 1.0)); float day = exp(-2.6 * dot(o, o)); c *= 1.0 + p.glow * (1.1 * day - 0.35);
          // The glass gets darker close to the lead, where it is thick and dirty.
          float high = leadAt(fx, p, fx.uv), near = smoothstep(-5.0, 0.0, high); c *= 1.0 - 0.42 * near;
          // Round lead, lit from the room, with a trace of the light behind it.
          float2 e = float2(max(1.0, 0.8 * fx.px), 0.0); float2 slope = float2(leadAt(fx, p, (fx.pos + e.xy) / fx.size) - leadAt(fx, p, (fx.pos - e.xy) / fx.size), leadAt(fx, p, (fx.pos + e.yx) / fx.size) - leadAt(fx, p, (fx.pos - e.yx) / fx.size)) * p.lead / (4.0 * e.x);
          float3 n = normalize(float3(-slope, 1.3)), from = normalize(float3(-0.5, -0.75, 0.7)); float shine = pow(max(0.0, dot(n, normalize(from + float3(0, 0, 1)))), 22.0);
          float3 halo = toLinear(plain(fx.pass(6, fx.uv))), metal = toLinear(p.metal.rgb) * (0.35 + 0.9 * max(0.0, dot(n, from))) * (0.75 + 0.5 * vnoise(q / 5.0)) + shine * (0.10 + 0.35 * toLinear(p.metal.rgb)) + halo * p.glow * 0.10 * (0.4 + day);
          float pixel = clamp(0.5 * max(p.lead, 1.8) * (1.0 - sqrt(max(0.0, 1.0 - high))) + 0.5, 0.0, 1.0) * min(1.0, p.lead / 1.8);
          c = mix(c, metal, pixel) + halo * p.glow * 0.10 * day;
          c = c / (1.0 + 0.5 * max(0.0, max3(c.r, c.g, c.b) - 0.5)) + 0.10 * max(0.0, max3(c.r, c.g, c.b) - 0.9);
          return premul(clamp(toGamma(c), 0.0, 1.0), a);
        }
        """)

    static let lowPoly = EffectDef(
        "lowPoly", "Low Poly", .stylize,
        about: "Folds the picture out of flat triangles whose corners sit on its outlines, like a paper model or an early 3D game.",
        tags: ["triangles", "polygon", "geometric", "origami", "faceted", "mesh", "3d", "wallpaper"],
        params: [
            .px("size", "Triangle Size", 72, 10...500, "How big the triangles are", slider: 20...200),
            .percent("follow", "Follow Shapes", 85, 0...100, "How far the corners move onto outlines"),
            .percent("relief", "Shading", 40, 0...100, "Light on the folds"),
            .percent("blend", "Soft Color", 0, 0...100, "Lets the color change inside each triangle"),
            .percent("lines", "Lines", 0, 0...100, "Draws the edges of the triangles"),
            .color("ink", "Line Color", "#FFFFFF", "The lines between the triangles").when("lines", over: 0),
            .angle("light", "Light", -125, "Where the light comes from; -90 is above").when("relief", over: 0),
            .seed(),
        ],
        presets: [
            EffectPreset("Fine", ["size": 36]),
            EffectPreset("Big Folds", ["size": 170, "relief": 65]),
            EffectPreset("Wire Mesh", ["lines": 60, "relief": 20, "size": 60]),
            EffectPreset("Soft Paper", ["blend": 100, "relief": 60]),
        ],
        passes: [.run("strength", scale: 0.5), .blur(scale: 0.5) { $0["size"] * 0.08 + 2 }, .run("corners", scale: 0.25), .blur(scale: 0.5, input: -1) { $0["size"] * 0.22 }, .run("fold")],
        shader: PaintKit.flow + grid + """
        static float size_(P p) { return max(p.size, 8.0); }
        float4 strength(FX fx, P p) { float4 t = tensorAt(fx, fx.uv, 2.0); return t.x + t.y; }
        // One corner for each cell of a grid, pulled to the strongest outline in it.
        float4 corners(FX fx, P p) {
          float size = size_(p); float2 cell = floor((fx.pos - fx.size * 0.5) / size), rnd = (hash22(cell + float(p.seed) * 3.7 + 50.0) - 0.5) * 0.62; float3 sum = 0.0; float most = 0.0;
          for (int y = -4; y <= 4; y++) for (int x = -4; x <= 4; x++) {
            float2 o = float2(x, y) / 4.0 * 0.46; float k = cellColor(fx, 1, (cell + 0.5 + o) * size + fx.size * 0.5).x * (1.0 - 0.8 * dot(o, o)); most = max(most, k); k *= k; k *= k;
            sum += float3(o, 1.0) * k;
          }
          float2 at = mix(rnd, sum.xy / max(sum.z, 1e-12), p.follow * smoothstep(0.01, 0.10, most));
          return float4(at, 0.0, 1.0);
        }
        struct Fold { float2 a, b, c; };
        static float2 cornerOf(FX fx, float2 cell, float size) { return cell + 0.5 + fx.passT[2].sample(smpNearest, fx.map((cell + 0.5) * size / fx.size + 0.5)).xy; }
        static float cross_(float2 a, float2 b) { return a.x * b.y - a.y * b.x; }
        // The triangle around q (in cells).
        static Fold foldAt(FX fx, float2 q, float size) {
          float2 home = floor(q - 0.5), v[16]; Fold best = Fold { home, home + float2(1, 0), home + float2(0, 1) }; float most = -1e9;
          for (int i = 0; i < 16; i++) v[i] = cornerOf(fx, home + float2(i % 4, i / 4) - 1.0, size);
          for (int i = 0; i < 9; i++) {
            int k = i % 3 + i / 3 * 4; float2 a = v[k], b = v[k + 1], c = v[k + 4], d = v[k + 5];
            // Cut each four-sided piece along its shorter diagonal, unless that would lie outside of it.
            float w1 = min(cross_(b - a, d - a), cross_(d - a, c - a)), w2 = min(cross_(b - a, c - a), cross_(d - b, c - b)); bool ad = w1 > 0.02 && (w2 <= 0.02 || dot(d - a, d - a) < dot(c - b, c - b));
            for (int j = 0; j < 2; j++) {
              Fold f = ad ? (j == 0 ? Fold { a, b, d } : Fold { a, d, c }) : (j == 0 ? Fold { a, b, c } : Fold { b, d, c });
              float in = min3(cross_(f.b - f.a, q - f.a) / length(f.b - f.a), cross_(f.c - f.b, q - f.b) / length(f.c - f.b), cross_(f.a - f.c, q - f.c) / length(f.a - f.c));
              if (in > most) { most = in; best = f; }
            }
          }
          return best;
        }
        static float4 paint(FX fx, Fold f, float2 q, P p, float size) {
          float2 m = (f.a + f.b + f.c) / 3.0, half_ = fx.size * 0.5;
          float4 a = cellColor(fx, 3, mix(m, f.a, 0.5) * size + half_), b = cellColor(fx, 3, mix(m, f.b, 0.5) * size + half_), c = cellColor(fx, 3, mix(m, f.c, 0.5) * size + half_), o = cellColor(fx, 3, m * size + half_);
          float4 all = (a + b + c + o) * 0.25;
          // The brightness of the corners makes them stand up, and the light falls on the folds.
          float2 u = f.b - f.a, v = f.c - f.a; float ha = luma(a.rgb), hb = luma(b.rgb) - ha, hc = luma(c.rgb) - ha, area = cross_(u, v);
          float2 slope = float2(hb * v.y - hc * u.y, hc * u.x - hb * v.x) / max(abs(area), 0.05);
          // Chance changes slowly with the place, so that a fold keeps its light when its corners move a hair.
          float rnd = clamp((vnoise(m * 2.6 + 5.0) - 0.5) * 1.3, -0.5, 0.5), lit = p.relief * clamp(-dot(slope, float2(cos(p.light), sin(p.light))) * 1.5 + rnd * 0.55, -0.8, 0.8);
          if (p.blend > 0.0) {
            float3 w = float3(cross_(f.b - q, f.c - q), cross_(f.c - q, f.a - q), cross_(f.a - q, f.b - q)) / area;
            all = mix(all, max(o + (a * w.x + b * w.y + c * w.z - o) * 1.4, 0.0), p.blend);
          }
          float3 rgb = plain(all); rgb = lit > 0.0 ? 1.0 - (1.0 - rgb) * (1.0 - 0.45 * lit) + rgb * lit * 0.35 : rgb * (1.0 + 0.85 * lit);
          return premul(clamp(rgb, 0.0, 1.0), 1.0);
        }
        float4 fold(FX fx, P p) {
          float size = size_(p); float2 q = (fx.pos - fx.size * 0.5) / size; Fold f = foldAt(fx, q, size); float4 c = paint(fx, f, q, p, size);
          // Smooth edges: near one, some of the triangle on its other side is mixed in.
          float2 e[3] = { f.b - f.a, f.c - f.b, f.a - f.c }, v[3] = { f.a, f.b, f.c }; float side = 1e9; float2 out = 0.0;
          for (int i = 0; i < 3; i++) { float d = cross_(e[i], q - v[i]) / length(e[i]); if (d < side) { side = d; out = float2(e[i].y, -e[i].x) / length(e[i]); } }
          if (side * size < 0.75) { float2 there = q + out * (side + 0.75 / size); c = mix(paint(fx, foldAt(fx, there, size), there, p, size), c, clamp(0.5 + side * size * 0.67, 0.0, 1.0)); }
          float w = max(1.1 * fx.px, 0.8) * (0.6 + 0.8 * p.lines); c.rgb = mix(c.rgb, p.ink.rgb, p.lines * p.ink.a * min(1.0, 1.1 * fx.px / 0.8) * smoothstep(w + 0.5, w - 0.5, side * size));
          return c * fx.src().a;
        }
        """)
}
