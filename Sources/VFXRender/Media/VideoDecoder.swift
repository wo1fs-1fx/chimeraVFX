import Accelerate
import AVFoundation
import VFXCore
import VideoToolbox

/// Decodes a video with VideoToolbox, straight from the samples in the file. Compared with AVAssetReader (measured on an M4 Max): a jump in
/// ProRes takes 0.3 instead of 19 ms, one in 4K with a start every 12 pictures 13 instead of 25 ms, and playing on costs less too.
final class VideoDecoder: Decoder, @unchecked Sendable {
    private let file: VideoFile
    // Only on the queue:
    private var cursor: AVSampleCursor?
    private var place = 0
    private var generator: AVSampleBufferGenerator?
    private var session: VTDecompressionSession?
    private var plain: PlainReader?

    init(_ footage: Footage, viewer: ID, file: VideoFile) {
        self.file = file
        super.init(footage, viewer: viewer)
    }

    deinit { reset() }

    override var most: Int { 6 }

    override func reset() {
        guard let s = session else { return }
        session = nil
        // Not here: this can run inside one of the session's own callbacks.
        DispatchQueue.global(qos: .utility).async { VTDecompressionSessionInvalidate(s) }
    }

    override func feed(_ sample: Int, run: Int, jump: Bool) {
        if let plain { return arrived(sample, plain.picture(sample), run: run) }
        guard let data = read(sample), let format = CMSampleBufferGetFormatDescription(data) else { return arrived(sample, nil, run: run) }
        let status = open(format)
        guard status == noErr, let session else {
            guard status == kVTCouldNotFindVideoDecoderErr else { return failed(run: run, hopeless: true) }
            // Uncompressed video has no decoder; AVAssetReader knows how to unpack it.
            let p = PlainReader(file)
            plain = p
            return arrived(sample, p.picture(sample), run: run)
        }
        // Otherwise pictures from before the jump could be mixed in: many cameras write groups that don't clear the decoder's memory.
        if jump, file.table.longestGroup > 1 { CMSetAttachment(data, key: kCMSampleBufferAttachmentKey_ResetDecoderBeforeDecoding, value: kCFBooleanTrue, attachmentMode: kCMAttachmentMode_ShouldPropagate) }
        let sent = VTDecompressionSessionDecodeFrame(session, sampleBuffer: data, flags: ._EnableAsynchronousDecompression, infoFlagsOut: nil) { [self] status, _, image, _, _ in
            finished(sample, status, image, run)
        }
        if sent != noErr { finished(sample, sent, nil, run) }
    }

    private func finished(_ sample: Int, _ status: OSStatus, _ image: CVPixelBuffer?, _ run: Int) {
        switch status {
        case kVTInvalidSessionErr, kVTVideoDecoderMalfunctionErr, kVTVideoDecoderNotAvailableNowErr, kVTVideoDecoderRemovedErr, kVTSessionMalfunctionErr: failed(run: run)
        default:
            if let image, file.hasAlpha { Alpha.multiply(image) }
            arrived(sample, image, run: run)
        }
    }

    /// The stored data of a sample.
    private func read(_ sample: Int) -> CMSampleBuffer? {
        if cursor == nil { cursor = file.track.makeSampleCursorAtFirstSampleInDecodeOrder(); place = 0 }
        let g = generator ?? AVSampleBufferGenerator(asset: file.asset, timebase: nil)
        generator = g
        guard let cursor else { return nil }
        if sample != place { place += Int(cursor.stepInDecodeOrder(byCount: Int64(sample - place))) }
        guard sample == place else { return nil }
        return try? g.makeSampleBuffer(for: AVSampleBufferRequest(start: cursor))
    }

