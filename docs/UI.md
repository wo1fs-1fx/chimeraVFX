# The app's interface

chimeraEDIT is a native Mac app: AppKit for the canvases (timeline, curve editor, viewer), SwiftUI for the panels, Metal for the
picture. It should feel like Final Cut Pro's timeline with After Effects' animation tools: simple to start with, deep when wanted.
Everything a person can do here, an agent can do through commands (`AGENTS.md`), on the same project, at the same time.

## How it hangs together

```
Sources/ChimeraEditApp/
  Shared/     Theme (colors, fonts, clip tints), Controls (buttons, segments, chips, wells…), Fields (numbers, sliders, menus, switches), PartStrip
              (a part of something with two ends to pull), Finder (choosing, saving and showing files), Dragging
  Model/      AppModel (project, selection, undo, saving) + Editing + Adding, States (timeline, viewer, panels), Player, Screen, PropRef, AppHost
  Window/     AppDelegate, MainWindow, MainMenu, Shortcuts, TopBar, Overlay (what lies over the window), CommandPalette, ShortcutSheet, Toasts
  Timeline/  Graph/  Viewer/  Inspector/  Library/  Sound/  Start/  Export/  Agents/  Studio/
  Debug/      Driver: works the app from a script, for tests
```

- `AppModel` is the only place where the project changes. It is `@MainActor @Observable`: SwiftUI views just read it; AppKit views
  use `Watcher { … }`, which runs its closure again after anything it read has changed. **From macOS 26 on AppKit does the same by itself
  for whatever a view reads in `draw(_:)` and `layout()`**, on 14 and 15 it doesn't. So a view that reads the model there is drawn twice for
  every change on new systems, and one without a `Watcher` works on those only. Give each a `Watcher` that copies what it needs, and
  let `draw` read the copies (`Sight` in the timeline).
- Every change is an undo step: `edit`, `editComp`, `editClip`. **A drag, a slider, a scrub is one step**: use the same `gesture`
  name for all its changes and call `endGesture()` at mouse-up. `drag(name, gesture)` always starts from the project as it was when
  the gesture began: work out the result from there, never from the last mouse move. Escape during a drag calls `cancelGesture()`.
- What nobody's hand did (a file is ready, an agent is at work) goes through `meanwhile`: during a drag it slips in before it, as a step of
  its own, and the drag goes on. Its closure runs twice then. Where that can't be, the drag is over and `drag` returns nil until the mouse is up.
- What comes back later from another thread first checks that the same project is still open (`project?.id`): ids count from 1 in each,
  so in the next one they are other things. What takes the open project away runs in `whenSaved { … }`: it asks when something can't be saved.
- What is selected and what is changed should be seen: a click on a clip takes the playhead along when it is on another one, and `visit(clips)`
  does the same after something was done to clips from elsewhere.
- Files are chosen, saved and shown in the Finder through `Finder` only: in test runs no window may open on the person's display.
- Locked clips are looked at, not changed: `unlocked(clips)` gives those that can be, and says why when there are none.
- `say(text, buttons)` shows a message at the bottom of the window. A button that means the project as it is now says for how long
  (`fits`): `undoing` only until the next step, "Unlock" while something is still locked. When it doesn't fit any more the message goes away.
- `Editing.swift` and `Adding.swift` hold what menus, shortcuts and panels share: `set(ref, value)`, `toggleKey`, `easyEase`, `setCurve`,
  `split`, `trimToPlayhead`, `use(item, at: place)`, `addEffect`, `importFiles`… Look there before writing a change yourself; put new ones
  that only your panel needs in an `AppModel+Something.swift` in your own folder.
- A command belongs in `MainMenu`: from there it is in the command palette (⌘K) as well, and with a key in the shortcut sheet (⌘/). What it
  is called in After Effects, Final Cut Pro or Premiere goes into `CommandWords`, so that people find it by the word they know.
- The library is searched as a whole, whichever tab is open. `SearchText.fit` says how well something fits and how sure that is (3: the words are its
  name, 2: they are in it, 1: it is called that as well); the kind with the surest hit comes first, the open one where it is as good. Other names for
  a thing are its `tags`. `LibraryPanelTests.everydayWords` lists what newcomers type and what has to come first then: whatever isn't found goes there.
- A setting is named by a `PropRef(clip, id, owner)`; its `ParamSpec` (name, kind, range, slider range, unit, help, options, group,
  `when`) says how to show it. `model.value(ref)` is its value at the playhead, with keyframes and expressions worked out. Keyframes
  are `KeyRef(prop, t)`, `t` in seconds of the clip.
