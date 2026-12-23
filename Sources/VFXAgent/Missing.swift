import Foundation
import VFXCore

/// What a call doesn't say: arguments that were sent empty, and needed ones that weren't sent at all.
enum Missing {
    // MARK: Empty

    /// What can be empty and say something with it: the words of a clip, and a name, a note or a tie to another clip that is to go.
    private static let words: Set<String> = ["text", "content", "words", "caption", "title", "name", "notes", "note", "comment", "label", "tag", "clipcolor", "labelcolor", "parent", "follow", "follows", "attachto", "link", "linked", "linkedto", "expression"]

    /// Many models send every argument there is, and leave those empty that they have nothing to say in. So an empty text counts as not given,
    /// unless it is a property or a setting that can be without one, like the title of a drawn window.
    static func says(_ v: JSON, _ name: String) -> Bool {
        guard v == .string("") || v == .null else { return true }
        let k = Easing.key(name.split(separator: ".").last.map(String.init) ?? name)
        return words.contains(k) || EffectRegistry.shared.all.contains { $0.params.contains { [.text, .media, .lut].contains($0.kind) && Easing.key($0.id) == k } }
    }

    /// The same for an argument of a command. Only where something is changed that is there already can anything be taken away.
    static func says(_ v: JSON, _ name: String, _ a: Arg?, of op: Op) -> Bool {
        guard v == .string("") else { return true }
        switch (op.name, a?.name) {
        case ("set", nil), ("set_effect", nil): return says(v, name)
        case ("set_lane", "name"), ("set_effect", "called"), (_, "text"), (_, "expression"), (_, "notes"): return true
        default: return false
        }
    }

    /// Whether a project is named. An empty name is none.
    static func project(in args: [String: JSON]) -> Bool { args.contains { ["project", "projectid", "projectname"].contains(Easing.key($0)) && ![.null, "", "null"].contains($1) } }
}
