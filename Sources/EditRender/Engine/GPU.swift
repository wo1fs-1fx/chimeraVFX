import CoreVideo
import EditCore
import Foundation
import Metal

/// The graphics processor: compiled shaders, shared by every renderer in the process.
public final class GPU: @unchecked Sendable {
    public static let shared = GPU()

    public let device: MTLDevice
    let library: MTLLibrary
    private let lock = NSCondition()
    private var pipelines: [String: MTLRenderPipelineState] = [:]
    private var programs: [String: (version: Int, result: Result<EffectProgram, CommandError>)] = [:]
    private var building: Set<String> = []
    /// What an effect on trial is drawn with, by its version.
    private var trials: [Int: EffectProgram] = [:]
    /// Versions of effects from outside that the graphics processor gave up on.
    private var stopped: Set<Int> = [], blamed: [Int: Date] = [:]
    private let ahead = DispatchQueue(label: "chimeraedit.shaders", qos: .userInitiated)

    private init() {
        guard let d = MTLCreateSystemDefaultDevice() else { fatalError("chimeraEDIT needs a Mac with Metal.") }
        device = d
        do {
            library = try d.makeLibrary(source: Prelude.source + CompositeShaders.source, options: GPU.options)
        } catch {
            fatalError("The compositing shaders did not compile: \(error)")
        }
    }

    static var options: MTLCompileOptions {
        let o = MTLCompileOptions()
        o.languageVersion = .version3_1
        return o
    }

    /// A pipeline of the engine's own shaders.
    func pipeline(_ fragment: String, vertex: String = "vs_full", format: MTLPixelFormat = .rgba16Float) -> MTLRenderPipelineState {
        let key = "\(vertex)|\(fragment)|\(format.rawValue)"
        lock.lock(); defer { lock.unlock() }
        if let p = pipelines[key] { return p }
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = library.makeFunction(name: vertex)
        d.fragmentFunction = library.makeFunction(name: fragment)
        d.colorAttachments[0].pixelFormat = format
        do {
            let p = try device.makeRenderPipelineState(descriptor: d)
            pipelines[key] = p
            return p
        } catch {
            fatalError("Pipeline \(key): \(error)")
        }
    }

    /// An effect's shaders, compiled the first time it is used (about 30 ms) and when it was changed. Others who need them meanwhile wait.
    func program(_ def: EffectDef) throws -> EffectProgram {
        lock.lock()
        if stopped.contains(def.version) { lock.unlock(); throw CommandError("\(def.name) kept the graphics processor busy for too long. It is off until chimeraEDIT starts again.") }
        if let p = trials[def.version] { lock.unlock(); return p }
        while building.contains(def.id) { lock.wait() }
        if let p = programs[def.id], p.version == def.version { lock.unlock(); return try p.result.get() }
        building.insert(def.id)
        lock.unlock()
        let r = Result { try EffectProgram(def, device) }.mapError { ($0 as? CommandError) ?? CommandError("\($0)") }
        lock.lock()
        programs[def.id] = (def.version, r)
        building.remove(def.id)
        lock.broadcast()
        lock.unlock()
        return try r.get()
    }

    /// Draws with loops that end after so many rounds.
    func trying(_ def: EffectDef, rounds: Int, _ work: () throws -> Void) throws {
        let p = try EffectProgram(def, device, rounds: rounds)
        lock.withLock { trials[def.version] = p }
        defer { lock.withLock { trials[def.version] = nil } }
        try work()
    }

    /// The graphics processor gave up on a frame with these in it. Once it may have been another program. When it happens again soon they are off:
    /// it would do the same with every frame, and nothing else on the screen moves meanwhile.
    func blame(_ defs: [EffectDef]) {
        lock.withLock { for v in defs.map(\.version) { if let t = blamed.updateValue(Date(), forKey: v), t.timeIntervalSinceNow > -60 { stopped.insert(v) } } }
    }

    func isOff(_ def: EffectDef) -> Bool { lock.withLock { stopped.contains(def.version) } }

    /// Compiles what a project uses in the background, so that playing doesn't stop where an effect shows for the first time.
    func prepare(_ project: Project) {
        let used = Set(project.comps.flatMap(\.clips).flatMap { c in c.effects.map(\.type) + [c.transitionIn, c.transitionOut].compactMap { $0?.type } })
        let new = used.compactMap { EffectRegistry.shared[$0] }.filter { !$0.custom && $0.kind != .audio && !isReady($0) }
        if !new.isEmpty { ahead.async { for d in new { _ = try? self.program(d) } } }
        if project.comps.contains(where: { $0.clips.contains { $0.slowMotion == .opticalFlow } }) { ahead.async { _ = WayTools.shared } }
    }

    func isReady(_ def: EffectDef) -> Bool { lock.lock(); defer { lock.unlock() }; return programs[def.id]?.version == def.version }

    /// Compiles an effect now and reports what is wrong with its shader, if anything.
    public func check(_ def: EffectDef) -> String? {
        do { _ = try program(def); return nil } catch { return "\(error)" }
    }
}

/// An effect's compiled steps.
final class EffectProgram: @unchecked Sendable {
    let def: EffectDef
    /// One for each pass; nil for passes the engine does itself (blurs).
    let steps: [MTLRenderPipelineState?]

