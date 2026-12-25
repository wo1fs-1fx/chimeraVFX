# chimeraEDIT for agents

<!-- Made by "chimeraedit docs" from Sources/EditAgent (Guide.swift and the table of commands). Change it there. -->

chimeraEDIT is a video editor for the Mac: a magnetic timeline, keyframes with easing, effects, titles, music. Agents
edit in it with the `chimeraedit` command, over MCP, or over a local HTTP API. All three run the same commands on the
same projects. With the app open, every change shows up there at once, and the person can undo it like one of their
own; without the app the commands work on the project files. Nothing leaves the Mac. Until version 0.2 it was called
chimeraVFX: the `chimeravfx` command, `CHIMERAVFX_…` variables and the old folder go on working where they were in use.
An MCP server that was set up with a path in `chimeraVFX.app` needs the new one (below), and a Head in Chimera an update:
`chimeraedit chimera add`.

Working on tool calls, here or in another app? `docs/TOOL-CALLS.md` in the repository says what small models really send,
how it is read here, and how to test that, with a model and without one.

## Connect

**Command line.** The tool is inside the app, and `scripts/install.sh` links it to `~/.local/bin/chimeraedit`:

```bash
/Applications/chimeraEDIT.app/Contents/Helpers/chimeraedit --help
```

```bash
chimeraedit guide                       # how to make good videos: the text below
chimeraedit ops                         # all commands; "chimeraedit help add_clip" tells all about one
chimeraedit create_project "Trip to Rome" format=vertical
chimeraedit add_clip trip-to-rome '<path of a video>' in=2 duration=4
chimeraedit add_text trip-to-rome "Rome" at=0.5 duration=3 motion="Rise, Fade Out"
chimeraedit set trip-to-rome c2 scale=110 opacity=80%        # the ids of clips are in the answers and in read_project
chimeraedit render_frame trip-to-rome at=1 --picture frame.jpg
chimeraedit apply edit.json trip-to-rome      # a list of commands as one step; "-" reads standard input
chimeraedit export_video trip-to-rome file=rome.mp4
```

`--json` prints the whole reply, `--agent <name>` (or `CHIMERAEDIT_AGENT`) says who makes the changes, `--offline` works on the
files even when the app is open, `CHIMERAEDIT_PROJECT` names the project for commands without one, and `CHIMERAEDIT_HOME` is
another folder for projects. `name=@file` puts in what is in a file.

**MCP.** `chimeraedit mcp` is an MCP server on standard input and output. Claude Code:

```bash
claude mcp add chimeraedit -- /Applications/chimeraEDIT.app/Contents/Helpers/chimeraedit mcp
```

Other clients (`mcpServers` JSON):

```json
{ "mcpServers": { "chimeraedit": { "command": "/Applications/chimeraEDIT.app/Contents/Helpers/chimeraedit", "args": ["mcp"] } } }
```

Tools: `guide`, `help`, `list_projects`, `create_project`, `update_project`, `read_project`, `undo`, `import_media`, `look_at_media`, `analyze_media`, `cut_to_beat`, `add_clip`, `add_title`, `add_text`, `add_shape`, `add_generator`, `get_clip`, `set`, `trim`, `split`, `move`, `duplicate`, `delete_clips`, `delete_range`, `fit_media`, `speed_ramp`, `freeze_frame`, `animate`, `apply_motion`, `track`, `list_effects`, `describe_effect`, `add_effect`, `set_effect`, `remove_effect`, `style`, `apply_look`, `add_transition`, `add_captions`, `remove_silence`, `match_loudness`, `duck_music`, `render_frame`, `contact_sheet`, `check`, `export_video`, `export_status`, `batch`.

Every other command can be called by its name too, or inside `batch`. For small models `"args": ["mcp", "--tools", "basic"]` shows
only `guide`, `list_projects`, `create_project`, `update_project`, `read_project`, `undo`, `import_media`, `look_at_media`, `cut_to_beat`, `add_clip`, `add_title`, `add_text`, `add_generator`, `set`, `trim`, `split`, `move`, `delete_clips`, `delete_range`, `fit_media`, `animate`, `apply_motion`, `list_effects`, `add_effect`, `style`, `apply_look`, `add_transition`, `render_frame`, `contact_sheet`, `check`, `export_video`, `batch`. `--tools all` shows every command, `--tools add_clip,set,render_frame` just these. Pictures come back as images. The
name of the client is the author of its changes.

