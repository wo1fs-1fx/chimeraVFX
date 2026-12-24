import EditCore
import Foundation

/// Slow moves over the whole clip, at one speed, so they run on through the cuts at both ends.
enum MotionCamera {
    static let all: [Move] = [
        Move("slowPushIn", "Slow Push In", .camera, 5, "Creeps closer over the whole clip. Adds tension and life to a still picture or an interview.", tags: ["zoom in", "dolly", "creep", "documentary"])
            .keys { s in [.scale([(0, 1, .even), (1, 1 + zoom(s), .end)])] }.set { $0.cover = .keep },
        Move("slowPullOut", "Slow Pull Out", .camera, 5, "Starts closer and draws back to the full picture. Good for reveals and endings.", tags: ["zoom out", "dolly", "reveal", "documentary"])
            .keys { s in [.scale([(0, 1 + zoom(s), .even), (1, 1, .end)])] }.set { $0.cover = .keep },
        pan("panLeft", "Pan Left", -1, 0, "The camera moves left: the picture slides to the right."), pan("panRight", "Pan Right", 1, 0, "The camera moves right: the picture slides to the left."),
        pan("panUp", "Pan Up", 0, -1, "The camera moves up: the picture slides down."), pan("panDown", "Pan Down", 0, 1, "The camera moves down: the picture slides up."),
        Move("kenBurns", "Ken Burns", .camera, 5, "Moves in on a photo while drifting towards one corner. Each clip gets its own direction.", tags: ["photo", "slideshow", "documentary", "zoom", "pan"])
            .keys { s in
                // The way to the corner is shorter than what the zoom adds at the edges, so no edge comes in.
                let z = zoom(s) * 1.2, x = (s.seed & 1 == 0 ? 0.3 : -0.3) * z * s.comp.size.x, y = (s.seed & 2 == 0 ? 0.26 : -0.26) * z * s.comp.size.y
                return [.scale([(0, 1, .even), (1, 1 + z, .end)]), .move([(0, 0, 0, .even), (1, x, y, .end)])]
            }.set { $0.cover = .fill },
        Move("drift", "Drift", .camera, 5, "Barely moves: a slow slide with a trace of turn. Keeps titles and stills alive.", tags: ["subtle", "slow", "float", "title"])
            .keys { s in
                let far = (6 * s.duration).clamped(14, 48) * s.u, side = s.seed & 1 == 0 ? 1.0 : -1.0
                return [.move([(0, -far * side, far * 0.3, .even), (1, far * side, -far * 0.3, .end)]), .turn([(0, -0.5 * side, .even), (1, 0.5 * side, .end)]), .scale([(0, 1, .even), (1, 1.03, .end)])]
            }.set { $0.cover = .keep },
        Move("dollyTilt", "Dolly Tilt", .camera, 5, "Moves in while the picture turns past the camera in 3D.", tags: ["3d", "perspective", "parallax", "product"])
            .keys { s in
                let side = s.seed & 1 == 0 ? 1.0 : -1.0
                return [.swing([(0, -9 * side, .even), (1, 9 * side, .end)]), .tilt([(0, 4, .even), (1, -4, .end)]), .scale([(0, 1, .even), (1, 1.1, .end)])]
            }.set { $0.cover = .keep },
        Move("parallaxFloat", "Parallax Float", .camera, 9, "Hovers in 3D: turns, nears and drifts slowly, never the same twice.", tags: ["3d", "hover", "space", "perspective", "loop"])
            .set { m in
                m.cover = .keep
                m.code = { s in
                    let a = s.amount, w = 2 * Double.pi / s.duration
                    return [("rotationY", "var turn = \((5 * a).tidy), pace = \(w.tidy);\nvalue = value + Math.sin(time * pace) * turn;"),
                            ("rotationX", "var turn = \((3.5 * a).tidy), pace = \((w * 0.77).tidy);\nvalue = value + Math.sin(time * pace) * turn;"),
                            ("position", "var far = \((14 * s.u * a).tidy), pace = \(w.tidy);\nvalue = add(value, [Math.sin(time * pace * 0.61) * far, Math.sin(time * pace * 1.13) * far * 0.8]);"),
                            ("depth", "var far = \((60 * s.u * a).tidy), pace = \((w * 0.53).tidy);\nvalue = value + Math.sin(time * pace) * far;")]
                }
                m.reach = { s in
                    corners { x, y in
                        var p = s.pose
                        p.rotationY += 5 * s.amount * x; p.rotationX += 3.5 * s.amount * y; p.depth -= 60 * s.u * s.amount
                        p.position = p.position + Vec2(14 * x, 11.2 * y) * (s.u * s.amount)
                        return p
                    } + corners { x, y in
                        var p = s.pose
                        p.rotationY += 5 * s.amount * x; p.rotationX += 3.5 * s.amount * y; p.depth -= 60 * s.u * s.amount
                        p.position = p.position - Vec2(14 * x, 11.2 * y) * (s.u * s.amount)
                        return p
                    }
                }
            },
        Move("handheld", "Handheld", .camera, 1, "Breathes and trembles like a camera held by hand. The duration sets the pace: shorter is more nervous.", tags: ["shaky", "documentary", "camera", "natural", "realistic"])
            .set { m in
                m.cover = .keep
                m.code = { s in
                    // Slow sway, breath and tremble: three sizes of smooth noise. Every clip starts somewhere else.
                    let from = Double(s.seed % 997), pace = 1 / s.duration
                    return [("position", """
                             var far = \((24 * s.u * s.amount).tidy), pace = \((0.55 * pace).tidy), from = \(from.tidy);
                             function hand(n) { return noise(time * pace + n) + noise(time * pace * 2.7 + n * 3.1) * 0.3 + noise(time * pace * 8.3 + n * 7.7) * 0.05; }
                             value = add(value, [hand(from) * far, hand(from + 71) * far * 0.8]);
                             """),
                            ("rotation", """
                             var turn = \((0.75 * s.amount).tidy), pace = \((0.45 * pace).tidy), from = \((from + 143).tidy);
                             value = value + (noise(time * pace + from) + noise(time * pace * 3.1 + from * 3.1) * 0.25) * turn;
                             """)]
                }
                m.reach = { s in
                    corners { x, y in
                        var p = s.pose
                        p.position = p.position + Vec2(24 * x, 19 * y) * (s.u * s.amount); p.rotation += 0.7 * s.amount * x * y
                        return p
                    }
                }
            },
    ]

