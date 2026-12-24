import EditCore
import EditRender
import Foundation

/// The guide for agents: how to make good videos with the commands. Short enough for small models; every example in it is run by a test.
enum Guide {
    /// The text is made when it is asked for: one of them lists the commands, and those know the topics.
    struct Topic: Sendable { let id: String; let about: String; let text: @Sendable () -> String }

    static let topics: [Topic] = [
        Topic(id: "recipes", about: "whole edits to copy: beat montage, vertical short with captions, interview, retro VHS intro, speed ramp, picture in picture, text behind a person, video inside letters") { recipes },
        Topic(id: "style", about: "what makes a video good: rhythm, titles, movement, color, sound") { style },
        Topic(id: "commands", about: "every command, and how values, times and clips are written") { values + "\n\n" + Op.Group.allCases.map { Op.overview($0) }.joined(separator: "\n\n") },
        Topic(id: "expressions", about: "set_expression: movement worked out by a line of code, following other clips, sliders, sound and markers") { expressions },
        Topic(id: "shaders", about: "effects, generators and transitions of your own with create_effect") { shaders },
    ]

    static func text(_ id: String?) -> String {
        if let t = topics.first(where: { $0.id == id }) { return t.text() }
        return start + "\n\nMore of this guide, with \"topic\":\n" + topics.map { "- \($0.id): \($0.about)" }.joined(separator: "\n")
    }

    // MARK: The start

    static let start = """
    # Making videos with chimeraEDIT

    A project is one video. Its timeline has lanes:
    - The main lane (0) is the story. Its clips follow each other without gaps; when one goes, the rest closes up.
    - Lanes 1, 2, 3 lie on top of it: titles, logos, picture in picture.
    - Lanes -1, -2 lie below it: music and voice.

    Times are seconds. "0:03.5", "50%", "end", "end-2", "beat 8" and "end of c2" work too. Positions are pixels from the middle of the frame, y goes down; "top right" works too. Every reply names what it made: c1 is a clip, m1 a file, e1 an effect. Clips also go by their name, or "all", "main lane", "lane 1", "images", "texts", "captions", "last". A title is several clips that belong together, like c2–c5: naming one of them is enough to place, animate, trim or delete all of it. An error says how to put it right, a Note says what was ignored. Every change can be undone.

    ## Way of working
    1. START: create_project with a name and a format (landscape, vertical, square). To go on with an old one: list_projects, read_project.
    2. LOOK: import_media with full paths of files or folders, then look_at_media at what matters: it shows the file, and says what is in every shot and where it is best.
    3. CUT: cut_to_beat makes a whole montage from music and media. Or tell it shot by shot: add_clip ("in" and "duration" pick the good part), then trim, split, move, delete_clips.
    4. ADD what it needs: titles (add_title, add_text), transitions, music, captions. style gives clips a look and a movement in plain words: "old camcorder, slow push in". More exactly: apply_look, add_effect (list_effects finds them: "old tape", "glow"), apply_motion, animate.
    5. CHECK: contact_sheet shows the whole video, render_frame one moment. Look at every title and every effect you made. check finds black gaps, unreadable text and distorted sound. Repair, then look again.
    6. EXPORT: export_video. "format": "srt" writes the captions as a file.

    ## Many steps at once
    batch runs commands as one step: all of them, or none when one fails. "as" gives a step a name for the ones after it: "$shot.clip". This makes a whole video:
    ```json
    {"op": "batch", "ops": [
      {"op": "create_project", "name": "Rome", "format": "vertical"},
      {"op": "add_clip", "media": ["<path of a video>", "<path of another video>", "<path of a picture>"], "duration": 3},
      {"op": "fit_media"},
      {"op": "add_transition", "clip": "all", "transition": "crossfade", "duration": 0.4},
      {"op": "apply_motion", "clip": "images", "motion": "Slow Push In"},
      {"op": "add_title", "title": "Clean Title", "texts": ["Rome", "three days in May"], "at": 0.5, "duration": 3},
      {"op": "apply_look", "clip": "all", "look": "Honey Hour", "strength": 70},
      {"op": "add_clip", "media": "<path of a song>", "end": "end", "volume": 80, "fadeOut": 1.5},
      {"op": "contact_sheet"}
    ]}
    ```

    ## What makes it good
    - The strongest picture comes first. Shots last 1.5 to 4 seconds, less where the music is loud. Cut on the beat.
    - Titles have at most six words, are big, stay inside the frame, and stay for a second plus 0.3 for each word.
    - Movement speeds up and slows down (an ease). Only slow zooms over a whole clip are linear.
    - One look for all of it, one kind of transition, one or two strong effects where they matter. Most cuts need nothing.
    - Nothing shakes that shouldn't: add_effect with "effect": "steady" calms what was filmed by hand, and pans stay.
    - No black bars: fit_media. Music under a voice at 25 to 35 percent, or with the effect ducking.
    - It ends on purpose: with the music, a last title or a fade (add_transition with "at": "end").
    """

