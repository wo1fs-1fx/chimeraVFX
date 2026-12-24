import EditCore

/// Lights of a night out: fireworks, the spots of a mirror ball, a flight through a tunnel of neon.
extension GenerateEffects {
    static let fireworks = EffectDef(
        "fireworks", "Fireworks", .generate, kind: .generator,
        about: "Rockets that climb and burst into balls, rings, hearts and golden willows of sparks, as an endless show or one salvo on a drop.",
        tags: ["new year", "celebration", "party", "rocket", "explosion", "independence day", "festival", "night sky", "sparkler", "pyro", "overlay", "victory", "year's eve", "birthday", "sparks"],
        params: [
            .percent("amount", "Amount", 55, 0...100, "How many go off at the same time"),
            .choice("kind", "Kind", "mix", [("mix", "Mixed"), ("ball", "Ball"), ("trails", "Ball with Trails"), ("willow", "Willow"), ("palm", "Palm"),
                ("ring", "Ring"), ("heart", "Heart")], "How the rockets burst"),
            .choice("when", "When", "show", [("show", "Again and Again"), ("once", "Once, at the Start")], "An endless show, or all of them right at the start"),
            .percent("size", "Size", 100, 25...300, "How wide they burst", slider: 40...200),
            .percent("height", "Height", 68, 0...100, "How far up they burst"),
            .number("speed", "Speed", 1, 0.05...3, .times, "Low values are slow motion", slider: 0.2...2),
            .percent("trails", "Trails", 100, 0...250, "How long the sparks glow on behind"),
            .toggle("rockets", "Climbing Rockets", true, "Shows them climbing before they burst"),
            .percent("glow", "Glow", 100, 0...250, "Light around the sparks; 0 is flat"),
            .seed(),
            .color("color1", "Color 1", "#FF3B4E", "One of the four colors the rockets come in").in("Colors"),
            .color("color2", "Color 2", "#FFC23D", "One of the four colors the rockets come in").in("Colors"),
            .color("color3", "Color 3", "#3DA9FF", "One of the four colors the rockets come in").in("Colors"),
            .color("color4", "Color 4", "#B65CFF", "One of the four colors the rockets come in").in("Colors"),
        ],
        presets: [
            EffectPreset("Golden Willows", ["kind": "willow", "amount": 45, "size": 125, "color1": "#FFB347", "color2": "#FFD98A", "color3": "#FF9A3D",
                "color4": "#FFE7B8"]),
            EffectPreset("Grand Finale", ["amount": 100, "size": 125, "glow": 140, "trails": 140]),
            EffectPreset("Hearts", ["kind": "heart", "amount": 45, "size": 110, "color1": "#FF4F8B", "color2": "#FF8FB8", "color3": "#FF3355", "color4": "#FFC2D8"]),
            EffectPreset("One Big One", ["when": "once", "amount": 1, "kind": "trails", "size": 210, "height": 55, "rockets": false, "trails": 150]),
            EffectPreset("Icy Rings", ["kind": "ring", "color1": "#8FE9FF", "color2": "#FFFFFF", "color3": "#5AA8FF", "color4": "#B9A6FF", "amount": 65]),
        ],
        passes: [.run("draw"), .blur(scale: 0.5) { _ in 8 }, .blur(scale: 0.25, input: 0) { _ in 58 }, .run("shine")],
        animated: true,
        poster: 3.5, shader: kit + """
        // One rocket and what becomes of it. `age` counts from the burst and is negative while it climbs.
        struct Shell { float2 at; float age, size, seed; int kind; float3 a, b; };
        constant float CLIMB = 0.95;
        static Shell shell(FX fx, P p, int i, int n) {
          Shell o; float f = float(i), t = fx.time * p.speed, turn_ = 0.0, start = 0.0;
          if (p.when == 0) {
            // Each launcher fires at a pace of its own; the show has begun before the clip does.
            float every = 3.5 + 1.1 * hash11(f * 3.1 + 2.0), way = t / every + fract(f * 0.5698403 + 0.30) + 1.0; turn_ = floor(way); start = (way - turn_) * every;
          } else start = t - f * (0.10 + 0.16 * hash11(f + 9.0));
          float3 h = hash31(turn_ * 1.7 + f * 5.3 + float(p.seed) * 9.1), e = hash31(turn_ * 2.9 + f * 3.7 + float(p.seed) * 4.7 + 50.0);
          // Side by side rather than on top of each other, whatever the shape of the frame.
          float x = fract((f + 0.6) * 0.7548777 + turn_ * 0.3819 + float(p.seed) * 0.17 + (h.x - 0.5) * 0.16); if (n == 1) x = 0.5;
          o.at = float2((x - 0.5) * fx.aspect * 0.84, 0.5 - p.height + (n == 1 ? 0.0 : (h.y - 0.5) * 0.26)); o.age = start - (p.rockets ? CLIMB : 0.0);
          o.size = p.size * mix(0.20, 0.33, h.z) * clamp(fx.aspect / 1.2, 0.62, 1.0); o.seed = e.z * 91.0 + f;
          o.kind = p.kind > 0 ? p.kind : (e.x < 0.24 ? 1 : (e.x < 0.60 ? 2 : (e.x < 0.72 ? 3 : (e.x < 0.84 ? 4 : 5))));
          float3 c[4] = { toLinear(p.color1.rgb), toLinear(p.color2.rgb), toLinear(p.color3.rgb), toLinear(p.color4.rgb) }; int k = int(e.y * 3.999);
          o.a = c[k]; o.b = c[(k + 1 + int(h.x * 2.999)) % 4]; return o;
        }
        static float3 rocket(Shell s, float2 q, float unit) {
          // It loses speed on the way up. The time it passed the height of this pixel says how long the sparks there have been cooling.
          float a = s.age + CLIMB; const float low = 0.56; float2 from = float2(s.at.x + (hash11(s.seed) - 0.5) * 0.14, low);
          float far = clamp((low - q.y) / max(low - s.at.y, 0.05), 0.0, 1.0), then = CLIMB * (1.0 - pow(1.0 - far, 1.0 / 1.9)), behind = a - then; if (behind < -0.02) return 0.0;
          float x = mix(from.x, s.at.x, far) + 0.0022 * sin(then * 34.0 + s.seed), wide = max(0.0011 + 0.0016 * clamp(behind * 2.0, 0.0, 1.0), unit * 0.75), d = (q.x - x) / wide;
          float grit = 0.45 + 0.9 * hash12(floor(float2(q.y * 210.0, s.seed))), head = 1.0 - pow(1.0 - clamp(a / CLIMB, 0.0, 1.0), 1.9);
          float2 tip = (q - float2(mix(from.x, s.at.x, head), mix(low, s.at.y, head))) / max(0.0022, unit * 0.8);
          return float3(1.0, 0.56, 0.22) * (exp(-d * d) * exp(-behind * 8.0) * smoothstep(-0.02, 0.0, behind) * grit * 1.5 + exp(-dot(tip, tip)) * 3.0)
              * smoothstep(1.02 * CLIMB, 0.86 * CLIMB, a) * step(q.y, low);
        }
        // All sparks of a burst leave together and are slowed by the air, so in the frame that falls with them they fly straight out. That makes it
        // possible to ask, for every pixel, when a spark passed here and which one, instead of trying all of them.
        static float3 sparks(FX fx, P p, Shell s, float2 q, float unit) {
          //                         ball  trails willow palm  ring  heart
          const float RINGS[6] =   { 5.0,  5.0,  4.0,  2.0,  2.0,  1.0 }, MANY[6] = { 30.0, 22.0, 17.0, 8.0, 38.0, 54.0 }, DRAG[6] = { 2.7, 2.2, 1.9, 2.0, 2.6, 2.6 },
              FALL[6] = { 0.10, 0.13, 0.21, 0.20, 0.10, 0.10 }, LIFE[6] = { 1.55, 1.95, 2.55, 1.9, 1.6, 1.8 }, TAIL[6] = { 0.13, 0.50, 1.25, 0.80, 0.14, 0.12 },
              WIDE[6] = { 1.0, 0.85, 0.75, 1.7, 1.05, 1.05 };
          int k = clamp(s.kind - 1, 0, 5); float drag = DRAG[k], fall = FALL[k] * sqrt(s.size * 4.0), life = LIFE[k], tail = max(TAIL[k] * p.trails, 0.02), n = MANY[k];
          float age = s.age, out = 1.0 - exp(-drag * age), drop = fall * (age - out / drag); float2 mid = s.at + float2(0.0, drop);
          float3 sum = 0.0; float2 d0 = q - mid; float r0 = length(d0);
          // The flash of the charge.
          float flash = exp(-age * 13.0); sum += (0.35 + s.a) * flash * exp(-r0 * r0 / (s.size * s.size * 0.05)) * 2.2;
          if (age > life * 1.25 || r0 > s.size * (out * 1.12 + 0.03) + drop) return sum;
          float w = max(0.0021 * WIDE[k] * (0.7 + 1.2 * s.size), unit * 0.75), thin = min(0.0021 * WIDE[k] * (0.7 + 1.2 * s.size) / w, 1.0);
          for (float ring = 0.0; ring < RINGS[k]; ring++) {
            // Sparks thrown evenly over a ball, seen from outside: many near the rim, few in the middle. A ring has one circle and a small core.
            float up = (ring + 0.5) / RINGS[k], reach = k == 4 ? (ring < 0.5 ? 1.0 : 0.34) : (k == 5 ? 1.0 : sqrt(1.0 - up * up) * (k == 3 ? 1.0 - 0.35 * ring : 1.0));
            float count = k == 4 && ring > 0.5 ? 12.0 : n;
            // Two steps are enough to find when a spark was as far out as this pixel, falling included.
            float then = age; float2 d = d0; float r = r0;
            for (int j = 0; j < 2; j++) {
              then = clamp(-log(max(1.0 - r / (s.size * reach), 0.004)) / drag, 0.0, age); d = q - s.at - float2(0.0, fall * (then - (1.0 - exp(-drag * then)) / drag)); r = length(d);
            }
            float way = (atan2(d.y, d.x) / TAU + hash12(float2(ring, s.seed))) * count, first = floor(way); if (way - first < 0.5) first -= 1.0;
            for (float j = first; j < first + 1.5; j++) {
              float id = fmod(j + count, count); float3 h = hash33(float3(id, ring, s.seed)); float at = j + 0.5 + (h.x - 0.5) * (k > 3 ? 0.1 : 0.62), far = s.size * reach;
              if (k == 5) {
                // A heart, drawn by how hard each spark is thrown: from the notch on top (0) around to the point below.
                const float HEART[13] = { 0.40, 0.74, 0.91, 0.99, 1.0, 0.93, 0.78, 0.645, 0.565, 0.533, 0.545, 0.61, 0.85 };
                float a = at / count - hash12(float2(ring, s.seed)) + 0.25, v = abs(a - round(a)) * 24.0; int i = min(int(v), 11); far *= mix(HEART[i], HEART[i + 1], v - float(i));
              } else far *= k == 4 ? 1.0 : 0.90 + 0.16 * h.y;
              float when_ = -log(max(1.0 - r / far, 0.004)) / drag, behind = age - when_, end = life * (0.72 + 0.5 * h.z), away = (way - at) / count * TAU * r / w;
              if (abs(away) > 4.0) continue;
              float along = max(r - far * out, 0.0) / w, head = exp(-away * away - pow((r - far * out) / w, 2.0)), left = smoothstep(end, end * 0.55, age);
              // The tail glows on where the spark has been, in grains for those that shed them.
              float grain = k == 1 || k == 2 ? 0.35 + 1.1 * hash12(float2(floor(when_ * 46.0 + h.x * 9.0), id + ring * 60.0 + s.seed)) : 1.0;
              float line = behind > 0.0 && along <= 0.0 ? exp(-away * away * 1.6 - behind * 2.6 / tail) * grain * smoothstep(0.0, 0.05, when_) * smoothstep(end * 1.15, end * 0.6, age) : 0.0;
              // Late in their life they flicker.
              float late = smoothstep(0.45, 0.8, age / end), twinkle = mix(1.0, 2.2 * step(0.55, hash12(float2(floor(fx.time * 24.0) + h.y * 40.0, id + ring * 7.0))), late * 0.8);
              float3 c = mix(mix(s.a, s.b, smoothstep(0.35, 0.75, age / end) * 0.9), float3(1.0, 0.86, 0.62), 0.75 * exp(-age * 5.0)), gold = mix(s.a, float3(1.0, 0.50, 0.15), k == 0 || k > 3 ? 0.0 : 0.45);
              sum += (c * (head * 5.0 * left * twinkle + (along > 0.0 ? 0.0 : 1.0) * line * 0.35) + gold * line * (k == 3 ? 1.5 : 1.0)) * thin;
            }
          }
          return sum;
        }
        float4 draw(FX fx, P p) {
          float2 q = fx.centered(); float unit = 1.0 / fx.size.y; float3 sum = 0.0; int n = p.amount > 0.0 ? 1 + int(p.amount * 9.0) : 0;
          for (int i = 0; i < n; i++) {
            Shell s = shell(fx, p, i, n); if (s.age < -CLIMB) continue;
            if (s.age < 0.0) { if (p.rockets) sum += rocket(s, q, unit); } else sum += sparks(fx, p, s, q, unit);
          }
          return float4(sum, 1.0);
        }
        float4 shine(FX fx, P p) {
          float3 c = fx.pass(0, fx.uv).rgb * 1.6 + (fx.pass(1, fx.uv).rgb * 1.5 + fx.pass(2, fx.uv).rgb * 1.8) * p.glow; return lightOver(toGamma(1.0 - exp(-c)));
        }
        """)

