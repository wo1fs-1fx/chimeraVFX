import AVFoundation

/// Interlaced video: each picture holds two moments, one in the odd lines and one in the even ones. Camcorders and television make it.
enum Interlaced {
    static func has(_ format: CMFormatDescription) -> Bool {
        if CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_FieldCount) as? Int == 2 { return true }
        guard CMFormatDescriptionGetMediaSubType(format) == kCMVideoCodecType_H264 else { return false }
        var start: UnsafePointer<UInt8>?, size = 0
        guard CMVideoFormatDescriptionGetH264ParameterSetAtIndex(format, parameterSetIndex: 0, parameterSetPointerOut: &start, parameterSetSizeOut: &size, parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil) == noErr,
              let start else { return false }
        return h264(Array(UnsafeBufferPointer(start: start, count: size)))
    }

    /// Files from camcorders often don't say it where one would look, but H.264 does in its own settings. They have no fixed places, so all
    /// that comes before has to be read too.
    static func h264(_ settings: [UInt8]) -> Bool {
        var b = Bits(settings.dropFirst())
        let profile = b.next(8)
        _ = b.next(16); _ = b.number()
        if [100, 110, 122, 244, 44, 83, 86, 118, 128, 138, 139, 134, 135].contains(profile) {
            let color = b.number()
            if color == 3 { _ = b.next(1) }
            _ = b.number(); _ = b.number(); _ = b.next(1)
            if b.next(1) == 1 {
                for list in 0..<(color == 3 ? 12 : 8) where b.next(1) == 1 {
                    var last = 8
                    for _ in 0..<(list < 6 ? 16 : 64) {
                        last = (last + b.signed() + 256) % 256
                        if last == 0 { break }
                    }
                }
            }
        }
        _ = b.number()
        switch b.number() {
        case 0: _ = b.number()
        case 1:
            _ = b.next(1); _ = b.signed(); _ = b.signed()
            for _ in 0..<min(255, b.number()) { _ = b.signed() }
        default: break
        }
        _ = b.number(); _ = b.next(1); _ = b.number(); _ = b.number()
        return b.next(1) == 0
    }

    private struct Bits {
        private var bytes: [UInt8] = [], at = 0

        init(_ coded: ArraySlice<UInt8>) {
            // A 3 after two zeros is only there so that nothing looks like the start of the next part.
            var zeros = 0
            for b in coded {
                if zeros >= 2, b == 3 { zeros = 0; continue }
                zeros = b == 0 ? zeros + 1 : 0
                bytes.append(b)
            }
        }

        /// After the end there are only ones, which end every number.
        mutating func next(_ n: Int) -> Int {
            (0..<n).reduce(0) { value, _ in
                defer { at += 1 }
                return value << 1 | (at / 8 < bytes.count ? Int(bytes[at / 8] >> (7 - at % 8)) & 1 : 1)
            }
        }

        mutating func number() -> Int {
            var zeros = 0
            while zeros < 32, next(1) == 0 { zeros += 1 }
            return (1 << zeros) - 1 + next(zeros)
        }

        mutating func signed() -> Int { let n = number(); return n % 2 == 1 ? (n + 1) / 2 : -(n / 2) }
    }
}
