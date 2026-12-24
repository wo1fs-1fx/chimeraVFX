import AVFoundation
import Foundation
import SoundAnalysis
@preconcurrency import Speech
import EditCore

extension Analysis {
    /// A kind of sound, and where it is heard.
    public struct Heard: Sendable, Hashable, Codable {
        /// In plain words: "speech", "music", "applause", "laughter", "dog bark".
        public let what: String
        public let start: Double
        public let end: Double
        /// 0…1
        public let confidence: Double
    }

    /// What is heard where: speech, music, applause, laughter, animals, machines. In order of time. Worked out on this Mac.
    public static func sounds(_ item: MediaItem, project: ID) throws -> [Heard] {
        // Longer stretches tell kinds of sounds apart better than short ones. In silence the guesses mean nothing.
        let (all, seconds) = try listen(item, project: project, window: 3, overlap: 0.5), level = try levels(item, project: project).db
        let rows = all.filter { r in let a = min(level.count, Int(r.time * 100)), b = min(level.count, a + 300); return (level[a..<b].max() ?? -100) > -55 }
        var kinds: [String: [(time: Double, value: Double)]] = [:]
        for r in rows { for (k, v) in r.kinds where k != "speech" { kinds[k, default: []].append((r.time, v)) } }
        var out = try speech(item, project: project).map { Heard(what: "speech", start: $0.lowerBound, end: $0.upperBound, confidence: 1) }
        for (kind, values) in kinds {
            for r in stretches(values, over: 0.7, under: 0.4, window: 3, step: 1.5, seconds: seconds) {
                out.append(Heard(what: kind.replacingOccurrences(of: "_", with: " "), start: r.range.lowerBound, end: r.range.upperBound, confidence: (r.value * 100).rounded() / 100))
            }
        }
        return out.sorted { ($0.start, $1.confidence, $0.what) < ($1.start, $0.confidence, $1.what) }
    }

    /// Where somebody talks, also over music or noise, as seconds into the file.
    public static func speech(_ item: MediaItem, project: ID) throws -> [ClosedRange<Double>] {
        let level = try levels(item, project: project), step = level.seconds > 900 ? 0.5 : 0.25
        let rows = try listen(item, project: project, window: 1, overlap: 1 - step).rows
        let found = stretches(rows.map { (time: $0.time, value: $0.kinds["speech"] ?? 0) }, over: 0.6, under: 0.35, window: 1, step: step, seconds: level.seconds)
        guard !found.isEmpty else { return [] }
        // The windows are a second long; where it is quiet around the words, the level tells exactly where these begin and end.
        let sorted = level.db.sorted(), room = sorted[sorted.count / 20], voice = sorted[sorted.count * 9 / 10], line = room + max(6, (voice - room) * 0.4), seconds = level.seconds
        func loud(_ t: Double) -> Bool { let i = Int(t * 100); return level.db.indices.contains(i) && level.db[i] > line }
        var out: [ClosedRange<Double>] = []
        for r in found.map(\.range) {
            var a = r.lowerBound, b = r.upperBound
            if let first = stride(from: max(0, a - 0.5), to: min(a + 0.7, b), by: 0.01).first(where: loud), !loud(max(0, a - 0.5)) { a = max(0, first - 0.05) }
            if let last = stride(from: min(seconds, b + 0.5), to: max(b - 0.7, a), by: -0.01).first(where: loud), !loud(min(seconds - 0.01, b + 0.5)) { b = min(seconds, last + 0.12) }
            if let l = out.last, a - l.upperBound < 0.4 { out[out.count - 1] = l.lowerBound...max(l.upperBound, b) } else if b - a > 0.25 { out.append(a...b) }
        }
        return out
    }

    /// Whether somebody talks in a file, going by three places in it. (In songs the words are sung.) A few sentences are enough: music and
    /// noise were never once taken for talk.
    public static func isSpoken(_ item: MediaItem, project: ID) -> Bool {
        if let known = item.spoken { return known }
        let long = item.duration > 75
        return (long ? [0, item.duration / 2 - 12, item.duration - 25] : [0]).contains { from in
            guard let rows = try? listen(item, project: project, window: 1.5, overlap: 0, from: from, most: long ? 24 : 75).rows else { return false }
            let talk = rows.filter { r in
                func sure(_ kinds: String...) -> Double { kinds.compactMap { r.kinds[$0] }.max() ?? 0 }
                return sure("speech", "whispering") > max(0.6, sure("music", "singing", "rapping"))
            }.count
            return talk > 3 || talk * 4 > rows.count
        }
    }

