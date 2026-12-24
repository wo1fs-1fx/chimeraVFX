import EditCore
import Foundation

/// Short accents in the middle of a clip. They start at once and end where they began.
enum MotionAccents {
    static let all: [Move] = [
        Move("punchZoom", "Punch Zoom", .emphasis, 0.7, "Hits in close at once, then eases back. Made for beats and punch lines.", tags: ["beat", "hit", "impact", "scale", "music"], kinds: Move.anything)
            .keys { _ in [.scale([(0, 1, .attack), (0.15, 1.2, .swing), (1, 1, .end)])] }.set { $0.blur = true },
        shake,
        Move("wiggle", "Wiggle", .emphasis, 0.8, "Shakes its head: quick turns left and right that die down.", tags: ["attention", "rotate", "no", "wobble"], kinds: Move.anything)
            .keys { _ in [.turn([(0, 0, .attack), (0.13, -7, .swing), (0.29, 6.5, .swing), (0.45, -5, .swing), (0.61, 3.2, .swing), (0.78, -1.4, .swing), (1, 0, .end)])] }
            .set { $0.blur = true; $0.hide = [(0, .attack), (0.13, .swing), (0.29, .swing), (0.45, .swing), (0.61, .swing), (0.78, .swing), (1, .end)] },
        Move("pulse", "Pulse", .emphasis, 0.5, "One soft swell.", tags: ["scale", "beat", "gentle", "attention"], kinds: Move.anything)
            .keys { _ in [.scale([(0, 1, .swing), (0.36, 1.09, .swing), (1, 1, .end)])] },
        Move("spin360", "Spin 360", .emphasis, 0.9, "One full turn that runs a touch too far and comes back.", tags: ["rotate", "turn", "whirl"], kinds: Move.anything)
            .keys { s in
                // A full turn looks like none, so it can jump back to where it was in the last frame.
                let last = max(0.6, 1 - s.frame / s.duration)
                return [.turn([(0, 0, .turn), (last * 0.76, 368, .swing), (last, 360, .step), (1, 0, .end)], fixed: true)]
            }.set { $0.blur = true; $0.varies = true; $0.hide = [(0, .attack), (0.27, .swing), (0.45, .swing), (0.72, .swing), (0.95, .swing), (1, .end)] },
        Move("jump", "Jump", .emphasis, 0.8, "Crouches, hops up and lands with a squash.", tags: ["hop", "bounce", "cartoon", "playful"], kinds: Move.anything)
            .keys { s in
                let up = 110 * s.u
                return s.planted([(0, 1, 1, .swing), (0.2, 1.07, 0.9, .fall), (0.3, 0.96, 1.06, .rise), (0.5, 1, 1, .fall), (0.7, 0.97, 1.04, .attack), (0.79, 1.06, 0.92, .swing), (0.9, 0.99, 1.012, .swing), (1, 1, 1, .end)],
                                 lift: [0, 0, 0, up, 0, 0, 0, 0])
            }.set { $0.blur = true; $0.grows = true },
        Move("flash", "Flash", .emphasis, 0.45, "Lights up brightly for a moment, like a camera flash.", tags: ["light", "glow", "beat", "photo", "white"])
            .keys { s in
                // Letters and small shapes need a small light; a wide one would drown them.
                let side = min(s.size.x * abs(s.pose.scale.x), s.size.y * abs(s.pose.scale.y)) / 100 / s.u
                return [.effect("glow", "amount", with: ["threshold": 0, "radius": .number((side * 0.2).rounded().clamped(16, 130)), "outside": 0], [(0, 0, .attack), (0.14, side < 400 ? 170 : 260, .settle), (1, 0, .end)])]
            },
        Move("tilt", "Tilt", .emphasis, 0.95, "Turns to one side in 3D and swings back, like a card that catches the light.", tags: ["3d", "swing", "card", "perspective"], kinds: Move.anything)
            .keys { _ in [.swing([(0, 0, .swing), (0.3, 26, .swing), (0.58, -10, .swing), (0.8, 3, .swing), (1, 0, .end)]), .tilt([(0, 0, .swing), (0.3, 9, .swing), (0.58, -3, .swing), (1, 0, .end)])] }
            .set { $0.blur = true; $0.hide = [(0, .swing), (0.3, .swing), (0.58, .swing), (0.8, .swing), (1, .end)] },
        Move("heartbeat", "Heartbeat", .emphasis, 0.9, "Two beats close together, the second one stronger.", tags: ["pulse", "love", "scale", "beat"], kinds: Move.anything)
            .keys { _ in [.scale([(0, 1, .attack), (0.13, 1.11, .swing), (0.28, 1, .attack), (0.42, 1.18, .swing), (1, 1, .end)])] }.set { $0.blur = true },
        Move("rubberBand", "Rubber Band", .emphasis, 0.9, "Pulled wide, snaps tall, and wobbles to rest.", tags: ["stretch", "squash", "elastic", "jelly", "playful"], kinds: Move.anything)
            .keys { _ in [.stretch([(0, 1, 1, .attack), (0.2, 1.22, 0.8, .swing), (0.38, 0.85, 1.15, .swing), (0.55, 1.1, 0.92, .swing), (0.71, 0.96, 1.035, .swing), (0.86, 1.014, 0.988, .swing), (1, 1, 1, .end)])] }.set { $0.blur = true; $0.grows = true },
        Move("lookHere", "Look Here", .emphasis, 1.0, "Draws back, jumps forward and shakes: impossible to miss.", tags: ["attention", "tada", "notice", "scale", "rotate"], kinds: Move.anything)
            .keys { s in
                // A picture that fills the frame can't draw back without showing what is behind it: it goes closer instead.
                let size: [Track.One] = s.fills ? [(0, 1, .swing), (0.15, 1.07, .attack), (0.34, 1.25, .even), (0.74, 1.25, .swing), (1, 1, .end)] : [(0, 1, .swing), (0.15, 0.93, .attack), (0.34, 1.13, .even), (0.74, 1.13, .swing), (1, 1, .end)]
                return [.scale(size), .turn([(0, 0, .swing), (0.15, -3.5, .swing), (0.29, 4, .swing), (0.41, -4, .swing), (0.53, 4, .swing), (0.65, -3, .swing), (0.79, 1.6, .swing), (1, 0, .end)])]
            }.set { $0.blur = true; $0.grows = true },
    ]

    private static let shake = Move("shake", "Shake", .emphasis, 0.6, "Rattles hard and calms down, like after a heavy hit.", tags: ["impact", "earthquake", "hit", "bass", "camera"], kinds: Move.anything)
        .keys { s in
            let n = Int((s.duration * 16).rounded().clamped(4, 110))
            var way: [Track.Two] = [(0, 0, 0, .swing)], lean: [Track.One] = [(0, 0, .swing)]
            for i in 1...n {
                // Each step goes on by the golden angle, so it never falls into a pattern and always crosses the middle.
                let t = Double(i) / Double(n), power = pow(1 - t, 1.3), a = Double(s.seed + i) * 2.39996
                let far = power * 36 * s.u, curve = i == n ? Curve.end : .swing
                way.append((t, cos(a) * far, sin(a) * far * 0.7, curve))
                lean.append((t, sin(a * 1.7) * power * 1.6, curve))
            }
            return [.move(way), .turn(lean)]
        }.set { $0.blur = true; $0.varies = true; $0.hide = [(0, .attack), (0.07, .relax), (1, .end)] }
}
