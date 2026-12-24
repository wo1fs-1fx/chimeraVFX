import EditCore

/// Effects for the sound of clips. They have no shader: EditRender/Audio/SoundUnits.swift has a class for each id that does the work.
enum SoundEffects {
    static let all: [EffectDef] = [
        voiceIsolation, voiceBoost, ducking, equalizer, compressor, noiseGate, lowCut,
        reverb, echo, chorus, stereoWidth, pan8D,
        pitch, robot, telephone, muffled,
        distortion, bitCrusher, tapeWobble, vinyl,
    ]

    private static func effect(_ id: String, _ name: String, about: String, tags: [String], params: [ParamSpec], presets: [EffectPreset]) -> EffectDef {
        EffectDef(id, name, .audio, kind: .audio, about: about, tags: tags, params: params, presets: presets, passes: [])
    }

    /// For effects that ring on: into the silence after a clip, when nothing follows on its lane and it isn't faded out.
    private static let ringOut = ParamSpec.toggle("ringOut", "Ring Out", true, "Goes on after the clip has ended, when nothing follows it on its lane")

    // MARK: Cleaning up and leveling

    static let voiceIsolation = effect(
        "voiceIsolation", "Voice Isolation",
        about: "Keeps the voice and takes away what is behind it: fans, traffic, wind, hiss, even music.",
        tags: ["remove noise", "noise removal", "noise reduction", "denoise", "background noise", "clean audio", "clean up", "hiss", "hum", "wind", "static", "vocals", "acapella", "karaoke", "remove vocals", "instrumental"],
        params: [
            .percent("amount", "Amount", 80, 0...100, "At 100 nothing else is left. Around 50 a little of the room stays, which sounds more natural"),
            .choice("keep", "Keep", "voice", [("voice", "The Voice"), ("rest", "Everything Else")], "Everything else is a song without its singer, or a street without the people who talk"),
        ],
        presets: [
            EffectPreset("Natural", ["amount": 50]),
            EffectPreset("Only the Voice", ["amount": 100]),
            EffectPreset("Without the Voice", ["amount": 100, "keep": "rest"]),
        ])

    static let equalizer = effect(
        "equalizer", "Equalizer",
        about: "Makes the lows, the middle or the highs of a sound louder or quieter.",
        tags: ["eq", "bass", "treble", "tone", "boost", "mids", "highs", "lows", "brighter", "darker"],
        params: [
            .number("low", "Low", 0, -36...24, .decibels, "Bass: kick drums, rumble, the body of a voice", slider: -12...12),
            .number("mid", "Mid", 0, -36...24, .decibels, "Voices, guitars, most melodies", slider: -12...12),
            .number("high", "High", 0, -36...24, .decibels, "Clarity, cymbals, breath and hiss", slider: -12...12),
            .number("gain", "Output", 0, -24...24, .decibels, "The level of everything, to make up for what was added or taken", slider: -12...12),
            .number("lowFrequency", "Low Below", 120, 20...1000, .hertz, "The lows are everything below this", slider: 40...500).in("Frequencies"),
            .number("midFrequency", "Mid Around", 1000, 80...12_000, .hertz, "300 is mud, 1000 is nose, 3000 is where words are understood", slider: 200...6000).in("Frequencies"),
            .number("midWidth", "Mid Width", 1.6, 0.1...5, .none, "Octaves the middle covers: small numbers change just one spot", slider: 0.3...4).in("Frequencies"),
            .number("highFrequency", "High Above", 6000, 1000...18_000, .hertz, "The highs are everything above this", slider: 2000...14_000).in("Frequencies"),
        ],
        presets: [
            EffectPreset("Clear Voice", ["low": -5, "mid": 3.5, "midFrequency": 3000, "high": 2.5, "highFrequency": 8000]),
            EffectPreset("Warm", ["low": 3, "mid": -1.5, "midFrequency": 2500, "high": -3]),
            EffectPreset("Bass Boost", ["low": 7, "lowFrequency": 100, "gain": -2]),
            EffectPreset("Airy", ["low": -2, "high": 5, "highFrequency": 9000]),
            EffectPreset("Less Mud", ["mid": -6, "midFrequency": 300, "midWidth": 1.4]),
        ])

