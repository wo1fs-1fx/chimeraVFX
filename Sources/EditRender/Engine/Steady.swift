import EditCore
import Foundation
import Metal

/// How a picture is put so that the camera seems to move calmly.
struct Moved: Hashable {
    var place: SteadyPlace
    /// Of the upright picture, in parts of its width.
    var height: Double

    /// Where a point of the picture that is shown is in the one that was filmed, both from 0 to 1: a matrix, row by row, and what is added.
    var back: (SIMD4<Double>, SIMD2<Double>) {
        let c = cos(place.turn) / place.size, s = sin(place.turn) / place.size, h = height
        let x = c * place.x + s * place.y, y = c * place.y - s * place.x
        return (SIMD4(c, s * h, -s / h, c), SIMD2(0.5 - 0.5 * (c + s * h) - x, 0.5 - 0.5 * (c - s / h) - y / h))
    }

    /// Where a point of the picture that was filmed is shown, both from 0 to 1, and the other way round.
    func callAsFunction(_ p: Vec2) -> Vec2 {
        let c = cos(place.turn) * place.size, s = sin(place.turn) * place.size, x = p.x - 0.5, y = (p.y - 0.5) * height
        return Vec2(0.5 + c * x - s * y + place.x, 0.5 + (s * x + c * y + place.y) / height)
    }
    func filmed(_ p: Vec2) -> Vec2 { let (m, b) = back; return Vec2(m.x * p.x + m.y * p.y + b.x, m.z * p.x + m.w * p.y + b.y) }

    func callAsFunction(_ f: FacePlace) -> FacePlace {
        let p = self(Vec2(f.x, f.y))
        return FacePlace(x: p.x, y: p.y, across: f.across * place.size, down: f.down * place.size, tilt: f.tilt + place.turn)
    }
}

extension Steadying {
    /// For whoever looks at the footage of a clip on their own: where a picture of the file is put at a time of the clip; without its number, the one that
    /// shows then. nil when they all stay where they are. Waits until that is known, so not in a task.
    func places(of clip: Clip, _ e: Evaluator, stop: () -> Bool = { false }) -> ((Int?, Double) -> Moved?)? {
        guard let fx = Steadying.steady(clip), let def = EffectRegistry.shared[fx.type], let wish = Steadying.wishes(e.comp, e)[clip.id], let item = e.project.item(clip.media),
              case .footage(let film)? = OpenFiles.shared.open(item, project: e.project.id) else { return nil }
        while !stop() {
            switch answer(wish, film, patience: 0.2) {
            case .looking: continue
            case .failed: return nil
            case .path(let p, let first):
                guard !p.places.isEmpty, p.zoom != 1 else { return nil }
                return { n, t in
                    let part = (e.values(fx, def, clip: clip, at: t)["mix"] / 100).clamped(0, 1), i = (n ?? film.table.picture(at: e.pictureTime(clip, at: t))) - first
                    return part > 0 ? Moved(place: p.places[min(max(0, i), p.places.count - 1)].part(part), height: film.height) : nil
                }
            }
        }
        return nil
    }
}

/// Footage that is steadied. Its frames are moved where they are read: whatever the order, the crop, masks and other effects of the clip all get a
/// steady picture, and it is as sharp as it can be because it is sampled only once.
extension FrameContext {
    /// Where a frame of a clip goes. nil when it stays where it is; the effect's note says why when that surprises.
    func steadied(_ clip: Clip, _ comp: Comp, _ item: MediaItem, _ f: SourceFrame, at t: Double) -> Moved? {
        guard clip.kind == .video, let fx = Steadying.steady(clip), let def = EffectRegistry.shared[fx.type] else { return nil }
        let part = (evaluator(comp).values(fx, def, clip: clip, at: t)["mix"] / 100).clamped(0, 1)
        guard part > 0, let wish = wishes(comp)[clip.id], let place = f.place, case .footage(let film)? = OpenFiles.shared.open(item, project: project.id), film.seed == place.film else { return nil }
        switch Steadying.shared.answer(wish, film, patience: hurry ? 0 : engine.patience) {
        case .path(let p, let first):
            if p.zoom == 1, wish.smoothness > 0 { notes[fx.id] = "The camera hardly shook here, so the picture stays as it is." }
            return p.places.isEmpty || p.zoom == 1 ? nil : Moved(place: p.places[min(max(0, place.number - first), p.places.count - 1)].part(part), height: film.height)
        case .looking(let done):
            unfinished = true
            guesses += 1
            notes[fx.id] = "Still finding out how the camera moved (\(Int(done * 100)) %). The picture gets steady when that is done."
        case .failed(let why): problems[fx.id] = why
        }
        return nil
    }

    /// Kept until the project changes.
    private func wishes(_ comp: Comp) -> [ID: Steadying.Wish] {
        if engine.steady.project != fingerprint { engine.steady = (fingerprint, [:]) }
        if let w = engine.steady.wishes[comp.id] { return w }
        let w = Steadying.wishes(comp, evaluator(comp))
        engine.steady.wishes[comp.id] = w
        return w
    }

    /// The effect itself has nothing left to draw. It says where it is out of place.
    static func steady(_ call: CustomCall) throws -> Picture {
        let k = call.clip, ctx = call.ctx
        if let s = ctx.samples {
            var calm = call.input
            if let t = s.media { calm.tex = t }
            return calm
        }
        let note: String? = switch k.kind {
        case .video: Steadying.steady(k)?.id == call.effect.id ? nil : "Another Steady on this clip does the work already. This one does nothing."
        case .image: "A photo doesn't shake: there is nothing to steady."
        case .comp: "Steady works on footage itself. Put it on the clips in “\(ctx.project.comp(k.comp)?.name ?? "the composition")”."
        case .adjustment: "Steady works on footage itself. Put it on the clips below."
        default: "Only footage shakes: there is nothing to steady here."
        }
        if let note { ctx.notes[call.effect.id] = note }
        return call.input
    }
}
