import Foundation
import VFXCore

/// What one client asked lately. Small models go in circles: they send the same call again and again and don't see that nothing comes of it.
/// They get another answer then, one that leads on.
struct Echo {
    private struct Past { var answer: CommandResult, times: Int, at: Int }
    private var past: [String: Past] = [:]
    /// The changes so far: something asked again after one is a new question.
    private var changes = 0
    /// The project of the last call, for those that forget to name one, and whether they were told that it was taken.
    private(set) var project: ID? { didSet { if project != oldValue { told = false } } }
    var told = false

    /// Commands that do something once more each time.
    private static let adding: Set<String> = ["add_clip", "add_text", "add_title", "add_shape", "add_solid", "add_adjustment", "add_generator", "add_effect", "add_mask", "apply_stack", "duplicate", "delete_range", "insert_time", "freeze_frame", "cut_to_beat", "reverse", "slip"]
    /// Commands that are asked again and again for good reasons.
    private static let waiting: Set<String> = ["status", "export_status", "undo", "redo", "show", "save", "export_video"]

    /// Looks at an answer before it goes out. `read` tells what there is in a project.
    mutating func hear(_ op: Op, _ args: [String: JSON], _ r: CommandResult, read: (ID) -> CommandResult) -> CommandResult {
        if let p = r.project { project = op.name == "delete_project" ? nil : p }
        guard !Echo.waiting.contains(op.name) else { if r.ok, op.use == .changes { changes += 1 }; return r }
        let key = op.name + JSON.object(args.filter { $0.key != "op" }).string(), old = past[key], reads = op.use != .changes && op.name != "batch"
        let same = old.map { $0.answer.message == r.message && $0.answer.picture == r.picture && $0.answer.ok == r.ok } ?? false, times = same ? (old?.times ?? 0) + 1 : 1
        let still = old?.at == changes
        // (The same answer once more: this time it changed nothing.)
        if r.ok, !reads, !same { changes += 1 }
        past[key] = Past(answer: r, times: times, at: changes)
        guard let old, same || !reads else { return r }
        var out = r
        if !r.ok {
            guard same else { return r }
            // The same mistake: all there is to know about the command, and what there is to use it on.
            let home = op.use == .none ? nil : r.project ?? project
            out.message += "\nThis is the call you sent before, so it fails the same way. Change it, or do something else.\n\(op.help(project: home ?? "trip"))"
            if let h = home { out.message += "\n\(read(h).message)" }
        } else if reads || same {
            guard still else { return r }
            if times == 2 { out.warnings.insert("Nothing was changed since you asked this last, so the answer is the same.", at: 0); return out }
            let next = op.group == .output ? nil : (r.project ?? project).flatMap { read($0).data["next"]?.text }
            out.message = (reads ? "You have asked this \(times) times, and nothing was changed in between: the answer stays the same." : "This is done, and \(op.name) again changes nothing (\(times) times now). Send another command.") + " \(next ?? Echo.next(op))"
            out.picture = nil
            out.warnings = []
        } else if still, Echo.adding.contains(op.name), old.answer.ok {
            out.warnings.insert("You sent exactly this just before, so it was done twice. If once was meant, take this one back with undo.", at: 0)
        }
        return out
    }

    private static func next(_ op: Op) -> String {
        switch op.group {
        case .output where op.name == "render_frame": return "Another moment is another picture: “at”, like 2 or \"end-1\". If the video is right, go on: export_video writes the file. If not, change something first (set, trim, delete_clips, undo)."
        case .output: return "If it looks right, go on: export_video writes the file. If not, change something first (set, trim, delete_clips, undo)."
        case .effects, .transitions, .motion: return "Take one of them and use it: add_effect, add_transition or apply_motion with its id."
        default: return "Go on with a change (add_clip, set, add_text…), or write the file with export_video when the video is as it should be."
        }
    }
}
