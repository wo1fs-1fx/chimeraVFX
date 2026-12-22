import Foundation
import Metal
import VFXCore

/// The Metal code that draws looks. It follows ChimeraFX's own renderer (Sources/CCFX) step by step,
/// so a look is the same picture here as in ChimeraFX; the tests compare the two.
enum LookShaders {
    private static let library = Result { try GPU.shared.device.makeLibrary(source: Prelude.source + common + color + place + light + detail, options: GPU.options) }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var pipelines: [String: MTLRenderPipelineState] = [:]

    static func pipeline(_ fragment: String, _ format: MTLPixelFormat = .rgba16Float) -> MTLRenderPipelineState {
        let key = "\(fragment)|\(format.rawValue)"
        lock.lock(); defer { lock.unlock() }
        if let p = pipelines[key] { return p }
        do {
            let l = try library.get()
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = l.makeFunction(name: "vs_full")
            d.fragmentFunction = l.makeFunction(name: fragment)
            d.colorAttachments[0].pixelFormat = format
            let p = try GPU.shared.device.makeRenderPipelineState(descriptor: d)
            pipelines[key] = p
            return p
        } catch { fatalError("The look shader \(fragment) did not compile: \(error)") }
    }

    nonisolated(unsafe) private static var kernels: [String: MTLComputePipelineState] = [:]

    static func kernel(_ name: String) -> MTLComputePipelineState {
        lock.lock(); defer { lock.unlock() }
        if let p = kernels[name] { return p }
        do {
            guard let f = try library.get().makeFunction(name: name) else { fatalError("There is no look shader \(name).") }
            let p = try GPU.shared.device.makeComputePipelineState(function: f)
            kernels[name] = p
            return p
        } catch { fatalError("The look shader \(name) did not compile: \(error)") }
    }

    /// What stands in for a table when there is none.
    static let blank: MTLTexture = {
        let d = MTLTextureDescriptor()
        d.textureType = .type3D
        d.pixelFormat = .rgba16Float
        d.usage = .shaderRead
        guard let t = GPU.shared.device.makeTexture(descriptor: d) else { fatalError("out of graphics memory") }
        return t
    }()

    private static let common = """
    // Where the picture lies in its texture, in pixels, and what sizes are measured with.
    struct At { float2 origin; float2 size; float unit; float scale; float2 spare; };

    // What a shader returns for a picture of halves. Left to itself the GPU cuts numbers off when it stores them,
    // and every step would make the picture a little darker.
    struct Rounded {
      half4 color [[color(0)]];
      Rounded(float4 c) : color(half4(c)) {}
      Rounded(float c) : color(half4(half(c))) {}
    };

    static float2 cell(float4 position, constant At &at) { return position.xy - at.origin; }        // pixels from the picture's corner
    static float2 across(float4 position, constant At &at) { return cell(position, at) / at.size; }  // 0…1 across the picture

    """

