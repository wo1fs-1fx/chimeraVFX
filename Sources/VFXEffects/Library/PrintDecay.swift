/// How things fall apart: shared by Grunge, Paper, Cracked Paint, Street Poster and Worn T-Shirt Print. Positions are in reference pixels.
extension PrintMetal {
    static let decay = """
    // Noise from slopes instead of values: no hint of a grid, for grit and crumbs that are looked at closely. Around 0.5.
    static float slopes(float2 p) {
      float2 i = floor(p), f = p - i, u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
      float a = dot(hash22(i) - 0.5, f), b = dot(hash22(i + float2(1, 0)) - 0.5, f - float2(1, 0)), c = dot(hash22(i + float2(0, 1)) - 0.5, f - float2(0, 1)), d = dot(hash22(i + 1.0) - 0.5, f - 1.0);
      return 0.5 + 1.25 * mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
    }
    static float grit(float2 p, int octaves) { float s = 0.0, a = 0.5, n = 0.0; float2x2 m = float2x2(0.8, 0.6, -0.6, 0.8); for (int i = 0; i < octaves; i++) { s += a * slopes(p); n += a; p = m * p * 2.07 + 31.7; a *= 0.58; } return s / n; }
    // A push that turns straight lines jagged, the way things crack and tear: bends with ever smaller ones on them, about -1..1.
    static float2 jagged(float2 q, int octaves) {
      float2 w = 0.0; float a = 0.5; float2x2 m = float2x2(0.8, 0.6, -0.6, 0.8);
      for (int i = 0; i < octaves; i++) { w += (float2(vnoise(q), vnoise(q + 53.1)) * 2.0 - 1.0) * a; q = m * q * 2.17 + 11.7; a *= 0.53; }
      return w;
    }
    // A floor of broken plates about one unit wide. x: how far it is to the nearest gap, yz: which plate.
    static float3 plates(float2 p) {
      float2 i = floor(p), f = p - i, near = 0.0, id = 0.0; float best = 9.0, gap = 9.0;
      for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
        float2 g = float2(x, y), r = g + 0.08 + 0.84 * hash22(i + g) - f; float d = dot(r, r);
        if (d < best) { best = d; near = r; id = i + g; }
      }
      for (int y = -2; y <= 2; y++) for (int x = -2; x <= 2; x++) {
        float2 g = float2(x, y), r = g + 0.08 + 0.84 * hash22(i + g) - f, n = r - near; float l = dot(n, n);
        if (l > 1e-5) gap = min(gap, dot(near + r, n) * 0.5 / sqrt(l));
      }
      return float3(gap, id);
    }
    // Long scratches that mostly lean one way, pressed hardest in the middle and skipping here and there: 0..1. At most one for each cell.
    static float scratches(float2 q, float cell, float lean, float share, float seed) {
      float2 g = q / cell, i = floor(g); float k = 0.0;
      for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
        float2 c = i + float2(x, y); float3 h = hash32(c + seed); if (h.z > share) continue;
        float3 m = hash32(c.yx + seed + 5.3); float a = m.x > 0.86 ? m.y * PI : lean + (m.x - 0.43) * 0.9;
        float2 d = turn(g - c - h.xy, -a) * cell; float across = abs(d.y - (m.z - 0.5) * 0.7 * d.x * d.x / cell), along = d.x / (cell * (0.2 + 0.75 * m.y * m.y));
        if (across > 3.0 || abs(along) > 1.0) continue;
        float width = 0.35 + 1.3 * m.z * m.z, press = (1.0 - along * along) * smoothstep(0.22, 0.5, vnoise(float2(d.x * 0.05, h.x * 97.0)));
        k = max(k, smoothstep(width + 0.8, width - 0.2, across) * press * (0.35 + 0.65 * h.x));
      }
      return k;
    }
    // Patches of fine hairlines, as from sandpaper or a box pushed along, each patch in its own direction: 0..1.
    static float scuffs(float2 q, float cell, float lean, float share, float seed) {
      float2 g = q / cell, i = floor(g); float k = 0.0;
      for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
        float2 c = i + float2(x, y); float3 h = hash32(c + seed); if (h.z > share) continue;
        float3 m = hash32(c.yx + seed + 4.1); float2 d = turn(g - c - h.xy, -(lean + (m.x - 0.5) * 1.6)); float inside_ = 1.0 - length(d * float2(1.1, 2.2 + 2.5 * m.y)) + 0.5 * (vnoise(q * 0.02) - 0.5);
        if (inside_ <= 0.0) continue;
        d *= cell; d.y += (m.z - 0.5) * 0.002 * d.x * d.x; float2 n = d + h.xy * 900.0;
        float line = vnoise(n * float2(0.010, 0.62)) * 0.55 + vnoise(n * float2(0.024, 1.3)) * 0.45;
        k = max(k, smoothstep(0.80 - 0.26 * inside_, 0.97 - 0.16 * inside_, line) * smoothstep(0.0, 0.35, inside_) * (0.4 + 0.6 * m.y));
      }
      return k;
    }
    // Dried puddles: a tide line, sharp outside and soft inside, and a faint tint within. 0..1.
    static float tideMarks(float2 q, float cell, float share, float seed) {
      float2 w = jagged(q * 0.011, 3) * 34.0, g = (q + w) / cell, i = floor(g); float k = 0.0;
      for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
        float2 c = i + float2(x, y); float3 h = hash32(c + seed); if (h.z > share) continue;
        float3 m = hash32(c.yx + seed + 9.1); float2 d = turn(g - c - 0.2 - 0.6 * h.xy, m.x * PI) * float2(1.0, 1.0 + 0.7 * m.y); float r = 0.16 + 0.42 * m.z, e = (length(d) - r) * cell;
        float ring = smoothstep(2.5, -1.0, e) * exp(min(e, 0.0) / (5.0 + 22.0 * m.y)), fill = smoothstep(1.0, -6.0, e);
        k = max(k, (0.75 * ring * (0.45 + 0.55 * vnoise(q * 0.02 + h.xy * 30.0)) + 0.22 * fill) * (0.5 + 0.5 * h.x));
      }
      return k;
    }
    // Dirty water that ran down: thin streaks that start somewhere and fade on their way. 0..1.
    static float drips(float2 q, float cell, float share, float seed) {
      float k = 0.0; q.x += 2.5 * (vnoise(float2(q.y * 0.012, q.x * 0.01)) - 0.5) * 4.0;
      for (int j = 0; j < 2; j++) {
        float x = q.x / cell, c = floor(x); float3 h = hash32(float2(c, seed + float(j) * 7.0)), m = hash32(float2(seed + 3.0 * float(j), c));
        float len = cell * (4.0 + 16.0 * m.x), y = q.y + h.y * len * 1.7, part = floor(y / (len * 1.7)); float3 n = hash32(float2(c + part * 31.0, seed + 1.7));
        float down = (y - part * len * 1.7) / len, width = cell * (0.05 + 0.20 * m.y) * (1.0 - 0.45 * down);
        float across = abs((x - c - 0.3 - 0.4 * n.x) * cell);
        if (n.y < share && down < 1.0) k = max(k, smoothstep(width, width * 0.35, across) * smoothstep(0.0, 0.02, down) * pow(1.0 - down, 1.3) * (0.4 + 0.6 * n.z));
        cell *= 0.37;
      }
      return k;
    }
    // Specks of every size, small ones by far the most: 0..1.
    static float specks(float2 q, float cell, float share, float seed) {
      float2 g = q / cell, i = floor(g); float3 h = hash32(i + seed), m = hash32(i.yx + seed + 2.9); if (h.z > share) return 0.0;
      float r = cell * (0.02 + 0.17 * pow(m.x, 6.0)); float2 d = turn((g - i - 0.28 - 0.44 * h.xy) * cell, m.y * PI) * float2(1.0, 1.0 + 1.4 * m.z * m.z);
      float ragged = (vnoise(d * 2.2 / max(r, 1.0) + h.xy * 50.0) - 0.5) * 0.9 + (vnoise(d * 6.0 / max(r, 1.5) + h.yx * 70.0) - 0.5) * 0.4;
      return smoothstep(0.6, -0.6, length(d) - r * (1.0 + ragged)) * (0.45 + 0.55 * m.y);
    }
    """
}
