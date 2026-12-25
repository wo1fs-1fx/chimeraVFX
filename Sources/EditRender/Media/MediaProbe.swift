import AVFoundation
import EditCore
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Finds out what a file is.
public enum MediaProbe {
    /// Kinds of file that can be imported.
    public static let extensions: Set<String> = videos.union(images).union(sounds)
    /// Kinds that macOS can't open. `convert` makes copies of them that can be imported.
    public static let convertible: Set<String> = ["mkv", "webm", "flv", "f4v", "wmv", "asf", "ogv", "divx", "mxf", "rm", "rmvb", "wma", "vob"]

    /// What the ending of a name says about a file.
    public static func kind(ending: String) -> MediaKind? {
        let e = ending.lowercased()
        return videos.contains(e) || convertible.contains(e) && e != "wma" ? .video : images.contains(e) ? .image : sounds.contains(e) || e == "wma" ? .audio : nil
    }

    static let videos: Set<String> = ["mov", "qt", "mp4", "m4v", "mpg", "mpeg", "m2v", "ts", "mts", "m2ts", "3gp", "3g2", "dv", "avi"]
    static let images: Set<String> = ["jpg", "jpeg", "png", "apng", "heic", "heif", "hif", "heics", "avif", "webp", "gif", "tif", "tiff", "bmp", "psd", "jp2", "jxl", "exr", "tga", "ico", "svg",
                                      "dng", "cr2", "cr3", "crw", "nef", "nrw", "arw", "srf", "sr2", "raf", "orf", "rw2", "pef", "srw", "dcr", "mrw", "iiq", "3fr", "fff", "erf", "rwl", "mos"]
    static let sounds: Set<String> = {
        var s: Set<String> = ["wav", "wave", "bwf", "w64", "aif", "aiff", "aifc", "mp3", "m4a", "m4b", "m4r", "aac", "caf", "flac", "ac3", "eac3", "amr", "au", "mp2"]
        // Newer versions of macOS play Ogg.
        if AVURLAsset.audiovisualTypes().contains(where: { $0.rawValue == "org.xiph.ogg-audio" }) { s.formUnion(["ogg", "oga", "opus"]) }
        return s
    }()

    // MARK: Looking at a file

    /// Kind, size, length, frame rate and so on. The id is left empty for the caller to fill in. Throws a message people understand.
    public static func inspect(_ url: URL) throws -> MediaItem {
        do { return try look(at: url) } catch let e as Foreign { throw CommandError(e.message) }
    }

    /// What was found out about a file, for a copy of it. Nothing has to be found out twice: while the video hardware is stuck that takes seconds.
    public static func copy(_ url: URL, of item: MediaItem) throws -> MediaItem {
        let url = URL(fileURLWithPath: url.path).standardized
        // (Something may still have been writing it.)
        guard let bytes = item.bytes, try checkAccess(url) == bytes else { return try inspect(url) }
        var m = MediaItem(id: "", name: url.deletingPathExtension().lastPathComponent, kind: item.kind, path: url.path, duration: item.duration,
                          width: item.width, height: item.height, fps: item.fps, hasAudio: item.hasAudio)
        (m.hdr, m.codec, m.bytes, m.bookmark) = (item.hdr, item.codec, bytes, try? url.bookmarkData())
        return m
    }

    /// True when macOS can't open a file that ffmpeg can turn into one it can: the moment to offer `convert`, if there is a `converter`.
    public static func needsConversion(_ url: URL) -> Bool {
        do { _ = try look(at: url); return false } catch { return error is Foreign }
    }

    /// Fine, but not for macOS.
    private struct Foreign: Error { let message: String }

