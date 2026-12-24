import EditCore

extension GlitchEffects {
    static let bitCrush = EffectDef(
        "bitCrush", "Bit Crush", .glitch,
        about: "The picture with most of its bits thrown away: coarse pixels, a handful of tones per color and flipped bits that turn smooth areas into loud patterns.",
        tags: ["8 bit", "lofi", "posterize", "low color", "dither", "xor", "digital", "crushed", "noise", "pixelated", "retro game"],
        params: [
            .number("bits", "Bits per Color", 2, 1...8, .none, "1 leaves eight colors in all, 8 is the full picture; steps in between mix"),
            .px("pixel", "Pixel Size", 8, 1...200, "Size of one coarse pixel", slider: 1...60),
            .percent("dither", "Dither", 60, 0...100, "Mixes neighboring tones with a dot pattern"),
            .percent("flips", "Bit Errors", 25, 0...100, "Patches where bits are flipped by their position"),
            .percent("channels", "Channel Errors", 30, 0...100, "Pushes red, green and blue apart by whole pixels, and swaps them in the patches"),
            .percent("boost", "Contrast", 25, 0...100, "Spreads the tones before they are cut, so few bits still look rich"),
            .number("speed", "Speed", 5, 0...30, .none, "New errors per second", slider: 0...15),
            .seed(),
        ],
        presets: [
            EffectPreset("Eight Colors", ["bits": 1, "pixel": 7, "dither": 100, "flips": 0, "channels": 0, "boost": 40]),
            EffectPreset("Flipped Bits", ["bits": 5, "pixel": 6, "flips": 100, "dither": 0, "channels": 20]),
            EffectPreset("Flat Tones", ["bits": 2, "pixel": 2, "dither": 0, "flips": 0, "channels": 0, "boost": 35]),
            EffectPreset("Broken Cartridge", ["bits": 1.5, "pixel": 14, "flips": 60, "channels": 90]),
        ],
        animated: true,
        shader: tools + """
        // One channel with few levels. Whole numbers of bits are exact; between them the two results mix.
        static float3 fewer(float3 c, float bits, float d) {
          float a = exp2(floor(bits)) - 1.0, b = exp2(ceil(bits)) - 1.0;
          return mix(floor(c * a + d) / a, floor(c * b + d) / b, fract(bits));
        }
        float4 effect(FX fx, P p) {
          float s = salt(fx, p.seed), k = floor(fx.time * p.speed), size = max(p.pixel, 1.0); float2 cell = floor(fx.pos / size), full = fx.size / size;
          // Errors come in patches of whole blocks of 8 pixels.
          float2 block = floor(cell / 8.0); float3 h = hash33(float3(floor(block / float2(4.0, 1.0)), k + s)), g = hash33(float3(floor(block / float2(8.0, 4.0)), floor(k / 3.0) + s));
          if (g.x > 1.0 - p.flips * 0.7) h = g.zxy;
          float hit = max(step(1.0 - p.flips * 0.5, h.x), step(1.0 - p.flips * 0.7, g.x)), push = floor((1.0 + 2.0 * step(0.7, h.y)) * p.channels * 2.4 + 0.5);
          float2 at = (cell + 0.5) / full, off = float2(push / full.x, 0.0); float4 c = pick(fx, at), r = pick(fx, at - off), b = pick(fx, at + off);
          float3 v = float3(plain(r).r, plain(c).g, plain(b).b); float alpha = max(c.a, max(r.a, b.a) * step(0.001, push));
          v = clamp(mix(v, v * v * (3.0 - 2.0 * v), p.boost) * (1.0 + 0.25 * p.boost), 0.0, 1.0);
          float d = 0.5 + (bayer8(cell) - 0.5) * p.dither;
          if (hit > 0.5) {
            // The tones as whole numbers, their bits flipped with the bits of the position: the pattern of a wrong address.
            uint3 n = uint3(v * 255.0); uint2 q = uint2(int2(cell) & 255); uint x = h.z < 0.35 ? (q.x ^ q.y) : (h.z < 0.7 ? (q.x & q.y) * 2u : q.x * 4u ^ q.y);
            uint keep = 255u << uint(clamp(8.0 - p.bits, 0.0, 7.0)); n ^= uint3(x, x * 2u, x + 64u) & (h.y < 0.5 ? 0xE0u : 0xF8u);
            v = float3(n & keep & 255u) / 255.0; if (h.y < p.channels) v = h.z < 0.5 ? v.gbr : v.brg;
          }
          // The outline of a title loses its soft edge, too, once pixels are coarse.
          alpha = mix(alpha, floor(alpha + 0.5 + (bayer8(cell) - 0.5) * 0.6 * p.dither), clamp(size / fx.px - 1.0, 0.0, 1.0));
          return premul(clamp(fewer(v, p.bits, d), 0.0, 1.0), clamp(alpha, 0.0, 1.0));
        }
        """)

