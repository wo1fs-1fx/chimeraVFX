import Foundation

/// What commands are called in After Effects, Final Cut Pro and Premiere, and by people in a hurry: the command palette and the
/// shortcut sheet find them by these words too, the first ones best. In front of the colon stands a command, a tool, or a menu for
/// everything in it. What stands before a semicolon means it and nothing else: "slow" is half the speed.
enum CommandWords {
    static func of(_ titles: [String]) -> String { titles.compactMap { all[$0] }.flatMap { $0.components(separatedBy: ";").reversed() }.joined(separator: " ") }
    static func just(_ title: String) -> Set<String> {
        let parts = (all[title] ?? "").components(separatedBy: ";")
        return parts.count < 2 ? [] : Set(parts[0].components(separatedBy: ", "))
    }

    /// What people look for and this app doesn't do, with the way around it; and what it has at a setting and not in a menu, with the way there.
    /// Other things are found by the same words, and lead astray.
    static func missing(_ query: String) -> String? {
        let q = query.lowercased().replacingOccurrences(of: "-", with: " ")
        func has(_ words: String...) -> Bool { words.contains { q.contains($0) } }
        if has("voice over", "voiceover", "narrat", "microphone", "dictaphone", "record my", "record a", "record voice", "record sound") {
            return "A voice can’t be recorded here. Record it with your phone or another app, then drop the file on the timeline."
        }
        if has("stabili", "steady", "anti shake", "remove shak", "shake reduction", "deshake", "gyro") {
            return "A shaky video can’t be made steady here. Played slower it looks calmer."
        }
        if has("track camera", "camera track", "planar track", "match move", "matchmove") {
            return "The camera itself isn’t worked out. But what stands still in the picture can be followed too: Follow Something in the Video, in the Clip menu."
        }
        if has("pixel motion blur", "force motion blur") { return "The effect Real Motion Blur finds what moves inside a video and blurs it along its way." }
        if has("expression") { return "⌥-click the diamond of a setting to write its expression, in the inspector or on the timeline." }
        if has("track matte", "alpha matte", "luma matte", "clipping mask") { return "Matte, under Blending in the inspector, shows a clip only inside another one: a video in big letters." }
        if has("trim path") { return "An outline draws itself with Trim and Dash, in the inspector of a shape." }
        if has("3d layer", "3d camera", "camera layer") { return "Every picture can be turned and moved in depth, under 3D in the inspector. A null that others follow moves them all, as a camera would." }
        return nil
    }

    static let all: [String: String] = Dictionary(list.split(separator: "\n").map { l in
        let p = l.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        return (p[0], p[1])
    }, uniquingKeysWith: { a, _ in a })

