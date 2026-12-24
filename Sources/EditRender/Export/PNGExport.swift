import CoreGraphics
import Foundation
import ImageIO
@preconcurrency import Metal
import EditCore
import UniformTypeIdentifiers

/// One PNG for each frame, in a folder.
enum PNGExport {
    static func run(_ frames: FrameMaker, to folder: URL, name: String, _ tick: (Double) throws -> Void) throws {
        let plan = frames.plan, deep = plan.quality == .best, clear = plan.transparent
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let converter = try FrameConverter(deep ? .rgba16 : .rgba8, plan, frames.engine)
        // Compressing takes most of the time, so every core gets a picture.
        let spare = try Turntable((0..<max(3, ProcessInfo.processInfo.activeProcessorCount + 2)).map { _ in try texture(plan, frames.engine.gpu.device, deep ? .rgba16Unorm : .rgba8Unorm) })
        let workers = DispatchQueue(label: "export.png", qos: .userInitiated, attributes: .concurrent)
        let digits = max(4, String(plan.frames).count)
        // Nobody may still be writing into the folder when it is renamed or removed.
        defer { spare.settle() }
        for n in 0..<plan.frames {
            let far = Double(n) / Double(plan.frames)
            try tick(far)
            let t = try spare.take { try tick(far) }
            let file = folder.appendingPathComponent("\(name)_\(String(format: "%0\(digits)d", n + 1)).png")
            do {
                try frames.draw(n, { try converter.encode($0, [t], $1) }) { error in
                    if let error { return spare.give(t, error) }
                    workers.async { autoreleasepool { spare.give(t, write(t, file, deep: deep, alpha: clear) ? nil : CommandError("Frame \(n + 1) couldn't be saved. Is the disk full?")) } }
                }
            } catch { spare.give(t); throw error }
        }
        try spare.finish { try tick(0.98) }
    }

    static func texture(_ p: ExportPlan, _ d: MTLDevice, _ format: MTLPixelFormat) throws -> MTLTexture {
        let t = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: p.width, height: p.height, mipmapped: false)
        t.usage = [.shaderWrite, .shaderRead]
        t.storageMode = .shared
        guard let out = d.makeTexture(descriptor: t) else { throw CommandError("The export ran out of video memory. Export smaller.") }
        return out
    }

    private static func write(_ t: MTLTexture, _ file: URL, deep: Bool, alpha: Bool) -> Bool {
        let row = t.width * (deep ? 8 : 4)
        var data = Data(count: row * t.height)
        data.withUnsafeMutableBytes { if let p = $0.baseAddress { t.getBytes(p, bytesPerRow: row, from: MTLRegionMake2D(0, 0, t.width, t.height), mipmapLevel: 0) } }
        let info = (alpha ? CGImageAlphaInfo.last : .noneSkipLast).rawValue | (deep ? CGBitmapInfo.byteOrder16Little.rawValue : CGBitmapInfo.byteOrder32Big.rawValue)
        guard let p = CGDataProvider(data: data as CFData),
              let i = CGImage(width: t.width, height: t.height, bitsPerComponent: deep ? 16 : 8, bitsPerPixel: deep ? 64 : 32, bytesPerRow: row, space: RenderEngine.colorSpace, bitmapInfo: CGBitmapInfo(rawValue: info), provider: p, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
              let d = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(d, i, nil)
        return CGImageDestinationFinalize(d)
    }
}
