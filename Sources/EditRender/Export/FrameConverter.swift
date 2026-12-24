import CoreVideo
import EditCore
import Foundation
import Metal

/// Turns finished frames into exactly what encoders and files take, in one step on the GPU: the right matrix, range and
/// alpha. Whatever comes after it only has to store the numbers, so colors arrive as they are on screen.
final class FrameConverter: @unchecked Sendable {
    enum Layout {
        /// 4:2:0 in 8 and 10 bits, 4:2:2 in 16.
        case yuv420, yuv420ten, yuv422
        /// 4:4:4 in 16 bits with straight alpha.
        case ayuv
        /// Straight RGBA in 8 (dithered or rounded) and 16 bits.
        case rgba8, plain8, rgba16

        var pixelFormat: OSType {
            switch self {
            case .yuv420: return kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            case .yuv420ten: return kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
            case .yuv422: return kCVPixelFormatType_422YpCbCr16BiPlanarVideoRange
            case .ayuv: return kCVPixelFormatType_4444AYpCbCr16
            default: return kCVPixelFormatType_32BGRA
            }
        }

        /// Memory for a pixel.
        var bits: Int {
            switch self { case .yuv420: return 12; case .yuv420ten: return 24; case .yuv422, .rgba8, .plain8: return 32; case .ayuv, .rgba16: return 64 }
        }
    }

    private struct Uniforms {
        var place = SIMD4<Int32>.zero, form = SIMD4<Int32>.zero
        var back = SIMD4<Float>.zero, levels = SIMD4<Float>.zero, store = SIMD4<Float>.zero
    }

    let layout: Layout
    private let plan: ExportPlan
    private let noise: MTLTexture
    private let pipeline: MTLComputePipelineState

    init(_ layout: Layout, _ plan: ExportPlan, _ engine: RenderEngine) throws {
        self.layout = layout
        self.plan = plan
        noise = engine.blueNoise
        let name: String
        switch layout {
        case .yuv420, .yuv420ten, .yuv422: name = "toPlanes"
        case .ayuv, .rgba8, .plain8, .rgba16: name = "toStraight"
        }
        guard let f = try FrameConverter.library.get().makeFunction(name: name) else { throw CommandError("The export shaders are incomplete.") }
        pipeline = try engine.gpu.device.makeComputePipelineState(function: f)
    }

    private static let library = Result { try GPU.shared.device.makeLibrary(source: source, options: nil) }

