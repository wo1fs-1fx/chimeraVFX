import EditCore
import Foundation

/// Effects that show several moments at once.
extension TimeEffects {
    /// Moment 0 is now, moment i is the i-th earlier picture.
    static let moments = """
    static float most(float4 d) { d = abs(d); return max(max3(d.r, d.g, d.b), d.a); }
    static float4 moment(FX fx, int i, float2 at) { return i == 0 ? fx.src(at) : fx.echo(i - 1, at); }

    """

    static let echo = EffectDef(
        "motionEcho", "Motion Echo", .time,
        about: "Up to 8 earlier copies of what moves stand behind it, like a sports photo that shows a whole jump in one picture; the copies can fade, grow, wander off and take on colors.",
        tags: ["multiple exposure", "clones", "copies", "repeat", "sequence", "delay", "stroboscopic", "dance", "tunnel", "clone", "trail", "duplicate", "ghost", "afterimage", "sports"],
        params: [
            .integer("copies", "Copies", 5, 1...8, "How many earlier moments are shown"),
            .number("delay", "Delay", 0.15, 0.02...3, .seconds, "Time from one copy to the next", slider: 0.03...0.6),
            .percent("fade", "Fade", 22, 0...95, "How much weaker each older copy is"),
            .choice("blend", "Show", "moving", [("moving", "Moving Things"), ("lighten", "Whole Picture, Lighten"), ("darken", "Whole Picture, Darken"), ("blend", "Whole Picture, See-Through")],
                    "Moving Things is for a camera that stands still; titles and cutouts get whole copies behind them"),
            .percent("grow", "Grow", 0, -50...100, "How much larger each older copy is"),
            .px("shift", "Shift", 0, 0...1000, "How far each copy moves away from the one before", slider: 0...200),
            .angle("angle", "Shift Direction", 180, "0 is to the right, 90 down").when("shift", over: 0),
            .choice("color", "Copy Colors", "own", [("own", "Their Own"), ("one", "One Color"), ("rainbow", "Rainbow")], "Paints the copies, so they stand out from what moves now"),
            .color("tint", "Color", "#FF2E93", "The color of all copies").when("color", "one"),
        ],
        presets: [
            EffectPreset("Sequence Photo", ["copies": 8, "delay": 0.28, "fade": 0]),
            EffectPreset("Quick Ghosts", ["copies": 4, "delay": 0.07, "fade": 30]),
            EffectPreset("Neon Dancer", ["copies": 7, "delay": 0.1, "fade": 12, "color": "rainbow"]),
            EffectPreset("Tunnel", ["copies": 8, "delay": 0.05, "fade": 18, "blend": "lighten", "grow": 14]),
            EffectPreset("Paper Chain", ["copies": 6, "delay": 0.12, "fade": 10, "shift": 90, "color": "one"]),
        ],
        passes: [.run("calm", scale: 0.125), .blur(scale: 0.125) { _ in 95 }, .run("plate", scale: 0.125, times: { $0.text("blend") == "moving" ? 30 : 1 }), .run("still"), .run("moved", scale: 0.125, times: { _ in 2 }), .run("moved2", scale: 0.125, times: { _ in 2 }), .run("moved3", scale: 0.125, times: { _ in 2 }), .run("effect")],
        memory: .frames { p, _, _ in (1...(p.text("blend") == "moving" ? 8 : max(1, Int(p["copies"])))).map { -Double($0) * p["delay"] } },
        margin: { p in min(1200, 4 + p["copies"] * p["shift"] + 300 * max(0, pow(1 + p["grow"] / 100, p["copies"]) - 1)) }, poster: 1.35,
        shader: moments + """
        // Something cut out has clear corners; a picture fills them.
        static bool cutout(FX fx) { return fx.margin && fx.src(float2(0.02)).a + fx.src(float2(0.98)).a + fx.src(float2(0.02, 0.98)).a + fx.src(float2(0.98, 0.02)).a < 3.0; }
        static float4 coarse(FX fx, int i) { float2 r = 2.0 * fx.texel(); return 0.25 * (moment(fx, i, fx.uv + r) + moment(fx, i, fx.uv - r) + moment(fx, i, fx.uv + float2(r.x, -r.y)) + moment(fx, i, fx.uv - float2(r.x, -r.y))); }
        // The picture where nothing moves; alpha says how still it is there.
        float4 calm(FX fx, P p) {
          if (p.blend > 0) return 0.0;
          float4 c[9], s = 0.0; float d = 0.0; for (int i = 0; i < 9; i++) { c[i] = coarse(fx, i); s += c[i] / 9.0; }
          for (int i = 0; i < 9; i++) d = max(d, most(c[i] - s)); d = 1.0 - smoothstep(0.03, 0.12, d); return float4(s.rgb * d, d);
        }
        // How much two moments are alike here. A background that stands still is exactly the same each time, a coat that moves only nearly.
        static float alike(float d) { return saturate(1.0 - 8.0 * d) + 2.0 * saturate(1.0 - 40.0 * d); }
        static float4 cell(FX fx, texture2d<float> t, float2 at) { return t.sample(smpNearest, fx.map(at)); }
        static int when(float4 cell) { return int((cell.a - 1.0) * 16.0 + 0.5); }
        // The place without the things that move through it, coarsely. It starts from wide calm areas and grows into the busy ones: there it takes what is seen most at the moments when the known
        // neighbors look like themselves, because then nothing stands here. Alpha: 1 + the moment it was taken / 16; 0.5 for a guess behind a thing that never left; 0.2 don't know.
        float4 plate(FX fx, P p) {
          if (p.blend > 0) return 0.0;
          if (fx.iter == 0) { float4 c = fx.pass(0, fx.uv); return c.a > 0.6 && fx.pass(1, fx.uv).a > 0.8 ? float4(c.rgb / c.a, 1.0) : float4(0.0); }
          float4 old = cell(fx, fx.prevT, fx.uv); if (old.a > 0.4) return old;
          if (fx.iter == fx.iters - 1) {
            // Still open: take what is seen most, unless that is here right now and looks like the thing that stands nearby.
            float4 c[9]; float best = -1.0, like = 9.0; int t = 0; for (int i = 0; i < 9; i++) c[i] = coarse(fx, i);
            for (int i = 0; i < 9; i++) { float s = 0.0; for (int j = 0; j < 9; j++) s += alike(most(c[i] - c[j])); if (s > best) { best = s; t = i; } }
            for (int k = 0; k < 24; k++) { float2 q = fx.uv + turn(float2(20.0 + 5.0 * float(k), 0.0), float(k) * 2.4) * fx.unit(); float4 v = cell(fx, fx.prevT, q); if (v.a > 0.4 && most(float4(fx.src(q).rgb - v.rgb, 0.0)) > 0.12) like = min(like, most(fx.src(q) - c[0])); }
            return most(c[0] - c[t]) < 0.12 && like < 0.12 ? old : float4(c[t].rgb, 1.0 + float(t) / 16.0);
          }
          float2 at[8]; float3 sum = 0.0; float4 was[8]; float n = 0.0, sure = 0.0;
          for (int k = 0; k < 8; k++) {
            at[k] = fx.uv + turn(float2(k & 1 ? 2.0 : 1.1, 0.0), (float(k) + 0.37 * float(fx.iter)) * 0.7854) * max(9.0, 20.0 * fx.px) * fx.texel(); float4 c = cell(fx, fx.prevT, at[k]); float known = step(0.4, c.a);
            was[k] = c.a > 0.9 ? float4(moment(fx, when(c), at[k]).rgb, 1.0) : float4(0.0); sure += was[k].a; sum += c.rgb * known; n += known;
          }
          if (n < 2.0) return 0.0;
          if (sure < 1.0) return float4(sum / n, 0.5);
          float3 c[9]; float clear[9], best = -1.0; int t = 0;
          for (int i = 0; i < 9; i++) {
            c[i] = coarse(fx, i).rgb; float s = 0.0; for (int k = 0; k < 8; k++) if (was[k].a > 0.0) s += saturate(1.4 - 14.0 * most(float4(moment(fx, i, at[k]).rgb - was[k].rgb, 0.0)));
            clear[i] = s / sure; clear[i] *= clear[i];
          }
          for (int i = 0; i < 9; i++) { float s = 0.0; for (int j = 0; j < 9; j++) s += (clear[j] + 0.02) * alike(most(float4(c[i] - c[j], 0.0))); if (s > best) { best = s; t = i; } }
          // Unlike its neighbors: is it like what covers them at other moments, has it at least been covered itself, is it calm around, or is there no telling?
          float off = 9.0, thing = 9.0, spread = 0.0;
          for (int k = 0; k < 8; k++) if (was[k].a > 0.0) {
            off = min(off, most(float4(c[t] - was[k].rgb, 0.0)));
            for (int i = 0; i < 9; i++) { float3 m = moment(fx, i, at[k]).rgb; if (most(float4(m - was[k].rgb, 0.0)) > 0.12) thing = min(thing, most(float4(m - c[t], 0.0))); }
          }
          for (int i = 0; i < 9; i++) spread = max(spread, most(float4(c[i] - c[t], 0.0)));
          // A dark house looks like the dark hair in front of it, but it is exactly the same whenever its neighbors are to be seen, and something else when they are not.
          float2 same = 0.0, all_ = 1e-3; for (int i = 0; i < 9; i++) { float2 w = float2(clear[i], 1.0 - clear[i]); same += w * (1.0 - smoothstep(0.012, 0.04, most(float4(c[i] - c[t], 0.0)))); all_ += w; }
          same /= all_; if (off > 0.12 && thing < 0.10 && !(same.x > 0.75 && same.y < 0.6)) return float4(sum / n, 0.5);
          return float4(c[t], off > 0.12 && fx.pass(1, fx.uv).a < 0.7 ? 0.2 : 1.0 + float(t) / 16.0);
        }
        // The same in full detail: each spot from the moment chosen for its cell or one next to it, whichever fits best.
        // Alpha says how restless the background is there by itself (water, leaves, noise): so much must a thing differ from it at least.
        float4 still(FX fx, P p) {
          if (p.blend > 0 || fx.pass(0, fx.uv).a > 0.999) return float4(fx.src().rgb, 0.0); // nothing ever moves here
          float4 g = fx.pass(2, fx.uv), s = g; float best = cell(fx, fx.passT[2], fx.uv).a > 0.9 ? 9.0 : 0.2;
          for (int k = 0; k < 5; k++) {
            float2 o = float2(k == 1 ? 1.0 : (k == 2 ? -1.0 : 0.0), k == 3 ? 1.0 : (k == 4 ? -1.0 : 0.0)) * 6.0 * fx.texel(); float4 c = cell(fx, fx.passT[2], fx.uv + o); if (c.a < 0.9) continue;
            float4 m = moment(fx, when(c), fx.uv); float d = most(float4(m.rgb - g.rgb, 0.0)) + (k == 0 ? 0.0 : 0.03); if (d < best) { best = d; s = m; }
          }
          float d[9], rest = 0.0; for (int i = 0; i < 9; i++) d[i] = most(float4(moment(fx, i, fx.uv).rgb - s.rgb, 0.0));
          for (int n = 0; n < 4; n++) { rest = d[0]; for (int i = 1; i < 9; i++) rest = min(rest, d[i]); bool gone = false; for (int i = 0; i < 9; i++) if (!gone && d[i] == rest) { d[i] = 9.0; gone = true; } }
          return float4(s.rgb, rest); // the fourth-best of 9 moments: things that pass by cover less than half of them
        }
        // Whether the still picture is any good there.
        static float known(FX fx, float2 at) { return smoothstep(0.35, 0.45, fx.pass(2, at).a); }
        static float strange(float d, float rest) { return smoothstep(0.05, 0.16, d - 1.5 * rest); }
        static float differs(FX fx, int i, float2 at) { float4 b = fx.pass(3, at); return strange(most(float4(moment(fx, i, at).rgb - b.rgb, 0.0)), b.a); }
        // How much around here is unlike anything the still picture shows nearby. A camera that sways a little only moves colors to the side, so it does no harm.
        static float nearby(FX fx, int i) {
          float s = 0.0, wide = 2.0 + 4.0 * float(max(i, 1)), all_ = max(9.0, 4.0 / fx.px); // in a small picture a cell of this step covers more
          for (int k = 0; k < 8; k++) {
            float2 at = fx.uv + turn(float2(k & 1 ? all_ : 0.33 * all_, 0.0), float(k) * 0.7854) * fx.unit(); float3 c = moment(fx, i, at).rgb; float4 b = fx.pass(3, at); float d = most(float4(c - b.rgb, 0.0));
            for (int j = 0; j < 8 && d > 0.05; j++) d = min(d, most(float4(c - fx.pass(3, at + turn(float2(j & 1 ? wide : 0.5 * wide, 0.0), float(j) * 0.7854 + 0.3) * fx.unit()).rgb, 0.0)));
            s += 0.125 * strange(d, b.a) * known(fx, at);
          }
          return s;
        }
        // Where something moves, at four moments. The second round closes holes: what has a moving thing on nearly all sides belongs to it, even if it looks like the background (dark hair in front of a dark house).
        // People are often cut off by the lower border of the picture: there it counts as a side too, if the thing reaches it on the left and on the right.
        static float4 four(FX fx, P p, int i) {
          if (p.blend > 0 || i > p.copies) return 0.0;
          if (fx.iter == 0) return float4(nearby(fx, i), i < 8 ? float3(nearby(fx, i + 1), nearby(fx, i + 2), nearby(fx, i + 3)) : float3(0.0));
          float4 n = 0.0, left = 0.0, right = 0.0; float reach[18]; for (int j = 0; j < 18; j++) reach[j] = 9.0 * float(j + 1) * (1.0 + 0.05 * float(j + 1));
          for (int j = 0; j < 36; j++) { float2 at = float2(reach[j / 2] * fx.unit().x, 1.0 - (j & 1 ? 80.0 : 12.0) * fx.unit().y); left = max(left, fx.prev(float2(fx.uv.x - at.x, at.y))); right = max(right, fx.prev(float2(fx.uv.x + at.x, at.y))); }
          float4 cut = min(left, right);
          for (int k = 0; k < 12; k++) {
            float2 d = turn(float2(1.0, 0.0), (float(k) + 0.5) * TAU / 12.0) * fx.unit(); float4 hit = 0.0;
            for (int j = 0; j < 18; j++) { float2 at = fx.uv + d * reach[j]; if (at.y > 1.0) { hit = max(hit, cut); break; } hit = max(hit, fx.prev(at)); }
            n += smoothstep(0.4, 0.6, hit);
          }
          return max(fx.prev(), smoothstep(8.5, 10.5, n));
        }
        float4 moved(FX fx, P p) { return four(fx, p, 0); }
        float4 moved2(FX fx, P p) { return four(fx, p, 4); }
        float4 moved3(FX fx, P p) { return four(fx, p, 8); }
        // Exact at the outline, without holes inside.
        static float solid(FX fx, int i, float2 at) { float around = fx.pass(4 + i / 4, at)[i & 3]; if (around < 0.12) return 0.0; return max(differs(fx, i, at) * known(fx, at) * smoothstep(0.12, 0.4, around), smoothstep(0.62, 0.9, around)); }
        // Where copy i takes its picture from.
        static float2 place(FX fx, P p, int i) {
          float k = float(i + 1); float2 q = (fx.centered() - float2(cos(p.angle), sin(p.angle)) * p.shift * k / fx.size.y) / pow(1.0 + p.grow, k); return fx.uncentered(q, float2(0.5));
        }
        static float4 paint(P p, float4 c, int i) {
          if (p.color == 0) return c;
          float3 v = plain(c); float3 k = p.color == 1 ? p.tint.rgb : saturate(rainbow(float(i) / 8.0 + 0.95) * 1.15); return premul(k * (0.22 + 0.95 * sqrt(luma(v))), c.a);
        }
        float4 effect(FX fx, P p) {
          float4 c = fx.src(), s = c, light = c; bool cut = cutout(fx), things = p.blend == 0 && !cut; float total = 1.0, calm_ = 0.0; if (cut && p.blend == 0) s = 0.0;
          // Where the camera moves too, nothing is calm: then there are no things to cut out, and the copies lighten the picture.
          if (things) { for (int k = 0; k < 9; k++) calm_ += fx.pass(1, (float2(k % 3, k / 3) + 0.5) / 3.0).a / 9.0; calm_ = smoothstep(0.25, 0.45, calm_); }
          for (int i = p.copies - 1; i >= 0; i--) { // the oldest first
            float2 at = place(fx, p, i); float in_ = fx.margin ? 1.0 : fx.inside(at), w = pow(1.0 - p.fade, float(i + 1)) * in_, is = things ? solid(fx, i + 1, at) : 1.0;
            if (w <= 0.0 || (is <= 0.0 && calm_ >= 1.0)) continue;
            float4 e = paint(p, fx.echo(i, at), i); light = max(light, e * w);
            if (p.blend == 2) s.rgb = min(s.rgb, mix(float3(1.0), e.rgb, w * e.a));
            else if (p.blend == 3) { s += e * w; total += w; }
            else if (cut) s = over(e * w, s);
            else if (p.blend == 0) s = mix(s, e, w * is);
          }
          if (p.blend > 0) return p.blend == 1 ? light : s / total;
          if (cut) return over(c, s);
          return mix(light, mix(s, c, solid(fx, 0, fx.uv)), calm_); // today's things stand in front of the copies
        }
        """)