Keep one server open for a whole job. While it waits it takes no processor time, and two minutes after the last command only about 5 MB of memory. An
edit takes it some milliseconds; on the command line every command starts the program anew, which costs several times as much.

**HTTP.** While the app is open it listens on `127.0.0.1:47830`, or the next free port; `chimeraedit serve` does the same without the
app. `~/Library/Application Support/chimeraEDIT/agent.json` holds the port and a token that only the user can read. Send commands to
`POST /v1/command` with `Authorization: Bearer <token>`, and your name in `X-Chimera-Actor`. `GET /v1/ops` describes all commands,
`GET /v1/projects` lists the projects, `GET /v1/health` needs no token. Requests of web pages (with an `Origin`) are refused.
Pictures are base64 in `picture`; with `Accept: image/png` or `image/jpeg` the answer is the picture itself. With
`Accept: application/x-ndjson` progress comes in lines before the reply.

```python
import json, pathlib, urllib.request

info = json.loads((pathlib.Path.home() / "Library/Application Support/chimeraEDIT/agent.json").read_text())

def edit(**command):
    request = urllib.request.Request(
        f"http://127.0.0.1:{info['port']}/v1/command",
        data=json.dumps(command).encode(),
        headers={"Authorization": f"Bearer {info['token']}", "Content-Type": "application/json", "X-Chimera-Actor": "my-agent"})
    return json.load(urllib.request.urlopen(request))

project = edit(op="create_project", name="Trip to Rome", format="vertical")["project"]
reply = edit(op="add_clip", project=project, media="<path of a video>", duration=4)
print(reply["message"], reply["data"]["clip"])
```

## What comes back

```json
{"ok": true, "message": "Added c2 “forum” at 0–4 s on the main lane. The timeline is 4 s long.",
 "project": "trip-to-rome", "data": {"clip": "c2", "clips": ["c2"], "media": "m1", "start": 0, "end": 4, "lane": 0}, "warnings": [], "changed": true}
```

`message` is written to be read: it names what was made or changed, and an error (`"ok": false`) says what to do instead
(`There is no effect “glwo”. Did you mean “Glow”?`). `warnings` tell what was ignored or looks wrong. `data` has the same ids and
numbers for programs, and `changed` says whether a project is another way now than before. Over MCP the message and the warnings are
the text of the result.

## Making videos with chimeraEDIT

A project is one video. Its timeline has lanes:
- The main lane (0) is the story. Its clips follow each other without gaps; when one goes, the rest closes up.
- Lanes 1, 2, 3 lie on top of it: titles, logos, picture in picture.
- Lanes -1, -2 lie below it: music and voice.

Times are seconds. "0:03.5", "50%", "end", "end-2", "beat 8" and "end of c2" work too. Positions are pixels from the middle of the frame, y goes down; "top right" works too. Every reply names what it made: c1 is a clip, m1 a file, e1 an effect. Clips also go by their name, or "all", "main lane", "lane 1", "images", "texts", "captions", "last". A title is several clips that belong together, like c2–c5: naming one of them is enough to place, animate, trim or delete all of it. An error says how to put it right, a Note says what was ignored. Every change can be undone.

### Way of working
1. START: create_project with a name and a format (landscape, vertical, square). To go on with an old one: list_projects, read_project.
2. LOOK: import_media with full paths of files or folders, then look_at_media at what matters: it shows the file, and says what is in every shot and where it is best.
3. CUT: cut_to_beat makes a whole montage from music and media. Or tell it shot by shot: add_clip ("in" and "duration" pick the good part), then trim, split, move, delete_clips.
4. ADD what it needs: titles (add_title, add_text), transitions, music, captions. style gives clips a look and a movement in plain words: "old camcorder, slow push in". More exactly: apply_look, add_effect (list_effects finds them: "old tape", "glow"), apply_motion, animate.
5. CHECK: contact_sheet shows the whole video, render_frame one moment. Look at every title and every effect you made. check finds black gaps, unreadable text and distorted sound. Repair, then look again.
6. EXPORT: export_video. "format": "srt" writes the captions as a file.

### Many steps at once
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