    /// Converts a frame into the planes of a pixel buffer.
    func convert(_ picture: MTLTexture, into b: CVPixelBuffer, _ commands: MTLCommandBuffer) throws {
        guard let s = CVPixelBufferGetIOSurface(b)?.takeUnretainedValue() else { throw CommandError("The export ran out of video memory.") }
        func plane(_ i: Int, _ f: MTLPixelFormat, _ w: Int, _ h: Int) throws -> MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: w, height: h, mipmapped: false)
            d.usage = .shaderWrite
            guard let t = picture.device.makeTexture(descriptor: d, iosurface: s, plane: i) else { throw CommandError("The export ran out of video memory.") }
            return t
        }
        let w = plan.width, h = plan.height
        switch layout {
        case .yuv420: try encode(picture, [plane(0, .r8Unorm, w, h), plane(1, .rg8Unorm, w / 2, h / 2)], commands)
        case .yuv420ten: try encode(picture, [plane(0, .r16Unorm, w, h), plane(1, .rg16Unorm, w / 2, h / 2)], commands)
        case .yuv422: try encode(picture, [plane(0, .r16Unorm, w, h), plane(1, .rg16Unorm, w / 2, h)], commands)
        default: try encode(picture, [plane(0, .rgba16Unorm, w, h)], commands)
        }
    }

    /// Converts a frame into textures: luma and chroma, or one with everything.
    func encode(_ picture: MTLTexture, _ out: [MTLTexture], _ commands: MTLCommandBuffer) throws {
        guard let e = commands.makeComputeCommandEncoder() else { throw CommandError("The graphics processor is not available.") }
        var u = Uniforms()
        u.place = SIMD4(Int32(plan.x), Int32(plan.y), Int32(plan.width), Int32(plan.height))
        let b = plan.comp.background
        // Around a picture that doesn't fill the frame; over black when the background is see-through itself.
        u.back = plan.transparent ? .zero : SIMD4(Float(b.r * b.a), Float(b.g * b.a), Float(b.b * b.a), 1)
        var steps = (1, 1)
        // Black and the size of the range, for luma and chroma; then what a step is in the texture, and whether to dither.
        switch layout {
        case .yuv420: steps = (2, 2); u.levels = SIMD4(16, 219, 128, 224); u.store = SIMD4(1.0 / 255, 1, 0, 0)
        case .yuv420ten: steps = (2, 2); u.levels = SIMD4(64, 876, 512, 896); u.store = SIMD4(64.0 / 65535, 1, 0, 0)
        case .yuv422: steps = (2, 1); u.levels = SIMD4(4096, 56064, 32768, 57344); u.store = SIMD4(1.0 / 65535, 0, 0, 0)
        case .ayuv: u.levels = SIMD4(4096, 56064, 32768, 57344); u.store = SIMD4(1.0 / 65535, 0, 1, 0)
        case .rgba8: u.levels = SIMD4(0, 255, 0, 0); u.store = SIMD4(1.0 / 255, 1, 0, 0)
        case .plain8: u.levels = SIMD4(0, 255, 0, 0); u.store = SIMD4(1.0 / 255, 0, 0, 0)
        case .rgba16: u.levels = SIMD4(0, 65535, 0, 0); u.store = SIMD4(1.0 / 65535, 0, 0, 0)
        }
        u.form = SIMD4(Int32(steps.0), Int32(steps.1), plan.snug ? 1 : 0, plan.transparent ? 1 : 0)
        e.setComputePipelineState(pipeline)
        e.setBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 0)
        e.setTexture(picture, index: 0)
        e.setTexture(noise, index: 1)
        for (i, t) in out.enumerated() { e.setTexture(t, index: 2 + i) }
        let side = pipeline.threadExecutionWidth
        e.dispatchThreads(MTLSize(width: (plan.width + steps.0 - 1) / steps.0, height: (plan.height + steps.1 - 1) / steps.1, depth: 1),
                          threadsPerThreadgroup: MTLSize(width: side, height: max(1, pipeline.maxTotalThreadsPerThreadgroup / side), depth: 1))
        e.endEncoding()
    }

    private static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct U {
      int4 place;     // where the picture starts in the frame, the frame's size
      int4 form;      // columns and rows for each color sample, repeat the edge, see-through
      float4 back;    // the color around the picture
      float4 levels;  // luma black and range, chroma middle and range
      float4 store;   // one step in the texture, dither, YCbCr
    };

    static float4 at(texture2d<float, access::read> t, int2 p, constant U& u) {
      int2 size = int2(t.get_width(), t.get_height()), q = p - u.place.xy;
      if (u.form.z == 0 && (any(q < 0) || any(q >= size))) return u.back;
      float4 c = t.read(uint2(clamp(q, 0, size - 1)));
      return u.form.w == 0 ? float4(c.rgb, 1.0) : c;
    }

    // Rec. 709: luma, blue and red difference.
    static float3 ycc(float3 c) { float y = dot(c, float3(0.2126, 0.7152, 0.0722)); return float3(y, (c.b - y) / 1.8556, (c.r - y) / 1.5748); }

    // Slow gradients get a still blue-noise dither of less than a step, so they don't band. Flat areas and hard edges are only
    // rounded: they stay exact and cost no bits.
    static float soft(texture2d<float, access::read> t, int2 p, constant U& u) {
      if (u.store.y < 0.5) return 0.0;
      float4 c = at(t, p, u);
      constexpr int far[4] = { 1, 5, 14, 40 };
      for (int i = 0; i < 4; i++) {
        int d = far[i];
        float4 a = abs(at(t, p + int2(d, 0), u) - c), b = abs(at(t, p - int2(d, 0), u) - c), e = abs(at(t, p + int2(0, d), u) - c), f = abs(at(t, p - int2(0, d), u) - c);
        float4 m = float4(max3(a.r, a.g, a.b), max3(b.r, b.g, b.b), max3(e.r, e.g, e.b), max3(f.r, f.g, f.b));
        if (any(m > 0.0002 && m < 0.03)) return 1.0;
      }
      return 0.0;
    }

    static float3 rounded(float3 v, float3 noise, float dither, constant U& u) { return floor(v + mix(float3(0.5), noise, dither)) * u.store.x; }

    static float3 grain(texture2d<float, access::read> n, int2 p) {
      return float3(n.read(uint2(p & 127)).r, n.read(uint2((p + int2(53, 17)) & 127)).r, n.read(uint2((p + int2(19, 89)) & 127)).r);
    }

    kernel void toPlanes(texture2d<float, access::read> pic [[texture(0)]], texture2d<float, access::read> noise [[texture(1)]],
                         texture2d<float, access::write> luma [[texture(2)]], texture2d<float, access::write> chroma [[texture(3)]],
                         constant U& u [[buffer(0)]], uint2 id [[thread_position_in_grid]]) {
      int2 steps = u.form.xy, p = int2(id) * steps;
      float dither = soft(pic, p, u);
      float3 sum = 0.0;
      for (int y = 0; y < steps.y; y++) {
        // Color samples sit on the left one of their two columns, halfway between their rows.
        float3 l = at(pic, p + int2(-1, y), u).rgb, m = at(pic, p + int2(0, y), u).rgb, r = at(pic, p + int2(1, y), u).rgb;
        sum += (l + 2.0 * m + r) * 0.25;
        luma.write(float4(rounded(float3(u.levels.x + u.levels.y * ycc(m).x), grain(noise, p + int2(0, y)), dither, u).x), uint2(p + int2(0, y)));
        luma.write(float4(rounded(float3(u.levels.x + u.levels.y * ycc(r).x), grain(noise, p + int2(1, y)), dither, u).x), uint2(p + int2(1, y)));
      }
      float3 c = ycc(sum / float(steps.y));
      float3 v = float3(u.levels.z + u.levels.w * c.yz, 0.0);
      chroma.write(float4(rounded(v, grain(noise, int2(id) + int2(31, 71)), dither, u).xy, 0.0, 0.0), id);
    }

    kernel void toStraight(texture2d<float, access::read> pic [[texture(0)]], texture2d<float, access::read> noise [[texture(1)]], texture2d<float, access::write> out [[texture(2)]],
                           constant U& u [[buffer(0)]], uint2 id [[thread_position_in_grid]]) {
      int2 p = int2(id);
      float4 c = at(pic, p, u);
      float3 rgb = 0.0;
      if (c.a > 0.0001) rgb = c.rgb / c.a;
      else {
        // Clear pixels next to something take its color: no dark fringe when the file is scaled or compressed further.
        float4 s = 0.0;
        for (int r = 1; r <= 8 && s.a <= 0.0; r *= 2) for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) s += at(pic, p + int2(x, y) * r, u);
        if (s.a > 0.0) rgb = s.rgb / s.a;
      }
      rgb = clamp(rgb, 0.0, 1.0);
      float dither = soft(pic, p, u);
      if (u.store.z > 0.5) {
        float3 v = ycc(rgb);
        v = float3(u.levels.x + u.levels.y * v.x, u.levels.z + u.levels.w * v.yz);
        out.write(float4(c.a, rounded(v, float3(0.5), 0.0, u)), id);
      } else out.write(float4(rounded(u.levels.x + u.levels.y * rgb, grain(noise, p), dither, u), c.a), id);
    }
    """
}
