import VFXCore

/// Film as people met it: the home movie, the reel that burns in the projector, the picture on the wall.
extension RetroEffects {
    static let homeMovie = EffectDef(
        "homeMovie", "Home Movie Film", .retro,
        about: "Small-gauge family film from the sixties and seventies: rounded frame, warm faded color, big grain, light leaks and a jumpy picture.",
        tags: ["8mm", "super 8", "cine film", "vintage", "family", "summer", "memories", "light leak", "sprocket", "warm", "nostalgia", "super eight", "sixties", "seventies", "1970s", "70s", "60s", "wedding", "retro", "family film"],
        params: [
            .percent("age", "Age", 55, 0...100, "How far the colors have faded and how much dirt there is"),
            .choice("frame", "Frame", "rounded", [("rounded", "Rounded"), ("strip", "Film Strip"), ("none", "None")], "The soft dark edge of the camera's window, or the strip of film with its holes"),
            .percent("grain", "Grain", 60, 0...200, "Small film shows large, colorful grain"),
            .percent("softness", "Softness", 45, 0...100, "Small film and cheap lenses are never sharp"),
            .percent("warmth", "Warmth", 55, -100...100, "Right turns golden and red as old film does, left turns blue"),
            .percent("leaks", "Light Leaks", 50, 0...100, "Orange light that got into the camera, most of all where the reel begins and ends"),
            .percent("shake", "Jumpiness", 50, 0...200, "How much the picture hops in the camera"),
            .number("rate", "Frames a Second", 18, 4...60, .fps, "Family cameras took 16 to 18", slider: 8...30),
        ],
        presets: [
            EffectPreset("Summer Holiday", ["age": 45, "warmth": 75, "grain": 50, "leaks": 70]),
            EffectPreset("Fresh From the Lab", ["age": 8, "warmth": 25, "grain": 40, "softness": 30, "leaks": 15, "shake": 30]),
            EffectPreset("Found in the Attic", ["age": 100, "warmth": 60, "grain": 95, "softness": 60, "leaks": 80, "shake": 90]),
            EffectPreset("Film Strip", ["frame": "strip", "age": 50, "leaks": 45, "shake": 35]),
            EffectPreset("Winter Morning", ["age": 55, "warmth": -75, "grain": 65, "leaks": 25]),
        ],
        passes: [.run("gate"), .blur(scale: 0.5, input: 0) { 0.8 + $0["softness"] * 0.055 }, .blur(scale: 0.25, linear: true, input: 0) { _ in 34 }, .run("print")],
        memory: .frames { p, _, t in [RetroKit.hold(p["rate"], t)] },
        animated: true,
        shader: RetroKit.film + """
        // One frame of film in square coordinates: xy its middle, zw half its size.
        static float4 window_(FX fx, P p) {
          float2 whole = float2(fx.aspect, 1.0) * 0.5;
          if (p.frame == 1 && !fx.margin) { float side = 0.30 * min(1.0, fx.aspect / 1.4); return float4(side * 0.5 - 0.01, 0.0, whole.x - side * 0.5 - 0.02, 0.462); }
          return float4(0.0, 0.0, whole - 0.020);
        }
        static float2 jump(FX fx, P p, float n) {
          float2 w = weave(fx, n) * 1.3; if (hash11(n + 0.7) > 0.95) w.y += (hash11(n + 0.9) - 0.5) * 60.0;
          return w * p.shake / 1080.0;
        }
        float4 gate(FX fx, P p) {
          float n = filmFrame(fx, p.rate); float4 w = window_(fx, p); float2 q = fx.centered() + jump(fx, p, n) - w.xy;
          if (p.frame != 1 || fx.margin) return fx.echo(0, fx.uv + jump(fx, p, n) / float2(fx.aspect, 1.0));
          // A strip shows the frames before and after, too.
          q.y -= round(q.y / 0.965) * 0.965; float zoom = max(2.0 * w.z / fx.aspect, 2.0 * w.w);
          return fx.echo(0, q / (float2(fx.aspect, 1.0) * zoom) + 0.5);
        }
        // Light that got in at the side, a different flame on every frame. It floods the first and the last moments of the reel.
        static float3 leak(FX fx, P p, float n) {
          float t = fx.time, ends = max(exp(-t * 1.5), exp(-(fx.duration - t) * 1.5)), k = p.leaks * (0.18 + 0.26 * vnoise(float2(t * 0.7, 2.0)) + 1.5 * ends) * (0.8 + 0.4 * hash11(n + 0.2));
          float side = hash11(fx.seed * 0.37 + 0.5) < 0.5 ? fx.uv.x : 1.0 - fx.uv.x, y = fx.uv.y - 0.5;
          float reach = k * (0.50 + 0.9 * vnoise(float2(fx.uv.y * 1.6 + t * 0.6, t * 0.9)) + 0.18 * (hash11(n) - 0.5)) * (1.0 - 1.2 * y * y), d = side / max(reach, 1e-3);
          float heat = exp(-2.2 * d * d) * min(1.0, k * 2.2);
          return float3(1.00, 0.27, 0.05) * heat + float3(0.6, 0.56, 0.14) * heat * heat + float3(0.3, 0.6, 0.7) * pow(heat, 5.0) * min(1.0, k);
        }
        float4 print(FX fx, P p) {
          float n = filmFrame(fx, p.rate), t = fx.time; bool strip = p.frame == 1 && !fx.margin;
          float2 q = fx.centered(), move = jump(fx, p, n); float4 w = window_(fx, p);
          float4 c = mix(fx.pass(0, fx.uv), fx.pass(1, fx.uv), 0.25 + 0.75 * saturate(p.softness * 2.0)); float a = c.a;
          float3 v = plain(c), glow = plain(fx.pass(2, fx.uv));
          v = mix(v, blendScreen(v, glow * glow * float3(1.0, 0.62, 0.42)), 0.42);

          // Reversal stock is contrasty and loves red. With the years its blacks go brown, its whites cream and its blues dull.
          v *= 1.0 + 0.14 * (vnoise(float2(t * 1.9, 4.0)) - 0.5) + 0.07 * (hash11(n) - 0.5);
          v = mix(v, smoothstep(-0.02, 0.98, v), 0.65 - 0.25 * p.age); v = saturateColor(v, 1.25 - 0.45 * p.age);
          v.b = mix(v.b, dot(v, float3(0.25, 0.65, 0.10)), 0.30 * p.age);
          float3 low = float3(0.200, 0.105, 0.092) * p.age, high_ = 1.0 - float3(0.0, 0.05, 0.20) * p.age; v = low + v * (high_ - low);
          v *= 1.0 + p.warmth * float3(0.13, 0.015, -0.17);
          float3 g = grain(fx, 4.6, 0.65, n); v += mix(float3(g.x), g, 0.4) * p.grain * 0.24 * grainy(luma(v));
          float2 e = q - w.xy; float corner = length(e / w.zw); v *= 1.0 - 0.30 * smoothstep(0.65, 1.45, corner);

          float dirt = 0.12 + 0.75 * p.age; float2 line = scratches(fx, dirt * 0.45, 1.5, n);
          float dark = max(max(speck(fx, n + 0.5, 90.0, dirt * 0.10, 1.7), speck(fx, n + 0.7, 260.0, dirt * 0.32, 3.4)), max(hair(fx, floor(n / 11.0) + 0.6, dirt * 0.4, 4.4), line.y * 0.7));
          float light = max(speck(fx, n, 80.0, dirt * 0.09, 1.6), line.x * 0.8);
          v = mix(mix(v, float3(0.05, 0.03, 0.025), dark * 0.85), float3(1.0, 0.97, 0.88), light * 0.85);
          v = blendScreen(saturate(v), saturate(leak(fx, p, n)));

          if (strip) { // unexposed film is black; the light of the scanner comes through the holes and creeps into the edges
            float2 f = q + move; f.y -= round(f.y / 0.965) * 0.965; float left = -0.5 * fx.aspect, wide = (w.x - w.z) - left, d = sdBox(f - w.xy, w.zw, 0.045);
            float hole = sdBox(f - float2(left + wide * 0.47, 0.0), float2(0.30, 0.42) * wide, 0.10 * wide);
            v = mix(v, float3(0.030, 0.018, 0.014) + g.x * 0.012, smoothstep(-0.006, 0.006, d + (vnoise(f * 30.0 + n) - 0.5) * 0.004));
            v += float3(0.9, 0.36, 0.12) * exp(-max(hole, 0.0) * 26.0) * 0.55 + float3(0.5, 0.2, 0.07) * exp(-max(hole, 0.0) * 7.0) * 0.30;
            v = mix(v, float3(1.0, 0.965, 0.88), smoothstep(0.004, -0.004, hole + (vnoise(f * 40.0) - 0.5) * 0.004)); a = 1.0;
          } else if (p.frame == 0 && !fx.margin) { // the window in the camera: rounded, soft, with fluff on its edges
            float d = sdBox(q, w.zw, 0.062) + (vnoise(q * 9.0 + 3.0) - 0.5) * 0.004 + 0.010 * pow(vnoise(q * 34.0 + 9.0), 5.0);
            v *= smoothstep(0.009, -0.013, d);
          }
          return premul(saturate(v), a);
        }
        """)