    static let voiceBoost = effect(
        "voiceBoost", "Voice Boost",
        about: "Makes speech clear, and as loud as in other videos: it cuts rumble, lifts quiet words, tames sharp S sounds and brings out the consonants.",
        tags: ["make my voice better", "enhance voice", "speech", "dialogue", "podcast", "clarity", "leveling", "louder", "vocals", "talking", "interview", "voice over", "de-ess", "de-esser", "sibilance", "clean audio", "quiet voice"],
        params: [
            .percent("clarity", "Clarity", 50, 0...100, "Less mud, more consonants and air"),
            .percent("leveling", "Leveling", 60, 0...100, "How much quiet and loud words come closer together"),
            .percent("deEss", "Soften S", 40, 0...100, "Turns down sharp S and T sounds"),
            .number("gain", "Output", 0, -24...24, .decibels, "The level at the end", slider: -12...12),
        ],
        presets: [
            EffectPreset("Podcast", ["clarity": 55, "leveling": 75, "deEss": 45]),
            EffectPreset("Interview", ["clarity": 45, "leveling": 60]),
            EffectPreset("Far From the Mic", ["clarity": 80, "leveling": 90, "deEss": 30]),
            EffectPreset("Gentle", ["clarity": 25, "leveling": 30, "deEss": 20]),
        ])

    static let compressor = effect(
        "compressor", "Compressor",
        about: "Brings loud and quiet parts closer together, so that a sound stays present without jumping out.",
        tags: ["dynamics", "leveling", "punch", "glue", "loudness", "louder", "limiter", "maximizer", "normalize", "squash", "even"],
        params: [
            .percent("amount", "Amount", 40, 0...100, "How much it evens out. 40 suits most voices").when("manual", "false"),
            .number("gain", "Output", 0, -24...24, .decibels, "The level at the end, on top of what it makes up by itself", slider: -12...12),
            .toggle("manual", "Set by Hand", false, "Uses threshold and ratio instead of Amount").in("Advanced"),
            .number("threshold", "Threshold", -20, -60...0, .decibels, "It works on what is louder than this").when("manual", "true").in("Advanced"),
            .number("ratio", "Ratio", 3, 1...20, .none, "At 4, what is 4 dB too loud gets only 1 dB louder").when("manual", "true").in("Advanced"),
            .number("attack", "Attack", 0.008, 0...0.5, .seconds, "How quickly it turns down. Slower lets the punch of drums through", slider: 0...0.1).in("Advanced"),
            .number("release", "Release", 0.16, 0.01...3, .seconds, "How quickly it lets go again", slider: 0.02...1).in("Advanced"),
        ],
        presets: [
            EffectPreset("Voice", ["amount": 45]),
            EffectPreset("Gentle", ["amount": 20, "attack": 0.02, "release": 0.3]),
            EffectPreset("Punchy Drums", ["manual": true, "threshold": -18, "ratio": 4, "attack": 0.025, "release": 0.09]),
            EffectPreset("Loud and Dense", ["amount": 85, "attack": 0.003, "release": 0.12, "gain": 2]),
        ])