    static let slitScan = EffectDef(
        "slitScan", "Slit Scan", .time,
        about: "Different parts of the picture show different moments, so whatever moves bends, twists and stretches like rubber while still things stay as they are.",
        tags: ["time displacement", "time warp", "rolling shutter", "twist", "corkscrew", "stretch", "delay", "wave", "bars", "surreal", "warp", "scan", "melt", "glitchy", "funny"],
        params: [
            .number("time", "Time Span", 0.8, 0.05...8, .seconds, "How long ago the oldest part of the picture is", slider: 0.1...3),
            .choice("shape", "Shape", "lines", [("lines", "Lines"), ("rings", "Rings"), ("fan", "Fan"), ("light", "By Brightness"), ("clouds", "Clouds")], "How the moments are spread over the picture; with By Brightness dark places lag behind"),
            .angle("angle", "Direction", 90, "Lines: where the past lies, 90 is below. Fan: where it starts").when("shape", "lines", "fan"),
            .integer("waves", "Waves", 0, 0...12, "How often time runs there and back; at 0 it runs through once"),
            .number("speed", "Travel", 0.25, -4...4, .times, "How fast waves and clouds travel", slider: -1...1),
            .integer("strips", "Strips", 0, 0...80, "Cuts the picture into strips with one moment each; 0 is smooth"),
            .toggle("flip", "Turn Around", false, "The past comes first"),
        ],
        presets: [
            EffectPreset("Corkscrew", ["time": 1.2]),
            EffectPreset("Rubber Waves", ["time": 0.6, "waves": 3, "speed": 0.4]),
            EffectPreset("Ripples in Time", ["time": 0.7, "shape": "rings", "waves": 3, "speed": 0.5]),
            EffectPreset("Time Bars", ["time": 1.4, "angle": 0, "strips": 9]),
            EffectPreset("Melting", ["time": 0.8, "shape": "light"]),
        ],
        passes: [.blur(scale: 0.125) { _ in 60 }, .run("sheet", scale: 0.75), .run("small", scale: 0.1875), .run("back", scale: 0.25), .run("search", scale: 0.0625), .run("refine", scale: 0.125), .run("pick", scale: 0.25), .run("effect")],
        memory: .frames { p, _, _ in (1...8).map { -Double($0) * p["time"] / 8 } },
        margin: { _ in 4 }, stage: .walking,
        // Fading from one moment to the next would show moving things twice. So it finds out how they move in between, and puts every spot where it was at its own time.
        // Steps: 0 soft picture (for By Brightness), 1 sheet, 2 small, 3 back, 4 search, 5 refine, 6 pick.
        shader: moments + """
        // Which moment this spot shows, 0 (now) to 8.
        static float when(FX fx, P p) {
          float2 q = fx.centered(), d = float2(cos(p.angle), sin(p.angle)); float aspect = fx.size.x / fx.size.y, u;
          if (p.shape == 0) u = 0.5 + dot(q, d) / (abs(d.x) * aspect + abs(d.y));
          else if (p.shape == 1) u = length(q) / length(float2(0.5 * aspect, 0.5));
          else if (p.shape == 2) u = fract((atan2(q.y, q.x) - p.angle) / TAU);
          else if (p.shape == 3) u = 1.0 - luma(fx.pass(0, fx.uv).rgb);
          else u = smoothstep(0.25, 0.75, fbm(q * 2.6 + float2(0.0, fx.time * p.speed * 0.4) + fract(fx.seed * 0.137) * 20.0, 3));
          u = saturate(u); if (p.strips > 0) u = p.strips == 1 ? 0.5 : floor(min(u, 0.9999) * float(p.strips)) / float(p.strips - 1);
          if (p.waves > 0) u = 0.5 - 0.5 * cos(TAU * (float(p.waves) * u - (p.shape == 4 ? 0.0 : fx.time * p.speed)));
          return 8.0 * (p.flip ? 1.0 - u : u);
        }
        // All 9 moments small, side by side in one picture, to find out how things move. Every tile starts on a whole pixel, so still things look exactly alike in all of them.
        struct Tile { int i; float2 at, r; }; // which moment, where in it, and a quarter of a pixel
        static Tile tile(FX fx) { float2 t = fx.map(fx.uv), n = round(1.0 / float2(dfdx(t.x), dfdy(t.y))), one = floor(n / 3.0), at = floor(t * n), k = min(floor(at / one), 2.0); return {int(k.x + 3.0 * k.y), ((at - k * one + 0.5) / one - fx.padO) / fx.padS, 0.25 / one / fx.padS}; }
        static float4 seen(FX fx, int sheet_, int i, float2 at) {
          float2 n = float2(fx.passT[sheet_].get_width(), fx.passT[sheet_].get_height()), one = floor(n / 3.0);
          return fx.passT[sheet_].sample(smpClamp, (clamp(fx.map(at) * one, 0.5, one - 0.5) + float2(i % 3, i / 3) * one) / n);
        }
        static float4 oneOf(FX fx, int i, float2 at) { for (int j = 0; j < 9; j++) if (j == i) return moment(fx, j, at); return 0.0; } // faster than an index that differs from pixel to pixel
        float4 sheet(FX fx, P p) { Tile t = tile(fx); float2 q = float2(t.r.x, -t.r.y); return 0.25 * (oneOf(fx, t.i, t.at + t.r) + oneOf(fx, t.i, t.at - t.r) + oneOf(fx, t.i, t.at + q) + oneOf(fx, t.i, t.at - q)); }
        float4 small(FX fx, P p) { Tile t = tile(fx); float2 q = float2(t.r.x, -t.r.y); return 0.25 * (seen(fx, 1, t.i, t.at + t.r) + seen(fx, 1, t.i, t.at - t.r) + seen(fx, 1, t.i, t.at + q) + seen(fx, 1, t.i, t.at - q)); }
        // The background: what stands here most of the time.
        float4 back(FX fx, P p) {
          float4 c[9]; float best = -1.0; int t = 0; for (int i = 0; i < 9; i++) c[i] = seen(fx, 1, i, fx.uv);
          for (int i = 0; i < 9; i++) { float s = 0.0; for (int j = 0; j < 9; j++) s += saturate(1.0 - 8.0 * most(c[i] - c[j])); if (s > best) { best = s; t = i; } }
          return c[t];
        }
        constant float2 AROUND[9] = {{0, 0}, {0.7, 0.7}, {-0.7, 0.7}, {-0.7, -0.7}, {0.7, -0.7}, {1, 0}, {0, 1}, {-1, 0}, {0, -1}};
        // Finds out how things move here from one moment to the next (in reference pixels), so that each spot can show the time in between.
        struct Move {
          FX fx; int k, from; float f, low_; float2 wide; float3 best; bool rests; // nothing moves here
          Move(FX fx, P p, int from, float r): fx(fx), from(from), low_(9.0), wide(r * fx.unit()), best(0.0) { float m = when(fx, p); k = min(int(m), 7); f = m - float(k); rests = f < 0.002 || f > 0.998 || test(0.0) < 0.003; }
          void take(float s, float3 way) { if (s < low_) { low_ = s; best = way; } }
          // A way is good if both moments show the same along it. If that is not the background, a thing passes here and stands in front of all else.
          float test(float2 v) {
            float miss = 0.0, thing = 0.0; float2 a = fx.uv - v * f * fx.unit(), b = fx.uv + v * (1.0 - f) * fx.unit();
            for (int j = 0; j < 5; j++) { float2 o = AROUND[j] * wide; float4 c = seen(fx, from, k, a + o), d = seen(fx, from, k + 1, b + o); miss += 0.2 * most(c - d); thing += 0.2 * min(most(c - fx.pass(3, a + o)), most(d - fx.pass(3, b + o))); }
            take(miss + 0.0002 * length(v) + mix(dot(v, v) > 0.0 ? 0.06 : 0.0, -0.3, smoothstep(0.0, 0.06, thing - 1.5 * miss)), float3(v, 0.0)); return max(miss, 0.3 * thing);
          }
          // A spot that something just left or is about to cover: only one of the two moments shows the background.
          void bare() { float4 c = fx.pass(3, fx.uv); float a = most(seen(fx, from, k, fx.uv) - c), b = most(seen(fx, from, k + 1, fx.uv) - c); take(0.04 + min(a, b), float3(0.0, 0.0, a < b ? -1.0 : 1.0)); }
        };
        // The way, first roughly over a wide area, then finer from the best ways around, last for every few pixels. The third number says that only one moment is right (-1 the nearer, 1 the older).
        float4 search(FX fx, P p) {
          Move m(fx, p, 2, 20.0); if (m.rests) return float4(0.0, 0.0, 0.0, 1.0);
          for (int y = -5; y <= 5; y++) for (int x = -5; x <= 5; x++) { float2 i = float2(x, y); if (dot(i, i) < 32.0) m.test(i * (14.0 + 3.0 * abs(i))); }
          return float4(m.best, 1.0);
        }
        static float2 found(FX fx, int step_, float2 off) { return fx.passT[step_].sample(smpNearest, fx.map(fx.uv + off * fx.unit())).xy; }
        float4 refine(FX fx, P p) {
          Move m(fx, p, 1, 12.0); if (m.rests) return float4(0.0, 0.0, 0.0, 1.0); for (int j = 0; j < 5; j++) m.test(found(fx, 4, AROUND[j] * 14.0));
          for (int r = 0; r < 4; r++) { float2 from = m.best.xy; for (int j = 1; j < 5; j++) m.test(from + AROUND[r & 1 ? j + 4 : j] * 12.0 / float(1 << r)); }
          return float4(m.best, 1.0);
        }
        float4 pick(FX fx, P p) { Move m(fx, p, 1, 5.0); if (m.rests) return float4(0.0, 0.0, 0.0, 1.0); for (int j = 1; j < 9; j++) m.test(found(fx, 5, AROUND[j] * (j < 5 ? 6.0 : 14.0))); m.bare(); return float4(m.best, 1.0); }
        // What a spot shows if things move that way, and how well both moments agree.
        static float4 shown(FX fx, int k, float f, float3 v, thread float& fits) {
          v.xy *= fx.unit(); float4 a = oneOf(fx, k, fx.uv - v.xy * f), b = oneOf(fx, k + 1, fx.uv + v.xy * (1.0 - f));
          fits = v.z == 0.0 ? exp(-10.0 * most(a - b)) : 0.5; return mix(a, b, v.z == 0.0 ? smoothstep(0.2, 0.8, f) : step(0.0, v.z));
        }
        float4 effect(FX fx, P p) {
          float m = when(fx, p); int k = min(int(m), 7); float f = m - float(k), fits, all_ = 0.0; if (f < 0.002) return oneOf(fx, k, fx.uv); if (f > 0.998) return oneOf(fx, k + 1, fx.uv);
          texture2d<float> t = fx.passT[6]; float2 n = float2(t.get_width(), t.get_height()), at = fx.map(fx.uv) * n - 0.5, i = floor(at), w = at - i; float4 s = 0.0;
          float3 v[4]; for (int j = 0; j < 4; j++) v[j] = t.sample(smpNearest, (i + float2(j & 1, j >> 1) + 0.5) / n).xyz;
          if (all(v[0] == v[1]) && all(v[0] == v[2]) && all(v[0] == v[3])) return shown(fx, k, f, v[0], fits);
          for (int j = 0; j < 4; j++) { float4 c = shown(fx, k, f, v[j], fits); float near = (j & 1 ? w.x : 1.0 - w.x) * (j >> 1 ? w.y : 1.0 - w.y) * fits + 1e-4; s += near * c; all_ += near; }
          return s / all_;
        }
        """)

