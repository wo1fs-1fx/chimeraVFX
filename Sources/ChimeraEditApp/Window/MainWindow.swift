import AppKit
import EditCore
import SwiftUI

/// The one window: start screen, or the editor with library, viewer and inspector over the timeline.
@MainActor
final class MainWindow: NSObject, NSWindowDelegate, NSToolbarDelegate {
    final class Window: NSWindow {
        /// Lets the test driver's window behave as if it had the focus without taking it from the person at the Mac.
        var pretends = false
        override var isKeyWindow: Bool { pretends || super.isKeyWindow }
        override var isMainWindow: Bool { pretends || super.isMainWindow }
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { true }
        override func constrainFrameRect(_ r: NSRect, to s: NSScreen?) -> NSRect { pretends ? r : super.constrainFrameRect(r, to: s) }
        /// And it stays out of sight, whatever key or menu item asks for the screen or the Dock.
        override func toggleFullScreen(_ s: Any?) { if !pretends { super.toggleFullScreen(s) } }
        override func zoom(_ s: Any?) { if !pretends { super.zoom(s) } }
        override func miniaturize(_ s: Any?) { if !pretends { super.miniaturize(s) } }
    }

    let model: AppModel
    let window: Window
    private let root = RootView()
    private let start: NSView
    /// Made when the window is seen for the first time, or with the first project that opens.
    private var editor: EditorController?
    var hasEditor: Bool { editor != nil }
    private let toast: NSView
    private let overlay: NSView
    private var watchers: [Watcher] = []
    private var keys: Any?
    private var sheet: NSWindow?
    private var settings: NSWindow?

    init(_ model: AppModel) {
        self.model = model
        window = Window(contentRect: NSRect(x: 0, y: 0, width: 1512, height: 920), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        start = StartBox(model)
        toast = ToastHost(model)
        overlay = OverlayHost(model)
        super.init()
        window.title = "chimeraEDIT"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.backgroundColor = Theme.window
        window.appearance = NSAppearance(named: .darkAqua)
        window.minSize = NSSize(width: 1080, height: 640)
        window.tabbingMode = .disallowed
        window.collectionBehavior = [.fullScreenPrimary]
        window.delegate = self
        let bar = NSToolbar(identifier: "main")
        bar.delegate = self
        bar.displayMode = .iconOnly
        bar.allowsUserCustomization = false
        if #available(macOS 15, *) { bar.allowsDisplayModeCustomization = false }
        bar.centeredItemIdentifiers = [.init("title")]
        window.toolbar = bar
        window.toolbarStyle = .unifiedCompact

        root.wantsLayer = true
        root.model = model
        window.contentView = root
        // Otherwise the first field there is gets the keyboard: the search of the library, and space would type into it.
        window.initialFirstResponder = root
        for v in [start, overlay, toast] {
            v.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(v)
            NSLayoutConstraint.activate([v.leadingAnchor.constraint(equalTo: root.leadingAnchor), v.trailingAnchor.constraint(equalTo: root.trailingAnchor), v.bottomAnchor.constraint(equalTo: root.bottomAnchor)])
        }
        start.topAnchor.constraint(equalTo: root.topAnchor).isActive = true
        overlay.topAnchor.constraint(equalTo: root.topAnchor).isActive = true
        if model.project != nil { makeEditor() }
        toast.heightAnchor.constraint(equalToConstant: 160).isActive = true

        watchers = [
            Watcher { [weak self] in
                guard let self else { return }
                let open = self.model.gist.id != nil
                self.start.isHidden = open
                // (An agent can open one while nobody has seen the window yet.)
                if open, self.editor == nil { self.makeEditor(); self.lookOver() }
                self.editor?.view.isHidden = !open
                self.window.toolbar?.isVisible = true
                self.window.title = open ? self.model.gist.name : "chimeraEDIT"
            },
            Watcher { [weak self] in self?.showSheet(self?.model.panels.showExport ?? false) },
            Watcher { [weak self] in if self?.model.panels.showSettings ?? false { self?.openSettings() } },
        ]
        model.start.begin()
        // While something over the window has the keyboard, the menus' shortcuts would change what lies under it.
        ActionItem.resting = { [weak self] in self.map { $0.sheet != nil || $0.model.panels.over?.isModal ?? false || $0.model.panels.question != nil } ?? false }
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, e.window === self.window else { return e }
            return OverlayHost.handle(e, self.model) || self.model.start.handle(e) || Shortcuts.handle(e, self.model) ? nil : e
        }
    }

