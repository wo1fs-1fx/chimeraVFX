import Accelerate
import AVFoundation
import CoreGraphics
import EditCore
import Foundation
import os
import QuartzCore
import Vision

extension Analysis {
    /// What can be told about a picture, for agents that can't look at it.
    public struct Seen: Sendable, Hashable, Codable {
        public struct Label: Sendable, Hashable, Codable {
            public let name: String
            /// 0…1
            public let confidence: Double
        }
        /// What it shows, most certain first: "owl", "beach", "night sky".
        public var labels: [Label] = []
        /// What can be read in it, from top to bottom.
        public var text: [String] = []
        public var faces = 0
        public var people = 0
        /// Its main colors as hex, the most common first.
        public var colors: [String] = []
        /// 0 black … 1 white.
        public var brightness = 0.0
        /// 0 blurred … 1 perfectly sharp, by its sharpest edges: a face in focus before a soft background is sharp.
        public var sharpness = 0.0
        /// 0…1: how good it looks, by composition and light. Nil on macOS 14.
        public var appeal: Double?
        /// Where the eye goes first, in parts of the width and height from the top left.
        public var focus = [0.5, 0.5]

        /// All of it in one line.
        public var summary: String {
            var parts = [labels.isEmpty ? "nothing recognized" : labels.prefix(5).map(\.name).joined(separator: ", ")]
            if faces > 0 { parts.append(faces == 1 ? "1 face" : "\(faces) faces") } else if people > 0 { parts.append(people == 1 ? "1 person" : "\(people) people") }
            if !text.isEmpty { parts.append("text “\(text.prefix(3).joined(separator: " / "))”") }
            parts.append(brightness < 0.25 ? "dark" : brightness > 0.75 ? "bright" : "medium light")
            parts.append(sharpness < 0.3 ? "blurred" : sharpness < 0.55 ? "a little soft" : "sharp")
            if !colors.isEmpty { parts.append(colors.prefix(3).joined(separator: " ")) }
            return parts.joined(separator: "; ")
        }
    }

    /// What a picture shows, in a few words, most certain first ("beach", "person", "dog"), with any text that can be read in it.
    public static func describe(_ image: CGImage) -> (labels: [String], text: [String], faces: Int) {
        let s = see(image)
        return (s.labels.map(\.name), s.text, s.faces)
    }

    /// Looks at a picture: what is in it, what can be read, its colors, light and sharpness. Takes about a tenth of a second.
    public static func see(_ image: CGImage) -> Seen {
        var out = Seen()
        let classify = VNClassifyImageRequest(), read = VNRecognizeTextRequest(), faces = VNDetectFaceRectanglesRequest(), people = VNDetectHumanRectanglesRequest(), eye = VNGenerateAttentionBasedSaliencyImageRequest()
        read.recognitionLevel = .accurate
        read.automaticallyDetectsLanguage = true
        read.minimumTextHeight = 0.02
        people.upperBodyOnly = true
        var requests: [VNRequest] = [classify, read, faces, people, eye]
        var beauty: VNRequest?
        if #available(macOS 15.0, *) { let b = VNCalculateImageAestheticsScoresRequest(); beauty = b; requests.append(b) }
        ask(requests, image)

        out.labels = words(classify.results ?? [])
        out.text = (read.results ?? []).sorted { $0.boundingBox.maxY > $1.boundingBox.maxY }.compactMap { r in
            guard let t = r.topCandidates(1).first, t.confidence > 0.4 else { return nil }
            let s = t.string.trimmingCharacters(in: .whitespacesAndNewlines)
            return s.count > 1 ? s : nil
        }
        out.faces = (faces.results ?? []).filter { $0.confidence > 0.5 }.count
        out.people = max(out.faces, (people.results ?? []).filter { $0.confidence > 0.5 }.count)
        out.focus = focus(faces, eye)
        if #available(macOS 15.0, *), let b = (beauty as? VNCalculateImageAestheticsScoresRequest)?.results?.first { out.appeal = round2((Double(b.overallScore) + 1) / 2) }
        (out.colors, out.brightness) = colors(image)
        out.sharpness = round2(sharpness(image))
        return out
    }

    /// Only where the eye goes first, which is a lot quicker.
    public static func focus(_ image: CGImage) -> [Double] {
        let faces = VNDetectFaceRectanglesRequest(), eye = VNGenerateAttentionBasedSaliencyImageRequest()
        ask([faces, eye], image)
        return focus(faces, eye)
    }

