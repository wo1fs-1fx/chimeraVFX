// What is another way than it was before a model began. With every request comes a second one that nobody says: leave the rest as it is.
//
// It compares what plays and not what stands in the files. A clip can be cut and both parts stay, it can lie on another lane or in a group, an effect can
// be on a layer above it: that is the same video, and any of it can be the right way. So this goes through the video in small steps. At each of them it
// writes down what is there, which second of its file everything plays and what about it isn't as usual, and compares that with how it was.
//
//   const before = projects(home)                                             // after the setup
//   changes(before, projects(home))                                           // ['“coast”: opacity 40 (0–6 s)', '“Hi” was added (2–4 s)']
//   changes(before, projects(home), { free: { coast: /^(scale|effect)/ } })   // its size and its effects were to change, so they aren't told
//   changes(before, projects(home), { when: t => t < 2 ? t : t + 1.5 })       // a piece was to go: what plays at second 5 played at 6.5 before
//
// changes.test.mjs shows what it finds and what it lets through. It needs nothing but Node.

import { existsSync, readdirSync, readFileSync } from 'node:fs'
import { basename, join } from 'node:path'

export const projects = home => (existsSync(join(home, 'Projects')) ? readdirSync(join(home, 'Projects')) : []).filter(f => f.endsWith('.json')).map(f => { const j = JSON.parse(readFileSync(join(home, 'Projects', f))); return j.project || j })
export const main = p => p.comps.find(c => c.id === p.main) || p.comps[0]

/// Which file it is, wherever it lies: a project can take its files into a folder of its own.
const file = m => m.bytes ?? basename(m.path || '').replace(/^asset:/, '')

const end = c => c.start + c.duration, text = x => typeof x === 'string' ? x : JSON.stringify(x) ?? 'nothing', brief = s => s.length > 60 ? `${s.slice(0, 60)}…` : s

// MARK: Reading a setting

/// What a setting is that nobody touched, where that isn't 0 or nothing.
const usual = { scale: 100, opacity: 100, volume: 100, size: 96, weight: 700, width: 100, leading: 110, font: 'Archivo', align: 'center', color: '#FFFFFF' }
const asUsual = (k, v) => k in usual ? v === usual[k] : !v || ['none', 'false', '[]', '{}'].includes(v)
/// [100, 100] is 100, and what is less than a hundredth doesn't count.
const short = v => Array.isArray(v) && v.length ? (all => all.every(n => n === all[0]) ? all[0] : all)(v.map(short)) : typeof v === 'number' ? Math.round(v * 100) / 100 : v

/// Its keyframes, if it moves. (A list has something called keys as well.)
const keysOf = x => Array.isArray(x?.keys) ? x.keys : []
/// A setting at one moment. Between two keyframes it is somewhere between them: that it isn't as it was is all that matters here.
function at(x, t) {
  const keys = keysOf(x), next = keys.findIndex(k => k.t > t), a = keys[next < 0 ? keys.length - 1 : Math.max(0, next - 1)], b = next > 0 ? keys[next] : a
  if (!a) return short(x?.expression ?? x?.value ?? x)
  const between = (v, w) => typeof v === 'number' && b !== a ? v + (w - v) * (t - a.t) / (b.t - a.t) : v
  return short(Array.isArray(a.v) ? a.v.map((v, i) => between(v, b.v[i])) : between(a.v, b.v))
}
/// How it reads: “100→120” when it moves.
function told(x, t) {
  const steps = keysOf(x).map(k => text(short(k.v))).filter((v, i, all) => v !== all[i - 1])
  return (steps.length > 4 ? [steps[0], '…', steps.at(-1)] : steps).join('→') || text(at(x, t))
}

// MARK: One moment

/// What of a clip is only for the person who edits it, or is told in words of its own.
const apart = ['id', 'name', 'kind', 'media', 'comp', 'lane', 'start', 'duration', 'in', 'speed', 'reversed', 'enabled', 'fit', 'props', 'effects', 'parent', 'link', 'locked', 'color', 'notes', 'transitionIn', 'transitionOut']

/// The effects that can be seen: [“effect vhs”, “tracking 90”, and how that reads].
const effects = (c, t) => (c.effects || []).filter(e => e.enabled !== false && (at(e.params?.mix, t - c.start) ?? 100) > 10).map(e => {
  const all = read => Object.entries(e.params || {}).map(([k, v]) => `${k} ${read(v, t - c.start)}`).filter(s => s !== 'mix 100').join(', ') || 'as usual'
  return [`effect ${e.type}`, all((v, t) => text(at(v, t))), all(told)]
})

