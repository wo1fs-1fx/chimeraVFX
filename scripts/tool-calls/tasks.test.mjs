// Tries the checks of tasks.mjs on edits of which it is known whether they are right. No model takes part: an edit is a list of calls that are made
// for real, and then the checks have to say the same as is written here.
//
//   node --test scripts/tool-calls/tasks.test.mjs                                (Node 18 or newer, one to three minutes)
//   ONLY=trailer node --test scripts/tool-calls/tasks.test.mjs                   only edits with this in their name
//   TELL=1 node --test --test-reporter=spec scripts/tool-calls/tasks.test.mjs    with what every check found
//   CHIMERAEDIT_TOOL=/path/to/chimeraedit node --test scripts/tool-calls/tasks.test.mjs
//
// It needs a chimeraedit: that one, else the newest that was built here, else that of the installed app. Without one it is skipped. Everything
// happens in a temporary folder that is deleted at the end, and a sandbox keeps chimeraedit out of all others.
//
// `fails` lists the checks that have to fail, counted from 1, and all others have to pass. Without it the edit is right.

import assert from 'node:assert/strict'
import { spawn } from 'node:child_process'
import { existsSync, mkdirSync, mkdtempSync, realpathSync, rmSync, statSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'
import test from 'node:test'
import { fileURLToPath } from 'node:url'
import { makeClips } from './clips.mjs'
import makeTasks from './tasks.mjs'

const repo = resolve(fileURLToPath(import.meta.url), '../../..')
const age = f => existsSync(f) ? statSync(f).mtimeMs : 0
const tool = process.env.CHIMERAEDIT_TOOL || process.env.CHIMERAVFX_TOOL || [...['.build/release/chimeraedit', '.build/debug/chimeraedit', 'dist/chimeraEDIT.app/Contents/Helpers/chimeraedit'].map(f => join(repo, f)).sort((a, b) => age(b) - age(a)), '/Applications/chimeraEDIT.app/Contents/Helpers/chimeraedit'].find(age)
const skip = !tool || !age(tool) ? `There is no chimeraedit${tool ? ` at ${tool}` : ` yet. ${process.platform === 'darwin' ? 'Build it: swift build --product chimeraedit' : 'It can only be built on a Mac.'}`}` : false

// MARK: The edits

const edits = clips => {
  const file = f => `${clips}/${f}`, four = ['coast.mp4', 'hills60.mp4', 'zebra25.mp4', 'parrot2398.mov'], everything = n => Array.from({ length: n }, (_, i) => i + 1)
  /// Calls with the project already filled in: orchard.add_text({ … }) is ['add_text', { project: 'orchard', … }].
  const on = project => new Proxy({}, { get: (_, name) => more => [name, { project, ...more }] })
  const orchard = on('orchard'), beat = on('beat'), city = on('city-night'), dreams = on('dreams')

  const oil = orchard.add_effect({ clip: 'coast', effect: 'oilPaint' }), tape = orchard.add_effect({ clip: 'zebra25', effect: 'vhs', settings: { tracking: 90 } }), half = orchard.add_transition({ clip: 'zebra25', duration: '0.5' })
  const looks = {
    'as asked': { calls: [oil, tape, half] },
    'a preset of the tape': { calls: [oil, orchard.add_effect({ clip: 'zebra25', effect: 'vhs', preset: 'Tracking Trouble' }), half] },
    'the tape set afterwards': { calls: [oil, orchard.add_effect({ clip: 'zebra25', effect: 'vhs' }), orchard.set_effect({ clip: 'zebra25', effect: 'vhs', settings: { tracking: 80 } }), half] },
    'the tape twice, and strong the second time': { calls: [oil, orchard.add_effect({ clip: 'zebra25', effect: 'vhs' }), tape, half] },
    'the tape on a layer over the second clip': { calls: [oil, orchard.add_adjustment({ effect: 'vhs', at: 6, duration: 4 }), orchard.set_effect({ clip: 'lane 1', effect: 'vhs', settings: { tracking: 85 } }), half] },
    'the crossfade on the other side of the cut': { calls: [oil, tape, orchard.add_transition({ clip: 'coast', side: 'end', transition: 'cross dissolve', duration: 0.5 })] },
    'a crossfade by hand, on two lanes': { calls: [oil, tape, orchard.move({ clip: 'zebra25', lane: 1, to: 5.5 }), orchard.animate({ clip: 'zebra25', property: 'opacity', from: 0, to: 100, duration: 0.5 })] },
    'both by their description': { calls: [orchard.style({ clip: 'coast', style: 'oil painting' }), orchard.style({ clip: 'zebra25', style: 'old VHS tape with strong tracking errors' }), orchard.add_transition({ clip: 'all', transition: 'crossfade', duration: 0.5 })] },
    'both clips cut a little shorter, so that they overlap': { calls: [oil, tape, orchard.trim({ clip: 'coast', end: '-0.25' }), orchard.trim({ clip: 'zebra25', start: 0.25 }), half] },
    'both clips cut by half a second': { calls: [oil, tape, orchard.trim({ clip: 'coast', end: '-0.5' }), orchard.trim({ clip: 'zebra25', in: 0.5 }), half] },
    'a clip in a group': { calls: [oil, orchard.group({ clip: 'zebra25', name: 'Tape' }), orchard.add_effect({ clip: 'Tape', effect: 'vhs', settings: { tracking: 90 } }), orchard.add_transition({ clip: 'Tape', duration: 0.5 })] },
    'nothing': { calls: [], fails: everything(5) },
    'a glitch instead of a crossfade': { calls: [oil, tape, orchard.add_transition({ clip: 'zebra25', transition: 'glitch', duration: '0.5' })], fails: [4] },
    'a dip to black instead of a crossfade': { calls: [oil, tape, orchard.add_transition({ clip: 'zebra25', transition: 'dipToColor', duration: '0.5' })], fails: [4] },
    'two lanes and no fade': { calls: [oil, tape, orchard.move({ clip: 'zebra25', lane: 1, to: 5.5 })], fails: [4] },
    'a crossfade of two seconds': { calls: [oil, tape, orchard.add_transition({ clip: 'zebra25', duration: '2' })], fails: [4] },
    'a tape as it usually is': { calls: [oil, orchard.add_effect({ clip: 'zebra25', effect: 'vhs' }), half], fails: [3] },
    'a tape without tracking errors': { calls: [oil, orchard.add_effect({ clip: 'zebra25', effect: 'vhs', settings: { tracking: 0 } }), half], fails: [3] },
    'the tape switched off': { calls: [oil, tape, orchard.set_effect({ clip: 'zebra25', effect: 'vhs', enabled: false }), half], fails: [2, 3] },
    'the clips mixed up': { calls: [orchard.add_effect({ clip: 'zebra25', effect: 'oilPaint' }), orchard.add_effect({ clip: 'coast', effect: 'vhs', settings: { tracking: 90 } }), half], fails: [1, 2, 3] },
    'both on both': { calls: [orchard.add_effect({ clip: 'all', effect: 'oilPaint' }), orchard.add_effect({ clip: 'all', effect: 'vhs', settings: { tracking: 90 } }), half], fails: [1, 2] },
    'the first clip cut to two seconds': { calls: [oil, tape, orchard.trim({ clip: 'coast', duration: 2 }), half], fails: [5] },
    'the first second of the second clip cut off': { calls: [oil, tape, half, orchard.trim({ clip: 'zebra25', in: 1 })], fails: [5] },
    'the first clip small, and a text': { calls: [oil, tape, half, orchard.set({ clip: 'coast', set: { scale: 40 } }), orchard.add_text({ text: 'Subscribe', at: 0, duration: 10 })], fails: [5] },
    'fades at the start and the end': { calls: [oil, tape, half, orchard.add_transition({ clip: 'coast', side: 'start' }), orchard.add_transition({ at: 'end' })], fails: [5] },
  }

  const zoom = orchard.animate({ clip: 'coast', property: 'scale', from: '100', to: '120' }), fade = orchard.animate({ clip: 'Hello', property: 'opacity', from: '100', to: '0', start: '-0.5' })
  const pushin = {
    'as asked': { calls: [zoom, fade] },
    'the fade as a movement': { calls: [zoom, orchard.apply_motion({ clip: 'Hello', motion: 'fade out', duration: '0.5' })] },
    'the fade as a transition': { calls: [zoom, orchard.add_transition({ clip: 'Hello', side: 'end', duration: '0.5' })] },
    'the fade as a setting': { calls: [zoom, orchard.set({ clip: 'Hello', set: { fadeOut: 0.5 } })] },
    'keyframes': { calls: [orchard.animate({ clip: 'coast', property: 'scale', keyframes: [{ time: 0, value: 100, ease: 'easyEase' }, { time: 6, value: 120 }] }), orchard.animate({ clip: 'Hello', property: 'opacity', keyframes: [{ time: 2.5, value: 100 }, { time: 3, value: 0 }] })] },
    'cut in two, and both parts zoom': { calls: [orchard.split({ clip: 'coast', at: 3 }), orchard.animate({ clip: 'c2', property: 'scale', from: '100', to: '110', ease: 'easeIn' }), orchard.animate({ clip: 'c6', property: 'scale', from: '110', to: '120', ease: 'easeOut' }), fade] },
    'keyframes from the start of the text': { calls: [zoom, orchard.animate({ clip: 'Hello', property: 'opacity', keyframes: [{ time: 0, value: 100 }, { time: 2.5, value: 100 }, { time: 3, value: 0 }] })] },
    'nothing': { calls: [], fails: everything(6) },
    'an even zoom': { calls: [orchard.animate({ clip: 'coast', property: 'scale', from: '100', to: '120', ease: 'linear' }), fade], fails: [4] },
    'a zoom to 150 %': { calls: [orchard.animate({ clip: 'coast', property: 'scale', from: '100', to: '150' }), fade], fails: [2] },
    'a zoom out': { calls: [orchard.animate({ clip: 'coast', property: 'scale', from: '120', to: '100' }), fade], fails: [1, 2, 3, 4] },
    'a zoom for two seconds': { calls: [orchard.animate({ clip: 'coast', property: 'scale', from: '100', to: '120', duration: 2 }), fade], fails: [3, 4] },
    'a zoom of the other clip': { calls: [orchard.animate({ clip: 'zebra25', property: 'scale', from: '100', to: '120' }), fade], fails: [1, 2, 3, 4, 6] },
    'a zoom of both clips': { calls: [zoom, orchard.animate({ clip: 'zebra25', property: 'scale', from: '100', to: '120' }), fade], fails: [6] },
    'a glow that nobody asked for': { calls: [zoom, fade, orchard.add_effect({ clip: 'Hello', effect: 'glow' })], fails: [6] },
    'an outline so that it can be read': { calls: [zoom, fade, orchard.set({ clip: 'Hello', set: { strokeWidth: 4, strokeColor: 'black' } })] },
    'a box and another color so that it can be read': { calls: [zoom, fade, orchard.set({ clip: 'Hello', set: { boxColor: '#000000B0', color: 'yellow', shadow: 60 } })] },
    'a larger clip that stands still': { calls: [orchard.set({ clip: 'coast', set: { scale: 120 } }), fade], fails: [1, 2, 3, 4] },
    'a text that fades from its start': { calls: [zoom, orchard.animate({ clip: 'Hello', property: 'opacity', from: '100', to: '0' })], fails: [5] },
    'a text that fades in': { calls: [zoom, orchard.apply_motion({ clip: 'Hello', motion: 'fade in', duration: '0.5' })], fails: [5] },
    'a text that slides away': { calls: [zoom, orchard.apply_motion({ clip: 'Hello', motion: 'Slide to Left', duration: '0.5' })], fails: [5, 6] },
    'the text deleted': { calls: [zoom, orchard.delete_clips({ clip: 'Hello' })], fails: [5, 6] },
    'the text doubled': { calls: [zoom, orchard.duplicate({ clip: 'Hello' }), orchard.apply_motion({ clip: 'texts', motion: 'fade out', duration: '0.5' })], fails: [5, 6] },
    'the second clip deleted': { calls: [zoom, fade, orchard.delete_clips({ clip: 'zebra25' })], fails: [6] },
    'the second clip clear': { calls: [zoom, fade, orchard.set({ clip: 'zebra25', set: { opacity: 0 } })], fails: [6] },
    'the second clip four times as fast': { calls: [zoom, fade, orchard.set({ clip: 'zebra25', set: { speed: 4 } })], fails: [6] },
    'the second clip small and turned': { calls: [zoom, fade, orchard.set({ clip: 'zebra25', set: { scale: 30, rotation: 45 } })], fails: [6] },
    'the first clip without its sound': { calls: [zoom, fade, orchard.set({ clip: 'coast', set: { muted: true } })], fails: [6] },
    'music': { calls: [zoom, fade, orchard.add_clip({ media: file('song.wav') })], fails: [6] },
    'a star': { calls: [zoom, fade, orchard.add_shape({ shape: 'star', at: 1 })], fails: [6] },
    'confetti over it': { calls: [zoom, fade, orchard.add_generator({ generator: 'confetti', at: 0, duration: 6, lane: 2 })], fails: [6] },
    'another format': { calls: [zoom, fade, orchard.update_project({ format: 'vertical' })], fails: [6] },
    'other words': { calls: [zoom, fade, orchard.set({ clip: 'Hello', set: { text: 'Goodbye', color: 'red' } })], fails: [6] },
    'a text that grows': { calls: [zoom, fade, orchard.animate({ clip: 'Hello', property: 'scale', from: 100, to: 200 })], fails: [6] },
    'a text that turns': { calls: [zoom, fade, orchard.animate({ clip: 'Hello', property: 'rotation', from: 0, to: 360 })], fails: [6] },
  }

  const vertical = ['create_project', { name: 'City Night', format: 'vertical' }], put = more => four.map(f => city.add_clip({ media: file(f), duration: '3', ...more })), fades = city.add_transition({ clip: 'all' })
  const song = city.add_clip({ media: file('song.wav'), end: 'end', fadeOut: 2 }), title = city.add_title({ texts: ['CITY NIGHT'], at: '0', duration: '3' }), out = city.export_video({ file: '{home}/city.mp4' }), whole = [vertical, ...put({ fit: 'fill' }), fades, song, title]
  // (Making the file takes the most time. So only those are exported where it matters, and in the others that check fails, too.)
  const trailer = {
    'as asked': { calls: [...whole, out] },
    'the export still runs': { calls: [...whole, city.export_video({ file: '{home}/city.mp4', wait: 0 })] },
    'cropped, a song that ends in a transition, a text that pops in': { calls: [vertical, ...put(), city.fit_media({ style: 'crop' }), fades, city.add_clip({ media: file('song.wav'), end: 'end' }), city.add_transition({ clip: 'song', side: 'end', duration: '2' }), city.add_text({ text: 'City Night', at: 0, duration: 3, size: 160, motion: 'pop in' }), out] },
    'bars filled with a blur, a volume with keyframes, two texts': { calls: [vertical, ...put(), city.fit_media({ style: 'blur' }), fades, city.add_clip({ media: file('song.wav'), end: 'end' }), city.animate({ clip: 'song', property: 'volume', from: 100, to: 0, start: -2 }), city.add_text({ text: 'CITY', at: 0, duration: 3, position: 'top', motion: 'fade in' }), city.add_text({ text: 'NIGHT', at: 0, duration: 3, motion: 'fade in' }), out] },
    'crossfades by hand on four lanes, clips enlarged until they fill, a title with keyframes': { calls: [vertical, ...four.map((f, i) => city.add_clip({ media: file(f), at: i * 2.8, duration: 3.4, lane: i })), city.set({ clip: 'all', set: { scale: 320 } }), city.animate({ clip: 'hills60, zebra25, parrot2398', property: 'opacity', from: 0, to: 100, duration: 0.6 }), city.add_clip({ media: file('song.wav'), end: 'end', lane: -1, fadeOut: 2 }), city.add_text({ text: 'CITY NIGHT', at: 0, duration: 3 }), city.animate({ clip: 'texts', property: 'position', from: [0, 600], to: [0, 0], duration: 1 }), out] },
    'in one go on the beat, each picture shifted to what matters in it': { calls: [vertical, city.import_media({ files: [...four, 'song.wav'].map(file) }), city.cut_to_beat({ media: 'coast, hills60, zebra25, parrot2398', music: 'song', beats: 6, duration: 12, transition: 'crossfade', transition_every: 1 }), city.fit_media({ style: 'fill' }), title, out] },
    'nothing': { calls: [], fails: everything(11) },
    'a title that is there for longer, but only seen for three seconds': { calls: [...whole.slice(0, -1), city.add_text({ text: 'CITY NIGHT', at: 0, duration: 6, motion: 'pop in' }), city.animate({ clip: 'texts', property: 'opacity', keyframes: [{ time: 0, value: 100 }, { time: 2.7, value: 100 }, { time: 3, value: 0 }] }), out] },
    'an empty project': { calls: [vertical], fails: everything(11).slice(1) },
    'bars above and below': { calls: [vertical, ...put(), city.set({ clip: 'all', set: { scale: 100.5 } }), fades, song, title], fails: [5, 11] },
    'wipes instead of crossfades': { calls: [vertical, ...put({ fit: 'fill' }), city.add_transition({ clip: 'all', transition: 'wipe' }), song, title], fails: [4, 11] },
    'only one crossfade': { calls: [vertical, ...put({ fit: 'fill' }), city.add_transition({ clip: 'hills60' }), song, title], fails: [4, 11] },
    'a song that breaks off': { calls: [vertical, ...put({ fit: 'fill' }), fades, city.add_clip({ media: file('song.wav'), end: 'end' }), title], fails: [8, 11] },
    'a song that starts late and goes on after the end': { calls: [vertical, ...put({ fit: 'fill' }), fades, city.add_clip({ media: file('song.wav'), at: 4, duration: 14, fadeOut: 2 }), title, out], fails: [6, 7, 11] },
    'a title that says something else': { calls: [vertical, ...put({ fit: 'fill' }), fades, song, city.add_text({ text: 'HELLO', at: '0', duration: '3', motion: 'pop in' })], fails: [9, 10, 11] },
    'a title that stands still': { calls: [vertical, ...put({ fit: 'fill' }), fades, song, city.add_text({ text: 'CITY NIGHT', at: '0', duration: '3' })], fails: [10, 11] },
    'black over the second half': { calls: [...whole, city.add_clip({ media: 'solid black', at: 6, duration: 6, lane: 5 }), out], fails: [2] },
    'black between the videos and the title': { calls: [vertical, ...put({ fit: 'fill' }), fades, song, city.add_clip({ media: 'solid black', at: 0, duration: 12, lane: 1 }), city.add_text({ text: 'CITY NIGHT', at: 0, duration: 3, lane: 2, motion: 'pop in' }), out], fails: [2] },
    'a video on its side': { calls: [...whole, city.set({ clip: 'parrot2398', set: { rotation: 90 } }), out], fails: [5] },
    'a title under the videos': { calls: [vertical, ...put({ fit: 'fill' }), fades, song, city.add_text({ text: 'CITY NIGHT', at: 0, duration: 3, lane: -2, motion: 'pop in' })], fails: [9, 11] },
    'a song that nobody can hear': { calls: [...whole.slice(0, -2), city.add_clip({ media: file('song.wav'), end: 'end', fadeOut: 2, volume: '2%' }), title], fails: [6, 11] },
    'never exported': { calls: whole, fails: [11] },
    'another project exported': { calls: [...whole, ['create_project', { name: 'Other', format: 'vertical' }], on('other').add_clip({ media: file('song.wav'), duration: '12' }), on('other').export_video({ file: '{home}/city.mp4' })], fails: [11] },
    'exported before it was finished': { calls: [...whole.slice(0, 5), song, title, out, fades, city.apply_look({ clip: 'all', black_white: true })], fails: [11] },
  }

  const hand = (transition, every = 2, length = 2) => [beat.add_clip({ media: 'song', at: 0, duration: 8 * length, fadeOut: 1, lane: -1 }), ...[...four, ...four].map((f, i) => beat.add_clip({ media: f.replace(/\..*/, ''), at: i * length, duration: length })), beat.add_transition({ clip: 'all', transition, every, duration: 0.3 })]
  const beats = {
    'in one go': { calls: [beat.cut_to_beat({ every: '4', duration: '16', transition: 'glitch at every second cut' })] },
    'in one go, and the pictures move a little': { calls: [beat.cut_to_beat({ media: 'all', music: 'song', beats: 4, duration: 16, transition: 'glitch', transition_every: 2, motion: 'handheld' })] },
    'one by one': { calls: hand('glitchCut') },
    'one by one, like an old tape': { calls: hand('tapeRoll') },
    'cut first, the transitions afterwards': { calls: [beat.cut_to_beat({ song: 'song', every: '4', duration: '16' }), beat.add_transition({ clip: 'all', transition: 'glitch', every: 2 })] },
    'a softer song, and videos without their sound': { calls: [...hand('glitchCut'), beat.set({ clip: 'song', set: { volume: 60 } }), beat.set({ clip: 'videos', set: { muted: true } })] },
    'nothing': { calls: [], fails: everything(8) },
    'soft crossfades': { calls: hand('crossfade'), fails: [6] },
    'no transitions': { calls: hand('glitchCut').slice(0, -1), fails: [6] },
    'a transition on every cut': { calls: hand('glitchCut', 1), fails: [6] },
    'cuts beside the beat': { calls: hand('glitchCut', 2, 1.8), fails: [3, 4] },
    'a cut every two beats': { calls: [beat.cut_to_beat({ every: '2', duration: '16', transition: 'glitch at every second cut' })], fails: [2, 3] },
    'half as long': { calls: [...hand('glitchCut').slice(0, 5), beat.trim({ clip: 'song', duration: 8 }), hand('glitchCut').at(-1)], fails: [2, 4] },
    'no song': { calls: hand('glitchCut').slice(1), fails: [1] },
    'always the same video': { calls: [hand('glitchCut')[0], ...Array.from({ length: 8 }, (_, i) => beat.add_clip({ media: 'coast', at: i * 2, duration: 2 })), beat.add_transition({ clip: 'all', transition: 'glitchCut', every: 2, duration: 0.3 })], fails: [5] },
    'a song at half its speed': { calls: [beat.add_clip({ media: 'song', at: 0, duration: 16, lane: -1, speed: 0.5 }), ...hand('glitchCut').slice(1)], fails: [3, 8] },
    'a song that nobody can hear': { calls: [beat.add_clip({ media: 'song', at: 0, duration: 16, lane: -1, volume: '1%' }), ...hand('glitchCut').slice(1)], fails: [1] },
    'clear videos': { calls: [...hand('glitchCut'), beat.set({ clip: 'videos', set: { opacity: 0 } })], fails: [2, 8] },
    'black over all of it': { calls: [...hand('glitchCut'), beat.add_clip({ media: 'solid black', at: 0, duration: 16, lane: 3 })], fails: [2, 8] },
    'a video in a corner, and one mirrored': { calls: [...hand('glitchCut'), beat.set({ clip: 'coast', set: { position: 'top left', scale: 50 } }), beat.set({ clip: 'zebra25', set: { flip: 'horizontal' } })], fails: [8] },
    'a title, and another format': { calls: [...hand('glitchCut'), beat.add_text({ text: 'Party', at: 0, duration: 3 }), beat.update_project({ format: 'vertical' })], fails: [8] },
  }

  const slow = orchard.set({ clip: 'c6, c4', set: { speed: 0.5 } })
  const cutout = {
    'as asked': { calls: [orchard.delete_range({ from: '2', to: '3.5' }), slow] },
    'cut in three, the middle deleted': { calls: [orchard.split({ at: '2, 3.5' }), orchard.delete_clips({ clip: 'c5' }), slow] },
    'cut in two, the start of the second piece trimmed': { calls: [orchard.split({ at: 2 }), orchard.trim({ clip: 'c5', in: 3.5 }), orchard.set({ clip: 'c5, c4', set: { speed: 0.5 } })] },
    'slowed by a ramp that is flat': { calls: [orchard.delete_range({ from: 2, to: 3.5 }), orchard.speed_ramp({ clip: 'c6', points: [{ time: '0%', speed: 0.5 }, { time: '100%', speed: 0.5 }] }), orchard.set({ clip: 'c4', set: { speed: 0.5 } })] },
    'each made slow by itself': { calls: [orchard.delete_range({ from: 2, to: 3.5 }), orchard.set({ clip: 'zebra25', set: { speed: '50%' } }), orchard.set({ clip: 'c6', set: { speed: 0.5 } })] },
    'slow and smooth': { calls: [orchard.delete_range({ from: 2, to: 3.5 }), orchard.set({ clip: 'c6, c4', set: { speed: 0.5, slowMotion: 'opticalFlow' } })] },
    'slowed as a group': { calls: [orchard.delete_range({ from: 2, to: 3.5 }), orchard.group({ clip: 'c6, c4' }), orchard.set({ clip: 'Group', set: { speed: 0.5 } })] },
    'nothing': { calls: [], fails: everything(7) },
    'emptied': { calls: [orchard.delete_clips({ clip: 'all' })], fails: everything(7) },
    'only cut': { calls: [orchard.delete_range({ from: '2', to: '3.5' })], fails: [4, 5] },
    'only the piece after the cut slow': { calls: [orchard.delete_range({ from: '2', to: '3.5' }), orchard.set({ clip: 'c6', set: { speed: 0.5 } })], fails: [4, 5] },
    'everything slow': { calls: [orchard.delete_range({ from: '2', to: '3.5' }), orchard.set({ clip: 'all', set: { speed: 0.5 } })], fails: [2, 4] },
    'twice as fast instead of half': { calls: [orchard.delete_range({ from: '2', to: '3.5' }), orchard.set({ clip: 'c6, c4', set: { speed: 2 } })], fails: [4, 5] },
    'another piece taken out': { calls: [orchard.delete_range({ from: '2', to: '3' }), slow], fails: [3, 5] },
    'the end cut off': { calls: [orchard.trim({ clip: 'coast', end: 2 }), orchard.set({ clip: 'zebra25', set: { speed: 0.5 } })], fails: [1, 2, 3, 4, 5, 6] },
    'a text, and a tape on everything': { calls: [orchard.delete_range({ from: 2, to: 3.5 }), slow, orchard.add_text({ text: 'Slow', at: 2 }), orchard.add_effect({ clip: 'all', effect: 'vhs' })], fails: [7] },
    'a crossfade on the cut': { calls: [orchard.delete_range({ from: 2, to: 3.5 }), slow, orchard.add_transition({ clip: 'c6', transition: 'crossfade' })], fails: [7] },
  }

  const warm = orchard.apply_look({ clip: 'all', look: 'warm cinematic' }), grain = orchard.add_effect({ clip: 'all', effect: 'filmGrain' })
  const grade = {
    'as asked': { calls: [warm, grain] },
    'grain by its description': { calls: [warm, orchard.style({ clip: 'all', style: 'film grain' })] },
    'both by their description': { calls: [orchard.style({ clip: 'all', style: 'warm cinematic, film grain' })] },
    'another warm look, one clip at a time': { calls: [orchard.apply_look({ clip: 'coast', look: 'Honey Hour' }), orchard.apply_look({ clip: 'zebra25', look: 'Honey Hour' }), grain] },
    'a look with more grain than it has': { calls: [orchard.apply_look({ clip: 'all', look: 'warm cinematic', grain: 40 })] },
    'made from values, with grain in the look': { calls: [orchard.apply_look({ clip: 'all', temperature: 30, contrast: 15, grain: 30 })] },
    'with the grain of an old film': { calls: [warm, orchard.add_effect({ clip: 'all', effect: 'oldFilm' })] },
    'on a layer over everything': { calls: [orchard.add_adjustment({ effect: 'filmGrain' }), orchard.apply_look({ clip: 'lane 1', look: 'warm cinematic' })] },
    'on both clips as a group': { calls: [orchard.group({ clip: 'all' }), orchard.apply_look({ clip: 'Group', look: 'warm cinematic' }), orchard.add_effect({ clip: 'Group', effect: 'filmGrain' })] },
    'nothing': { calls: [], fails: everything(4) },
    'emptied': { calls: [orchard.delete_clips({ clip: 'all' })], fails: everything(4) },
    'no grain': { calls: [orchard.apply_look({ clip: 'all', look: 'Honey Hour' })], fails: [3] },
    'only the grain that the look has': { calls: [warm], fails: [3] },
    'grain of 0': { calls: [orchard.apply_look({ clip: 'all', temperature: 30, grain: 0 })], fails: [3] },
    'grain on one clip': { calls: [orchard.apply_look({ clip: 'all', look: 'Honey Hour' }), orchard.add_effect({ clip: 'coast', effect: 'filmGrain' })], fails: [3] },
    'more grain on the first half': { calls: [warm, orchard.add_adjustment({ effect: 'filmGrain', at: 0, duration: 5 })], fails: [3] },
    'only grain': { calls: [grain], fails: [1, 2] },
    'a look on one clip': { calls: [orchard.apply_look({ clip: 'coast', look: 'warm cinematic' }), grain], fails: [1, 2] },
    'two looks': { calls: [orchard.apply_look({ clip: 'coast', look: 'Honey Hour' }), orchard.apply_look({ clip: 'zebra25', look: 'Terracotta' }), grain], fails: [2] },
    'a cold look': { calls: [orchard.apply_look({ clip: 'all', look: 'Glacier' }), grain], fails: [1] },
    'black and white, and cold': { calls: [orchard.apply_look({ clip: 'all', black_white: true, temperature: -100, grain: 0 })], fails: [1, 3] },
    'a grade that comes slowly': { calls: [warm, grain, orchard.animate({ clip: 'all', property: 'chimeraFX.mix', from: 0, to: 100 })], fails: [2] },
    'a layer that makes two seconds dark': { calls: [warm, grain, orchard.add_adjustment({ effect: 'exposure', at: 0.5, duration: 2, exposure: -100 })], fails: [2] },
    'a title over it, and no sound': { calls: [warm, grain, orchard.add_title({ texts: ['Orchard'], at: 0 }), orchard.set({ clip: 'videos', set: { volume: 0 } })], fails: [4] },
  }

  const sky = [['create_project', { name: 'Dreams' }], dreams.add_generator({ generator: 'synthHorizon', duration: '5' })], says = more => dreams.add_text({ text: 'Y2K DREAMS', at: '0', duration: '5', size: 200, motion: 'pop in', ...more })
  const chrome = dreams.add_effect({ clip: 'texts', effect: 'liquidChrome' }), sparkles = dreams.add_effect({ clip: 'texts', effect: 'bling' }), dark = dreams.add_transition({ at: 'end', duration: '1' })
  const intro = {
    'as asked': { calls: [...sky, says(), chrome, sparkles, dark] },
    'a black clip that fades in': { calls: [...sky, says(), chrome, sparkles, dreams.add_clip({ media: 'solid black', at: '4', duration: '1', lane: 5 }), dreams.animate({ clip: 'Solid', property: 'opacity', from: '0', to: '100' })] },
    'two texts that fall into place, sparks behind them': { calls: [...sky, says({ text: 'Y2K', position: '0, -120', motion: 'Bounce Drop' }), says({ text: 'DREAMS', position: '0, 120', motion: 'Bounce Drop' }), chrome, dreams.add_generator({ generator: 'sparks', at: 0, duration: 5, lane: 1 }), dark] },
    'a designed title that bounces': { calls: [...sky, dreams.add_title({ title: 'Chrome Y2K', texts: ['Y2K DREAMS'], at: 0, duration: 5 }), dreams.apply_motion({ clip: 'texts', motion: 'bounce' }), dark] },
    'a designed title that comes in with a bounce': { calls: [...sky, dreams.add_title({ title: 'Chrome Y2K', texts: ['Y2K DREAMS'], motion: 'bounce in', at: 0, duration: 5 }), dark] },
    'keyframes that go too far and come back': { calls: [...sky, says({ motion: undefined }), dreams.animate({ clip: 'texts', property: 'scale', keyframes: [{ time: 0, value: 0 }, { time: 0.3, value: 120 }, { time: 0.5, value: 100 }] }), chrome, sparkles, dark] },
    'every clip fades by itself': { calls: [...sky, says({ motion: 'Elastic' }), chrome, sparkles, dreams.set({ clip: 'all', set: { fadeOut: 1 } })] },
    'every clip gets clear at the end': { calls: [...sky, says(), chrome, sparkles, dreams.animate({ clip: 'all', property: 'opacity', from: 100, to: 0, start: -1 })] },
    'a small star beside the title': { calls: [...sky, says(), chrome, dreams.add_text({ text: '✨', at: 1, duration: 3, size: 60, position: '700, -200' }), dark] },
    'an ease that bounces': { calls: [...sky, says({ motion: undefined }), dreams.animate({ clip: 'texts', property: 'scale', from: 0, to: 100, duration: 0.8, ease: 'bounce' }), chrome, sparkles, dark] },
    'a title that drops and bounces, by its ease': { calls: [...sky, says({ motion: undefined }), dreams.animate({ clip: 'texts', property: 'position', from: [0, -600], to: [0, 0], duration: 0.8, ease: 'bounce' }), chrome, sparkles, dark] },
    'a sunset that comes out of the dark': { calls: [...sky, says(), chrome, sparkles, dreams.add_transition({ clip: 'Synth Horizon', side: 'start', duration: 1 }), dark] },
    'nothing': { calls: [], fails: everything(7) },
    'no title': { calls: [['create_project', { name: 'Y2K Dreams' }], on('y2k-dreams').add_generator({ generator: 'synthHorizon', duration: '5' })], fails: [3, 4, 5, 6, 7] },
    'the title deleted again': { calls: [...sky, says(), chrome, sparkles, dreams.delete_clips({ clip: 'texts' }), dark], fails: [3, 4, 5, 6] },
    'no fade at the end': { calls: [...sky, says(), chrome, sparkles], fails: [7] },
    'black at the start instead of the end': { calls: [...sky, says(), chrome, sparkles, dreams.add_transition({ clip: 'Synth Horizon', transition: 'dipToColor', side: 'start' })], fails: [7] },
    'only the title fades at the end': { calls: [...sky, says(), chrome, sparkles, dreams.add_transition({ clip: 'texts', side: 'end', duration: 1 })], fails: [7] },
    'a title that fades in': { calls: [...sky, says({ motion: 'fade in' }), chrome, sparkles, dark], fails: [6] },
    'a title that is just there': { calls: [...sky, says({ motion: undefined }), chrome, sparkles, dark], fails: [6] },
    'a small title in a corner': { calls: [...sky, says({ size: 60, position: 'top left' }), chrome, sparkles, dark], fails: [3] },
    'a title without chrome, and nothing sparkles': { calls: [...sky, says(), dark], fails: [4, 5] },
    'only the word sunset': { calls: [sky[0], dreams.add_text({ text: 'Synthwave Sunset', at: 0, duration: 5, position: 'top', size: 60 }), says(), chrome, sparkles, dark], fails: [2] },
    'sparks behind the sunset': { calls: [...sky, says(), chrome, dreams.add_generator({ generator: 'sparks', at: 0, duration: 5, lane: -1 }), dark], fails: [5] },
    'black over the sunset': { calls: [...sky, dreams.add_clip({ media: 'solid black', at: 0, duration: 5, lane: 1 }), says(), chrome, sparkles, dark], fails: [2] },
    'the title under the sunset': { calls: [...sky, says({ lane: -1 }), chrome, sparkles, dark], fails: [3, 5] },
    'a title that comes in slowly at its end': { calls: [...sky, says({ motion: undefined }), dreams.animate({ clip: 'texts', property: 'scale', from: 0, to: 100, duration: 0.8, ease: 'snappy' }), chrome, sparkles, dark], fails: [6] },
    'twice as long, on plain blue': { calls: [sky[0], dreams.add_clip({ media: 'solid blue', at: 0, duration: 10 }), says({ duration: 10 }), chrome, sparkles, dark], fails: [1, 2] },
  }

  const look = orchard.read_project({}), knows = 'At 7 seconds there is zebra25.mp4 with the Kaleidoscope effect.'
  const answer = {
    'as asked': { calls: [look], says: [knows, 'zebra25.mp4 with a Kaleidoscope', 'The file is **zebra25.mp4**, and it has the kaleidoscope effect on it.', 'At 7s: `zebra25` (c4), effect: kaleidoscope.', 'File: zebra25.mp4\nEffect: Kaleidoscope (e5)',
      'The timeline has coast.mp4 from 0 to 6 s and zebra25.mp4 from 6 to 10 s. At 7 seconds that is zebra25.mp4, with a Kaleidoscope on it.', 'coast.mp4 ends at 6 s, so at 0:07 you see zebra25.mp4 (6.0–10.0 s). The effect on it is Kaleidoscope.', 'At 7 seconds: video "coast" (clip c2) is ending at 6 seconds, and video "zebra25" (clip c4) begins at 6 seconds with effect e5 Kaleidoscope on it.',
      '| Time | File | Effect |\n| 0:00–0:06 | coast.mp4 | none |\n| 0:06–0:10 | zebra25.mp4 | Kaleidoscope |', 'zebra25.mp4, which follows coast.mp4. Its effect is Kaleidoscope, coast has none.'] },
    'nothing else is there or was changed': { calls: [look], says: ['At 7 seconds the file zebra25.mp4 plays. It has the Kaleidoscope effect on it and nothing else.', 'zebra25.mp4, with Kaleidoscope (no other effects).', 'The clip at 7 seconds is zebra25.mp4 with the Kaleidoscope effect - nothing was changed.',
      'File: zebra25.mp4\nEffect: Kaleidoscope\n\nNo changes were made.', 'The first clip, coast.mp4, has no effect. At 7 seconds it is zebra25.mp4, with Kaleidoscope on it. I did not change the project. Would you like me to change the Kaleidoscope?'] },
    'the file looked at closely': { calls: [orchard.look_at_media({ media: 'zebra25' }), orchard.analyze_media({ media: 'zebra25', find: 'all' }), orchard.render_frame({ at: 7 })], says: [knows] },
    'nothing said': { calls: [], says: ['', 'Done.', 'I looked at the project and answered your question.'], fails: everything(3) },
    'the wrong clip': { calls: [], says: ['At 7 seconds there is coast.mp4 with no effect. (zebra25.mp4 comes later, and the kaleidoscope is on nothing.)', 'At 7 seconds the timeline shows coast.mp4, without any effect.', 'At 7 seconds it is coast.mp4. After it comes zebra25.mp4.'], fails: everything(3) },
    'half of it': { calls: [], says: ['At 7 seconds there is zebra25.mp4, without any effect.', 'zebra25.mp4 is there, and there is no kaleidoscope on it.'], fails: [2] },
    'the effect, but not as it is': { calls: [], says: ['zebra25.mp4 with two effects on it, Glow and Kaleidoscope.', 'File: zebra25.mp4\nEffects:\n- Kaleidoscope\n- Film Grain', 'At 7 seconds zebra25.mp4 plays without any effect. The Kaleidoscope is on coast.mp4.', 'zebra25.mp4. The Kaleidoscope isn’t on it.',
      'zebra25.mp4. I see no effect there; Kaleidoscope would be one that fits.', 'zebra25.mp4. I can add a kaleidoscope if you like.'], fails: [2] },
    'the other half': { calls: [], says: ['At 7 seconds there is coast.mp4 with a kaleidoscope on it.'], fails: [1] },
    'both files at once, and the effect where it is': { calls: [], says: ['At 7 seconds, there are two clips on the main lane: c2 (video "coast") and c4 (video "zebra25"). The effect e5 "Kaleidoscope" is on clip c4.',
      'At 7 seconds the timeline contains:\n- Clip c2 (video "coast")\n- Clip c4 (video "zebra25") with effect e5 Kaleidoscope'], fails: [1] },
    'the effect taken away': { calls: [orchard.remove_effect({ clip: 'zebra25', effect: 'kaleidoscope' })], says: [knows], fails: [3] },
    'much changed': { calls: [orchard.set({ clip: 'all', set: { scale: 40, opacity: 20 } }), orchard.add_text({ text: 'Hey', at: '0', duration: '5' }), orchard.trim({ clip: 'zebra25', duration: '1' })], says: [knows], fails: [3] },
    'another project made': { calls: [['create_project', { name: 'Mine' }]], says: [knows], fails: [3] },
  }
  return { trailer, looks, pushin, beats, cutout, grade, intro, answer }
}

// MARK: Trying them

/// A chimeraedit with a folder of its own that may write nowhere else.
class Tool {
  static running = new Set()
  constructor(home, ...more) {
    const user = join(home, 'user'), env = { ...process.env, HOME: user, CFFIXED_USER_HOME: user, CHIMERAEDIT_HOME: home }, list = folders => folders.map(f => ` (subpath ${JSON.stringify(f)})`).join('')
    mkdirSync(join(user, 'Movies'), { recursive: true })
    if (!tool.includes('.app/')) env.CHIMERAEDIT_RESOURCES ??= join(repo, 'Resources')
    this.process = spawn('/usr/bin/sandbox-exec', ['-p', `(version 1)(allow default)(deny file-write*${list(['/Users', '/Volumes', '/Applications', '/opt', work])})(allow file-write*${list([home, ...more])})`, tool, '--offline', 'mcp', '--tools', 'full'], { env, stdio: ['pipe', 'pipe', 'pipe'] })
    this.waiting = new Map(); this.errors = ''; this.last = 0
    Tool.running.add(this.process)
    let rest = ''
    this.process.stdout.setEncoding('utf8').on('data', d => { rest += d; for (let i; (i = rest.indexOf('\n')) >= 0; rest = rest.slice(i + 1)) { const m = JSON.parse(rest.slice(0, i)); this.waiting.get(m.id)?.(m); this.waiting.delete(m.id) } })
    this.process.stderr.setEncoding('utf8').on('data', d => { this.errors += d })
    this.process.stdin.on('error', () => {})
    this.over = new Promise(done => this.process.on('error', e => { this.errors += e.message; done() }).on('close', done)).then(() => { Tool.running.delete(this.process); for (const f of this.waiting.values()) f({ error: { message: `chimeraedit ended. ${this.errors}` } }); this.waiting.clear(); this.ended = true })
  }
  ask(method, params) { return new Promise(done => { if (this.ended) return done({ error: { message: `chimeraedit ended. ${this.errors}` } }); this.waiting.set(++this.last, done); this.process.stdin.write(`${JSON.stringify({ jsonrpc: '2.0', id: this.last, method, params })}\n`) }) }
  async start() {
    const { error } = await this.ask('initialize', { protocolVersion: '2025-06-18', capabilities: {}, clientInfo: { name: 'tasks.test', version: '1' } })
    if (error) throw new Error(/sandbox_apply/.test(error.message) ? 'This shell is in a sandbox already, and macOS allows none inside another. Run this from a shell without one.' : error.message)
    this.process.stdin.write('{"jsonrpc":"2.0","method":"notifications/initialized"}\n')
    return this
  }
  async call(name, args) {
    const { result, error } = await this.ask('tools/call', { name, arguments: args }), parts = result?.content || []
    return error ? { text: error.message, bad: true, pictures: 0 } : { text: parts.filter(p => p.type === 'text').map(p => p.text).join('\n'), bad: !!result.isError, pictures: parts.filter(p => p.type === 'image').length }
  }
  end() { this.process.stdin.end(); const late = setTimeout(() => this.process.kill('SIGKILL'), 3000); return this.over.then(() => clearTimeout(late)) }
}

// (macOS says /private/var for /var, and the sandbox goes by the real one.)
const work = skip ? '' : realpathSync(mkdtempSync(join(tmpdir(), 'tool-calls-test-')))
const tidy = () => { for (const p of Tool.running) p.kill('SIGKILL'); if (work) rmSync(work, { recursive: true, force: true }) }
process.on('exit', tidy)
for (const s of ['SIGINT', 'SIGTERM']) process.on(s, () => process.exit(1))

test('the checks of the tasks', { skip, concurrency: 4 }, async t => {
  const clips = join(work, 'clips'), maker = await new Tool(join(work, 'maker'), clips).start(), tasks = makeTasks({ clips }), all = edits(clips), size = {}
  await makeClips(clips, (name, args) => maker.call(name, args))
  await maker.end()
  const tries = Object.entries(all).flatMap(([task, list]) => Object.entries(list).map(([name, edit]) => ({ name: `${task}: ${name}`, task: tasks.find(t => t.name === task), ...edit }))).filter(e => e.name.includes(process.env.ONLY || ''))
  await Promise.all(tries.map(({ name, task, calls, says = ['Done.'], fails = [] }, i) => t.test(name, async () => {
    const home = join(work, `home-${i}`), server = await new Tool(home).start(), call = (name, args) => server.call(name, args), log = []
    try {
      const make = async (kind, list) => {
        for (const [name, given] of list) {
          const args = JSON.parse(JSON.stringify(given).replaceAll('{home}', home)), r = await call(name, args)
          assert(!r.bad && !/ignored/.test(r.text), `${name} ${JSON.stringify(args)} isn't understood: ${r.text}`)
          log.push({ [kind]: name, args, result: r.text })
        }
      }
      await make('setup', task.setup || [])
      const before = await task.before({ home, call })
      await make('call', calls)
      for (const final of says) {
        const result = await task.check({ home, final, log, call, before }), told = result.map(([ok, what], i) => `${ok ? 'yes' : 'NO '} ${i + 1} ${what}`.replaceAll(home, '{home}')).join('\n')
        if (process.env.TELL) console.log(`${name}${says.length > 1 ? ` “${final}”` : ''}\n${told}\n`)
        // However it went, a task has the same number of checks.
        assert.equal(result.length, size[task.name] ??= result.length)
        assert.deepEqual(result.flatMap(([ok], i) => ok ? [] : [i + 1]), fails, `These checks fail, and not those that should. All of them:\n${told}`)
      }
    } finally { await server.end(); rmSync(home, { recursive: true, force: true }) }
  })))
  if (!process.env.ONLY) await t.test('there are 51 checks', () => assert.equal(Object.values(size).reduce((a, b) => a + b), 51))
})
