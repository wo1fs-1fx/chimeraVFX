import EditCore

extension Y2KEffects {
    /// A mouse arrow, eleven pixels wide. `pointer` gives its color at a pixel, measured from the tip.
    static let arrow = """
    constant ushort arrow[17] = { 0x400, 0x600, 0x700, 0x780, 0x7C0, 0x7E0, 0x7F0, 0x7F8, 0x7FC, 0x7FE, 0x7FF, 0x7E0, 0x770, 0x670, 0x438, 0x038, 0x018 };
    static bool inArrow(int2 q) { return q.x >= 0 && q.y >= 0 && q.x < 11 && q.y < 17 && ((arrow[q.y] >> (10 - q.x)) & 1) != 0; }
    static float4 pointer(int2 q) { if (!inArrow(q)) return 0.0; bool rim = !inArrow(q - int2(1, 0)) || !inArrow(q + int2(1, 0)) || !inArrow(q - int2(0, 1)) || !inArrow(q + int2(0, 1)); return float4(float3(rim ? 0.0 : 1.0), 1.0); }

    """

    /// What windows of the time are made of: boxes, gray edges, signs on buttons, and text out of a sheet.
    static let windowParts = """
    // Everything below is measured in pixels of an old screen; u is how many real ones each takes. Boxes are left, top, right, bottom.
    static float box(float2 q, float4 r, float u) { float2 a = clamp((q - r.xy) * u + 0.5, 0.0, 1.0) * clamp((r.zw - q) * u + 0.5, 0.0, 1.0); return a.x * a.y; }
    static float soft(float2 q, float4 r, float radius) { return sdBox(q - (r.xy + r.zw) * 0.5, (r.zw - r.xy) * 0.5, radius); }
    // A gray face with a two pixel edge that looks raised, or pressed in.
    static float3 relief(float3 c, float3 face, float2 q, float4 r, float u, bool down) {
      float l = min(q.x - r.x, q.y - r.y), h = min(r.z - q.x, r.w - q.y), d = min(l, h); bool lit = l < h;
      float3 outer = lit ? (down ? 0.50 : 1.0) : (down ? 1.0 : 0.05), inner = lit ? (down ? 0.05 : 0.88) : (down ? 0.88 : 0.50);
      float3 k = mix(face, inner, clamp((2.0 - d) * u + 0.5, 0.0, 1.0)); k = mix(k, outer, clamp((1.0 - d) * u + 0.5, 0.0, 1.0)); return mix(c, k, box(q, r, u));
    }
    // Signs on buttons: 0 to 2 minimize, maximize, close; 3 to 7 play, pause, stop, back, forward; 8 a speaker.
    static float tri(float2 d, float s) { return max(-d.x - 0.5 * s, 0.86 * abs(d.y) + 0.5 * d.x - 0.45 * s); }
    static float mark(int kind, float2 d) {
      switch (kind) {
        case 0: return sdBox(d - float2(-1.0, 3.0), float2(3.0, 1.0), 0.0);
        case 1: return max(sdBox(d, float2(4.5, 4.0), 0.0), -sdBox(d - float2(0.0, 0.5), float2(3.5, 2.5), 0.0));
        case 2: return min(sdSegment(d, float2(-2.8), float2(2.8)), sdSegment(d, float2(-2.8, 2.8), float2(2.8, -2.8))) - 0.95;
        case 3: return tri(d, 6.0);
        case 4: return sdBox(float2(abs(d.x) - 2.4, d.y), float2(1.2, 4.0), 0.0);
        case 5: return sdBox(d, float2(3.5), 0.0);
        case 6: d.x = -d.x;
        case 7: return min(tri(d + float2(1.2, 0.0), 4.8), sdBox(d - float2(3.6, 0.0), float2(0.9, 3.6), 0.0));
      }
      float cone = max(max(abs(d.y) - 1.8 - max(d.x + 3.0, 0.0) * 0.9, -d.x - 5.0), d.x + 0.4), r = length(d - float2(-1.5, 0.0)); return min(cone, max(min(abs(r - 3.6), abs(r - 6.0)) - 0.55, abs(d.y) - (d.x + 1.5) * 0.9));
    }
    // Text out of the sheet: `from` is the point of it (in real pixels) that belongs at `to`; only what is inside the box shows.
    static float words(FX fx, float2 q, float2 to, float2 from, float4 inside, float u) { return fx.aux(0, ((q - to) * u + from) / fx.size).a * box(q, inside, u); }

    """

