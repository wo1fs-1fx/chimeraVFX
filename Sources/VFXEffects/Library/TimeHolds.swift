import Foundation
import VFXCore

/// Effects that hold the picture still, repeat it or let it blink.
extension TimeEffects {
    /// The number of the picture that is held at `time`, at `rate` pictures a second. Some are left out (`skip` percent of them), so the one before stays longer.
    static func held(_ rate: Double, _ time: Double, skip: Double) -> Int {
        var n = max(0, Int(time * rate + 0.01)), tries = 0
        while tries < 4, n > 0, (n * 157 + 41) % 100 < Int(skip + 0.5) { n -= 1; tries += 1 }
        return n
    }

    /// The same in the shader, so that light and shaking change together with the picture.
    static let holds = """
    static int held(FX fx, float rate, float skip) { int n = max(0, int(fx.time * rate + 0.01)); for (int i = 0; i < 4 && n > 0 && (n * 157 + 41) % 100 < int(skip * 100.0 + 0.5); i++) n--; return n; }

    """

    static let stopMotion = EffectDef(
        "stopMotion", "Stop Motion", .time,
        about: "Plays like a puppet film taken picture by picture: movement goes in steps, and camera, light and outlines shift a little each time, as if someone had touched the set.",
        tags: ["choppy", "low frame rate", "animation", "clay", "puppet", "paper", "handmade", "jerky", "boil", "on twos", "fps", "low fps", "frame rate", "12 fps", "claymation", "laggy", "cartoon"],
        params: [
            .number("rate", "Pictures per Second", 8, 1...30, .fps, "Real puppet films use 8 to 12", slider: 2...16),
            .px("shake", "Camera Jitter", 3, 0...100, "How far the camera slips from one picture to the next", slider: 0...20),
            .percent("flicker", "Light Flicker", 35, 0...100, "The light changes a little in every picture, and comes from another side"),
            .percent("boil", "Wobbly Shapes", 25, 0...100, "Outlines and surfaces shift in every picture, like clay that was touched or a drawing that was made again"),
            .percent("uneven", "Uneven Timing", 0, 0...80, "Some pictures stay longer than others"),
        ],
        presets: [
            EffectPreset("Clay Figures", ["rate": 10, "boil": 45, "flicker": 30, "shake": 2]),
            EffectPreset("Paper Cutouts", ["rate": 6, "shake": 7, "boil": 0, "flicker": 25, "uneven": 35]),
            EffectPreset("Drawn Again and Again", ["rate": 8, "boil": 100, "shake": 1, "flicker": 8]),
            EffectPreset("Old Puppet Film", ["rate": 12, "shake": 5, "flicker": 90, "boil": 15, "uneven": 25]),
            EffectPreset("Just Choppy", ["rate": 8, "shake": 0, "flicker": 0, "boil": 0]),
        ],
        memory: .frames { p, _, time in [Double(held(p["rate"], time, skip: p["uneven"])) / p["rate"] - time] },
        margin: { p in 4 + 2 * p["shake"] + 0.12 * p["boil"] },
        shader: holds + """
        // A soft, random push that is new for every picture; about -1..1.
        static float2 push(float2 q, float n) { return float2(vnoise(float3(q, n)), vnoise(float3(q + 53.7, n))) * 2.0 - 1.0; }
        float4 effect(FX fx, P p) {
          float n = fmod(float(held(fx, p.rate, p.uneven)), 991.0) * 3.0 + fract(fx.seed * 0.137) * 40.0; float3 h = hash31(n) - 0.5, l = hash31(n + 77.0);
          float2 q = fx.centered(); float slip = p.shake / fx.size.y, wobble = p.boil * 7.0 * fx.px / fx.size.y;
          if (!fx.margin) q /= 1.0 + 2.6 * slip + 1.6 * wobble; // a little closer, so that the edges never show
          q = turn(q, h.z * slip * 0.8) + 2.0 * h.xy * slip;
          float2 r = q * fx.size.y / fx.px; q += wobble * (0.65 * push(r / 95.0, n) + 0.35 * push(r / 26.0, n + 9.0));
          float4 c = fx.echo(0, fx.uncentered(q, float2(0.5)));
          float side = dot(fx.centered() / float2(max(fx.aspect, 1.0), 1.0), turn(float2(1.0, 0.0), l.x * TAU)), light = 1.0 + p.flicker * (0.34 * (l.y - 0.5) + 0.32 * side); float3 warm = 1.0 + p.flicker * 0.10 * (l.z - 0.5) * float3(1.0, 0.1, -1.0);
          return float4(c.rgb * light * warm, c.a);
        }
        """)