### What makes it good
- The strongest picture comes first. Shots last 1.5 to 4 seconds, less where the music is loud. Cut on the beat.
- Titles have at most six words, are big, stay inside the frame, and stay for a second plus 0.3 for each word.
- Movement speeds up and slows down (an ease). Only slow zooms over a whole clip are linear.
- One look for all of it, one kind of transition, one or two strong effects where they matter. Most cuts need nothing.
- Nothing shakes that shouldn't: add_effect with "effect": "steady" calms what was filmed by hand, and pans stay.
- No black bars: fit_media. Music under a voice at 25 to 35 percent, or with the effect ducking.
- It ends on purpose: with the music, a last title or a fade (add_transition with "at": "end").

## What makes a video good

### Rhythm
- Open with the best picture. The first two seconds decide whether people stay.
- A shot stays until it has been understood: 1.5 to 4 seconds. Calm music takes long ones, a loud part half a second to one.
- Cut on beats: analyze_media with "markers": true, then use times like "beat 8". cut_to_beat does all of that.
- Cut in the middle of a movement, not when it has stopped. Two shots of the same thing from the same place look like a mistake; put another one between them.
- Speech: remove_silence takes the pauses out. Hide those cuts with other pictures on lane 1, or a small zoom ("scale": 108) on every other piece.
- Stop while it is good. 15 to 30 seconds are enough for a montage.

### Titles
- One idea, up to six words. Nobody reads two texts at once.
- Time to read: one second plus 0.3 seconds for each word. It arrives in half a second and leaves faster than it came.
- Big: a headline is about 10 percent of the frame's height, small lines not under 4 percent.
- Readable: over a calm part of the picture, or with "boxColor": "#000000B0" or "shadow": 60.
- Room at the edges. In vertical videos keep the lowest quarter and the right edge free: the apps put their buttons there.
- Never on top of each other. A text or title without a "position" goes below what can be read there at that time, or above it.
- One font, two weights. add_title has finished designs (list_effects with "kind": "titles") that beat most of what can be built by hand.
- "gradient": ["#FF5FA2", "#7B5CFF"] lets letters fade from one color to another, shapes too. With a direction: {"from": "#FF5FA2", "to": "#7B5CFF", "angle": 0}; 0 runs left to right, 90 top to bottom.

### Movement
- Things that move ease: "easyEase", "easeOut" for arriving, "easeIn" for leaving, "overshoot" for playful things. "linear" is for slow zooms, turning wheels and scrolling credits.
- Little is enough: photos want 4 to 10 percent of zoom over the whole clip (motion "Slow Push In" or "Ken Burns").
- Arriving takes 0.3 to 0.7 seconds. Several things arrive one after another, 0.1 seconds apart.
- Fast movements need "motionBlur": true (apply_motion sets it by itself).
- A slowed video, or a nested composition with videos, stutters until it has "slowMotion": "opticalFlow", which makes new frames between their own (speed_ramp sets it by itself); for water and smoke "blendFrames" is as good.

### Effects, color, transitions
- Decide on one world (clean, film, tape, neon) and stay in it. apply_stack puts a whole one on.
- An effect on an adjustment clip (add_adjustment) works on everything below it, titles too. That is how old tape looks real. With “look” it is one grade over all of it.
- The look comes last, on "all", at 50 to 80 percent. Black and white photos together with colored ones look like an accident.
- Straight cuts are the normal case. A cross dissolve says that time has passed; whip, flash and glitch need a loud beat.

### Sound
- Music makes half of the effect. It starts at 0, and ends with the picture ("end": "end", "fadeOut": 1.5).
- match_loudness makes voices and music as loud as they should be; duck_music then turns the music down while somebody speaks.
- voiceBoost makes speech clear, voiceIsolation takes noise and rooms away, lowCut takes rumble out.
- Music that is longer than the video: end_with_picture. Cuts that should be on its beats: fit_cuts_to_beats.
- Mute what disturbs: set with "muted": true, or detach_audio to keep only the sound.

### Is it done?
Look at contact_sheet as if you saw it for the first time. Is it clear what it is about? Do two shots beside each other look the same? Then render_frame at every title, in the middle of every transition and effect, and at the last moment. check should have no problems left; what it calls worth a look is for you to decide.

## Recipes