    /// Until when it isn't worth asking twice.
    private static let tired = OSAllocatedUnfairLock(initialState: 0.0)

    /// Lets Vision look at a picture. One question that fails doesn't keep the others from being answered. Now and then one fails because other programs
    /// keep the Mac's neural engine or its memory busy, and is answered a moment later.
    private static func ask(_ requests: [VNRequest], _ image: CGImage) {
        let handler = VNImageRequestHandler(cgImage: image)
        for r in requests where (try? handler.perform([r])) == nil && CACurrentMediaTime() > tired.withLock({ $0 }) {
            Thread.sleep(forTimeInterval: 0.15)
            if (try? handler.perform([r])) == nil { tired.withLock { $0 = CACurrentMediaTime() + 30 } }
        }
    }

    /// The largest face, or else the middle of what stands out most.
    private static func focus(_ faces: VNDetectFaceRectanglesRequest, _ eye: VNGenerateAttentionBasedSaliencyImageRequest) -> [Double] {
        if let b = (faces.results ?? []).max(by: { $0.boundingBox.width < $1.boundingBox.width })?.boundingBox { return [round2(Double(b.midX)), round2(1 - Double(b.midY))] }
        guard let r = eye.results?.first, CVPixelBufferGetPixelFormatType(r.pixelBuffer) == kCVPixelFormatType_OneComponent32Float else { return [0.5, 0.5] }
        // The box around it is often much wider than the thing, so what counts is how strongly each spot of it draws the eye.
        let box = r.salientObjects?.max { $0.confidence < $1.confidence }?.boundingBox ?? CGRect(x: 0, y: 0, width: 1, height: 1), map = r.pixelBuffer
        CVPixelBufferLockBaseAddress(map, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(map, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(map) else { return [0.5, 0.5] }
        let w = CVPixelBufferGetWidth(map), h = CVPixelBufferGetHeight(map), row = CVPixelBufferGetBytesPerRow(map)
        var spots: [(x: Double, y: Double, heat: Double)] = []
        for y in 0..<h {
            let line = (base + y * row).assumingMemoryBound(to: Float.self), down = (Double(y) + 0.5) / Double(h)
            for x in 0..<w { let across = (Double(x) + 0.5) / Double(w); if box.contains(CGPoint(x: across, y: 1 - down)) { spots.append((across, down, Double(line[x]))) } }
        }
        let least = (spots.map(\.heat).max() ?? 0) / 2, hot = spots.filter { $0.heat >= least }, sum = hot.reduce(0) { $0 + $1.heat }
        guard sum > 0 else { return [0.5, 0.5] }
        return [round2(hot.reduce(0) { $0 + $1.x * $1.heat } / sum), round2(hot.reduce(0) { $0 + $1.y * $1.heat } / sum)]
    }

    private static func round2(_ x: Double) -> Double { (x * 100).rounded() / 100 }

    // MARK: Words

    /// Words that fit almost everything, or that only the makers of the list understand.
    private static let vague: Set<String> = [
        "outdoor", "structure", "liquid", "land", "material", "conveyance", "container", "consumer_electronics", "housewares", "machine", "textile", "raw_glass", "wood_processed", "frozen", "water_body",
        "arthropods", "ungulates", "celestial_body", "celestial_body_other", "utensil", "recreation", "entertainer", "waterways", "watercraft", "engine_vehicle", "raptor", "mollusk", "decoration", "headgear", "tableware",
    ]
    /// Only worth saying when nothing more exact is known.
    private static let broad: Set<String> = ["animal", "mammal", "plant", "food", "vehicle", "sport", "clothing", "furniture", "appliance", "fruit", "vegetable", "dessert", "drink", "toy", "tool", "music", "canine", "feline", "office_supplies", "sports_equipment"]
    private static let plain: [String: String] = [
        "adult": "person", "interior_room": "room", "house_single": "house", "road_other": "road", "chair_other": "chair", "snake_other": "snake", "candy_other": "candy", "glove_other": "glove", "train_real": "train", "train_toy": "toy train",
        "adult_cat": "cat", "wood_natural": "wood", "crane_construction": "crane", "cricket_sport": "cricket", "sunset_sunrise": "sunset or sunrise",
    ]

    private static func words(_ all: [VNClassificationObservation]) -> [Seen.Label] {
        let sure = all.filter { $0.confidence > 0.3 && $0.hasMinimumRecall(0.01, forPrecision: 0.8) }
        let some = sure.isEmpty ? all.filter { $0.confidence > 0.12 } : sure
        // A word for a group has the confidence of its best member and comes before it: “animal, bird, owl”. The exact one should be first.
        let exact = some.enumerated().sorted { a, b in
            let d = a.element.confidence - b.element.confidence
            return abs(d) > 0.0005 ? d > 0 : a.offset > b.offset
        }.map(\.element)
        var seen = Set<String>(), out: [Seen.Label] = []
        for o in exact where !vague.contains(o.identifier) {
            let c = Double(o.confidence)
            if broad.contains(o.identifier), out.contains(where: { abs($0.confidence - c) < 0.01 }) { continue }
            let name = plain[o.identifier] ?? o.identifier.replacingOccurrences(of: "_", with: " ")
            if seen.insert(name).inserted { out.append(Seen.Label(name: name, confidence: c)) }
        }
        return out.prefix(10).map { Seen.Label(name: $0.name, confidence: round2($0.confidence)) }
    }

    // MARK: Colors

    /// The main colors, and how bright it is altogether.
    static func colors(_ image: CGImage) -> (hex: [String], brightness: Double) {
        let n = 64
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let c = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let px = c.data?.assumingMemoryBound(to: UInt8.self) else { return ([], 0) }
        c.interpolationQuality = .medium
        c.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
        // Oklab, by Björn Ottosson: distances in it are distances for the eye.
        func linear(_ v: UInt8) -> Double { let x = Double(v) / 255; return x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
        let table = (0..<256).map { linear(UInt8($0)) }
        var lab: [SIMD3<Double>] = []
        for i in 0..<n * n where px[i * 4 + 3] > 127 {
            lab.append(oklab(table[Int(px[i * 4])], table[Int(px[i * 4 + 1])], table[Int(px[i * 4 + 2])]))
        }
        guard !lab.isEmpty else { return ([], 0) }
        func far(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double { let d = a - b; return (d * d).sum() }

        // Groups of like colors: each new one begins at the color farthest from those before.
        var middles = [lab.reduce(SIMD3(repeating: 0), +) / Double(lab.count)]
        while middles.count < 8, let next = lab.max(by: { a, b in (middles.map { far(a, $0) }.min() ?? 0) < (middles.map { far(b, $0) }.min() ?? 0) }) { middles.append(next) }
        var counts = [Int](repeating: 0, count: middles.count)
        for _ in 0..<10 {
            var sums = [SIMD3<Double>](repeating: SIMD3(repeating: 0), count: middles.count)
            counts = [Int](repeating: 0, count: middles.count)
            for p in lab {
                var best = 0, d = Double.infinity
                for (k, m) in middles.enumerated() { let f = far(p, m); if f < d { d = f; best = k } }
                sums[best] += p; counts[best] += 1
            }
            for k in middles.indices where counts[k] > 0 { middles[k] = sums[k] / Double(counts[k]) }
        }
        // The same color twice is one.
        var main: [(color: SIMD3<Double>, count: Int)] = []
        for k in middles.indices.sorted(by: { counts[$0] > counts[$1] }) where counts[k] > 0 {
            if let i = main.firstIndex(where: { far($0.color, middles[k]) < 0.006 }) {
                let all = main[i].count + counts[k]
                main[i] = ((main[i].color * Double(main[i].count) + middles[k] * Double(counts[k])) / Double(all), all)
            } else { main.append((middles[k], counts[k])) }
        }
        let least = lab.count / 33
        return (main.sorted { $0.count > $1.count }.filter { $0.count >= least }.prefix(5).map { hex($0.color) }, round2(lab.map(\.x).reduce(0, +) / Double(lab.count)))
    }

    private static func oklab(_ r: Double, _ g: Double, _ b: Double) -> SIMD3<Double> {
        let l: Double = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m: Double = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s: Double = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        let light: Double = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
        let red: Double = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
        let yellow: Double = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        return SIMD3(light, red, yellow)
    }

    private static func hex(_ c: SIMD3<Double>) -> String {
        let l0: Double = c.x + 0.3963377774 * c.y + 0.2158037573 * c.z
        let m0: Double = c.x - 0.1055613458 * c.y - 0.0638541728 * c.z
        let s0: Double = c.x - 0.0894841775 * c.y - 1.2914855480 * c.z
        let l = l0 * l0 * l0, m = m0 * m0 * m0, s = s0 * s0 * s0
        let r: Double = 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s
        let g: Double = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s
        let b: Double = -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
        func code(_ v: Double) -> String {
            let x: Double = max(0, min(1, v)), curve: Double = 1.055 * pow(x, 1 / 2.4) - 0.055
            return String(format: "%02X", Int(((x <= 0.0031308 ? x * 12.92 : curve) * 255).rounded()))
        }
        return "#" + code(r) + code(g) + code(b)
    }

    // MARK: Sharpness

    /// From the width of the edges: a little more blur flattens sharp edges, and hardly changes soft ones.
    static func sharpness(_ image: CGImage) -> Double {
        let w = min(1280, image.width), h = max(1, Int((Double(image.height) * Double(w) / Double(max(1, image.width))).rounded()))
        guard w > 32, h > 32 else { return 0 }
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue), let gray = c.data?.assumingMemoryBound(to: UInt8.self) else { return 0 }
        c.interpolationQuality = .high
        c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        var x = [Float](repeating: 0, count: w * h)
        vDSP_vfltu8(gray, 1, &x, 1, vDSP_Length(x.count))
        return sharpness(x, w, h)
    }

    /// `x`: brightness 0…255.
    static func sharpness(_ x: [Float], _ w: Int, _ h: Int) -> Double {
        let a = slope(blurred(x, w, h, 1), w, h), b = slope(blurred(x, w, h, 2), w, h)
        guard let some = quantile(a.size, 0.5), let strong = quantile(a.size, 0.97) else { return 0 }
        // Only clear edges: noise is as fine as sharpness.
        let least = max(3, some * 4, strong)
        var widths: [Float] = []
        for y in 2..<h - 2 {
            let row = y * w
            for i in row + 2..<row + w - 2 where a.size[i] > least {
                let step = abs(a.x[i]) > abs(a.y[i]) ? 1 : w
                guard a.size[i] >= a.size[i - step], a.size[i] >= a.size[i + step], b.size[i] > 0 else { continue }
                let r = a.size[i] / b.size[i], r2 = r * r
                widths.append(r2 <= 1.02 ? 14 : sqrtf(max(0, (4 - r2) / (r2 - 1))))
            }
        }
        guard widths.count > 60, let edge = quantile(widths, 0.25) else { return 0 }
        // In points of a picture 1280 wide.
        let width = Double(edge) * 1280 / Double(w)
        return 1 / (1 + pow(width / 1.6, 2))
    }

    private static func quantile(_ x: [Float], _ p: Double) -> Float? {
        guard !x.isEmpty else { return nil }
        // A few thousand are enough to know.
        let step = max(1, x.count / 20_000), some = stride(from: 0, to: x.count, by: step).map { x[$0] }.sorted()
        return some[min(some.count - 1, Int(Double(some.count) * p))]
    }

    private static func blurred(_ x: [Float], _ w: Int, _ h: Int, _ sigma: Double) -> [Float] {
        let r = Int((sigma * 3).rounded(.up)), wide: Double = 2 * sigma * sigma
        let raw = (-r...r).map { i -> Double in let d = Double(i); return exp(-d * d / wide) }
        let sum = raw.reduce(0, +), kernel = raw.map { v -> Float in Float(v / sum) }
        var from = x, to = x
        from.withUnsafeMutableBytes { f in to.withUnsafeMutableBytes { t in
            var s = vImage_Buffer(data: f.baseAddress, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: w * 4), d = vImage_Buffer(data: t.baseAddress, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: w * 4)
            vImageSepConvolve_PlanarF(&s, &d, nil, 0, 0, kernel, UInt32(kernel.count), kernel, UInt32(kernel.count), 0, 0, vImage_Flags(kvImageEdgeExtend))
        } }
        return to
    }

    private static func slope(_ x: [Float], _ w: Int, _ h: Int) -> (x: [Float], y: [Float], size: [Float]) {
        var dx = [Float](repeating: 0, count: x.count), dy = dx, size = dx
        x.withUnsafeBufferPointer { p in
            guard let p = p.baseAddress else { return }
            dx.withUnsafeMutableBufferPointer { vDSP_vsub(p, 1, p + 2, 1, $0.baseAddress! + 1, 1, vDSP_Length(x.count - 2)) }
            dy.withUnsafeMutableBufferPointer { vDSP_vsub(p, 1, p + 2 * w, 1, $0.baseAddress! + w, 1, vDSP_Length(x.count - 2 * w)) }
        }
        vDSP_vdist(dx, 1, dy, 1, &size, 1, vDSP_Length(x.count))
        return (dx, dy, size)
    }
}
