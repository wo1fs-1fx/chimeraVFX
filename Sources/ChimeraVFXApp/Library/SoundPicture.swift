import Accelerate
import CoreGraphics
import Foundation
import simd
import VFXCore
import VFXRender

/// Shows what a sound effect does: three sung words that went through it, as a picture of their notes over time. High notes are at the top,
/// loud ones bright; what comes from the left is pink, from the right blue. For one thread at a time.
final class SoundPicture {
    /// The words end in the middle, so there is room for what rings on.
    private static let length = 2.2
    private static let size = 2048, order = vDSP_Length(11)
    private let mixer = Mixer()
    private let setup = vDSP_create_fftsetup(order, FFTRadix(kFFTRadix2))
    private let window: [Float] = {
        var w = [Float](repeating: 0, count: size)
        vDSP_hann_window(&w, vDSP_Length(size), Int32(vDSP_HANN_NORM))
        return w
    }()
    /// Settings that can be heard, by the effect's id.
    private var told: [String: [String: Value]] = [:]

    deinit { vDSP_destroy_fftsetup(setup) }

    /// A few effects start out changing nothing. Their first preset stands for those.
    func settings(_ def: EffectDef) -> [String: Value] {
        if let t = told[def.id] { return t }
        var out = def.showcase
        if out.isEmpty, let a = try? sound(nil, [:]), let b = try? sound(def, [:]), a.count == b.count {
            var off: Float = 0
            vDSP_distancesq(a, 1, b, 1, &off, vDSP_Length(a.count))
            if off / Float(max(1, a.count)) < 1e-6 { out = def.presets.first?.values ?? [:] }
        }
        told[def.id] = out
        return out
    }