    static let filmBurn = EffectDef(
        "filmBurn", "Film Burn", .retro,
        about: "The film gets stuck in front of the hot lamp and melts away in a glowing, bubbling burn; keyframe Burn to let it eat the whole picture.",
        tags: ["fire", "melt", "burning", "projector", "transition", "reel", "ending", "orange", "burned", "melting film", "end of reel", "heat", "light leak"],
        params: [
            .percent("amount", "Burn", 43, 0...100, "How much of the picture is gone. Keyframe it from 0 to 100"),
            .choice("start", "Starts", "side", [("side", "From a Side"), ("spot", "From a Spot")], "Where the film catches fire"),
            .angle("angle", "Direction", 160, "The way it eats; 0 goes to the right").when("start", "side"),
            .spot("center", "Center", 56, 46, "Where the first hole melts open").when("start", "spot"),
            .percent("rough", "Unevenness", 55, 0...100, "How ragged the edge of the burn is"),
            .percent("melt", "Melting", 55, 0...100, "How much the picture runs and bends near the heat"),
            .percent("glow", "Glow", 60, 0...200, "Light from the burning edge"),
            .choice("inside", "Left Behind", "light", [("light", "Lamp Light"), ("black", "Black"), ("clear", "Clear")], "What shows where the film is gone. Clear lets the clip below through"),
            .number("speed", "Speed", 1, 0...10, .times, "How fast the edge boils", slider: 0...4),
        ],
        presets: [
            EffectPreset("Hot Spot", ["start": "spot", "amount": 48, "rough": 60, "melt": 80]),
            EffectPreset("Last Seconds", ["amount": 66, "rough": 80, "melt": 70, "glow": 110]),
            EffectPreset("Smoldering", ["amount": 38, "rough": 75, "glow": 35, "inside": "black", "speed": 0.6]),
            EffectPreset("Burn Through", ["start": "spot", "amount": 52, "rough": 70, "inside": "clear", "glow": 80]),
        ],
        passes: [.run("field", scale: 0.5), .run("fire", scale: 0.5), .blur(scale: 0.25, linear: true) { 26 + $0["glow"] * 0.3 }, .run("burn")],
        animated: true,
        shader: """
        // x: how far the burn is away, in picture heights, negative where the film melts. y: shreds, z: bubbles, w: their walls.
        float4 field(FX fx, P p) {
          float2 q = fx.centered(), own = hash21(fx.seed * 0.37 + 1.0) * 40.0; float t = fx.time * p.speed, far, d;
          float before = 0.26 + 0.30 * p.rough, after = 0.24 + 0.30 * p.rough; // so that 0 leaves the picture alone and 100 leaves nothing of it
          if (p.start == 0) {
            float2 dir = float2(cos(p.angle), sin(p.angle)); far = 0.5 * (abs(dir.x) * fx.aspect + abs(dir.y));
            d = dot(q, dir) + far + before - p.amount * (2.0 * far + before + after);
          } else {
            float2 c = (p.center - 0.5) * float2(fx.aspect, 1.0); far = length(abs(c) + float2(fx.aspect, 1.0) * 0.5) * 1.1;
            d = length((q - c) * float2(1.0, 1.1)) + before - p.amount * (far + before + after);
          }
          float2 r = q + own + noise2(float3(q * 2.4 + own, t * 0.10)) * 0.10;
          float big = fbm(float3(r * 2.3, t * 0.09), 3) - 0.5, small = fbm(float3(r * 8.0, t * 0.22), 3) - 0.5;
          // Bubbles rise in the hot film and burst.
          float4 b = cells(r * 8.0 + float2(0.0, t * 0.06), 0.9); float life = fract(hash12(b.zw) * 7.0 + t * (0.16 + 0.2 * hash12(b.zw + 3.0))), round_ = smoothstep(0.5 * life, 0.5 * life - 0.18, b.x) * (1.0 - life * life);
          float4 fine = cells(r * 21.0 + 7.0 + small * 2.0, 1.0); // each bubble has its own size
          float wall = 0.65 * smoothstep(0.10, 0.62, b.x / (0.45 + 0.9 * hash12(b.zw + 5.0))) + 0.45 * smoothstep(0.10, 0.60, fine.x / (0.4 + 1.0 * hash12(fine.zw + 5.0)));
          d += p.rough * (big * 0.62 + small * 0.30) - round_ * 0.050 * p.rough;
          return float4(d, small + 0.35 * big, round_, wall);
        }
        // The lamp behind it, linear. Molten film is brown where it is thick, then orange and yellow, and full of bubbles with thicker walls.
        float4 fire(FX fx, P p) {
          float4 f = fx.pass(0, fx.uv); float k = -f.x, there = smoothstep(-0.003, 0.010, k), t = fx.time;
          float thick = (2.3 * exp(-k * k * 260.0) + 1.35 * exp(-k * 8.0)) * (0.40 + 0.80 * f.w) + 1.6 * smoothstep(0.02, 0.22, f.y) * exp(-k * 4.0) + 0.12 * f.w * exp(-k * 2.0);
          float3 c = float3(1.22, 1.10, 0.94) * exp(-float3(0.24, 1.25, 4.0) * thick) * (1.0 + 0.12 * (vnoise(float2(t * 9.0, 1.0)) - 0.5));
          if (p.inside > 0) { float ash = smoothstep(0.17, 0.03, k + f.y * 0.35); there *= ash; c = c * ash * float3(1.1, 0.8, 0.6); }
          return float4(c * there, there);
        }
        float4 burn(FX fx, P p) {
          float2 u = 6.0 * fx.unit(); float4 f = fx.pass(0, fx.uv); float d = f.x;
          float2 grow = float2(fx.pass(0, fx.uv + float2(u.x, 0)).x - fx.pass(0, fx.uv - float2(u.x, 0)).x, fx.pass(0, fx.uv + float2(0, u.y)).x - fx.pass(0, fx.uv - float2(0, u.y)).x);
          grow /= max(length(grow), 1e-3);
          // Near the heat the film shrinks back and its picture runs.
          float lit = smoothstep(0.0, 0.05, p.amount), near = exp(-max(d, 0.0) * 8.0) * lit, hot = exp(-max(d, 0.0) * 22.0) * lit;
          float2 push = -grow * near * near * 0.10 + (f.yy * float2(0.5, 1.0)) * near * 0.16;
          float2 at = fx.uv + push * p.melt / float2(fx.aspect, 1.0); float4 c = fx.margin ? fx.src(at) : fx.src(at, 2); float a = c.a; float3 v = toLinear(plain(c));
          v *= mix(float3(1.0), float3(0.95, 0.42, 0.13), near * 0.85) * (1.0 + 0.9 * near * (1.0 - hot)); v *= 1.0 - 0.92 * smoothstep(0.30, 1.0, hot + f.z * near * 0.25 + f.y * near);
          v += float3(1.0, 0.16, 0.02) * near * near * 0.13 * p.glow * a;

          float4 light = fx.pass(1, fx.uv); float gone = smoothstep(0.004, -0.006, d);
          v = mix(v, p.inside > 0 ? float3(0.0) : light.rgb, gone); if (p.inside > 0) v += light.rgb * gone;
          float left = p.inside == 2 ? mix(1.0, saturate(light.a * 1.3), gone) : 1.0;
          float3 halo = fx.pass(2, fx.uv).rgb * p.glow * float3(0.75, 0.42, 0.22);
          float3 o = toGamma(v + halo * (left + (1.0 - left) * 0.35)); float show = p.inside == 2 ? saturate(left + max3(halo.r, halo.g, halo.b) * 0.35 * gone) : 1.0;
          return float4(saturate(o) * a * show, a * show);
        }
        """)

