import EditCore
import Foundation

/// One thing a command takes.
public struct Arg: Sendable {
    public enum Kind: Sendable, Equatable {
        case text, number, integer, flag
        /// A moment or a length: 3.5, "0:03.5", "12f", "50%", "end".
        case time
        case clip, clips, media
        /// What a property is set to: 50, "50%", "#FF8800", "120, -40", "top right".
        case value
        /// A list of objects; the help says what is in them.
        case list
        /// A list of plain words, like the lines of a title. Models send what is declared here: as a list of objects they made up names for them.
        case lines
        case object
        case file, files
        case choice([String])
    }

    public let name: String
    public let kind: Kind
    public let help: String
    public let required: Bool
    /// Other names it answers to. Capitals, dashes and underscores never matter.
    public let aliases: [String]

    public init(_ name: String, _ kind: Kind, _ help: String, required: Bool = false, aliases: [String] = []) {
        self.name = name; self.kind = kind; self.help = help; self.required = required; self.aliases = aliases
    }

    /// The same, but the command can't do without it.
    static func need(_ name: String, _ kind: Kind, _ help: String, aliases: [String] = []) -> Arg { Arg(name, kind, help, required: true, aliases: aliases) }

    func answers(to key: String) -> Bool { rank(key) != nil }
    /// 0 for its own name; the likelier another name stands for it, the smaller the number.
    func rank(_ key: String) -> Int? { Easing.key(name) == key ? 0 : aliases.firstIndex { Easing.key($0) == key }.map { $0 + 1 } }

    /// Whether this only says once more what comes without it: "plain box", when its help says “a plain box without it”. Small models send the
    /// words they read there instead of leaving it out. (What is written large is a name, and one word may well be a value.)
    func isUsual(_ v: JSON) -> Bool {
        guard !required, let s = v.text, s.contains(" "), s.utf8.count < 100, s.first?.isLowercase ?? false else { return false }
        func bare(_ s: String) -> String { s.lowercased().trimmingCharacters(in: .whitespaces.union(.punctuationCharacters)).replacingOccurrences(of: "^(a|an|the) ", with: "", options: .regularExpression) }
        let parts = help.components(separatedBy: "ithout it"), ends = CharacterSet(charactersIn: ";:.("), said = bare(s)
        return zip(parts, parts.dropFirst()).contains { a, b in
            bare(String((a.components(separatedBy: ends).last ?? "").dropLast())) == said || bare(b.components(separatedBy: ends.union([","])).first ?? "") == said
        }
    }

    /// For a tool's input. One plain type each: the templates of many local models can't read lists of types or nested schemas.
    var schema: JSON {
        var s: [String: JSON] = ["description": .string(help)]
        switch kind {
        case .number: s["type"] = "number"
        case .integer: s["type"] = "integer"
        case .flag: s["type"] = "boolean"
        case .list: s["type"] = "array"; s["items"] = ["type": "object"]
        case .files, .lines: s["type"] = "array"; s["items"] = ["type": "string"]
        case .object: s["type"] = "object"
        case .choice(let c): s["type"] = "string"; s["enum"] = .list(c)
        case .text, .time, .clip, .clips, .media, .value, .file: s["type"] = "string"
        }
        return .object(s)
    }
}

/// One command: what it is called, what it takes and what it does. The MCP tools, the command line's help and the docs are
/// all made from these, so they can't disagree.
public struct Op: @unchecked Sendable {
    public enum Group: String, Sendable, CaseIterable {
        case projects, media, clips, motion, effects, transitions, structure, output
        public var name: String {
            switch self {
            case .projects: return "Projects"
            case .media: return "Media"
            case .clips: return "Clips"
            case .motion: return "Motion"
            case .effects: return "Effects and looks"
            case .transitions: return "Transitions"
            case .structure: return "Markers, captions, whole edits"
            case .output: return "Seeing and exporting"
            }
        }
    }
    /// What a command does with a project.
    public enum Use: Sendable {
        case none
        /// Without a name it takes the project that is open in the app, or the newest one.
        case reads
        /// Has to be told which, so nothing is changed by mistake.
        case changes
    }

    /// It only looks at something, or tells something.
    public var onlyLooks: Bool {
        switch use {
        case .changes: false
        case .reads: name != "export_video"
        case .none: !["batch", "create_project", "cancel_export", "create_effect", "delete_custom_effect"].contains(name)
        }
    }

    public let name: String
    public let group: Group
    public let use: Use
    public let about: String
    public let args: [Arg]
    public let aliases: [String]
    /// The arguments that can be given without their name on the command line, in this order.
    public let order: [String]
    /// Arguments of a typical call.
    public let example: JSON
    /// Other ways to write the arguments than by another name: run on what was given, before anything is missed.
    let reading: (@Sendable (_ given: inout [String: JSON], _ rest: inout [String: JSON]) throws -> Void)?
    let run: (Call) throws -> CommandResult
    /// The name that was sent, where that says more than the arguments: delete_text and delete_music without a clip.
    var said = ""