- Keyframes that are added, moved, copied or separated keep the movement around them: `EditCore/KeyframeShapes.swift` does that (`insertKey`, `moving`,
  `setHandle`, `setCurve` for single dimensions, `setSplit` for a position's x and y). `EditCore/Rove.swift` spreads those of a path so that the
  movement runs through them evenly. `timeline.curves` holds the properties the curve editor
  shows; empty, it shows what moves in the clip that is worked on. `HeardPart` tells VoiceOver about things that are only drawn.
- Where an edge of a clip is dragged (`Timeline.trim`, `roll`, `slide`), what the clip does as it arrives keeps to its start and what it does as it
  leaves to its end (`Clip.keepEnds`); cutting (`trimmed`, `blade`) leaves keyframes at their moment. All of a ready-made title gets longer or
  shorter with any of its clips (`TitleUse.follow(edges:)`, called by `edit` and `drag`), unless Option is held.
- Times are seconds (Double). Snap to frames with `comp.snapToFrame`. The playhead is `player.time`; while playing it changes with every
  refresh of the display, so read it only where it is drawn. `player.calm` moves ten times a second: use that for values in panels.
- `player.peek(t)` shows another frame without moving the playhead (skimming, the edge being trimmed); `player.tryOut { comp in … }` shows a
  change that isn't made (an effect while the pointer is on its thumbnail); `viewer.bypass = id` shows the picture without an effect. Pass nil to end them.
- What other panels can ask of the picture: `viewer.typing = clip` writes in a text, `viewer.shaping = clip` opens the points of a drawn shape,
  `viewer.tool` puts a tool in the hand, `viewer.pick { color in … }` lets the person click a color, `model.takePicture { image in … }` gives
  the frame that shows, at its full size.
- What other panels can ask of the timeline: `timeline.reveal(t)` and `timeline.fit(a, b)` bring a time or a stretch into view, `timeline.opened`
  are the clips whose keyframe rows are open (`shown` limits them to some properties), `timeline.renaming = clip` starts typing a name there, and
  `timeline.guide` draws a labelled line over all lanes. Clips that are new and selected come into view by themselves.
- `model.giveUp` is what Escape does before anything else. A view sets it while something is held in the hand, and clears it at mouse-up.
- `Stage` (EditRender) knows where clips lie in the picture: size, placement, crop, what is under a point.
- Dragging from the library: `Dragged.start([item])` / `Dragged.writer`, and `Dragged.load(info)` where it lands.
- Effects and looks can be new at any time, because agents write them and people save them: lists made from `EffectRegistry` and `LookStore`
  listen to their `changed` notifications. `CustomEffects.isMine` and `CustomStacks.isMine` tell one's own from the built-in ones.

### The timeline

`TimelinePane` holds the strips and brings them up to date in `sync()`: `Sight` is what of the state they show, `LaneScene` the clips as blocks with
everything worked out once, `LaneLayout` where lanes and keyframe rows lie. `ClipPainter` and `RowPainter` only draw. Whatever moves without the
clips (playhead, skimmer, guide, tags, glows) is a layer in `TimelineOverlay` or `GlowLayers`, so playing and skimming draw nothing.
A drag is a `Hold`: `begin`, `move` for every step, `end` or `cancel`; which one a click starts is decided in `LanesMouse`. `Spoken.swift` tells
VoiceOver what is drawn: whoever adds something to see there adds it there too. No `draw` or `layout` reads the model: from macOS 26 on AppKit
draws such a view again whenever something it read is set, so they read the copies made in `sync()`.

The lanes draw only what changed: `LaneScene.altered` says which clips a change was about, and `LanesView.redraw(_:)` clears where they were and
where they are now. So a clip looks the same whichever part of it is drawn (`dirty` is only for leaving things out), and what its look depends on
has to redraw it when it changes. With `CHIMERAEDIT_SEAMS=<folder>` in front of a script every drawing is compared with one of everything: what
should have been drawn again and wasn't is printed as "seam", and both pictures go into the folder.

What sticks sticks to the same things everywhere, in the lanes, the ruler and the curve editor: `Timeline.snapTargets` lists them with what they are,
and a `Snapper` picks one (a cut or the playhead before a beat or a keyframe that is hardly nearer) and holds on to it a little. ⌘ held switches it off.
Commands act at `model.now`, the skimmer while skimming and the playhead otherwise, and on `model.edge`, the edge that was clicked last. `/` plays
two seconds around that edge, or around `model.now` when the playhead has gone somewhere since (`cutIsNew`), and goes back there.

### The inspector

`Desk` is what the panel shows, worked out once for each change. Its sections are `Part`s and its lines `PanelLine`s, in one lazy list; `lines(k)` says
which ones a clip gets. With several clips selected a field shows what they have in common, or "–", and what is typed, dragged, reset, keyframed or only
tried out reaches all that have the setting (`targets(ref)`; `Clip.twin(of:)` is the same effect on another clip). A number replaces theirs, but one that is
dragged, stepped or typed as "+10" or "*2" changes each from where it was (`Held.change`). Where kinds are mixed, a section says how many clips it is about.
A setting that would do nothing isn't shown.

### The picture

`Rig` is how a clip lies in the frame at a moment, with the clips it follows and in perspective: its corners, its anchor, and what has to become of it so
that a point of it lies somewhere else. `AppModel.place(from → to)` writes what is different, into keyframes where something is animated. Handles are
`StageHandles`: they draw themselves and say what is under a point (`StageGrip`); `ViewerView.active` says which ones count now, the first ones on top.
Where an outline is worked on, the clip itself can't be dragged by accident.

### Following something in a video

`Tracking.follow` (EditRender/Analysis) goes after what is in a box, on and back from one moment, and says where it is in every frame of the composition,
how large and how turned, where it was lost and why. Each picture is compared with the first one, so nothing drifts; a newer likeness counts only when
the thing itself has changed. `Found.write` makes keyframes of it, as few as stay within half a pixel. People and agents use the same command, `track`
(`TrackOps.swift`): the movement lies on a null, and what goes along hangs on that. A place in the video's own picture, the center of an effect or a mask
(`AppModel.canFollow`), gets the keyframes itself. The null has a note which video it was made from (`Clip.track(in:)`): when that is trimmed, cut, slipped,
turned round or gets another speed, `Timeline` keeps the keyframes with their pictures. A time curve, a held picture or something put in between does not.
The box over the picture is `viewer.following`, and the tool `.follow` is in the hand only while there is one. `TrackingTests` makes small films in which it is known where the thing is: whoever changes the `Follower` measures there first.

### Playing

`Screen` draws up to five frames ahead on a thread of its own and puts each on the display when its time comes. When this Mac can't keep up (`adapt`),
the picture gets softer; where that doesn't help or isn't enough, every second frame is drawn, or every third, evenly. The quality menu shows it.
A still frame doesn't wait for a look that is new, or for how the camera moved in footage that is to be steadied: it is drawn with a coarse one, or without
(`Output.unfinished`), and again when `ChimeraFX.ready` says so. Pictures that are drawn once wait a while (`RenderEngine.patience`), so never on the main thread.
What takes longer than a frame is begun before it is needed: files (`MediaPool.prepare`), shaders (`GPU.prepare`), looks (`ChimeraFX.prepare`; finished
tables stay in the caches folder), shaky footage (`Steadying.prepare`), somebody to be cut out (`SubjectSource.expect`). Anything new that is slow needs the same.

A video that is slowed down, or has fewer pictures a second than the project, is often between two of its pictures: `FrameContext.moment` says so.
What is shown then is `Clip.slowMotion`. For Optical Flow `Ways` finds how everything gets from one picture to the next, once for each two, and
`between` lets it go its part of the way. What belongs to a picture (cutouts, faces) is asked for at both and goes the same ways, or it would lag
behind. The default repeats pictures, so that old projects stay as they are; what makes a new ramp (`AppModel.remapTime`, `speed_ramp`) sets it.

### Hearing

`SoundPlayer` mixes 0.15 s ahead on a thread of its own; `player.time` comes from the clock of the sound device while it plays. What changes is heard
0.2 s later, without a gap: the project's edits by themselves, and what is only tried out through `player.tryOut { comp in … }`. Dragging the playhead
plays short pieces (`hear`). Whatever adds sound goes through `Mixer`, so that playing, exports, the meters and `mixer.measure` agree.
The commands about sound (`Sound/AppModel+Sound.swift`: Duck Under Voice, Match Loudness, End with the Picture, Cut Out Pauses, captions) are the agents'
commands, run by `Helper` as an edit of the person; so are their words. Speech recognition is only started from the sheet that explains it first.
Beats know whether they begin a bar (`Marker.bar`): their lines are longer in the ruler and stronger over the lanes. Zoomed out only the bars are left,
with every fourth of them longer, and dragged edges stick to what is left.
They belong to the song: after every edit `Timeline.beatsFollow(from:to:)` puts them where it is heard now, so commands needn't think of them, and a nested
composition without a song of its own has those that are over it. What somebody took off stays off, also in a drag that goes over it and back.

## The look

Graphite with a breath of violet; one light: purple. Read `Theme.swift`, `Controls.swift` and `Fields.swift` and use them for everything. Never use system
blue, default push buttons, default sliders, default pop-up buttons, group boxes or list styles.

- Purple means *selected, active, or the main action*. If everything glows, nothing does.
- Surfaces get darker the deeper they lie: `panel` for panels, `well` for fields, `canvas` for the timeline, `void` around the picture.
- Text: Archivo (`Theme.font`), 10 for quiet capitals (`Label10`), 11 for rows, 12 for text, 13 for titles. Numbers that change: `Theme.digits`.
  `text`, `text2` and `text3` can all be read on every surface (4.5 : 1 and more); `faint` is for ticks, tracks and dots, never for words.
  With Increase Contrast in the system's settings the theme makes edges and quiet words brighter: use its colors, and that comes for free.
- Corners 7 (fields, buttons), 6 (icon buttons), 5 (clips). Lines one point. Rows 22–26 high. Panels have 10–12 around the edge.
- Every control has a hover state and a tooltip; tooltips name the shortcut. The pointer's shape says what a drag would do. VoiceOver takes the tooltip of a
  small button as its name; what goes up and down is a slider to it (`spokenSlider`).
- Things move quickly (0.12–0.2 s, ease out) or not at all. Nothing animates while it is being dragged.
- Right-click works wherever there is something to do. Empty places say in a sentence what goes there.
- Words are plain and short, in the user's language: "Drop a video here", not "No media assets found". Buttons and menus in Title Case,
  sentences as sentences. No jargon where a common word exists, but keep the names editors know (keyframe, ripple, matte, null).

## What it has to feel like

- It never makes you wait: no work over 8 ms on the main thread. Files, thumbnails, waveforms, analysis happen elsewhere and fade in.
- 60 frames a second (120 on fast displays) while scrolling, zooming and dragging in a project with 300 clips and 3000 keyframes (`{"demo": "big"}`).
  Draw only what is visible; keep the playhead in a layer of its own; cache text and pictures.
- Dragging sticks to what matters (cuts, playhead, markers, beats, keyframes, the frame's edges and centers), shows a thin purple line and
  says in words what it stuck to, and clicks softly in the trackpad (`NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)`).
  Holding ⌘ turns sticking off for the moment.
- Shift constrains, Option copies or does the other thing, Escape gives up. A click never does anything that can't be undone.
- Values can always be typed as well as dragged (`NumberField` takes arithmetic: `1920/2`, `*2`, `50%`).

## Trying it

The app can be worked from a script while its window stays out of sight. Nothing appears on the person's screen, and nobody's focus is taken:

```
CHIMERAEDIT_HOME=/tmp/edit-try .build/debug/ChimeraEditApp --drive script.json        # see Debug/Driver.swift for the steps
```

Only debug builds have the driver. To measure a Release build, make it with `swift build -c release -Xswiftc -DDEBUG` in a build folder of its
own; one without that flag refuses `--drive`, because it would open a window in front of the person.

```json
[{"size": [1512, 920]}, {"demo": "edit"}, {"wait": 0.5}, {"click": [400, 765]}, {"drag": [[400, 765], [520, 765]], "snap": "/…/while-dragging.png"},
 {"key": "z", "flags": ["command"]}, {"drop": {"effect": "glow"}, "path": [[80, 200], [400, 765]], "snap": "/…/drop.png"}, {"state": "/…/after.json"}, {"snap": "/…/after.png"}]
```

Pictures are twice as large as points (a 1512-point window is 3024 pixels wide). **Look at them**, at full size where details matter, the way
a demanding designer would: alignment, spacing, clipped text, contrast, hover and pressed states, long names, narrow panels (inspector 270,
library 250), an empty project, a vertical one, 300 clips. `state` writes the project, selection, undo steps, how playback went and
`stallMs`, the longest the main thread was stuck since the last `state`. `Meter.measure("name") { … }` around drawing code puts how often it
ran and how long it took under `draws`. `{"spoken": "/…/heard.txt", "press": "Ferry"}` writes what VoiceOver finds, and presses something there.

Never start the app without `--drive`, never open windows on the display, never write to `~/Library/Application Support/chimeraEDIT`
(`CHIMERAEDIT_HOME` keeps it elsewhere). For copying use `AppModel.clipboard`: in tests it isn't the person's.
