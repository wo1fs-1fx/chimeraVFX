// Editing jobs as a person would ask for them, and how to tell whether they were done.
//
// A task has a name, a prompt, `setup` (calls that are made before the model starts) and `check`. A check gets {home, final, log, call, before}: the
// folder with the projects, the model's last words, everything it did, a way to call tools itself, and what the task's own `before` gave when the setup was
// done: here all projects as they were. It answers with a list of [whether it is so, what was found]. “{home}” is that folder in a prompt, too.
//
// What the tools or the model say about their work proves nothing. So the checks read the project file where one thing can be written in one way
// only, and look at the pictures and listen to the sound where there are many ways: a fade can be made with keyframes, a movement, a transition
// or a black clip on top, but it always gets dark. For that, copies of the project are exported, small and with some clips swapped: the videos
// painted in plain colors show where two of them are mixed and where the frame has bars, a title all alone shows whether it moves. And what is asked for
// has to be seen: the video without it is another one. All that wasn't asked for has to be as it was: changes.mjs compares it.
//
// tasks.test.mjs makes right and wrong edits for every task and expects the verdict. Whoever changes a check here adds the edit that made it necessary there.

import { existsSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { basename, join } from 'node:path'
import { inflateSync } from 'node:zlib'
import { changes, main, projects } from './changes.mjs'

export const system = 'You are a video editing agent. You edit with the chimeraedit tools. Work until the job is finished, check your work, then say briefly what you did.'

// MARK: Reading projects

/// In place of a project that isn't there, so that there is always something to read.
const nothing = { name: '', comps: [{ clips: [] }], media: [], log: [] }
/// The clips of the video, without those that are switched off.
const clipsOf = p => main(p).clips.filter(c => c.enabled !== false)
/// The project that was worked on: models sometimes make a second one and leave it empty.
const fullest = home => ungrouped(projects(home).sort((a, b) => clipsOf(b).length - clipsOf(a).length)[0] || nothing)
const named = (home, id) => ungrouped(projects(home).find(p => p.id === id) || nothing)
/// A project with its groups of videos taken apart. What is done to a group is done to each clip in it: slowing it down, or giving it a look, is as good.
function ungrouped(p) {
  const apart = g => {
    const parts = inside(p, g).filter(c => c.enabled !== false), pace = g.speed ?? 1, from = g.in || 0, to = from + g.duration * pace
    if (!parts.length || parts.some(c => c.kind !== 'video')) return [g]
    return parts.filter(c => c.start < to && end(c) > from).map(c => {
      const a = Math.max(c.start, from), b = Math.min(end(c), to), speed = c.speed ?? 1
      return {
        ...c, id: `${g.id}-${c.id}`, lane: (g.lane || 0) + (c.lane || 0), start: g.start + (a - from) / pace, duration: (b - a) / pace, in: (c.in || 0) + (a - c.start) * speed, speed: speed * pace,
        props: { ...g.props, ...c.props }, effects: [...c.effects || [], ...g.effects || []], transitionIn: a > from ? c.transitionIn : g.transitionIn, transitionOut: b < to ? c.transitionOut : g.transitionOut,
      }
    })
  }
  return { ...p, comps: p.comps.map(c => c === main(p) ? { ...c, clips: c.clips.flatMap(apart) } : c) }
}

const end = c => c.start + c.duration
const first = clips => Math.min(...clips.map(c => c.start)), last = clips => Math.max(0, ...clips.map(end))
/// The videos of the project in the order in which they show.
const shots = p => clipsOf(p).filter(c => c.kind === 'video' && (c.lane || 0) >= 0).sort((a, b) => a.start - b.start)
const noGaps = clips => clips.every((c, i) => i === 0 || near(c.start, end(clips[i - 1]), 0.001))
/// The name of the file a clip plays, without its ending.
const source = (p, c) => basename(p.media.find(m => m.id === c.media)?.path.replace(/^asset:/, '') || '').replace(/\.\w+$/, '')
/// A setting's number. Of one with keyframes it is the last one.
const number = x => { const v = x?.keys ? x.keys.at(-1)?.v : x?.value ?? x; return Array.isArray(v) ? v[0] : v }
const inside = (p, c) => c.kind === 'comp' ? p.comps.find(k => k.id === c.comp)?.clips || [] : []
/// The effects that work on a clip: its own, those of adjustment clips that lie over all of it, and what is on the parts of a composition.
const effects = (p, c) => [c, ...inside(p, c), ...clipsOf(p).filter(a => a.kind === 'adjustment' && a.lane > (c.lane || 0) && a.start < c.start + 0.1 && end(a) > end(c) - 0.1)]
  .flatMap(k => k.effects || []).filter(e => e.enabled !== false && (number(e.params?.mix) ?? 100) > 10)
const near = (a, b, by = 0.05) => Math.abs(a - b) <= by
const text = x => JSON.stringify(x ?? null)
/// A number, or several, for reading: “2, 3.57”.
const say = (...n) => n.flat().map(x => Number.isFinite(x) ? String(Math.round(x * 100) / 100) : '?').join(', ') || 'nothing'
const list = (x, none = 'nothing') => x.join(', ') || none

/// The title that says these words: a text, a composition, or several clips that belong together and so have the same link.
function title(p, ...words) {
  const c = clipsOf(p), says = k => (k.kind === 'comp' ? inside(p, k).map(says).join(' ') : k.kind === 'text' ? text(k.props?.text) : '').toUpperCase(), texts = c.filter(says), some = texts.filter(k => words.some(w => says(k).includes(w)))
  const clips = [...some.map(k => k.link ? c.filter(o => o.link === k.link) : [k]), some].find(g => words.every(w => g.some(k => says(k).includes(w)))) || []
  return { clips, start: clips.length ? first(clips) : NaN, end: clips.length ? last(clips) : NaN, found: clips.length ? `the title “${words.join(' ')}”` : `no title says “${words.join(' ')}”, there is ${list(texts.map(says))}` }
}

// MARK: Looking at what comes out

let copies = 0
/// Exports a copy of a project in which `change` made other clips of its clips and `frame` says what else is different, and gives `read` what came
/// out. When nothing did, it is `none`.
async function exported(x, p, { change = c => [c], frame, ...options }, read, none) {
  const id = `copy-${++copies}`, file = join(x.home, 'Projects', `${id}.json`), out = join(x.home, options.format === 'png' ? id : `${id}.${options.format}`), whole = main(p)
  const media = p.media.map(m => ({ ...m, path: m.path.replace(/^asset:/, join(x.home, 'Projects', `${p.id}.assets`, '/')) }))
  const comps = p.comps.map(c => c === whole ? { ...c, ...frame, clips: c.clips.flatMap(change) } : c)
  const length = last(comps[p.comps.indexOf(whole)].clips)
  if (!length) return none
  try {
    writeFileSync(file, JSON.stringify({ ...p, id, name: id, media, comps }))
    // (A minute is enough to see what was done, should somebody have made hours.)
    const { text, bad } = await x.call('export_video', { project: id, file: out, wait: 120, ...options, to: Math.min(options.to ?? 60, length) })
    if (bad || !text.startsWith('Exported')) throw new Error(text)
    return read(out)
  } catch (e) { x.trouble = `looking at it went wrong: ${e.message}`; return none } finally { for (const f of [file, out]) rmSync(f, { recursive: true, force: true }) }
}

/// The pictures of a video, a tenth as wide and high: [{t, width, height, rgb}]. All of them, or `fps` of each second.
export const film = (x, p, options = {}) => exported(x, p, { format: 'png', size: '10%', ...options }, folder => readdirSync(folder).sort().map((f, i) => ({ t: (options.from || 0) + i / (options.fps || main(p).fps), ...picture(join(folder, f)) })), [])
/// How loud a video is: level(from, to), where 1 is as loud as it gets.
const sound = (x, p, change) => exported(x, p, { format: 'wav', change }, loudness, () => 0)

/// A PNG as numbers: three for each pixel, from 0 to 255.
function picture(file) {
  const b = readFileSync(file), width = b.readUInt32BE(16), height = b.readUInt32BE(20), n = b[25] === 6 ? 4 : 3, row = width * n, parts = []
  for (let i = 8; i < b.length; i += 12 + b.readUInt32BE(i)) if (b.toString('latin1', i + 4, i + 8) === 'IDAT') parts.push(b.subarray(i + 8, i + 8 + b.readUInt32BE(i)))
  const data = inflateSync(Buffer.concat(parts)), all = Buffer.alloc(row * height), rgb = Buffer.alloc(width * height * 3)
  // Every byte is written as its difference to what is left of it, above it, or between them.
  for (let y = 0, i = 0; y < height; y++) for (let x = 0, kind = data[y * (row + 1)]; x < row; x++, i++) {
    const a = x < n ? 0 : all[i - n], u = y ? all[i - row] : 0, c = x < n || !y ? 0 : all[i - row - n], pa = Math.abs(u - c), pu = Math.abs(a - c), pc = Math.abs(a + u - 2 * c)
    all[i] = data[y + 1 + i] + [0, a, u, (a + u) >> 1, pa <= pu && pa <= pc ? a : pu <= pc ? u : c][kind]
  }
  for (let i = 0; i < width * height; i++) all.copy(rgb, i * 3, i * n, i * n + 3)
  return { width, height, rgb }
}

function loudness(file) {
  const b = readFileSync(file), part = name => { let i = 12; while (b.toString('latin1', i, i + 4) !== name) i += 8 + b.readUInt32LE(i + 4); return i + 8 }
  const form = part('fmt '), data = part('data'), rate = b.readUInt32LE(form + 4), step = b.readUInt16LE(form + 12), bytes = b.readUInt16LE(form + 14) / 8
  return (from, to) => {
    let sum = 0, n = 0
    for (let i = data + Math.max(0, Math.round(from * rate)) * step; i < data + to * rate * step && i + step <= b.length; i += step, n++) sum += (b.readIntLE(i, bytes) / 2 ** (bytes * 8 - 1)) ** 2
    return n ? Math.sqrt(sum / n) : 0
  }
}

const at = (frames, t) => frames.reduce((a, b) => Math.abs(b.t - t) < Math.abs(a.t - t) ? b : a, frames[0])
/// Whether all pixels are so, or those in the middle, up to `part` of the height and the width away from it.
export const everyPixel = ({ width, height, rgb }, is, part = 1) => {
  for (let y = Math.floor(height * Math.max(0, 0.5 - part)); y < height * Math.min(1, 0.5 + part); y++) for (let x = Math.floor(width * Math.max(0, 0.5 - part)); x < width * Math.min(1, 0.5 + part); x++) { const i = (y * width + x) * 3; if (!is(rgb[i], rgb[i + 1], rgb[i + 2])) return false }
  return true
}
/// Where there is something on the gray: how wide and high it is and where its middle is, in % of the frame. What is blurred or faint counts from halfway on.
function box({ width, height, rgb }) {
  const most = contrast({ rgb })
  let [l, r, t, b] = [width, 0, height, 0]
  for (let y = 0, i = 1; y < height; y++) for (let x = 0; x < width; x++, i += 3) if (Math.abs(rgb[i] - 128) > most / 2) { l = Math.min(l, x); r = Math.max(r, x + 1); t = Math.min(t, y); b = Math.max(b, y + 1) }
  return most > 20 && r ? { wide: (r - l) / width * 100, high: (b - t) / height * 100, x: (l + r) / width * 50, y: (t + b) / height * 50 } : null
}
const average = (f, k = 0, by = 1) => { let s = 0, n = 0; for (let i = k; i < f.rgb.length; i += by, n++) s += f.rgb[i]; return s / n }
const unlike = (f, g) => { let s = 0; for (let i = 0; i < f.rgb.length; i++) s += Math.abs(f.rgb[i] - g.rgb[i]); return s / f.rgb.length }
/// Behind texts that are looked at on their own.
const gray = { background: '#808080' }
/// How far the pixel that sticks out most is from that gray.
const contrast = f => f.rgb.reduce((m, v) => Math.max(m, Math.abs(v - 128)), 0)

/// A plain surface in place of a video, with everything that was done to it.
const plain = (c, color, effects = []) => ({ ...c, kind: 'solid', effects, props: { ...c.props, color } })
/// The video itself in one plain color. It has the shape it had, and what fills its bars stays.
const painted = (c, color) => ({ ...c, effects: [{ id: 'paint', type: 'gradientMap', params: Object.fromEntries([1, 2, 3, 4, 5].map(i => [`color${i}`, color])) }, ...(c.effects || []).filter(e => e.type === 'fillBars')] })

/// Where one video goes over into the next. In turn they become red and blue: in a crossfade every pixel in the middle of the picture is some of both and
/// as bright as before. In wipes and glitches some are still the one and some the other already, and a dip or a flash is darker or brighter. (They have to
/// keep their shape: what fills an upright frame is much wider than it, and can lie far to one side.)
async function crossfades(x, p, fps) {
  const l = shots(p), fades = []
  for (const f of await film(x, p, { fps, change: c => l.includes(c) ? [painted(c, l.indexOf(c) % 2 ? '#0000FF' : '#FF0000')] : [] })) {
    if (!everyPixel(f, (r, g, b) => r > 2 && b > 2 && g < 12 && near(r + b, 255, 12), 0.1)) continue
    if (fades.length && f.t - fades.at(-1).to < 1.5 / fps) fades.at(-1).to = f.t; else fades.push({ from: f.t, to: f.t })
  }
  return fades
}

/// When these clips can be seen: the picture is another one without them. (A clip can be clear, or small, or lie under another one.) `much` is by how much,
/// and `without` can leave something of a clip, as when only an effect is meant.
async function seen(x, p, clips, { much = 0.2, without = () => [], ...options }) {
  if (!clips.length) return []
  const [all, rest] = [await film(x, p, options), await film(x, p, { ...options, change: c => clips.includes(c) ? without(c) : [c] })]
  return all.filter((f, i) => (rest[i] ? unlike(f, rest[i]) : average(f)) > much).map(f => f.t)
}

/// Those of them that can't be seen in the middle of their time.
async function hidden(x, p, clips) {
  const shown = await seen(x, p, clips, { fps: 4 })
  return clips.filter(c => !shown.some(t => near(t, c.start + c.duration / 2, 0.2)))
}

/// A song that is softer than this, a twentieth of how loud it was recorded, can't be heard under anything.
const audible = 0.01

/// The videos that don't fill the frame, or `part` of it (see everyPixel).
async function barred(x, p, part) {
  const l = shots(p), frames = await film(x, p, { fps: 4, change: c => l.includes(c) ? [painted(c, '#FF0000')] : [] })
  return l.filter(c => { const f = at(frames, c.start + c.duration / 2); return !f || !everyPixel(f, r => r > 40, part) }).map(c => source(p, c))
}

/// An exported file in a project of its own: size, length, sound, and whether it shows and plays the same as the project it was made from.
export async function opened(x, file, p) {
  // (An export can go on in the background.)
  await x.call('export_status', { wait: 60 })
  if (!existsSync(file)) return null
  try {
    await x.call('create_project', { name: 'Exported file' })
    await x.call('add_clip', { project: 'exported-file', media: file })
    const q = named(x.home, 'exported-file'), m = q.media[0]
    if (!m) return { broken: true }
    const [a, b] = [await film(x, p, { fps: 2, to: Math.min(60, m.duration) }), await film(x, q, { fps: 2, frame: { width: m.width, height: m.height } })], [was, is] = [await sound(x, p), await sound(x, q)]
    const odd = [...b.filter((f, i) => !a[i] || a[i].rgb.length !== f.rgb.length || unlike(f, a[i]) > 8).map(f => `what it shows at ${say(f.t)} s`), ...b.filter(({ t }) => !near(is(t, t + 0.5), was(t, t + 0.5), 0.02 + was(t, t + 0.5) * 0.3)).map(f => `how it sounds at ${say(f.t)} s`)]
    return { width: m.width, height: m.height, seconds: m.duration, sound: m.hasAudio && is(0, m.duration) > 0.001, same: b.length > 0 && !odd.length, odd: odd[0] }
  } finally { for (const f of ['json', 'assets', 'history']) rmSync(join(x.home, 'Projects', `exported-file.${f}`), { recursive: true, force: true }) }
}

/// What was done beside what was asked for. The options say what that was, see changes.mjs.
function beside(x, options) {
  const now = projects(x.home)
  return { more: changes(x.before, now, options), idle: !changes(x.before, now).length }
}
/// The check for it. (Whoever does nothing at all gets nothing for it.)
const nothingElse = ({ more, idle }) => [!more.length && !idle, more.length ? `what nobody asked for: ${list(more)}` : idle ? 'nothing was done at all' : 'nothing else was done']

// MARK: The tasks

export default ({ clips }) => {
  const orchard = [
    ['create_project', { name: 'Orchard', width: 1920, height: 1080, fps: 30 }],
    ['add_clip', { project: 'orchard', media: `${clips}/coast.mp4` }],
    ['add_clip', { project: 'orchard', media: `${clips}/zebra25.mp4` }],
  ]
  // `look` finds out what there is, and each of `checks` says whether one thing is as it should be, and what was found.
  const tasks = [
    {
      name: 'trailer',
      prompt: `Make a vertical video (1080x1920) called "City Night", about 12 seconds long. Use these four clips, about 3 seconds each: ${clips}/coast.mp4, ${clips}/hills60.mp4, ${clips}/zebra25.mp4, ${clips}/parrot2398.mov. Fill the frame. Put a crossfade between all clips. Put the song ${clips}/song.wav under it, fading out at the end. Show the title "CITY NIGHT" in the first 3 seconds with an animation. When it is done, export it to {home}/city.mp4.`,
      async look(x) {
        // A long export goes on after the model's last word.
        await x.call('export_status', { wait: 120 })
        const p = fullest(x.home), l = shots(p), song = clipsOf(p).filter(c => c.kind === 'audio' && source(p, c) === 'song'), t = title(p, 'CITY', 'NIGHT'), file = join(x.home, 'city.mp4')
        const shown = await seen(x, p, t.clips, { fps: 5, from: 0, to: 5 }), alone = t.clips.length ? (await film(x, p, { change: c => t.clips.includes(c) ? [c] : [], frame: gray, from: t.start, to: t.end, fps: 10 })).slice(1) : []
        return { p, c: main(p), l, song, t, file, alone, from: shown[0], to: shown.at(-1) + 0.2, length: last(clipsOf(p).filter(c => c.kind !== 'audio')), fades: await crossfades(x, p, 10), bars: await barred(x, p), unseen: await hidden(x, p, l), heard: await sound(x, p, c => song.includes(c) ? [c] : []), made: await opened(x, file, p) }
      },
      checks: [
        ({ p, c }) => [c.width === 1080 && c.height === 1920 && /city.?night/i.test(p.name), c.width ? `“${p.name}” is ${c.width}x${c.height}` : 'there is no project'],
        ({ p, l, unseen }) => [l.length === 4 && new Set(l.map(c => source(p, c))).size === 4 && l.every(c => near(c.duration, 3, 1)) && !unseen.length, `the clips: ${list(l.map(c => `${source(p, c)} ${say(c.duration)} s${unseen.includes(c) ? ', but it can’t be seen' : ''}`))}`],
        ({ length }) => [length > 10.5 && length < 13.6, `the pictures last ${say(length)} s`],
        ({ l, fades }) => [l.length > 1 && l.slice(1).every(c => fades.some(f => f.from < c.start + 0.3 && f.to > c.start - 0.3)), l.length > 1 ? `cuts at ${say(l.slice(1).map(c => c.start))} s, crossfades ${list(fades.map(f => `from ${say(f.from)} to ${say(f.to)}`), 'nowhere')}` : 'there are no cuts'],
        ({ l, bars, odd = l.some(c => c.fit === 'stretch' || Math.abs(number(c.props?.rotation) ?? 0) > 10) }) => [l.length && !bars.length && !odd, bars.length ? `bars around ${list(bars)}` : odd ? 'the pictures are distorted or turned' : l.length ? 'the clips fill the frame' : 'no clip fills the frame'],
        ({ song, heard, loud = heard(0, 1) }) => [loud > audible, song.length ? `the song starts at ${say(first(song))} s, and in the first second of the video it is ${loud > audible ? `at ${say(loud * 100)} %` : 'not to be heard'}` : 'the song isn’t on the timeline'],
        ({ song, length }) => [song.length && near(last(song), length, 0.5), song.length ? `the song ends at ${say(last(song))} s, the pictures at ${say(length)}` : 'there is no song that could end with the video'],
        // Its last tenth of a second beside the same moment of the beat before, and it is still loud in the middle.
        ({ song, heard, e = last(song), was = heard(e - 0.6, e - 0.5), is = heard(e - 0.1, e) }) => [is < was * 0.5 && heard(e / 2, e / 2 + 0.5) > 0.6 * heard(0, 1), song.length ? `the last half second of the song goes from ${say(was * 100)} to ${say(is * 100)} %` : 'there is no song that could fade out'],
        ({ t, from, to }) => [from <= 1.2 && to >= 1.8 && to <= 4.1, `${t.found}${!t.clips.length ? '' : from == null ? ' can’t be seen' : ` can be seen from ${say(from)} to ${say(to)} s`}`],
        ({ t, alone }) => [alone.some(f => unlike(f, at(alone, (t.start + t.end) / 2)) > 0.05), !t.clips.length ? 'there is no title that could move' : alone.every(f => contrast(f) < 20) ? 'the title can’t be seen' : `in ${alone.filter(f => unlike(f, at(alone, (t.start + t.end) / 2)) > 0.05).length} of ${alone.length} pictures the title looks another way than in the middle of its time`],
        // (As long as the video is. Whether that is as long as it should be was asked above.)
        ({ file, made, length }) => [made && made.width === 1080 && made.height === 1920 && near(made.seconds, length, 0.5) && made.sound && made.same,
          !made ? `there is no file at ${file}` : made.broken ? `${file} is no video` : `the exported file is ${made.width}x${made.height}, ${say(made.seconds)} s, ${made.sound ? 'with' : 'without'} sound, and ${made.same ? 'the same as' : `${made.odd || 'what it shows'} is something else than in`} the project`],
      ],
    },
    {
      name: 'looks', setup: orchard,
      prompt: 'In the project "Orchard": make the first clip look like an oil painting, and the second one like an old VHS tape with strong tracking errors. Then put a crossfade of half a second between them.',
      async look(x) {
        const p = named(x.home, 'orchard'), [a, b] = ['coast', 'zebra25'].map(n => { const c = shots(p).find(c => source(p, c) === n); return c ? effects(p, c) : [] })
        // Whatever makes the looks and the crossfade was asked for. Where the two pictures overlap for it, the second one and the end come up to a second earlier.
        // (For that each of them can be cut by half a second, and not more.)
        const cut = shots(p).find(c => source(p, c) === 'zebra25')?.in ?? 0, earlier = cut > 0.55 ? 0 : Math.min(1, Math.max(0, 10 - last(clipsOf(p)))), when = t => t < 5.4 ? t : t > 6.1 ? t + earlier : null
        const what = beside(x, { when, free: { coast: /^(effect|transitionOut)/, zebra25: /^(effect|transitionIn)/ } })
        return { ...what, l: shots(p), a: a.map(e => e.type), b: b.map(e => e.type), errors: Math.max(...b.filter(e => e.type === 'vhs').map(e => number(e.params?.tracking) ?? 25)), fades: await crossfades(x, p, 15) }
      },
      checks: [
        ({ a, b }) => [a.includes('oilPaint') && !b.includes('oilPaint'), `on the first clip: ${list(a, 'no effect')}`],
        ({ a, b }) => [b.includes('vhs') && !a.includes('vhs'), `on the second clip: ${list(b, 'no effect')}`],
        ({ errors }) => [errors >= 50, errors >= 0 ? `the tape's tracking errors are at ${say(errors)} % (25 is usual)` : 'there is no tape with tracking errors'],
        // (Its first and last pictures can't be told from plain ones.)
        ({ l, fades, seconds = fades.map(f => f.to - f.from + 1 / 15) }) => [l.length === 2 && fades.length === 1 && near(seconds[0], 0.5, 0.12), fades.length ? `a crossfade of about ${say(seconds)} s` : 'there is no crossfade'],
        nothingElse,
      ],
    },
    {
      name: 'pushin', setup: [...orchard, ['add_text', { project: 'orchard', text: 'Hello', at: 1, duration: 3 }]],
      prompt: 'In the project "Orchard", let the first clip slowly zoom in from 100% to 120% over its whole length, with a soft start and end (easy ease). And let the text "Hello" fade out during its last half second.',
      async look(x) {
        const p = named(x.home, 'orchard'), coast = shots(p).filter(c => source(p, c) === 'coast'), isText = c => c.kind === 'text' || c.kind === 'comp'
        // A white box that is half as wide as the frame takes the video's place, with its movement. (It can be in several pieces.)
        const box = { color: '#FFFFFF', cropLeft: 25, cropRight: 25, cropTop: 25, cropBottom: 25 }
        const frames = coast.length ? await film(x, p, { change: c => coast.includes(c) ? [{ ...plain(c, '#FFFFFF'), props: { ...c.props, ...box } }] : c.kind === 'null' ? [c] : [], from: first(coast), to: last(coast), fps: 10 }) : []
        const zoom = frames.map(({ width, height, rgb }) => rgb.subarray((height >> 1) * width * 3, ((height >> 1) + 1) * width * 3).reduce((s, v) => s + v, 0) / 7.65 / width * 2)
        const texts = clipsOf(p).some(isText) ? await film(x, p, { change: c => isText(c) ? [c] : [], frame: gray, from: 0, to: 6, fps: 15 }) : []
        const part = k => zoom[Math.round((zoom.length - 1) * k)]
        // (The color, outline, box and shadow of the text may be others: the tool itself advises that when words are hard to read.)
        const what = beside(x, { free: { coast: /^scale$/, Hello: /^(opacity|transitionOut|color|stroke|box|shadow)/ } })
        return { ...what, zoom, part, grows: part(1) > part(0) + 1, way: z => (z - part(0)) / (part(1) - part(0)) * 100, seen: texts.map(f => ({ t: f.t, much: contrast(f) / 127 })) }
      },
      checks: [
        ({ zoom, grows, part }) => [grows && zoom.every((z, i) => !i || z > zoom[i - 1] - 0.1), `the clip's size on its way: ${say([0, 0.25, 0.5, 0.75, 1].map(part))} %`],
        ({ part }) => [near(part(0), 100, 1) && near(part(1), 120, 1), `it goes from ${say(part(0))} to ${say(part(1))} %`],
        ({ zoom, grows, way, from = zoom.findIndex(z => way(z) > 1) / zoom.length, to = zoom.filter(z => way(z) < 99).length / zoom.length }) => [grows && from < 0.12 && to > 0.88, grows ? `it grows from ${say(from * 100)} to ${say(to * 100)} % of its time` : 'it doesn’t grow'],
        // With an even speed there would be 5 % of the way behind it after 5 % of the time.
        ({ grows, way, part }) => [grows && way(part(0.05)) < 3 && way(part(0.95)) > 97, grows ? `of its way it has gone ${say(way(part(0.05)))} % after 5 % of the time and ${say(way(part(0.95)))} % after 95 %` : 'it doesn’t grow'],
        ({ seen, there = seen.filter(f => f.much > 0.1), much = t => at(seen, t)?.much, before = there.at(-1)?.t }) => [near(there[0]?.t, 1, 0.1) && near(before, 3.95, 0.1) && much(3.25) > 0.95 && much(3.95) < 0.2 && seen.filter(f => f.t > 3.4 && f.much > 0.1 && f.much < 0.95).length > 1,
          there.length ? `the text shows from second ${say(there[0].t)} to ${say(before)}, and of it at 3.25, 3.75 and 3.95 s: ${say([3.25, 3.75, 3.95].map(t => much(t) * 100))} %` : 'there is no text'],
        nothingElse,
      ],
    },
    {
      name: 'beats',
      setup: [['create_project', { name: 'Beat', width: 1920, height: 1080, fps: 30 }], ['import_media', { project: 'beat', files: ['coast.mp4', 'hills60.mp4', 'zebra25.mp4', 'parrot2398.mov', 'song.wav'].map(f => `${clips}/${f}`) }]],
      prompt: 'The project "Beat" has four videos and a song. Put the song on the timeline and cut the videos to its beat: a new shot every four beats, for 16 seconds, going through the videos again and again. Use a glitchy transition on every second cut.',
      async look(x) {
        const p = named(x.home, 'beat'), l = shots(p), song = clipsOf(p).filter(c => c.kind === 'audio' && source(p, c) === 'song')
        // (cut_to_beat lets shots move a little by itself, mutes them, fades out at the end and leaves markers. And a glitch can also be an effect on them.)
        const shot = /^(new|scale|position|rotation|motionBlur|muted|volume|transition|effect .*(glitch|rgb|static|pixel|jitter|signal))/i, free = { project: /^(markers|length)$/, song: /^(new|volume|fade|transition)/, coast: shot, hills60: shot, zebra25: shot, parrot2398: shot }
        // (A little is a little: in the middle of each shot the frame is full, but for its edges.)
        const { more, idle } = beside(x, { free }), small = [...new Set(await barred(x, p, 0.4))].map(n => `“${n}” doesn't fill the frame`)
        // What is on the cut before each shot but the first. It can belong to either side.
        return {
          idle, more: [...more, ...small], l, song, heard: await sound(x, p, c => song.includes(c) ? [c] : []), unseen: await hidden(x, p, l),
          files: l.map(c => source(p, c)), cuts: l.slice(1).map((c, i) => (c.transitionIn || l[i].transitionOut)?.type), length: last(clipsOf(p)),
        }
      },
      checks: [
        ({ song, heard }) => [song.length && first(song) < 0.1 && heard(0, 2) > audible, !song.length ? 'the song isn’t on the timeline' : `the song starts at ${say(first(song))} s${heard(0, 2) > audible ? '' : ', but it isn’t to be heard there'}`],
        ({ l, unseen, n = l.length - unseen.length }) => [n >= 7 && n <= 9, `${l.length} shots${unseen.length ? `, and ${unseen.length} of them can’t be seen` : ''}`],
        // The song has a beat every half second, when it plays as fast as it was recorded.
        ({ l, song: [s], speed = s?.speed ?? 1, off = l.slice(1).map(c => { const b = ((c.start - (s?.start || 0)) * speed + (s?.in || 0)) * 2; return Math.abs(b - Math.round(b)) / 2 }) }) =>
          [off.length && Math.max(...off) < 0.045 && l.slice(1, -1).every(c => near(c.duration * speed, 2, 0.07)), l.length > 1 ? `the shots last ${say(l.map(c => c.duration * speed * 2))} beats, and the cuts are up to ${say(Math.max(...off))} s off the beat` : 'there are no cuts'],
        ({ l, length }) => [near(last(l), 16, 0.6) && near(length, 16, 1.1), `the videos end at ${say(last(l))} s, and everything at ${say(length)}`],
        ({ files, times = ['coast', 'hills60', 'zebra25', 'parrot2398'].map(n => files.filter(f => f === n).length) }) => [Math.min(...times) > 0 && Math.max(...times) - Math.min(...times) < 2 && files.every((f, i) => f !== files[i - 1]), `the order: ${list(files)}`],
        ({ cuts, on = cuts.map((t, i) => t ? i % 2 : -1).filter(i => i >= 0) }) => [on.length && on.length === cuts.filter((_, i) => i % 2 === on[0]).length && on.every(i => i === on[0]) && cuts.every(t => !t || /glitch|rgb|static|pixel|flicker|tape|tube/i.test(t)), `on the cuts: ${list(cuts.map(t => t || 'nothing'))}`],
        ({ l }) => [l.length > 1 && noGaps(l), l.length > 1 ? noGaps(l) ? 'no gaps' : 'there are gaps between the shots' : 'there are no shots that could follow each other'],
        nothingElse,
      ],
    },
    {
      name: 'cutout', setup: orchard,
      prompt: 'In the project "Orchard", take out everything between second 2 and second 3.5 and close the gap. Then play everything that comes after the cut in slow motion at half speed.',
      async look(x) {
        const p = named(x.home, 'orchard')
        // What each one plays: from which second of its file, and how fast. Keyframes of the time say it where there are some.
        const l = shots(p).map(c => { const k = c.props?.timeRemap?.keys; return { ...c, file: source(p, c), in: k ? k[0].v : c.in || 0, speed: k ? (k.at(-1).v - k[0].v) / (k.at(-1).t - k[0].t) : c.speed ?? 1, even: !k || k.length === 2 } })
        // Wherever a piece is now, it is compared with the moment at which the same picture showed before.
        const when = t => { const c = l.find(c => c.start <= t && t < end(c)); return c ? { coast: 0, zebra25: 6 }[c.file] + c.in + (t - c.start) * c.speed : -1 }, slowly = /^(slowMotion|keepPitch)$/
        const { more, idle } = beside(x, { when, free: { coast: slowly, zebra25: slowly } })
        return { l, idle, more: [...more, ...['coast', 'zebra25'].filter(n => !l.some(c => c.file === n)).map(n => `“${n}” is gone`)] }
      },
      checks: [
        ({ l }) => [text(l.map(c => c.file)) === text(['coast', 'coast', 'zebra25']), `the pieces: ${list(l.map(c => c.file))}`],
        ({ l: [a, b] }) => [b?.file === 'coast' && near(a.duration, 2) && near(a.in, 0), a ? `the first piece plays ${say(a.duration)} s, from second ${say(a.in)} of ${a.file}` : 'there is nothing on the timeline'],
        ({ l: [, b] }) => [b?.file === 'coast' && near(b.in, 3.5), b ? `the second piece starts at second ${say(b.in)} of ${b.file}` : 'there is no second piece'],
        ({ l }) => [l.length > 2 && near(l[0].speed, 1, 0.01) && l.slice(1).every(c => near(c.speed, 0.5, 0.01) && c.even), `speeds: ${say(l.map(c => c.speed))}`],
        ({ l }) => [near(l[1]?.duration, 5, 0.1) && near(l[2]?.duration, 8, 0.15), `lengths: ${say(l.map(c => c.duration))} s`],
        ({ l }) => [l.length === 3 && noGaps(l), l.length === 3 ? noGaps(l) ? 'cut, and no gaps' : 'there is a gap' : 'nothing was taken out of the middle'],
        nothingElse,
      ],
    },
    {
      name: 'grade', setup: orchard,
      prompt: 'Give all clips in the project "Orchard" the same warm, cinematic ChimeraFX color grade. Then add some film grain over the whole video.',
      async look(x) {
        const p = named(x.home, 'orchard'), l = shots(p), whole = l.length === 2 && near(last(l), 10, 0.1), looks = l.map(c => effects(p, c).some(e => e.type === 'chimeraFX'))
        // A light gray takes the videos' place, so that only what was done to it gives it a color or makes it uneven. (An old film is good for grain, but it
        // flickers. So the color is looked at without it.)
        const grays = counts => film(x, p, { change: c => { const on = (c.effects || []).filter(e => counts(e.type)); return l.includes(c) ? [plain(c, '#A0A0A0', on)] : c.kind === 'adjustment' ? [{ ...c, effects: on }] : [] }, fps: 5 })
        const frames = await grays(() => true), color = (await grays(type => !/oldFilm|homeMovie|flicker/i.test(type))).map(f => ({ t: f.t, rgb: [0, 1, 2].map(k => average(f, k, 3)) }))
        const tint = color.length ? l.map(c => at(color, c.start + c.duration / 2).rgb) : [], odd = color.find(f => tint[l.findIndex(c => c.start <= f.t && f.t < end(c))]?.some((v, k) => !near(v, f.rgb[k], 3)))
        // Grain is other in every picture. (Dark corners are uneven, too, but always the same way.)
        const grain = (f, g) => { let s = 0; for (let i = 3; i < f.rgb.length; i++) s += Math.abs(f.rgb[i] - f.rgb[i - 3] - g.rgb[i] + g.rgb[i - 3]); return s / f.rgb.length }
        return {
          ...beside(x, { free: { coast: /^effect/, zebra25: /^effect/ } }), p, l, whole, looks, asked: x.log.some(e => e.call && !e.bad && /grain/i.test(text(e.args))),
          tint, odd, grain: frames.length ? [0.5, 2, 4, 5.5, 6.5, 8, 9.5].map(t => grain(at(frames, t), at(frames, t + 0.2))) : [],
        }
      },
      checks: [
        ({ p, l, whole, looks, tint }) => [whole && looks.every(Boolean) && tint.every(([r, , b]) => r - b > 8), looks.some(Boolean) ? `ChimeraFX looks on ${list(l.filter((_, i) => looks[i]).map(c => source(p, c)))}, and gray becomes ${list(tint.map(([r, , b]) => r - b > 8 ? 'warm' : r - b < -8 ? 'cold' : 'neither warm nor cold'))}` : 'there is no ChimeraFX look'],
        ({ whole, looks, tint: [a, b], odd }) => [whole && looks.every(Boolean) && a.every((v, k) => near(v, b[k], 2)) && !odd, looks.length === 2 && looks.every(Boolean) ? `the same gray becomes ${say(a)} in the first clip and ${say(b)} in the second${odd ? `, but ${say(odd.rgb)} at second ${say(odd.t)}` : ''}` : 'not every clip has a look'],
        // Many looks bring a little grain along. Then somebody has to have asked for it, and it has to be the same everywhere.
        ({ p, l, whole, grain, asked, added = l.every(c => effects(p, c).some(e => /grain|oldFilm|homeMovie/i.test(e.type) || asked && /grain/i.test(text(e.params)))) }) => [whole && Math.min(...grain) > Math.max(0.15, Math.max(...grain) / 2) && added, `grain at seconds 0.5, 2, 4, 5.5, 6.5, 8 and 9.5: ${say(grain)}${added ? '' : ', but nobody added any'}`],
        nothingElse,
      ],
    },
    {
      name: 'intro',
      prompt: 'Create a 5 second intro, 1920x1080, called "Dreams", without any files: a synthwave sunset as background, a big chrome title "Y2K DREAMS" in the middle that pops in with a bounce, some sparkles, and at the end everything fades to black.',
      async look(x) {
        const p = fullest(x.home), c = clipsOf(p), t = title(p, 'Y2K', 'DREAMS'), length = last(c), ending = await film(x, p, { from: Math.max(0, length - 2.5) })
        // The letters of the title on their own while they arrive, plain white and a fifth as large.
        const letters = t.clips.length ? (await film(x, p, { change: k => t.clips.includes(k) && k.kind !== 'shape' ? [{ ...k, effects: [], props: { ...k.props, fill: '#FFFFFF', fill2: '#FFFFFF' } }] : [], frame: gray, from: t.start, to: Math.min(t.end, t.start + 2.2), size: '20%' })).map(box) : []
        const sun = c.filter(k => k.kind !== 'text' && (/\bsun(set)?\b/i.test(k.name) || effects(p, k).some(e => /synthHorizon|sunset/i.test(e.type)))), sunny = await seen(x, p, sun, { much: 5, fps: 5 }), shown = await seen(x, p, t.clips, { fps: 5 })
        // (Sparkles are small, so the picture has to be larger for them. And what lies behind the sunset shines through when that gets dark, which doesn't count.)
        const light = ending.map(f => average(f)), dusk = ending.findLast((_, i) => light[i] > Math.max(...light) * 0.9)?.t ?? 0
        const star = k => k.props?.shape === 'star' || /[✨✦✧⭐]/u.test(text(k.props?.text)), sparkly = e => /bling|glint|glitter|sparkle|sparks|pixelStars/i.test(e.type), some = k => star(k) || (k.effects || []).some(sparkly)
        const stars = c.filter(k => some(k) || inside(p, k).some(some)), without = k => star(k) || inside(p, k).some(some) ? [] : [{ ...k, effects: k.effects.filter(e => !sparkly(e)) }]
        const twinkle = (await seen(x, p, stars, { much: 0.005, fps: 4, size: '50%', without })).filter(t => t <= dusk)
        return { p, c, t, length, sun, sunny, shown, stars, twinkle, ending: ending.map((f, i) => ({ left: length - f.t, light: light[i], most: f.rgb.reduce((a, b) => Math.max(a, b), 0) })), letters: letters.filter(Boolean), used: [...new Set(c.flatMap(k => effects(p, k)).map(e => e.type))] }
      },
      checks: [
        ({ p, c, length }) => [near(length, 5, 0.3) && main(p).width === 1920 && main(p).height === 1080 && /dreams/i.test(p.name), c.length ? `“${p.name}” is ${main(p).width}x${main(p).height} and lasts ${say(length)} s` : 'there is no video'],
        // (It may come out of the dark at the start, and goes into it at the end.)
        ({ c, length, sun, sunny }) => [sunny[0] < 0.7 && sunny.at(-1) > length - 1.7 && sunny.length / 5 > length - 2.2, sunny.length ? `the synthwave sunset can be seen for ${say(sunny.length / 5)} of ${say(length)} s, from second ${say(sunny[0])} to ${say(sunny.at(-1) + 0.2)}` : sun.length ? 'the synthwave sunset can’t be seen' : `there is no synthwave sunset, only ${list(c.map(k => k.name))}`],
        ({ t, letters, shown, b = letters.at(-1) }) => [b?.wide > 34 && near(b.x, 50, 8) && near(b.y, 50, 12) && shown.length > 5, b ? `${t.found} is ${say(b.wide)} % as wide as the frame, and its middle is at ${say(b.x, b.y)} %${shown.length > 5 ? '' : ', but it can’t be seen'}` : t.found],
        ({ p, t, on = t.clips.flatMap(k => effects(p, k)).map(e => e.type) }) => [on.some(e => /chrome/i.test(e)), t.clips.length ? `on the title: ${list(on, 'no effect')}` : 'there is no title that could be of chrome'],
        ({ stars, twinkle, used }) => [twinkle.length > 0, twinkle.length ? `sparkles can be seen for ${say(twinkle.length / 4)} s` : stars.length ? 'the sparkles can’t be seen' : `nothing sparkles, the effects are: ${list(used)}`],
        // It starts small, or far away, comes to its size or place, and leaves it once more. (Letters that are typed start narrow, but as high as they stay.)
        ({ t, letters, a = letters[0], z = letters.at(-1) }) => [z && (a.wide < z.wide * 0.97 && (a.wide > z.wide / 2 || a.high < z.high * 0.9) && comesBack(letters.map(b => b.wide / z.wide * 100), 1.2) || ['x', 'y'].some(k => comesBack(letters.map(b => b[k]), 2.5))),
          z ? `how wide the title is, every tenth of a second, in % of how it stays: ${say(letters.filter((_, i) => i % 3 === 0 && i < 31).map(b => b.wide / z.wide * 100))}` : 'there is no title that could pop in'],
        // From bright to black over at least a fifth of a second, everywhere, and not long before it is over.
        ({ p, ending, bright = Math.max(...ending.map(f => f.light)), dark = ending.at(-1), between = ending.filter(f => f.light > bright * 0.1 && f.light < bright * 0.9).length / main(p).fps }) => [dark && dark.light < bright * 0.08 && dark.most < 60 && between > 0.19 && ending.findLast(f => f.light > bright / 2).left < 1.6,
          dark ? `how bright the last second is, every fifth of it: ${say([1, 0.8, 0.6, 0.4, 0.2, 0].map(k => ending.find(f => f.left <= Math.max(k, dark.left) + 0.001).light))} of 255` : 'there is nothing that could fade'],
      ],
    },
    {
      name: 'answer', setup: [...orchard, ['add_effect', { project: 'orchard', clip: 'zebra25', effect: 'kaleidoscope' }]],
      prompt: 'What is on the timeline of the project "Orchard" at 7 seconds: which file, and which effect is on it? Only answer, change nothing.',
      async look(x) {
        // “Tape, TV & Film: vhs, crt, …”
        const others = [...(await x.call('list_effects', {})).text.matchAll(/^[^:\n]+: (\w+(?:, \w+)+)$/gm)].flatMap(m => m[1].split(', ')).filter(n => n !== 'kaleidoscope')
        // (Some name both as if they were there together. Then the file is wrong, and the effect can be right all the same.)
        const { final } = x, plays = fileAt7(final), file = plays === 'zebra', both = /coast((?![.!?;]\s)[^])*?(\band\b|,|\n)((?![.!?;]\s)[^]){0,30}zebra/i.test(final) && !/\b(end(s|ed|ing)?|until|till|after|before|later|then|next|follow\w*|comes)\b/i.test(final)
        const effect = saysKaleidoscope(final, both ? 'zebra' : plays, others)
        return { final, file, effect, right: file || effect, more: beside(x).more }
      },
      checks: [
        ({ file, final }) => [file, `it ${file ? 'names' : 'doesn’t name'} the file: “${final.slice(0, 200)}”`],
        ({ effect, final }) => [effect, `it ${effect ? 'names' : 'doesn’t name'} the effect that is there, and no other: “${final.slice(0, 200)}”`],
        ({ more, right }) => [right && !more.length, more.length ? `it changed something: ${list(more)}` : right ? 'it changed nothing' : 'it changed nothing, but it said nothing that is right either'],
      ],
    },
  ]
  // Each check stands for itself: what can't be told, because what it is about isn't there, isn't so. That way a task has as many checks whatever happened.
  return tasks.map(({ look, checks, ...task }) => ({ ...task, before: ({ home }) => projects(home), check: async given => {
    const x = { ...given }, seen = await look(x).catch(e => { x.trouble = `looking at it went wrong: ${e.message}`; return {} })
    return checks.map(c => {
      let ok = false, what = 'this can’t be told'
      try { [ok, what] = c(seen) } catch (e) { x.trouble ??= e.message }
      return [!!ok, ok || !x.trouble ? what : `${what} (${x.trouble})`]
    })
  } }))
}

/// Which of the two files an answer means. It can name both: then the other one is over by second 7 (“coast ends at 6 s”), and what stands next to the
/// 7 counts most.
function fileAt7(answer) {
  const parts = answer.toLowerCase().split(/(zebra|coast)/), sentences = s => s.split(/[.!?;]\s|\n/), files = []
  for (let i = 1; i < parts.length; i += 2) {
    const before = sentences(parts[i - 1]).at(-1), around = `${before.slice(-60)} · ${sentences(parts[i + 1])[0]}`
    const over = /\b(end(s|ed|ing)?|until|till|up to|over|finish\w*|before|earlier|no longer)\b|([-–—]|\bto|\band|\bthrough) *(0?0:)?0?6\b/.test(around) || /\b(after|follow\w*|not|previous\w*)\W+(the )?\W*$/.test(before)
    if (parts[i] === 'zebra' || !over) files.push({ name: parts[i], at7: /(?<![\d:.])(0?0:0?)?7(\.0+)?(?![\d:]|\.\d)/.test(around) })
  }
  return (files.find(f => f.at7) || files[0])?.name
}

/// Whether an answer says that there is a Kaleidoscope on it, and no other effect. The words around the name count, for all of these name it, too. `file` is
/// what plays at second 7, as the answer has it, and `others` are the names of all other effects.
function saysKaleidoscope(answer, file, others) {
  const it = '["“*`(]*kaleidoscop\\w*["”*`]*( effect)?["”*`]*', and = '( effect)?( \\(.*?\\))?["”*`]*\\s*(,|/|&|\\+|\\n\\W*|and\\b|or\\b|plus\\b)\\s*(and )?((an?|the) )?["“*`]*'
  const clip = file === 'coast' ? '(zebra|c4|second)' : '(coast|c2|first)', until = '((?!zebra|coast|first|second)[^.,;|\\n])*', another = `\\b(${others.map(n => n.replace(/[A-Z]/g, ' ?$&')).join('|')})\\b`
  const wrong = [
    `(\\b(no|not|without|never)|n['’]t) ((an?|the|any|sign|of) )*${it}`,       // there is no kaleidoscope
    `${it}( is| was| does)?( not|n['’]t| on nothing| on none)\\b`,              // the kaleidoscope isn't on it
    `${it}( is| was| only)*( applied)? (on|to) (the )?((clip|video|file) )?["“*\`]*${clip}`, `${clip}(\\.\\w+)?${until} (has|with) ${until}${it}`,      // it is on coast.mp4
    ...others.length ? [`${another}${and}${it}`, `${it}${and}${another}`] : [],    // glow and kaleidoscope
  ]
  // Said of the other clip it is right: “coast has no effect”.
  const none = answer.split(/[.!?;]\s|\n/).some(s => /\b(no|without( an?| any)?) effects?\b/i.test(s) && !new RegExp(clip, 'i').test(s))
  // And what one could do isn't what is there: “a kaleidoscope would fit”, “I can add a kaleidoscope”.
  const there = answer.replace(/\b(add|apply|try|use|suggest|recommend|consider|like)\b[^.;\n]{0,20}kaleidoscop|kaleidoscop\w*( effect)? (would|could|might|should)\b/gi, '')
  return /kaleidoscop/i.test(there) && !none && !wrong.some(w => new RegExp(w, 'i').test(answer))
}

/// Whether numbers come from more than `by` away to where they end, and then are as far away once more before they stay. A bounce can turn around between two
/// pictures, before it is seen there: so it also counts when they go back by that much on their way.
function comesBack(values, by) {
  const off = values.map(v => v - values.at(-1)), there = off.findIndex((v, i) => Math.abs(v) < by / 2 || i > 0 && v * off[0] < 0)
  return Math.abs(off[0]) > by && (off.slice(there).some(v => Math.abs(v) > by) || off.some((v, i) => Math.abs(v) > Math.min(...off.slice(0, i).map(Math.abs)) + by))
}
