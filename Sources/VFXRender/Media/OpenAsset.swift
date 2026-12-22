import AVFoundation

extension AVAsset {
    /// Opens a media file for what it is. macOS goes by the ending of its name and by a mark for the codec. Both can be wrong in files that are
    /// fine otherwise: films from chats and downloads, an M4A that calls itself MP3, HEVC as ffmpeg and many sites write it.
    static func opened(_ url: URL) -> AVAsset {
        let exact = [AVURLAssetPreferPreciseDurationAndTimingKey: true] as [String: Any], asset = AVURLAsset(url: url, options: exact)
        let tracks: [AVAssetTrack] = asset.now("tracks") ?? []
        // (Of a film that calls itself MP3 it would only find the sound.)
        if let kind = kind(url), tracks.isEmpty || kind == "video/mp4" && !movies.contains(url.pathExtension.lowercased()) {
            return AVURLAsset(url: url, options: exact.merging([AVURLAssetOverrideMIMETypeKey: kind]) { a, _ in a })
        }
        guard tracks.contains(where: { $0.mediaType == .video && unknown($0) }) else { return asset }
        // The same movie, in memory only, with the mark macOS knows.
        let movie = AVMutableMovie(url: url, options: exact)
        for t in movie.tracks where t.mediaType == .video {
            for f in (t.now("formatDescriptions") ?? []) as [CMFormatDescription] {
                guard let codec = marks[CMFormatDescriptionGetMediaSubType(f)] else { continue }
                let size = CMVideoFormatDescriptionGetDimensions(f), more = CMFormatDescriptionGetExtensions(f) as? [String: Any] ?? [:]
                var new: CMFormatDescription?
                CMVideoFormatDescriptionCreate(allocator: nil, codecType: codec, width: size.width, height: size.height, extensions: more.filter { !$0.key.hasPrefix("Verbatim") } as CFDictionary, formatDescriptionOut: &new)
                if let new { t.replaceFormatDescription(f, with: new) }
            }
        }
        return movie
    }

    private static let movies: Set<String> = ["mov", "qt", "mp4", "m4v", "m4a", "m4b", "m4r", "3gp", "3g2"]
    /// 'hev1' and 'avc3' only say that the settings for the decoder may be repeated between the pictures. It doesn't mind.
    private static let marks: [FourCharCode: CMVideoCodecType] = [0x6865_7631: kCMVideoCodecType_HEVC, 0x6176_6333: kCMVideoCodecType_H264]
    private static func unknown(_ t: AVAssetTrack) -> Bool { ((t.now("formatDescriptions") ?? []) as [CMFormatDescription]).contains { marks[CMFormatDescriptionGetMediaSubType($0)] != nil } }

    /// What a file is by its first bytes, in the words of the web.
    private static func kind(_ url: URL) -> String? {
        let h = MediaProbe.head(url, 16)
        guard h.count == 16 else { return nil }
        func at(_ i: Int, _ words: String...) -> Bool { words.contains { h[i...].starts(with: $0.utf8) } }
        if at(4, "ftyp", "moov", "mdat", "wide", "free", "skip") { return "video/mp4" }
        // One name does for all kinds of sound: which it is macOS finds out by itself then.
        if at(0, "ID3", "RIFF", "FORM", "fLaC", "caff") || (h[0] == 0xFF && h[1] & 0xE0 == 0xE0) { return "audio/mpeg" }
        return h.starts(with: [0, 0, 1, 0xBA]) || h[0] == 0x47 ? "video/mp2t" : nil
    }
}