Copy one, put the full paths you were given where <path of …> stands, and your own words, send it, look at the picture that comes back. The steps work one by one as well; then every call names the project.

### Beat montage
Photos, videos or whole folders, cut to a song: short where it is loud, long where it is calm. Without "duration" it takes what the material is good for.
```json
{"op": "batch", "ops": [
  {"op": "create_project", "name": "Summer", "format": "landscape"},
  {"op": "cut_to_beat", "music": "<path of a song>", "media": ["<path of a folder with videos and pictures>"], "duration": 20, "look": "Golden Reel"},
  {"op": "add_title", "title": "Big Headline", "texts": ["Summer 2025"], "at": 0.3, "duration": 2.5},
  {"op": "contact_sheet"}
]}
```

### Vertical short with captions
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

### Interview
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

### Retro VHS intro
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

### Speed ramp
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

### Picture in picture
```json
{"op": "batch", "ops": [
  {"op": "create_project", "name": "Reaction", "format": "landscape"},
  {"op": "add_clip", "media": "<path of a video of a screen>", "volume": 20},
  {"op": "add_clip", "media": "<path of a video of a face>", "lane": 1, "at": 0.5, "end": "end", "scale": 30, "position": "bottom right", "motion": "Soft Pop", "as": "face"},
  {"op": "add_effect", "clip": "$face.clip", "effect": "roundCorners", "preset": "Card"},
  {"op": "render_frame", "at": 2}
]}
```

### Text behind a person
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

### Video inside letters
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

## Commands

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

### Projects

| command | arguments | what it does |
|---|---|---|
| `status` |  | What is open in the app, where things are, exports that are running |
| `guide` | `topic?` | How to make good videos with these commands. Read it first |
| `help` | `command?` | All commands, or everything about one |
| `list_projects` | `query?` | All projects, the newest first |
| `create_project` | `name`, `format?`, `width?`, `height?`, `fps?`, `background?` | Makes a project: a video with an empty timeline |
| `read_project` | `detail?`, `from?`, `to?` | The timeline as text: lanes from top to bottom with clips, effects, animation, media and problems |
| `update_project` | `name?`, `format?`, `width?`, `height?`, `fps?`, `background?`, `range?`, `notes?`, `magnetic?`, `shutter?` | Changes a project: frame size, name, frame rate, background… |
| `duplicate_project` | `name?` | Copies a project, to try something without touching the original |
| `delete_project` |  | Moves a project to the Trash. Media files stay where they are |
| `save` |  | Not needed: every change is saved at once and can be undone |
| `undo` | `steps?` | Takes back the last change (or several) |
| `redo` | `steps?` | Brings back what was undone |
| `versions` | `restore?` | How the project was earlier, further back than undo reaches, and going back there |
| `show` | `time?`, `clip?` | Brings a project, a moment or clips to the screen in the app, for the person watching |
| `batch` | `ops`, `project?`, `atomic?`, `label?` | Runs several commands as one undo step. A later step can use what an earlier one made: "$1.clip", or "$name.clip" for a step with "as": "name" |

### Media

| command | arguments | what it does |
|---|---|---|
| `import_media` | `files`, `describe?`, `convert?` | Brings videos, pictures, sound or whole folders into a project, and says what is in them. add_clip puts them on the timeline |
| `list_media` | `query?` | The media of a project with sizes, lengths and what they show |
| `look_at_media` | `media?`, `time?`, `count?` | A picture of a media file: moments of a video side by side, or a single one; of several files ("all") a row each. Look before you cut |
| `analyze_media` | `media?`, `find?`, `language?`, `markers?`, `bpm?` | Finds the beats of music, the shots and best moments of a video, pauses, speech and what is said |
| `remove_media` | `media`, `clips?` | Takes media out of the project. The files themselves stay on the disk |
| `relink_media` | `media`, `file` | Connects media to its file again after the file was moved, or swaps it for another file |

### Clips

