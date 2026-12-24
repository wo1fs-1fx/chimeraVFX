import EditCore

/// What a client is shown of the commands. Every word of it is in the model's head with every single step, so these are the commands and arguments
/// that make videos. All the others work as well, and help(command) tells about them.
enum ToolLists {
    typealias Tool = (op: Op, args: [Arg])

    /// For small models: the commands of the guide's first page, each with what it takes most of the time.
    static let basic = lines("""
    guide: topic
    list_projects:
    create_project: name format
    update_project: format
    read_project:
    undo:
    import_media: files
    look_at_media: media
    cut_to_beat: music media duration replace
    add_clip: media at in duration end fit volume
    add_title: title texts at duration
    add_text: text at duration position size color motion
    add_generator: generator at duration
    set: clip set
    trim: clip start end duration
    split: at clip
    move: clip to before after
    delete_clips: clip
    delete_range: from to
    fit_media: clip
    animate: clip property from to start end ease
    apply_motion: clip motion
    list_effects: query kind
    add_effect: clip effect settings
    style: clip style
    apply_look: clip look
    add_transition: transition clip at duration
    render_frame: at
    contact_sheet:
    check:
    export_video: file format size
    batch: ops
    """) { arg, named in named.contains(arg.name) }

    /// For most: all that is needed often. Behind the names is what isn't.
    static let full = lines("""
    guide:
    help:
    list_projects:
    create_project: width height
    update_project: name width height fps background range notes magnetic shutter
    read_project:
    undo:
    import_media: describe
    look_at_media:
    analyze_media: language markers
    cut_to_beat: keep_sound music_start fit speed
    add_clip: how effect
    add_title: scale lane end
    add_text: effect lane
    add_shape: end lane
    add_generator: how before preset end
    get_clip:
    set: at
    trim: ripple
    split:
    move:
    duplicate:
    delete_clips: ripple
    delete_range: keep
    fit_media: blur
    speed_ramp: smooth slowMotion
    freeze_frame:
    animate: loop
    apply_motion: at
    track: point rotation from to null
    list_effects:
    describe_effect:
    add_effect: mask called
    set_effect: at mask called
    remove_effect:
    style: exact
    apply_look: fade glow teal_orange
    add_transition: align ease preset
    add_captions: language offset
    remove_silence: minimum padding
    match_loudness:
    duck_music: amount
    render_frame: transparent width
    contact_sheet: from to
    check: quick
    export_video: audio fps transparent wait max_mb clip
    export_status:
    batch: atomic label
    """) { arg, named in !named.contains(arg.name) && arg.name != "comp" }

    private static func lines(_ s: String, _ shown: (Arg, Set<String>) -> Bool) -> [Tool] {
        s.split(separator: "\n").compactMap { line in
            let w = line.split(whereSeparator: { ": ".contains($0) }).map(String.init), named = Set(w.dropFirst())
            guard let op = Op.find(w[0]) else { return nil }
            assert(named.isSubset(of: op.args.map(\.name)), "\(op.name) has no \(named.subtracting(op.args.map(\.name)))")
            return (op, op.args.filter { $0.required || shown($0, named) })
        }
    }
}