    static let noiseGate = effect(
        "noiseGate", "Noise Gate",
        about: "Turns a sound down whenever it is quiet, so that hiss and room noise disappear between words.",
        tags: ["gate", "noise", "hiss", "background", "silence", "expander", "clean up"],
        params: [
            .number("threshold", "Threshold", -42, -90...0, .decibels, "What is quieter than this is turned down. Set it just above the noise", slider: -70 ... -10),
            .number("reduction", "Turn Down By", 40, 0...90, .decibels, "How quiet it gets. 10 to 15 sounds natural for voices", slider: 0...60),
            .number("attack", "Open In", 0.004, 0...0.2, .seconds, "How quickly it opens when sound comes", slider: 0...0.05).in("Advanced"),
            .number("hold", "Stay Open", 0.12, 0...2, .seconds, "Keeps short pauses open", slider: 0...0.5).in("Advanced"),
            .number("release", "Close In", 0.2, 0.01...3, .seconds, "How slowly it closes", slider: 0.02...1).in("Advanced"),
        ],
        presets: [
            EffectPreset("Voice in a Room", ["threshold": -42, "reduction": 14, "hold": 0.2, "release": 0.35]),
            EffectPreset("Tight Drums", ["threshold": -28, "reduction": 60, "attack": 0.001, "hold": 0.05, "release": 0.08]),
            EffectPreset("Full Silence", ["threshold": -38, "reduction": 90, "hold": 0.15]),
        ])

    static let lowCut = effect(
        "lowCut", "Low Cut",
        about: "Takes away rumble, wind and handling noise below the sound that matters.",
        tags: ["high pass", "highpass", "rumble", "wind", "hum", "traffic", "pops", "popping", "plosives", "clean up"],
        params: [
            .number("frequency", "Below", 80, 10...4000, .hertz, "Everything lower than this goes away. 80 to 100 is right for voices", slider: 20...500),
            .choice("steepness", "Steepness", "normal", [("soft", "Soft"), ("normal", "Normal"), ("steep", "Steep")], "How suddenly the lows end: 12, 24 or 48 dB per octave"),
        ],
        presets: [
            EffectPreset("Rumble", ["frequency": 45]),
            EffectPreset("Voice", ["frequency": 90]),
            EffectPreset("Wind", ["frequency": 180, "steepness": "steep"]),
            EffectPreset("Thin", ["frequency": 500]),
        ])

    static let ducking = effect(
        "ducking", "Ducking",
        about: "Turns this clip down while someone speaks or another clip or lane has sound, like music under a voice.",
        tags: ["sidechain", "duck", "music under voice", "lower music", "voice over", "pump", "auto volume"],
        params: [
            .text("by", "Makes Room For", "voice", "\"voice\", a lane number like 1 or -2, or the name of a clip or lane"),
            .number("amount", "Turn Down By", 12, 0...60, .decibels, "12 leaves the music in the background, 20 nearly takes it away", slider: 0...30),
            .number("sensitivity", "Sensitivity", -36, -70...0, .decibels, "How loud the other sound has to be to count", slider: -60 ... -10),
            .number("down", "Go Down In", 0.25, 0.01...3, .seconds, "It starts this much ahead, so that the first word is clear", slider: 0.02...1).in("Timing"),
            .number("hold", "Stay Down", 0.5, 0...5, .seconds, "Waits this long after the last word before it comes back", slider: 0...2).in("Timing"),
            .number("up", "Come Back In", 0.8, 0.02...6, .seconds, "How slowly it comes back", slider: 0.05...3).in("Timing"),
        ],
        presets: [
            EffectPreset("Music Under a Voice", ["amount": 14, "down": 0.3, "hold": 0.6, "up": 1]),
            EffectPreset("Light", ["amount": 6]),
            EffectPreset("Radio Host", ["amount": 20, "down": 0.12, "hold": 0.35, "up": 0.5]),
            EffectPreset("Pump", ["amount": 12, "sensitivity": -24, "down": 0.02, "hold": 0.02, "up": 0.25]),
        ])

    // MARK: Space

