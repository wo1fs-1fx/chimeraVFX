import Accelerate
import AVFoundation
import EditCore
import os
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
    private var isInterlaced = false
    private var plain: PlainReader?
    /// VideoToolbox doesn't take these images (PNG, some kinds of Motion JPEG), but ImageIO does.
    private let usesImageIO = OSAllocatedUnfairLock(initialState: false)

    init(_ footage: Footage, viewer: ID, file: VideoFile, isSafe: Bool) {
        self.file = file
        super.init(footage, viewer: viewer, isSafe: isSafe)
    }

    deinit { reset() }

    override var most: Int { 6 }

    override func reset() {
        guard let s = session else { return }
        session = nil
        // Not here: this can run inside one of the session's own callbacks.
        DispatchQueue.global(qos: .utility).async { VTDecompressionSessionInvalidate(s) }
    }

    override func feed(_ job: Job) {
        if let plain { return arrived(job, plain.picture(job.sample)) }
        guard let data = read(job.sample), let format = CMSampleBufferGetFormatDescription(data) else { return arrived(job, nil) }
        if usesImageIO.withLock({ $0 }) { return DispatchQueue.global(qos: .userInitiated).async { [self] in arrived(job, VideoDecoder.image(data)) } }
        if job.onTheWay, file.codec == kCMVideoCodecType_H264, isSpare(data, format) { return skipped(job) }
        if job.jump, job.sample > 0, needsOthers(data, format) { return arrived(job, nil) }
        let status = file.isPlain ? kVTCouldNotFindVideoDecoderErr : open(format)
        guard status == noErr, let session else {
            guard status == kVTCouldNotFindVideoDecoderErr else { return failed(job, hopeless: !isPassing(status)) }
            if file.isImages { return finished(job, data, status, nil) }
            // Uncompressed video has no decoder; AVAssetReader knows how to unpack it.
            let p = PlainReader(file)
            plain = p
            return arrived(job, p.picture(job.sample))
        }
        // Otherwise pictures from before the jump could be mixed in: many cameras write groups that don't clear the decoder's memory.
        if job.jump, file.table.longestGroup > 1 { CMSetAttachment(data, key: kCMSampleBufferAttachmentKey_ResetDecoderBeforeDecoding, value: kCFBooleanTrue, attachmentMode: kCMAttachmentMode_ShouldPropagate) }
        let sent = VTDecompressionSessionDecodeFrame(session, sampleBuffer: data, flags: ._EnableAsynchronousDecompression, infoFlagsOut: nil) { [self, isInterlaced] status, _, image, _, _ in
            if isInterlaced, let image { CVBufferSetAttachment(image, kCVImageBufferFieldCountKey, 2 as CFNumber, .shouldPropagate) }
            finished(job, data, status, image)
        }
        if sent != noErr { finished(job, data, sent, nil) }
    }

    private static func image(_ data: CMSampleBuffer) -> CVPixelBuffer? { (try? CMSampleBufferGetDataBuffer(data)?.dataBytes()).flatMap { ImageFile.picture(from: $0) } }

    private func finished(_ job: Job, _ data: CMSampleBuffer, _ status: OSStatus, _ image: CVPixelBuffer?) {
        if image == nil, file.isImages, let picture = VideoDecoder.image(data) {
            usesImageIO.withLock { $0 = true }
            return arrived(job, picture)
        }
        if isPassing(status) {
            guard file.table.longestGroup == 1 else { return failed(job) }
            // (Not here: this is one of the session's own callbacks.)
            return DispatchQueue.global(qos: .userInitiated).async { [self] in if works(beside: job.sample) { arrived(job, nil) } else { failed(job) } }
        }
        if let image, file.hasAlpha { Alpha.multiply(image) }
        arrived(job, image)
    }

    /// Whether a new decoder takes another picture right now. Where each stands alone (ProRes), decoders also say that they broke down when it is the picture
    /// that is damaged.
    private func works(beside sample: Int) -> Bool {
        let g = AVSampleBufferGenerator(asset: file.asset, timebase: nil)
        return [-1, 1, -10, 10, -100, 100].contains { step in
            let s = sample + step
            guard file.table.stamps.indices.contains(s), let c = file.track.makeSampleCursorAtFirstSampleInDecodeOrder(), c.stepInDecodeOrder(byCount: Int64(s)) == Int64(s),
                  let data = try? g.makeSampleBuffer(for: AVSampleBufferRequest(start: c)), let format = CMSampleBufferGetFormatDescription(data) else { return false }
            var made: VTDecompressionSession?
            VTDecompressionSessionCreate(allocator: nil, formatDescription: format, decoderSpecification: nil, imageBufferAttributes: nil, outputCallback: nil, decompressionSessionOut: &made)
            guard let made else { return false }
            defer { VTDecompressionSessionInvalidate(made) }
            // (Without a flag it only comes back when it is done.)
            let isGood = OSAllocatedUnfairLock(initialState: false)
            VTDecompressionSessionDecodeFrame(made, sampleBuffer: data, flags: [], infoFlagsOut: nil) { status, _, image, _, _ in
                let good = status == noErr && image != nil
                isGood.withLock { $0 = good }
            }
            return isGood.withLock { $0 }
        }
    }

    /// Trouble with the decoder, not with what is decoded.
    private func isPassing(_ status: OSStatus) -> Bool {
        [kVTInvalidSessionErr, kVTVideoDecoderMalfunctionErr, kVTVideoDecoderNotAvailableNowErr, kVTVideoDecoderRemovedErr, kVTSessionMalfunctionErr, kVTCouldNotCreateInstanceErr, kVTAllocationFailedErr,
         kVTVideoDecoderCallbackMessagingErr, kVTVideoDecoderUnknownErr].contains(status)
    }

    /// Whether no other picture is made from this one. H.264 says so in the first byte of each part, but most files don't repeat it where
    /// it could be seen without reading them. Leaving these out makes jumps in long groups about twice as fast.
    private func isSpare(_ data: CMSampleBuffer, _ format: CMFormatDescription) -> Bool {
        guard let block = CMSampleBufferGetDataBuffer(data) else { return false }
        var head: Int32 = 4
        CMVideoFormatDescriptionGetH264ParameterSetAtIndex(format, parameterSetIndex: 0, parameterSetPointerOut: nil, parameterSetSizeOut: nil, parameterSetCountOut: nil, nalUnitHeaderLengthOut: &head)
        let size = CMBlockBufferGetDataLength(block), n = Int(head)
        var at = 0, found = false
        var bytes = [UInt8](repeating: 0, count: n + 1)
        while at + n < size {
            guard CMBlockBufferCopyDataBytes(block, atOffset: at, dataLength: n + 1, destination: &bytes) == noErr else { return false }
            let length = bytes[0..<n].reduce(0) { $0 << 8 | Int($1) }, kind = bytes[n] & 31
            if (1...5).contains(kind) {
                if bytes[n] >> 5 & 3 != 0 { return false }
                found = true
            }
            at += n + length
        }
        return found
    }

    /// Whether a sample that is called a start is made from others all the same. Films that bring the picture anew bit by bit (gradual refresh) say so. The video hardware can't begin
    /// there: it stops for more than a second, and what it was decoding for others at that time is lost, too.
    private func needsOthers(_ data: CMSampleBuffer, _ format: CMFormatDescription) -> Bool {
        guard let block = CMSampleBufferGetDataBuffer(data) else { return false }
        var head: Int32 = 4
        switch file.codec {
        case kCMVideoCodecType_H264: CMVideoFormatDescriptionGetH264ParameterSetAtIndex(format, parameterSetIndex: 0, parameterSetPointerOut: nil, parameterSetSizeOut: nil, parameterSetCountOut: nil, nalUnitHeaderLengthOut: &head)
        case kCMVideoCodecType_HEVC, kCMVideoCodecType_HEVCWithAlpha: CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(format, parameterSetIndex: 0, parameterSetPointerOut: nil, parameterSetSizeOut: nil, parameterSetCountOut: nil, nalUnitHeaderLengthOut: &head)
        default: return false
        }
        return VideoDecoder.needsOthers(block, sizes: Int(head), isHEVC: file.codec != kCMVideoCodecType_H264)
    }

    /// - Parameter sizes: each part of the data begins with its length, in so many bytes.
    static func needsOthers(_ block: CMBlockBuffer, sizes n: Int, isHEVC: Bool) -> Bool {
        let size = CMBlockBufferGetDataLength(block)
        var at = 0, hasBegun = false
        while at + n < size {
            var bytes = [UInt8](repeating: 0, count: n + 10)
            guard CMBlockBufferCopyDataBytes(block, atOffset: at, dataLength: min(bytes.count, size - at), destination: &bytes) == noErr else { return false }
            at += n + bytes[..<n].reduce(0) { $0 << 8 | Int($1) }
            let kind = isHEVC ? bytes[n] >> 1 & 63 : bytes[n] & 31
            // A true start says so itself.
            if isHEVC ? (16...23).contains(kind) : kind == 5 { return false }
            guard isHEVC ? kind < 10 : kind == 1 else { continue }
            var bits = bytes[(n + (isHEVC ? 2 : 1))...].prefix(8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
            /// The next number: as many zeros as it has further digits, a one, and those.
            func number() -> Int { let z = min(16, bits.leadingZeroBitCount); defer { bits <<= 2 * z + 1 }; return Int(bits >> (63 - 2 * z)) - 1 }
            if isHEVC {
                // Whether it is the first part of the picture (the others say more, and one doesn't know what), and which settings it goes by. Then what it is made from: 2 is nothing else.
                guard bits >> 63 == 1 else { continue }
                bits <<= 1
                _ = number()
                return (0...1).contains(number())
            }
            // Where in the picture it begins, and what it is made from: 2 and 4 is nothing else, and 5 more says that of the whole picture.
            let isTop = number() == 0
            // (Many cameras store a picture as two halves, every other line. The second one is made from the first.)
            if hasBegun, isTop { return false }
            hasBegun = true
            // (Less than 0: nothing is there.)
            if case let type = number(), type >= 0, ![2, 4].contains(type % 5) { return true }
        }
        return false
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
        let how: [CFString: Any] = isSafe ? [kVTVideoDecoderSpecification_EnableHardwareAcceleratedVideoDecoder: false] : [:]
        var status = noErr
        for _ in 0..<3 {
            status = VTDecompressionSessionCreate(allocator: nil, formatDescription: format, decoderSpecification: how as CFDictionary, imageBufferAttributes: wanted as CFDictionary, outputCallback: nil, decompressionSessionOut: &session)
            // Some decoders could put that right, but they mix the two moments: the compositor does it better, and for all of them.
            if status == noErr { isInterlaced = Interlaced.has(format) }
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
            let isYUV = [kCMPixelFormat_422YpCbCr10, kCMPixelFormat_422YpCbCr8, kCMPixelFormat_422YpCbCr8_yuvs, kCMPixelFormat_422YpCbCr16].contains(file.codec)
            let format = isYUV ? kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_64RGBAHalf
            let o = AVAssetReaderTrackOutput(track: file.track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: format, kCVPixelBufferMetalCompatibilityKey as String: true, kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]])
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
        while let s = output?.copyNextSampleBuffer() {
            guard let image = CMSampleBufferGetImageBuffer(s) else { continue }
            if file.hasAlpha { Alpha.multiply(image) }
            return image
        }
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
        CVBufferSetAttachment(image, kCVImageBufferAlphaChannelModeKey, kCVImageBufferAlphaChannelMode_PremultipliedAlpha, .shouldPropagate)
    }
}