    static let discoLights = EffectDef(
        "discoLights", "Disco Ball", .generate, kind: .generator,
        about: "A mirror ball and the spots of light it sends across the room, turning slowly, for parties, dance floors, proms and seventies glamour.",
        tags: ["mirror ball", "party", "dance", "club", "70s", "seventies", "prom", "glamour", "nightclub", "studio", "sparkle", "lights", "overlay"],
        params: [
            .percent("bright", "Brightness", 100, 0...300, "How bright the spots of light are", slider: 0...200),
            .percent("amount", "Spots", 45, 0...100, "How many mirrors the ball has"),
            .percent("size", "Spot Size", 100, 30...200, "How large the spots are"),
            .percent("soft", "Softness", 35, 0...100, "How far out of focus the spots are"),
            .number("speed", "Speed", 1, -10...10, .times, "How fast the ball turns", slider: -3...3),
            .percent("ball", "Ball Size", 42, 0...150, "0 leaves only its light"),
            .spot("source", "Ball Position", 50, 20, "Where the mirror ball hangs"),
            .percent("haze", "Haze", 35, 0...100, "Smoky air that shows the beams"),
            .percent("pulse", "Pulse on the Beat", 0, 0...100, "The light swells with every beat marker"),
            .color("color1", "Color 1", "#FFF0D2", "The lamp in the middle").in("Lamps"),
            .color("color2", "Color 2", "#FF4FB0", "The lamp on the left").in("Lamps"),
            .color("color3", "Color 3", "#45B8FF", "The lamp on the right").in("Lamps"),
        ],
        presets: [
            EffectPreset("Only the Light", ["ball": 0, "source": .point(Vec2(50, -8)), "haze": 15]),
            EffectPreset("White Prom", ["color1": "#FFFFFF", "color2": "#FFF1DC", "color3": "#E3EEFF", "soft": 60, "speed": 0.6, "amount": 60, "bright": 80]),
            EffectPreset("Golden Seventies", ["color1": "#FFD27A", "color2": "#FF8A3D", "color3": "#FFE7B0", "size": 120, "haze": 55]),
            EffectPreset("Dance Floor", ["color1": "#7CFF6B", "color2": "#FF3DD0", "color3": "#3D7BFF", "speed": 2.2, "pulse": 80, "bright": 130]),
        ],
        passes: [.run("spots"), .blur(scale: 0.5) { _ in 9 }, .blur(scale: 0.25, input: 0) { _ in 60 }, .run("show")],
        animated: true,
        follows: { $0["pulse"] > 0 ? [.beats] : [] },
        shader: kit + """
        // Lamps that shine on the ball: straight at it, from the left and from the right.
        static float3 lamp(int i) { return normalize(i == 0 ? float3(0.10, -0.25, 1.0) : (i == 1 ? float3(-0.95, 0.10, 0.75) : float3(0.90, -0.05, 0.80))); }
        static float3 tone(P p, int i) { return toLinear(i == 0 ? p.color1.rgb : (i == 1 ? p.color2.rgb : p.color3.rgb)); }
        // The mirror that looks toward n: its row and place in the row, and where in it (-0.5..0.5) n is. Rows near the poles have fewer.
        static float4 mirror_(float3 n, float rows, float turned) {
          float lat = asin(clamp(n.y, -1.0, 1.0)) / PI * rows, row = floor(lat), across = max(round(2.0 * rows * cos((row + 0.5) / rows * PI)), 3.0),
              lon = (atan2(n.x, n.z) + turned) / TAU * across, i = floor(lon);
          return float4(fmod(i + across * 8.0, across), row, lon - i - 0.5, lat - row - 0.5);
        }
        static float3 facing(float2 id, float rows, float turned) {
          float lat = (id.y + 0.5) / rows * PI, across = max(round(2.0 * rows * cos(lat)), 3.0), lon = (id.x + 0.5) / across * TAU - turned;
          return float3(sin(lon) * cos(lat), sin(lat), cos(lon) * cos(lat));
        }
        static float rowsOf(P p) { return round(mix(14.0, 54.0, p.amount)); }
        static float turned(FX fx, P p) { return fx.time * p.speed * 0.32; }
        static float swell(FX fx, P p) { return 1.0 + p.pulse * (1.7 * exp(-fx.beat * 6.0) - 0.45); }
        float4 spots(FX fx, P p) {
          // A spot is a mirror seen the other way around: the light comes from the lamp, so the mirror looks halfway between lamp and wall.
          float2 d = fx.centered(p.source); float3 to = normalize(float3(d, 0.62)), sum = 0.0; float rows = rowsOf(p), unit = 1.0 / fx.size.y, r = length(d);
          for (int i = 0; i < 3; i++) {
            float4 m = mirror_(normalize(to + lamp(i)), rows, turned(fx, p) + float(i) * 0.7); float3 h = hash33(float3(m.xy, float(i) + 1.0));
            // Mirrors are glued on by hand: none looks exactly where it should, and some are duller.
            float2 e = m.zw - (h.xy - 0.5) * 0.34; float cell = PI / rows * 1.25, half_ = 0.155 * p.size, soft = (0.05 + 0.40 * p.soft) * half_ * 2.0 + unit / cell;
            float2 b = abs(e) - half_ * 0.55; float away = length(max(b, 0.0)) + min(max(b.x, b.y), 0.0) - half_ * 0.45;
            sum += tone(p, i) * smoothstep(soft, -soft, away) * (0.10 + 2.1 * h.z * h.z * h.z) * (i == 0 ? 1.0 : 0.85);
          }
          sum *= mix(1.0, 0.45, clamp(r, 0.0, 1.0));
          // Beams in the air: the same light seen from the side.
          float a = atan2(d.y, d.x), t = turned(fx, p); float3 air = 0.0;
          for (int i = 0; i < 3; i++) {
            float2 w = float2(cos(a), sin(a)) * (4.5 + float(i)); float n = snoise(float3(w, t * 1.6 + float(i) * 9.0)) + 0.6 * snoise(float3(w * 2.3, t * 2.6 + float(i) * 5.0));
            air += tone(p, i) * pow(clamp(n * 0.75 + 0.12, 0.0, 1.0), 2.0);
          }
          sum += air * p.haze * 0.55 * exp(-r * 2.2); return float4(sum * p.bright * swell(fx, p) * 0.75, 1.0);
        }
        float4 show(FX fx, P p) {
          float3 c = fx.pass(0, fx.uv).rgb + fx.pass(1, fx.uv).rgb * 0.45 + fx.pass(2, fx.uv).rgb * 0.45; float4 o = lightOver(toGamma(1.0 - exp(-c * 1.5)));
          float radius = p.ball * 0.30; if (radius < 0.004) return o;
          float2 d = fx.centered(p.source) / radius; float unit = 1.0 / (fx.size.y * radius), l = length(d), line = 0.012;
          // The wire it hangs on, and light around it.
          o = over(o, float4(float3(0.10, 0.09, 0.12), 1.0) * clamp((line - abs(d.x)) / unit + 0.5, 0.0, 1.0) * step(d.y, -0.98) * 0.9);
          float3 near_ = (tone(p, 0) + tone(p, 1) + tone(p, 2)) * 0.33 * exp(-max(l - 1.0, 0.0) * 3.2) * 0.35 * p.bright * swell(fx, p); o = over(o, lightOver(toGamma(1.0 - exp(-near_))));
          if (l > 1.0 + unit) return o;
          float3 n = float3(d, sqrt(max(1.0 - l * l, 0.0))); float rows = max(round(mix(15.0, 30.0, p.amount)), 8.0), t = turned(fx, p);
          float4 m = mirror_(n, rows, t); float3 f = facing(m.xy, rows, t), h = hash33(float3(m.xy, 5.0)); f = normalize(f + (h - 0.5) * 0.13);
          // Each mirror shows one small piece of a dark room with lamps in it.
          float3 r = reflect(float3(0.0, 0.0, -1.0), f); float room = 0.5 + 0.5 * snoise(r * 1.7 + 4.0); float3 m3 = float3(0.04, 0.04, 0.06) + float3(0.62, 0.64, 0.72) * pow(room * (0.55 + 0.75 * h.x), 3.0);
          for (int i = 0; i < 3; i++) {
            float s = max(dot(r, lamp(i)), 0.0); m3 += tone(p, i) * (pow(s, 5.0) * 0.35 + pow(s, 60.0) * 7.0) * (0.4 + 1.2 * h.y) * min(p.bright, 1.6) * mix(1.0, swell(fx, p), 0.5);
          }
          float2 e = 0.5 - abs(m.zw); float wide = rows * unit / max(n.z, 0.15), joint = smoothstep(0.0, 0.07 + wide * 0.5, min(e.x, e.y)); m3 *= mix(0.22, 1.0, joint) * mix(0.35, 1.0, sqrt(n.z));
          return over(premul(toGamma(1.0 - exp(-m3 * 1.5)), clamp((1.0 - l) / unit + 0.5, 0.0, 1.0)), o);
        }
        """)

