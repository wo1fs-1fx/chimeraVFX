import Foundation

/// What commands are called in After Effects, Final Cut Pro and Premiere, and by people in a hurry: the command palette and the
/// shortcut sheet find them by these words too, the first ones best. In front of the colon stands a command, a tool, or a menu for
/// everything in it.
enum CommandWords {
    static func of(_ titles: [String]) -> String { titles.compactMap { all[$0] }.joined(separator: " ") }

    /// What people look for and this app doesn't do, with the way around it. Other things are found by the same words, and lead astray.
    static func missing(_ query: String) -> String? {
        let q = query.lowercased().replacingOccurrences(of: "-", with: " ")
        func has(_ words: String...) -> Bool { words.contains { q.contains($0) } }
        if has("voice over", "voiceover", "narrat", "microphone", "dictaphone", "record my", "record a", "record voice", "record sound") {
            return "A voice can’t be recorded here. Record it with your phone or another app, then drop the file on the timeline."
        }
        if has("stabili", "steady", "anti shake", "remove shak", "shake reduction", "deshake", "gyro") {
            return "A shaky video can’t be made steady here. Played slower it looks calmer."
        }
        return nil
    }

    static let all: [String: String] = Dictionary(list.split(separator: "\n").map { l in
        let p = l.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        return (p[0], p[1])
    }, uniquingKeysWith: { a, _ in a })

    private static let list = """
        About chimeraVFX: version license credits
        Settings…: preferences prefs options
        New Project: create sequence composition
        New Project from Files…: create import open
        Projects…: open home start screen recent browse
        Save: store
        Import Media…: add files footage photos videos music open
        Export…: render share output movie publish save send mp4 mov gif prores hevc h264 youtube tiktok instagram upload
        Recent Exports: render queue
        Save Picture…: frame still snapshot screenshot image photo png thumbnail poster
        Copy Picture: frame still snapshot screenshot image photo
        Save Captions…: export subtitles srt vtt closed
        Project Format: aspect ratio vertical 9:16 16:9 settings resolution frame rate fps canvas size properties composition sequence dimensions square background length duration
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
        Duplicate: copy clone
        Delete: remove erase lift
        Delete and Close Gap: ripple remove extract
        Delete and Leave Gap: lift replace with gap remove
        Select All: everything
        Deselect All: none unselect
        Find in Library: search browser
        Split at Playhead: cut blade razor slice divide
        Split All Lanes: blade razor cut slice divide
        Trim Start to Playhead: top head cut left before
        Trim End to Playhead: tail end cut right after
        Trim Edge to Playhead: extend edit trim roll cut longer shorter lengthen
        Move Start to Playhead: layer begin here shift slide
        Move End to Playhead: layer finish here shift slide
        Speed: slow motion fast up down slower faster retime timelapse
        Fit to Frame: scale comp canvas
        Fill Frame: scale cover comp canvas
        Picture in Picture: pip small corner inset overlay facecam webcam reaction floating
        Split Screen: side by side splitscreen collage grid duet dual two half halves both layout
        Center in Frame: align middle position
        Line Up: align alignment distribute arrange layout row column
        Equal Gaps Across: distribute horizontally space spacing evenly
        Equal Gaps Down: distribute vertically space spacing evenly
        Center Anchor: pivot origin anchor point middle content
        Flip Horizontally: mirror horizontal
        Flip Vertically: mirror vertical upside
        Rotate 90° Right: turn clockwise
        Rotate 90° Left: turn counterclockwise
        Bring Forward: front above arrange order
        Send Backward: back behind below arrange order
        Reset Transform: position scale rotation
        Reverse: backwards rewind
        Freeze Frame: still hold pause
        Time Remap: speed ramp velocity
        Blend Mode: blending composite
        Label Color: tag
        Motion Blur: shutter
        Stagger: sequence layers offset cascade delay one after another
        Enabled: hide disable show visible visibility eye
        Muted: silent off quiet silence
        Solo: only
        Locked: protect unlock
        Follow a New Null: parent parenting group controller rig camera pick whip
        Turn Along Its Path: auto orient orientation direction rotate face
        Move to Lane Above: bring forward front up arrange order
        Move to Lane Below: send backward back behind down arrange order
        Sound: audio
        Duck Under Voice: ducking lower music quieter background sidechain voiceover
        Match Loudness: normalize volume level equal gain balance louder
        End with the Picture: music fade out trim song
        Cut Out Pauses: jump cut silence remove gaps tighten dead air
        Captions from Speech…: subtitles transcribe transcription text srt auto
        Detach Audio: separate extract unlink sound expand
        Link Clips: group sync
        Unlink Clips: ungroup separate
        Nest Clips: precompose pre-compose precomp compound group composition combine merge
        Unnest Clips: ungroup break apart decompose uncompose separate composition compound
        Open Nested Clip: precomp compound composition enter
        Leave Nested Clip: precomp compound composition exit parent
        Rename…: name
        Show Keyframes: reveal animated properties
        Curve Editor: graph speed value velocity bezier
        Add Keyframe: set stopwatch record
        Easy Ease: smooth bezier
        Smooth: bezier auto continuous
        Linear: straight
        Hold: toggle step
        Curve: easing interpolation
        Reverse Keyframes: time backwards flip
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
        Find Beats: detect detection music rhythm tempo bpm sync metronome
        Fit Cuts to Beats: cut to the beat sync align snap edit music rhythm montage automatic auto move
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
        Show Me Around: tour tutorial guide intro
        Connect an Agent…: ai claude mcp assistant codex llm
        Select Tool: selection pointer arrow
        Blade Tool: razor cut split knife
        Slip Tool: slide move between trim
        Pan Tool: hand scroll
        Zoom Tool: magnify
        Rectangle Tool: draw mask square box shape
        Ellipse Tool: draw mask circle oval shape
        Pen Tool: draw mask path shape
        Text Tool: type
        Position: move place
        Scale: size resize zoom bigger smaller
        Rotation: rotate turn angle spin
        Opacity: transparency transparent fade alpha
        Anchor Point: pivot origin center
        Volume: audio level levels gain loudness loud louder quiet quieter sound db
        """
}
