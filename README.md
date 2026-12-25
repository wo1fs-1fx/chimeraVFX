<p align="center">
  <img src="docs/icon.png" width="110" alt="chimeraEDIT: Chimera's dot-matrix mark with a purple play triangle and a lit purple node">
</p>

<h1 align="center">chimeraEDIT 0.2.0</h1>

<p align="center">
  <b>Keyframes and curves, on a timeline that stays out of your way.</b><br>
  A video editor with layers, a magnetic main lane, a real curve editor and 280 effects.<br>
  For people, and for the local AI agents that work for them.
</p>

<p align="center">
  <a href="AGENTS.md">Agent guide</a> ·
  <a href="docs/TOOL-CALLS.md">Tool calls</a> ·
  <a href="#build-it">Build it</a> ·
  <a href="#the-first-five-minutes">First five minutes</a> ·
  <a href="#effects">Effects</a> ·
  <a href="#keyboard">Keyboard</a>
</p>

<p align="center">
  <img src="docs/screenshots/app.jpg" width="960" alt="chimeraEDIT with a project open: library on the left, the picture in the middle, the inspector on the right, clips and keyframes on the timeline below">
</p>

## What it is

Final Cut's timeline with After Effects' animation inside it.

- **A timeline that behaves.** Clips on the main lane close up by themselves; everything else hangs over them on layers. Edges snap to
  cuts, the playhead, markers and beats. Blade, trim, ripple, roll, slip, speed, all with the picture following along.
- **Slow motion that glides.** One click makes new frames between those of a video, in which everything has moved on (optical flow), instead of
  showing each one several times. New speed ramps have them already.
- **Everything moves.** Nearly every setting of a clip or an effect takes keyframes, right under the clip they belong to. Easy ease is one key.
  The curve editor shows value and speed the way After Effects does, and a small pad with ready-made eases does the same without a graph.
  Expressions know the words you bring from there, from `wiggle` and `loopOut` to `effect("Controls")("Slider")`, and Rove Across Time lets a
  movement run evenly through its keyframes.
- **Things stick to what moves.** Choose Clip > Follow Something in the Video… and put a box around it: a title, a sticker, an effect or a mask
  goes along. What comes out are ordinary keyframes that you can ease, correct and delete.
- **280 effects, live.** Tape, tubes and film, dither and grunge, oil paint and pencil, 2000s cameras and chrome titles, kaleidoscopes and
  liquid light, next to blurs, keys, color and 63 transitions. Point at one and see it on your own clip before you click.
- **Steady hands.** The effect Steady (Effects > Framing) takes the trembling and the steps out of video filmed by hand. Pans stay, and it zooms
  in only as much as it takes to hide the edges.
- **Sound and words.** Find the beats of a song and move your cuts onto them. Cut the pauses out of speech, turn music down under a voice,
  write captions from what is said, and pick from 37 animated titles.
- **ChimeraFX inside.** Grade clips with ChimeraFX looks, or open ChimeraFX Studio on the frame you're on and bring the grade back.
- **Built for agents.** Nearly everything a person can do to a video, an agent can do through MCP, the `chimeraedit` command or a local web API.
  With the app open you watch it happen, and one undo takes a whole change back. With it closed, agents edit the project files directly.

It's a real Mac app: AppKit, SwiftUI and Metal, drawn natively, 30 MB. No browser engine around it. (ChimeraFX Studio is a web page of its own
and opens in a window when you ask for it.) Nothing leaves your Mac.

## Build it

You need macOS 14 or newer on a Mac with Apple silicon, and the Xcode Command Line Tools (`xcode-select --install`).

```bash
scripts/build-app.sh
```