    private static func look(at url: URL) throws -> MediaItem {
        guard url.isFileURL else { throw CommandError("\(url.absoluteString) is not on this Mac. Download it first, then import the file.") }
        let url = URL(fileURLWithPath: url.path).standardized
        let bytes = try checkAccess(url)
        var item = MediaItem(id: "", name: url.deletingPathExtension().lastPathComponent, kind: .video, path: url.path)
        item.bytes = bytes
        item.bookmark = try? url.bookmarkData()

        if let image = ImageFile(url) {
            guard image.isWhole else { throw CommandError("\(quoted(url)) is damaged or incomplete: the picture can't be read. Export or copy it again.") }
            item.width = image.width
            item.height = image.height
            item.codec = imageName(image.type)
            if image.isAnimated {
                let t = image.table
                item.duration = tidy(t.end)
                item.fps = rate(t)
            } else { item.kind = .image }
            return item
        }

        if case .footage(let footage)? = OpenFiles.shared.open(item, project: "", fresh: true), let file = footage.file {
            if file.isProtected { throw CommandError("\(quoted(url)) is copy-protected, so it can't be edited.") }
            let codec = videoName(file)
            // Some files say they can be decoded and can't: only a try tells. When it just takes long, or the file changes meanwhile, it isn't to blame.
            // (Longer than `silence`: with stuck video hardware the next ones, and whoever wants to see this one, then do without it at once.)
            guard footage.frame(at: 0, viewer: "import", patience: 6, single: true) != nil || !footage.isHopeless || footage.isClosed else { throw foreign(url, "macOS can't decode the \(codec) in \(quoted(url))") }
            let sounds = playable(file.asset)
            let soundEnd = sounds.compactMap { ($0.now("timeRange") as NSValue?)?.timeRangeValue.end.seconds }.filter(\.isFinite).max() ?? 0
            // Sound often ends a little after the last picture; only a real difference counts.
            item.duration = tidy(soundEnd > file.table.end + 0.25 && !file.table.isCut ? soundEnd : file.table.end)
            item.width = file.shownWidth
            item.height = file.shownHeight
            item.fps = rate(file.table)
            item.hasAudio = !sounds.isEmpty
            item.hdr = file.colors.map { $0.transfer.isHDR } ?? false
            item.codec = codec
            return item
        }

        let asset = AVAsset.opened(url)
        // Television in HEVC: macOS only hears it.
        if head(url, 1) == [0x47], ["ts", "mts", "m2ts"].contains(url.pathExtension.lowercased()) { throw foreign(url, "macOS can't decode the picture in \(quoted(url))") }
        if let track = playable(asset).first, let length = (asset.now("duration") as NSValue?)?.timeValue.seconds, length.isFinite, length > 0 {
            item.kind = .audio
            item.duration = tidy(there(track, bytes) ?? length)
            item.hasAudio = true
            item.codec = soundName(track)
            return item
        }

        let tracks: [AVAssetTrack] = asset.now("tracks") ?? [], ext = url.pathExtension.lowercased()
        if let kind = foreignKind(url) { throw foreign(url, "\(quoted(url)) is \(kind), which macOS can't open") }
        if tracks.contains(where: { $0.mediaType == .video || $0.mediaType == .audio }) { throw foreign(url, "macOS can't decode what is in \(quoted(url))") }
        if extensions.contains(ext) || convertible.contains(ext) {
            // A download that failed often leaves a page with an apology.
            let text = String(bytes: head(url, 1024), encoding: .utf8)?.lowercased(), isText = text.map { !$0.contains("\0") } ?? false
            if isText, text?.contains("<html") == true { throw CommandError("\(quoted(url)) is a web page, although its name ends in .\(ext): the download didn't work. Download it again.") }
            if isText, ext != "svg" { throw CommandError("\(quoted(url)) is a text file, although its name ends in .\(ext).") }
            throw CommandError("\(quoted(url)) can't be read: it is damaged, incomplete, or not really a .\(ext) file. Export or copy it again.")
        }
        if ["eps", "ps"].contains(ext) { throw CommandError("\(quoted(url)) is a PostScript drawing, which macOS can't open. Save it as SVG, PDF or PNG, then import that.") }
        throw CommandError("\(quoted(url)) is not a video, picture or sound file.")
    }

    /// What is wrong with a file that can be used all the same, in words for people. Nothing, almost always.
    public static func flaw(_ item: MediaItem, project: ID) -> String? {
        guard let url = Places.file(item, project: project) else { return nil }
        func cut(_ end: Double) -> String { "\(quoted(url)) is cut off: only its first \(String(format: end < 10 ? "%.1f" : "%.0f", end)) seconds are there. Download or copy it again to get the rest." }
        if item.kind == .audio { return playable(.opened(url)).first.flatMap { there($0, item.bytes ?? .max) }.map(cut) }
        if case .footage(let f)? = OpenFiles.shared.open(item, project: project), let file = f.file { return file.table.isCut ? cut(file.table.end) : nil }
        return ImageFile.isCut(url) ? "\(quoted(url)) is cut off: a part of the picture is missing. Download or copy it again." : nil
    }

