import AppKit
import SwiftUI
import UniformTypeIdentifiers
import VFXCore
import VFXRender

/// What is chosen for captions from speech, kept for the next time, and whether macOS lets them be made.
@MainActor @Observable
final class CaptionsForm {
    /// "" is the language of the Mac.
    var language = Saved.text("captionLanguage", "") { didSet { Saved.set("captionLanguage", language); check() } }
    var style = Saved.text("captionStyle", "captionPlain") { didSet { Saved.set("captionStyle", style) } }
    /// At most so many words at a time. 0: as many as fit on a line.
    var words = Int(Saved.number("captionWords", 0)) { didSet { Saved.set("captionWords", Double(words)) } }
    var replaces = true
    /// How many captions there are already.
    private(set) var earlier = 0
    /// Whose words are written down. nil: of everybody on the timeline.
    private(set) var clips: [ID]?
    private(set) var whose = ""
    private(set) var state = Analysis.Transcription.ready
    var isUnknown: Bool { if case .languageUnknown = state { return true } else { return false } }
    @ObservationIgnored private var back: NSObjectProtocol?

    static let styles = PresetRegistry.shared.titles.filter { $0.group == .caption }

    /// Gets ready for the sheet.
    func look(_ m: AppModel, of list: [Clip]?) {
        clips = list?.map(\.id)
        whose = list.map { $0.count == 1 ? "in “\($0[0].name)”" : "in the \($0.count) selected clips" } ?? "in your video"
        earlier = m.comp.clips.filter { $0.notes == "caption" }.count
        replaces = true
        if !CaptionsForm.styles.contains(where: { $0.id == style }) { style = CaptionsForm.styles.first?.id ?? "plain" }
        check()
        // Back from the System Settings something may have changed.
        if back == nil { back = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.check() } } }
    }

    private func check() {
        state = Analysis.canTranscribe(language.isEmpty ? nil : language)
        #if DEBUG
        state = CaptionsForm.pretended ?? state
        #endif
    }
    #if DEBUG
    /// What macOS would say, for tests: they never ask.
    static var pretended: Analysis.Transcription?
    #endif

    /// Has macOS ask whether speech may be recognized. It does so once and never again.
    static func ask(_ then: @escaping @MainActor (Bool) -> Void) {
        #if DEBUG
        if Saved.testing { then(pretended == .ready); return }
        #endif
        Analysis.askToTranscribe { yes in DispatchQueue.main.async { MainActor.assumeIsolated { then(yes) } } }
    }

    static func openSettings(_ s: Analysis.Transcription) {
        let place = s == .refused ? "com.apple.preference.security?Privacy_SpeechRecognition" : "com.apple.Keyboard-Settings.extension"
        if !Saved.testing, let u = URL(string: "x-apple.systempreferences:\(place)") { NSWorkspace.shared.open(u) }
    }
}

/// Asks how the captions should be, and says what macOS is going to ask.
struct CaptionsSheet: View {
    let model: AppModel
    @State private var window = WindowBox()
    @State private var pictures: [String: CGImage] = [:]
    @State private var thumbs = Thumbs()

    var body: some View {
        @Bindable var f = model.captions
        VStack(alignment: .leading, spacing: 0) {
            Text("Captions from Speech").font(Theme.font(14, 660).ui).foregroundStyle(Theme.text.ui)
            Text("Writes down what is said \(f.whose) and shows it as text, each line in its moment.")
                .font(Theme.font(12, 450).ui).foregroundStyle(Theme.text2.ui).lineSpacing(2.5).fixedSize(horizontal: false, vertical: true).padding(.top, 6)
            HStack(spacing: 8) { ForEach(CaptionsForm.styles) { s in tile(s, on: f.style == s.id) { f.style = s.id } } }.padding(.top, 16)
            VStack(alignment: .leading, spacing: 9) {
                row("Language") { MenuField(Analysis.languageName(f.language), width: 214) { languages(f) } }
                row("Words at a Time") { Segments($f.words, [(0, "A Line"), (4, "4"), (2, "2"), (1, "1")], height: 22) }
                if f.earlier > 0 {
                    row("Earlier Ones") { Segments($f.replaces, [(true, "Replace"), (false, "Keep")], height: 22) }
                }
            }
            .padding(.top, 16)
            note(f.state).padding(.top, 16)
            HStack(spacing: 8) {
                LinkButton("Use a Subtitle File…", quiet: true) { chooseFile() }.padding(.leading, -7).help("Captions from an SRT or VTT file, in the same style")
                Spacer()
                TextButton("Cancel") { model.panels.over = nil }
                TextButton(CaptionsSheet.button(f.state), style: .accent) { model.writeCaptions() }.disabled(f.isUnknown).opacity(f.isUnknown ? 0.4 : 1)
            }
            .padding(.top, 18)
        }
        .padding(20).frame(width: 496)
        .panelShape()
        .background(WindowReader(box: window)).environment(\.hostWindow, window)
        .onAppear {
            Aloud.say("Captions from Speech")
            thumbs.arrived = { key, i in pictures[key] = i }
            thumbs.want(CaptionsForm.styles.map(wish))
        }
    }