    /// Longer clips go further, but the speed stays calm.
    private static func zoom(_ s: Stage) -> Double { (0.02 + 0.022 * s.duration).clamped(0.05, 0.22) }

    private static func corners(_ pose: (Double, Double) -> Pose) -> [Pose] { [pose(1, 1), pose(1, -1), pose(-1, 1), pose(-1, -1)] }

    private static func pan(_ id: String, _ name: String, _ x: Double, _ y: Double, _ about: String) -> Move {
        Move(id, name, .camera, 5, about + " Pictures are enlarged just enough to keep the frame covered.", tags: ["slide", "scan", "camera", "photo"])
            .keys { s in
                // A picture that is larger than the frame is shown further, as far as it goes at a calm speed.
                let part = (0.03 + 0.022 * s.duration).clamped(0.06, 0.2), room = s.room, most = 0.07 * s.duration
                let far = Vec2(x * s.comp.size.x * max(part, min(room.x, most)), y * s.comp.size.y * max(part, min(room.y, most))) * 0.5
                return [.move([(0, far.x, far.y, .even), (1, -far.x, -far.y, .end)])]
            }.set { $0.cover = .fill }
    }
}

private extension Stage {
    /// How much larger than the frame a picture is once it fills it, as a share of the frame.
    var room: Vec2 {
        let w = abs(pose.scale.x) / 100 * size.x, h = abs(pose.scale.y) / 100 * size.y
        guard [.video, .image, .comp].contains(clip.kind), w > 1, h > 1, w > comp.size.x * 0.98 || h > comp.size.y * 0.98 else { return .zero }
        let k = max(1, comp.size.x / w, comp.size.y / h)
        return Vec2(w * k / comp.size.x - 1, h * k / comp.size.y - 1)
    }
}