    /// How many seconds of a sound are there, when its file says that there are more. nil: all of it, or the file doesn't tell.
    private static func there(_ track: AVAssetTrack, _ size: Int) -> Double? {
        func isGone(_ c: AVSampleCursor) -> Bool { let p = c.currentSampleStorageRange; return p.offset > 0 && p.offset + p.length > Int64(size) }
        guard let last = track.makeSampleCursorAtLastSampleInDecodeOrder(), isGone(last) else { return nil }
        // What comes first is stored first.
        var a = 0.0, b = last.presentationTimeStamp.seconds
        while b - a > 0.02 {
            guard let c = track.makeSampleCursor(presentationTimeStamp: CMTime(seconds: (a + b) / 2, preferredTimescale: 48_000)) else { return nil }
            if isGone(c) { b = (a + b) / 2 } else { a = (a + b) / 2 }
        }
        return a > 0.1 ? a : nil
    }

    /// A file for a player of the system. nil for pictures that move, like GIFs: it doesn't know them.
    public static func film(_ item: MediaItem, project: ID) -> AVPlayerItem? {
        guard let url = Places.file(item, project: project), ImageFile(url) == nil else { return nil }
        return AVPlayerItem(asset: .opened(url))
    }

    private static func tidy(_ v: Double) -> Double { (v * 1e6).rounded() / 1e6 }
    /// 29.97 rather than 29.97002997: projects know which one is meant.
    private static func rate(_ t: FrameTable) -> Double { (t.rate * 1000).rounded() / 1000 }
    static func quoted(_ url: URL) -> String { "“\(url.lastPathComponent)”" }

    private static func playable(_ asset: AVAsset) -> [AVAssetTrack] {
        let tracks: [AVAssetTrack] = asset.now("tracks") ?? []
        return tracks.filter { $0.mediaType == .audio && ($0.now("decodable") ?? true) }
    }

    /// Makes sure that there is a file and that it may be read. Returns its size.
    private static func checkAccess(_ url: URL) throws -> Int {
        let name = quoted(url)
        func refused(_ code: Int32) -> CommandError {
            if code == EPERM {
                return CommandError("macOS doesn't allow reading \(name) (Operation not permitted). Allow it in System Settings ▸ Privacy & Security ▸ Files and Folders, for chimeraEDIT or for the Terminal when working from there, and try again.")
            }
            if code == EACCES { return CommandError("Your account may not read \(name). Change that in Finder: File ▸ Get Info ▸ Sharing & Permissions.") }
            return CommandError("\(name) can't be read: \(String(cString: strerror(code))).")
        }
        var s = stat()
        guard stat(url.path, &s) == 0 else {
            if errno == ENOENT || errno == ENOTDIR { throw CommandError("There is no file at \(url.path). It may have been moved or renamed.") }
            throw refused(errno)
        }
        guard s.st_mode & S_IFMT != S_IFDIR else { throw CommandError("\(name) is a folder. Import the files in it instead.") }
        guard s.st_mode & S_IFMT == S_IFREG else { throw CommandError("\(name) is not a file.") }
        guard s.st_size > 0 else { throw CommandError("\(name) is empty (0 bytes). It may still be copying, or the export failed.") }
        // Reading it would wait for the whole download.
        guard s.st_flags & UInt32(SF_DATALESS) == 0 else { throw CommandError("\(name) is only in iCloud. Download it first: right-click it in Finder and choose Download Now.") }
        let f = Darwin.open(url.path, O_RDONLY)
        guard f >= 0 else { throw refused(errno) }
        defer { Darwin.close(f) }
        var first: UInt8 = 0
        guard Darwin.read(f, &first, 1) == 1 else { throw refused(errno) }
        return Int(s.st_size)
    }

    // MARK: Folders

    /// What cameras and phones write beside a picture or a video: a tiny picture of it, a small copy, how it was edited.
    public static let sidecars: Set<String> = ["thm", "lrv", "lrf", "aae", "xmp", "xml"]

