import EditCore
import EditEffects
import Testing

/// The search of the library, for people and agents alike.
@Suite struct SearchTests {
    init() { EffectLibrary.install() }

    /// What people type, and what has to be among the first three.
    @Test func everydayWordsFindTheRightEffect() {
        let cases: [(String, String)] = [
            ("foggy video", "haze"), ("posterized", "posterize"), ("a street poster", "streetPoster"), ("speed up", "velocity"), ("speed ramp", "velocity"), ("x-ray", "invert"), ("neon outline", "neonEdges"), ("censor", "censor"), ("blur face", "hideFaces"), ("hide faces", "hideFaces"), ("license plate", "censor"),
            ("motion blur", "realMotionBlur"), ("match colors", "colorMatch"), ("remove flicker", "deflicker"), ("shaky footage", "steady"), ("stabilise", "steady"), ("anti-shake", "steady"), ("handheld", "shake"), ("shaky cam", "shake"), ("remove noise", "reduceNoise"), ("old tv", "crt"), ("old film scratches", "dustScratches"), ("vhs", "vhs"),
            ("make it look like an old video tape", "vhs"), ("glitchy", "digitalGlitch"), ("grainy", "filmGrain"), ("grungy", "grunge"), ("blurry background", "backgroundBlur"), ("oil painting", "oilPaint"), ("water color", "watercolor"),
            ("chroma key", "greenScreen"), ("black and white", "blackWhite"), ("rounded corners", "roundCorners"), ("fade to black", "dipToColor"), ("film burn", "filmBurn"), ("fish eye", "fisheye"), ("fisheye", "fisheye"), ("tilt shift", "tiltShift"),
            ("lens flare", "lensFlare"), ("teal and orange", "tealOrange"), ("night vision", "nightVision"), ("security camera", "securityCam"), ("polaroid", "instantPhoto"), ("sketch", "pencilSketch"), ("comic book", "comicBook"),
            ("rgb split", "rgbSplit"), ("ascii", "textArt"), ("earthquake", "shake"), ("old movie", "oldFilm"), ("glowing", "glow"), ("stop motion", "stopMotion"), ("super 8", "homeMovie"), ("reverb", "reverb"), ("robot voice", "robot"),
        ]
        for (words, id) in cases {
            let found = EffectRegistry.shared.search(words).prefix(3).map(\.id)
            #expect(found.contains(id), "\(words): \(found)")
        }
        #expect(EffectRegistry.shared.search("the effect").count > 0 && EffectRegistry.shared.search("qqqq").isEmpty)
        // Of several that have the word in their name, the typical one comes first.
        for (words, id) in [("painting", "oilPaint"), ("paint", "oilPaint"), ("grain", "filmGrain"), ("grey", "blackWhite"), ("brightness", "colorAdjust")] { #expect(EffectRegistry.shared.search(words).first?.id == id, "\(words)") }
        // The name of a category means what is in it, and other forms of a word mean the same thing.
        for (words, id) in [("retro", "vhs"), ("y2k", "digicam"), ("trippy", "kaleidoscope"), ("glitch", "digitalGlitch"), ("pixel", "pixelate"), ("trail", "trails"), ("game boy", "pocketConsole"), ("lego", "toyBricks")] {
            #expect(EffectRegistry.shared.search(words).first?.id == id, "\(words)")
        }
    }

    /// What is found by the name of a preset comes with it. Words that only say what the effect is don't choose one.
    @Test func presetsAreFoundByTheirNames() {
        for (words, id, preset) in [("chipmunk", "pitch", "Chipmunk"), ("bass boost", "equalizer", "Bass Boost"), ("church", "reverb", nil), ("cathedral reverb", "reverb", "Cathedral"), ("reverb", "reverb", nil), ("glow", "glow", nil)] as [(String, String, String?)] {
            #expect(EffectRegistry.shared[id]?.preset(for: SearchWords(words))?.name == preset, "\(words)")
        }
    }

    @Test func wordsAreUnderstoodHoweverTheyAreWritten() {
        func score(_ q: String, _ t: SearchText) -> Int { t.fit(SearchWords(q)).score }
        let film = SearchText("Old Film", tags: ["black & white", "8-bit"], about: "During the first years of cinema", groups: ["Film & Tape"])
        #expect(score("oldfilm", film) > 0 && score("OLD-film!", film) == score("old film", film))
        #expect(score("black and white", film) >= 10 && score("8 bit", film) == score("8-bit", film) && score("8bit", film) >= 10)
        #expect(score("film and tape", film) > score("film", film))
        // Words begin with what is typed; it isn't found in the middle of others.
        #expect(score("cine", film) > 0 && score("ring", film) == 0)
        // Filler counts only when there is nothing else.
        #expect(SearchWords("make it look like the video").list == ["make", "it", "look", "like", "the", "video"] && SearchWords("make it foggy").list == ["foggy"] && SearchWords(" ,! ").isEmpty)
        #expect(score("foggy", SearchText("Fog")) > 0 && score("noisy", SearchText("Noise")) > 0 && score("flickering", SearchText("Flicker")) > 0)
        // There is no ending in it.
        #expect(score("speed", SearchText("Speech Bubble")) == 0)
        #expect(SearchText("Fog").fit(SearchWords("thick fog")).found == 1)
        for (here, there) in [("gray", "grey"), ("color change", "colour change"), ("center", "centres"), ("stabilize", "stabilise")] {
            let t = SearchText("Something", tags: [here])
            #expect(score(there, t) > 0 && score(there, t) >= score(here, t) - 1, "\(there)")
        }
    }
}
