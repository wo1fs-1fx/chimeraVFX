import AVFoundation
import VFXCore
import VideoToolbox

/// How the numbers of a picture are meant.
struct ColorInfo: Sendable, Equatable {
    var matrix: SourceFrame.Matrix
    var primaries: SourceFrame.Primaries
    var transfer: SourceFrame.Transfer

    /// Reads the tags of a video or of a decoded picture (they use the same names). nil when there are none, or only guesses.
    init?(_ tags: [String: Any]) {
        guard tags["ColorInfoGuessedBy"] == nil else { return nil }
        func tag(_ key: CFString) -> CFString? { (tags[key as String] as? String).map { $0 as CFString } }
        let m = tag(kCVImageBufferYCbCrMatrixKey), p = tag(kCVImageBufferColorPrimariesKey), t = tag(kCVImageBufferTransferFunctionKey)
        guard m != nil || p != nil || t != nil else { return nil }
        transfer = t == kCVImageBufferTransferFunction_ITU_R_2100_HLG ? .hlg : t == kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ ? .pq : t == kCVImageBufferTransferFunction_sRGB ? .srgb : .sdr
        // What is missing follows from the rest.
        let isWide = transfer.isHDR || m == kCVImageBufferYCbCrMatrix_ITU_R_2020
        let isOld = p == kCVImageBufferColorPrimaries_SMPTE_C || p == kCVImageBufferColorPrimaries_EBU_3213
        let isP3 = p == kCVImageBufferColorPrimaries_P3_D65 || p == kCVImageBufferColorPrimaries_DCI_P3
        primaries = isP3 ? .p3 : p == kCVImageBufferColorPrimaries_ITU_R_2020 || (p == nil && isWide) ? .bt2020 : .bt709
        if let m { matrix = m == kCVImageBufferYCbCrMatrix_ITU_R_2020 ? .bt2020 : m == kCVImageBufferYCbCrMatrix_ITU_R_601_4 ? .bt601 : .bt709 } else {
            matrix = primaries == .bt2020 ? .bt2020 : isOld ? .bt601 : .bt709
        }
    }

    private init(_ m: SourceFrame.Matrix) { matrix = m; primaries = .bt709; transfer = .sdr }

    /// Pictures that were converted to the renderer's colors already.
    static let ours = ColorInfo(.bt709)

    /// What video without tags is: standard definition uses the older matrix.
    static func usual(width: Int, height: Int) -> ColorInfo { ColorInfo(max(width, height) >= 1280 || min(width, height) > 576 ? .bt709 : .bt601) }
}

/// An open video file: what is in it, and when each picture is shown. Doesn't change once it is read.
final class VideoFile: @unchecked Sendable {
    let url: URL
    let asset: AVURLAsset
    let track: AVAssetTrack
    let format: CMFormatDescription
    let table: FrameTable
    /// Quarter turns clockwise, then a flip left to right, that show it as it was meant.
    let turns: Int
    let mirrored: Bool
    /// The size people see: upright, with square pixels.
    let shownWidth: Int
    let shownHeight: Int
    let hasAlpha: Bool
    /// nil when the file doesn't say.
    let colors: ColorInfo?