    init(_ name: String, _ group: Group, _ use: Use, _ about: String, _ args: [Arg] = [], aliases: [String] = [], order: [String] = [], example: JSON = [:],
         reading: (@Sendable (inout [String: JSON], inout [String: JSON]) throws -> Void)? = nil, run: @escaping (Call) throws -> CommandResult) {
        self.name = name; self.group = group; self.use = use; self.about = about; self.args = args; self.aliases = aliases; self.order = order; self.example = example; self.reading = reading; self.run = run
    }

    /// Every command, by group.
    public static let all: [Op] = projectOps + mediaOps + clipOps + editOps + motionOps + trackOps + effectOps + maskOps + transitionOps + structureOps + soundOps + outputOps

    private static let index: [String: Op] = {
        var m: [String: Op] = [:]
        for o in all { m[Easing.key(o.name)] = o }
        for o in all { for a in o.aliases where m[Easing.key(a)] == nil { m[Easing.key(a)] = o } }
        return m
    }()

    public static func find(_ name: String) -> Op? { index[Easing.key(name)] }

    func arg(_ key: String) -> Arg? { args.first { $0.answers(to: Easing.key(key)) } }

    // MARK: Names written in another way

    /// Commands where a name that isn't an argument can be a property of the clip or a setting of the effect.
    private static let loose: Set<String> = ["add_clip", "add_text", "add_title", "add_shape", "add_solid", "add_adjustment", "add_generator", "set", "add_effect", "set_effect", "apply_look",
                                             "add_mask", "set_mask", "add_transition", "add_captions", "create_effect"]
    /// Words that say nothing new in front of the name of an argument, and behind it.
    private static let before: Set<String> = ["new", "the", "my", "your", "target", "output", "input", "desired", "final", "video", "file", "media", "source", "image", "audio", "clip"]
    private static let behind: Set<String> = ["id", "ids", "name", "names", "type", "value", "path", "paths", "file", "files", "text", "string", "list", "number", "param", "time", "title"]

    /// “split_time” or “splitTime”, in small letters: split, time
    static func words(_ s: String) -> [String] {
        var out: [String] = [], word = "", last: Character = "_"
        for c in s {
            if c.isUppercase && last.isLowercase || !(c.isLetter || c.isNumber) { if !word.isEmpty { out.append(word) }; word = "" }
            if c.isLetter || c.isNumber { word += c.lowercased() }
            last = c
        }
        return word.isEmpty ? out : out + [word]
    }

    /// The argument another name means: “output_path” is the file, “split_time” the moment. When it could be several, it is the one that is needed.
    /// Whether it takes away what somebody made.
    var takesAway: Bool { ["delete_", "remove_", "clear_"].contains(where: name.hasPrefix) && name != "remove_silence" }

    /// The argument that takes what is left out: “keep” where a command has one, else “except” beside its clips.
    var sparing: String? { arg("keep").map { $0.kind == .clips ? "keep" : nil } ?? (args.contains { $0.name == "clip" && $0.kind == .clips } ? "except" : nil) }

    /// What says beside the clips which of them are left out. Some of the words can be about something else ("without": "grain" of a style, what an effect
    /// is to “keep”), so where nothing is taken away they need ids.
    func spares(_ name: String, _ value: JSON? = nil) -> Bool {
        // ("exclude_clips", "except_ids")
        let k = Easing.key(name).replacingOccurrences(of: "(clip)?(clips?|ids?|names?)$", with: "", options: .regularExpression)
        return sparing != nil
            && (["except", "exceptfor", "exception", "exceptions", "allexcept", "everythingexcept", "allbut", "everythingbut", "exclude", "excluding", "excluded", "butnot", "skip", "omit", "leaveout"].contains(k)
                || ["keep", "spare", "retain", "but", "not", "without", "ignore", "preserve", "leave", "leavealone"].contains(k) && (takesAway || value.map { v in
                    let w = (v.strings ?? v.text.map { [$0] } ?? []).flatMap { $0.split { " ,&+;".contains($0) } }.map(String.init).filter { $0 != "and" }
                    return !w.isEmpty && w.allSatisfy(Stretch.isID)
                } ?? false))
    }

    func meant(_ name: String, given: [String: JSON]) -> Arg? {
        longer(name, given) ?? Spoken.argument(name, of: self, given: given, loose: Op.loose.contains(self.name))
    }

    private func longer(_ name: String, _ given: [String: JSON]) -> Arg? {
        let w = Op.words(name), own = Set(Op.words(self.name))
        guard w.count > 1 else { return nil }
        let tails = (1..<w.count).filter { w[..<$0].allSatisfy { own.contains($0) || Op.before.contains($0) } }.compactMap { arg(w[$0...].joined()) }
        let heads = (1..<w.count).reversed().filter { w[$0...].allSatisfy(Op.behind.contains) }.compactMap { arg(w[..<$0].joined()) }
        // An “effect_id” is about the effect, whatever else has an id here.
        let hits = (["id", "ids", "name", "names"].contains(w[w.count - 1]) ? heads + tails : tails + heads).filter { given[$0.name] == nil }
        if let a = hits.first(where: \.required) { return a }
        return Op.loose.contains(self.name) && !(own.contains(w[0]) && !tails.isEmpty) ? nil : hits.first
    }