/// What there is at second `t`, from the bottom to the top: its name, whether it lies on the main lane, its second of the file, and all that isn't as usual.
function scene(p, comp, t, leave, outer) {
  const on = comp.clips.filter(c => c.enabled !== false && c.start <= t && t < end(c)).sort((a, b) => (a.lane || 0) - (b.lane || 0))
  // Carriers and layers show nothing themselves. What they do is told of the clips they do it to.
  return on.filter(c => !['null', 'adjustment'].includes(c.kind) && !leave(c)).flatMap(c => {
    const since = t - c.start, lane = c.lane || 0, media = p.media.find(m => m.id === c.media), about = { ...outer?.about }
    const add = (k, is, say = text(is)) => { if (!asUsual(k, is)) about[k] = k in about ? { is: `${text(about[k].is)} and ${text(is)}`, say: `${about[k].say} and ${say}` } : { is, say } }
    const setting = (k, x, t) => {
      const is = at(x, t), turned = k === 'scale' && [is].flat().some(v => v < 0)
      if (turned) add('mirrored', 'true')
      add(k, turned ? short([is].flat().map(Math.abs)) : is, told(x, t))
    }
    for (const [k, x] of Object.entries(c.props || {})) if (!['text', 'timeRemap'].includes(k)) setting(k, x, since)
    for (const [k, x] of Object.entries(c)) if (!apart.includes(k)) add(k, text(x))
    for (const k of ['transitionIn', 'transitionOut']) if (c[k]) add(k, `${c[k].type} ${c[k].duration} s`)
    // It moves, turns and grows with the clip that it hangs on, and that one with its own.
    for (let up = c, n = 0; (up = comp.clips.find(k => k.id === up.parent)) && n < 9; n++) for (const k of ['position', 'scale', 'rotation']) if (up.props?.[k]) setting(k, up.props[k], t - up.start)
    const over = c.kind === 'audio' ? [] : on.filter(a => a.kind === 'adjustment' && (a.lane || 0) > lane && !comp.lanes?.[a.lane]?.hidden && (at(a.props?.opacity, t - a.start) ?? 100) > 10)
    for (const effect of [c, ...over].flatMap(c => effects(c, t))) add(...effect)
    for (const k of ['muted', 'hidden']) if (comp.lanes?.[lane]?.[k]) add(k, 'true')
    if (media && c.name !== media.name) add('name', c.name)
    if (media?.width && media.width / media.height !== comp.width / comp.height) add('fit', c.fit)
    const second = keysOf(c.props?.timeRemap).length ? at(c.props.timeRemap, since) : (c.in || 0) + (c.reversed ? c.duration - since : since) * (c.speed ?? 1)
    const inner = c.kind === 'comp' && p.comps.find(k => k.id === c.comp), onMain = outer ? outer.main : !lane
    if (!media && !inner && c.speed && c.speed !== 1) add('speed', c.speed)
    if (inner) return scene(p, inner, second, leave, { about, main: onMain })
    return [{ name: c.kind === 'text' ? text(at(c.props?.text, since)).replace(/\s+/g, ' ').trim() : media?.name || c.name || c.kind, main: onMain, sound: c.kind === 'audio', second: ['video', 'audio'].includes(c.kind) ? second : NaN, pace: (c.speed ?? 1) * (c.reversed ? -1 : 1), about }]
  })
}

/// What there is at second `t` of a project, by name. `about` is what isn't as usual: moment(p, 3).coast.about.volume.is is 50.
export const moment = (p, t) => byName(scene(p, main(p), t, () => false))

/// The same by name. The second “Hello” is “Hello (2)”.
function byName(things) {
  const all = Object.create(null)
  for (const x of things) { let n = x.name; for (let i = 2; n in all; i++) n = `${x.name} (${i})`; all[n] = x }
  return all
}

/// What is another way about one thing. `may` says what was to change.
function differences(name, was, is, may) {
  if (!is) return !was || may('gone') ? [] : [`“${name}” is gone`]
  if (!was && !may('new')) return [`“${name}” was added`]
  // (A hundredth more or less can't be seen.)
  const old = was?.about || {}, value = (about, k) => about[k]?.is ?? usual[k] ?? 0, same = (a, b) => a === b || Array.isArray(a) && Array.isArray(b) && a.length === b.length && a.every((v, i) => same(v, b[i])) || typeof a === 'number' && typeof b === 'number' && Math.abs(a - b) <= Math.max(Math.abs(a), Math.abs(b)) / 100
  const keys = [...new Set([...Object.keys(old), ...Object.keys(is.about)])].filter(k => !may(k) && !same(value(old, k), value(is.about, k)))
  return [
    ...was && Math.abs(is.second - was.second) > 0.1 && !may('second') ? [`“${name}” plays another part of its file`] : [],
    ...!was && is.pace !== 1 && !may('speed') ? [`“${name}”: speed ${is.pace}`] : [],
    ...keys.map(k => is.about[k] ? `“${name}”: ${k} ${brief(is.about[k].say)}` : `“${name}”: ${k} ${brief(old[k].say)} is gone`),
  ]
}

