import AppKit
import SwiftUI
import VFXCore

/// What is being dragged out of the library right now. Views that take drops look here: the pasteboard only says that it is one of ours.
@MainActor
enum Dragged {
    static let type = NSPasteboard.PasteboardType(LibraryItem.pasteboard)
    private(set) static var items: [LibraryItem] = []

    /// For SwiftUI: `.onDrag { Dragged.start([item]) }`.
    static func start(_ list: [LibraryItem]) -> NSItemProvider {
        items = list
        let data = try? JSONEncoder().encode(list), p = NSItemProvider()
        // (Not a closure: in a release build the compiler thinks that what is given to one belongs to the main thread, and warns.)
        @Sendable func give(_ done: @Sendable (Data?, (any Error)?) -> Void) -> Progress? { done(data, nil); return nil }
        p.registerDataRepresentation(forTypeIdentifier: LibraryItem.pasteboard, visibility: .ownProcess, loadHandler: give)
        return p
    }

    /// For AppKit: what to put on the pasteboard of a dragging session.
    static func writer(_ list: [LibraryItem]) -> NSPasteboardWriting {
        items = list
        let i = NSPasteboardItem()
        if let d = try? JSONEncoder().encode(list) { i.setData(d, forType: type) }
        return i
    }

    /// What files are dragged as.
    static let files = [NSPasteboard.PasteboardType.fileURL] + Promised.types

    /// What a drop brings: library items, files from the Finder, or files that another program has yet to make.
    enum Load { case items([LibraryItem]), files([URL]), promised(Promised) }
    static func load(_ info: NSDraggingInfo) -> Load? {
        let b = info.draggingPasteboard
        if b.types?.contains(type) ?? false { return items.isEmpty ? nil : .items(items) }
        if let u = b.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !u.isEmpty { return .files(u) }
        return Promised(info).map(Load.promised)
    }
}
