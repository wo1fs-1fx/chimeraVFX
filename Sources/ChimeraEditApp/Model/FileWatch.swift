import AppKit
import Combine
import EditCore
import EditRender
import Observation

/// Keeps an eye on the files of the open project. They belong to other programs too, which move them, change them and throw them away.
@MainActor @Observable
final class FileWatch {
    /// Files that aren't where they were.
    private(set) var missing: Set<ID> = []
    /// Goes up when one is another than before, or is back: pictures and waveforms of it are made again.
    private(set) var changes = 0

    @ObservationIgnored private weak var model: AppModel?
    @ObservationIgnored private var watcher: Watcher?
    @ObservationIgnored private var ears: [AnyCancellable] = []
    /// What was looked at last, and what those files looked like.
    @ObservationIgnored private var looked: (project: ID?, media: [MediaItem]) = (nil, [])
    @ObservationIgnored private(set) var marks: [ID: FileMark] = [:]
    /// Those that were found in the Trash. It is said once.
    @ObservationIgnored private var thrown: Set<ID> = []
    /// (Somebody waits for what is found. With less priority a busy Mac let them wait for as long as it was busy.)
    @ObservationIgnored private let disk = DispatchQueue(label: "chimeraedit.files", qos: .userInitiated)

    func follow(_ m: AppModel) {
        model = m
        watcher = Watcher({ [weak m] in _ = (m?.gist.id, m?.gist.media) }, then: { [weak self] in self?.look() })
        let c = NotificationCenter.default
        ears = [
            // Something may have been moved in the Finder meanwhile, or drawn again in another app.
            c.publisher(for: NSApplication.didBecomeActiveNotification).sink { [weak self] _ in self?.look(again: true) },
            c.publisher(for: MediaPool.changed).receive(on: DispatchQueue.main).sink { [weak self] _ in self?.model?.player.refresh(); self?.look(again: true) },
        ]
    }

    /// Looks on disk, in the background: at the start, when files come and go in the project, and `again` when something may have happened to them.
    func look(again: Bool = false) {
        guard let g = model?.gist else { return }
        let isNew = g.id != looked.project
        guard again || isNew || g.media != looked.media else { return }
        if isNew { marks = [:]; thrown = []; if !missing.isEmpty { missing = [] } }
        looked = (g.id, g.media)
        guard let id = g.id else { return }
        let media = g.media, old = marks, before = missing
        disk.async {
            var now: [ID: FileMark] = [:], facts: [MediaItem] = [], thrown: [MediaItem] = [], others: Set<ID> = []
            for m in media {
                guard let u = Places.file(m, project: id), let mark = FileMark(u) else { continue }
                now[m.id] = mark
                var n = m
                // Another length, size and so on, while nobody looked.
                if let size = m.bytes, size != mark.size, let new = try? MediaProbe.inspect(u), new.kind == m.kind { n = m.playing(new); others.insert(m.id) }
                // One that was moved is remembered where it is, so that nothing else can take its place. (The Trash is no place to stay.)
                if u.pathComponents.contains(where: { $0 == ".Trash" || $0 == ".Trashes" }) { thrown.append(m); n.path = m.path } else { n.path = Places.path(u, project: id) }
                if n != m { facts.append(n) }
            }
            let other = media.filter { m in now[m.id] != nil && (before.contains(m.id) || old[m.id].map { $0 != now[m.id] } ?? others.contains(m.id)) }
            for m in other { Filmstrips.shared.forget(m, project: id); Waveforms.shared.forget(m, project: id) }
            MediaPool.lookAgain(media, project: id)
            let (marks, gone, inTrash, news) = (now, Set(media.map(\.id)).subtracting(now.keys), thrown, facts)
            DispatchQueue.main.async { MainActor.assumeIsolated { [weak self] in
                guard let self, let m = self.model, m.gist.id == id else { return }
                self.marks = marks
                if self.missing != gone { self.missing = gone }
                if !news.isEmpty { m.learn(news); self.tellShort(news, media) }
                if !other.isEmpty {
                    self.changes += 1
                    m.mixer.forget()
                    m.player.refresh()
                    // It may still be being written.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.look(again: true) }
                }
                self.tell(isNew ? gone : [], inTrash.filter { !self.thrown.contains($0.id) })
            } }
        }
    }

    /// Clips can't show more of a file than there is.
    private func tellShort(_ news: [MediaItem], _ old: [MediaItem]) {
        guard let m = model, let clips = m.project?.comps.flatMap(\.clips) else { return }
        for n in news where n.duration > 0 {
            guard let o = old.first(where: { $0.id == n.id }), o.duration > n.duration + 0.05 else { continue }
            let short = clips.filter { $0.media == n.id && $0.sourceIn + $0.sourceDuration > n.duration + 0.05 }.count
            if short > 0 { return m.say("“\(n.name)” was changed and is only \(Calc.text(n.duration)) s long now. \(short == 1 ? "Its clip stands" : "\(short) clips stand") still at the end.", bad: true) }
        }
    }

    /// Says what the person should know: files a project was opened without, and those that will soon be gone.
    private func tell(_ gone: Set<ID>, _ trash: [MediaItem]) {
        guard let m = model, let p = m.project else { return }
        let used = Set(p.comps.flatMap(\.clips).compactMap(\.media))
        if let first = p.media.first(where: { gone.contains($0.id) && used.contains($0.id) }) {
            let n = gone.intersection(used).count
            m.say(n == 1 ? "“\((first.place as NSString).lastPathComponent)” can’t be found." : "\(n) files of this project can’t be found.", bad: true, [.init(title: "Locate…") { m.locate(first.id) }])
        }
        guard let t = trash.first(where: { used.contains($0.id) }) else { return }
        thrown.formUnion(trash.map(\.id))
        m.say(trash.count == 1 ? "“\((t.place as NSString).lastPathComponent)” is in the Trash. This project uses it." : "\(trash.count) files this project uses are in the Trash.", bad: true)
    }
}
