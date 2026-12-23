// What changes.mjs tells of two states of a project, and what it lets through because it comes to the same video.
//
//   node --test scripts/tool-calls/changes.test.mjs

import assert from 'node:assert/strict'
import test from 'node:test'
import { changes } from './changes.mjs'

/// Six seconds of coast and four of plain color, with a text and a song. `edit` gets the clips by name, the list of them, and the project.
const project = (edit = () => {}) => {
  const [coast, blue, hello, song] = [
    { id: 'c1', kind: 'video', name: 'coast', media: 'm1', lane: 0, start: 0, duration: 6 }, { id: 'c2', kind: 'solid', name: 'Blue', lane: 0, start: 6, duration: 4, props: { color: '#0000FF' }, effects: [{ id: 'e1', type: 'glow', params: { amount: 37 } }] },
    { id: 'c3', kind: 'text', name: 'Hello', lane: 1, start: 1, duration: 3, props: { text: 'Hello' } }, { id: 'c4', kind: 'audio', name: 'song', media: 'm2', lane: -1, start: 0, duration: 10 },
  ]
  const clips = [coast, blue, hello, song], p = { id: 'trip', name: 'Trip', main: 'main', media: [{ id: 'm1', name: 'coast', path: '/films/coast.mp4', width: 1920, height: 1080 }, { id: 'm2', name: 'song', width: 0 }], comps: [{ id: 'main', width: 1920, height: 1080, fps: 30, clips }] }
  edit({ coast, blue, hello, song }, clips, p)
  return p
}
const told = (edit, options) => changes([project()], [project(edit)], options)
const away = (clips, c) => clips.splice(clips.indexOf(c), 1), grow = { value: 100, keys: [{ t: 0, v: 100 }, { t: 6, v: 120 }] }
/// The text in a group of its own, with something done to the group.
const grouped = more => ({ hello }, clips, p) => { away(clips, hello); p.comps.push({ id: 'g', clips: [{ ...hello, start: 0, lane: 0 }] }); clips.push({ id: 'c5', kind: 'comp', comp: 'g', name: 'Group', lane: 1, start: 1, duration: 3, ...more }) }
/// Seconds 2 to 3.5 taken out, and of the song too if it is `cut`.
const shorter = cut => ({ coast, blue, song }, clips) => { coast.duration = 2; clips.push({ ...coast, id: 'c5', start: 2, in: 3.5, duration: 2.5 }); blue.start = 4.5; if (cut) { song.duration = 2; clips.push({ ...song, id: 'c6', start: 2, in: 3.5, duration: 6.5 }) } }

test('what comes to the same video is no change', () => {
  const same = {
    'nothing': () => {},
    'cut in two, and both parts stay': ({ coast }, clips) => { coast.duration = 2; clips.push({ ...coast, id: 'c5', start: 2, in: 2, duration: 4 }) },
    'another lane, with nothing between': ({ hello }) => { hello.lane = 5 },
    'as loud and as large as before, but written down': ({ coast }) => { coast.props = { volume: 100, scale: [100, 100], position: [0, 0] } },
    'an effect that is off, or that nobody sees': ({ coast }) => { coast.effects = [{ type: 'vhs', enabled: false }, { type: 'vhs', params: { mix: 0 } }] },
    'in a group': grouped(),
    'a clip that is switched off': ({ hello }, clips) => { clips.push({ ...hello, id: 'c5', enabled: false }) },
    'locked, colored and with a note': ({ coast }) => { Object.assign(coast, { locked: true, color: 'mint', notes: 'the best one' }) },
    'what is empty or off': ({ coast }) => { Object.assign(coast, { masks: [], muted: false }) },
    'a file that was taken into the project': (_, clips, p) => { p.media[0].path = 'asset:coast.mp4' },
  }
  for (const [name, edit] of Object.entries(same)) assert.deepEqual(told(edit), [], name)
})