    func draw(_ def: EffectDef?, _ values: [String: Value], width: Int, height: Int) throws -> CGImage {
        let s = try sound(def, values), last = s.count / 2 - SoundPicture.size
        // The band each row shows: from 60 Hz at the bottom to 16 kHz at the top, the same distance for every octave.
        let rows = (0..<height).map { y -> Float in
            let up = Double(height - 1 - y) / Double(height - 1), hertz: Double = 60 * pow(16000 / 60, up)
            return Float(hertz / Mixer.rate * Double(SoundPicture.size))
        }
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for x in 0..<width {
            let at = last * x / max(1, width - 1), l = bands(s, at, 0), r = bands(s, at, 1)
            for y in 0..<height {
                let i = Int(rows[y]), k = rows[y] - Float(i), a = l[i] + (l[i + 1] - l[i]) * k, b = r[i] + (r[i + 1] - r[i]) * k
                let c = SoundPicture.color((a + b) / 2, side: (b - a) / max(1e-6, a + b)), n = (y * width + x) * 4
                pixels[n] = c.0; pixels[n + 1] = c.1; pixels[n + 2] = c.2
            }
        }
        guard let g = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: RenderEngine.colorSpace, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue), let i = g.makeImage() else { throw CommandError("No room for a picture.") }
        return i
    }

    /// How loud each band is around a sample.
    private func bands(_ s: [Float], _ at: Int, _ side: Int) -> [Float] {
        let n = SoundPicture.size
        var frame = [Float](repeating: 0, count: n), re = [Float](repeating: 0, count: n / 2), im = re, out = [Float](repeating: 0, count: n / 2 + 1)
        guard let setup else { return out }
        for i in 0..<n { frame[i] = s[(at + i) * 2 + side] * window[i] }
        for i in 0..<n / 2 { re[i] = frame[i * 2]; im[i] = frame[i * 2 + 1] }
        re.withUnsafeMutableBufferPointer { r in im.withUnsafeMutableBufferPointer { i in
            guard let a = r.baseAddress, let b = i.baseAddress else { return }
            var z = DSPSplitComplex(realp: a, imagp: b)
            vDSP_fft_zrip(setup, &z, 1, SoundPicture.order, FFTDirection(FFT_FORWARD))
            vDSP_zvabs(&z, 1, &out, 1, vDSP_Length(n / 2))
        } }
        return out
    }

    /// From the dark of the panel over violet to white, by how loud it is.
    private static func color(_ level: Float, side: Float) -> (UInt8, UInt8, UInt8) {
        let decibels = 20 * log10(max(level, 1e-7)), x = min(max((decibels + 28) / 66, 0), 1) * Float(ramp.count - 1)
        let i = min(Int(x), ramp.count - 2), k = x - Float(i)
        var c = ramp[i] + (ramp[i + 1] - ramp[i]) * k
        // Things on one side take its color, most where they are neither dark nor white.
        let t: SIMD3<Float> = side < 0 ? SIMD3(255, 70, 150) : SIMD3(50, 190, 255), much = min(1, abs(side) * 1.6)
        c += (t * (c.max() / 255) - c) * much * 0.8
        let v = simd_clamp(c, SIMD3(repeating: 0), SIMD3(repeating: 255))
        return (UInt8(v.x), UInt8(v.y), UInt8(v.z))
    }
    private static let ramp: [SIMD3<Float>] = [SIMD3(27, 24, 36), SIMD3(44, 34, 80), SIMD3(84, 52, 170), SIMD3(146, 98, 246), SIMD3(206, 168, 255), SIMD3(255, 250, 255)]

    // MARK: The sound

    /// Left and right samples in turn.
    private func sound(_ def: EffectDef?, _ values: [String: Value]) throws -> [Float] {
        var p = Project(id: "sound", name: "Sound"), c = p.mainComp
        c.fixedDuration = SoundPicture.length
        func clip(_ id: String, _ lane: Int) throws -> Clip {
            p.media.append(try SoundPicture.item(id))
            var k = Clip(id: id, kind: .audio, name: id, lane: lane, duration: SoundPicture.length)
            k.media = id
            return k
        }
        // Music that makes room needs someone to speak.
        let ducks = def?.params.contains { $0.id == "by" } ?? false
        var k = try clip(ducks ? "music" : "voice", -1)
        if let def { k.effects = [Effect(id: "e", type: def.id, params: values.mapValues { Prop($0) })] }
        c.clips = [k]
        if ducks { c.clips.append(try clip("voice", -2)) }
        p.mainComp = c
        return mixer.mix(p, comp: c.id, from: 0, count: Int(SoundPicture.length * Mixer.rate))
    }

    /// A sample as a file, made when it isn't there yet.
    private static func item(_ id: String) throws -> MediaItem {
        let folder = Places.caches.appendingPathComponent("Samples", isDirectory: true), file = folder.appendingPathComponent("\(id) 2.wav")
        if !FileManager.default.fileExists(atPath: file.path) {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try wav(id == "music" ? music() : voice()).write(to: file, options: .atomic)
        }
        var m = MediaItem(id: id, name: id, kind: .audio, path: file.path)
        m.duration = length
        m.hasAudio = true
        return m
    }

    /// Three words of a deep voice, each sliding to another note: loud, soft, in between. Under them a hum and some hiss, as in every room.
    private static func voice() -> [Float] {
        let rate = Mixer.rate, words: [(at: Double, long: Double, from: Double, to: Double, loud: Double)] = [(0.1, 0.3, 150, 205, 1), (0.5, 0.22, 235, 180, 0.2), (0.8, 0.36, 175, 130, 0.62)]
        var out = [Float](repeating: 0, count: Int(length * rate)), dice = SystemRandomNumberGenerator()
        for w in words {
            var phase = 0.0
            for i in 0..<Int(w.long * rate) {
                let t = Double(i) / rate, u = t / w.long, pitch = w.from + (w.to - w.from) * u
                phase += pitch / rate
                let rise = min(1, t / 0.02), fall = min(1, (w.long - t) / 0.08), envelope = rise * fall * fall
                var v = 0.0
                // The mouth lets some of the overtones through better than others.
                for k in 1...26 {
                    let f = Double(k) * pitch, open: Double = exp(-pow((f - 620) / 260, 2)) + 0.7 * exp(-pow((f - 1500) / 330, 2)) + 0.4 * exp(-pow((f - 2900) / 500, 2)) + 0.12
                    v += sin(2 * .pi * phase * Double(k)) * open / pow(Double(k), 0.55)
                }
                // Each begins with a consonant.
                let breath = t < 0.045 ? Double.random(in: -1...1, using: &dice) * 0.5 : 0
                out[Int(w.at * rate) + i] += Float((v * 0.16 * envelope + breath * 0.35 * rise) * w.loud)
            }
        }
        for i in out.indices { out[i] += Float(sin(2 * .pi * 72 * Double(i) / rate) * 0.004 + Double.random(in: -1...1, using: &dice) * 0.0016) }
        return out
    }

    /// A chord that stays.
    private static func music() -> [Float] {
        (0..<Int(length * Mixer.rate)).map { i in
            let t = Double(i) / Mixer.rate
            var v = 0.0
            for f in [110.0, 165, 220, 277.2, 440] { for k in 1...7 { v += sin(2 * .pi * f * Double(k) * t) / pow(Double(k), 1.3) } }
            return Float(v * 0.06)
        }
    }

    /// Sixteen bits, the same on both sides.
    private static func wav(_ s: [Float]) -> Data {
        var d = Data(), rate = UInt32(Mixer.rate)
        func add<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        let bytes = UInt32(s.count * 4)
        d.append(contentsOf: Array("RIFF".utf8)); add(36 + bytes); d.append(contentsOf: Array("WAVEfmt ".utf8))
        add(UInt32(16)); add(UInt16(1)); add(UInt16(2)); add(rate); rate *= 4; add(rate); add(UInt16(4)); add(UInt16(16))
        d.append(contentsOf: Array("data".utf8)); add(bytes)
        for v in s { let i = Int16(max(-1, min(1, v)) * 32767); add(i); add(i) }
        return d
    }
}
