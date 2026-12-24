import EditCore
import Foundation

/// Complete looks: a few effects that belong together, from the first one the picture goes through to the last.
enum EffectStacks {
    static let all: [EffectStack] = [
        // Tape and television
        EffectStack("basementTape", "Basement Tape", about: "A home recording that was copied too often, playing on the old television downstairs.", tags: ["vhs", "home video", "90s", "horror", "retro", "tv"], [
            ("vhs", ["wear": 68, "tracking": 35]), ("vignette", ["amount": 55]), ("crt", ["mask": 40, "curve": 38, "reflection": 15]),
        ]),
        EffectStack("lateNightChannel", "Late Night Channel", about: "Weak reception on channel 48 at three in the morning: ghosts, waves and glowing blacks.", tags: ["tv", "static", "80s", "ghost", "horror"], [
            ("colorAdjust", ["saturation": -35, "contrast": 12, "temperature": -20]), ("badReception", ["amount": 46, "roll": 8]), ("crt", ["glow": 70]),
        ]),
        EffectStack("brokenSignal", "Broken Signal", about: "Digital picture trouble: blocks slip, colors come apart, the screen can't keep up.", tags: ["glitch", "cyber", "error", "hacker", "tech"], [
            ("digitalGlitch", ["amount": 55, "often": 65]), ("rgbSplit", ["amount": 14]), ("crt", ["scanlines": 55, "curve": 0, "mask": 30, "reflection": 0]),
        ]),

        // The early 2000s
        EffectStack("mallPhotoBooth2003", "Mall Photo Booth 2003", about: "A small flash camera, pink sugar light and a star on everything that shines.", tags: ["y2k", "digicam", "pink", "sparkle", "2000s", "cute"], [
            ("digicam", ["flash": 50, "harsh": 40, "smear": 20]), ("bubblegum", ["amount": 50]), ("bling", ["amount": 32, "size": 180]),
        ]),
        EffectStack("afterschoolTV", "After School TV", about: "Cold blue steel, wide lens and flares, as in every music video between 1999 and 2003.", tags: ["y2k", "music video", "blue", "pop", "2000s", "chrome"], [
            ("musicVideo", ["amount": 85, "blown": 42]), ("streaks", ["amount": 40, "threshold": 84]), ("bling", ["amount": 26, "size": 160]),
        ]),
        EffectStack("holographicFolder", "Holographic Folder", about: "Rainbow foil over candy colors, like the best school folder in class.", tags: ["y2k", "holo", "rainbow", "foil", "90s", "sticker"], [
            ("bubblegum", ["amount": 45, "flavor": "pink"]), ("holoFoil", ["amount": 46]), ("bling", ["amount": 28, "size": 170]),
        ]),

        // Clubs and trips
        EffectStack("warehouseParty", "Warehouse Party", about: "Acid green light, violet dark, and everything that moves leaves a trail.", tags: ["rave", "club", "techno", "party", "trails", "night", "acid", "neon"], [
            ("colorAdjust", ["exposure": -0.5, "contrast": 34, "blacks": -18]), ("splitTone", ["amount": 80, "highlights": "#B4FF2E", "shadows": "#4A0FD0"]), ("trails", ["length": 0.9, "blend": "lighten", "hue": 60]), ("rgbSplit", ["amount": 16, "mode": "center"]), ("glow", ["amount": 80, "radius": 80, "threshold": 68]),
        ]),
        EffectStack("lightShow1967", "Light Show 1967", about: "Colored oil under a projector, on film with a warm lamp. Turn it up for the solo.", tags: ["psychedelic", "60s", "liquid", "concert", "trippy"], [
            ("liquidLight", ["amount": 70]), ("filmGrain", ["amount": 40]), ("vignette", ["amount": 60]),
        ]),
        EffectStack("acidGarden", "Acid Garden", about: "Everything grows, folds into itself and changes color.", tags: ["psychedelic", "trippy", "acid", "melt", "rainbow"], [
            ("acidWarp", ["amount": 48]), ("hueCycle", ["mix": 62, "spread": 0.7]), ("glow", ["amount": 80]),
        ]),
        EffectStack("discoCathedral", "Disco Cathedral", about: "A mirrored dome of light that turns slowly around the middle.", tags: ["kaleidoscope", "mirror", "disco", "loop", "visuals"], [
            ("kaleidoscope", ["segments": 8]), ("hueCycle", ["by": "rings", "spread": 1.3, "vivid": 160]), ("glow", ["amount": 80, "radius": 60, "threshold": 72]), ("bling", ["amount": 40]),
        ]),

        // Film
        EffectStack("dreamDiary", "Dream Diary", about: "Soft light, faded colors and a warm leak at the edge. For memories and slow songs.", tags: ["dream", "soft", "romantic", "pastel", "memory"], [
            ("softFocus", ["amount": 60]), ("fadedFilm", ["fade": 45]), ("lightLeak", ["amount": 62, "color": "#FF6A5A"]), ("filmGrain", ["amount": 28]),
        ]),
        EffectStack("summerReel", "Summer Reel", about: "Home movies from the garden: warm, shaky and a little overexposed.", tags: ["super8", "70s", "home movie", "vacation", "warm"], [
            ("homeMovie", [:]), ("lightLeak", ["amount": 45, "speed": 1.4]),
        ]),
        EffectStack("silentMovie", "Silent Movie", about: "Black and white with flicker, scratches and round corners of shadow. Add a piano.", tags: ["1920s", "silent film", "black and white", "old", "vintage", "slapstick"], [
            ("oldFilm", ["wear": 65, "stock": "bw"]), ("vignette", ["amount": 78]),
        ]),
        EffectStack("matinee", "Matinee", about: "Teal shadows, warm skin, red halos around lamps, fine grain and wide bars: the cinema look.", tags: ["cinematic", "film", "blockbuster", "teal", "orange", "widescreen"], [
            ("tealOrange", ["amount": 55]), ("halation", ["amount": 55]), ("filmGrain", ["amount": 26, "size": 2.2]), ("vignette", ["amount": 45]), ("cinemaBars", [:]),
        ]),
        EffectStack("lastDayOfAugust", "Last Day of August", about: "Low sun from the side, dust in the air and a long fade.", tags: ["golden hour", "sun", "warm", "nostalgia", "summer"], [
            ("goldenHour", ["amount": 85]), ("dust", ["amount": 45]), ("softFocus", ["amount": 32]), ("filmGrain", ["amount": 22]),
        ]),
        EffectStack("neonNoir", "Neon Noir", about: "Crushed blacks, magenta light, cyan shadows. Best at night and in the rain.", tags: ["cyberpunk", "night", "city", "neon", "dark", "cinematic"], [
            ("colorAdjust", ["exposure": -0.4, "contrast": 32, "blacks": -20]), ("splitTone", ["amount": 85, "highlights": "#FF4FA3", "shadows": "#083E8C"]), ("halation", ["amount": 70, "color": "#FF2A7A"]), ("streaks", ["amount": 55, "color": "#35C8FF"]), ("cinemaBars", [:]),
        ]),

        // Paper and ink
        EffectStack("zinePage", "Zine Page", about: "Copied three times at night in the office, on paper somebody folded.", tags: ["punk", "xerox", "black and white", "diy", "photocopy"], [
            ("photocopy", ["copies": 3]), ("paper", ["kind": "crumpled", "relief": 48, "print": 35, "rate": 6]),
        ]),
        EffectStack("streetFlyer", "Street Flyer", about: "Two inks in coarse dots on a wall that has seen many concerts.", tags: ["poster", "halftone", "grunge", "gig", "punk", "print"], [
            ("colorAdjust", ["contrast": 45, "exposure": 0.3]), ("halftone", ["inks": "one", "size": 11, "ink": "#000000", "paper": "#FFFFFF"]), ("duotone", ["dark": "#2A1466", "light": "#FFB52E", "contrast": 0]), ("grunge", ["amount": 60, "cast": 10]),
        ]),
        EffectStack("sundayComics", "Sunday Comics", about: "Ink lines and printed dots on yellowed newspaper.", tags: ["comic", "cartoon", "pop art", "newspaper", "ink"], [
            ("comicBook", [:]), ("paper", ["kind": "folded", "relief": 32, "print": 25, "color": "#F3E6C4", "rate": 0]),
        ]),
        EffectStack("foundPostcard", "Found Postcard", about: "Bleached by the sun, worn at the corners, from a drawer at the flea market.", tags: ["vintage", "faded", "paper", "old photo", "travel"], [
            ("fadedFilm", ["fade": 70, "warmth": 45]), ("dustScratches", ["amount": 55]), ("vignette", ["amount": 40]), ("paper", ["kind": "folded", "worn": 60, "relief": 40, "print": 30, "rate": 0]),
        ]),
        EffectStack("museumWall", "Museum Wall", about: "Thick oil paint under a warm lamp, dark towards the frame.", tags: ["painting", "oil", "art", "canvas", "classic"], [
            ("colorAdjust", ["contrast": 14, "temperature": 12]), ("oilPaint", ["thickness": 60, "canvas": 50]), ("vignette", ["amount": 72]),
        ]),

        // Pixels
        EffectStack("arcadeCabinet", "Arcade Cabinet", about: "Big pixels in few colors behind curved, glowing glass.", tags: ["8-bit", "pixel", "game", "80s", "retro"], [
            ("colorAdjust", ["saturation": 35]), ("dither", ["palette": "picture", "levels": 4, "size": 9]), ("crt", ["curve": 55, "glow": 65]),
        ]),
        EffectStack("dialUpVideo", "Dial-Up Video", about: "A video that took all night to download and still looks like this.", tags: ["web", "90s", "compression", "low quality", "internet"], [
            ("pixelate", ["size": 6]), ("badCompression", [:]), ("colorAdjust", ["saturation": -18, "contrast": 8]),
        ]),
    ]
}