test('everything else is told', () => {
  const other = [
    [({ blue }, clips) => away(clips, blue), '“Blue” is gone (6–10 s)'],
    [({ hello }, clips) => clips.push({ ...hello, id: 'c5', lane: 2 }), '“Hello (2)” was added (1–4 s)'],
    [({ hello }) => { hello.props.text = 'Goodbye' }, '“Goodbye” was added (1–4 s)', '“Hello” is gone (1–4 s)'],
    [({ coast }) => { coast.props = { opacity: 0 } }, '“coast”: opacity 0 (0–6 s)'],
    [({ coast }) => { coast.props = { scale: grow } }, '“coast”: scale 100→120 (0.3–6 s)'],
    [({ song }) => { song.muted = true }, '“song”: muted true (0–10 s)'],
    [({ coast }) => { coast.in = 1 }, '“coast” plays another part of its file (0–6 s)'],
    [({ coast }) => { coast.reversed = true }, '“coast” plays another part of its file (0–6 s)'],
    [({ blue }) => { blue.effects[0].params.amount = 50 }, '“Blue”: effect glow amount 50 (6–10 s)'],
    [({ blue }) => { blue.effects = [] }, '“Blue”: effect glow amount 37 is gone (6–10 s)'],
    [({ blue }) => { blue.effects.push({ type: 'vhs', params: { mix: { value: 0, keys: [{ t: 0, v: 0 }, { t: 2, v: 100 }, { t: 4, v: 0 }] } } }) }, '“Blue”: effect vhs mix 0→100→0 (6.2–9.8 s)'],
    [(_, clips) => clips.push({ id: 'c5', kind: 'adjustment', lane: 4, start: 5, duration: 2, effects: [{ type: 'vhs' }] }), '“coast”: effect vhs as usual (5–6 s)', '“Blue”: effect vhs as usual (6–7 s)'],
    [({ coast }, clips) => { coast.parent = 'c5'; clips.push({ id: 'c5', kind: 'null', lane: 4, start: 0, duration: 6, props: { rotation: 45 } }) }, '“coast”: rotation 45 (0–6 s)'],
    [grouped({ props: { opacity: 30 } }), '“Hello”: opacity 30 (1–4 s)'],
    [({ blue }) => { blue.transitionIn = { type: 'wipe', duration: 1 } }, '“Blue”: transitionIn wipe 1 s (6–10 s)'],
    [({ hello }) => { hello.lane = -2 }, 'from the bottom to the top there are now “Hello” and “coast” (1–4 s)'],
    [(_, clips, p) => { p.comps[0].lanes = { '-1': { muted: true } } }, '“song”: muted true (0–10 s)'],
    [({ blue, song }) => { blue.enabled = song.enabled = false }, '“Blue” is gone (6–10 s)', '“song” is gone (0–10 s)'],
    [(_, clips) => clips.push({ id: 'c5', kind: 'adjustment', lane: 4, start: 9, duration: 6 }), 'it is 15 s long'],
    [(_, clips, p) => { p.comps[0].width = 1080 }, 'its width is 1080 and was 1920'],
    [(_, clips, p) => { p.media.push({ id: 'm3', name: 'zebra' }) }, 'the file “zebra” was added'],
    [(_, clips, p) => { p.media[0].path = '/films/hills.mp4' }, 'the file “coast” is another one'],
    [({ coast }) => { coast.props = { scale: { value: [-100, 100] } } }, '“coast”: mirrored true (0–6 s)'],
    [({ coast }) => { coast.masks = [{ shape: 'ellipse' }] }, '“coast”: masks [{"shape":"ellipse"}] (0–6 s)'],
  ]
  for (const [edit, ...expected] of other) assert.deepEqual(told(edit).sort(), expected.sort(), String(edit))
  // A place in the frame is two numbers, and a drawn line has as many points as somebody made.
  const placed = (...x) => [project(({ hello }) => { hello.props.position = x })]
  assert.deepEqual(changes(placed(0, 180), placed(0, 180)), [])
  assert.deepEqual(changes(placed(0, 180), placed(0, -180)), ['“Hello”: position [0,-180] (1–4 s)'])
  assert.deepEqual(changes(placed(0, 180), placed(0, 180, 90)), ['“Hello”: position [0,180,90] (1–4 s)'])
  assert.deepEqual(changes([project()], [project(), { ...project(), id: 'mine', name: 'Mine' }]), ['there is another project, “Mine”'])
  assert.deepEqual(changes([project()], []), ['the project “Trip” is gone'])
})

test('what was to change isn’t told, and all the rest is', () => {
  const free = { coast: /^scale$/ }
  assert.deepEqual(told(({ coast }) => { coast.props = { scale: grow } }, { free }), [])
  assert.deepEqual(told(({ coast }) => { coast.props = { scale: grow, opacity: 50 } }, { free }), ['“coast”: opacity 50 (0–6 s)'])
  assert.deepEqual(told(({ hello }) => { hello.props = { text: 'Glow', size: 600 } }, { free: { Hello: /^gone$/, Glow: /^new$/ } }), ['“Glow”: size 600 (1–4 s)'])
  assert.deepEqual(told(({ song }, clips) => away(clips, song), { leave: c => c.name === 'song' }), [])
  // Clips that are switched off take their time as before. As if they had been deleted, that is black at the end.
  assert.deepEqual(changes([project(({ blue, song }, clips) => { away(clips, blue); away(clips, song) })], [project(({ blue, song }) => { blue.enabled = song.enabled = false })]), ['it is 10 s long'])
})

test('a piece that is taken out, and what lies beside it', () => {
  // The text and the song can go along with the pictures or stay where they are.
  const when = t => t < 2 ? t : [t + 1.5, t]
  for (const cut of [true, false]) assert.deepEqual(told(shorter(cut), { when }), [])
  assert.deepEqual(told((all, clips) => { shorter(true)(all, clips); away(clips, all.hello) }, { when }), ['“Hello” is gone (1–2.5 s)'])
  assert.deepEqual(told((all, clips) => { shorter(true)(all, clips); all.blue.start = 6 }, { when }), ['“Blue” is gone (4.5–6 s)', '“Blue” was added (8.5–10 s)'])
  // null: it doesn't matter what is there.
  assert.deepEqual(told(({ blue }) => { blue.start = 5.5 }, { when: t => t < 5 ? t : t > 7 && t < 9 ? t : null }), [])
})
