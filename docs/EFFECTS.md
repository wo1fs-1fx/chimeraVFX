# Writing effects

Every effect, generator and transition in chimeraEDIT is a piece of data: an `EffectDef` with its settings and a few lines of
Metal. The app makes the controls, the thumbnails, the keyframes, the agent tools and the docs from it. Nothing else has to be
written to add one.

Files live in `Sources/EditEffects/Library/`, one per category (`RetroEffects.swift`, `ColorEffects.swift`…). Big ones can get a
file of their own next to it; the category's `all` list decides what is in the library and in which order.

```swift
static let wave = EffectDef(
    "wave", "Wave", .distort,
    about: "Bends the picture in slow waves, like a flag or something under water.",   // one full sentence: what it does, when to use it
    tags: ["ripple", "flag", "underwater"],                                             // other words people search for
    params: [
        .px("height", "Height", 30, 0...400, "How far the picture is pushed", slider: 0...120),
        .px("length", "Length", 300, 10...4000, "From one crest to the next", slider: 20...1000),
        .angle("angle", "Angle", 0),
        .number("speed", "Speed", 0.5, 0...10, .times, "Waves per second; 0 stands still", slider: 0...3),
        .edges(),
    ],
    presets: [EffectPreset("Gentle", ["height": 12, "length": 700]), EffectPreset("Seasick", ["height": 90, "speed": 1.2])],
    animated: true,                                                                     // it moves by itself
    shader: """
    float4 effect(FX fx, P p) {
      float2 dir = float2(cos(p.angle), sin(p.angle));
      float phase = dot(fx.pos, dir) / p.length - fx.time * p.speed;
      float2 push = float2(-dir.y, dir.x) * sin(phase * TAU) * p.height;
      return fx.src(fx.uv + push / fx.size, p.edges);
    }
    """)
```

What an effect doesn't need is left out. What it has comes in this order: `kind`, `about`, `tags`, `params`, `presets`, `passes`, `assets`, `memory`, `animated`,
`slows`, `still`, `margin`, `stage`, `poster`, `length`, `curve`, `showcase`, `follows`, `shader`.

## Settings

Short forms make the usual kinds. The shader gets them ready to use, as members of `p`:

| Swift | in the shader |
|---|---|
| `.number(id, name, default, range, unit, help, slider:)` | `float` |
| `.integer(id, name, default, range, help, slider:)` | `int` |
| `.percent(id, name, default, range, help, slider:)` | `float`, divided by 100 |
| `.px(id, name, default, range, help, slider:)` | `float`, in pixels **of this render** |
| `.angle(id, name, default, help)`; for small ones `.number(…, .degrees)` | `float`, in radians |
| `.spot(id, name, x, y, help)`: a place in the picture, in percent | `float2`, 0…1 like `uv` |
| `.color(id, name, "#RRGGBB[AA]", help)` | `float4`, not multiplied by alpha |
| `.toggle(id, name, default, help)` | `bool` |
| `.choice(id, name, "default", [("id", "Name"), …], help)` | `int`, the option's index |
| `.curve(id, name, help)` | row for `fx.curve(p.id, x)` |
| `.text(…)`, `ParamSpec(id:, kind: .media / .lut / .font…)` | not in `p`; used by assets |
| `.edges("mirror")`, `.seed()` | `p.edges` for `fx.src(uv, p.edges)`; `p.seed` |

A `.spot` of an effect on a video can go along with something that moves there: "Follow Something in the Video…" in its menu, `track` with `effect` for
agents. They take the spot called `center`, `position` or `source`, else the first one. So a censor bar or a flare needs one, and nothing else.

`range` is what is allowed, `slider` the part people usually want. Add `.in("Group")` to put settings under a heading. A setting that does nothing
until another one is changed is confusing, so it stays hidden until then: `.when("mode", "a", "b")` shows it with certain values of a choice or
switch (`"true"`), `.when("drift", over: 0)` while a number is away from 0. Every number, point, angle and color can be
keyframed. Filters and generators get a `mix` setting from the engine; don't add one. A setting named like a Metal word gets an underscore (`p.half_`).

Closures in Swift (`margin:`, `times:`, assets) get the settings as `p`: `p["size"]` is a number, `p.bool("on")` a switch, `p.text("mode") == "soft"` a choice.
A choice read as `p["mode"]` is always 0.

`EffectPreset("Name", ["id": value])` is a starting point with a name. Values: `40`, `"#FF00AA"`, `"option"`, `true`, `.point(Vec2(50, 50))`,
`.curve([Vec2(0, 0), Vec2(0.5, 0.7), Vec2(1, 1)])`.

## The shader

