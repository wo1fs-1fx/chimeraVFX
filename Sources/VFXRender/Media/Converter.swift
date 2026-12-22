import Foundation
import os
import VFXCore

extension MediaProbe {
    /// ffmpeg, if it is installed.
    public static let converter: URL? = {
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        let folders = ["/opt/homebrew/bin", "/usr/local/bin", "/opt/local/bin"] + path.split(separator: ":").map(String.init)
        return folders.lazy.map { URL(fileURLWithPath: $0).appendingPathComponent("ffmpeg") }.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }()

    /// Makes a copy that can be edited, of a file macOS can't open, with ffmpeg. Only when somebody asks for it: it can take minutes, so
    /// not on the main thread. What is fine already is kept as it is; the rest becomes H.264, HEVC (more than 8 bits) or ProRes 4444 (see-through).
    /// - Parameters:
    ///   - target: the new file (.mp4 or .mov), or a folder to put it in. ProRes is always a .mov.
    ///   - progress: gets 0…1 a few times a second. Return false to stop.
    /// - Returns: the file it wrote.
    @discardableResult
    public static func convert(_ url: URL, to target: URL, progress: (Double) -> Bool = { _ in true }) throws -> URL {
        guard let ffmpeg = converter else { throw CommandError("ffmpeg isn't installed. Install it with Homebrew (brew install ffmpeg), or convert \(quoted(url)) to MP4 or MOV with another program.") }
        guard FileManager.default.isReadableFile(atPath: url.path) else { throw CommandError("There is no readable file at \(url.path).") }
        let about = try Streams(url, ffmpeg)
        guard about.video != nil || !about.sounds.isEmpty else { throw CommandError("There is neither picture nor sound in \(quoted(url)).") }
        let out = try place(for: url, at: target, ending: about.video == nil ? "m4a" : about.needsMOV ? "mov" : "mp4")
        // In a folder of its own until it is complete, so that nobody takes half a file for the whole one.
        Workshop.sweep(out.deletingLastPathComponent())
        let workshop = try Workshop(for: out), part = workshop.url.appendingPathComponent(out.lastPathComponent)
        defer { workshop.remove() }

        // The video hardware is quick, but other programs may be using it. ffmpeg mustn't choose by itself: it asks once for the head of the file and
        // once for the pictures, and with two different answers they don't fit together.
        var problem: String?
        for isSafe in [false, true] {
            problem = try run(ffmpeg, about.input + ["-i", url.path] + about.output(isSafe), part, workshop, about.duration, url, progress)
            if problem?.contains("videotoolbox") != true { break }
        }
        if let problem { throw CommandError("\(quoted(url)) couldn't be converted. ffmpeg says: \(problem.split(separator: "\n").suffix(3).joined(separator: " "))") }
        do { try FileManager.default.moveItem(at: part, to: out) } catch { throw CommandError("The converted file couldn't be saved at \(out.path): \(error.localizedDescription)") }
        _ = progress(1)
        return out
    }

    /// Runs ffmpeg once. Returns what it says when it didn't work.
    private static func run(_ ffmpeg: URL, _ how: [String], _ part: URL, _ workshop: Workshop, _ duration: Double, _ url: URL, _ progress: (Double) -> Bool) throws -> String? {
        let p = Process(), report = Pipe(), errors = Pipe()
        p.executableURL = ffmpeg
        // Files only: a playlist must not make it fetch something from the network.
        p.arguments = ["-nostdin", "-v", "error", "-protocol_whitelist", "file,pipe"] + how + ["-map_metadata", "0", "-progress", "pipe:1", "-nostats", "-y", part.path]
        p.standardOutput = report
        p.standardError = errors
        p.standardInput = FileHandle.nullDevice
        p.qualityOfService = .userInitiated
        let said = OSAllocatedUnfairLock(initialState: "")
        errors.fileHandleForReading.readabilityHandler = { h in
            let text = String(decoding: h.availableData, as: UTF8.self)
            if text.isEmpty { h.readabilityHandler = nil } else { said.withLock { $0 = String(($0 + text).suffix(2000)) } }
        }
        do { try p.run() } catch { throw CommandError("ffmpeg didn't start: \(error.localizedDescription)") }
        workshop.uses(p)

        var stopped = !progress(0), rest = ""
        if stopped { p.terminate() }
        while true {
            let data = report.fileHandleForReading.availableData
            if data.isEmpty { break }
            rest += String(decoding: data, as: UTF8.self)
            while let end = rest.firstIndex(of: "\n") {
                let line = rest[..<end]
                rest = String(rest[rest.index(after: end)...])
                guard !stopped, line.hasPrefix("out_time_us="), let t = Double(line.dropFirst(12)), duration > 0 else { continue }
                if !progress((t / 1e6 / duration).clamped(0, 0.99)) { stopped = true; p.terminate() }
            }
        }
        p.waitUntilExit()
        if stopped { throw CommandError("Converting \(quoted(url)) was stopped.") }
        if p.terminationStatus == 0, let size = try? part.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0 { return nil }
        let words = said.withLock { $0 }
        return words.isEmpty ? "error \(p.terminationStatus)" : words
    }