    /// Which frame a stutter shows, counted from the start of the clip.
    static func stuttered(_ p: ParamValues, frame f: Int, fps: Double) -> Int {
        let bit = max(1, Int(p["length"] * fps + 0.501)), slot = bit * max(2, Int(p["times"])), k = f / slot, r = f - k * slot
        let dice = (k * 7919 + Int(p["pattern"]) * 104_729) % 1000
        if dice % 100 >= Int(p["often"] + 0.5) { return f }
        let part = max(1, p.bool("rolls") ? bit >> (dice / 100 % 3) : bit), at = r % part
        return k * slot + (p.text("way") == "back" && r / part % 2 == 1 ? part - 1 - at : at)
    }

    static let stutter = EffectDef(
        "stutter", "Stutter", .time,
        about: "The video gets stuck and plays short bits again and again before it jumps on, like a skipping disc or a remix; every jump can punch in and split the colors.",
        tags: ["repeat", "loop", "skip", "glitch", "remix", "beat", "jump back", "scratch", "stuck", "ping pong", "boomerang", "rewind", "back and forth", "lag", "buffering", "freeze", "reverse", "replay"],
        params: [
            .number("length", "Bit Length", 0.17, 0.02...2, .seconds, "How long the bit is that gets repeated", slider: 0.03...0.6),
            .integer("times", "Repeats", 4, 2...16, "How often a bit plays before the video jumps on"),
            .percent("often", "How Often", 75, 0...100, "How much of the time it gets stuck; the rest plays normally"),
            .choice("way", "Way", "again", [("again", "Again and Again"), ("back", "Back and Forth")], "Jumps back to the start of the bit each time, or plays it backwards in between"),
            .toggle("rolls", "Rolls", false, "Some bits are cut into halves and quarters, like a drum roll"),
            .percent("punch", "Punch In", 5, 0...40, "How much closer the picture gets with every repeat"),
            .px("split", "Color Split", 14, 0...300, "Red and blue jump apart at every repeat", slider: 0...80),
            .integer("pattern", "Pattern", 1, 1...99, "Another order of stuck and normal parts"),
        ],
        presets: [
            EffectPreset("Skipping Disc", ["length": 0.1, "times": 5, "often": 60, "punch": 0, "split": 6]),
            EffectPreset("Remix", ["length": 0.25, "times": 4, "often": 100, "rolls": true, "punch": 8, "split": 24]),
            EffectPreset("Boomerang", ["length": 1, "times": 6, "way": "back", "often": 100, "punch": 0, "split": 0]),
            EffectPreset("Back and Forth", ["length": 0.3, "times": 4, "way": "back", "often": 100, "punch": 0, "split": 0]),
            EffectPreset("Nervous", ["length": 0.07, "times": 4, "often": 90, "punch": 3, "split": 10]),
        ],
        memory: .frames { p, fps, time in
            let f = max(0, Int((time * fps).rounded()))
            return [Double(stuttered(p, frame: f, fps: fps) - f) / fps]
        },
        margin: { p in min(800, 4 + p["split"] + 5 * p["punch"] * (p["times"] - 1)) },
        shader: """
        float4 effect(FX fx, P p) {
          // As in `stuttered`: how many times this bit has played, and how many frames ago it jumped. Back and forth it doesn't jump, there the split swells around the turn.
          int f = int(fx.frame + 0.5), bit = max(1, int(p.length * fx.fps + 0.501)), slot = bit * max(2, p.times), k = f / slot, r = f - k * slot, dice = (k * 7919 + p.pattern * 104729) % 1000;
          bool stuck = dice % 100 < int(p.often * 100.0 + 0.5); int part = max(1, p.rolls ? bit >> (dice / 100 % 3) : bit), again = stuck ? r / part : 0, since = r % part;
          if (p.way == 1) since = min(since, part - 1 - since);
          float jump = stuck ? exp(-float(since) * 24.0 / fx.fps) * (again > 0 ? 1.0 : 0.6) : 0.0;
          float2 q = fx.centered() / (1.0 + p.punch * float(again * part) / float(bit)), s = float2(p.split * jump / fx.size.x, 0.0), at = fx.uncentered(q, float2(0.5));
          float4 c = fx.echo(0, at), a = fx.echo(0, at - s), b = fx.echo(0, at + s); return float4(a.r, c.g, b.b, max3(a.a, c.a, b.a));
        }
        """)

