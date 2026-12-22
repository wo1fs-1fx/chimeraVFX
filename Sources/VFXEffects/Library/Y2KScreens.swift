import VFXCore

extension Y2KEffects {
    static let pixelStars = EffectDef(
        "pixelStars", "Pixel Stars", .y2k,
        about: "Tiny pixel-art stars and hearts trail behind a mouse pointer, rain down or twinkle all over the picture, like the decorations of personal web pages around 2000.",
        tags: ["cursor", "mouse trail", "web page", "homepage", "pixel art", "8 bit", "hearts", "gif", "blog", "y2k", "2000s"],
        params: [
            .percent("amount", "Amount", 65, 0...100, "How many there are"),
            .px("pixel", "Pixel Size", 7, 1...40, "Size of one pixel of the drawings", slider: 3...20),
            .choice("motion", "Motion", "trail", [("trail", "Pointer Trail"), ("rain", "Falling"), ("twinkle", "Twinkling")], "Where they appear"),
            .choice("shape", "Shapes", "mixed", [("mixed", "Mixed"), ("stars", "Stars"), ("hearts", "Hearts"), ("sparkles", "Sparkles")], "What is drawn"),
            .choice("colors", "Colors", "candy", [("candy", "Candy"), ("gold", "Gold"), ("ice", "Ice"), ("pink", "Pink"), ("own", "Own Color")], "Which colors they come in"),
            .color("color", "Color", "#7CFF5C", "Color of the drawings").when("colors", "own"),
            .toggle("pointer", "Show Pointer", true, "The mouse arrow that leads the trail").when("motion", "trail"),
            .number("speed", "Speed", 1, 0...6, .times, "How fast it all moves", slider: 0...3),
            .seed(),
        ],
        presets: [
            EffectPreset("My First Homepage", ["motion": "rain", "shape": "mixed", "amount": 80]),
            EffectPreset("Golden Trail", ["colors": "gold", "shape": "stars", "amount": 100]),
            EffectPreset("Heart Rain", ["motion": "rain", "shape": "hearts", "colors": "pink", "pixel": 9]),
            EffectPreset("Night Sky", ["motion": "twinkle", "shape": "sparkles", "colors": "ice", "amount": 90, "pixel": 5]),
        ],
        animated: true,
        shader: """
        // Drawings, eleven pixels wide, one number per row: star, heart, sparkle, small star, small heart, plus, dot.
        constant ushort art[77] = {
          0x020, 0x020, 0x070, 0x070, 0x7FF, 0x3FE, 0x1FC, 0x0F8, 0x1FC, 0x18C, 0x104,   0x000, 0x18C, 0x3DE, 0x7FF, 0x7FF, 0x7FF, 0x3FE, 0x1FC, 0x0F8, 0x070, 0x020,
          0x020, 0x020, 0x020, 0x070, 0x0F8, 0x7FF, 0x0F8, 0x070, 0x020, 0x020, 0x020,   0x000, 0x000, 0x020, 0x020, 0x1FC, 0x0F8, 0x070, 0x0D8, 0x088, 0x000, 0x000,
          0x000, 0x000, 0x000, 0x0D8, 0x1FC, 0x1FC, 0x0F8, 0x070, 0x020, 0x000, 0x000,   0x000, 0x000, 0x000, 0x020, 0x020, 0x0F8, 0x020, 0x020, 0x000, 0x000, 0x000,
          0x000, 0x000, 0x000, 0x000, 0x000, 0x020, 0x000, 0x000, 0x000, 0x000, 0x000 };
        constant ushort arrow[17] = { 0x400, 0x600, 0x700, 0x780, 0x7C0, 0x7E0, 0x7F0, 0x7F8, 0x7FC, 0x7FE, 0x7FF, 0x7E0, 0x770, 0x670, 0x438, 0x038, 0x018 };
        static bool on(int sprite, int2 q) { return q.x >= 0 && q.y >= 0 && q.x < 11 && q.y < 11 && ((art[sprite * 11 + q.y] >> (10 - q.x)) & 1) != 0; }
        static bool on_(int2 q) { return q.x >= 0 && q.y >= 0 && q.x < 11 && q.y < 17 && ((arrow[q.y] >> (10 - q.x)) & 1) != 0; }
        // Draws one: a dark rim, the color, a bright upper left and a darker lower right side.
        static void draw(thread float4 &r, int sprite, int2 q, float3 c) {
          if (any(q < -1) || any(q > 11)) return;
          if (on(sprite, q)) { bool lit = !on(sprite, q - int2(1, 0)) || !on(sprite, q - int2(0, 1)), low = !on(sprite, q + int2(1, 0)) || !on(sprite, q + int2(0, 1)); r = float4(lit ? mix(c, float3(1.0), 0.72) : (low ? c * 0.76 : c), 1.0); }
          else if (r.a < 1.0 && (on(sprite, q - int2(1, 0)) || on(sprite, q + int2(1, 0)) || on(sprite, q - int2(0, 1)) || on(sprite, q + int2(0, 1)))) r = over(float4(0.055, 0.016, 0.11, 0.55), r);
        }
        static float3 paint(P p, float h) {
          int i = int(h * 5.0);
          if (p.colors == 1) return i < 2 ? float3(1.0, 0.86, 0.28) : (i < 4 ? float3(1.0, 0.68, 0.16) : float3(1.0, 0.95, 0.70));
          if (p.colors == 2) return i < 2 ? float3(0.56, 0.86, 1.0) : (i < 4 ? float3(0.86, 0.96, 1.0) : float3(0.62, 0.68, 1.0));
          if (p.colors == 3) return i < 2 ? float3(1.0, 0.42, 0.70) : (i < 4 ? float3(1.0, 0.66, 0.84) : float3(1.0, 0.22, 0.46));
          if (p.colors == 4) return p.color.rgb * (0.75 + 0.25 * h);
          return i == 0 ? float3(1.0, 0.45, 0.76) : (i == 1 ? float3(1.0, 0.90, 0.36) : (i == 2 ? float3(0.42, 0.88, 1.0) : (i == 3 ? float3(0.76, 0.58, 1.0) : float3(0.56, 0.98, 0.66))));
        }
        // Large, then small, then a dot: the way such drawings come and go.
        static int sprite(P p, float h, float age) {
          int kind = p.shape == 0 ? int(h * 3.0) : p.shape - 1; if (age > 0.86) return 6; if (age > 0.66) return 5; return age > 0.42 ? (kind == 1 ? 4 : 3) : kind;
        }
        static float2 path(FX fx, float t) { return fx.size * (0.5 + float2(0.36 * sin(t * 1.15 + 0.4) + 0.06 * sin(t * 3.7), 0.30 * sin(t * 1.9 + 1.1) + 0.05 * cos(t * 4.3))); }
        float4 effect(FX fx, P p) {
          float4 s = fx.src(), r = float4(0.0); float size = max(p.pixel, 1.0), t = fx.time * p.speed, own = float(p.seed) * 3.1 + fract(fx.seed * 0.137) * 40.0; int2 at = int2(floor(fx.pos / size));
          if (p.motion == 0) {
            float rate = 6.0 + 26.0 * p.amount, now = floor(t * rate); int count = int(rate * 1.9);
            for (int i = count; i >= 0; i--) {
              float n = now - float(i), born = n / rate, age = (t - born) / 1.85; if (age < 0.0 || age > 1.0) continue;
              float3 h = hash32(float2(n, own)); float2 pos = path(fx, born) + (h.xy - 0.5) * float2(16.0, 14.0) * size + float2((h.x - 0.5) * 10.0, 26.0 * age * age) * age * size; draw(r, sprite(p, h.z, age * (0.75 + 0.35 * h.x)), at - int2(floor(pos / size)) + 5, paint(p, hash12(float2(n, own + 5.0))));
            }
            if (p.pointer) { int2 q = at - int2(floor(path(fx, t) / size)); if (on_(q)) { bool rim = !on_(q - int2(1, 0)) || !on_(q + int2(1, 0)) || !on_(q - int2(0, 1)) || !on_(q + int2(0, 1)); r = float4(float3(rim ? 0.0 : 1.0), 1.0); } }
          } else {
            float g = p.motion == 1 ? 19.0 : 17.0; float2 cell = floor(float2(at) / g);
            for (int y = -2; y <= 1; y++) for (int x = -1; x <= 1; x++) {
              float2 i = cell + float2(x, y), pos; float age, h;
              if (p.motion == 1) {
                // Every column of the grid falls at its own speed.
                float v = (9.0 + 13.0 * hash12(float2(i.x, own))) * t, row = floor((float2(at).y - v) / g) + float(y) + 1.0; float3 k = hash32(float2(i.x, row) + own); if (k.x > p.amount * 0.75) continue;
                pos = float2((i.x + k.y) * g + sin(t * 2.0 + k.z * TAU) * 2.5, row * g + v + k.z * 6.0); h = k.y; age = 0.6 * hash12(float2(row, i.x) + own + 3.0) * step(0.5, k.z); draw(r, sprite(p, k.z, age), at - int2(floor(pos)) + 5, paint(p, h));
              } else {
                float3 k = hash32(i + own); float v = t * (0.45 + 0.5 * k.x) + k.y * 9.0, n = floor(v); if (hash12(i + n * 3.3 + own) > p.amount * 0.8) continue; float f = fract(v); age = abs(f - 0.5) * 2.0; pos = (i + hash22(i + n + own)) * g; draw(r, sprite(p, k.z, age), at - int2(floor(pos)) + 5, paint(p, k.x));
              }
            }
          }
          return over(r, s);
        }
        """)