    /// Where to write: never over something that is there.
    private static func place(for url: URL, at target: URL, ending: String) throws -> URL {
        let fm = FileManager.default
        var isFolder: ObjCBool = false
        if fm.fileExists(atPath: target.path, isDirectory: &isFolder), isFolder.boolValue {
            let name = url.deletingPathExtension().lastPathComponent
            for n in 1..<1000 {
                let u = target.appendingPathComponent(n == 1 ? "\(name).\(ending)" : "\(name) \(n).\(ending)")
                if !fm.fileExists(atPath: u.path) { return u }
            }
        }
        let wanted = target.pathExtension.lowercased() == "mov" ? "mov" : ending
        let out = target.deletingPathExtension().appendingPathExtension(wanted)
        guard !fm.fileExists(atPath: out.path) else { throw CommandError("There is already a file at \(out.path). Choose another name.") }
        guard fm.isWritableFile(atPath: out.deletingLastPathComponent().path) else { throw CommandError("The folder \(out.deletingLastPathComponent().path) doesn't exist or can't be written to.") }
        return out
    }

    /// What is in a file, and what ffmpeg has to do with it.
    private struct Streams {
        struct Video { var codec = "", pixels = "", width = 0, height = 0, fps = 30.0, isTransparent = false, isInterlaced = false }
        var video: Video?
        var sounds: [(codec: String, channels: Int)] = []
        var duration = 0.0
        /// How many seconds the first picture comes after the start of the file. Sound that begins a hair earlier makes that.
        var delay = 0.0
        /// AVI doesn't tell when pictures are shown, only in which order they are stored: decoding sorts that out, copying doesn't.
        var isAVI = false

        init(_ url: URL, _ ffmpeg: URL) throws {
            let p = Process(), pipe = Pipe()
            p.executableURL = ffmpeg.deletingLastPathComponent().appendingPathComponent("ffprobe")
            p.arguments = ["-v", "error", "-protocol_whitelist", "file,pipe", "-show_entries", "format=duration,format_name,start_time:stream=start_time,codec_type,codec_name,pix_fmt,width,height,channels,avg_frame_rate,field_order:stream_tags=alpha_mode:stream_disposition=attached_pic", "-of", "json", url.path]
            p.standardOutput = pipe
            p.standardError = FileHandle.nullDevice
            p.standardInput = FileHandle.nullDevice
            do { try p.run() } catch { throw CommandError("ffprobe, which belongs to ffmpeg, didn't start: \(error.localizedDescription)") }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            guard let all = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let streams = all["streams"] as? [[String: Any]] else { throw CommandError("ffmpeg can't read \(quoted(url)) either: it is damaged, or not a video or sound file.") }
            let format = all["format"] as? [String: Any]
            duration = Double(format?["duration"] as? String ?? "") ?? 0
            isAVI = format?["format_name"] as? String == "avi"
            for s in streams {
                let codec = s["codec_name"] as? String ?? ""
                let isCover = (s["disposition"] as? [String: Any])?["attached_pic"] as? Int == 1
                if s["codec_type"] as? String == "video", video == nil, !isCover {
                    var v = Video(codec: codec, pixels: s["pix_fmt"] as? String ?? "", width: s["width"] as? Int ?? 0, height: s["height"] as? Int ?? 0)
                    let rate = (s["avg_frame_rate"] as? String ?? "").split(separator: "/").compactMap { Double($0) }
                    if rate.count == 2, rate[1] > 0, rate[0] > 0 { v.fps = rate[0] / rate[1] }
                    v.isTransparent = (s["tags"] as? [String: Any]).map { ($0["alpha_mode"] ?? $0["ALPHA_MODE"]) as? String == "1" } ?? false
                        || ["yuva", "rgba", "argb", "bgra", "abgr", "gbrap", "ya8", "ya16", "pal8"].contains { v.pixels.hasPrefix($0) }
                    v.isInterlaced = ["tt", "bb", "tb", "bt"].contains(s["field_order"] as? String ?? "")
                    video = v
                    delay = (Double(s["start_time"] as? String ?? "") ?? 0) - (Double(format?["start_time"] as? String ?? "") ?? 0)
                } else if s["codec_type"] as? String == "audio" { sounds.append((codec, s["channels"] as? Int ?? 2)) }
            }
        }

