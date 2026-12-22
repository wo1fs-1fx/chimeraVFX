import Foundation
import VFXCore
import VFXRender

/// What is said in files and on the timeline.
enum Speech {
    /// The words in a file. When they can't be written down, it says what has to be done first.
    static func words(in m: MediaItem, _ call: Call, _ project: ID) throws -> [Captions.Word] {
        let language = try call.text("language")
        do { return try call.engine.tools.words(in: m, project: project, language: language) } catch let e as CommandError where call.engine.host is FileHost && [.notAsked, .refused].contains(Analysis.canTranscribe(language)) {
            throw CommandError("\(e) Then keep the app open: it listens for this tool, which can't get the permission itself.")
        }
    }

    /// Who can be heard: clips with a sound of their own that nobody has turned off.
    static func voices(_ clips: [Clip], _ p: Project) -> [Clip] {
        clips.filter { k in !k.muted && k.enabled && (k.kind == .audio || k.kind == .video && p.item(k.media)?.hasAudio ?? false) && k.props["timeRemap"]?.keys.isEmpty ?? true }
    }

    /// The words of clips at the moments they are said on the timeline. A word that is cut through belongs to the side with more of it.
    static func words(on clips: [Clip], _ said: [ID: [Captions.Word]]) -> [Captions.Word] {
        clips.filter { !$0.reversed }.flatMap { k -> [Captions.Word] in
            (said[k.media ?? ""] ?? []).compactMap { w in
                let a = k.start + (w.start - k.sourceIn) / k.speed, b = k.start + (w.end - k.sourceIn) / k.speed, middle = (a + b) / 2
                return middle >= k.start && middle < k.end ? Captions.Word(start: max(k.start, a), end: min(k.end, b), text: w.text) : nil
            }
        }.sorted { $0.start < $1.start }
    }
}