    static let cdShine = EffectDef(
        "cdShine", "Disc Shine", .y2k,
        about: "Rainbow light from the back of a compact disc: bright arcs in all colors turn around the middle and sweep over the picture. Can also press the picture onto a disc.",
        tags: ["compact disc", "cd", "dvd", "rainbow", "spectrum", "iridescent", "prism", "light", "reflection", "y2k", "2000s"],
        params: [
            .percent("amount", "Brightness", 80, 0...200, "How strong the colored light is"),
            .spot("center", "Middle", 50, 50, "The middle of the disc"),
            .percent("size", "Disc Size", 200, 20...500, "Compared with the height of the picture"),
            .percent("width", "Arc Width", 45, 5...100, "From thin rays to wide fans of light"),
            .integer("lights", "Lights", 2, 1...4, "Each lamp in the room draws its own pair of arcs"),
            .number("speed", "Speed", 0.4, -4...4, .times, "How fast the arcs turn; below 0 the other way", slider: -2...2),
            .toggle("disc", "Show the Disc", false, "Cuts the picture into a shiny disc with a hole"),
            .percent("metal", "Silver", 35, 0...100, "How much of the disc's bare metal shows").when("disc", "true"),
        ],
        presets: [
            EffectPreset("Mix Tape Disc", ["disc": true, "size": 92, "metal": 45, "speed": 0.7]),
            EffectPreset("Blank Disc", ["disc": true, "size": 92, "metal": 100, "lights": 3]),
            EffectPreset("Corner Light", ["center": .point(Vec2(100, 100)), "size": 330, "width": 60, "speed": 0.2]),
            EffectPreset("Thin Rays", ["width": 14, "lights": 4, "amount": 110]),
        ],
        animated: true,
        shader: """
        // The color of one wavelength, x from violet 0 to red 1.
        static float3 spectrum(float x) { float3 d = (x - float3(0.80, 0.48, 0.18)) / float3(0.27, 0.23, 0.17); float3 c = exp(-d * d); c.r += 0.34 * exp(-pow((x - 0.01) / 0.09, 2.0)); return c * smoothstep(-0.12, 0.02, x) * smoothstep(1.16, 0.98, x); }
        float4 effect(FX fx, P p) {
          float4 s = fx.src(); float radius = p.size * 0.5 * min(fx.size.x, fx.size.y); float2 v = (fx.pos - p.center * fx.size) / radius; float r = length(v); float2 out_ = v / max(r, 1e-4), along = float2(-out_.y, out_.x);
          float3 light = 0.0; float2 place = v * 60.0; float3 eye = normalize(float3(-place, 420.0));
          for (int i = 0; i < p.lights; i++) {
            float k = float(i), a = fx.time * p.speed * (1.0 + 0.23 * k) + k * 2.15 + 0.6 + 0.25 * sin(fx.time * 0.7 + k); float3 lamp = float3(cos(a), sin(a), 0.0) * (170.0 + 60.0 * k) + float3(0.0, 0.0, 260.0 + 70.0 * k);
            float3 h = normalize(lamp - float3(place, 0.0)) + eye;
            // Tracks run around the disc, 1.6 micrometers apart: colors split across them, and light is seen only where it does not lean along them.
            float across = abs(dot(h.xy, out_)) * 1600.0, lean = dot(h.xy, along), w = 0.02 + 0.42 * p.width * p.width; float3 c = 0.0;
            for (float m = 1.0; m < 5.0; m += 1.0) c += spectrum((across / m - 390.0) / 310.0) / sqrt(m);
            light += (c + float3(0.5) * exp(-across * across / 9000.0)) * (exp(-lean * lean / (w * w)) + 0.10 * exp(-abs(lean) * 3.0)) / (1.0 + 0.35 * k);
          }
          // Fine rings of data shimmer in the arcs.
          float ring = floor(r * radius / max(1.6 * fx.px, 1.0)); light *= 0.84 + 0.32 * hash11(ring * 0.37 + 5.0); light *= p.amount * smoothstep(0.02, 0.16, r) * 1.25;
          float3 c = plain(s); float a = s.a;
          if (p.disc) {
            // Clear hub, stacking ring, mirror band, data; then the clear rim. All sizes as on a real one.
            float e = 1.5 / radius, data = smoothstep(0.36 - e, 0.36, r) * smoothstep(0.975 + e, 0.975, r), hub = smoothstep(0.125 - e, 0.125, r) * smoothstep(1.0 + e, 1.0, r); 
            float3 pic = plain(fx.src(clamp(v * min(fx.size.x, fx.size.y) / fx.size * 0.5 + 0.5, 0.0, 1.0))), metal = float3(0.66, 0.68, 0.73) * (0.72 + 0.36 * pow(abs(dot(out_, float2(cos(fx.time * p.speed + 0.6), sin(fx.time * p.speed + 0.6)))), 6.0));
            float3 plate = mix(pic, metal * (0.35 + 0.65 * luma(pic) * (1.0 - p.metal) + 0.65 * p.metal), p.metal); float3 clear_ = mix(float3(0.80), metal, 0.5) * (0.85 + 0.3 * smoothstep(0.012, 0.0, abs(r - 0.29)) - 0.25 * smoothstep(0.010, 0.0, abs(r - 0.36)));
            c = mix(clear_, plate, data); a = hub * mix(0.55 + 0.35 * smoothstep(0.03, 0.0, abs(r - 0.29)), 1.0, data) * (fx.margin ? s.a : 1.0); light *= mix(0.25, 1.0, data);
          }
          c = c + light * (1.0 - 0.55 * clamp(c, 0.0, 1.0)); return premul(clamp(c, 0.0, 1.0), a);
        }
        """)
}
