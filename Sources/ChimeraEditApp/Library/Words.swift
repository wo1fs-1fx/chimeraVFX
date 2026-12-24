import EditCore
import EditRender
import Foundation

/// Files in words.
enum MediaWords {
    static func symbol(_ k: MediaKind) -> String { k == .video ? "film" : (k == .image ? "photo" : "waveform") }
    static func plural(_ k: MediaKind) -> String { k == .video ? "Video" : (k == .image ? "Pictures" : "Sound") }

    /// "0:07", "1:02:45".
    static func length(_ t: Double) -> String {
        let s = Int(max(0, t).rounded(.down)), h = s / 3600
        return h > 0 ? String(format: "%d:%02d:%02d", h, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }

    /// "3.4 s", "1:02.5".
    static func exact(_ t: Double) -> String { t < 59.95 ? String(format: "%.1f s", t) : String(format: "%d:%04.1f", Int(t / 60), t - Double(Int(t / 60)) * 60) }

    /// "1920 × 1080 · 30 fps · H.264 · 24 MB".
    static func about(_ m: MediaItem) -> String {
        var parts: [String] = []
        if m.width > 0, m.height > 0 { parts.append("\(m.width) × \(m.height)") }
        if m.kind == .video, m.fps > 0 { parts.append("\(FrameRate(m.fps).name) fps") }
        if let c = m.codec, !c.isEmpty { parts.append(c) }
        if m.hdr { parts.append("HDR") }
        if m.kind == .video, !m.hasAudio { parts.append("no sound") }
        if let b = m.bpm { parts.append("\(Int(b.rounded())) BPM") }
        if let b = m.bytes, b > 0 { parts.append(ByteCountFormatter.string(fromByteCount: Int64(b), countStyle: .file)) }
        let text = parts.joined(separator: " · ")
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    /// "1 video, 4 pictures · 0:26 · 3.9 MB".
    static func about(_ list: [MediaItem]) -> String {
        let kinds = MediaKind.allCases.compactMap { k -> String? in
            let n = list.filter { $0.kind == k }.count, one = [MediaKind.video: "video", .image: "picture", .audio: "sound"][k] ?? ""
            return n == 0 ? nil : "\(n) \(one)\(n == 1 ? "" : "s")"
        }
        let long = list.reduce(0) { $0 + $1.duration }, bytes = list.reduce(0) { $0 + ($1.bytes ?? 0) }
        return [kinds.joined(separator: ", "), long > 0 ? length(long) : "", bytes > 0 ? ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file) : ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// Why a file can't be taken in. The engine adds a line for the Terminal, which helps agents; people get the short way.
    static func why(_ e: Error, _ u: URL) -> String {
        var text = e.localizedDescription
        if let r = text.range(of: ". Convert it first, for example") {
            let kind = text.contains("-c:a aac") ? "M4A" : "MP4"
            text = text[..<r.lowerBound] + ". Convert it to \(kind) first, or install ffmpeg: then chimeraEDIT does it for you."
        }
        return text.contains(u.lastPathComponent) ? text : "\(u.lastPathComponent): \(text)"
    }
}

/// Library items in words an agent can work with.
@MainActor
enum AgentWords {
    static func describe(_ item: LibraryItem, file: MediaItem?) -> String {
        if let m = file { return "chimeraEDIT media “\(m.name)”: \(json(["media": .string(m.id), "path": .string(m.path), "kind": .string(m.kind.rawValue), "seconds": .number(m.duration)]))\n\(MediaWords.about(m))" }
        guard let d = item.def else {
            let c = Catalog.card(item, on: "copy")
            var o: [String: JSON] = [String(item.key.prefix { $0 != ":" }): .string(item.name)]
            if case .stack(let id) = item, let s = PresetRegistry.shared.stacks.first(where: { $0.id == id }) { o["effects"] = .array(s.effects.map { .object(["type": .string($0.type), "params": .object($0.params.mapValues(\.json))]) }) }
            return "chimeraEDIT “\(c?.name ?? item.name)”: \(json(o))\n\(c?.about ?? "")"
        }
        let values = d.presets.first { $0.id == item.preset }?.values ?? [:]
        let params = Dictionary(d.params.map { ($0.id, (values[$0.id] ?? $0.def).json) }, uniquingKeysWith: { a, _ in a })
        let rows = d.params.map { p -> String in
            var s = "- \(p.id): \(p.name)"
            if let r = p.range, abs(r.upperBound) < 30_000 { s += ", \(r.lowerBound.short) to \(r.upperBound.short)\(p.unit.rawValue.isEmpty ? "" : " " + p.unit.rawValue)" }
            if !p.options.isEmpty { s += ", one of " + p.options.map(\.id).joined(separator: ", ") }
            return s + (p.help.isEmpty ? "" : ". \(p.help)")
        }
        let head = "chimeraEDIT \(d.kind == .filter ? "effect" : d.kind.rawValue) “\(d.name)”: \(json(["type": .string(d.id), "params": .object(params)]))"
        let presets = d.presets.isEmpty ? [] : ["Presets: " + d.presets.map(\.id).joined(separator: ", ")]
        return ([head, d.about] + rows + presets).joined(separator: "\n")
    }

    private static func json(_ o: [String: JSON]) -> String { JSON.object(o).string() }

    /// For an agent, when the library has nothing like it.
    static func request(_ words: String, transition: Bool) -> String {
        "Write a \(transition ? "transition" : "video effect") for chimeraEDIT: “\(words)”. Read the guide with topic “shaders” first, make it with create_effect, look at it with render_frame, and tell me what it is called."
    }
}