    /// Stretches where a value goes above one line and stays above a lower one.
    static func stretches(_ x: [(time: Double, value: Double)], over: Double, under: Double, window: Double, step: Double, seconds: Double) -> [(range: ClosedRange<Double>, value: Double)] {
        var out: [(range: ClosedRange<Double>, value: Double)] = [], i = 0
        while i < x.count {
            guard x[i].value >= under else { i += 1; continue }
            var k = i
            while k + 1 < x.count, x[k + 1].value >= under, x[k + 1].time < x[k].time + step * 1.5 { k += 1 }
            let top = x[i...k].map(\.value).max() ?? 0
            if top >= over {
                // Each window speaks for its middle, the first and the last one also for the ends of the file.
                let a = x[i].time < step / 2 ? 0 : x[i].time + (window - step) / 2, b = x[k].time + window + step > seconds ? seconds : x[k].time + (window + step) / 2
                if min(b, seconds) > a { out.append((a...min(b, seconds), top)) }
            }
            i = k + 1
        }
        return out
    }

    private final class Listener: NSObject, SNResultsObserving {
        private(set) var rows: [(time: Double, kinds: [String: Double])] = [], error: Error?
        func request(_ request: SNRequest, didProduce result: SNResult) {
            guard let r = result as? SNClassificationResult else { return }
            rows.append((r.timeRange.start.seconds, Dictionary(r.classifications.filter { $0.confidence > 0.2 }.map { ($0.identifier, $0.confidence) }) { a, _ in a }))
        }
        func request(_ request: SNRequest, didFailWithError e: Error) { error = e }
        func requestDidComplete(_ request: SNRequest) {}
    }

    private static func listen(_ item: MediaItem, project: ID, window: Double, overlap: Double, from: Double = 0, most: Double = .infinity) throws -> (rows: [(time: Double, kinds: [String: Double])], seconds: Double) {
        let rate = 16_000.0
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false) else { throw CommandError("The sound can't be analyzed.") }
        let request = try SNClassifySoundRequest(classifierIdentifier: .version1), seen = Listener(), analyzer = SNAudioStreamAnalyzer(format: format)
        request.windowDuration = CMTime(seconds: window, preferredTimescale: 16_000)
        request.overlapFactor = overlap
        try analyzer.add(request, withObserver: seen)
        var at: AVAudioFramePosition = 0
        try MediaReading.sound(item, project: project, rate: rate, from: from) { x in
            guard let from = x.baseAddress, let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(x.count)), let to = b.floatChannelData else { return true }
            to[0].update(from: from, count: x.count)
            b.frameLength = AVAudioFrameCount(x.count)
            analyzer.analyze(b, atAudioFramePosition: at)
            at += AVAudioFramePosition(x.count)
            return seen.error == nil && Double(at) < most * rate
        }
        analyzer.completeAnalysis()
        if let e = seen.error { throw CommandError("The sound of “\(item.name)” can't be analyzed: \(e.localizedDescription).") }
        return (seen.rows, Double(at) / rate)
    }
}

// MARK: Speech to text

extension Analysis {
    /// Whether what is said can be written down, and if not, why.
    public enum Transcription: Sendable, Equatable {
        case ready
        /// Nobody has been asked yet: `askToTranscribe` does.
        case notAsked
        case refused
        /// The language isn't on this Mac yet.
        case languageMissing(String)
        /// Nobody can write down this language.
        case languageUnknown(String)

        /// What to do about it, for people and agents. Nil when ready.
        public var advice: String? {
            switch self {
            case .ready: return nil
            case .notAsked: return "Speech recognition hasn't been allowed yet. In chimeraEDIT choose “Captions from Speech…” in the menu Clip › Sound once and click Allow; from then on agents can use it too. The sound stays on this Mac."
            case .refused: return "Speech recognition is turned off for chimeraEDIT. Turn it on in System Settings › Privacy & Security › Speech Recognition, then try again. The sound stays on this Mac."
            case .languageMissing(let l), .languageUnknown(let l): return l
            }
        }
    }