    // MARK: Style

    static let style = """
    # What makes a video good

    ## Rhythm
    - Open with the best picture. The first two seconds decide whether people stay.
    - A shot stays until it has been understood: 1.5 to 4 seconds. Calm music takes long ones, a loud part half a second to one.
    - Cut on beats: analyze_media with "markers": true, then use times like "beat 8". cut_to_beat does all of that.
    - Cut in the middle of a movement, not when it has stopped. Two shots of the same thing from the same place look like a mistake; put another one between them.
    - Speech: remove_silence takes the pauses out. Hide those cuts with other pictures on lane 1, or a small zoom ("scale": 108) on every other piece.
    - Stop while it is good. 15 to 30 seconds are enough for a montage.

    ## Titles
    - One idea, up to six words. Nobody reads two texts at once.
    - Time to read: one second plus 0.3 seconds for each word. It arrives in half a second and leaves faster than it came.
    - Big: a headline is about 10 percent of the frame's height, small lines not under 4 percent.
    - Readable: over a calm part of the picture, or with "boxColor": "#000000B0" or "shadow": 60.
    - Room at the edges. In vertical videos keep the lowest quarter and the right edge free: the apps put their buttons there.
    - Never on top of each other. A text or title without a "position" goes below what can be read there at that time, or above it.
    - One font, two weights. add_title has finished designs (list_effects with "kind": "titles") that beat most of what can be built by hand.
    - "gradient": ["#FF5FA2", "#7B5CFF"] lets letters fade from one color to another, shapes too. With a direction: {"from": "#FF5FA2", "to": "#7B5CFF", "angle": 0}; 0 runs left to right, 90 top to bottom.

    ## Movement
    - Things that move ease: "easyEase", "easeOut" for arriving, "easeIn" for leaving, "overshoot" for playful things. "linear" is for slow zooms, turning wheels and scrolling credits.
    - Little is enough: photos want 4 to 10 percent of zoom over the whole clip (motion "Slow Push In" or "Ken Burns").
    - Arriving takes 0.3 to 0.7 seconds. Several things arrive one after another, 0.1 seconds apart.
    - Fast movements need "motionBlur": true (apply_motion sets it by itself).
    - A slowed video, or a nested composition with videos, stutters until it has "slowMotion": "opticalFlow", which makes new frames between their own (speed_ramp sets it by itself); for water and smoke "blendFrames" is as good.

    ## Effects, color, transitions
    - Decide on one world (clean, film, tape, neon) and stay in it. apply_stack puts a whole one on.
    - An effect on an adjustment clip (add_adjustment) works on everything below it, titles too. That is how old tape looks real. With “look” it is one grade over all of it.
    - The look comes last, on "all", at 50 to 80 percent. Black and white photos together with colored ones look like an accident.
    - Straight cuts are the normal case. A cross dissolve says that time has passed; whip, flash and glitch need a loud beat.

    ## Sound
    - Music makes half of the effect. It starts at 0, and ends with the picture ("end": "end", "fadeOut": 1.5).
    - match_loudness makes voices and music as loud as they should be; duck_music then turns the music down while somebody speaks.
    - voiceBoost makes speech clear, voiceIsolation takes noise and rooms away, lowCut takes rumble out.
    - Music that is longer than the video: end_with_picture. Cuts that should be on its beats: fit_cuts_to_beats.
    - Mute what disturbs: set with "muted": true, or detach_audio to keep only the sound.

    ## Is it done?
    Look at contact_sheet as if you saw it for the first time. Is it clear what it is about? Do two shots beside each other look the same? Then render_frame at every title, in the middle of every transition and effect, and at the last moment. check should have no problems left; what it calls worth a look is for you to decide.
    """

