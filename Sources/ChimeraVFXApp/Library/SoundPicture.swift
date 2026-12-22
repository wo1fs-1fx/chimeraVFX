import Accelerate
import CoreGraphics
import Foundation
import simd
import VFXCore
import VFXRender

/// Shows what a sound effect does: two sung words as they are, in gray, and then the same words with the effect. It is a picture of their notes
/// over time: high ones are at the top, loud ones bright, and what comes from the left is pink, from the right blue. For one thread at a time.
final class SoundPicture {
    /// How long the words take, and with the effect also what rings on after them.
    private static let words = 0.7, length = 1.75
    private static let size = 2048, order = vDSP_Length(11)
    private let mixer = Mixer()
    private let setup = vDSP_create_fftsetup(order, FFTRadix(kFFTRadix2))
    private let window: [Float] = {
        var w = [Float](repeating: 0, count: size)
        vDSP_hann_window(&w, vDSP_Length(size), Int32(vDSP_HANN_NORM))
        return w
    }()
    private enum Sample: String { case voice, sides, music }
    /// What each effect is shown with: settings that can be heard, and a sound they do something to.
    private var told: [String: (values: [String: Value], sample: Sample)] = [:]

    deinit { vDSP_destroy_fftsetup(setup) }

    func settings(_ def: EffectDef) -> [String: Value] { telling(def).values }

    /// A few effects start out changing nothing: their first preset stands for those. And some have nothing to do where both sides are the same.
    private func telling(_ def: EffectDef) -> (values: [String: Value], sample: Sample) {
        if let t = told[def.id] { return t }
        // Music that makes room needs someone to speak.
        if def.params.contains(where: { $0.id == "by" }) { return (def.showcase, .music) }
        var out = (values: def.showcase, sample: Sample.voice)
        search: for s in [Sample.voice, .sides] {
            for v in [def.showcase] + def.presets.prefix(1).map(\.values) {
                guard let a = try? sound(nil, [:], s), let b = try? sound(def, v, s), a.count == b.count else { continue }
                var off: Float = 0
                vDSP_distancesq(a, 1, b, 1, &off, vDSP_Length(a.count))
                if off / Float(max(1, a.count)) > 1e-6 { out = (v, s); break search }
            }
        }
        told[def.id] = out
        return out
    }