    static let reverb = effect(
        "reverb", "Reverb",
        about: "Puts the sound into a room, a hall or a cathedral.",
        tags: ["room", "hall", "church", "cathedral", "cave", "concert", "stadium", "bathroom", "space", "ambience", "slowed", "slowed and reverb", "dreamy", "distance"],
        params: [
            .percent("amount", "Amount", 30, 0...100, "50 is as much room as sound, 100 only the room"),
            .percent("size", "Size", 50, 0...100, "From a bathroom to a cathedral"),
            .number("decay", "Decay", 2, 0.1...20, .seconds, "How long it rings: half a second is a room, 2 a hall, 6 a cathedral", slider: 0.2...8),
            .percent("brightness", "Brightness", 50, 0...100, "Dark like curtains, bright like tiles"),
            .number("distance", "Delay", 0.015, 0...0.5, .seconds, "The pause before the room answers. Longer keeps words clear", slider: 0...0.15),
            .percent("width", "Width", 100, 0...100, "How far it spreads to the sides"),
            ringOut,
            .number("drop", "Pitch Drop", 0, 0...12, .none, "Semitones the sound is lowered, for the slowed sound. For the real thing also set the clip's speed to 80 to 90 %", slider: 0...6).in("Slowed"),
        ],
        presets: [
            EffectPreset("Room", ["amount": 22, "size": 20, "decay": 0.5, "brightness": 55, "distance": 0.004]),
            EffectPreset("Bathroom", ["amount": 35, "size": 5, "decay": 0.9, "brightness": 90, "distance": 0]),
            EffectPreset("Hall", ["amount": 32, "size": 60, "decay": 2.4, "brightness": 50, "distance": 0.025]),
            EffectPreset("Cathedral", ["amount": 45, "size": 100, "decay": 6.5, "brightness": 40, "distance": 0.045]),
            EffectPreset("Slowed + Reverb", ["amount": 42, "size": 75, "decay": 3.6, "brightness": 35, "distance": 0.03, "drop": 3]),
        ])

    static let echo = effect(
        "echo", "Echo",
        about: "Repeats the sound again and again, each time a little quieter and darker.",
        tags: ["delay", "repeat", "ping pong", "canyon", "slapback", "dub"],
        params: [
            .number("time", "Time", 0.35, 0.01...3, .seconds, "Between one repeat and the next. At 120 bpm a beat is 0.5", slider: 0.05...1.2),
            .percent("feedback", "Repeats", 40, 0...98, "How much of each repeat comes back once more"),
            .percent("amount", "Amount", 35, 0...100, "How loud the repeats are"),
            .toggle("pingPong", "Ping Pong", false, "Repeats jump between left and right"),
            .percent("darker", "Darker", 40, 0...100, "How much duller each repeat gets"),
            ringOut,
        ],
        presets: [
            EffectPreset("Slapback", ["time": 0.11, "feedback": 8, "amount": 40, "darker": 25]),
            EffectPreset("Ping Pong", ["time": 0.375, "feedback": 48, "amount": 38, "pingPong": true]),
            EffectPreset("Canyon", ["time": 0.7, "feedback": 55, "amount": 40, "darker": 60]),
            EffectPreset("Dub", ["time": 0.45, "feedback": 78, "amount": 45, "darker": 75]),
        ])

    static let chorus = effect(
        "chorus", "Chorus",
        about: "Doubles the sound with slightly wavering copies, so that one voice or instrument sounds like several.",
        tags: ["ensemble", "doubling", "shimmer", "80s", "wide", "thicken"],
        params: [
            .number("rate", "Speed", 0.6, 0.01...10, .hertz, "How fast the copies waver", slider: 0.05...4),
            .percent("depth", "Depth", 40, 0...100, "How far they stray from the pitch"),
            .percent("amount", "Amount", 50, 0...100, "How loud the copies are"),
            .percent("width", "Width", 100, 0...100, "How far they spread to the sides"),
        ],
        presets: [
            EffectPreset("Gentle", ["rate": 0.4, "depth": 25, "amount": 35]),
            EffectPreset("Eighties", ["rate": 0.8, "depth": 55, "amount": 60]),
            EffectPreset("Double Voice", ["rate": 0.25, "depth": 18, "amount": 70, "width": 60]),
            EffectPreset("Seasick", ["rate": 3.5, "depth": 85, "amount": 80]),
        ])