    // MARK: Recipes

    static let recipes = """
    # Recipes

    Copy one, put the full paths you were given where <path of …> stands, and your own words, send it, look at the picture that comes back. The steps work one by one as well; then every call names the project.

    ## Beat montage
    Photos, videos or whole folders, cut to a song: short where it is loud, long where it is calm. Without "duration" it takes what the material is good for.
    ```json
    {"op": "batch", "ops": [
      {"op": "create_project", "name": "Summer", "format": "landscape"},
      {"op": "cut_to_beat", "music": "<path of a song>", "media": ["<path of a folder with videos and pictures>"], "duration": 20, "look": "Golden Reel"},
      {"op": "add_title", "title": "Big Headline", "texts": ["Summer 2025"], "at": 0.3, "duration": 2.5},
      {"op": "contact_sheet"}
    ]}
    ```

    ## Vertical short with captions
    Captions come from an SRT file or from a list; their times are those of the video before the pauses are cut out, so add them first. Without "captions" the words are written down from the voice (for that chimeraEDIT has to be open, and allowed once to listen).
    ```json
    {"op": "batch", "ops": [
      {"op": "create_project", "name": "Bread", "format": "vertical"},
      {"op": "add_clip", "media": "<path of a video of somebody who speaks>", "fit": "fill", "as": "talk"},
      {"op": "add_captions", "style": "Word Pop", "captions": [
        {"start": 0.1, "end": 1.4, "text": "Nobody tells you this"},
        {"start": 2, "end": 3.2, "text": "about making bread"}]},
      {"op": "remove_silence"},
      {"op": "add_text", "text": "3 bread mistakes", "at": 0, "duration": 2.5, "position": "0, -560", "size": 96, "boxColor": "#000000B0", "motion": "Pop, Fade Out"},
      {"op": "add_effect", "clip": "main lane", "effect": "voiceBoost"},
      {"op": "contact_sheet"}
    ]}
    ```

    ## Interview
    Pauses out, a name, music that steps back while someone speaks.
    ```json
    {"op": "batch", "ops": [
      {"op": "create_project", "name": "Interview", "format": "landscape"},
      {"op": "add_clip", "media": "<path of a video of somebody who speaks>"},
      {"op": "remove_silence"},
      {"op": "add_effect", "clip": "main lane", "effect": "voiceBoost"},
      {"op": "add_title", "title": "Clean Line", "texts": ["Ada Lovelace", "Mathematician"], "at": 1, "duration": 3},
      {"op": "add_clip", "media": "<path of a song>", "end": "end", "fadeOut": 2},
      {"op": "match_loudness", "clip": "main lane"},
      {"op": "duck_music"},
      {"op": "render_frame", "at": 2}
    ]}
    ```

    ## Retro VHS intro
    The tape effect lies over everything on an adjustment clip, so the title looks recorded too.
    ```json
    {"op": "batch", "ops": [
      {"op": "create_project", "name": "Tape intro", "format": "landscape"},
      {"op": "add_clip", "media": "<path of a video>", "duration": 5, "fit": "fill", "as": "shot"},
      {"op": "animate", "clip": "$shot.clip", "property": "scale", "from": 100, "to": 112, "ease": "linear"},
      {"op": "add_text", "text": "SUMMER 1994", "at": 0.8, "duration": 3.8, "size": 170, "motion": "Tracking Close, Fade Out"},
      {"op": "add_transition", "transition": "staticBurst", "clip": "$shot.clip", "side": "start", "duration": 0.6},
      {"op": "add_adjustment", "effect": "vhs", "preset": "Rented Too Often"},
      {"op": "render_frame", "at": 2.5}
    ]}
    ```

    ## Speed ramp
    Fast up to the moment that counts, slow through it, then on. "time" is seconds from the clip's start. "style": "hero" does it without points.
    ```json
    {"op": "batch", "ops": [
      {"op": "create_project", "name": "Jump", "format": "landscape"},
      {"op": "add_clip", "media": "<path of a video of a jump>", "volume": 0, "as": "jump"},
      {"op": "speed_ramp", "clip": "$jump.clip", "points": [{"time": 0, "speed": 1}, {"time": 1, "speed": 3}, {"time": 1.4, "speed": 0.3}, {"time": 3, "speed": 0.3}, {"time": 3.4, "speed": 1.5}]},
      {"op": "apply_motion", "clip": "$jump.clip", "motion": "Punch Zoom", "at": 1.4},
      {"op": "contact_sheet"}
    ]}
    ```

    ## Picture in picture
    ```json
    {"op": "batch", "ops": [
      {"op": "create_project", "name": "Reaction", "format": "landscape"},
      {"op": "add_clip", "media": "<path of a video of a screen>", "volume": 20},
      {"op": "add_clip", "media": "<path of a video of a face>", "lane": 1, "at": 0.5, "end": "end", "scale": 30, "position": "bottom right", "motion": "Soft Pop", "as": "face"},
      {"op": "add_effect", "clip": "$face.clip", "effect": "roundCorners", "preset": "Card"},
      {"op": "render_frame", "at": 2}
    ]}
    ```

    ## Text behind a person
    The same clip twice with the text between them; from the copy in front everything but the person is cut away.
    ```json
    {"op": "batch", "ops": [
      {"op": "create_project", "name": "Hello", "format": "landscape"},
      {"op": "add_clip", "media": "<path of a video of a person>", "duration": 4, "as": "person"},
      {"op": "add_text", "text": "HELLO", "at": 0, "duration": 4, "size": 420, "motion": "Rise"},
      {"op": "duplicate", "clip": "$person.clip", "lane": 2, "as": "front"},
      {"op": "add_effect", "clip": "$front.clip", "effect": "cutout"},
      {"op": "render_frame", "at": 2}
    ]}
    ```

    ## Video inside letters
    ```json
    {"op": "batch", "ops": [
      {"op": "create_project", "name": "Ocean", "format": "landscape"},
      {"op": "add_clip", "media": "<path of a video>", "duration": 4, "fit": "fill", "as": "sea"},
      {"op": "add_text", "text": "OCEAN", "at": 0, "duration": 4, "size": 440, "as": "word"},
      {"op": "set_matte", "clip": "$sea.clip", "by": "$word.clip"},
      {"op": "animate", "clip": "$word.clip", "property": "scale", "from": 100, "to": 110, "ease": "linear"},
      {"op": "render_frame", "at": 2}
    ]}
    ```
    """