    private func makeEditor() {
        guard editor == nil else { return }
        let e = EditorController(model)
        editor = e
        e.view.translatesAutoresizingMaskIntoConstraints = false
        e.view.isHidden = model.gist.id == nil
        root.addSubview(e.view, positioned: .above, relativeTo: start)
        // Below the title bar.
        NSLayoutConstraint.activate([e.view.leadingAnchor.constraint(equalTo: root.leadingAnchor), e.view.trailingAnchor.constraint(equalTo: root.trailingAnchor), e.view.bottomAnchor.constraint(equalTo: root.bottomAnchor),
                                     e.view.topAnchor.constraint(equalTo: (window.contentLayoutGuide as! NSLayoutGuide).topAnchor)])
    }

    func show() {
        window.setFrameAutosaveName("main")
        if !window.setFrameUsingName("main"), let s = NSScreen.main?.visibleFrame {
            window.setFrame(NSRect(x: s.midX - min(1680, s.width * 0.94) / 2, y: s.midY - min(1040, s.height * 0.94) / 2, width: min(1680, s.width * 0.94), height: min(1040, s.height * 0.94)), display: true)
        }
        lookOver()
        window.makeKeyAndOrderFront(nil)
        look()
    }

    /// A project that opened before there was a window: the timeline shows all of it, now that it knows how wide it is.
    func lookOver() {
        guard model.project != nil else { return }
        window.layoutIfNeeded()
        model.timeline.fit(0, max(10, model.comp.duration))
    }

    func windowDidChangeOcclusionState(_ n: Notification) { look() }
    /// Whether anybody can see the window: what is only for the eye waits while nobody does.
    private func look() {
        let on = window.occlusionState.contains(.visible) || window.pretends
        model.seen = on
        // (Ready before the first project is opened, and not at all in an app that only works for agents.)
        if on, editor == nil {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.editor == nil else { return }
                self.makeEditor()
                // (So that a project that opens in the same moment finds the timeline as wide as it is.)
                self.window.layoutIfNeeded()
                self.lookOver()
            }
        }
    }
    func windowDidChangeScreen(_ n: Notification) {
        if let d = window.screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID { model.player.screen.moved(to: d) }
    }
    /// Closing the window ends the app, which may have something to ask first.
    func windowShouldClose(_ w: NSWindow) -> Bool { NSApp.terminate(nil); return false }

    // MARK: Sheets

    private func showSheet(_ on: Bool) {
        if on, sheet == nil {
            model.endTyping()
            let w = NSWindow(contentViewController: NSHostingController(rootView: ExportView(model: model).tint(Theme.accent.ui)))
            w.styleMask = [.titled, .fullSizeContentView]
            w.appearance = window.appearance
            w.backgroundColor = Theme.panel
            // ⌘Q quits, whatever is open. (An export that runs is asked about.)
            w.preventsApplicationTerminationWhenModal = false
            sheet = w
            window.beginSheet(w)
        } else if !on, let w = sheet {
            sheet = nil
            window.endSheet(w)
        }
    }

    private func openSettings() {
        model.panels.showSettings = false
        if settings == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(model: model).tint(Theme.accent.ui)))
            w.title = "Settings"
            w.styleMask = [.titled, .closable, .fullSizeContentView]
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.appearance = window.appearance
            w.backgroundColor = Theme.panel
            w.isReleasedWhenClosed = false
            // Tests stay off the display.
            if Saved.testing { w.setFrameOrigin(window.frame.origin) } else { w.center() }
            settings = w
        }
        settings?.makeKeyAndOrderFront(nil)
    }

    // MARK: Toolbar

    func toolbarAllowedItemIdentifiers(_ t: NSToolbar) -> [NSToolbarItem.Identifier] { toolbarDefaultItemIdentifiers(t) }
    func toolbarDefaultItemIdentifiers(_ t: NSToolbar) -> [NSToolbarItem.Identifier] { [.init("left"), .flexibleSpace, .init("title"), .flexibleSpace, .init("right")] }

    func toolbar(_ t: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: id)
        let v: NSView
        switch id.rawValue {
        case "left": v = NSHostingView(rootView: TopLeft(model: model))
        case "title": v = NSHostingView(rootView: TopTitle(model: model))
        case "right": v = NSHostingView(rootView: TopRight(model: model))
        default: return nil
        }
        item.view = v
        item.isBordered = false
        return item
    }
}

