import AppKit
import Combine
import EditCore
import EditRender
import WebKit

/// ChimeraFX Studio in a window of the app, for making and changing the look of one clip.
@MainActor
final class StudioWindow: NSObject, NSWindowDelegate, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    /// Opens the Studio, or brings it to the front when it is open for this clip already.
    /// - Parameters:
    ///   - picture: the clip's frame without the look.
    ///   - look: the look the clip has now (JSON, or the name of one), or nil.
    ///   - name: the clip's name.
    ///   - key: what the window belongs to, such as the id of the effect. Without it, the name.
    ///   - frame: the frame at the playhead, asked for when the user presses Reload.
    ///   - apply: puts a look (JSON) on the clip. Called every time the user presses Apply; the window stays open. What it throws is shown there.
    static func open(picture: CGImage, look: String?, name: String, key: String? = nil, frame: (@MainActor @Sendable () async -> CGImage?)? = nil, apply: @escaping @MainActor (String) throws -> Void) {
        let key = key ?? name
        if let w = windows[key] { w.again(picture, look, frame, apply); return }
        do { windows[key] = try StudioWindow(picture, look, name, key, frame, apply) } catch {
            let a = NSAlert()
            a.messageText = "ChimeraFX Studio could not be opened."
            a.informativeText = "\(error)"
            a.runModal()
        }
    }

    /// Closes the Studio of a clip or effect that is gone, or all of them, without asking.
    static func close(_ key: String? = nil) {
        for w in windows.values where key == nil || w.key == key { w.leave() }
    }

    private(set) static var windows: [String: StudioWindow] = [:]
    private static let place = "ChimeraFX Studio"

    let window: NSWindow
    let web: WKWebView
    private let key: String
    private let name: String
    private let session: StudioSession
    private let relay: Relay
    /// The look as the clip has it, as far as this window knows.
    private var known: String?
    private var asking = false
    private var started = Date()
    /// My Looks changed in the library, the inspector or another of these windows: the page reads it again, as it would in a browser.
    private var ear: AnyCancellable?

    /// The session calls back through this, so that it doesn't keep the window alive.
    @MainActor private final class Relay {
        weak var window: StudioWindow?
        var apply: (String) throws -> Void
        init(_ apply: @escaping (String) throws -> Void) { self.apply = apply }
    }

    /// The app's menu commands are for the video. Pressed here, only those about windows and text go through to the menu, and only
    /// after the page had its turn.
    private final class Panel: NSWindow {
        // Tests stay off the display. A page draws only when it thinks it can be seen.
        override func constrainFrameRect(_ r: NSRect, to s: NSScreen?) -> NSRect { Saved.testing ? r : super.constrainFrameRect(r, to: s) }
        override var occlusionState: NSWindow.OcclusionState { Saved.testing ? .visible : super.occlusionState }
        override func performKeyEquivalent(with e: NSEvent) -> Bool {
            if super.performKeyEquivalent(with: e) { return true }
            guard e.modifierFlags.contains(.command), !e.modifierFlags.contains(.control) else { return false }
            return !["w", "q", "m", "h", "c", "v", "x", "a", ",", "`"].contains(e.charactersIgnoringModifiers?.lowercased() ?? "")
        }
    }

    private init(_ picture: CGImage, _ look: String?, _ name: String, _ key: String, _ frame: (@MainActor @Sendable () async -> CGImage?)?, _ apply: @escaping (String) throws -> Void) throws {
        let relay = Relay(apply)
        session = try StudioSession(picture: picture, look: look, name: name, apply: { try relay.window?.take($0) }, closed: { relay.window?.leave() })
        if let frame { session.onReload(frame) }
        self.relay = relay
        self.name = name
        self.key = key
        known = look

        let c = WKWebViewConfiguration()
        // The Studio keeps its things through the session. The browser needn't remember anything.
        c.websiteDataStore = .nonPersistent()
        web = WKWebView(frame: NSRect(x: 0, y: 0, width: 1280, height: 820), configuration: c)
        web.isInspectable = false
        web.allowsLinkPreview = false
        // Nothing white flashes up before the page is there.
        let background = NSColor(srgbRed: 27 / 255, green: 30 / 255, blue: 33 / 255, alpha: 1)
        web.underPageBackgroundColor = background
        web.alphaValue = 0

        window = Panel(contentRect: web.frame, styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "ChimeraFX — \(name)"
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = background
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.tabbingMode = .disallowed
        window.contentMinSize = NSSize(width: 900, height: 600)
        window.contentView = web
        super.init()

        relay.window = self
        window.delegate = self
        web.navigationDelegate = self
        web.uiDelegate = self
        if Saved.testing { window.setFrameOrigin(NSPoint(x: -20000, y: -20000)) } else if !window.setFrameUsingName(StudioWindow.place) { window.center() }
        if let other = StudioWindow.windows.values.first(where: { $0.window.frame.origin == window.frame.origin }) {
            window.setFrameOrigin(NSPoint(x: other.window.frame.minX + 24, y: other.window.frame.minY - 24))
        }
        web.load(URLRequest(url: session.url))
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(web)
        ear = NotificationCenter.default.publisher(for: LookStore.changed).receive(on: DispatchQueue.main).sink { [weak self] n in
            guard let self, n.object as? StudioSession !== self.session else { return }
            // (While the page is still reading the list, it wouldn't listen.)
            self.web.evaluateJavaScript("ChimeraFXUI.presets.internal.state() === 'pending' ? ChimeraFXUI.presets.reload() : window.dispatchEvent(new StorageEvent('storage', { key: null }))")
        }
    }

    private func again(_ picture: CGImage, _ look: String?, _ frame: (@MainActor @Sendable () async -> CGImage?)?, _ apply: @escaping (String) throws -> Void) {
        relay.apply = apply
        session.update(picture: picture)
        if let frame { session.onReload(frame) }
        // The clip got another look while the window was open. Undo in the Studio brings back what was there.
        let new = look != known ? look.flatMap { l in l.hasPrefix("{") ? l : LookStore.shared.find(l)?.json } : nil
        known = look
        web.callAsyncJavaScript("""
            if (look) { ChimeraFXUI.state.setLook(JSON.parse(look), { label: 'Look of the clip' }); ChimeraFXUI.app.markCloseBaseline(); }
            ChimeraFXUI.app.reloadFromHost();
            """, arguments: ["look": new ?? NSNull()], in: nil, in: .page)
        window.deminiaturize(nil)
        window.makeKeyAndOrderFront(nil)
    }

    private func take(_ look: String) throws {
        try relay.apply(look)
        known = look
        web.evaluateJavaScript("ChimeraFXUI.app.markCloseBaseline()")
    }

    // MARK: Closing

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard !asking else { return false }
        asking = true
        Task {
            await askThenLeave()
            asking = false
        }
        return false
    }

    /// Changes that aren't on the clip yet are not thrown away without a word.
    private func askThenLeave() async {
        guard await ask("ChimeraFXUI.app.hasUnappliedChanges()") as? Bool == true else { leave(); return }
        let a = NSAlert()
        a.messageText = "Apply the changes to “\(name)”?"
        a.informativeText = "The look was changed after it was last applied."
        a.addButton(withTitle: "Apply")
        a.addButton(withTitle: "Cancel")
        a.addButton(withTitle: "Don’t Apply").hasDestructiveAction = true
        switch await a.beginSheetModal(for: window) {
        case .alertFirstButtonReturn:
            guard let text = await ask("JSON.stringify(ChimeraFXUI.state.look)") as? String else { return }
            do { try relay.apply(await Task.detached { try ChimeraFX.validate(text) }.value); leave() } catch { await NSAlert(error: error).beginSheetModal(for: window) }
        case .alertThirdButtonReturn: leave()
        default: break
        }
    }

    /// Asks the page. A page that hangs doesn't answer, and must not keep its window open.
    private func ask(_ script: String) async -> Any? {
        await withCheckedContinuation { (c: CheckedContinuation<Any?, Never>) in
            var waiting: CheckedContinuation<Any?, Never>? = c
            func answer(_ v: Any?) { waiting?.resume(returning: v); waiting = nil }
            web.evaluateJavaScript(script) { v, _ in answer(v) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { answer(nil) }
        }
    }

    private func leave() {
        guard StudioWindow.windows[key] === self else { return }
        StudioWindow.windows[key] = nil
        session.stop()
        web.navigationDelegate = nil
        web.stopLoading()
        window.delegate = nil
        window.close()
        // AppKit can hold on to a closed window for a while. The page and its process needn't wait for that.
        window.contentView = nil
    }

    func windowDidMove(_ n: Notification) { keepPlace() }
    func windowDidEndLiveResize(_ n: Notification) { keepPlace() }
    private func keepPlace() { if !Saved.testing { window.saveFrame(usingName: StudioWindow.place) } }

    // MARK: The page

    /// Only the session's own pages, and files the page makes for saving.
    func webView(_ w: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        if action.shouldPerformDownload { return .download }
        guard let u = action.request.url else { return .cancel }
        let home = session.url
        return u.scheme == home.scheme && u.host == home.host && u.port == home.port ? .allow : .cancel
    }

    func webView(_ w: WKWebView, didFinish n: WKNavigation!) {
        // The Studio's own words for this are about documents with layers.
        w.evaluateJavaScript("""
            document.querySelector('#btn-apply .btn-label').textContent = 'Apply to Clip';
            document.getElementById('btn-apply').title = 'Put this look on the clip. The window stays open, so you can go on and apply again.';
            document.getElementById('btn-cancel').title = 'Show the clip’s current frame again';
            """)
        w.animator().alphaValue = 1
    }

    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError error: Error) {
        let a = NSAlert(error: error)
        a.messageText = "ChimeraFX Studio could not be loaded."
        a.beginSheetModal(for: window) { [weak self] _ in self?.leave() }
    }

    /// The page's process crashed. The session has the look as it was a moment before.
    func webViewWebContentProcessDidTerminate(_ w: WKWebView) {
        guard Date().timeIntervalSince(started) > 5 else { leave(); return }
        started = Date()
        w.reload()
    }

    // MARK: Files

    func webView(_ w: WKWebView, runOpenPanelWith p: WKOpenPanelParameters, initiatedByFrame f: WKFrameInfo) async -> [URL]? {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = p.allowsMultipleSelection
        panel.canChooseDirectories = p.allowsDirectories
        return await panel.beginSheetModal(for: window) == .OK ? panel.urls : nil
    }

    func webView(_ w: WKWebView, navigationAction: WKNavigationAction, didBecome d: WKDownload) { d.delegate = self }

    func download(_ d: WKDownload, decideDestinationUsing r: URLResponse, suggestedFilename: String) async -> URL? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = suggestedFilename
        guard await panel.beginSheetModal(for: window) == .OK, let u = panel.url else { return nil }
        // The panel has asked whether to replace a file of that name, and a download needs the place free.
        if FileManager.default.fileExists(atPath: u.path) { try? FileManager.default.trashItem(at: u, resultingItemURL: nil) }
        return u
    }

    func download(_ d: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        guard (error as NSError).code != NSURLErrorCancelled else { return }
        NSAlert(error: error).beginSheetModal(for: window)
    }
}