| command | arguments | what it does |
|---|---|---|
| `add_clip` | `media`, `at?`, `after?`, `before?`, `lane?`, `how?`, `in?`, `out?`, `duration?`, `end?`, `speed?`, `volume?`, `fit?`, `motion?`, `effect?` | Puts media on the timeline: at the end of the main lane, or where you say. Several files follow each other. Sound goes below, from the start. Properties like scale can be given too |
| `add_text` | `text`, `at?`, `duration?`, `end?`, `position?`, `size?`, `color?`, `font?`, `motion?`, `lane?`, `effect?` | Puts a new text over the video (set changes one that is there). Any text property can be given: weight, strokeWidth, boxColor… |
| `add_title` | `title?`, `texts?`, `at?`, `duration?`, `end?`, `position?`, `scale?`, `color?`, `motion?`, `lane?` | Puts a designed, animated title on the video: lower thirds, openers, captions, credits |
| `list_titles` | `query?` | The title designs with their fields |
| `add_shape` | `shape?`, `at?`, `duration?`, `end?`, `position?`, `size?`, `from?`, `to?`, `fill?`, `stroke?`, `strokeWidth?`, `motion?`, `lane?` | Puts a shape over the video: rectangle, ellipse, line, arrow, star, heart, bubble… Any shape property can be given |
| `add_solid` | `color?`, `duration?`, `at?`, `after?`, `before?`, `lane?`, `how?`, `end?` | Puts a full frame of one color on the timeline, for backgrounds and pauses |
| `add_adjustment` | `effect?`, `look?`, `at?`, `duration?`, `end?`, `lane?` | Puts an adjustment clip on top: its effects change everything below it |
| `add_generator` | `generator`, `settings?`, `preset?`, `at?`, `duration?`, `end?`, `after?`, `before?`, `lane?`, `how?` | Puts a moving picture on the timeline that needs no file: gradient, clouds, aurora, starfield, synthHorizon, neonTunnel, confetti, audioBars, countdown… (list_effects, kind generator) |
| `set` | `clip`, `set?`, `at?` | Changes clips. How loud: volume 50 is half as loud. How fast: speed 0.5 is half speed, slow motion. What a text says: text. And position, scale, rotation, opacity, crop, blend, fit, start, duration, lane, muted, enabled, all text and shape properties |
| `get_clip` | `clip` | Everything about a clip: times, source, all properties with units, keyframes, effects with their settings |
| `split` | `at`, `clip?` | Cuts clips in two at one or more times. The left part keeps its id |
| `trim` | `clip?`, `start?`, `end?`, `duration?`, `in?`, `out?`, `ripple?` | Makes a clip shorter or longer: what is between its new start and end stays. A piece out of the middle: delete_range |
| `move` | `clip`, `to?`, `by?`, `after?`, `before?`, `lane?` | Moves clips to another time, place in the row or lane |
| `delete_clips` | `clip`, `ripple?` | Removes clips: videos, texts, music. The main lane closes the gap |
| `delete_range` | `from`, `to`, `keep?` | Cuts a piece out of the video, on all lanes; what comes after closes up. Whole clips: delete_clips |
| `duplicate` | `clip`, `to?`, `count?`, `lane?` | Copies clips with everything on them |
| `slip` | `clip`, `by?`, `in?` | Shows an earlier or later part of the file without moving the clip |
| `set_lane` | `lane`, `name?`, `hidden?`, `muted?`, `locked?` | Names, hides, mutes or locks a whole lane |
| `group` | `clip`, `name?` | Puts clips into one clip (a nested composition), to move, animate or grade them together |
| `ungroup` | `clip` | Takes a group apart again |
| `detach_audio` | `clip` | Puts the sound of videos on a lane of its own, where it can be cut or moved alone. Edits of the picture take it along |
| `freeze_frame` | `clip`, `at`, `duration?` | Holds one frame of a video for a while; the rest plays on after it. Slow motion: set {"speed": 0.5} |
| `reverse` | `clip`, `on?` | Plays clips backwards, or forwards again |
| `speed_ramp` | `clip`, `speed?`, `style?`, `points?`, `smooth?`, `slowMotion?` | Changes how fast a video plays: slow motion, faster, or a ramp from fast to slow and back |
| `replace_media` | `clip`, `media`, `in?` | Puts another file into a clip; its place, movement and effects stay |

### Motion