    /// Looks up whether transcribing works, without asking anybody anything. `language` as in "en-US" or "de"; nil for that of the system.
    public static func canTranscribe(_ language: String? = nil) -> Transcription {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: break
        case .notDetermined: return .notAsked
        default: return .refused
        }
        let locale = speechLocale(language)
        guard let l = locale, let r = SFSpeechRecognizer(locale: l) else {
            let some = Set(SFSpeechRecognizer.supportedLocales().map { $0.identifier.replacingOccurrences(of: "_", with: "-") }).sorted()
            return .languageUnknown("There is no speech recognition for “\(language ?? Locale.current.identifier)”. Give the language as one of: \(some.joined(separator: ", ")).")
        }
        guard r.supportsOnDeviceRecognition else {
            let name = Locale(identifier: "en").localizedString(forIdentifier: l.identifier) ?? l.identifier
            return .languageMissing("Speech recognition for \(name) isn't on this Mac yet. Turn on Dictation in System Settings › Keyboard and add the language there; macOS then downloads it. chimeraEDIT sends no sound to a server.")
        }
        return .ready
    }

    /// The languages speech recognition knows, by name. The app is in English, so their names are.
    public static let languages: [String] = Set(SFSpeechRecognizer.supportedLocales().map { $0.identifier.replacingOccurrences(of: "_", with: "-") }).sorted { languageName($0) < languageName($1) }

    /// "German (Germany)" for "de-DE"; "" is the language of this Mac.
    public static func languageName(_ id: String) -> String {
        let l = id.isEmpty ? speechLocale(nil)?.identifier ?? Locale.current.identifier : id
        return Locale(identifier: "en_US").localizedString(forIdentifier: l) ?? l
    }

    /// Shows the question of macOS whether speech may be recognized. Only for when a person asked for it in the app.
    public static func askToTranscribe(_ done: @escaping @Sendable (Bool) -> Void) {
        // Without its reason in the Info.plist macOS ends the program instead of asking.
        guard Bundle.main.object(forInfoDictionaryKey: "NSSpeechRecognitionUsageDescription") != nil else { done(false); return }
        SFSpeechRecognizer.requestAuthorization { done($0 == .authorized) }
    }

    /// Writes down what is said, as captions with the time of each word. Works on this Mac only: no sound leaves it, and nobody is asked for
    /// permission; without it this fails and says what to do. Takes a while: about a tenth of the length or more. Not for the main thread.
    public static func transcribe(_ item: MediaItem, project: ID, language: String? = nil) throws -> Captions {
        let can = canTranscribe(language)
        if let advice = can.advice { throw CommandError(advice) }
        guard let locale = speechLocale(language), let recognizer = SFSpeechRecognizer(locale: locale) else { throw CommandError("Speech recognition isn't available right now. Try again later.") }
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        recognizer.queue = queue
        let level = try levels(item, project: project)
        let sound = try MediaReading.sound(item, project: project, rate: 16_000)
        var words: [Captions.Word] = []
        for part in parts(level.db, level.seconds) {
            let a = min(sound.count, Int(part.lowerBound * 16_000)), b = min(sound.count, Int(part.upperBound * 16_000))
            guard b - a > 1600 else { continue }
            words += try recognize(Array(sound[a..<b]), recognizer).map { Captions.Word(start: $0.start + part.lowerBound, end: min($0.end + part.lowerBound, level.seconds), text: $0.text) }
        }
        return Captions(words: words)
    }

    private static func speechLocale(_ language: String?) -> Locale? {
        let all = SFSpeechRecognizer.supportedLocales(), wanted = (language ?? Locale.current.identifier).replacingOccurrences(of: "_", with: "-")
        func name(_ l: Locale) -> String { l.identifier.replacingOccurrences(of: "_", with: "-").lowercased() }
        if let l = all.first(where: { name($0) == wanted.lowercased() }) { return l }
        // "en" alone: the one of this Mac's region, or the most common.
        let short = String(wanted.lowercased().prefix { $0 != "-" }), same = all.filter { name($0).hasPrefix(short + "-") || name($0) == short }
        let region = Locale.current.region?.identifier.lowercased() ?? ""
        return same.first { name($0).hasSuffix("-" + region) } ?? same.first { name($0) == "en-us" || name($0) == short + "-" + short } ?? same.min { name($0) < name($1) }
    }

    /// Long sound in pieces the recognizer can take, cut where nobody speaks.
    static func parts(_ db: [Float], _ seconds: Double, longest: Double = 50) -> [ClosedRange<Double>] {
        var out: [ClosedRange<Double>] = [], from = 0.0
        while seconds - from > longest {
            // The quietest quarter of a second in the second half of what fits.
            let a = Int((from + longest / 2) * 100), b = min(db.count - 25, Int((from + longest) * 100) - 25)
            var best = Double(b) / 100, low = Float.infinity
            if a < b { for i in stride(from: a, to: b, by: 5) { let v = db[i..<i + 25].max() ?? 0; if v < low { low = v; best = Double(i) / 100 + 0.12 } } }
            let cut = max(from + 1, best)
            out.append(from...cut)
            from = cut
        }
        if seconds > from { out.append(from...seconds) }
        return out
    }

    /// Puts together what the recognizer says bit by bit: after a pause it begins anew, and what it said before is gone from its later answers.
    struct Transcript {
        private(set) var words: [Captions.Word] = []
        private var open: [Captions.Word] = []

        mutating func add(_ now: [Captions.Word], settled: Bool) {
            // Words without times are guesses that are still changing.
            let now = now.filter { $0.end > $0.start }
            guard let first = now.first else { if settled { keep(open); open = [] }; return }
            if let o = open.last, first.start >= o.end - 0.05 { keep(open) }
            open = now
            if settled { keep(open); open = [] }
        }

        private mutating func keep(_ new: [Captions.Word]) {
            guard let a = new.first?.start, let b = new.last?.end else { return }
            words.removeAll { $0.end > a + 0.01 && $0.start < b - 0.01 }
            words = (words + new).sorted { $0.start < $1.start }
        }

        mutating func finish() -> [Captions.Word] { keep(open); open = []; return words }
    }

    private final class Answer: @unchecked Sendable {
        let lock = NSLock(), done = DispatchSemaphore(value: 0)
        var text = Transcript(), error: Error?, last = Date()
    }

    private static func recognize(_ sound: [Float], _ recognizer: SFSpeechRecognizer) throws -> [Captions.Word] {
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false), let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(sound.count)), let to = b.floatChannelData else { return [] }
        sound.withUnsafeBufferPointer { if let p = $0.baseAddress { to[0].update(from: p, count: sound.count) } }
        b.frameLength = AVAudioFrameCount(sound.count)
        let request = SFSpeechAudioBufferRecognitionRequest(), answer = Answer()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        request.addsPunctuation = true
        let task = recognizer.recognitionTask(with: request) { result, error in
            answer.lock.lock()
            defer { answer.lock.unlock() }
            answer.last = Date()
            if let r = result {
                let words = r.bestTranscription.segments.map { Captions.Word(start: $0.timestamp, end: $0.timestamp + $0.duration, text: $0.substring) }
                answer.text.add(words, settled: r.isFinal || r.speechRecognitionMetadata != nil)
                if r.isFinal { answer.done.signal() }
            }
            if let e = error { answer.error = e; answer.done.signal() }
        }
        request.append(b)
        request.endAudio()
        // It answers bit by bit; a minute without a word means it is stuck.
        while answer.done.wait(timeout: .now() + 5) == .timedOut {
            answer.lock.lock(); let quiet = Date().timeIntervalSince(answer.last); answer.lock.unlock()
            if quiet > 60 { task.cancel(); throw CommandError("Speech recognition doesn't answer. Try again; if it stays like this, turn Dictation off and on in System Settings › Keyboard.") }
        }
        answer.lock.lock()
        defer { answer.lock.unlock() }
        let words = answer.text.finish()
        // Nothing said is no error.
        if let e = answer.error as NSError?, words.isEmpty, ![1110, 203].contains(e.code) { throw CommandError("Speech recognition failed: \(e.localizedDescription)") }
        return words
    }
}