    /// Makes sure there is a session that takes this format; it can change within a file.
    private func open(_ format: CMFormatDescription) -> OSStatus {
        if let s = session {
            if VTDecompressionSessionCanAcceptFormatDescription(s, formatDescription: format) { return noErr }
            VTDecompressionSessionWaitForAsynchronousFrames(s)
            reset()
        }
        let wanted: [CFString: Any] = [kCVPixelBufferPixelFormatTypeKey: VideoDecoder.formats(file), kCVPixelBufferMetalCompatibilityKey: true, kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any]]
        var status = noErr
        for _ in 0..<3 {
            status = VTDecompressionSessionCreate(allocator: nil, formatDescription: format, decoderSpecification: nil, imageBufferAttributes: wanted as CFDictionary, outputCallback: nil, decompressionSessionOut: &session)
            if status == noErr || status == kVTCouldNotFindVideoDecoderErr { return status }
            // A Mac can only run so many at once: end the one that has been idle longest and try again.
            let store = FrameStore.shared
            store.lock.lock()
            store.closeOldest(idle: 0.1)
            store.lock.unlock()
            usleep(30_000)
        }
        return status
    }

    /// The pixel formats we can use, best first for what is in the file. VideoToolbox takes the one that fits best.
    private static func formats(_ file: VideoFile) -> [OSType] {
        if file.hasAlpha { return [kCVPixelFormatType_64RGBAHalf] }
        switch file.codec {
        case kCMVideoCodecType_AppleProRes422, kCMVideoCodecType_AppleProRes422HQ, kCMVideoCodecType_AppleProRes422LT, kCMVideoCodecType_AppleProRes422Proxy: return [kCVPixelFormatType_422YpCbCr16BiPlanarVideoRange]
        case kCMVideoCodecType_AppleProRes4444, kCMVideoCodecType_AppleProRes4444XQ: return [kCVPixelFormatType_444YpCbCr16BiPlanarVideoRange]
        case kCMVideoCodecType_JPEG, kCMVideoCodecType_JPEG_OpenDML: return [kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
        default:
            return [kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr10BiPlanarFullRange,
                    kCVPixelFormatType_422YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_422YpCbCr8BiPlanarFullRange, kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange, kCVPixelFormatType_422YpCbCr10BiPlanarFullRange,
                    kCVPixelFormatType_444YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_444YpCbCr8BiPlanarFullRange, kCVPixelFormatType_444YpCbCr10BiPlanarVideoRange, kCVPixelFormatType_444YpCbCr10BiPlanarFullRange]
        }
    }
}

/// Reads video that isn't compressed (v210 and the like) through AVAssetReader.
private final class PlainReader {
    private let file: VideoFile
    private var reader: AVAssetReader?
    private var output: AVAssetReaderTrackOutput?
    private var next = -1

    init(_ file: VideoFile) { self.file = file }

    func picture(_ sample: Int) -> CVPixelBuffer? {
        let t = file.table, p = Int(t.pictures[sample])
        guard p >= 0 else { return nil }
        if p != next || reader?.status != .reading {
            reader?.cancelReading()
            output = nil
            guard let r = try? AVAssetReader(asset: file.asset) else { return nil }
            let o = AVAssetReaderTrackOutput(track: file.track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange, kCVPixelBufferMetalCompatibilityKey as String: true, kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]])
            o.alwaysCopiesSampleData = false
            guard r.canAdd(o) else { return nil }
            r.add(o)
            // From the middle of the picture on: it is the first one that comes.
            r.timeRange = CMTimeRange(start: CMTime(seconds: t.times[p] + 0.3 / t.rate, preferredTimescale: 90000), duration: .positiveInfinity)
            guard r.startReading() else { return nil }
            reader = r
            output = o
        }
        next = p + 1
        while let s = output?.copyNextSampleBuffer() { if let image = CMSampleBufferGetImageBuffer(s) { return image } }
        next = -1
        return nil
    }
}

enum Alpha {
    /// Multiplies the colors of a half-float picture with its alpha, unless that was done already.
    static func multiply(_ image: CVPixelBuffer) {
        guard CVPixelBufferGetPixelFormatType(image) == kCVPixelFormatType_64RGBAHalf else { return }
        let mode = CVBufferCopyAttachment(image, kCVImageBufferAlphaChannelModeKey, nil) as? String
        guard mode != kCVImageBufferAlphaChannelMode_PremultipliedAlpha as String else { return }
        guard CVPixelBufferLockBaseAddress(image, []) == kCVReturnSuccess else { return }
        defer { CVPixelBufferUnlockBaseAddress(image, []) }
        var b = vImage_Buffer(data: CVPixelBufferGetBaseAddress(image), height: vImagePixelCount(CVPixelBufferGetHeight(image)), width: vImagePixelCount(CVPixelBufferGetWidth(image)), rowBytes: CVPixelBufferGetBytesPerRow(image))
        vImagePremultiplyData_RGBA16F(&b, &b, vImage_Flags(kvImageNoFlags))
    }
}