    static let stereoWidth = effect(
        "stereoWidth", "Stereo Width",
        about: "Makes a sound narrower, down to mono, or wider than it was recorded.",
        tags: ["mono", "wide", "stereo", "spread", "mid side", "narrow", "both ears", "one side"],
        params: [
            .percent("width", "Width", 140, 0...300, "0 is mono, 100 as recorded, 200 twice as wide"),
            .number("monoBelow", "Mono Below", 120, 0...1000, .hertz, "Keeps the bass in the middle, where it is strongest. 0 leaves it as it is", slider: 0...400),
            .percent("spread", "Spread Mono", 0, 0...100, "Makes a stereo picture out of a mono recording"),
        ],
        presets: [
            EffectPreset("Mono", ["width": 0]),
            EffectPreset("Narrow", ["width": 50]),
            EffectPreset("Wide", ["width": 160]),
            EffectPreset("Wide From Mono", ["width": 120, "spread": 60]),
        ])

    static let pan8D = effect(
        "pan8D", "8D Pan",
        about: "Moves the sound around your head. Made for headphones.",
        tags: ["8d", "8d audio", "surround", "binaural", "rotate", "orbit", "spatial", "headphones", "auto pan"],
        params: [
            .number("speed", "Turns per Minute", 7, -120...120, .none, "How fast it circles. Negative goes the other way, 0 stays at Position", slider: -30...30),
            .angle("position", "Position", 0, "Where it starts: 0 in front, 90 right, 180 behind, -90 left. Keyframe it with the speed at 0 to move it by hand"),
            .percent("distance", "Strength", 80, 0...100, "How much it leaves the middle"),
            .percent("room", "Room", 25, 0...100, "A little echo around you that makes it more real"),
        ],
        presets: [
            EffectPreset("Slow Orbit", ["speed": 5, "distance": 85, "room": 30]),
            EffectPreset("Fast Spin", ["speed": 30, "distance": 90, "room": 15]),
            EffectPreset("Behind You", ["speed": 0, "position": 180, "distance": 100, "room": 30]),
            EffectPreset("8D Song", ["speed": 7, "distance": 80, "room": 45]),
        ])

    // MARK: Voices and places

    static let pitch = effect(
        "pitch", "Pitch",
        about: "Makes a voice or music higher or lower without changing its speed.",
        tags: ["transpose", "semitones", "deep voice", "chipmunk", "monster", "helium", "octave", "nightcore", "tune"],
        params: [
            .number("semitones", "Semitones", -4, -24...24, .none, "12 is an octave higher, -12 an octave lower", slider: -12...12),
            .number("fine", "Fine", 0, -100...100, .none, "Hundredths of a semitone"),
        ],
        presets: [
            EffectPreset("Deep", ["semitones": -4]),
            EffectPreset("Monster", ["semitones": -10]),
            EffectPreset("Chipmunk", ["semitones": 9]),
            EffectPreset("Helium", ["semitones": 5]),
            EffectPreset("Octave Down", ["semitones": -12]),
        ])

    static let robot = effect(
        "robot", "Robot",
        about: "Turns a voice into a machine that speaks on one note.",
        tags: ["android", "vocoder", "autotune", "machine", "alien", "computer voice", "monotone", "sci-fi"],
        params: [
            .number("note", "Note", 105, 40...500, .hertz, "The pitch it speaks at", slider: 60...300),
            .percent("metal", "Metal", 30, 0...100, "A ringing, hollow body"),
            .number("buzz", "Buzz", 0, 0...400, .hertz, "Shakes the voice this many times a second: 30 growls, 200 sounds alien", slider: 0...250),
            .percent("amount", "Amount", 100, 0...100, "How much is left of the real voice at less than 100"),
        ],
        presets: [
            EffectPreset("Android", ["note": 110, "metal": 25]),
            EffectPreset("Giant Machine", ["note": 58, "metal": 60]),
            EffectPreset("Tin Can", ["note": 170, "metal": 85]),
            EffectPreset("Space Tyrant", ["note": 85, "metal": 35, "buzz": 32]),
        ])