    /// `without`: the words are the same again, for comparing.
    func draw(_ def: EffectDef, _ values: [String: Value], without: Bool = false, width: Int, height: Int) throws -> CGImage {
        let sample = telling(def).sample, gap = 4, turn = Int(Double(width) * SoundPicture.words / (SoundPicture.words + SoundPicture.length))
        // The band each row shows: from 60 Hz at the bottom to 16 kHz at the top, the same distance for every octave.
        let rows = (0..<height).map { y -> Float in
            let up = Double(height - 1 - y) / Double(height - 1), hertz: Double = 60 * pow(16000 / 60, up)
            return Float(hertz / Mixer.rate * Double(SoundPicture.size))
        }
        func columns(_ s: [Float]) -> [[SIMD2<Float>]] {
            let pace = (SoundPicture.length * Mixer.rate - Double(SoundPicture.size)) / Double(width - turn - 1)
            return (0..<width - turn).map { x in
                let at = Int(Double(x) * pace), l = bands(s, at, 0), r = bands(s, at, 1)
                return rows.map { f in let i = Int(f), k = f - Float(i); return SIMD2(l[i] + (l[i + 1] - l[i]) * k, r[i] + (r[i + 1] - r[i]) * k) }
            }
        }
        let key = "\(sample) \(width) \(height)", dry = try plain[key] ?? columns(sound(nil, [:], sample)), wet = without ? dry : try columns(sound(def, values, sample))
        plain[key] = dry
        // What an effect leaves of the words is shown a little louder when it is less than before.
        func top(_ c: [[SIMD2<Float>]]) -> Float { c.reduce(0) { max($0, $1.reduce(0) { max($0, $1.sum() / 2) }) } }
        let lift = min(8, max(0, SoundPicture.decibels(top(dry)) - SoundPicture.decibels(top(wet))))
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for x in 0..<width {
            for y in 0..<height {
                let n = (y * width + x) * 4, c: (UInt8, UInt8, UInt8)
                if x < turn - gap { c = SoundPicture.color(SoundPicture.decibels(dry[x][y].sum() / 2), gray: true) } else if x < turn { c = (27, 24, 36) } else {
                    func side(_ v: SIMD2<Float>) -> Float { (v.y - v.x) / max(1e-6, v.sum()) }
                    let v = wet[x - turn][y], u = dry[x - turn][y], was = SoundPicture.decibels(u.sum() / 2), now = SoundPicture.decibels(v.sum() / 2) + lift
                    // Small changes of what is loud show larger than they are: a few decibels are easy to hear and hard to see.
                    c = SoundPicture.color(now + 9 * tanh((now - was) / 5) * min(1, max(0, (max(now, was) + 14) / 30)), side: side(v) + 1.5 * (side(v) - side(u)))
                }
                pixels[n] = c.0; pixels[n + 1] = c.1; pixels[n + 2] = c.2
            }
        }
        guard let g = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: RenderEngine.colorSpace, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue), let i = g.makeImage() else { throw CommandError("No room for a picture.") }
        return i
    }
    /// The words as they are, drawn once for all effects.
    private var plain: [String: [[SIMD2<Float>]]] = [:]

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

    private static func decibels(_ level: Float) -> Float { 20 * log10(max(level, 1e-3)) }

    /// From the dark of the panel over violet to white, by how loud it is.
    private static func color(_ decibels: Float, side: Float = 0, gray: Bool = false) -> (UInt8, UInt8, UInt8) {
        let x = min(max((decibels + 28) / 66, 0), 1) * Float(ramp.count - 1), i = min(Int(x), ramp.count - 2), k = x - Float(i)
        var c = ramp[i] + (ramp[i + 1] - ramp[i]) * k
        if gray { let v = (c.x + c.y + c.z) / 3 * 0.72; return (UInt8(v * 0.98 + 7), UInt8(v * 0.95 + 6), UInt8(min(255, v * 1.08 + 10))) }
        // Things on one side take its color, most where they are neither dark nor white.
        let t: SIMD3<Float> = side < 0 ? SIMD3(255, 70, 150) : SIMD3(50, 190, 255), much = min(1, abs(side) * 1.6)
        c += (t * (c.max() / 255) - c) * much * 0.8
        let v = simd_clamp(c, SIMD3(repeating: 0), SIMD3(repeating: 255))
        return (UInt8(v.x), UInt8(v.y), UInt8(v.z))
    }
    private static let ramp: [SIMD3<Float>] = [SIMD3(27, 24, 36), SIMD3(44, 34, 80), SIMD3(84, 52, 170), SIMD3(146, 98, 246), SIMD3(206, 168, 255), SIMD3(255, 250, 255)]

    // MARK: The sound

    /// Left and right samples in turn.
    private func sound(_ def: EffectDef?, _ values: [String: Value], _ sample: Sample) throws -> [Float] {
        var p = Project(id: "sound", name: "Sound"), c = p.mainComp
        c.fixedDuration = SoundPicture.length
        func clip(_ s: Sample, _ lane: Int) throws -> Clip {
            let id = s.rawValue
            p.media.append(try SoundPicture.item(s))
            var k = Clip(id: id, kind: .audio, name: id, lane: lane, duration: SoundPicture.length)
            k.media = id
            return k
        }
        var k = try clip(sample, -1)
        if let def { k.effects = [Effect(id: "e", type: def.id, params: values.mapValues { Prop($0) })] }
        c.clips = [k]
        if sample == .music { c.clips.append(try clip(.voice, -2)) }
        p.mainComp = c
        return mixer.mix(p, comp: c.id, from: 0, count: Int(SoundPicture.length * Mixer.rate))
    }

    /// A sample as a file, made when it isn't there yet.
    private static func item(_ s: Sample) throws -> MediaItem {
        let folder = Places.caches.appendingPathComponent("Samples", isDirectory: true), file = folder.appendingPathComponent("\(s.rawValue) 3.wav")
        if !FileManager.default.fileExists(atPath: file.path) {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try wav(s).write(to: file, options: .atomic)
        }
        var m = MediaItem(id: s.rawValue, name: s.rawValue, kind: .audio, path: file.path)
        m.duration = length
        m.hasAudio = true
        return m
    }

    /// Two words of a deep voice, each sliding to another note: a loud one and a soft one. Under them a hum and some hiss, as in every room.
    /// `sides`: the first from the left, the second from the right.
    private static func voice(_ sides: Bool) -> (left: [Float], right: [Float]) {
        let rate = Mixer.rate, list: [(at: Double, long: Double, from: Double, to: Double, loud: Double, left: Double)] = [(0.05, 0.31, 140, 205, 0.8, 0.9), (0.43, 0.24, 235, 175, 0.2, 0.55)]
        var l = [Float](repeating: 0, count: Int(length * rate)), r = l, dice = SystemRandomNumberGenerator()
        for w in list {
            var phase = 0.0
            for i in 0..<Int(w.long * rate) {
                let t = Double(i) / rate, u = t / w.long, pitch = w.from + (w.to - w.from) * u
                phase += pitch / rate
                let rise = min(1, t / 0.02), fall = min(1, (w.long - t) / 0.07), envelope = rise * fall * fall
                var v = 0.0
                // The mouth lets some of the overtones through better than others.
                for k in 1...26 {
                    let f = Double(k) * pitch, open: Double = exp(-pow((f - 620) / 260, 2)) + 0.7 * exp(-pow((f - 1500) / 330, 2)) + 0.4 * exp(-pow((f - 2900) / 500, 2)) + 0.12
                    v += sin(2 * .pi * phase * Double(k)) * open / pow(Double(k), 0.55)
                }
                // Each begins with a consonant.
                let breath = t < 0.045 ? Double.random(in: -1...1, using: &dice) * 0.5 : 0, s = (v * 0.16 * envelope + breath * 0.35 * rise) * w.loud
                l[Int(w.at * rate) + i] += Float(s * (sides ? w.left : 1))
                r[Int(w.at * rate) + i] += Float(s * (sides ? 1.45 - w.left : 1))
            }
        }
        for i in l.indices { let v = Float(sin(2 * .pi * 72 * Double(i) / rate) * 0.004 + Double.random(in: -1...1, using: &dice) * 0.0016); l[i] += v; r[i] += v }
        return (l, r)
    }

    /// A chord that stays.
    private static func music() -> [Float] {
        (0..<Int(length * Mixer.rate)).map { i in
            let t = Double(i) / Mixer.rate
            var v = 0.0
            for f in [110.0, 165, 220, 277.2, 440] { for k in 1...7 { v += sin(2 * .pi * f * Double(k) * t) / pow(Double(k), 1.3) } }
            return Float(v * 0.02)
        }
    }

    /// Sixteen bits.
    private static func wav(_ sample: Sample) -> Data {
        let (l, r) = sample == .music ? (music(), []) : voice(sample == .sides), s = zip(l, r.isEmpty ? l : r).flatMap { [$0, $1] }
        var d = Data(), rate = UInt32(Mixer.rate)
        func add<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        let bytes = UInt32(s.count * 2)
        d.append(contentsOf: Array("RIFF".utf8)); add(36 + bytes); d.append(contentsOf: Array("WAVEfmt ".utf8))
        add(UInt32(16)); add(UInt16(1)); add(UInt16(2)); add(rate); rate *= 4; add(rate); add(UInt16(4)); add(UInt16(16))
        d.append(contentsOf: Array("data".utf8)); add(bytes)
        for v in s { add(Int16(max(-1, min(1, v)) * 32767)) }
        return d
    }
}
