extension Guide {
    /// Each line that begins with a property and has code after it is tried out by a test.
    static let expressions = """
    # Expressions

    An expression is JavaScript that works a property out at every moment, as in After Effects: set_expression takes a clip, a property and the code. The last value in it is the result. Effect settings can have one, too ("e5.amount"). The answer says what comes out at the start, middle and end, or what is wrong. An empty expression takes it away; bake_expression turns it into keyframes that do the same.

    ## Not as in After Effects
    - Places are counted from the middle: [0, 0] is the middle of the frame, or of the clip for toComp and anchorPoint. The bottom right corner is [thisComp.width / 2, thisComp.height / 2].
    - time is 0 where the clip begins; thisComp.time is that of the video. Times of keyframes and markers are counted like time.
    - Position has two numbers. depth is a property of its own and grows towards the viewer; tilt is rotationX, swing is rotationY.
    - Markers belong to the timeline: marker has those from where the clip begins on, thisComp.marker has all. Beats aren't among them, they have beat(), beats() and sinceBeat().
    - index is the order in which clips were made, not how high they lie. Names are safer: thisComp.layer("Card").
    - toComp, fromComp, toWorld and fromWorld are for clips that lie flat. There is no camera, no sourceRectAtTime and nothing for single letters (reveal brings those in).

    ## Moving by itself
    - rotation: `time * 90` a quarter turn every second
    - position: `wiggle(2, 30)` twice a second, up to 30 pixels; wiggle(2, 30, 3) is rougher
    - rotation: `Math.sin(time * 4) * 10` swings
    - opacity: `ease(time, inPoint, inPoint + 0.5, 0, 100) * ease(time, outPoint - 0.5, outPoint, 1, 0)` fades in and out, however long the clip is
    - rotation: `posterizeTime(8); wiggle(4, 20)` eight times a second, like drawn by hand
    - scale: `seedRandom(Math.floor(time * 2), true); value * random(0.9, 1.1)` another size every half second
    - text: `text.sourceText.substr(0, time * 12)` types itself, twelve letters a second
    - text: `Math.round(ease(time, 0, 2, 0, 5000)).toLocaleString("en-US")` counts to 5,000

    ## With its keyframes
    - position: `loopOut("cycle")` begins again after the last one; also "pingpong", "offset", "continue"; loopOutDuration("cycle", 1) repeats the last second
    - position: `var t = time - key(numKeys).time; t > 0 ? value + velocityAtTime(key(numKeys).time - 0.01) * Math.sin(t * 18) * Math.exp(-t * 5) / 18 : value` springs back at the end
    - position: `smooth(0.4, 9)` rounds the movement off
    - rotation: `value + pathAngle()` turns the way it moves

    ## With other clips
    - position: `thisComp.layer("Card").position.valueAtTime(time - 0.2)` follows a little later
    - position: `thisComp.layer(thisLayer, -1).position + [0, 60]` below the clip made before it
    - position: `var c = thisComp.layer("Card"); c.toComp([150, 100])` stays at a corner of a card of 300 by 200, however that is moved, turned and scaled
    - rotation: `var d = thisComp.layer("Card").position - position; radiansToDegrees(Math.atan2(d[1], d[0]))` points at it
    - rotation: `hasParent ? -parent.rotation : 0` stays upright on a clip that turns (parent is the clip it follows)
    - opacity: `comp("Main").layer("Card").opacity` reads a clip of any composition

    ## One slider for many
    add_effect "Controls" puts a slider, an angle, a checkbox, a color and a point on a clip. It shows nothing; expressions read it, and one keyframe on it moves them all. Settings of any other effect are read in the same way. The second Controls of a clip is effect("Controls 2"); with "called": "Speed" it is effect("Speed"). Expressions go on reading a clip or an effect that gets another name.
    - rotation: `thisComp.layer("Card").effect("Controls")("Slider") * index`
    - position: `value + thisComp.layer("Card").effect("Controls")("Point")`
    - fill: `thisComp.layer("Card").effect("Controls")("Color")`
    - scale: `thisComp.layer("Card").effect("Controls")("Checkbox") ? value * 1.2 : value`
    ```json
    {"op": "batch", "ops": [
      {"op": "create_project", "name": "Dials", "format": "landscape"},
      {"op": "add_shape", "shape": "rectangle", "name": "Card", "size": "300, 200", "position": "-500, 0", "fill": "gold", "duration": 4, "as": "card"},
      {"op": "add_effect", "clip": "$card", "effect": "Controls"},
      {"op": "animate", "clip": "$card", "property": "controls.slider", "from": 0, "to": 90, "start": 0, "end": 2},
      {"op": "add_shape", "shape": "rectangle", "name": "Hand", "size": "260, 40", "position": "200, 0", "fill": "white", "duration": 4, "as": "hand"},
      {"op": "set_expression", "clip": "$hand", "property": "rotation", "expression": "thisComp.layer(\\"Card\\").effect(\\"Controls\\")(\\"Slider\\")"},
      {"op": "render_frame", "at": 1}
    ]}
    ```

    ## With sound and markers
    - scale: `value * (1 + audio() * 0.4)` grows with the loudness (0 to 1; audioLevel is the same)
    - scale: `value * (1 + beat() * 0.1)` jumps on every beat marker (analyze_media sets them)
    - opacity: `time > marker.key("hit").time ? 100 : 0` appears at the marker “hit”; also marker.key(1), marker.numKeys, marker.nearestKey(time)

    ## All words
    time, value, numKeys, index, inPoint, outPoint, thisComp (name, width, height, duration, frameRate, frameDuration, numLayers, time, marker, layer), thisLayer, thisProperty, transform, position, anchorPoint, scale, rotation, opacity, text, name, active, velocity, speed, parent, hasParent, marker, effect, comp; every property of a clip is one of its layer: thisLayer.depth.
    valueAtTime, velocityAtTime, speedAtTime, key, nearestKey (also of what is read elsewhere: effect("Controls")("Slider").valueAtTime(1)), loopOut, loopIn, loopOutDuration, loopInDuration, smooth, wiggle, temporalWiggle, random, gaussRandom, noise, seedRandom, posterizeTime, pathAngle, audio, beat, beats, sinceBeat.
    linear, ease, easeIn, easeOut (numbers and lists), clamp, mix, length, normalize, dot, cross, add, sub, mul, div (+ - * / know lists, too), lookAt (tilt and swing from places like [x, y, depth]), degreesToRadians, radiansToDegrees, toComp, fromComp, toWorld, fromWorld and the same with Vec, rgbToHsl, hslToRgb, hexToRgb, timeToFrames, framesToTime, timeToTimecode, timeToCurrentFormat, and JavaScript's Math.
    """
}
