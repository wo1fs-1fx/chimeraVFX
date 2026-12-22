import Foundation

/// The guide for agents. Filled in below; the commands themselves come from the op table.
enum Guide {
    struct Topic { let id: String; let about: String; let text: String }
    static let topics: [Topic] = [Topic(id: "recipes", about: "", text: ""), Topic(id: "style", about: "", text: ""), Topic(id: "commands", about: "", text: ""), Topic(id: "shaders", about: "", text: "")]
    static func text(_ id: String?) -> String { "" }
    static var document: String { "" }
}