    // MARK: Values

    static let values = """
    # Commands

    Names are read leniently: add_clip, addClip and "add clip" are the same, as are many other words. Effects, motions and transitions work as commands, too: {"op": "vhs", "project": "trip", "clip": "c1"}. What isn't understood is told.

    - Times: 3.5, "0:03.5", "12f" (frames), "50%", "end", "end-2", "beat 8", "bar 3", "start of c3", "end of c3", the name of a marker.
    - Clips: an id (c3), a name, several with commas, a title (c2–c5, or one of its clips), or "all", "main lane", "lane 1", "videos", "images", "texts", "music", "captions", "first", "last", "selected" (in the app).
    - Properties: set takes many at once, for any clips: {"op": "set", "project": "trip", "clip": "c1, c2", "set": {"scale": 120, "opacity": "50%", "blend": "screen"}}. get_clip lists what a clip has.
      All pictures: position, scale, rotation, opacity, anchor, rotationX, rotationY, depth, skew, cropLeft…, blend, fit, motionBlur. Videos: slowMotion. Sound: volume, pan, fadeIn, fadeOut, muted. Text: text, font, size, weight, color, gradient, tracking, align, wrap, strokeWidth, strokeColor, boxColor, reveal… Shapes: shape, shapeSize, fill, gradient, stroke, strokeWidth, corner, trimEnd… Any clip: name, start, duration, speed, lane, enabled.
    - Effect settings: "glow.amount" or "e5.amount" wherever a property is asked for.
    - Directions: "direction": "left" (or up, "from the top", horizontal…), or in the name: "wipe up", "slide in left", "fade to white".
    - Animation: animate moves one property from … to … between two times of the clip (0 is its start). For more points: "keyframes": [{"time": 0, "value": 0}, {"time": 1, "value": 100, "ease": "easeOut"}].
      A title moves, turns, grows and fades as a whole, whichever of its clips is named. Words, letters, colors and effects are those of the clip that is named.
    - Titles and stickers stick to what moves in a video: {"op": "track", "project": "trip", "clip": "c1", "box": "40, 25, 52, 48", "at": 2, "attach": "c5"}. The box: left, top, right, bottom in percent of the render_frame at that moment. Or "follow": "face".
    - Eases: linear, easyEase, easeIn, easeOut, overshoot, bounce, spring, hold and more (list_effects with "kind": "easings"), or a bezier like "0.2, 0.9, 0.1, 1".
    - Colors: names (gold, hot pink) or "#RRGGBB", with two more digits for how opaque.
    - Places: "center", "top left", "bottom", "x, y" in pixels from the middle (y goes down), or "50%, 80%" from the top left corner.
    - Groups: "comp" is the id of a group to work inside of.
    - Pointing at something: {"op": "add_shape", "project": "trip", "shape": "arrow", "from": "20%, 80%", "to": "55%, 40%"}.
    """