| command | arguments | what it does |
|---|---|---|
| `animate` | `clip`, `property`, `from?`, `to?`, `start?`, `end?`, `duration?`, `ease?`, `keyframes?`, `loop?` | Lets something change slowly, with keyframes: a clip grows, moves, turns or fades from one value to another |
| `ease` | `clip`, `property?`, `ease?`, `influence?`, `speed?`, `keyframe?`, `side?` | Changes how existing keyframes speed up and slow down |
| `rove` | `clip`, `keyframes?` | Spreads the middle keyframes of a position in time, so that the movement runs through them at an even speed, as in one single move. Where they are stays |
| `clear_animation` | `clip`, `property?` | Removes keyframes and expressions; the clip stays as it is for most of its time |
| `apply_motion` | `clip`, `motion`, `duration?`, `amount?`, `at?` | Gives clips a ready-made movement: how they arrive, leave, an accent, a slow camera move (list_effects: motions) |
| `list_motions` | `query?` | The ready-made movements |
| `set_expression` | `clip`, `property`, `expression` | Lets JavaScript work out a property, as in After Effects: wiggle(2, 30), time * 90, loopOut("cycle"), value + pathAngle(), 100 + audio() * 40, thisComp.layer("Card").effect("Controls")("Slider"). All words: guide with topic expressions |
| `bake_expression` | `clip`, `property?` | Turns expressions into keyframes that do the same, to change them one by one or to make the movement independent of what it read |
| `list_easings` |  | The named curves between keyframes, and what they feel like |
| `track` | `clip?`, `box?`, `point?`, `follow?`, `at?`, `attach?`, `place?`, `effect?`, `scale?`, `rotation?`, `from?`, `to?`, `null?` | Makes titles, stickers or an effect follow a face, a person or a thing in a video |

### Effects and looks

| command | arguments | what it does |
|---|---|---|
| `list_effects` | `query?`, `kind?`, `category?` | Searches the library: effects, transitions, motions, titles, looks… Without a query it lists the names by category |
| `describe_effect` | `effect` | All settings of an effect, generator or transition with their ranges, its presets, and an example |
| `add_effect` | `clip`, `effect`, `settings?`, `preset?`, `mask?`, `called?` | Puts a filter on clips: vhs, crt, filmGrain, oilPaint, comicBook, halftone, dither, digitalGlitch, glow, gaussianBlur, vignette, kaleidoscope and 260 more (list_effects). Colors: apply_look |
| `set_effect` | `clip`, `effect?`, `settings?`, `preset?`, `enabled?`, `mask?`, `at?`, `called?` | Changes an effect that is on a clip, or switches it off and on |
| `remove_effect` | `clip`, `effect?` | Deletes an effect from clips. To switch it off for a while: set_effect |
| `reorder_effects` | `clip`, `effect`, `to` | Changes the order effects work in: the first one gets the picture first |
| `copy_effects` | `from`, `to`, `effects?`, `replace?`, `properties?` | Copies the effects of one clip to others |
| `apply_stack` | `clip`, `stack`, `replace?` | Puts several effects that make one look together on clips (list_effects with kind stacks) |
| `style` | `style`, `clip?`, `replace?`, `exact?` | Gives clips a look or a movement in plain words: puts on what fits in the library |
| `list_looks` | `query?` | The color grades (ChimeraFX looks): ours and the ones the user saved |
| `apply_look` | `clip`, `look?`, `strength?`, `exposure?`, `contrast?`, `saturation?`, `temperature?`, `teal_orange?`, `fade?`, `grain?`, `vignette?`, `glow?`, `black_white?` | Changes the colors of clips, with a look or by simple values. Filters like VHS: add_effect |
| `add_mask` | `clip`, `shape?`, `center?`, `size?`, `feather?`, `rotation?`, `round?`, `inverted?`, `mode?`, `effect?`, `path?` | Shows only a part of a clip, or limits an effect to it. Sizes and places are in percent of the clip's picture |
| `set_mask` | `clip`, `mask?`, `set?` | Changes a mask: center, size, feather, rotation, round, expansion, opacity, inverted, mode, enabled |
| `remove_mask` | `clip`, `mask?` | Takes a mask off clips |
| `set_matte` | `clip`, `by`, `kind?`, `inverted?` | Shows a clip only where another one is, like video inside letters. The other clip isn't drawn itself |

### Transitions

