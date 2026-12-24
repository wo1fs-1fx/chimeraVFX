import CoreGraphics
import EditCore
import Foundation

/// The brightness of a small picture, for quick judgements: is it dark, sharp, lively, light behind the text?
struct Glance {
    let width: Int
    let height: Int
    /// 0…1, row by row from the top.
    let luma: [Float]

    init?(_ i: CGImage, width w: Int = 96) {
        let h = max(1, Int((Double(i.height) / Double(max(1, i.width)) * Double(w)).rounded()))
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let ok = bytes.withUnsafeMutableBytes { b -> Bool in
            guard let c = CGContext(data: b.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            c.interpolationQuality = .medium
            c.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        width = w
        height = h
        luma = (0..<(w * h)).map { n in
            let r = Float(bytes[n * 4]), g = Float(bytes[n * 4 + 1]), b = Float(bytes[n * 4 + 2])
            return (r * 0.2126 + g * 0.7152 + b * 0.0722) / 255
        }
    }

    init(width: Int, height: Int, luma: [Float]) { self.width = width; self.height = height; self.luma = luma }

    var mean: Double { luma.isEmpty ? 0 : Double(luma.reduce(0, +)) / Double(luma.count) }
    var brightest: Double { Double(luma.max() ?? 0) }
    var spread: Double {
        guard !luma.isEmpty else { return 0 }
        let m = Float(mean)
        var sum: Float = 0
        for v in luma { sum += (v - m) * (v - m) }
        return Double(sum / Float(luma.count)).squareRoot()
    }

    /// How much fine structure there is: low when it is blurred.
    var detail: Double {
        guard width > 2, height > 2 else { return 0 }
        var sum: Float = 0
        for y in 1..<(height - 1) {
            for x in 1..<(width - 1) {
                let i = y * width + x
                let around = luma[i - 1] + luma[i + 1] + luma[i - width] + luma[i + width]
                sum += abs(4 * luma[i] - around)
            }
        }
        return Double(sum) / Double((width - 2) * (height - 2))
    }

    /// How different another picture of the same size is, 0…1.
    func change(to o: Glance) -> Double {
        guard o.luma.count == luma.count, !luma.isEmpty else { return 1 }
        var sum: Float = 0
        for i in luma.indices { sum += abs(luma[i] - o.luma[i]) }
        return Double(sum) / Double(luma.count)
    }

    /// Brightness in a part of it (0…1 from the top left), place by place.
    func values(_ a: Vec2, _ b: Vec2) -> [Float] {
        let x0 = Int(a.x * Double(width)).clamped(0, width - 1), x1 = Int(b.x * Double(width)).clamped(0, width - 1), y0 = Int(a.y * Double(height)).clamped(0, height - 1), y1 = Int(b.y * Double(height)).clamped(0, height - 1)
        guard x1 >= x0, y1 >= y0 else { return [] }
        return (y0...y1).flatMap { y in luma[(y * width + x0)...(y * width + x1)] }
    }

    /// The average brightness there, and how light its light and how dark its dark places are.
    func tone(_ a: Vec2, _ b: Vec2) -> (mean: Double, dark: Double, light: Double)? {
        let v = values(a, b).sorted()
        guard !v.isEmpty else { return nil }
        return (Double(v.reduce(0, +)) / Double(v.count), Double(v[v.count / 10]), Double(v[v.count - 1 - v.count / 10]))
    }
}