    static let neonTunnel = EffectDef(
        "neonTunnel", "Neon Tunnel", .generate, kind: .generator,
        about: "A flight through glowing frames of neon that bend, turn and light up on the beat, a loop for music videos, screens on stage and title backdrops.",
        tags: ["vj loop", "hyperspace", "corridor", "portal", "retro", "synthwave", "80s", "rave", "club", "stage", "tube", "background", "music video", "flying"],
        params: [
            .choice("shape", "Shape", "square", [("circle", "Circle"), ("square", "Square"), ("triangle", "Triangle"), ("hexagon", "Hexagon"), ("arch", "Arch")], "What the frames look like"),
            .number("speed", "Speed", 1, -10...10, .times, "Negative flies backward", slider: -3...3),
            .percent("spacing", "Spacing", 100, 30...300, "From frame to frame", slider: 40...250),
            .percent("twist", "Twist", 25, -200...200, "How far each frame is turned against the last", slider: -100...100),
            .percent("bend", "Bend", 45, 0...150, "How much the tunnel winds"),
            .percent("thickness", "Thickness", 100, 20...400, "How thick the tubes are", slider: 30...250),
            .percent("glow", "Glow", 100, 0...250, "Light around the tubes; 0 is flat"),
            .percent("floor", "Wet Floor", 0, 0...100, "The frames stand in water that mirrors them"),
            .percent("pulse", "Pulse on the Beat", 0, 0...100, "A wave of light runs down the tunnel with every beat marker"),
            .color("color1", "Color 1", "#FF2E9A", "The frames take turns in the three colors").in("Colors"),
            .color("color2", "Color 2", "#7A3DFF", "The frames take turns in the three colors").in("Colors"),
            .color("color3", "Color 3", "#2BD9FF", "The frames take turns in the three colors").in("Colors"),
            .color("background", "Background", "#07040F", "Clear it to lay the tunnel over a clip").in("Colors"),
        ],
        presets: [
            EffectPreset("Wet Street", ["shape": "arch", "floor": 80, "twist": 0, "bend": 25, "speed": 0.6, "color1": "#FF3D6E", "color2": "#FF9A3D", "color3": "#FF3DD8"]),
            EffectPreset("Pyramid", ["shape": "triangle", "twist": 60, "color1": "#FFFFFF", "color2": "#43E8FF", "color3": "#3D6BFF", "thickness": 70]),
            EffectPreset("Acid Rings", ["shape": "circle", "bend": 110, "spacing": 55, "color1": "#C6FF2E", "color2": "#2EFFA8", "color3": "#FFE92E", "speed": 1.6]),
            EffectPreset("Beat Corridor", ["shape": "hexagon", "twist": 0, "bend": 0, "pulse": 100, "spacing": 80, "speed": 0.8]),
        ],
        passes: [.run("tubes"), .blur(scale: 0.5) { _ in 12 }, .blur(scale: 0.25, input: 0) { _ in 70 }, .run("show")],
        animated: true,
        follows: { $0["pulse"] > 0 ? [.beats] : [] },
        shader: kit + """
        static float2 way(float z) { return float2(sin(z * 0.31) + 0.45 * sin(z * 0.67 + 1.0), 0.7 * cos(z * 0.27) + 0.35 * sin(z * 0.53)); }
        // Distance to the frame, about 1 from its middle to its sides.
        static float outline(float2 q, int shape) {
          if (shape == 0) return length(q) - 1.0;
          if (shape == 1) return sdBox(q, float2(1.28, 0.92), 0.10);
          if (shape == 2) { q.y -= 0.16; float2 a = float2(abs(q.x), q.y); return max(dot(a, float2(0.866, -0.5)), a.y) - 0.62; }
          if (shape == 3) { q = abs(q); return max(q.y * 0.866 + q.x * 0.5, q.x) - 0.98; }
          q.y += 0.05; return q.y < -0.1 ? length(q + float2(0.0, 0.1)) - 0.98 : max(abs(q.x) - 0.98, q.y - 0.95);
        }
        static float3 tubesAt(FX fx, P p, float2 q, bool mirrored) {
          const int N = 20; const float LENS = 0.66, LOW = 0.80; float gap = 0.90 * p.spacing, trip = fx.time * p.speed * 1.9, first = floor(trip / gap) + 1.0, unit = 1.0 / fx.size.y;
          float2 here = way(trip), ahead = (way(trip + 5.0) - here) / 5.0; float3 sum = 0.0, tone[3] = { toLinear(p.color1.rgb), toLinear(p.color2.rgb), toLinear(p.color3.rgb) };
          for (int i = 0; i < N; i++) {
            float id = first + float(i), z = id * gap - trip; if (z < 0.05) continue;
            float s = LENS / z; float2 mid = (way(trip + z) - here - ahead * z) * p.bend * 0.42; if (mirrored) mid.y = 2.0 * LOW - mid.y;
            float2 e = q / s - mid; if (mirrored) e.y = -e.y;
            // In water up to the lower edge of the frame.
            float dry = 1.0; if (p.floor > 0.0) { float y = q.y / s; dry = clamp((mirrored ? y - LOW : LOW - y) * s / unit + 0.5, 0.0, 1.0); }
            float d = abs(outline(turn(e, -(id * p.twist * 0.35 + 0.05 * sin(id))), p.shape)) * s, thick = 0.019 * p.thickness * s, wide = max(thick, unit * 0.8);
            // A tube is white-hot in the middle and has its color around it; far ones sink into the dark.
            float core = exp(-pow(d / wide * 1.4, 2.0)) * min(thick / wide, 1.0), skin = exp(-pow(d / (wide * 2.1), 2.0)) * min(thick / wide, 1.0);
            float light = exp(-z * 0.115) * smoothstep(0.05, 0.6, z) * smoothstep(float(N) * gap, float(N) * gap * 0.7, z);
            // The wave a beat sends down the tunnel.
            light *= mix(1.0, 0.22 + 3.2 * exp(-pow((z - fx.beat * 26.0) / 3.0, 2.0)) + 0.5 * exp(-fx.beat * 5.0), p.pulse);
            int k = int(fmod(fmod(id, 3.0) + 3.0, 3.0)); float3 c = tone[k]; sum += (c * skin * 2.0 + core * 1.3) * light * dry;
          }
          return sum;
        }
        float4 tubes(FX fx, P p) {
          float2 q = fx.centered(); float3 c = tubesAt(fx, p, q, false);
          if (p.floor > 0.0 && q.y > 0.0) {
            // Small waves, flatter in the distance.
            float z = 1.0 / max(q.y, 0.02); q.x += (0.012 + 0.02 * q.y) * snoise(float3(q.x * z * 1.5, z * 2.6 + fx.time * 0.8, fx.time * 0.6)) * p.floor;
            q.y += 0.016 * snoise(float3(q.x * z * 1.1 + 9.0, z * 3.1 - fx.time, fx.time * 0.5)); c += tubesAt(fx, p, q, true) * p.floor * 0.75;
          }
          return float4(c, 1.0);
        }
        float4 show(FX fx, P p) {
          // The light on the air has the color of the tube, not its white core.
          float3 air = fx.pass(1, fx.uv).rgb * 0.8 + fx.pass(2, fx.uv).rgb * 1.3; air = max(saturateColor(air, 1.9), 0.0);
          return over(lightOver(toGamma(1.0 - exp(-(fx.pass(0, fx.uv).rgb + air * p.glow) * 1.4))), premul(p.background));
        }
        """)
}