    init(_ def: EffectDef, _ device: MTLDevice, rounds: Int = Leash.most) throws {
        self.def = def
        var functions: [Int: String] = [:]
        for (i, p) in def.passes.enumerated() { if case .shader(let f) = p.work { functions[i] = f } }
        guard !functions.isEmpty else { steps = def.passes.map { _ in nil }; return }
        guard def.passes.count <= 8 else { throw CommandError("\(def.id): an effect can have at most 8 steps") }
        if def.foreign {
            if let no = Leash.refusal(def.shader) { throw CommandError("\(def.id): \(no)") }
            guard def.allParams.count <= Leash.settings else { throw CommandError("\(def.id): an effect can have at most \(Leash.settings) settings") }
        }
        var source = Prelude.source + EffectProgram.settings(def.allParams) + (def.foreign ? Leash.loops(rounds) : "") + "\n#line 1 \"\(def.id)\"\n" + def.shader
        for (i, f) in functions.sorted(by: { $0.key < $1.key }) { source += Prelude.entry(i, f) }
        let lib: MTLLibrary
        do { lib = try device.makeLibrary(source: source, options: GPU.options) } catch {
            let text = (error as NSError).localizedDescription
            let lines = text.components(separatedBy: "\n").filter { $0.contains("error:") }
            throw CommandError("\(def.id): the shader does not compile: " + (lines.isEmpty ? text : lines.prefix(6).joined(separator: " | ")))
        }
        steps = try def.passes.indices.map { i in
            guard functions[i] != nil else { return nil }
            let d = MTLRenderPipelineDescriptor()
            d.label = def.id
            d.vertexFunction = lib.makeFunction(name: "vs_full")
            d.fragmentFunction = lib.makeFunction(name: "step_\(i)")
            d.colorAttachments[0].pixelFormat = .rgba16Float
            return try device.makeRenderPipelineState(descriptor: d)
        }
    }

    /// `struct P` with a member for each setting, and the function that fills it from the packed values.
    static func settings(_ specs: [ParamSpec]) -> String {
        var members = "", loads = ""
        for (i, s) in specs.enumerated() {
            let name = EffectProgram.member(s.id)
            switch s.kind {
            case .number where s.integer, .choice: members += "  int \(name);\n"; loads += "  p.\(name) = int(raw[\(i)].x + 0.5 * sign(raw[\(i)].x));\n"
            case .number, .angle: members += "  float \(name);\n"; loads += "  p.\(name) = raw[\(i)].x;\n"
            case .toggle: members += "  bool \(name);\n"; loads += "  p.\(name) = raw[\(i)].x > 0.5;\n"
            case .point: members += "  float2 \(name);\n"; loads += "  p.\(name) = raw[\(i)].xy;\n"
            case .color: members += "  float4 \(name);\n"; loads += "  p.\(name) = raw[\(i)];\n"
            // Curves are read with fx.curve(row, x): the setting itself is the row.
            case .curve: members += "  int \(name);\n"; loads += "  p.\(name) = int(raw[\(i)].x);\n"
            case .text, .font, .outline, .lut, .media, .look: break
            }
        }
        if members.isEmpty { members = "  float none_;\n"; loads = "  p.none_ = 0.0;\n" }
        return "\nstruct P {\n\(members)};\nstatic P loadP(constant float4* raw) {\n  P p;\n\(loads)  return p;\n}\n"
    }

    /// Words Metal keeps for itself get an underscore: a setting called "half" is `p.half_`.
    static func member(_ id: String) -> String {
        ["half", "float", "int", "bool", "char", "short", "long", "uint", "sampler", "texture", "constant", "device", "thread", "fragment", "vertex", "kernel", "using", "namespace", "struct", "const", "static",
         "if", "else", "for", "while", "do", "return", "switch", "case", "default", "break", "continue", "this", "new", "delete", "class", "public", "private", "template", "operator", "union", "enum",
         "signed", "unsigned", "void", "auto", "register", "volatile", "goto", "sizeof", "typedef", "inline", "true", "false", "and", "or", "not", "xor"].contains(id) ? id + "_" : id
    }

    /// The settings as shaders get them: % becomes 0…1, degrees become radians, reference pixels become pixels of this render.
    static func pack(_ v: ParamValues, _ specs: [ParamSpec], px: Double) -> [SIMD4<Float>] {
        var out: [SIMD4<Float>] = []
        var row = 0
        for s in specs {
            let k: Double = s.unit == .percent ? 0.01 : (s.unit == .degrees ? .pi / 180 : (s.unit == .px ? px : 1))
            let x = v.values[s.id] ?? s.def
            switch s.kind {
            case .number, .angle: out.append(SIMD4(Float(x.number * k), 0, 0, 0))
            case .toggle: out.append(SIMD4(x.bool ? 1 : 0, 0, 0, 0))
            case .choice: out.append(SIMD4(Float(s.optionIndex(x)), 0, 0, 0))
            case .point: let p = x.point; out.append(SIMD4(Float(p.x * k), Float(p.y * k), 0, 0))
            case .color: let c = x.color; out.append(SIMD4(Float(c.r), Float(c.g), Float(c.b), Float(c.a)))
            case .curve: out.append(SIMD4(Float(row), 0, 0, 0)); row += 1
            default: out.append(.zero)
            }
        }
        if out.isEmpty { out.append(.zero) }
        return out
    }
}