| command | arguments | what it does |
|---|---|---|
| `list_transitions` | `query?` | The transitions, or those that fit some words |
| `add_transition` | `transition?`, `clip?`, `side?`, `at?`, `every?`, `duration?`, `ease?`, `align?`, `settings?`, `preset?` | Puts a transition, like a crossfade, on one cut or on all of them, or as a fade at the start or end of a clip |
| `remove_transition` | `clip`, `side?` | Takes transitions off |

### Markers, captions, whole edits

| command | arguments | what it does |
|---|---|---|
| `add_markers` | `at?`, `name?`, `kind?`, `color?`, `markers?` | Marks moments on the timeline, to find them again ("at": "Chorus") or as chapters |
| `remove_markers` | `markers` | Takes markers off the timeline |
| `add_captions` | `captions?`, `style?`, `words?`, `clip?`, `language?`, `offset?`, `replace?` | Puts subtitles on the video, from an SRT or VTT file, its text, a list, or from what is said in it. Text properties can be given |
| `remove_silence` | `clip?`, `threshold?`, `minimum?`, `padding?`, `keep?` | Cuts the pauses between words out of a video in which somebody talks (jump cuts), on all lanes |
| `cut_to_beat` | `media?`, `music?`, `duration?`, `beats?`, `music_start?`, `transition?`, `transition_every?`, `motion?`, `look?`, `fit?`, `speed?`, `keep_sound?`, `replace?` | Makes a whole montage in one go: photos and videos cut to the beat of a song, with their best moments |
| `fit_media` | `clip?`, `style?`, `blur?` | Fills the bars around clips of another shape: with a blurred copy, or by cropping |
| `match_loudness` | `clip?`, `loudness?` | Evens out several clips: all become as loud as videos on the web are. Louder or quieter: set {"volume": 50} |
| `duck_music` | `clip?`, `under?`, `amount?` | Turns music down while somebody speaks, and up again in the pauses. Quieter all through: set {"volume": 50} |
| `fit_cuts_to_beats` | `clip?` | Moves the cuts of the main lane to the nearest beats of the music |
| `end_with_picture` |  | Ends music with the last picture, fading out over two seconds |

### Seeing and exporting

| command | arguments | what it does |
|---|---|---|
| `render_frame` | `at?`, `width?`, `file?`, `transparent?` | A picture of the video at a moment, and in words what is on screen. Look at your work with it |
| `contact_sheet` | `count?`, `from?`, `to?` | The whole video at a glance: one small picture for each shot, with times |
| `check` | `quick?` | Looks for problems (black gaps, unreadable text, missing files, distorted sound) and says what is in the video. Do this before exporting |
| `export_video` | `file?`, `format?`, `quality?`, `size?`, `fps?`, `max_mb?`, `from?`, `to?`, `audio?`, `transparent?`, `overwrite?`, `wait?`, `clip?` | Writes the video to a file, in ~/Movies/chimeraEDIT without a path. Long ones go on in the background |
| `export_status` | `export?`, `wait?` | How far exports are |
| `cancel_export` | `export?` | Stops an export |
| `create_effect` | `definition` | Makes an effect, generator or transition of your own from a Metal function. It is checked and then works like the built-in ones (guide with topic shaders) |
| `delete_custom_effect` | `effect` | Deletes an effect that was made with create_effect |

## Effects of your own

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
  "shader": "float4 effect(FX fx, P p) {\n  float push = sin(fx.pos.y / p.length * TAU - fx.time * p.speed * TAU) * p.height;\n  return fx.src(fx.uv + float2(push, 0) / fx.size, 2);\n}"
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
- A loop ends by itself after 4096 rounds. do … while, #include and functions that call themselves are refused, and so is what takes a second for one picture in HD.
- Several steps: "passes": [{"run": "bright", "scale": 0.5}, {"blur": 20}, {"run": "effect"}]. fx.prev(uv) is the step before, fx.pass(0, uv) the first one.

## Files

Everything is in `~/Library/Application Support/chimeraEDIT`: `Projects/<id>.json` is a project (its media stay where they are),
`Projects/<id>.history` the versions for undo, `Effects` your own effects, `Stacks` the user's own stacks of effects. Saved
looks are in `~/Library/Application Support/ChimeraFX`, finished videos go to `~/Movies/chimeraEDIT`. Use the commands rather than
writing project files: they keep the timeline in order, lock the file against others, and can be undone. A file that was changed by hand
is read again; what can't be understood in it is told.
