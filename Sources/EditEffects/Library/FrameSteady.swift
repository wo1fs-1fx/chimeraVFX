import EditCore

/// Takes the shake out of footage. Its frames are moved where they are read, before anything else happens to them: that is in EditRender
/// (Engine/Steady.swift), like the search for how the camera moved (Analysis/Steadying.swift).
enum FrameSteady {
    static let steady = EffectDef(
        "steady", "Steady", .frame,
        about: "Makes shaky footage calm: trembling hands and steps go, while pans and walks stay. It looks through the footage once and zooms in only as much as it takes to hide the edges.",
        tags: ["stabilize", "stabilizer", "stabilization", "video stabilization", "warp stabilizer", "shaky", "shaky video", "shaky footage", "remove shake", "fix shake", "anti shake", "shake reduction", "deshake", "handheld", "hand held", "smooth camera", "smooth", "tripod", "gimbal", "gyro", "steadicam", "tremble", "wobbly", "walking"],
        params: [
            ParamSpec(id: "smoothness", name: "Smoothness", kind: .number, def: 50, range: 0...100, unit: .percent, help: "How calm the camera gets: 50 takes out trembling and steps, 100 makes it stand as still as it can", animatable: false),
            ParamSpec(id: "zoom", name: "Zoom", kind: .choice, def: "auto", options: [.init("auto", "Automatic"), .init("manual", "By Hand")], help: "What hides the edges of the moved picture. Automatic is as little as the shot needs, 125 % at most", animatable: false),
            ParamSpec(id: "amount", name: "Zoom Amount", kind: .number, def: 110, range: 101...200, slider: 101...150, unit: .percent, help: "The larger the picture, the more room there is to move it", animatable: false).when("zoom", "manual"),
        ],
        presets: [
            EffectPreset("Hand-Held", ["smoothness": 50]),
            EffectPreset("Walking", ["smoothness": 70]),
            EffectPreset("Tripod", ["smoothness": 100]),
        ],
        custom: true, stage: .shaky)
}