    // MARK: Describing it

    /// (By its name nothing is deleted: the next one may be called the same.)
    var projectHelp: String { name == "delete_project" ? "Its id" : "Id or name" }

    /// The input of the tool with this name.
    public var schema: JSON { schema(args) }

    /// The same with only some of its arguments.
    func schema(_ args: [Arg]) -> JSON {
        var props: [String: JSON] = [:], need: [String] = []
        if use != .none {
            props["project"] = ["type": "string", "description": .string(use == .changes ? projectHelp : "\(projectHelp); else the open or newest one")]
            if use == .changes { need.append("project") }
        }
        for a in args {
            props[a.name] = a.schema
            if a.required { need.append(a.name) }
        }
        return ["type": "object", "properties": .object(props), "required": .list(need)]
    }

    /// A typical call as JSON, the arguments in the order they are described.
    public var exampleJSON: String { written(example, project: use == .changes ? example["project"] ?? "trip" : example["project"]) }

    /// What any command looks like, without a project or a clip that somebody would have to have.
    static var sample: String { find("add_text").map { $0.written($0.example, project: nil) } ?? "{\"op\": …}" }

    /// A call of it as JSON.
    func written(_ args: JSON, project: JSON?) -> String {
        "{\((["\"op\": \"\(name)\""] + (project.map { ["\"project\": \($0.string())"] } ?? []) + pairs(args).map { "\"\($0.0)\": \($0.1.string())" }).joined(separator: ", "))}"
    }

    /// The same for the command line.
    public var exampleLine: String {
        var parts = ["chimeraedit", name]
        if use == .changes || example["project"] != nil { parts.append(example["project"]?.text ?? "trip") }
        parts += pairs(example).map { k, v in
            let s = v.text ?? v.string(), plain = !s.isEmpty && s.allSatisfy { $0.isLetter || $0.isNumber || "._-/:%~#+,".contains($0) } && !s.hasPrefix("#") && !s.hasPrefix("~")
            return "\(k)=\(plain ? s : "'\(s.replacingOccurrences(of: "\n", with: "\\n").replacingOccurrences(of: "'", with: "'\\''"))'")"
        }
        return parts.joined(separator: " ")
    }

    /// Arguments in the order the command has them, without the project.
    func pairs(_ j: JSON) -> [(String, JSON)] {
        guard let o = j.object else { return [] }
        let rank = Dictionary(args.enumerated().map { ($1.name, $0) }, uniquingKeysWith: { a, _ in a })
        return o.filter { $0.key != "project" }.sorted { (rank[$0.key] ?? 999, $0.key) < (rank[$1.key] ?? 999, $1.key) }.map { ($0.key, $0.value) }
    }

    /// All about it, for `help <command>`. In an answer to a mistake there is only an example that works, if there is one, and no other names.
    public func help(line: Bool = false, mistake: Bool = false, example real: String? = nil) -> String {
        var out = ["\(name): \(about)"]
        let all = (use == .none ? [] : [Arg("project", .text, projectHelp + (use == .changes ? "" : "; else the open or newest one"), required: use == .changes)]) + args
        let w = all.map(\.name.count).max() ?? 0
        for a in all {
            var h = a.help
            if case .choice(let c) = a.kind { h += (h.isEmpty ? "" : ". ") + "One of: " + c.joined(separator: ", ") }
            out.append("  \(a.name.padding(toLength: w, withPad: " ", startingAt: 0))  \(h)\(a.required ? " (needed)" : "")")
        }
        if let e = mistake ? real : line ? exampleLine : exampleJSON { out.append("Example: \(e)") }
        if !aliases.isEmpty, !mistake { out.append("Also called: \(aliases.joined(separator: ", "))") }
        return out.joined(separator: "\n")
    }

    /// The table of commands as JSON, for programs.
    public static var table: JSON {
        .array(all.map { o in
            ["name": .string(o.name), "group": .string(o.group.name), "about": .string(o.about), "changes": .bool(o.use == .changes), "aliases": .list(o.aliases), "input": o.schema, "example": (try? JSON.parse(o.exampleJSON)) ?? .null]
        })
    }

    /// Every command in a line or less, by group.
    static func overview(_ group: Group? = nil) -> String {
        Group.allCases.filter { group == nil || $0 == group }.map { g in
            let list = all.filter { $0.group == g }
            if group == nil { return "\(g.name): \(list.map(\.name).joined(separator: ", "))" }
            // (“comp” is told once, with the values.)
            return "\(g.name):\n" + list.map { o in "  \(o.name)(\(o.args.filter { $0.name != "comp" }.map { $0.required ? $0.name : $0.name + "?" }.joined(separator: ", "))): \(o.about)" }.joined(separator: "\n")
        }.joined(separator: "\n")
    }
}
