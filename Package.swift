// swift-tools-version:5.9
//
// chimeraVFX: a layer-based video editor with keyframed motion and effects, for people and
// local AI agents.
//
//   VFXCore          the project model, keyframes, timeline edits and expressions (Foundation only)
//   VFXEffects       the effect, transition and preset library: data plus Metal shader text
//   VFXRender        decoding, Metal compositing, text, audio, analysis and export
//   VFXAgent         the commands people's scripts and AI agents use, project files, the local web API
//   ChimeraVFXApp    the native macOS app (AppKit + SwiftUI), with the local agent server
//   VFXCLI           `chimeravfx`: the command line and MCP server agents use
//   FXLab            `fxlab`: draws and measures effects while they are being written
//   CCFX             ChimeraFX's own renderer (C++), only for tests: the looks drawn here are compared with it
//
// Build the app with scripts/build-app.sh; it lands in dist/chimeraVFX.app.
import PackageDescription

// Warns when a single expression is slow to compile, before a few of them make every build slow.
let checks: [SwiftSetting] = [.unsafeFlags(["-Xfrontend", "-warn-long-expression-type-checking=400"], .when(configuration: .debug))]

let package = Package(
    name: "chimeraVFX",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "ChimeraVFXApp", targets: ["ChimeraVFXApp"]),
        .executable(name: "chimeravfx", targets: ["VFXCLI"]),
        .executable(name: "fxlab", targets: ["FXLab"]),
        .library(name: "VFXCore", targets: ["VFXCore"]),
    ],
    targets: [
        .target(name: "VFXCore", swiftSettings: checks),
        .target(name: "VFXEffects", dependencies: ["VFXCore"], swiftSettings: checks),
        .target(name: "VFXRender", dependencies: ["VFXCore", "VFXEffects"], swiftSettings: checks),
        .target(name: "VFXAgent", dependencies: ["VFXCore", "VFXEffects", "VFXRender"], swiftSettings: checks),
        .executableTarget(name: "ChimeraVFXApp", dependencies: ["VFXCore", "VFXEffects", "VFXRender", "VFXAgent"], swiftSettings: checks),
        .executableTarget(name: "VFXCLI", dependencies: ["VFXCore", "VFXEffects", "VFXRender", "VFXAgent"], swiftSettings: checks),
        // A tool for writing effects: checks their shaders, draws them side by side, measures them.
        .executableTarget(name: "FXLab", dependencies: ["VFXCore", "VFXEffects", "VFXRender"], swiftSettings: checks),
        .target(name: "CCFX", path: "Tests/CCFX", exclude: ["bridge.js"], publicHeadersPath: "include",
                cxxSettings: [.unsafeFlags(["-ffp-contract=off", "-O2"])],
                linkerSettings: [.linkedFramework("JavaScriptCore")]),
        .testTarget(name: "VFXCoreTests", dependencies: ["VFXCore", "VFXEffects"]),
        .testTarget(name: "VFXRenderTests", dependencies: ["VFXCore", "VFXEffects", "VFXRender", "CCFX"]),
        .testTarget(name: "VFXAgentTests", dependencies: ["VFXCore", "VFXEffects", "VFXRender", "VFXAgent"]),
        .testTarget(name: "ChimeraVFXAppTests", dependencies: ["VFXCore", "VFXEffects", "VFXRender", "ChimeraVFXApp"]),
    ],
    cxxLanguageStandard: .cxx17
)
