// swift-tools-version:5.9
//
// chimeraEDIT: a layer-based video editor with keyframed motion and effects, for people and
// local AI agents.
//
//   EditCore          the project model, keyframes, timeline edits and expressions (Foundation only)
//   EditEffects       the effect, transition and preset library: data plus Metal shader text
//   EditRender        decoding, Metal compositing, text, audio, analysis and export
//   EditAgent         the commands people's scripts and AI agents use, project files, the local web API
//   ChimeraEditApp    the native macOS app (AppKit + SwiftUI), with the local agent server
//   EditCLI           `chimeraedit`: the command line and MCP server agents use
//   FXLab            `fxlab`: draws and measures effects while they are being written
//   CCFX             ChimeraFX's own renderer (C++), only for tests: the looks drawn here are compared with it
//
// Build the app with scripts/build-app.sh; it lands in dist/chimeraEDIT.app.
import PackageDescription

// Warns when a single expression is slow to compile, before a few of them make every build slow.
let checks: [SwiftSetting] = [.unsafeFlags(["-Xfrontend", "-warn-long-expression-type-checking=400"], .when(configuration: .debug))]

let package = Package(
    name: "chimeraEDIT",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "ChimeraEditApp", targets: ["ChimeraEditApp"]),
        .executable(name: "chimeraedit", targets: ["EditCLI"]),
        .executable(name: "fxlab", targets: ["FXLab"]),
        .library(name: "EditCore", targets: ["EditCore"]),
    ],
    targets: [
        .target(name: "EditCore", swiftSettings: checks),
        .target(name: "EditEffects", dependencies: ["EditCore"], swiftSettings: checks),
        .target(name: "EditRender", dependencies: ["EditCore", "EditEffects"], swiftSettings: checks),
        .target(name: "EditAgent", dependencies: ["EditCore", "EditEffects", "EditRender"], swiftSettings: checks),
        .executableTarget(name: "ChimeraEditApp", dependencies: ["EditCore", "EditEffects", "EditRender", "EditAgent"], swiftSettings: checks),
        .executableTarget(name: "EditCLI", dependencies: ["EditCore", "EditEffects", "EditRender", "EditAgent"], swiftSettings: checks),
        // A tool for writing effects: checks their shaders, draws them side by side, measures them.
        .executableTarget(name: "FXLab", dependencies: ["EditCore", "EditEffects", "EditRender"], swiftSettings: checks),
        .target(name: "CCFX", path: "Tests/CCFX", exclude: ["bridge.js"], publicHeadersPath: "include",
                cxxSettings: [.unsafeFlags(["-ffp-contract=off", "-O2"])],
                linkerSettings: [.linkedFramework("JavaScriptCore")]),
        .testTarget(name: "EditCoreTests", dependencies: ["EditCore", "EditEffects"]),
        .testTarget(name: "EditRenderTests", dependencies: ["EditCore", "EditEffects", "EditRender", "CCFX"]),
        .testTarget(name: "EditAgentTests", dependencies: ["EditCore", "EditEffects", "EditRender", "EditAgent"]),
        .testTarget(name: "ChimeraEditAppTests", dependencies: ["EditCore", "EditEffects", "EditRender", "ChimeraEditApp"]),
    ],
    cxxLanguageStandard: .cxx17
)