    static let telephone = effect(
        "telephone", "Telephone",
        about: "Sounds like a phone call, a small radio or a megaphone.",
        tags: ["phone", "phone call", "radio", "old radio", "megaphone", "walkie talkie", "band pass", "intercom", "small speaker", "laptop"],
        params: [
            .number("low", "Low End", 350, 20...2000, .hertz, "Nothing below this gets through", slider: 80...1000),
            .number("high", "High End", 3300, 500...16_000, .hertz, "Nothing above this gets through", slider: 1500...9000),
            .percent("nasal", "Nasal", 40, 0...100, "How much the middle sticks out, like in a tiny speaker"),
            .percent("grit", "Grit", 30, 0...100, "Distortion"),
            .percent("noise", "Line Noise", 8, 0...100, "Hiss and crackle on the line"),
        ],
        presets: [
            EffectPreset("Old Phone", ["low": 420, "high": 2900, "nasal": 55, "grit": 35, "noise": 14]),
            EffectPreset("Radio", ["low": 180, "high": 5200, "nasal": 25, "grit": 15, "noise": 10]),
            EffectPreset("Megaphone", ["low": 550, "high": 4600, "nasal": 90, "grit": 65, "noise": 0]),
            EffectPreset("Walkie-Talkie", ["low": 600, "high": 2700, "nasal": 65, "grit": 75, "noise": 30]),
            EffectPreset("Laptop Speaker", ["low": 280, "high": 12_000, "nasal": 15, "grit": 0, "noise": 0]),
        ])

    static let muffled = effect(
        "muffled", "Muffled",
        about: "Sounds as if it came through a wall or from under water. Keyframe the amount to open a club door.",
        tags: ["low pass", "lowpass", "underwater", "through a wall", "next door", "club", "filter", "sweep", "distant"],
        params: [
            .percent("amount", "Amount", 65, 0...100, "0 is untouched, 60 the next room, 85 deep under water"),
            .percent("boom", "Boom", 25, 0...100, "Bass that comes through the wall"),
            .percent("edge", "Edge", 0, 0...100, "A ringing at the filter's edge, for sweeps"),
            .percent("wobble", "Wobble", 0, 0...100, "Slow movement, like water"),
        ],
        presets: [
            EffectPreset("Next Room", ["amount": 60, "boom": 30]),
            EffectPreset("Outside the Club", ["amount": 78, "boom": 80]),
            EffectPreset("Underwater", ["amount": 80, "boom": 35, "edge": 25, "wobble": 60]),
            EffectPreset("Under a Blanket", ["amount": 42, "boom": 10]),
            EffectPreset("Filter Sweep", ["amount": 70, "boom": 0, "edge": 65]),
        ])

    // MARK: Character

    static let distortion = effect(
        "distortion", "Distortion",
        about: "Drives the sound until it saturates, from a little warmth to full fuzz.",
        tags: ["overdrive", "fuzz", "saturation", "warm", "crunch", "aggressive", "broken speaker", "clip"],
        params: [
            .percent("drive", "Drive", 40, 0...100, "How hard it is pushed"),
            .choice("kind", "Kind", "warm", [("warm", "Warm"), ("hard", "Hard"), ("fuzz", "Fuzz")], "Warm like a tube, hard like a clipping amplifier, fuzz tears the sound apart"),
            .number("tone", "Tone", 9000, 500...20_000, .hertz, "Takes off the harshness above this", slider: 1500...16_000),
            .percent("blend", "Blend", 100, 0...100, "How much is distorted; the rest stays clean"),
            .number("gain", "Output", 0, -24...24, .decibels, "The level at the end", slider: -12...12),
        ],
        presets: [
            EffectPreset("A Little Warmth", ["drive": 18, "kind": "warm", "tone": 14_000]),
            EffectPreset("Overdrive", ["drive": 55, "kind": "warm", "tone": 7000]),
            EffectPreset("Blown Speaker", ["drive": 70, "kind": "hard", "tone": 3500, "gain": -1.5]),
            EffectPreset("Fuzz", ["drive": 85, "kind": "fuzz", "tone": 6000, "gain": -3]),
        ])