/// Movement that goes on as long as the clip does, as expressions: change the numbers at their top to change the pace and the size.
enum MotionLoops {
    static let all: [Move] = [
        loop("float", "Float", 5, "Rises and sinks slowly, like something on calm water.", ["hover", "bob", "gentle"]) { s in
            [("position", "var every = \(s.every), far = \((18 * s.u * s.amount).tidy);\nvalue = add(value, [0, -Math.sin(time / every * 2 * Math.PI) * far]);")] + s.larger(s.room { $0.position.y += 18 * s.u * s.amount * $1 })
        },
        loop("sway", "Sway", 4, "Leans left and right, slowly.", ["rotate", "pendulum", "gentle", "wind"]) { s in
            [("rotation", "var every = \(s.every), turn = \((3 * s.amount).tidy);\nvalue = value + Math.sin(time / every * 2 * Math.PI) * turn;")] + s.larger(s.room { $0.rotation += 3 * s.amount * $1 })
        },
        loop("breathe", "Breathe", 4.5, "Grows and shrinks a little, at the pace of a calm breath.", ["scale", "pulse", "gentle", "living"]) { s in
            [("scale", "var every = \(s.every), far = \((0.04 * s.amount).tidy);\nvalue = mul(value, 1 + (1 - Math.cos(time / every * 2 * Math.PI)) / 2 * far);")]
        },
        loop("spin", "Spin", 8, "Turns around and around at one speed. The duration is one full turn.", ["rotate", "record", "wheel", "gear"]) { s in
            [("rotation", "var every = \(s.every);\nvalue = value + time / every * \(s.amount < 0 ? -360 : 360);")]
        },
        loop("wobble", "Wobble", 1.1, "Quivers like jelly: wide and flat, then narrow and tall.", ["squash", "stretch", "jelly", "cartoon"]) { s in
            let far = 0.045 * s.amount, turn = 1.6 * s.amount, k = s.room { $0.scale = Vec2($0.scale.x * (1 + far * $1), $0.scale.y * (1 - far * $1)); $0.rotation += turn }
            return [("scale", "var every = \(s.every), far = \(far.tidy), size = \(k.tidy);\nvar bend = Math.sin(time / every * 2 * Math.PI) * far;\nvalue = [value[0] * size * (1 + bend), value[1] * size * (1 - bend)];"),
             ("rotation", "var every = \(s.every), turn = \(turn.tidy);\nvalue = value + Math.sin(time / every * Math.PI) * turn;")]
        },
        loop("beatPulse", "Beat Pulse", 0.2, "Jumps with the music: with the beat markers, or the loudness of the sound where there are none. The duration is how long each jump takes to settle.",
             ["music", "audio", "scale", "bass", "reactive"]) { s in
            [("scale", "var far = \((0.12 * s.amount).tidy), settle = \(s.every);\nvar hit = sinceBeat() < 1e6 ? beat(settle) : clamp(audio(time) * 1.6, 0, 1);\nvalue = mul(value, 1 + far * hit);")]
        }.set { $0.needs = [.beats, .sound] },
        loop("blink", "Blink", 1, "On and off, like a cursor or a warning light.", ["flash", "opacity", "cursor", "warning"], kinds: Move.pictures) { s in
            [("opacity", "var every = \(s.every);\nvalue = time / every % 1 < 0.5 ? value : 0;")]
        },
        loop("marquee", "Marquee", 10, "Runs out to the left and comes back in from the right, again and again. The duration is one round.", ["ticker", "news", "scroll", "run"]) { s in
            // One round is the frame and the clip, so it is out of sight when it jumps over.
            let wide = s.pose.corners(s.size).map { $0.x - s.pose.position.x }, round = s.comp.size.x + (wide.max() ?? 0) - (wide.min() ?? 0) + 80 * s.u
            return [("position", "var every = \(s.every), round = \(round.rounded().tidy);\nvalue = [value[0] + (0.5 - (time / every + 0.5) % 1) * round, value[1]];")]
        },
    ]

    private static func loop(_ id: String, _ name: String, _ d: Double, _ about: String, _ tags: [String], kinds: Set<ClipKind> = Move.anything, _ code: @escaping @Sendable (Stage) -> [(String, String)]) -> Move {
        Move(id, name, .loop, d, about, tags: tags + ["loop", "endless"], kinds: kinds).set { $0.code = code }
    }
}

private extension Stage {
    var every: Double { duration.tidy }

    /// How much larger a picture that fills the frame has to be all the time so no edge comes in; `way` takes it to one end, -1 or 1.
    func room(_ way: (inout Pose, Double) -> Void) -> Double {
        guard fills else { return 1 }
        let ends = [-1.0, 1].map { side in var p = pose; way(&p, side); return p }
        return (Pose.cover(ends, size, comp) * 1000 - 1e-6).rounded(.up) / 1000
    }
    func larger(_ k: Double) -> [(String, String)] { k > 1 ? [("scale", "value = mul(value, \(k.tidy));")] : [] }
}