    static let corruptFile = EffectDef(
        "corruptFile", "Corrupt File", .glitch,
        about: "A picture file with wrong bytes in it: fine at the top, then rows slip sideways, colors tip over and pieces repeat, worse with every error. Like a photo rescued from a broken card.",
        tags: ["data", "databend", "jpeg", "broken", "bytes", "damaged", "error", "lost photo", "corrupted file", "file error", "broken file", "cursed image", "bent data", "recovered"],
        params: [
            .percent("amount", "Amount", 65, 0...100, "How many errors, and how bad"),
            .percent("start", "Fine Until", 28, 0...100, "Where in the picture the damage begins, from the top"),
            .px("block", "Block Size", 24, 4...200, "Size of the pieces the file is made of", slider: 8...80),
            .percent("shift", "Shift", 60, 0...100, "How far the rows slip sideways"),
            .percent("colors", "Wrong Colors", 70, 0...100, "How far the colors tip over"),
            .percent("repeats", "Repeats", 35, 0...100, "Rows that are read again and again, and slanted ones"),
            .number("speed", "Speed", 1.5, 0...20, .none, "New damage per second; 0 keeps one picture", slider: 0...8),
            .seed(),
        ],
        presets: [
            EffectPreset("Lost Photo", ["amount": 45, "start": 45, "speed": 0, "repeats": 10]),
            EffectPreset("Wrong Stride", ["amount": 80, "start": 15, "repeats": 100, "colors": 25, "shift": 100]),
            EffectPreset("Tipped Colors", ["amount": 80, "start": 10, "shift": 15, "colors": 100, "repeats": 0]),
            EffectPreset("Total Loss", ["amount": 100, "start": 0, "speed": 8, "block": 36, "repeats": 70]),
        ],
        animated: true,
        shader: tools + """
        static float3 toYCC(float3 c) { float y = dot(c, float3(0.299, 0.587, 0.114)); return float3(y, (c.b - y) * 0.564, (c.r - y) * 0.713); }
        static float3 fromYCC(float3 c) { return float3(c.x + 1.403 * c.z, c.x - 0.344 * c.y - 0.714 * c.z, c.x + 1.773 * c.y); }
        float4 effect(FX fx, P p) {
          float b = max(p.block, 2.0), s = salt(fx, p.seed) + floor(fx.time * p.speed) * 7.7; float2 n = ceil(fx.size / b), cell = floor(fx.pos / b), in_ = fx.pos - cell * b;
          float first = p.start * n.y * (0.9 + 0.2 * hash11(s)), place = (cell.y - first) * n.x + cell.x;
          if (place < 0.0 || p.amount <= 0.0) return fx.src();
          // The file is read block by block, row by row. Each error on the way moves and tints everything after it.
          float share = (1.0 - p.start * 0.8) * n.x * n.y, errors = ceil(p.amount * 11.0), slip = 0.0, slant = 0.0, again = 0.0; float3 tip = float3(0.0); float mix_ = 0.0, near_ = 1e6, at = 0.0;
          for (float i = 0.0; i < errors; i += 1.0) {
            float3 h = hash32(float2(i, s)), g = hash32(float2(i + 31.0, s)); at += (0.25 + 1.5 * h.x) * share / (errors + 0.5) * (i < 0.5 ? 0.3 : 1.0);
            float past = place - floor(at); if (past < 0.0) break;
            near_ = past; slip += floor((g.x - 0.5) * p.shift * n.x * 0.8); mix_ = g.z;
            // Colors drift around the middle, so ten errors are not simply white.
            tip = tip * 0.55 + (float3(h.y, h.z, g.y) - 0.5) * float3(0.7, 0.75, 0.75) * p.colors;
            slant = h.z < p.repeats * 0.45 ? (g.y - 0.5) * 3.0 : 0.0; again = g.z < p.repeats * 0.5 ? 1.0 + floor(h.y * 3.0) : 0.0;
          }
          if (near_ > 9e5) return fx.src();
          float2 q = cell; float row = floor(near_ / n.x);
          if (again > 0.5) q.y -= fmod(row, 8.0) - fmod(row, again);
          float2 uv = (q * b + in_ + float2(slip * b + slant * (row * b + in_.y), 0.0)) / fx.size;
          // Shifted rows go on with the row below, as a file does.
          float over_ = floor(uv.x); uv = float2(uv.x - over_, uv.y + over_ * b / fx.size.y);
          float3 junk = hash33(float3(cell, s)); bool torn = near_ < 3.0 + 14.0 * mix_ * p.amount || junk.x < 0.02 * p.amount;
          if (torn && junk.y < 0.75) uv = (floor(uv * n) + 0.5) / n;
          float4 c = pick(fx, uv); float3 y = toYCC(plain(c)) + tip;
          // Right at an error a few blocks are pure garbage: single waves in loud colors.
          if (torn) { float2 w = in_ / b * PI * floor(1.0 + junk.yz * float2(7.0, 3.0)); y += float3(0.45 * cos(w.x) * cos(w.y), (junk.xz - 0.5) * 0.7 * p.colors); }
          float3 v = fromYCC(y); if (mix_ < p.colors * 0.3) v = v.gbr; else if (mix_ > 1.0 - p.colors * 0.15) v = v.brg;
          return premul(clamp(v, 0.0, 1.0), c.a);
        }
        """)
}