/// Library, viewer and inspector side by side, over the timeline. The dividers can be dragged and are remembered.
@MainActor
final class EditorController: NSSplitViewController {
    final class Split: NSSplitView {
        override var dividerColor: NSColor { Theme.void }
        override var dividerThickness: CGFloat { 1 }
    }
    private let model: AppModel
    private let top = NSSplitViewController()
    private var library: NSSplitViewItem!, inspector: NSSplitViewItem!
    private var watchers: [Watcher] = []

    init(_ model: AppModel) {
        self.model = model
        super.init(nibName: nil, bundle: nil)
        splitView = Split()
        splitView.isVertical = false
        splitView.autosaveName = Saved.autosave("rows").map { NSSplitView.AutosaveName($0) }
        top.splitView = Split()
        top.splitView.isVertical = true
        top.splitView.autosaveName = Saved.autosave("columns").map { NSSplitView.AutosaveName($0) }

        func item(_ v: NSView, _ min: CGFloat, _ hold: Float, max: CGFloat? = nil) -> NSSplitViewItem {
            let c = NSViewController()
            c.view = v
            let i = NSSplitViewItem(viewController: c)
            i.minimumThickness = min
            if let max { i.maximumThickness = max }
            i.holdingPriority = .init(hold)
            return i
        }
        func hosted<V: View>(_ v: V) -> NSView {
            let h = NSHostingView(rootView: v.tint(Theme.accent.ui))
            h.sizingOptions = []
            return h
        }
        library = item(hosted(LibraryView(model: model)), 250, 260, max: 560)
        library.canCollapse = true
        let view = item(ViewerPane(model), 380, 240)
        inspector = item(hosted(InspectorView(model: model)), 270, 261, max: 480)
        inspector.canCollapse = true
        top.addSplitViewItem(library)
        top.addSplitViewItem(view)
        top.addSplitViewItem(inspector)
        let above = NSSplitViewItem(viewController: top)
        above.minimumThickness = 260
        // (The same as the timeline has: a lower window takes from both.)
        above.holdingPriority = .init(250)
        addSplitViewItem(above)
        let below = item(TimelinePane(model), 180, 250)
        addSplitViewItem(below)
        for (name, i) in [("library", library), ("viewer", view), ("inspector", inspector), ("timeline", below)] { if let i { Anchor.mark(name, i.viewController.view) } }
        watchers = [
            Watcher { [weak self] in guard let self else { return }; let on = self.model.panels.showLibrary && !self.model.viewer.fullScreen; if self.library.isCollapsed == on { self.library.isCollapsed = !on } },
            Watcher { [weak self] in guard let self else { return }; let on = self.model.panels.showInspector && !self.model.viewer.fullScreen; if self.inspector.isCollapsed == on { self.inspector.isCollapsed = !on } },
            Watcher { [weak self] in guard let self, self.splitViewItems.count > 1 else { return }; let on = !self.model.viewer.fullScreen; if self.splitViewItems[1].isCollapsed == on { self.splitViewItems[1].isCollapsed = !on } },
        ]
    }
    required init?(coder: NSCoder) { fatalError("made in code") }

    private var laidOut = false
    override func viewDidLayout() {
        super.viewDidLayout()
        // The first time there is nothing remembered yet.
        guard !laidOut, view.bounds.width > 600 else { return }
        laidOut = true
        if Saved.testing || UserDefaults.standard.object(forKey: "NSSplitView Subview Frames rows") == nil { splitView.setPosition(view.bounds.height * 0.56, ofDividerAt: 0) }
        if Saved.testing || UserDefaults.standard.object(forKey: "NSSplitView Subview Frames columns") == nil {
            top.splitView.setPosition(330, ofDividerAt: 0)
            top.splitView.setPosition(view.bounds.width - 322, ofDividerAt: 1)
        }
    }
}