        /// What macOS decodes well can stay as it is.
        private var keepsVideo: Bool {
            guard let v = video, !isAVI else { return false }
            return switch v.codec {
            case "h264": ["yuv420p", "yuvj420p", "yuv420p10le"].contains(v.pixels)
            case "hevc": ["yuv420p", "yuvj420p", "yuv420p10le"].contains(v.pixels)
            case "prores": true
            default: false
            }
        }
        private var isDeep: Bool { ["10le", "10be", "12le", "12be", "16le", "16be", "p010", "p016", "p210"].contains { video?.pixels.contains($0) == true } }
        var needsMOV: Bool { video?.codec == "prores" || (video?.isTransparent == true && !keepsVideo) }

        var input: [String] {
            // The copy begins with its first picture. Otherwise all of them would lie beside the beat.
            var a = delay > 0 && delay < 0.1 ? ["-itsoffset", String(format: "%.6f", -delay)] : []
            // ffmpeg's own VP8 and VP9 decoders ignore transparency.
            if let v = video, v.isTransparent, let better = ["vp8": "libvpx", "vp9": "libvpx-vp9"][v.codec] { a += ["-c:v", better] }
            return a
        }

        /// - Parameter isSafe: without the video hardware.
        func output(_ isSafe: Bool) -> [String] {
            var a: [String] = []
            if let v = video {
                a += ["-map", "0:v:0"]
                // About what a good camera uses for this many pixels, and a full picture twice a second, so that jumping around stays quick.
                let megapixels = Double(v.width * v.height) / 1e6 * min(v.fps, 60)
                let rate = Int((megapixels * 0.32).clamped(6, 150)), group = Int((v.fps / 2).clamped(1, 60).rounded())
                let common = ["-b:v", "\(rate)M", "-g", "\(group)", "-require_sw", isSafe ? "1" : "0"]
                if keepsVideo {
                    a += ["-c:v", "copy"]
                    if v.codec == "hevc" { a += ["-tag:v", "hvc1"] }
                } else {
                    var scale = v.isTransparent ? "scale=iw:ih" : "scale=trunc(iw/2)*2:trunc(ih/2)*2"
                    // Left alone, ffmpeg turns RGB into the YCbCr of old television and doesn't say so.
                    if ["rgb", "bgr", "gbr", "argb", "abgr", "pal8", "0rgb", "0bgr"].contains(where: { v.pixels.hasPrefix($0) }) {
                        scale += ":out_color_matrix=bt709:out_range=tv,setparams=colorspace=bt709:color_primaries=bt709:color_trc=bt709:range=tv"
                    }
                    a += ["-vf", v.isInterlaced && !v.isTransparent ? "bwdif=mode=send_frame:deint=interlaced," + scale : scale]
                    if v.isTransparent {
                        a += ["-c:v", "prores_ks", "-profile:v", "4444", "-pix_fmt", "yuva444p10le", "-vendor", "apl0"]
                    } else {
                        a += isDeep ? ["-c:v", "hevc_videotoolbox", "-profile:v", "main10", "-pix_fmt", "p010le", "-tag:v", "hvc1"] : ["-c:v", "h264_videotoolbox", "-profile:v", "high", "-pix_fmt", "yuv420p"]
                        a += common
                    }
                }
            }
            if sounds.count > 1, sounds[0].channels == 1, sounds[1].channels == 1 {
                // Cameras record left and right as two tracks.
                a += ["-filter_complex", "[0:a:0][0:a:1]join=inputs=2:channel_layout=stereo[a]", "-map", "[a]", "-c:a", "aac", "-b:a", "256k"]
            } else if let s = sounds.first {
                a += ["-map", "0:a:0", "-c:a"]
                // Only in these arrangements can macOS play AAC with more than two channels.
                a += s.codec == "aac" ? ["copy"] : ["aac", "-b:a", s.channels > 2 ? "512k" : "256k", "-af", "aformat=channel_layouts=mono|stereo|5.1|7.1"]
            }
            return a
        }
    }
}