    // MARK: Shaders

    static let shaders = """
    # Effects of your own

    create_effect takes an effect as data: its settings and one function in Metal. It is compiled at once; errors come back with their lines. Then it works like the built-in ones, in the app too, and any number, angle, spot or color can be animated. Sending the same id again replaces it, and the one before is kept.
    ```json
    {"op": "create_effect", "definition": {
      "id": "softWave", "name": "Soft Wave", "category": "distort", "about": "Bends the picture in slow waves.",
      "params": [
        {"id": "height", "kind": "px", "default": 30, "min": 0, "max": 400},
        {"id": "length", "kind": "px", "default": 300, "min": 20, "max": 4000},
        {"id": "speed", "kind": "number", "default": 0.5, "min": 0, "max": 5}],
      "presets": [{"name": "Gentle", "values": {"height": 12, "length": 700}}],
      "animated": true,
      "shader": "float4 effect(FX fx, P p) {\\n  float push = sin(fx.pos.y / p.length * TAU - fx.time * p.speed * TAU) * p.height;\\n  return fx.src(fx.uv + float2(push, 0) / fx.size, 2);\\n}"
    }}
    ```
    The function gives the color of the pixel at fx.uv, multiplied by its alpha.

    - Settings are p.<id>. Kinds: number, integer, percent (0 to 1 in the shader), px (already right for the size of the picture), angle (radians), spot (a place, float2 like uv), color (float4), toggle (bool), choice ("options": ["soft", "hard"], an int in the shader), seed.
    - fx.uv: 0, 0 is top left, 1, 1 bottom right. fx.pos and fx.size: the same in pixels. fx.px: pixels for one pixel of a 1080 frame; multiply fixed sizes by it. fx.aspect. fx.centered(): square coordinates around the middle, y from -0.5 to 0.5.
    - fx.time: seconds since the clip started. fx.progress: 0 to 1 through the clip. fx.loud: loudness now, 0 to 1. fx.beat: seconds since the last beat marker. "animated": true when it moves by itself.
    - fx.src(uv, edges): the picture; edges 0 clear, 1 stretched, 2 mirrored, 3 repeated.
    - Helpers: vnoise(p), fbm(p), rgb2hsv, hsv2rgb, sdBox, blendScreen(a, b), plain(c) and premul(rgb, a) to change a color without its alpha. Grain picks a new pattern with floor(fx.time * 24.0).
    - "kind": "generator" makes a picture of its own (there is no fx.src), for add_generator.
    - "kind": "transition": fx.from(uv) and fx.to(uv) are the two pictures. At fx.progress 0 it has to give exactly the first, at 1 exactly the second.
    - A loop ends by itself after \(Leash.most) rounds. do … while, #include and functions that call themselves are refused, and so is what takes a second for one picture in HD.
    - Several steps: "passes": [{"run": "bright", "scale": 0.5}, {"blur": 20}, {"run": "effect"}]. fx.prev(uv) is the step before, fx.pass(0, uv) the first one.
    """
}