    static let projector = EffectDef(
        "projector", "Projector", .retro,
        about: "A film projected on a wall in a dark room: warm light that is brightest in the middle, shutter flicker, drifting focus and dust in the beam.",
        tags: ["cinema", "movie", "lamp", "beam", "screening", "wall", "flicker", "slide", "home movie", "slideshow", "film screening", "home cinema", "old cinema"],
        params: [
            .percent("lamp", "Lamp", 70, 0...100, "Brighter in the middle, darker to the edges"),
            .percent("warmth", "Warmth", 55, 0...100, "The yellow of an incandescent bulb"),
            .percent("flicker", "Flicker", 45, 0...100, "The shutter chops the light"),
            .percent("focus", "Focus Drift", 45, 0...100, "How far it wanders out of focus and back"),
            .percent("dust", "Dust", 45, 0...100, "Specks on the film and soft ones on the lens"),
            .percent("shake", "Shake", 40, 0...200, "The unsteady film in the gate"),
            .choice("screen", "Projected On", "wall", [("none", "Nothing"), ("screen", "Beaded Screen"), ("wall", "Rough Wall"), ("sheet", "Bed Sheet")], "The surface shows through the light"),
            .percent("size", "Picture Size", 93, 30...100, "Smaller shows more of the dark room around it"),
        ],
        presets: [
            EffectPreset("Living Room Wall", ["lamp": 70, "warmth": 65, "screen": "wall"]),
            EffectPreset("Backyard Bed Sheet", ["lamp": 65, "warmth": 50, "screen": "sheet", "focus": 60, "shake": 60, "size": 80]),
            EffectPreset("Small Cinema", ["lamp": 40, "warmth": 30, "flicker": 30, "focus": 20, "dust": 25, "shake": 25, "screen": "screen", "size": 97]),
            EffectPreset("Worn-Out Machine", ["lamp": 90, "warmth": 90, "flicker": 90, "focus": 90, "dust": 90, "shake": 130, "screen": "wall"]),
        ],
        passes: [.run("gate"), .blur(scale: 0.5, linear: true, input: 0) { 1.5 + $0["focus"] * 0.09 }, .blur(scale: 0.25, linear: true, input: 0) { _ in 110 }, .run("wall")],
        animated: true,
        shader: RetroKit.film + """
        // The frame in the gate with the dirt that lies on it, in linear light. Beyond its edges is the dark wall.
        float4 gate(FX fx, P p) {
          float n = filmFrame(fx, 24.0); float2 at = fx.margin ? fx.uv : (fx.uv - 0.5) / p.size + 0.5;
          float4 c = fx.src(at + weave(fx, n) * p.shake * 0.9 * fx.unit()); float3 v = toLinear(plain(c));
          float dark = max(speck(fx, n + 0.5, 120.0, p.dust * 0.10, 1.6), max(speck(fx, n + 0.7, 330.0, p.dust * 0.35, 3.0), hair(fx, floor(n / 17.0) + 0.6, p.dust * 0.5, 4.0)));
          return float4(v * (1.0 - 0.9 * dark) * c.a, c.a);
        }
        // Something round and far out of focus on the condenser lens: it never moves.
        static float mote(float2 q, float2 at, float r) { float d = length(q - at) / r; return smoothstep(1.0, 0.75, d) * (0.65 + 0.35 * smoothstep(0.55, 0.95, d)); }
        static float weaveOf(FX fx, int kind) {
          float2 q = fx.pos / fx.px;
          if (kind == 1) return 0.7 * (vnoise(q / 2.6) - 0.5) + 0.5 * (vnoise(q / 5.5 + 40.0) - 0.5);
          if (kind == 2) return 1.5 * (fbm(q / 26.0, 4) - 0.5) + 0.8 * (vnoise(q / 4.0) - 0.5) + 0.9 * (fbm(q / 170.0 + 9.0, 3) - 0.5);
          float fold = fbm(float2(q.x / 150.0 + 0.25 * vnoise(q / 300.0) * 3.0, q.y / 900.0), 3) - 0.5;
          return 3.0 * fold + 0.35 * sin(q.x * 1.9) * sin(q.y * 1.9);
        }
        float4 wall(FX fx, P p) {
          float n = filmFrame(fx, 24.0), t = fx.time, deep = length(float2(fx.aspect, 1.0)) * 0.5; float2 q = fx.centered(); float r = length(q) / deep;
          // The focus wanders, and never fits the middle and the corners at once. The lens splits colors at the edges.
          float drift = p.focus * saturate(0.30 + 1.3 * (vnoise(float2(t * 0.45, 3.0)) - 0.25) + 0.9 * (r * r - 0.35));
          float2 split = (fx.uv - 0.5) * 0.0022 * (0.5 + p.lamp); float3 v; float4 s0 = fx.pass(0, fx.uv), s1 = fx.pass(1, fx.uv);
          v.g = mix(s0.g, s1.g, drift); v.r = mix(fx.pass(0, fx.uv + split).r, fx.pass(1, fx.uv + split).r, drift); v.b = mix(fx.pass(0, fx.uv - split).b, fx.pass(1, fx.uv - split).b, drift);
          float a = s0.a;

          // The lamp: a hot middle, yellower where there is less of it.
          float2 m = q / p.size; float l2 = dot(m, m) / (deep * deep);
          float hot = mix(1.0, 0.10 + 1.42 * exp(-2.7 * l2), p.lamp), beat = 0.6 * (hash11(n) - 0.5) + 0.25 * sin(t * 50.0) + 0.5 * (vnoise(float2(t * 2.6, 8.0)) - 0.5);
          float3 bulb = mix(float3(1.0), mix(float3(1.02, 0.60, 0.25), float3(1.04, 0.86, 0.56), exp(-1.6 * l2)), p.warmth); hot *= 1.0 + 0.55 * p.flicker * beat;
          float soft = 0.18 * p.dust * (mote(m, float2(-0.31, 0.17), 0.045) + mote(m, float2(0.42, -0.23), 0.032) + 0.8 * mote(m, float2(0.12, 0.31), 0.021) + 0.7 * mote(m, float2(-0.55, -0.31), 0.027));
          v = (v + 0.006 * a) * hot * bulb * (1.0 - soft);

          // The edge of the picture with colored rims, and the room in the light that comes back.
          float3 far = fx.pass(2, 0.5 + clamp(fx.uv - 0.5, -0.45, 0.45) * min(1.0, p.size + 0.02)).rgb * bulb;
          if (!fx.margin) {
            float2 half_ = float2(fx.aspect, 1.0) * 0.5 * p.size - 0.004, at = q + weave(fx, n) * p.shake * 0.0002; float blur = 0.0035 + 0.006 * drift;
            float3 d = float3(sdBox(at, half_ + 0.0022, 0.030), sdBox(at, half_, 0.030), sdBox(at, half_ - 0.0022, 0.030)) + (vnoise(at * 60.0) - 0.5) * 0.0016;
            v = v * smoothstep(blur, -blur, d) + far * hot * (0.030 + 0.10 * exp(-max(d.g, 0.0) * 16.0)) * smoothstep(-blur, blur, d);
          }
          v += far * 0.026 + 0.0010;
          if (p.screen > 0) v *= 1.0 + weaveOf(fx, p.screen) * (p.screen == 1 ? 0.16 : (p.screen == 2 ? 0.30 : 0.28));
          return premul(saturate(toGamma(v / max(a, 1e-3))), a);
        }
        """)
}