    var codec: CMVideoCodecType { CMFormatDescriptionGetMediaSubType(format) }
    /// Bought or rented from a store.
    var isProtected: Bool { asset.now("hasProtectedContent") ?? false }
    /// Not compressed, so there is nothing to decode.
    var isPlain: Bool { VideoFile.plainFormats.contains(codec) }
    /// Each picture is a whole image file: Motion JPEG, PNG or TIFF.
    var isImages: Bool { [kCMVideoCodecType_JPEG, kCMVideoCodecType_JPEG_OpenDML, 0x706E_6720, 0x7469_6666].contains(codec) }
    /// macOS can decode it without the Mac's video hardware too. For H.264 only the usual kind, with 8 bits and 4:2:0.
    var needsNoHardware: Bool {
        guard codec == kCMVideoCodecType_H264 else { return codec == kCMVideoCodecType_HEVC || codec == kCMVideoCodecType_HEVCWithAlpha }
        let atoms = CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms) as? [String: Any]
        guard let setup = atoms?["avcC"] as? Data, setup.count > 1 else { return false }
        return [66, 77, 88, 100].contains(setup[setup.startIndex + 1])
    }

    /// v210, 2vuy, yuvs, v216, v308, v408, v410, raw, BGRA, b64a, and RGB with 24 or 32 bits.
    private static let plainFormats: Set<FourCharCode> = [kCMPixelFormat_422YpCbCr10, kCMPixelFormat_422YpCbCr8, kCMPixelFormat_422YpCbCr8_yuvs, kCMPixelFormat_422YpCbCr16, kCMPixelFormat_444YpCbCr8,
                                                          kCMPixelFormat_4444YpCbCrA8, kCMPixelFormat_444YpCbCr10, 0x7261_7720, kCMPixelFormat_32BGRA, 0x6236_3461, kCMPixelFormat_24RGB, kCMPixelFormat_32ARGB]

    /// Codecs macOS only offers when asked for them. Runs once.
    private static let moreCodecs: Void = {
        VTRegisterSupplementalVideoDecoderIfAvailable(kCMVideoCodecType_VP9)
        VTRegisterSupplementalVideoDecoderIfAvailable(kCMVideoCodecType_AV1)
        VTRegisterProfessionalVideoWorkflowVideoDecoders()
    }()

    /// nil when there is no video in it (or it is no media file at all).
    init?(_ url: URL) {
        _ = VideoFile.moreCodecs
        self.url = url
        asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let tracks: [AVAssetTrack] = asset.now("tracks") ?? []
        // Phones can add a second video track (depth, a thumbnail): the first one that is on is the picture. In podcasts, the pictures for
        // chapters are in one that is off: those are sound.
        let videos = tracks.filter { $0.mediaType == .video }, isSound = tracks.contains { $0.mediaType == .audio }
        guard let track = videos.first(where: { $0.now("enabled") ?? true }) ?? (isSound ? nil : videos.first),
              let format = track.makeSampleCursorAtFirstSampleInDecodeOrder()?.copyCurrentSampleFormatDescription() else { return nil }
        self.track = track
        self.format = format
        let codec = CMFormatDescriptionGetMediaSubType(format)
        // AV1 calls pictures droppable that others are made from.
        table = FrameTable(track, trustsSpare: [kCMVideoCodecType_H264, kCMVideoCodecType_HEVC, kCMVideoCodecType_MPEG2Video].contains(codec), group: VideoFile.plainFormats.contains(codec) ? 8 : 1)
        guard table.count > 0 else { return nil }

        var t = CGAffineTransform.identity
        (track.now("preferredTransform") as NSValue?)?.getValue(&t, size: MemoryLayout<CGAffineTransform>.size)
        mirrored = t.a * t.d - t.b * t.c < 0
        // Undo the flip; what is left is a turn.
        let quarter = (atan2(t.b, mirrored ? -t.a : t.a) / (.pi / 2)).rounded()
        turns = ((Int(quarter) % 4) + 4) % 4
        let size = (track.now("naturalSize") as NSValue?)?.sizeValue ?? .zero
        let w = max(1, Int(size.width.rounded())), h = max(1, Int(size.height.rounded()))
        shownWidth = turns % 2 == 0 ? w : h
        shownHeight = turns % 2 == 0 ? h : w

        let tags = CMFormatDescriptionGetExtensions(format) as? [String: Any] ?? [:]
        // Those marked raw or PNG say it with their depth.
        let isDeep = [kCMPixelFormat_32BGRA, kCMPixelFormat_32ARGB, 0x6236_3461].contains(codec) || ([0x7261_7720, 0x706E_6720].contains(codec) && VideoFile.depth(tags) == 32)
        hasAlpha = tags[kCMFormatDescriptionExtension_ContainsAlphaChannel as String] as? Bool ?? isDeep
        colors = ColorInfo(tags)
    }

    /// Bits per pixel, from QuickTime's own description of the track. 32 means with alpha.
    private static func depth(_ tags: [String: Any]) -> Int {
        guard let d = tags[kCMFormatDescriptionExtension_VerbatimSampleDescription as String] as? Data, d.count > 84 else { return 0 }
        return Int(d[d.startIndex + 82]) << 8 | Int(d[d.startIndex + 83])
    }
}
