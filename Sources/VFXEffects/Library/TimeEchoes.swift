import Foundation
import VFXCore

/// Effects that show several moments at once.
extension TimeEffects {
    static let echo = EffectDef(
        "motionEcho", "Motion Echo", .time,
        about: "Up to 8 earlier copies of what moves stand behind it, like a sports photo that shows a whole jump in one picture; the copies can fade, grow, wander off and take on colors.",
        tags: ["multiple exposure", "clones", "copies", "repeat", "sequence", "delay", "stroboscopic", "dance", "tunnel"],
        params: [
            .integer("copies", "Copies", 5, 1...8),
            .number("delay", "Delay", 0.15, 0.02...3, .seconds, "Time from one copy to the next", slider: 0.03...0.6),
            .percent("fade", "Fade", 22, 0...95, "How much weaker each older copy is"),
            .choice("blend", "Show", "moving", [("moving", "Moving Things"), ("lighten", "Whole Picture, Lighten"), ("darken", "Whole Picture, Darken"), ("blend", "Whole Picture, See-Through")],
                    "Moving Things is for a camera that stands still; titles and cutouts get whole copies behind them"),
            .percent("grow", "Grow", 0, -50...100, "How much larger each older copy is"),
            .px("shift", "Shift", 0, 0...1000, "How far each copy moves away from the one before", slider: 0...200),
            .angle("angle", "Shift Direction", 180, "0 is to the right, 90 down"),
            .choice("color", "Copy Colors", "own", [("own", "Their Own"), ("one", "One Color"), ("rainbow", "Rainbow")]),
            .color("tint", "Color", "#FF2E93").when("color", "one"),
        ],
        presets: [
            EffectPreset("Sequence Photo", ["copies": 8, "delay": 0.28, "fade": 0]),
            EffectPreset("Quick Ghosts", ["copies": 4, "delay": 0.07, "fade": 30]),
            EffectPreset("Neon Dancer", ["copies": 7, "delay": 0.1, "fade": 12, "color": "rainbow"]),
            EffectPreset("Tunnel", ["copies": 8, "delay": 0.05, "fade": 18, "blend": "lighten", "grow": 14]),
            EffectPreset("Paper Chain", ["copies": 6, "delay": 0.12, "fade": 10, "shift": 90, "color": "one"]),
        ],
        passes: [.run("calm", scale: 0.125), .blur(scale: 0.125) { _ in 95 }, .run("plate", scale: 0.125, times: { $0.text("blend") == "moving" ? 30 : 1 }), .run("still"), .run("moved", scale: 0.25, times: { _ in 2 }), .run("moved2", scale: 0.25, times: { _ in 2 }), .run("moved3", scale: 0.25, times: { _ in 2 }), .run("effect")],
        memory: .frames { p, _, _ in (1...(p.text("blend") == "moving" ? 8 : max(1, Int(p["copies"])))).map { -Double($0) * p["delay"] } },
        margin: { p in min(1200, 4 + p["copies"] * p["shift"] + 300 * max(0, pow(1 + p["grow"] / 100, p["copies"]) - 1)) },
        shader: """
        static float most(float4 d) { d = abs(d); return max(max3(d.r, d.g, d.b), d.a); }
        // Something cut out has clear corners; a picture fills them.
        static bool cutout(FX fx) { return fx.margin && fx.src(float2(0.02)).a + fx.src(float2(0.98)).a + fx.src(float2(0.02, 0.98)).a + fx.src(float2(0.98, 0.02)).a < 3.0; }
        static float4 moment(FX fx, int i, float2 at) { return i == 0 ? fx.src(at) : fx.echo(i - 1, at); }
        static float4 coarse(FX fx, int i) { float2 r = 2.0 * fx.texel(); return 0.25 * (moment(fx, i, fx.uv + r) + moment(fx, i, fx.uv - r) + moment(fx, i, fx.uv + float2(r.x, -r.y)) + moment(fx, i, fx.uv - float2(r.x, -r.y))); }
        // The picture where nothing moves; alpha says how still it is there.
        float4 calm(FX fx, P p) {
          if (p.blend > 0) return 0.0;
          float4 c[9], s = 0.0; float d = 0.0; for (int i = 0; i < 9; i++) { c[i] = coarse(fx, i); s += c[i] / 9.0; }
          for (int i = 0; i < 9; i++) d = max(d, most(c[i] - s)); d = 1.0 - smoothstep(0.03, 0.12, d); return float4(s.rgb * d, d);
        }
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
            for (int i = 0; i < 9; i++) { float s = 0.0; for (int j = 0; j < 9; j++) s += saturate(1.0 - 8.0 * most(c[i] - c[j])); if (s > best) { best = s; t = i; } }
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
          for (int i = 0; i < 9; i++) { float s = 0.0; for (int j = 0; j < 9; j++) s += (clear[j] + 0.02) * saturate(1.0 - 8.0 * most(float4(c[i] - c[j], 0.0))); if (s > best) { best = s; t = i; } }
          // Unlike its neighbors: is it like what covers them at other moments, has it at least been covered itself, is it calm around, or is there no telling?
          float off = 9.0, thing = 9.0, spread = 0.0;
          for (int k = 0; k < 8; k++) if (was[k].a > 0.0) {
            off = min(off, most(float4(c[t] - was[k].rgb, 0.0)));
            for (int i = 0; i < 9; i++) { float3 m = moment(fx, i, at[k]).rgb; if (most(float4(m - was[k].rgb, 0.0)) > 0.12) thing = min(thing, most(float4(m - c[t], 0.0))); }
          }
          for (int i = 0; i < 9; i++) spread = max(spread, most(float4(c[i] - c[t], 0.0)));
          if (off > 0.12 && thing < 0.10) return float4(sum / n, 0.5);
          return float4(c[t], off > 0.12 && fx.pass(1, fx.uv).a < 0.7 ? 0.2 : 1.0 + float(t) / 16.0);
        }
        // The same in full detail: each spot from the moment chosen for its cell or one next to it, whichever fits best.
        float4 still(FX fx, P p) {
          if (p.blend > 0) return fx.src();
          float4 g = fx.pass(2, fx.uv), s = g; float best = cell(fx, fx.passT[2], fx.uv).a > 0.9 ? 9.0 : 0.2;
          for (int k = 0; k < 5; k++) {
            float2 o = float2(k == 1 ? 1.0 : (k == 2 ? -1.0 : 0.0), k == 3 ? 1.0 : (k == 4 ? -1.0 : 0.0)) * 6.0 * fx.texel(); float4 c = cell(fx, fx.passT[2], fx.uv + o); if (c.a < 0.9) continue;
            float4 m = moment(fx, when(c), fx.uv); float d = most(float4(m.rgb - g.rgb, 0.0)) + (k == 0 ? 0.0 : 0.03); if (d < best) { best = d; s = m; }
          }
          return float4(s.rgb, 1.0);
        }
        static float differs(FX fx, int i, float2 at) { return smoothstep(0.05, 0.16, most(float4(moment(fx, i, at).rgb - fx.pass(3, at).rgb, 0.0))); }
        // How much around here is unlike anything the still picture shows nearby. A camera that sways a little only moves colors to the side, so it does no harm.
        static float nearby(FX fx, int i) {
          float s = 0.0, wide = 2.0 + 4.0 * float(max(i, 1));
          for (int k = 0; k < 8; k++) {
            float2 at = fx.uv + turn(float2(k & 1 ? 9.0 : 3.0, 0.0), float(k) * 0.7854) * fx.unit(); float3 c = moment(fx, i, at).rgb; float d = most(float4(c - fx.pass(3, at).rgb, 0.0));
            for (int j = 0; j < 8 && d > 0.05; j++) d = min(d, most(float4(c - fx.pass(3, at + turn(float2(j & 1 ? wide : 0.5 * wide, 0.0), float(j) * 0.7854 + 0.3) * fx.unit()).rgb, 0.0)));
            s += 0.125 * smoothstep(0.05, 0.16, d);
          }
          return s;
        }
        // Where something moves, at four moments. The second round closes holes: what has a moving thing on all sides belongs to it, even if it looks like the background.
        static float4 four(FX fx, P p, int i) {
          if (p.blend > 0 || i > p.copies) return 0.0;
          if (fx.iter == 0) return float4(nearby(fx, i), i < 8 ? float3(nearby(fx, i + 1), nearby(fx, i + 2), nearby(fx, i + 3)) : float3(0.0));
          float4 n = 0.0; for (int k = 0; k < 12; k++) { float2 d = turn(float2(14.0, 0.0), float(k) * TAU / 12.0) * fx.unit(); float4 hit = 0.0; for (int j = 1; j < 9; j++) hit = max(hit, fx.prev(fx.uv + d * float(j))); n += step(0.6, hit); }
          return max(fx.prev(), smoothstep(8.5, 10.5, n));
        }
        float4 moved(FX fx, P p) { return four(fx, p, 0); }
        float4 moved2(FX fx, P p) { return four(fx, p, 4); }
        float4 moved3(FX fx, P p) { return four(fx, p, 8); }
        // Exact at the outline, without holes inside.
        static float solid(FX fx, int i, float2 at) { float around = fx.pass(4 + i / 4, at)[i & 3]; return max(differs(fx, i, at) * smoothstep(0.12, 0.4, around), smoothstep(0.62, 0.9, around)); }
        // Where copy i takes its picture from.
        static float2 place(FX fx, P p, int i) {
          float k = float(i + 1); float2 q = (fx.centered() - float2(cos(p.angle), sin(p.angle)) * p.shift * k / fx.size.y) / pow(1.0 + p.grow, k); return fx.uncentered(q, float2(0.5));
        }
        static float4 paint(P p, float4 c, int i) {
          if (p.color == 0) return c;
          float3 v = plain(c); float3 k = p.color == 1 ? p.tint.rgb : saturate(rainbow(float(i) / 8.0 + 0.95) * 1.15); return premul(k * (0.22 + 0.95 * sqrt(luma(v))), c.a);
        }
        float4 effect(FX fx, P p) {
          float4 c = fx.src(), s = c, light = c; bool cut = cutout(fx); float total = 1.0; if (cut && p.blend == 0) s = 0.0;
          for (int i = p.copies - 1; i >= 0; i--) { // the oldest first
            float2 at = place(fx, p, i); float in_ = fx.margin ? 1.0 : fx.inside(at), w = pow(1.0 - p.fade, float(i + 1)) * in_; float4 e = paint(p, fx.echo(i, at), i); light = max(light, e * w);
            if (p.blend == 2) s.rgb = min(s.rgb, mix(float3(1.0), e.rgb, w * e.a));
            else if (p.blend == 3) { s += e * w; total += w; }
            else if (cut) s = over(e * w, s);
            else if (p.blend == 0) s = mix(s, e, w * smoothstep(0.35, 0.45, fx.pass(2, at).a) * solid(fx, i + 1, at));
          }
          if (p.blend > 0) return p.blend == 1 ? light : s / total;
          if (cut) return over(c, s);
          // Today's things stand in front of the copies. Where the camera moves too, nothing is calm: then lighten.
          s = mix(s, c, solid(fx, 0, fx.uv));
          float calm_ = 0.0; for (int k = 0; k < 9; k++) calm_ += fx.pass(1, (float2(k % 3, k / 3) + 0.5) / 3.0).a / 9.0; return mix(light, s, smoothstep(0.25, 0.45, calm_));
        }
        """)

    static let ghostFrames = EffectDef(
        "ghostFrames", "Double Exposure in Time", .time,
        about: "Lays a moment ago over now in another color: whatever stands still looks normal, whatever moves splits into two or three colors.",
        tags: ["time split", "color split", "anaglyph", "red cyan", "rgb delay", "ghost", "overlay", "music video"],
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