Write `float4 effect(FX fx, P p)`. Return the color of the pixel at `fx.uv`: **multiplied by its alpha**, gamma-encoded as on screen
(HD video), usually 0…1; brighter is allowed and is clipped at the end. What isn't a number becomes a clear pixel: around a center, `atan2(q.y, q.x)` and
`normalize(q)` make a hole where `q` is exactly 0, so add a hair to it.

| `fx.` | |
|---|---|
| `uv` | where this pixel is: (0, 0) top left, (1, 1) bottom right. Outside 0…1 in the margin |
| `pos`, `size` | the same in pixels, and the picture's size |
| `px` | pixels in one reference pixel (of a 1080-line frame). `px` settings already have it applied |
| `aspect` | width / height |
| `time`, `frame`, `fps`, `duration` | seconds and whole frames since the clip started; its length |
| `progress` | 0…1 through the clip (through the transition, eased, for transitions) |
| `seed` | different for every copy of the effect |
| `iter`, `iters` | which repeat of the step |
| `loud`, `beat`, `beats` | loudness now (0…1); seconds since the last beat marker (1000 before the first); how many there were, to do something else on every beat |
| `src(uv)`, `src(uv, edges)` | the picture. Edges: 0 clear, 1 stretch, 2 mirror, 3 tile |
| `prev(uv)` | the step before (the picture itself in the first step) |
| `pass(i, uv)` | the result of step i |
| `last(uv)`, `before(uv)`, `echo(i, uv)` | earlier frames, see Memory |
| `aux(i, uv)`, `auxTile(i, uv)`, `has(i)` | assets, in the order they are listed; the second repeats; whether there is one (someone was found, a picture was chosen) |
| `curve(row, x)`, `lut(rgb)` | tone curves; the chosen .cube file |
| `texel()`, `unit()` | one render pixel, one reference pixel, in uv |
| `centered()`, `centered(c)`, `uncentered(q, c)` | square coordinates around a point: y from -0.5 to 0.5 |
| `inside(uv)`, `wrap(uv, edges)`, `margin` | 1 inside the picture; edge rules by hand; true when it has room around it |
| `whole`, `middle` | the size of the whole frame, in the same pixels as `size`, and where its middle is on the picture (uv) |
| `part` | what the clip's crop leaves of the picture: left, top, right, bottom (uv). The rest of it is clear |

`plain(c)` gives the color without its alpha multiplied in, `premul(rgb, a)` puts it back. The prelude
(`Sources/EditRender/Engine/Prelude.swift`) has color spaces (`rgb2hsv`, `rgb2hsl`, `rgb2oklab`, `rgb2yiq`, `toLinear`, `hueShift`, `mixColor`,
`rainbow`), noise (`hash…`, `vnoise`, `fbm`, `noise2`, `cells`, `bayer8`), shapes (`sdBox`, `sdSegment`, `sdStar`, `sdHeart`, `edge`), `turn`, `rot`,
`remap`, `easeInOut` and blends (`blendScreen`, `blendOverlay`…). Look there before writing your own. A helper of yours with the name of one of these, or of
something in Metal (`level`), is taken for the other one when the arguments fit.

**The same look at every size.** The same effect runs at 480×270 in a thumbnail and at 3840×2160 in an export, on wide, tall and square
pictures. So measure in reference pixels: `px` settings, or `x * fx.px`. Noise and patterns use `fx.pos / fx.px` (or the size of their cells),
never bare `uv * 500`. Cells and lines should not get smaller than one real pixel: `max(1.0, p.cell)`; fade fine patterns out instead of letting them shimmer.
Use `centered()` for circles.

**Time.** Use `fx.time`, not frame counts, so 24 and 60 fps look alike. Noise that jumps (grain, static) picks a new pattern a fixed number of
times per second: `floor(fx.time * 24.0)`. Everything must be a function of its inputs: the same frame has to come out the same every time.
When a clip is cut, `fx.time` runs on in its second part and `fx.seed` stays the same, so that the cut can't be seen.
An effect whose shader reads the clock says `animated: true`; the others are drawn once and kept. When it only moves with some settings, `still: { $0["speed"] == 0 }` says
when it doesn't, and photos and titles cost nothing again.

## Steps

```swift
passes: [
    .run("bright", scale: 0.5),                             // a shader function, at half size
    .blur(scale: 0.5) { $0["radius"] },                     // a Gaussian blur of the step before; radius in reference pixels
    .blur(scale: 0.25, linear: true, input: 0) { … },       // of step 0 instead; in linear light, which keeps highlights bright
    .run("smooth", times: { Int($0["passes"]) }),           // repeats on its own result: fx.prev, fx.iter
    .run("add"),                                            // the last step makes the final picture
]
```

With no steps at all (`passes: []`, as “Controls” has it) an effect only holds values for expressions: the renderer goes past it.