    static let strobeFrames = EffectDef(
        "strobeFrames", "Strobe Frames", .time,
        about: "Like dancing under a strobe light: every flash freezes the picture for a moment, then it sinks into the dark until the next one.",
        tags: ["strobe", "flash", "freeze", "club", "disco", "blink", "party", "dark", "lightning", "beat", "frame", "freeze frame", "stop", "stroboscope"],
        params: [
            .number("rate", "Flashes per Second", 4, 0.25...30, .times, "More than 3 a second can be dangerous for people with photosensitive epilepsy, so warn your viewers", slider: 0.5...15),
            .percent("dark", "Darkness", 92, 0...100, "How dark it gets between the flashes"),
            .percent("glow", "Afterglow", 45, 0...100, "How slowly the light goes out; at 100 it lasts until the next flash"),
            .percent("bright", "Flash Brightness", 35, 0...200, "How much the flash burns out the lights"),
            .color("light", "Light Color", "#DCE8FF", "The color of the flashes"),
            .toggle("freeze", "Freeze", true, "Shows every flash as a still; without it, movement goes on in the light"),
            .percent("uneven", "Missing Flashes", 0, 0...80, "Some flashes don't come, so it feels less regular"),
        ],
        presets: [
            EffectPreset("Warehouse", ["rate": 8, "glow": 30, "dark": 100, "bright": 60, "light": "#FFFFFF"]),
            EffectPreset("Slow Pulse", ["rate": 1.5, "glow": 85, "dark": 85, "bright": 25]),
            EffectPreset("Red Room", ["rate": 4, "light": "#FF2A2A", "dark": 95, "bright": 80]),
            EffectPreset("Broken Light", ["rate": 10, "uneven": 55, "glow": 35, "light": "#FFE9C8", "freeze": false]),
        ],
        memory: .frames { p, _, time in [p.bool("freeze") ? Double(held(p["rate"], time, skip: p["uneven"])) / p["rate"] - time : 0] },
        margin: { _ in 4 },
        stage: .moments,
        shader: holds + """
        float4 effect(FX fx, P p) {
          float ago = fx.time * p.rate - float(held(fx, p.rate, p.uneven)), out_ = mix(0.10, 1.4, p.glow * p.glow); // in flashes: how long ago the last one was, and how long its light lasts
          float light = exp(-pow(max(ago, 0.0) / out_, 1.6)), flash = light * light; float4 c = fx.echo(0, fx.uv);
          float3 v = plain(c), tint = p.light.rgb / max(max3(p.light.r, p.light.g, p.light.b), 0.01), lit = toLinear(v) * (1.0 + 2.2 * p.bright * flash) * toLinear(tint) + 0.05 * p.bright * flash * tint; lit = toGamma(lit / (1.0 + 0.25 * p.bright * flash * lit));
          // Between the flashes there is only a little cold light. Titles and cutouts vanish instead of turning black.
          float level = mix(1.0 - p.dark, 1.0, light); bool cut = fx.margin && fx.src(float2(0.02)).a + fx.src(float2(0.98)).a + fx.src(float2(0.02, 0.98)).a + fx.src(float2(0.98, 0.02)).a < 3.0;
          float3 s = mix(mix(v, float3(luma(v)) * float3(0.85, 0.95, 1.2), 0.5 * p.dark), lit, light); return cut ? premul(s, c.a * level) : premul(s * level, c.a);
        }
        """)
}