    /// The files themselves, and for folders the media files in them, sorted the way Finder sorts names.
    /// - Parameter depth: how many folders deep to look.
    public static func expand(_ urls: [URL], depth: Int = 5) -> [URL] {
        var seen = Set<String>()
        return urls.flatMap { isFolder($0) ? contents($0, depth) : [$0] }.filter { seen.insert($0.standardizedFileURL.path).inserted }
    }

    private static func isFolder(_ url: URL) -> Bool { var d: ObjCBool = false; return FileManager.default.fileExists(atPath: url.path, isDirectory: &d) && d.boolValue }

    private static func contents(_ folder: URL, _ depth: Int) -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.flatMap { name -> [URL] in
            let u = folder.appendingPathComponent(name), v = try? u.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .isHiddenKey]), ext = u.pathExtension.lowercased()
            if name.hasPrefix(".") || v?.isHidden == true { return [] }
            if v?.isDirectory == true {
                // Some cameras put a small picture and a small copy of every video into folders beside it.
                if ["THMBNL", "SUB"].contains(name.uppercased()), folder.lastPathComponent.uppercased().hasSuffix("ROOT") { return [] }
                // Cameras keep their files in a package that looks like one file in Finder.
                let skip = v?.isPackage == true && !["avchd", "bdmv"].contains(ext) && !["AVCHD", "BDMV"].contains(u.lastPathComponent)
                return depth > 0 && !skip ? contents(u, depth - 1) : []
            }
            guard extensions.contains(ext) || convertible.contains(ext) else { return [] }
            // Program code uses this ending too.
            return ext == "ts" && head(u, 1) != [0x47] ? [] : [u]
        }
    }

    static func head(_ url: URL, _ count: Int) -> [UInt8] {
        guard let f = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? f.close() }
        return [UInt8]((try? f.read(upToCount: count)) ?? Data())
    }

    // MARK: What it can't open

    /// The kind of a file that macOS has no reader for, by its first bytes.
    private static func foreignKind(_ url: URL) -> String? {
        let h = head(url, 64), ext = url.pathExtension.lowercased()
        func at(_ i: Int, _ s: String) -> Bool { h.count >= i + s.utf8.count && Array(h[i..<i + s.utf8.count]) == Array(s.utf8) }
        if h.starts(with: [0x1A, 0x45, 0xDF, 0xA3]) { return ext == "webm" || at(24, "webm") || at(31, "webm") ? "a WebM file" : "an MKV (Matroska) file" }
        if at(0, "RIFF"), at(8, "AVI ") { return "an old AVI file" }
        if h.starts(with: [0x30, 0x26, 0xB2, 0x75]) { return "a Windows Media file" }
        if at(0, "FLV") { return "a Flash video" }
        if at(0, "OggS") { return "an Ogg file" }
        if h.starts(with: [0x06, 0x0E, 0x2B, 0x34]) { return "an MXF file" }
        if at(0, ".RMF") { return "a RealMedia file" }
        return nil
    }

    private static func foreign(_ url: URL, _ why: String) -> Foreign {
        let ext = url.pathExtension.lowercased(), isSound = ext == "wma" || sounds.contains(ext)
        let new = url.deletingPathExtension().path + (["mp4", "m4a"].contains(ext) ? " converted" : "") + (isSound ? ".m4a" : ".mp4")
        return Foreign(message: "\(why). Convert it first, for example: ffmpeg -i \(shell(url.path)) \(isSound ? "-c:a aac -b:a 256k" : "-c:v h264_videotoolbox -b:v 20M") \(shell(new))")
    }

    static func shell(_ path: String) -> String { "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    // MARK: Names

    private static func videoName(_ file: VideoFile) -> String {
        let known: [CMVideoCodecType: String] = [
            kCMVideoCodecType_H264: "H.264", kCMVideoCodecType_HEVC: file.hasAlpha ? "HEVC with alpha" : "HEVC", kCMVideoCodecType_HEVCWithAlpha: "HEVC with alpha", kCMVideoCodecType_DolbyVisionHEVC: "Dolby Vision",
            kCMVideoCodecType_AV1: "AV1", kCMVideoCodecType_VP9: "VP9",
            kCMVideoCodecType_AppleProRes422: "ProRes 422", kCMVideoCodecType_AppleProRes422HQ: "ProRes 422 HQ", kCMVideoCodecType_AppleProRes422LT: "ProRes 422 LT", kCMVideoCodecType_AppleProRes422Proxy: "ProRes 422 Proxy",
            kCMVideoCodecType_AppleProRes4444: "ProRes 4444", kCMVideoCodecType_AppleProRes4444XQ: "ProRes 4444 XQ", kCMVideoCodecType_AppleProResRAW: "ProRes RAW", kCMVideoCodecType_AppleProResRAWHQ: "ProRes RAW HQ",
            kCMVideoCodecType_JPEG: "Motion JPEG", kCMVideoCodecType_JPEG_OpenDML: "Motion JPEG", kCMVideoCodecType_MPEG4Video: "MPEG-4", kCMVideoCodecType_MPEG2Video: "MPEG-2", kCMVideoCodecType_MPEG1Video: "MPEG-1", kCMVideoCodecType_H263: "H.263",
            kCMVideoCodecType_Animation: "QuickTime Animation", kCMVideoCodecType_Cinepak: "Cinepak",
        ]
        if let n = known[file.codec] { return n }
        if file.isPlain { return "uncompressed video" }
        let text = fourCC(file.codec).uppercased().trimmingCharacters(in: .whitespaces)
        let others = ["AVC3": "H.264", "H264": "H.264", "X264": "H.264", "HEV1": "HEVC", "AVDH": "DNxHR", "AVDN": "DNxHD", "PNG": "PNG video", "RLE": "QuickTime Animation", "XVID": "Xvid", "DIVX": "DivX", "DX50": "DivX", "FMP4": "MPEG-4",
                      "CFHD": "CineForm", "HAP1": "Hap", "HAPY": "Hap Q", "HAP5": "Hap Alpha", "VP08": "VP8", "WMV3": "Windows Media Video", "MJP2": "Motion JPEG 2000"]
        return others[text] ?? (text.hasPrefix("DV") || text.hasPrefix("DH") ? "DV" : "video of the kind “\(text)”")
    }

    private static func soundName(_ track: AVAssetTrack) -> String? {
        let formats: [CMFormatDescription] = track.now("formatDescriptions") ?? []
        guard let f = formats.first else { return nil }
        let id = CMFormatDescriptionGetMediaSubType(f)
        let known: [AudioFormatID: String] = [kAudioFormatLinearPCM: "uncompressed sound", kAudioFormatMPEG4AAC: "AAC", kAudioFormatMPEG4AAC_HE: "AAC", kAudioFormatMPEG4AAC_HE_V2: "AAC", kAudioFormatMPEGLayer3: "MP3", kAudioFormatMPEGLayer2: "MP2",
                                              kAudioFormatAppleLossless: "Apple Lossless", kAudioFormatFLAC: "FLAC", kAudioFormatOpus: "Opus", kAudioFormatAC3: "Dolby Digital", kAudioFormatEnhancedAC3: "Dolby Digital Plus", kAudioFormatAMR: "AMR", kAudioFormatAppleIMA4: "IMA 4:1", kAudioFormatULaw: "µ-law", kAudioFormatALaw: "A-law"]
        return known[id] ?? (fourCC(id) == "vorb" ? "Vorbis" : fourCC(id).trimmingCharacters(in: .whitespaces))
    }

    private static func imageName(_ type: String) -> String {
        let known = ["public.jpeg": "JPEG", "public.png": "PNG", "public.heic": "HEIC", "public.heif": "HEIF", "public.heics": "HEIC sequence", "public.avif": "AVIF", "public.tiff": "TIFF", "org.webmproject.webp": "WebP", "com.compuserve.gif": "GIF", "com.microsoft.bmp": "BMP",
                     "public.svg-image": "SVG", "com.adobe.pdf": "PDF", "com.adobe.photoshop-image": "Photoshop", "public.jpeg-2000": "JPEG 2000", "public.jpeg-xl": "JPEG XL", "com.ilm.openexr-image": "OpenEXR", "com.truevision.tga-image": "TGA", "com.microsoft.ico": "icon"]
        if let n = known[type] { return n }
        return UTType(type)?.conforms(to: .rawImage) == true ? "camera raw" : UTType(type)?.localizedDescription ?? type
    }

    private static func fourCC(_ v: FourCharCode) -> String { String(decoding: [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: v >> $0) }.map { $0 >= 32 && $0 < 127 ? $0 : 63 }, as: UTF8.self) }
}