At most 8. `fx.prev` is the step before (or `input:`; -1 is the picture), `fx.pass(i, uv)` any earlier one. `scale` never matters inside a shader:
coordinates stay the same. Steps can carry any numbers in their four channels, not only colors (16-bit floats). Wide blurs belong in `.blur`, not in loops.
Reading is always smooth; for the exact numbers of a cell use `fx.passT[i].sample(smpNearest, fx.map(uv))`. Reading steps, echoes or assets with an index that differs from
pixel to pixel is very slow: pack them into one step first.

## Memory

- `.previousFrame`: `fx.before(uv)`, the picture one frame ago.
- `.held { $0["rate"] }`: the picture itself stands still, so many times a second (0: never). For what is printed or drawn picture by picture; new paper or new lines
  come with it when they depend on `floor(fx.time * p.rate + 0.001)`. A new print over a picture that runs on looks like boiling water.
- `.frames { p, fps, time in [-0.1, -0.2] }`: `fx.echo(i, uv)`, the picture at up to 8 other moments, in seconds from now (`time` is now, to hold frames).
  `slows: true` is for an effect that plays the clip itself at another pace, like Velocity: moments between two frames are then what the clip's Slow Motion makes of them.
- `.feedback(warmup: { p in 30 })`: `fx.last(uv)`, the effect's own last result (and `before`), for trails. After a jump the engine runs that many frames first,
  so give enough for older ones to have faded.

## Assets

- `.lines { p, clock in [.init("REC", at: Vec2(6, 8), size: 40)] }`: text over a clear picture (percent positions, `anchor` says which corner of the text sits there).
- `.linesAt { p, clip in … }`: the same, with `clip.time`, `clip.duration`, `clip.progress` and `clip.aspect`, for text that counts to the end or fits the format.
- `.glyphs { p in (letters: " .:-=+*#%@", font: "Menlo") }`: letters in a row of square cells; cell i spans `(i + x) / count` of the width.
- `.blueNoise`: a 128×128 tile of even-looking randomness: `fx.auxTile(0, floor(fx.pos / cell) / 128.0).r`.
- `.media("id")`: the image or video chosen in a `media` setting. `.subject`: the main person or thing, white on black.
- `.sound`: 64 frequency bands in the top row (y 0.25), the waveform in the bottom row (y 0.75, 0.5 is silence).
- `.when({ $0.bool("person") }, .subject)`: only looked for when the settings need it. Finding people takes time.

Previews have stand-ins for these: a person as the subject, a second picture as media, a beat every half second as sound and as beat markers.

## What it waits for

An effect that follows beats stands still when none are marked, and people take it for broken. So it says what it counts on, and the app and the answers
to agents tell what is missing. `.sound` and `.subject` among the assets are known; a shader that reads `fx.beat`, `fx.beats` or `fx.loud` adds
`follows: { $0["pulse"] > 0 ? [.beats] : [] }`. `[.beats, .sound]` means that either will do; for a setting with the id `beat` that is `EffectNeed.whenBeat()`.
Leave out what only adds a little by default. A test (`NeedsTests`) compares this with what the picture really follows.

What has to know more frames than the one it is on finds that out ahead, away from the frames. Steady does: `Steadying` looks through what clips show of their footage as soon
as a project has the effect, in pieces of 240 frames that stay on the disk, and stops when nothing needs them any more. Until all of a shot is known the picture stays as it is, a note
of the effect (`ctx.notes`) says how far it is, and the frame counts as `unfinished`: it is drawn again after `ChimeraFX.ready`. Exports wait. The effect draws nothing itself. The
footage is moved where it is read (`SourceFrame.moved`), so it is sampled once, and whatever is found in a frame (somebody to cut out, faces) has to be moved the same way.

## Room around the picture

Shadows, outlines and glows need space on clips that don't fill the frame (titles, cutouts): `margin: { $0["radius"] * 2 }`, in reference pixels.
Then `fx.uv` goes past 0…1 there and `src` is clear outside. So does everything that moves the picture (waves, shakes, mirrors), or titles get repeated edges.
The engine adds a little more and fades out there, so light never ends in a hard line. Nothing reaches further than 2048 pixels of the render.
`margin: { _ in .infinity }` is room up to the frame's edges, for what fills the bars around a clip of another shape.

Clips that fill the frame don't get a margin, and `src` repeats their edge pixels instead of going dark; `fx.margin` is false then. It is also false on titles
when the closure gives 0, which can make an effect jump when a slider leaves 0: give at least 1.

## Its picture in the library