That makes `dist/chimeraEDIT.app` with the `chimeraedit` command inside it. To install it, run `scripts/install.sh`: it copies the app into
Applications and links the command into `~/.local/bin` (and says so if your shell doesn't look there). An older copy that is open is quit first;
while it exports, the script stops and changes nothing. Run both again to update.

| Command | What it does |
|---|---|
| `scripts/test.sh` | Builds and runs all tests, side by side; checks every effect's settings, presets and shader |
| `node scripts/tool-calls/run.mjs --model qwen3.5:2b` | Lets a local model edit videos and checks what it did (see [docs/TOOL-CALLS.md](docs/TOOL-CALLS.md)) |
| `swift scripts/make-icons.swift` | Redraws the icon from code |
| `swift run fxlab sheet y2k --out y2k.png` | Draws a contact sheet of a category of effects (see [docs/EFFECTS.md](docs/EFFECTS.md)) |

## The first five minutes

1. **Drop your clips on the start screen.** The project takes its size and frame rate from the first video.
2. **Cut.** Press Space to play and ⌘B to cut at the playhead. Drag clips to change their order, drag their edges to trim.
3. **Add an effect.** Open Effects on the left and point at one: the picture shows it on the selected clip. Double-click to keep it, or drag it
   onto any clip. Its settings are on the right; double-click its name there to call it what you like.
4. **Make it move.** Click the diamond next to a setting, move the playhead, change the value. F9 (fn F9 on a MacBook) gives the keyframe
   you're on, or those you selected, an easy ease. G shows the curves.
5. **Export** with ⌘E. The video goes to your Movies folder unless you choose another place.

Projects save themselves as you work, one JSON file each, in `~/Library/Application Support/chimeraEDIT/Projects/`. Your videos, pictures and
sound stay where they are; only what comes from a folder for temporary things is copied beside the project. Scripts and tests can work
elsewhere: `CHIMERAEDIT_HOME=~/Trial chimeraedit …`. An app opened from the Finder or the Dock doesn't see that setting.

## Effects

| Kind | Some of them |
|---|---|
| **Tape, TV & Film** (20) | VHS Tape · CRT Screen · Camcorder · Tape Rewind · Eighties Broadcast · Bad Reception · Old Film · Film Grain · Disposable Camera · Home Computer |
| **Dither, Print & Grunge** (23) | Dither · Grunge · Halftone · Photocopy · Newspaper Print · Two-Ink Print · Cracked Paint · Street Poster · Text Art · Cut-Out Collage |
| **Paint & Sketch** (16) | Oil Paint · Watercolor · Brush Strokes · Poster Paint · Pencil Sketch · Charcoal · Ink Drawing · Dots of Paint |
| **Glitch** (13) | Digital Glitch · Datamosh · Pixel Sort · RGB Split · Bad Compression · Signal Loss · Hologram |
| **Y2K** (22) | Early Digicam · Flip Phone Camera · Liquid Chrome · Bling Sparkles · Glitter · Holographic Foil · Media Player Visuals · 3D Word · Old Webcam · Photo Booth Stickers |
| **Trippy** (29) | Kaleidoscope · Infinite Zoom · Melt · Acid Warp · Liquid Light Show · Video Feedback · Mandala · Third Eye · Tunnel · Black Hole |
| **Light & Glow** (21) | Glow · Light Leak · Lens Flare · Halation · Light Rays · Golden Hour · Star Glints · Strobe |
| **Color** (32) | Color Adjust · Curves · Color Wheels · Teal & Orange · Auto Enhance · Color Match · Duotone · Infrared · LUT |
| **Blur & Sharpen** (17) | Gaussian Blur · Real Motion Blur · Zoom Blur · Lens Blur · Tilt Shift · Censor · Hide Faces · Smooth Skin · Sharpen |
| **Distort** (26) | Ripple · Fisheye · Liquid Swirls · Ribbed Glass · Rain on Glass · Underwater · Camera Shake · Heat Haze · 3D Shape |
| **Stylize** (19) | Cartoon · Comic Book · Pixelate · Low Poly · Stained Glass · Toy Bricks · Knitted · LED Wall |
| **Time** (11) | Trails · Long Exposure · Velocity · Stop Motion · Double Exposure · Slit Scan |
| **Framing** (22) | Steady · Cinema Bars · Instant Photo · Film Strip · Torn Paper · Viewfinder · Phone and Screens · Drop Shadow |
| **Key & Cutout** (9) | Green Screen · Cut Out Subject · Sticker · Blur Background · Subject in Color · Luma Key |

Each one has settings you can keyframe and a mix, and nearly all have starting points to pick from. Effects stack, take masks, and work on
adjustment clips. New ones are a few lines of Metal: [docs/EFFECTS.md](docs/EFFECTS.md). Agents can write their own, too.

## Agents

| Way | Best for | How |
|---|---|---|
| Chimera | the local models in your Chimera chats | **Add to Chimera** in the Agents panel. Then just ask: "make this a vertical clip with a VHS look" |
| MCP server | Claude Code and other MCP clients | `claude mcp add chimeraedit -- /Applications/chimeraEDIT.app/Contents/Helpers/chimeraedit mcp` |
| `chimeraedit` command | agents that run shell commands | `chimeraedit help` |
| Web API | scripts and agent frameworks | `POST http://127.0.0.1:47830/v1/command` with the token from `agent.json` |

They all run the same commands as the app. **[AGENTS.md](AGENTS.md)** has them all, with examples. The web API is there while the app is open (or
`chimeraedit serve` runs). It only listens on this Mac, needs a token only you can read, and refuses requests from web pages. The token, and the port
in case that one was taken, are in `~/Library/Application Support/chimeraEDIT/agent.json`.

**Quiet in the background.** A server that waits takes about 5 MB of memory and no processor time. What it needed to look at pictures or to export a
video it gives back: most of it within seconds, the rest when nobody has asked for anything for two minutes. The app draws nothing while nobody can
see its window, and stays awake only as long as somebody works with it. For many edits in a row one open server (`mcp` or `serve`) is about ten times
cheaper than single commands.

How tool calls of small local models are understood here, and a harness that tests them with a model of yours: [docs/TOOL-CALLS.md](docs/TOOL-CALLS.md).

### In Chimera

**Add to Chimera** puts a *Head* into the Chimera app. Every chat there, with any model, can then make videos and play them:

- with a picture: "make this a 6 second vertical clip, slow push in, VHS look, and write SALE on it"
- with your own files, by name: "a 30 second montage of my beach clips to my song, with quick cuts"
- from words alone: "an intro that says CHIMERA in chrome letters over something 2000s"
- and then: "now in black and white", "make the video faster", "put the title at the end"

It looks for clips and songs in your Movies, Music and Pictures folders; **Media Folders…** in the Agents panel opens the list, to add others. It
runs in Chimera's sandbox, without internet, never changes your files, and nobody else in your network can use it until you allow that in Chimera
under Settings → Heads.
A video from a chat opens in the editor, too: the Agents panel has the last ones.

Chimera also finds chimeraEDIT by itself (tried with Chimera 1.3.3), by a card that the app carries. Switch it on once in Chimera under Settings →
Apps your models may use. A chat's model can then list and read your projects, make a new one from clips and a song, look at it and export it.
Chimera asks you before it does.

## Keyboard

| Keys | Does |
|---|---|
| Space · J K L | play or pause · backwards, stop, forwards |
| ← → · ⇧← ⇧→ · ↑ ↓ | one frame · ten frames · previous and next cut |
| V · B · Y · H · Z | select, blade, slip, hand, zoom |
| ⌘B · ⇧⌘B | cut at the playhead · on all lanes |
| ⌥[ · ⌥] | trim the start or end to the playhead |
| ⌫ · ⇧⌫ | delete · delete and close the gap |
| , · . | nudge a frame (⇧ for ten) |
| P S R T · U · E | position, scale, rotation, opacity · everything animated · the effects, one after the other |
| F9 · ⇧F9 · ⇧⌘F9 | easy ease · in · out (with fn on a MacBook) |
| K · ⇧K · ⌥K | next, previous keyframe (while it plays, K stops) · add one |
| ⌥P · ⌥R · ⌥T · ⌥A | set or take away a keyframe of position, rotation, opacity, anchor |
| G | curve editor |
| M · ⌥M | marker · beat |
| I O · ⌥X | start and end of the range · clear it |
| N · ⌥N | snapping · magnetic main lane |
| ⌘T · ⌥⌘T | Cross Dissolve · time remap |
| ⌥F · ⌥G | freeze frame · nest the selected clips |
| E · W · Q · D | on a file in the library: append, insert, connect, overwrite |
| ⌥drag · ⌘ held | copy a clip · drag without snapping |
| ⌘K | find and do anything |
| ⌘/ | all shortcuts |

## Good to know

- Until version 0.2 this app was called chimeraVFX. Projects, settings and looks from then come along by themselves when chimeraEDIT is first
  used, and a link stays in the old folder's place. The `chimeravfx` command and settings named `CHIMERAVFX_…` go on working where they were in use.
  Videos that agents have exported stay where they are, in `Movies/chimeraVFX`. New ones go to `Movies/chimeraEDIT`.
  An agent that was set up with a path in `chimeraVFX.app` needs the new one (see above), and a Head in Chimera an update: Agents → Chimera → Update.
- Captions from speech use the Mac's own speech recognition. macOS asks for your permission the first time.
- What sticks to something in a video holds best to things with clear edges. When it loses one (it turned round, left the picture or was covered
  for long), the app says where, and you can go on from there.
- HDR video from phones comes in with the right colors and goes out as normal (SDR) video.
- Files macOS can't open, like MKV and WebM, can be converted if you have ffmpeg: the app asks first and keeps the copy with the project.
- Hide Faces finds the faces in a clip by itself and stays on them, but it can miss one for a moment. Watch the clip once before you publish it.
- Your own effects and stacks are kept in `~/Library/Application Support/chimeraEDIT/`, next to the projects, and your looks where ChimeraFX
  keeps those of all apps: `~/Library/Application Support/ChimeraFX/`.

## How it's built

```
Sources/
  EditCore/         the project model, keyframes, timeline edits, expressions (Foundation and JavaScriptCore only)
  EditEffects/      the library: effects, transitions, motions, titles, as data and Metal shader text
  EditRender/       decoding, compositing, text, sound, analysis, export, ChimeraFX looks
  EditAgent/        the commands, project files and the local web API
  EditTool/         chimeraedit: the command line and the MCP server
  ChimeraEditApp/   the app, which is also the tool when it is started under its name
  EditCLI/          the tool as a program of its own, while developing
  FXLab/            fxlab: draws and measures effects while they are being written
Tests/              the test suites, and ChimeraFX's own renderer (C++) that our looks are checked against
Resources/          Info.plist, the icon, Archivo (SIL OFL 1.1), notices for code by others (THIRD-PARTY.txt), ChimeraFX's
                    engine and Studio, the Head and the card for Chimera
scripts/            build, install, test, let local models try the tools, draw the icon
docs/               EFFECTS.md, UI.md, TOOL-CALLS.md, and the tools' definitions as JSON
```

The look is Chimera's: machined graphite, the Archivo typeface and the LED dot-matrix mark, with purple for this one.

## License

chimeraEDIT is under the [MIT license](LICENSE), and so are the parts of ChimeraFX in here.

The MIT license covers chimeraEDIT's code and documentation. It grants no rights to the Chimera, chimeraEDIT and ChimeraFX names, the mark, the
icons or other branding, and a fork uses its own name and icon.

A few pieces of code, two Lucide icons and the Archivo typeface come from others and keep their own licenses:
[Resources/THIRD-PARTY.txt](Resources/THIRD-PARTY.txt).