    private static let color = """
    // The engine's pictures hold video values, ChimeraFX works with sRGB: a little different numbers for the same light. This is the
    // curve macOS shows video with. The Studio gets its picture through it as well, so a look is the same there and on the clip.
    static float3 lightOf(float3 video) { video = max(video, 0.0); return max(video / 16.0, pow(video, 1.9609375)); }
    static float3 videoOf(float3 light) { light = max(light, 0.0); return min(light * 16.0, pow(light, 1.0 / 1.9609375)); }
    static float3 opened(float4 c) { return c.a > 0.0 ? c.rgb / c.a : float3(0.0); }

    // Where a linear value sits along the side of a look's table: display values fill the first 80 %,
    // what is brighter than white, up to four stops, the rest.
    static float3 tablePlace(float3 x) {
      float3 bright = 0.8 + 0.05 * log2(clamp(x, 1.0, 16.0));
      return select(bright, 0.8 * toGamma(min(x, 1.0)), x <= 1.0);
    }

    // Reads a table between its points. Each little cube is cut into six tetrahedra along its gray diagonal,
    // which keeps grays gray.
    static float3 tableColor(texture3d<float> t, float3 place) {
      float last = float(t.get_width() - 1);
      float3 p = place * last;
      uint3 i = min(uint3(p), uint3(last - 1.0));
      float3 f = p - float3(i);
      uint3 a, b;
      float4 w;
      if (f.r > f.g) {
        if (f.g > f.b)      { a = uint3(1, 0, 0); b = uint3(1, 1, 0); w = float4(1.0 - f.r, f.r - f.g, f.g - f.b, f.b); }
        else if (f.r > f.b) { a = uint3(1, 0, 0); b = uint3(1, 0, 1); w = float4(1.0 - f.r, f.r - f.b, f.b - f.g, f.g); }
        else                { a = uint3(0, 0, 1); b = uint3(1, 0, 1); w = float4(1.0 - f.b, f.b - f.r, f.r - f.g, f.g); }
      } else {
        if (f.b > f.g)      { a = uint3(0, 0, 1); b = uint3(0, 1, 1); w = float4(1.0 - f.b, f.b - f.g, f.g - f.r, f.r); }
        else if (f.b > f.r) { a = uint3(0, 1, 0); b = uint3(0, 1, 1); w = float4(1.0 - f.g, f.g - f.b, f.b - f.r, f.r); }
        else                { a = uint3(0, 1, 0); b = uint3(1, 1, 0); w = float4(1.0 - f.g, f.g - f.r, f.r - f.b, f.b); }
      }
      return w.x * t.read(i).rgb + w.y * t.read(i + a).rgb + w.z * t.read(i + b).rgb + w.w * t.read(i + 1).rgb;
    }

    // Opens the picture (to linear light and straight alpha), looks its color up in a table and closes it again: each if asked to.
    // u: opens, has a table, closes, how much of the look shows.
    fragment Rounded look_step(VOut in [[stage_in]], constant float4 &u [[buffer(0)]], constant float &masked [[buffer(1)]],
                              texture2d<float> picture [[texture(0)]], texture2d<float> work [[texture(1)]], texture2d<float> mask [[texture(2)]], texture3d<float> table [[texture(3)]]) {
      uint2 xy = uint2(in.position.xy);
      float4 before = picture.read(xy), c = u.x > 0.5 ? float4(lightOf(opened(before)), saturate(before.a)) : work.read(xy);
      if (u.y > 0.5) c.rgb = tableColor(table, tablePlace(c.rgb));
      if (u.z < 0.5) return c;
      float k = u.w * (masked > 0.5 ? mask.read(xy).r : 1.0);
      if (k <= 0.0) return before;
      // Less than all of it is mixed in ChimeraFX's display values, as its own Strength is.
      if (k < 1.0) {
        c = mix(premul(toGamma(lightOf(opened(before))), before.a), premul(toGamma(c.rgb), c.a), k);
        c.rgb = toLinear(opened(c));
      }
      return premul(videoOf(c.rgb), c.a);
    }

    // The look's strength, mixed in display values, before the tools that finish the picture.
    fragment Rounded look_flatten(VOut in [[stage_in]], constant float *p [[buffer(1)]], texture2d<float> work [[texture(0)]], texture2d<float> picture [[texture(1)]]) {
      uint2 xy = uint2(in.position.xy);
      float4 c = work.read(xy);
      float3 shown = saturate(toGamma(c.rgb));
      if (p[0] < 1.0) shown = mix(saturate(toGamma(lightOf(opened(picture.read(xy))))), shown, p[0]);
      return float4(toLinear(shown), c.a);
    }

    // Linear light to the display values passes are stacked in, and back.
    fragment Rounded look_shown(VOut in [[stage_in]], texture2d<float> work [[texture(0)]]) {
      float4 c = work.read(uint2(in.position.xy));
      return float4(saturate(toGamma(c.rgb)), c.a);
    }
    fragment Rounded look_seen(VOut in [[stage_in]], texture2d<float> stack [[texture(0)]]) {
      float4 c = stack.read(uint2(in.position.xy));
      return float4(toLinear(c.rgb), c.a);
    }

    static float lum(float3 c) { return dot(c, float3(0.3, 0.59, 0.11)); }
    static float3 withLum(float3 from, float3 of) {
      float3 c = from + (lum(of) - lum(from));
      float l = lum(c), lo = min3(c.r, c.g, c.b), hi = max3(c.r, c.g, c.b);
      if (lo < 0.0) c = l + (c - l) * (l / (l - lo));
      if (hi > 1.0) c = l + (c - l) * ((1.0 - l) / (hi - l));
      return c;
    }

    // Puts a pass on the ones below it. p: blend mode, opacity.
    fragment Rounded look_layer(VOut in [[stage_in]], constant float *p [[buffer(1)]], texture2d<float> stack [[texture(0)]], texture2d<float> top [[texture(1)]]) {
      uint2 xy = uint2(in.position.xy);
      float4 below = stack.read(xy), c = top.read(xy);
      float3 b = below.rgb, t = saturate(toGamma(c.rgb)), r = t;
      switch (int(p[0])) {
        case 1: r = b * t; break;
        case 2: r = b + t - b * t; break;
        case 3: r = select(1.0 - 2.0 * (1.0 - b) * (1.0 - t), 2.0 * b * t, b <= 0.5); break;
        case 4: r = select(2.0 * b * (1.0 - t) + sqrt(b) * (2.0 * t - 1.0), 2.0 * b * t + b * b * (1.0 - 2.0 * t), t <= 0.5); break;
        case 5: r = withLum(b, t); break;
        case 6: r = withLum(t, b); break;
      }
      return float4(saturate(mix(b, r, p[1])), mix(below.a, c.a, p[1]));
    }

    """
}