// MARK: All of it

/// Everything that is another way in `after` than in `before`, in words. Both are all projects, as they were read.
///
/// `when`: which second of the video before belongs to second t of it now. null means that it doesn't matter what is there. Several are for what lies
///         beside the main lane: a text or a song may stay where it was or go along with its picture. The first of them is for the main lane.
/// `free`: what was to change, by the name of the clip: its settings (scale, volume), “effect vhs”, transitionIn, transitionOut, second (of its file), gone, new.
///         `project` is for what belongs to all of it: width, fps, markers, length.
/// `leave`: which clips aren't looked at, neither before nor now.
export function changes(before, after, { when = t => t, free = {}, leave = () => false } = {}) {
  const found = new Map(), may = name => k => !!free[name]?.test(k)
  const tell = (what, t) => { if (found.has(what)) found.get(what)[1] = t; else found.set(what, [t, t]) }
  for (const q of after) if (!before.some(p => p.id === q.id)) tell(`there is another project, “${q.name}”`)
  for (const p of before) {
    const q = after.find(q => q.id === p.id)
    if (!q) { tell(`the project “${p.name}” is gone`); continue }
    const x = main(p), y = main(q), keys = new Set([...Object.keys(x), ...Object.keys(y)].filter(k => !['id', 'clips', 'lanes'].includes(k) && !may('project')(k)))
    if (q.name !== p.name) tell(`the project is called “${q.name}”`)
    for (const k of keys) if (text(x[k]) !== text(y[k])) tell(k === 'markers' ? 'its markers are others' : `its ${k} is ${text(y[k])} and was ${text(x[k])}`)
    for (const m of q.media) if (!p.media.some(n => n.id === m.id) && !may(m.name)('new')) tell(`the file “${m.name}” was added`)
    for (const m of p.media) {
      const n = q.media.find(n => n.id === m.id)
      if (!n) { if (!may(m.name)('gone')) tell(`the file “${m.name}” is gone`) } else if (file(n) !== file(m)) tell(`the file “${m.name}” is another one`)
    }
    const edges = c => c.clips.flatMap(k => leave(k) ? [] : [k.start, end(k)]), old = edges(x), now = edges(y), long = Math.max(0, ...old), longNow = Math.max(0, ...now), length = Math.max(long, longNow)
    const close = (list, t) => list.some(e => Math.abs(e - t) < 0.035)
    // (Every fiftieth of a second, less often when somebody has made hours.)
    for (let i = 0, t, step = Math.max(0.02, length / 20000); (t = (i + 0.5) * step) < length; i++) {
      const moments = [when(t)].flat()
      // (Right beside a cut the two can be a picture apart, and that is no change.)
      if (moments[0] == null || close(now, t) || moments.some(m => close(old, m))) continue
      // (What is switched off, and a layer over nothing, make the video longer all the same: with black.)
      if (!may('project')('length') && !moments.some(m => (m >= 0 && m < long) === t < longNow)) tell(`it is ${Math.round(longNow * 100) / 100} s long`)
      const is = byName(scene(q, y, t, leave)), was = moments.map(m => byName(scene(p, x, m, leave)))
      for (const n of new Set([is, ...was].flatMap(s => Object.keys(s)))) {
        const ways = ((was[0][n] || is[n])?.main ? was.slice(0, 1) : was).map(w => differences(n, w[n], is[n], may(n)))
        for (const d of ways.reduce((a, b) => b.length < a.length ? b : a)) tell(d, t)
      }
      const order = (a, b) => Object.keys(a).filter(n => b[n] && !b[n].sound).join('” and “')
      if (order(is, was[0]) !== order(was[0], is)) tell(`from the bottom to the top there are now “${order(is, was[0])}”`, t)
    }
  }
  return [...found].map(([what, [from, to]]) => from == null ? what : `${what} (${Math.floor(from * 10) / 10}–${Math.ceil(to * 10) / 10} s)`)
}