    static let bitCrusher = effect(
        "bitCrusher", "Bit Crusher",
        about: "Makes the sound coarse and digital, like an old game console or sampler.",
        tags: ["8 bit", "8-bit", "lo-fi", "lofi", "retro game", "chiptune", "sampler", "digital", "downsample"],
        params: [
            .number("bits", "Bits", 6, 1...16, .none, "Fewer bits, more noise and grit. They are counted from the loudest parts, so quiet sounds get as much"),
            .number("rate", "Sample Rate", 11_025, 200...48_000, .hertz, "Lower is duller and more metallic", slider: 1000...32_000),
            .toggle("smooth", "Smooth", false, "Takes away the metallic ringing above the sample rate"),
            .percent("blend", "Blend", 100, 0...100, "How much is crushed; the rest stays clean"),
        ],
        presets: [
            EffectPreset("Game Console", ["bits": 4, "rate": 12_000]),
            EffectPreset("Handheld", ["bits": 3.5, "rate": 8000]),
            EffectPreset("Old Sampler", ["bits": 8, "rate": 26_000, "smooth": true]),
            EffectPreset("Broken", ["bits": 2.5, "rate": 3500]),
        ])

    static let tapeWobble = effect(
        "tapeWobble", "Tape Wobble",
        about: "Plays the sound from a worn cassette: the pitch drifts, the highs are gone and it hisses.",
        tags: ["cassette", "wow", "flutter", "lo-fi", "lofi", "vhs", "hiss", "nostalgia", "warble", "tape"],
        params: [
            .percent("wow", "Wow", 35, 0...100, "Slow drifting of the pitch"),
            .percent("flutter", "Flutter", 20, 0...100, "Fast trembling of the pitch"),
            .percent("age", "Age", 40, 0...100, "Duller, warmer, more saturated"),
            .percent("hiss", "Hiss", 20, 0...100, "Tape noise"),
            .percent("dropouts", "Dropouts", 0, 0...100, "Moments where the tape is damaged and the sound ducks away"),
        ],
        presets: [
            EffectPreset("Cassette", ["wow": 25, "flutter": 20, "age": 40, "hiss": 25]),
            EffectPreset("Lo-Fi Beats", ["wow": 45, "flutter": 12, "age": 55, "hiss": 12]),
            EffectPreset("Worn Out", ["wow": 75, "flutter": 55, "age": 80, "hiss": 45, "dropouts": 50]),
            EffectPreset("VHS", ["wow": 18, "flutter": 45, "age": 60, "hiss": 35, "dropouts": 15]),
        ])

    static let vinyl = effect(
        "vinyl", "Vinyl",
        about: "Plays the sound from a record, with crackle, warmth and a slightly uneven turntable.",
        tags: ["record", "crackle", "lp", "turntable", "lo-fi", "lofi", "old", "dust", "gramophone", "scratch"],
        params: [
            .percent("crackle", "Crackle", 40, 0...100, "Dust and little scratches"),
            .percent("noise", "Surface Noise", 20, 0...100, "The rustle of the groove and the rumble of the motor"),
            .percent("warmth", "Warmth", 40, 0...100, "Rounder lows, softer highs"),
            .percent("warp", "Warp", 15, 0...100, "The pitch sways once every turn"),
            .percent("age", "Age", 0, 0...100, "From hi-fi to a gramophone horn"),
        ],
        presets: [
            EffectPreset("Good Record", ["crackle": 18, "noise": 10, "warmth": 35, "warp": 6]),
            EffectPreset("From the Attic", ["crackle": 65, "noise": 40, "warmth": 55, "warp": 35, "age": 25]),
            EffectPreset("Dusty Loop", ["crackle": 80, "noise": 25, "warmth": 60, "warp": 20]),
            EffectPreset("Gramophone", ["crackle": 75, "noise": 55, "warmth": 20, "warp": 30, "age": 100]),
        ])
}
