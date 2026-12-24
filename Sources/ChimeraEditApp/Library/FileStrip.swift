import EditCore
import EditRender
import SwiftUI

/// The selected file from start to end: the viewer shows what the pointer is on, and its ends are pulled to the part to use.
struct FileStrip: View {
    let state: LibraryState
    let file: MediaItem

    var body: some View {
        let m = state.model, rate = FrameRate(file.fps > 0 ? file.fps : m.gist.rate.value), marked = m.parts[file.id].map { _ in m.part(of: file) }, now = state.moment
        PartStrip(length: file.duration, frame: 1 / rate.value, snap: { min(file.duration, rate.time(ofFrame: rate.nearestFrame($0))) }, part: marked, time: now?.file == file.id ? now?.time : nil, height: 34,
                  look: { state.look(file.id, $0) }, choose: { r in m.parts[file.id] = r.map { r in MarkedPart(start: r.lowerBound > 0 ? r.lowerBound : nil, end: r.upperBound < file.duration - 0.5 / rate.value ? r.upperBound : nil) } }) {
            FileGround(project: m.gist.id ?? "", file: file)
        }
        .help(file.kind == .audio ? "Pull the ends to the part you want to use" : "Point at it to look through the file, and pull the ends to the part you want to use (I and O)")
    }
}

/// Pictures along a video, bars along a sound.
private struct FileGround: View {
    let project: ID
    let file: MediaItem
    @State private var pictures: [Int: CGImage] = [:]
    @State private var peaks: [Float] = []

    var body: some View {
        GeometryReader { g in
            if file.kind == .audio {
                let look = Theme.kinds[.audio]
                Canvas { c, size in
                    let n = Int(size.width / 3), top = max(0.05, peaks.max() ?? 1)
                    guard n > 0, !peaks.isEmpty else { return }
                    for i in 0..<n {
                        let a = i * peaks.count / n, b = min(peaks.count, max(a + 1, (i + 1) * peaks.count / n)), h = max(2, CGFloat((peaks[a..<b].max() ?? 0) / top) * size.height * 0.72)
                        c.fill(Path(roundedRect: CGRect(x: CGFloat(i) * 3 + 0.5, y: (size.height - h) / 2, width: 2, height: h), cornerRadius: 1), with: .color((look?.edge ?? Theme.ice).ui))
                    }
                }
                .background((look?.body ?? Theme.raised).ui)
                .task(id: file) {
                    // (Files that are only passed on the way to another aren't worked out.)
                    if Waveforms.shared.cached(file, project: project) == nil {
                        peaks = []
                        guard (try? await Task.sleep(for: .milliseconds(120))) != nil else { return }
                    }
                    let w = await Waveforms.shared.made(file, project: project)
                    if !Task.isCancelled { peaks = w?.peaks ?? [] }
                }
            } else {
                let w = (g.size.height * min(2.4, max(0.5, Double(max(1, file.width)) / Double(max(1, file.height))))).rounded(), n = max(1, Int((g.size.width / w).rounded(.up)))
                HStack(spacing: 0) {
                    ForEach(0..<n, id: \.self) { i in Color.clear.frame(width: w).overlay { if let p = pictures[i] { Image(decorative: p, scale: 2).resizable().aspectRatio(contentMode: .fill) } }.clipped() }
                }
                .frame(width: g.size.width, height: g.size.height, alignment: .leading).background(Theme.raised.ui)
                .task(id: "\(file.id) \(file.path) \(n)") {
                    pictures = [:]
                    for i in 0..<n {
                        let t = (Double(i) + 0.5) / Double(n) * file.duration, take = { @MainActor in if let p = Filmstrips.shared.cached(file, project: project, at: t, height: CardPainter.height) { pictures[i] = p } }
                        take()
                        Filmstrips.shared.request(file, project: project, at: t, height: CardPainter.height) { take() }
                    }
                }
            }
        }
    }
}