    static let ghostFrames = EffectDef(
        "ghostFrames", "Double Exposure", .time,
        about: "Lays a moment ago over now in another color: whatever stands still looks normal, whatever moves splits into two or three colors.",
        tags: ["time split", "color split", "anaglyph", "red cyan", "rgb delay", "ghost", "overlay", "music video", "double exposure", "color ghosts", "ghosts", "rgb split", "echo", "blend"],
        params: [
            .percent("amount", "Color", 100, 0...100, "At 0 both moments keep their natural colors"),
            .number("delay", "Delay", 0.16, 0.02...3, .seconds, "How long ago the other moment was", slider: 0.03...0.6),
            .choice("look", "Moments", "two", [("two", "Two"), ("three", "Three")], "Three splits movement into red, green and blue"),
            .color("tint", "Color of the Past", "#FF1E46", "Now gets the opposite color, so that both add up to the real one").when("look", "two"),
            .px("soft", "Soft Past", 0, 0...200, "Blurs the moment ago", slider: 0...60),
            .percent("grow", "Grow", 0, -50...100, "Makes the moment ago larger, so still things split a little too"),
            .px("shift", "Shift", 0, -500...500, "Moves the moment ago to the side", slider: -100...100),
        ],
        presets: [
            EffectPreset("Three Moments", ["look": "three", "delay": 0.1]),
            EffectPreset("Violet Memory", ["tint": "#8A2BFF", "delay": 0.4, "soft": 14, "grow": 4]),
            EffectPreset("Sunburst", ["tint": "#FF8A00", "delay": 0.25, "grow": 8]),
            EffectPreset("Plain Ghost", ["amount": 0, "delay": 0.3]),
        ],
        passes: [.run("past"), .blur { $0["soft"] }, .run("effect")],
        memory: .frames { p, _, _ in p.text("look") == "three" ? [-p["delay"], -2 * p["delay"]] : [-p["delay"]] },
        margin: { p in 4 + abs(p["shift"]) * 2 + 2 * p["soft"] + 6 * abs(p["grow"]) },
        shader: """
        // The moments ago, each where it belongs. For two: its picture; for three: green from the nearer one, red from the older one.
        static float4 moment(FX fx, P p, int i) { float2 q = (fx.centered() - float2(p.shift * float(i + 1) / fx.size.y, 0.0)) / pow(1.0 + p.grow, float(i + 1)); return fx.echo(i, fx.uncentered(q, float2(0.5))); }
        float4 past(FX fx, P p) { float4 a = moment(fx, p, 0); if (p.look == 0) return a; float4 b = moment(fx, p, 1); return float4(b.r, a.g, 0.5 * (a.b + b.b), max(a.a, b.a)); }
        float4 effect(FX fx, P p) {
          float4 now = fx.src(), then = p.soft > 0.0 ? fx.pass(1, fx.uv) : fx.pass(0, fx.uv);
          float3 share = p.look == 1 ? float3(1.0, 1.0, 0.0) : p.tint.rgb / max(max3(p.tint.r, p.tint.g, p.tint.b), 0.01); share = mix(float3(0.5), share, p.amount); // how much of each color comes from the past
          return float4(mix(now.rgb, then.rgb, share), max(now.a, then.a * max3(share.r, share.g, share.b)));
        }
        """)
}