    static func button(_ s: Analysis.Transcription) -> String {
        switch s {
        case .ready, .notAsked, .languageUnknown: return "Write Captions"
        case .refused: return "Open System Settings"
        case .languageMissing: return "Open Keyboard Settings"
        }
    }

    // MARK: Parts

    private func wish(_ s: TitlePreset) -> Thumbs.Wish { .init(item: .title(s.id), backdrop: .scene, stamp: 0) }

    private func tile(_ s: TitlePreset, on: Bool, _ pick: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        return Button(action: pick) {
            VStack(spacing: 6) {
                ZStack { Theme.well.ui; if let i = pictures[wish(s).key] { Image(decorative: i, scale: 2).resizable().aspectRatio(contentMode: .fill) } }
                    .frame(width: 108, height: 61).clipShape(shape)
                    .overlay(shape.strokeBorder((on ? Theme.accent : Theme.edgeSoft).ui, lineWidth: on ? 2 : 1))
                Text(s.name).font(Theme.font(11, on ? 620 : 500).ui).foregroundStyle((on ? Theme.text : Theme.text2).ui).lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(s.about).accessibilityAddTraits(on ? .isSelected : [])
    }

    private func row<V: View>(_ title: String, @ViewBuilder _ content: () -> V) -> some View {
        HStack(spacing: 6) { Text(title).font(Theme.font(12, 480).ui).foregroundStyle(Theme.text2.ui).frame(width: 112, alignment: .leading); content().environment(\.controlName, title); Spacer(minLength: 0) }.frame(height: 24)
    }

    private func languages(_ f: CaptionsForm) -> [Menus.Item] {
        func item(_ id: String) -> Menus.Item { .act(Analysis.languageName(id), on: f.language == id) { f.language = id } }
        return [item(""), .line] + Analysis.languages.map(item)
    }

    private func note(_ s: Analysis.Transcription) -> some View {
        let fine = s == .ready || s == .notAsked, text: String
        switch s {
        case .ready: text = "It is worked out on this Mac. The sound isn’t sent anywhere."
        case .notAsked: text = "The first time, macOS asks whether chimeraVFX may use speech recognition: click Allow. It is worked out on this Mac, and the sound isn’t sent anywhere."
        case .refused: text = "Speech recognition is turned off for chimeraVFX. Turn it on in System Settings, under Privacy & Security › Speech Recognition, and come back."
        case .languageMissing(let why): text = why.replacingOccurrences(of: "'", with: "’")
        case .languageUnknown: text = "Speech recognition doesn’t know this language. Choose the one that is spoken."
        }
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: fine ? "lock.fill" : "exclamationmark.triangle.fill").font(.system(size: 10)).foregroundStyle((fine ? Theme.text3 : Theme.warn).ui)
            Text(text).font(Theme.font(11.5, 460).ui).foregroundStyle(Theme.text2.ui).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func chooseFile() {
        let p = NSOpenPanel()
        p.allowedContentTypes = ["srt", "vtt"].compactMap { UTType(filenameExtension: $0) }
        p.message = "Choose a file with subtitles: SRT or VTT."
        p.prompt = "Add Captions"
        guard let w = window.window else { return }
        p.beginSheetModal(for: w) { r in if r == .OK, let u = p.url { model.writeCaptions(from: u) } }
    }
}