- `stage:` what it is shown on: `.picture` (a harbor city with someone looking at it), `.moments` (the same, several moments side by side, for what flashes or goes dark),
  `.walking` (always that scene and never the person's own clip, for what only shows on things that move by themselves),
  `.cutout` (only the person, in front of something light), `.dark` (the person in the dark, for effects made of light), `.title` (a word), `.upright` (an upright clip with room at its sides). For tools that take something
  away: `.greenScreen`, `.edge` (a cutout up close), `.close` (a close-up, a little soft), `.face`, `.noisy` (one full of specks), `.flickering` (light that jumps),
  `.shaky` (a camera that trembles); these always show before and after. For effects with a memory the person walks from side to side.
- `poster:` the second that shows best (1 unless told otherwise). For transitions, how far through: 0.3.
- `showcase: ["amount": 80]` settings for this picture only, when the default ones change little. Corrections (color, keying, sharpness) then show before
  and after.

## Transitions

`kind: .transition`, category `.transition`. `fx.from(uv)` is the outgoing picture, `fx.to(uv)` the incoming one, `fx.progress` goes 0 → 1 with the easing
already applied. At 0 the result must be exactly `from`, at 1 exactly `to`, at every setting. Either can be clear: the same transition brings in a single title.
`fx.from(uv)` is clear outside the frame; `fx.from(uv, 2)` mirrors there (1 stretch, 3 tile), so moving pictures don't leave holes unless showing
what is behind is the point.

`length: 0.7, curve: "smooth"` is how long it usually takes, and its curve ("smooth" lets what moves start and land softly; without one it runs evenly, for shaders that
bring their own). What flies needs motion blur: `fx.shutter` is how much of the progress passes while a camera's shutter is open; average the picture over that much of the way.

Where a film begins or ends there is only one picture. `fx.hasFrom()` and `fx.hasTo()` tell which there is, `fx.behind()` whether other clips show behind the two. Most need
none of that; light that hides the cut has to come and go by itself there, and a dip to a color is only half of one. `TransitionKit.swift` has what most of them need:
`within` (the progress, always 0…1), `filled` (does each picture fill the frame?), `fromFar`/`toFar` (edges mirrored only when it does), `behind` (the color behind them),
`covered` (where light or color may lie).

## Generators

`kind: .generator`, category `.generate` (or where it belongs). They draw a picture of their own. Return alpha so that overlays (rain, dust, light leaks) can lie over
other clips; light has an alpha of its brightest channel. A background fills the frame.

The engine decides where the picture goes, the shader doesn't have to care: on a clip of its own it is the clip. On footage, photos, titles and shapes it lies over the clip,
inside its outline (rain over a video, a gradient in letters). On an adjustment clip it lies over everything below. `fx.src()` is what is there already.

## Sound effects

`kind: .audio` in `SoundEffects.swift`: settings and presets as above, but no shader. The id picks a class that works on the samples, a `SoundUnit` in
`Sources/EditRender/Audio/SoundUnits*.swift`; the top of `SoundUnits.swift` lists them and says what a unit has to keep to. The short version: it gets 256 samples at a
time and changes them in place, glides from the settings at the first sample to those after the last, says how long it needs to settle (`memory`) and rings on (`tail`),
and takes anything random from the position, so that a clip sounds the same wherever playing starts. A new one needs its definition, its class and a line in `SoundUnits.make`.

## Trying things out

```
swift build --product fxlab && alias fxlab="$(swift build --show-bin-path)/fxlab"
fxlab check retro                                         compiles shaders, finds unused settings and other slips
fxlab sheet retro --presets --out sheet.png               everything side by side
fxlab view vhs --out a.png --set tracking=60 --time 2     one effect, large
fxlab view vhs --out b.png --crop 30,30,20,20             a detail, enlarged
fxlab strip vhs --out c.png --from 0 --to 1 --steps 6     over time (transitions: over their progress)
fxlab view vhs --out d.png --small --height 1920          on a clip smaller than the frame; in another format
fxlab view glitter --out e.png --on picture               on something else than its stage: picture, cutout, dark, title, greenScreen, close…
fxlab sheet retro --poster --out f.png                    as the library shows them
fxlab time retro                                          milliseconds at 1080p and 4K (--preset and --set work here too)
```

In the end `scripts/test.sh LibraryTests NeedsTests EffectsInOrder{1,2,3,4}Tests` looks at the settings, presets and pictures of all of them, and
`TransitionEnds{1,2}Tests` at how transitions begin and end.

`--image photo.jpg` uses a picture of yours instead of the sample scene. Effects should take under 5 ms at 1080p on an M-series Mac, and look right on dark, bright, flat
and busy pictures, on titles and cutouts (`--on`), with room around them (`--small`), and at both ends of every slider. Times are too high while something else
uses the GPU: the lowest of several runs counts.

Names say what an effect looks like, in plain words. No brands, products, films or artists.