    static let desktopWindow = EffectDef(
        "desktopWindow", "Desktop Window", .y2k,
        about: "Puts the picture into a program window from around the year 2000: title bar, buttons and, if you like, a menu and a player whose slider follows the clip, on a desktop with little icons.",
        tags: ["computer", "operating system", "window frame", "ui", "media player", "vaporwave", "webcore", "screen", "retro", "y2k", "1990s", "2000s", "windows", "95 style", "old computer", "popup", "program", "website", "window"],
        params: [
            .choice("theme", "Theme", "gray", [("gray", "Classic Gray"), ("blue", "Glossy Blue"), ("silver", "Brushed Silver"), ("pink", "Candy Pink")], "The look of the window"),
            .text("title", "Title", "summer_2002.avi", "Written in the title bar"),
            .percent("size", "Window Size", 94, 20...200, "How much of the frame the window takes"),
            .spot("center", "Position", 50, 50, "The middle of the window; key frames drag it around"),
            .percent("ui", "Interface Size", 100, 40...250, "Size of text, buttons and borders"),
            .choice("parts", "Parts", "both", [("plain", "Only the Title"), ("menu", "Menu"), ("player", "Player"), ("both", "Menu and Player")], "What surrounds the picture"),
            .choice("behind", "Behind", "desktop", [("desktop", "Desktop with Icons"), ("color", "Plain Color"), ("picture", "Blurred Picture"), ("clear", "See-Through")], "What shows around the window"),
            .color("color", "Desktop Color", "#2E8B8B", "The color behind the window").when("behind", "desktop", "color"),
            .toggle("pointer", "Pointer", true, "A mouse arrow that hovers over the window"),
        ],
        presets: [
            EffectPreset("Glossy Blue Player", ["theme": "blue", "color": "#4E8FE0", "title": "party video 01.mpg"]),
            EffectPreset("Brushed Silver", ["theme": "silver", "color": "#7A8CB4", "title": "Home Movie", "parts": "player"]),
            EffectPreset("Candy Pink", ["theme": "pink", "color": "#FFB9DA", "title": "my diary <3", "parts": "player"]),
            EffectPreset("Photo Viewer", ["parts": "menu", "title": "holiday_042.jpg", "color": "#3A3F8F"]),
            EffectPreset("Only the Window", ["behind": "clear", "size": 100, "pointer": false]),
        ],
        passes: [.blur(scale: 0.25) { _ in 40 }, .run("desktop")],
        // Texts lie far apart on the sheet, so that long ones never meet: the title above, icon names in the middle, menu and time below.
        assets: [.lines { p, clock in
            let theme = p.text("theme"), em = p["ui"] / 100 * 3
            let font = ["blue": "Trebuchet MS", "silver": "Lucida Grande", "pink": "Chalkboard SE"][theme] ?? "Tahoma", small = theme == "blue" ? "Tahoma" : font
            let seconds = Int(max(0, clock)), time = "\(seconds / 60):" + (seconds % 60 < 10 ? "0" : "") + "\(seconds % 60)"
            // Only the metal window has its title in the middle; it stands two lines lower, out of reach of the tallest title bar.
            let central: [EffectAsset.Line] = theme == "silver" ? [.init("\n\n" + p.text("title"), at: Vec2(50, 0), anchor: Vec2(0.5, 0), size: 12.5 * em, font: font, weight: 700)] : []
            return central + [
                .init(p.text("title"), at: Vec2(0, 0), size: 12.5 * em, font: font, weight: 700),
                .init("File    Edit    View    Play    Help", at: Vec2(0, 100), anchor: Vec2(0, 1), size: 11.5 * em, font: small, weight: 400),
                .init("My Stuff\nPictures\nMusic\nCrushes\nTrash", at: Vec2(50, 50), anchor: Vec2(0.5, 0.5), size: 10.5 * em, font: small, weight: 400),
                .init(time, at: Vec2(100, 100), anchor: Vec2(1, 1), size: 12.5 * em, font: small, weight: 700),
            ]
        }],
        animated: true,
        shader: arrow + charms + windowParts + """
        // Desktop icons, sixteen pixels wide, two bits a pixel: 0 clear, 1 outline, 2 color, 3 light. A computer, a photo, a song, a heart, a bin.
        constant uint icons[80] = {
          0x00000000, 0x05555550, 0x07FFFFD0, 0x07AAAAD0, 0x07BEAAD0, 0x07BAAAD0, 0x07AAAAD0, 0x07AAAAD0, 0x07FFFFD0, 0x05555550, 0x0007D000, 0x15555554, 0x7FFFFFE9, 0x6AAAA5A9, 0x55555555, 0x00000000,
          0x00000000, 0x55555555, 0x7FFFFFFD, 0x7AAAAAAD, 0x7AAAAFAD, 0x7AAAAFAD, 0x7AAAAAAD, 0x7A9AAAAD, 0x7A56A6AD, 0x795595AD, 0x7555555D, 0x7555555D, 0x7FFFFFFD, 0x55555555, 0x00000000, 0x00000000,
          0x00000000, 0x00155554, 0x001AAAA4, 0x001AAAA4, 0x00155554, 0x00190064, 0x00190064, 0x00190064, 0x00190064, 0x05591564, 0x1EA97AA4, 0x1AA96AA4, 0x1AA96AA4, 0x05541550, 0x00000000, 0x00000000,
          0x00000000, 0x00000000, 0x05500550, 0x1AA41AA4, 0x6FA96AA9, 0x6EAAAAA9, 0x6AAAAAA9, 0x6AAAAAA9, 0x1AAAAAA4, 0x06AAAA90, 0x01AAAA40, 0x006AA900, 0x001AA400, 0x00069000, 0x00014000, 0x00000000,
          0x00000000, 0x00055000, 0x05555550, 0x1FFFFFA4, 0x05555550, 0x079A6990, 0x079A6990, 0x079A6990, 0x079A6990, 0x079A6990, 0x079A6990, 0x079A6990, 0x079A6990, 0x069A6990, 0x01555540, 0x00000000 };
        constant float3 iconColors[5] = { float3(0.45, 0.80, 0.92), float3(0.42, 0.68, 1.0), float3(0.72, 0.52, 1.0), float3(1.0, 0.36, 0.60), float3(0.70, 0.76, 0.82) };

        // Shiny plastic: light comes through at the bottom and lies on the upper half.
        static float3 gel(float3 under, float2 q, float4 r, float d, float u, float3 c) {
          float v = clamp((q.y - r.y) / (r.w - r.y), 0.0, 1.0); float3 k = mix(c * 0.78, clamp(c * 1.12 + 0.16, 0.0, 1.0), v * v); k = mix(k, float3(1.0), smoothstep(-1.0, -2.2, d) * smoothstep(0.52, 0.46, v) * (0.82 - 0.9 * v));
          under = mix(under, c * 0.42, edge(d * u)); return mix(under, k, edge((d + 1.0) * u));
        }
        float4 desktop(FX fx, P p) {
          float u = 3.0 * p.ui * fx.px; int theme = p.theme; bool menu = p.parts == 1 || p.parts == 3, player = p.parts >= 2;
          float side = theme == 0 ? 4.0 : (theme == 1 ? 4.0 : (theme == 2 ? 8.0 : 7.0)), top = theme == 0 ? 24.0 : (theme == 1 ? 29.0 : (theme == 2 ? 25.0 : 28.0)), rows = menu ? 19.0 : 0.0, foot = player ? 44.0 + (theme > 1 ? 4.0 : 1.0) : side;
          // The largest window that shows the whole picture, on whole pixels.
          float2 full = fx.size / u, extra = float2(2.0 * side, top + rows + foot), room = full * p.size - extra; float tall = max(min(room.y, room.x / fx.aspect), 16.0);
          float2 pic = round(float2(tall * fx.aspect, tall) * u) / u, win = pic + extra, q = fx.pos / u - round((p.center * full - win * 0.5) * u) / u; float4 r = 0.0;
          if (p.behind == 2) r = float4(plain(fx.pass(0, (fx.uv - 0.5) * 0.9 + 0.5)) * 0.72, 1.0);
          if (p.behind < 2) {
            float2 d = fx.pos / u; float3 c = p.color.rgb; float v = fx.uv.y;
            if (theme == 1) { c = mix(c * 0.84, mix(c, float3(1.0), 0.22), v); float w = v + 0.10 * sin(fx.uv.x * 3.4 + 0.6) - 0.62; c = mix(c, c * 1.10 + 0.03, smoothstep(0.0, 0.004, w)); w = v - 0.08 * sin(fx.uv.x * 4.1 + 2.0) - 0.76; c = mix(c, c * 1.08 + 0.04, smoothstep(0.0, 0.004, w)); }
            if (theme == 2) c *= (1.08 - 0.30 * v) * (0.975 + 0.05 * step(2.0, fmod(d.y, 4.0)));
            if (theme == 3) { float2 g = d / 26.0; g.x += 0.5 * fmod(floor(g.y), 2.0); c = mix(c, mix(c, float3(1.0), 0.55), smoothstep(0.04, -0.04, charm(1, (fract(g) - 0.5) / 0.46))); }
            // Icons stand in the free strip on the left, if there is one.
            float strip = (full.x - win.x) * 0.5, mid = round(min(strip * 0.5, 32.0) * u) / u; if (p.behind == 0 && strip > 40.0) for (int i = 0; i < 5; i++) {
              float y = 14.0 + 62.0 * float(i); int2 g = int2(floor((d - float2(mid - 16.0, y)) / 2.0));
              if (g.x >= 0 && g.y >= 0 && g.x < 16 && g.y < 16) { uint k = (icons[i * 16 + g.y] >> (2 * (15 - g.x))) & 3; float3 n = iconColors[i]; if (k > 0) c = k == 1 ? float3(0.08, 0.07, 0.16) : (k == 2 ? n * (1.06 - 0.022 * float(g.y)) : mix(n, float3(1.0), 0.78)); }
              float em = 10.5 * 1.2 * u; float2 from = float2(fx.size.x * 0.5, fx.size.y * 0.5 + (float(i) - 2.0) * em); float4 in_ = float4(0.0, y + 34.0, mid * 2.0, y + 46.0); float2 to = float2(mid, y + 40.0);
              bool light = luma(p.color.rgb) > 0.66; if (!light) c = mix(c, p.color.rgb * 0.2, 0.75 * words(fx, d - 1.0, to, from, in_ + 1.0, u)); c = mix(c, light ? p.color.rgb * p.color.rgb * 0.45 : float3(1.0), words(fx, d, to, from, in_, u));
            }
            r = float4(c, 1.0);
          }
          // The frame: its outline, then its material.
          float4 body = float4(0.0, 0.0, win); float round_ = theme == 0 ? 0.0 : (theme == 1 ? 8.0 : (theme == 2 ? 7.0 : 13.0)), e = theme == 1 ? max(soft(q, float4(0.0, 0.0, win.x, win.y + 20.0), round_), q.y - win.y) : soft(q, body, round_);
          if (p.behind != 3) r.rgb *= 1.0 - (theme == 0 ? 0.32 : 0.42) * smoothstep(theme == 0 ? 6.0 : 16.0, -4.0, soft(q, body + float4(3.0, 5.0, 3.0, 6.0), round_)) * step(0.0, e);
          float cover = edge(e * u), v = clamp(q.y / top, 0.0, 1.0); float3 c = 0.0, face, ink = 0.05, accent;
          if (theme == 0) {
            face = 0.755; accent = float3(0.02, 0.05, 0.50); c = relief(c, face, q, body, u, false); c = mix(c, mix(accent, float3(0.10, 0.55, 0.86), clamp(q.x / win.x, 0.0, 1.0)), box(q, float4(4.0, 4.0, win.x - 4.0, 22.0), u));
          } else if (theme == 1) {
            face = mix(float3(0.95, 0.97, 1.0), float3(0.80, 0.87, 0.97), smoothstep(win.y - foot, win.y, q.y)); accent = float3(0.10, 0.42, 0.94);
            // Lacquer: a bright line on top, a dip below it, then lighter again toward the bottom edge.
            c = mix(float3(0.05, 0.33, 0.88), float3(0.16, 0.52, 1.0), smoothstep(0.30, 0.92, v)); c = mix(c, float3(0.46, 0.74, 1.0), smoothstep(0.26, 0.05, v)); c = mix(c, float3(0.02, 0.22, 0.70), smoothstep(0.92, 1.0, v) * 0.8); if (q.y > top) c = float3(0.06, 0.32, 0.86);
            c = mix(c, float3(0.02, 0.15, 0.55), clamp((1.0 + e) * u + 0.5, 0.0, 1.0));
          } else if (theme == 2) {
            // Brushed metal: long fine scratches under a slow change of light.
            float2 g = floor(q * u) / max(u, 1.0); float scratch = noise2(float3(g.x * 0.012, g.y * 1.9, 3.0)).x * 0.6 + noise2(float3(g.x * 0.05, g.y * 3.7, 9.0)).x * 0.4; face = float3(0.775, 0.785, 0.805) + 0.05 * scratch + 0.07 * cos(q.x / win.x * 9.0 + 0.8) * (1.0 - q.y / win.y * 0.5) - 0.05 * q.y / win.y;
            c = face; accent = float3(0.20, 0.52, 0.94); c = mix(c, float3(1.0), 0.75 * clamp((2.0 + e) * u + 0.5, 0.0, 1.0)); c = mix(c, float3(0.36, 0.38, 0.43), clamp((1.0 + e) * u + 0.5, 0.0, 1.0)); ink = 0.16;
          } else {
            face = mix(float3(1.0, 0.86, 0.94), float3(1.0, 0.70, 0.86), q.y / win.y); accent = float3(1.0, 0.32, 0.62); c = face; float2 g = q / 13.0; g.x += 0.5 * fmod(floor(g.y), 2.0);
            c = mix(c, mix(float3(1.0, 0.62, 0.82), float3(1.0, 0.40, 0.70), v), step(q.y, top)); c = mix(c, mix(c, float3(1.0), 0.32), step(q.y, top) * edge((length(fract(g) - 0.5) - 0.17) * 13.0 * u)); c = mix(c, float3(1.0), 0.5 * smoothstep(0.42, 0.36, v) * step(3.0, -e));
            c = mix(c, float3(1.0), clamp((3.0 + e) * u + 0.5, 0.0, 1.0)); c = mix(c, float3(0.92, 0.26, 0.56), clamp((1.0 + e) * u + 0.5, 0.0, 1.0)); ink = float3(0.80, 0.14, 0.44);
          }
          // Title: on the left, or in the middle of the metal one if that is wide enough.
          float em = 12.5 * u, mid = theme == 0 ? 13.2 : top * 0.5 + (theme == 3 ? 1.0 : 0.0); float3 paper = theme == 2 ? float3(0.12, 0.13, 0.17) : float3(1.0), under = theme == 2 ? float3(1.0) : (theme == 3 ? float3(0.80, 0.14, 0.44) : float3(0.0, 0.05, 0.30)); float4 bar = theme == 2 ? float4(side + 58.0, 3.0, win.x - side, top - 2.0) : float4(side, 1.0, win.x - side - 62.0, top - 1.0);
          bool central = theme == 2 && win.x > 300.0; float2 to = float2(central ? win.x * 0.5 : (theme == 0 ? 8.0 : (theme == 2 ? side + 64.0 : 11.0)), mid), from = central ? float2(fx.size.x * 0.5, 3.0 * em) : float2(0.0, 0.6 * em); float2 low = theme == 3 ? float2(0.0, 1.3) : float2(theme == 2 ? 0.0 : 1.0, 1.0);
          if (theme > 0) c = mix(c, under, (theme == 2 ? 0.7 : 0.75) * words(fx, q - low, to, from, bar, u)); c = mix(c, paper, words(fx, q, to, from, bar, u));
          // Three buttons.
          for (int i = 0; i < 3; i++) {
            float k = float(2 - i);
            if (theme == 0) { float x = win.x - 6.0 - 16.0 - k * 16.0 - (i < 2 ? 2.0 : 0.0); float4 b = float4(x, 6.0, x + 16.0, 20.0); c = relief(c, face, q, b, u, false); c = mix(c, ink, edge(mark(i, q - float2(x + 7.5, 12.5)) * u)); }
            if (theme == 1) { float x = win.x - 7.0 - 19.0 - k * 21.0; float4 b = float4(x, 5.0, x + 19.0, 24.0); float d = soft(q, b, 4.0); c = mix(c, float3(1.0), edge(d * u)); c = gel(c, q, b + float4(1.0, 1.0, -1.0, -1.0), d + 1.0, u, i == 2 ? float3(0.93, 0.30, 0.18) : accent); c = mix(c, float3(1.0), edge(mark(i, q - (b.xy + b.zw) * 0.5) * u)); }
            if (theme == 2) { float x = side + 4.0 + float(i) * 18.0; float4 b = float4(x, 6.0, x + 13.0, 19.0); float d = soft(q, b, 6.5); c = mix(c, float3(1.0), 0.6 * edge((soft(q, b + float4(0.0, 1.0, 0.0, 1.0), 6.5)) * u)); c = gel(c, q, b, d, u, i == 0 ? float3(0.95, 0.42, 0.55) : (i == 1 ? float3(0.62, 0.52, 0.95) : float3(0.30, 0.68, 0.95))); }
            if (theme == 3) { float2 b = q - float2(win.x - 19.0 - k * 20.0, 15.0); int form = i == 0 ? 4 : (i == 1 ? 2 : 1); float d = charm(form, b / 14.0) * 14.0; c = mix(c, float3(0.84, 0.16, 0.48), edge((d - 1.6) * u)); c = mix(c, i == 0 ? float3(1.0) : (i == 1 ? float3(1.0, 0.92, 0.48) : float3(1.0, 0.98, 1.0)), edge(d * u)); }
          }
          if (menu) { c = mix(c, theme == 0 ? face : (theme == 1 ? float3(0.95, 0.97, 1.0) : face), box(q, float4(side, top, win.x - side, top + rows), u)); c = mix(c, ink, words(fx, q, float2(side + 7.0, top + rows * 0.5 - 0.5), float2(0.0, fx.size.y - 0.6 * 11.5 * u), float4(side, top, min(win.x - side, side + 190.0), top + rows), u)); }
          // The picture, set into the frame.
          float4 view = float4(side, top + rows, side + pic.x, top + rows + pic.y); if (theme == 1) c = mix(c, face, box(q, float4(side, view.y, win.x - side, win.y - 4.0), u));
          c = mix(c, float3(0.0), box(q, view, u)); float2 at = (q - view.xy) / pic; if (all(at >= 0.0) && all(at <= 1.0)) { float4 s = fx.src(at); c = s.rgb + (1.0 - s.a) * 0.02; }
          if (theme == 0) { float l = min(q.x - view.x, q.y - view.y), h = min(view.z - q.x, view.w - q.y), d = min(l, h); float in_ = box(q, view, u); c = mix(c, l < h ? float3(0.05) : float3(0.88), in_ * clamp((2.0 - d) * u + 0.5, 0.0, 1.0)); c = mix(c, l < h ? float3(0.5) : float3(1.0), in_ * clamp((1.0 - d) * u + 0.5, 0.0, 1.0)); }
          else { float d = max(max(view.x - q.x, q.x - view.z), max(view.y - q.y, q.y - view.w)); c = mix(c, theme == 1 ? float3(0.30, 0.42, 0.62) : (theme == 2 ? float3(0.20, 0.21, 0.25) : float3(1.0)), step(0.0, d + 0.5 / u) * edge((d - (theme == 3 ? 2.0 : 1.0)) * u) * cover); if (theme == 3) c = mix(c, float3(0.96, 0.44, 0.68), edge((abs(d - 2.5) - 0.5) * u)); }
          if (player) {
            // The slider shows how far the clip is.
            float y = view.w, done = clamp(fx.progress, 0.0, 1.0); float4 groove = float4(side + 9.0, y + 7.0, win.x - side - 9.0, y + 11.0); float x = mix(groove.x, groove.z, done); float d = soft(q, groove, theme == 0 ? 0.0 : 2.0);
            if (theme == 0) { c = relief(c, float3(0.95), q, groove, u, true); c = mix(c, accent, box(q, float4(groove.x + 1.0, groove.y + 1.0, x, groove.w - 1.0), u)); c = relief(c, face, q, float4(x - 5.0, y + 2.0, x + 5.0, y + 16.0), u, false); }
            else {
              c = mix(c, theme == 3 ? float3(0.92, 0.34, 0.60) : float3(0.30, 0.36, 0.48), edge((d - 1.0) * u)); c = mix(c, theme == 2 ? float3(0.42, 0.45, 0.50) : float3(1.0), edge(d * u)); c = mix(c, accent, edge(max(d + (theme == 3 ? 0.0 : 0.4), q.x - x) * u)); c = mix(c, float3(1.0), 0.45 * edge(max(d + 0.8, max(q.x - x, q.y - y - 8.6)) * u));
              float4 knob = float4(x - 6.5, y + 2.5, x + 6.5, y + 15.5); if (theme == 3) { float h = charm(1, (q - float2(x, y + 9.0)) / 17.0) * 17.0; c = mix(c, float3(0.80, 0.10, 0.42), edge((h - 1.4) * u)); c = mix(c, mix(float3(1.0, 0.62, 0.80), accent, clamp((q.y - y) / 16.0, 0.0, 1.0)), edge(h * u)); c = mix(c, float3(1.0), edge((length(q - float2(x - 3.4, y + 6.2)) - 1.3) * u)); } else c = gel(c, q, knob, soft(q, knob, theme == 1 ? 3.0 : 6.5), u, theme == 1 ? float3(0.45, 0.72, 1.0) : float3(0.80, 0.84, 0.90));
            }
            for (int i = 0; i < 5; i++) {
              float2 m = float2(side + 20.0 + 25.0 * float(i), y + 30.0); float4 b = float4(m - float2(11.0, 10.0), m + float2(11.0, 10.0)); bool on = i == 0; float3 sign_ = theme == 0 ? ink : float3(1.0);
              if (theme == 0) { c = relief(c, on ? float3(0.86) : face, q, b, u, on); if (on) m += 1.0; }
              else if (theme == 2) { b = float4(m - 10.0, m + 10.0); c = mix(c, float3(1.0), 0.6 * edge((length(q - m - float2(0.0, 1.0)) - 10.5) * u)); c = gel(c, q, b, length(q - m) - 10.0, u, on ? accent : float3(0.72, 0.76, 0.83)); if (!on) sign_ = float3(0.18, 0.20, 0.28); }
              else c = gel(c, q, b, soft(q, b, theme == 1 ? 5.0 : 10.0), u, on ? (theme == 1 ? float3(0.18, 0.72, 0.30) : float3(1.0, 0.30, 0.60)) : (theme == 1 ? accent : float3(1.0, 0.55, 0.78)));
              c = mix(c, sign_, edge(mark(3 + i, q - m) * u));
            }
            // Time on the right, and the volume where there is room for it.
            float right = win.x - side - 9.0; float4 in_ = float4(right - 44.0, y + 18.0, right + 1.0, y + 42.0); if (win.x > 210.0) c = mix(c, ink, words(fx, q, float2(right, y + 30.0), float2(fx.size.x, fx.size.y - 0.6 * em), in_, u));
            if (win.x > 290.0) {
              float2 m = float2(right - 104.0, y + 30.0); c = mix(c, ink, edge(mark(8, q - m) * u)); float a = m.x + 13.0, k = (q.x - a) / 36.0; float wedge = max(max(-k, k - 1.0) * 36.0, max(q.y - m.y - 4.5, m.y + 4.5 - 9.0 * k - q.y)); c = mix(c, mix(ink, float3(1.0), 0.55), edge(wedge * u)); c = mix(c, theme == 0 ? accent : mix(accent, float3(1.0), 0.1), edge(max(wedge, k * 36.0 - 26.0) * u));
            }
          }
          r = over(premul(clamp(c, 0.0, 1.0), cover), r);
          if (p.pointer) { float t = fx.time; float2 m = win * float2(0.60 + 0.07 * sin(t * 0.9), 0.60 + 0.09 * sin(t * 0.63 + 1.0)); r = over(pointer(int2(floor(q - round(m * u) / u))), r); }
          return fx.margin ? r * fx.inside(fx.uv) : r; // another effect may have made room around the clip: the desktop ends where the clip does
        }
        """)
}