    private static let list = """
        About chimeraVFX: version license credits
        Settings…: settings, preferences, options; prefs
        New Project: create sequence composition
        New Project from Files…: create import open
        Projects…: open home start screen recent browse
        Save: store
        Import Media…: music, song, songs, sound, sounds, audio, photo, photos, picture, pictures, image, images, video, videos, files; add footage open
        Export…: share, render, download, mp4; output movie publish save send mov gif prores hevc h264 youtube tiktok instagram upload
        Recent Exports: render queue
        Save Picture…: frame still snapshot screenshot image photo png thumbnail poster
        Copy Picture: frame still snapshot screenshot image photo
        Save Captions…: export subtitles srt vtt closed
        Project Format: vertical, 9:16, aspect ratio, ratio, 16:9, tiktok, instagram, reels, shorts, stories; settings resolution frame rate fps canvas size properties composition sequence dimensions square background length duration
        Rename Project…: name
        Duplicate Project: save as copy version
        Show Project in Finder: reveal folder file
        Undo: back revert
        Redo: again forward
        History: undo steps back versions
        Earlier Versions…: history backup backups restore recover revert autosave time machine
        Paste Effects: attributes copy
        Paste Effects and Motion: attributes copy keyframes
        Save Effects as Stack…: preset keep own favorite look combination
        Duplicate: copy, clone;
        Delete: remove erase lift
        Delete and Close Gap: ripple remove extract
        Delete and Leave Gap: lift replace with gap remove
        Select All: everything
        Deselect All: none unselect
        Find in Library: search browser
        Split at Playhead: cut, split, slice, divide; blade razor layer
        Split All Lanes: blade razor cut slice divide
        Trim Start to Playhead: top head cut left before
        Trim End to Playhead: tail end cut right after
        Trim Edge to Playhead: extend edit trim roll cut longer shorter lengthen
        Move Start to Playhead: layer begin here shift slide
        Move End to Playhead: layer finish here shift slide
        Speed: retime
        25 %: slow motion slower slowmo quarter
        50 %: slow motion, slow, slowmo, slow mo, slower, slow down, speed; half
        75 %: slow motion slower slowmo
        100 %: normal speed; original
        125 %: fast faster speed up
        150 %: fast faster speed up
        200 %: fast, faster, fast forward, speed up, time lapse, timelapse, hyperlapse, speed; double twice
        400 %: fast faster speed up time lapse timelapse hyperlapse
        Fit to Frame: scale comp canvas
        Fill Frame: scale cover comp canvas
        Picture in Picture: pip, facecam, webcam, reaction; small corner inset overlay floating
        Split Screen: side by side, splitscreen, collage, duet; grid dual two half halves both layout
        Center in Frame: align middle position
        Line Up: align alignment distribute arrange layout row column
        Equal Gaps Across: distribute horizontally space spacing evenly
        Equal Gaps Down: distribute vertically space spacing evenly
        Center Anchor: pivot origin anchor point middle content
        Flip Horizontally: mirror horizontal, mirror, flip;
        Flip Vertically: mirror vertical upside
        Rotate 90° Right: turn clockwise
        Rotate 90° Left: turn counterclockwise
        Bring Forward: front above arrange order
        Send Backward: back behind below arrange order
        Reset Transform: position scale rotation
        Reverse: rewind, backwards, backward;
        Freeze Frame: freeze, still; hold pause
        Time Remap: speed ramp velocity
        Repeat Frames: frame sampling duplicate nearest between slow motion
        Blend Frames: frame blending, frame mix; between slow motion interpolation
        Optical Flow: pixel motion, smooth slow motion, frame interpolation, interpolate frames, interpolation, in between frames; frames between slowmo morph
        Blend Mode: blending composite
        Label Color: tag
        Motion Blur: shutter
        Stagger: sequence layers offset cascade delay one after another
        Enabled: hide disable show visible visibility eye
        Muted: silent off quiet silence
        Solo: only
        Locked: protect unlock
        Follow Something in the Video…: motion tracking, motion track, track motion, tracking, tracker, track object, object tracking, point track; track stick pin attach sticker title moving face person null
        Follow a New Null: parent parenting group controller rig camera pick whip
        Turn Along Its Path: auto-orient auto orient orientation direction rotate face
        Move to Lane Above: bring forward front up arrange order
        Move to Lane Below: send backward back behind down arrange order
        Sound: audio
        Duck Under Voice: ducking lower music quieter background sidechain voiceover
        Match Loudness: normalize volume level equal gain balance louder
        End with the Picture: music fade out, fade music, fade out music, trim song;
        Cut Out Pauses: jump cut, jump cuts, remove silence, silence; gaps tighten dead air
        Captions from Speech…: subtitles, captions, subtitle, caption, auto captions, transcribe, transcription; text srt
        Detach Audio: extract audio, separate audio; separate extract unlink sound expand
        Link Clips: group together sync
        Unlink Clips: ungroup separate
        Nest Clips: precompose pre-compose precomp compound group composition combine merge
        Unnest Clips: ungroup break apart decompose uncompose separate composition compound
        Open Nested Clip: precomp compound composition enter
        Leave Nested Clip: precomp compound composition exit parent
        Rename…: name
        Show Keyframes: reveal animated properties
        Curve Editor: graph speed value velocity bezier keyframe interpolation
        Add Keyframe: set stopwatch record
        Position Keyframe: move location place
        Scale Keyframe: size zoom
        Rotation Keyframe: rotate turn angle
        Opacity Keyframe: transparency fade alpha
        Anchor Keyframe: anchor point pivot
        Easy Ease: smooth bezier keyframe assistant
        Smooth: bezier auto continuous keyframe interpolation
        Linear: straight keyframe interpolation
        Hold: toggle step keyframe interpolation
        Curve: easing interpolation
        Reverse Keyframes: time-reverse time backwards flip
        Rove Across Time: roving keyframes even constant speed through glide smooth path
        Next Keyframe: jump
        Previous Keyframe: jump
        Text: title layer caption
        Shape: vector layer
        Ellipse: circle oval
        Rectangle: square box
        Solid: layer
        Adjustment Clip: layer
        Null: object layer
        Gap: empty black space pause slug
        Add Marker: flag note bookmark
        Add Beat: rhythm music
        Remove All Markers: delete clear
        Remove All Beats: delete clear
        Range Around Clips: mark in out clip selection selected work area
        Select Everything After Playhead: forward right following rest track
        Close Gaps: remove empty space gap
        Find Beats: beat, beats, bpm, tempo; detect detection music rhythm sync metronome
        Fit Cuts to Beats: beat sync, sync, cut to the beat; align snap edit music rhythm montage automatic auto move
        Find Scene Cuts: detect detection scenes shots edits
        Range Start: in point mark set work area
        Range End: out point mark set work area
        Clear Range: in out points work area
        Delete Range: extract ripple cut out remove in out
        Next Marker: jump beat
        Previous Marker: jump beat
        Next Cut: jump edit
        Previous Cut: jump edit
        Go to Start: home beginning
        Go to End: last
        Play: pause preview
        Play Around Playhead: preview review check cut edit transition seconds before after
        Loop: repeat cycle
        Playback Quality: preview resolution proxy performance
        Zoom In: closer
        Zoom to Fit: whole timeline back
        Zoom to Selection: closer clip back
        Snapping: magnet
        Skimming: hover scrub
        Magnetic Lane: storyline ripple position
        Library: browser panel sidebar
        Browse: library panel
        Media: files footage photos bin
        Effects: filters fx
        Titles: text templates
        Motion: animation presets
        Looks: grade grading luts filters color
        Inspector: properties effect controls panel sidebar
        Agent Activity: log ai
        Handles on the Picture: transform controls overlays
        Safe Areas: margins guides action title
        Snapping on the Picture: magnet align guides
        Grid: guides thirds rulers
        Checkerboard: alpha transparency background
        Fit Picture: viewer zoom whole
        Actual Size: 100 viewer zoom pixels
        Picture Only: full screen fullscreen theater
        Enter Full Screen: fullscreen
        Keyboard Shortcuts: hotkeys keys
        Show Me Around: help, tutorial, how to, tour; guide intro learn
        Connect an Agent…: ai claude mcp assistant codex llm
        Select Tool: selection pointer arrow
        Blade Tool: razor cut split knife
        Slip Tool: slide move between trim
        Pan Tool: hand scroll
        Zoom Tool: magnify
        Rectangle Tool: draw mask square box shape
        Ellipse Tool: draw mask circle oval shape
        Pen Tool: draw mask path shape
        Text Tool: text; type
        Position: move place
        Scale: size, resize, bigger, smaller; zoom
        Rotation: rotate turn angle spin
        Opacity: transparency, transparent; fade alpha
        Anchor Point: pivot origin center
        Volume: loud, louder, quiet, quieter; audio level levels gain loudness sound db
        """
}
