import AppKit
import EditCore
import EditRender

/// Pictures and waveforms of media files for the clips, sized to the pixel so that drawing them is copying.
/// What isn't at hand is asked for; `changed` runs when something new can be shown.
@MainActor
final class Strips {
    var changed: @MainActor () -> Void = {}
    let made = MadePictures()

    // (With the project: every one of them numbers its files anew.)
    private struct Key: Hashable { let project: ID; let item: ID; let path: String; let n: Int; let step: Double; let height: Int }
    /// When each picture was asked for: again only after a while, in case it was thrown out since.
    private var asked: [Key: Double] = [:]
    private var sized: [ObjectIdentifier: (source: CGImage, height: Int, picture: CGImage)] = [:]
    private var waves: [[ID]: Double] = [:]

    /// Files were changed: what was asked for before is out of date.
    func askAgain() { asked = [:]; waves = [:]; changed() }

    /// The picture for a moment of a file. `spacing` is how much of the source lies between two pictures: moments are taken from a grid
    /// about that fine, so zooming and slipping use the same ones again.
    func picture(_ m: MediaItem, _ project: ID, at t: Double, spacing: Double, height: CGFloat) -> CGImage? {
        let px = max(8, Int((height * Ink.scale).rounded()))
        let still = m.kind == .image
        let step = still ? 1 : max(1 / max(1, m.fps), exp2(log2(max(1e-3, spacing)).rounded(.down)))
        let n = still ? 0 : Int((t.clamped(0, max(0, m.duration)) / step).rounded())
        let at = min(Double(n) * step, max(0, m.duration - 1 / max(1, m.fps)))
        let key = Key(project: project, item: m.id, path: m.path, n: n, step: step, height: px), now = CACurrentMediaTime()
        let found = Filmstrips.shared.cached(m, project: project, at: still ? 0 : at, height: px)
        if now - (asked[key] ?? -.infinity) > (found == nil ? 2 : 30) {
            if asked.count > 6000 { asked = [:] }
            asked[key] = now
            Filmstrips.shared.request(m, project: project, at: still ? 0 : at, height: px) { [weak self] in self?.changed() }
        }
        return found.map { fitted($0, px) }
    }

    /// The same picture exactly `px` pixels high, turned for a flipped canvas.
    static func turned(_ i: CGImage, _ px: Int) -> CGImage? {
        let h = CGFloat(px) / Ink.scale, w = h * CGFloat(i.width) / CGFloat(max(1, i.height))
        return Ink.picture(w, h) { c in c.interpolationQuality = .high; c.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h)) }
    }

    private func fitted(_ i: CGImage, _ px: Int) -> CGImage {
        let id = ObjectIdentifier(i)
        if let s = sized[id], s.height == px { return s.picture }
        guard let p = Strips.turned(i, px) else { return i }
        if sized.count > 900 { sized = [:] }
        sized[id] = (i, px, p)
        return p
    }

    func wave(_ m: MediaItem, _ project: ID) -> Waveform? {
        if let w = Waveforms.shared.cached(m, project: project) { return w }
        let now = CACurrentMediaTime(), key = [project, m.id]
        if now - (waves[key] ?? -.infinity) > 5 {
            waves[key] = now
            Waveforms.shared.request(m, project: project) { [weak self] in self?.changed() }
        }
        return nil
    }
}
