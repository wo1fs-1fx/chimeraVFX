// The card that the Chimera app reads out of chimeraEDIT.app (Resources/chimera-card.json): it says what a chat's model may do with the editor, and
// how. This fills it in the way Chimera does and runs the program with it, shut in by the folders the card names.
//
//   node --test scripts/tool-calls/card.test.mjs        (about 20 seconds)
//
// It needs a chimeraedit: CHIMERAEDIT_TOOL=/path/to/chimeraedit, or the one that run.mjs finds. Without one, only the card itself is read.

import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { existsSync, lstatSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, readlinkSync, realpathSync, renameSync, rmSync, statSync, writeFileSync } from 'node:fs'
import { homedir, tmpdir } from 'node:os'
import { dirname, join } from 'node:path'
import test from 'node:test'
import { fileURLToPath } from 'node:url'

const root = join(dirname(fileURLToPath(import.meta.url)), '../..')
const card = JSON.parse(readFileSync(join(root, 'Resources/chimera-card.json'), 'utf8'))
const plist = readFileSync(join(root, 'Resources/Info.plist'), 'utf8')
const build = readFileSync(join(root, 'scripts/build-app.sh'), 'utf8')
const ofPlist = key => plist.match(new RegExp(`<key>${key}</key>\\s*<string>([^<]*)</string>`))[1]
const params = Object.fromEntries(card.params.map(p => [p.name, p]))

// What Chimera fills in: {name} becomes what the call gave, a field nobody gave falls away, and a part with "if" is there only with (or, with !, only
// without) that word in the call.
const wanted = (part, given) => !part?.if || (part.if[0] === '!' ? given[part.if.slice(1)] === undefined : given[part.if] !== undefined)
function fill(value, given) {
  if (typeof value === 'string') {
    const whole = value.match(/^\{(\w+)\}$/)
    return whole ? given[whole[1]] : value.replace(/\{(\w+)\}/g, (_, name) => given[name] ?? '')
  }
  if (Array.isArray(value)) return value.filter(part => wanted(part, given)).map(part => fill(part, given)).filter(part => part !== undefined).flat()
  if (value && typeof value === 'object') return Object.fromEntries(Object.entries(value).filter(([key]) => key !== 'if').map(([key, part]) => [key, fill(part, given)]).filter(([, part]) => part !== undefined))
  return value
}

test('the card is about this app', () => {
  assert.equal(card.format, 1)
  assert.equal(card.name, ofPlist('CFBundleName'))
  assert.deepEqual(card.find.mac.bundle, [ofPlist('CFBundleIdentifier')])
  assert.deepEqual(card.find.mac.paths, [`{applications}/${card.name}.app`])
  assert.equal(card.program, `{app}/Contents/Helpers/${card.id}`)
  assert.match(build, /cp [^\n]*Resources\/chimera-card\.json[^\n]*Contents\/Resources/)
  assert.ok(build.includes(`"$APP/Contents/Helpers/${card.id}"`))
  assert.ok(card.name.length <= 40 && card.what.length <= 160)
})

test('every action takes only what the card explains, and uses all of it', () => {
  for (const action of card.actions) {
    const takes = [...(action.needs ?? []), ...(action.may ?? [])]
    for (const name of takes) assert.ok(params[name], `${action.name}: ${name} is explained nowhere`)
    const used = new Set([...JSON.stringify([action.send, action.run ?? card.run, action.new ?? '']).matchAll(/\{(\w+)\}|"if":"!?(\w+)"/g)].map(m => m[1] ?? m[2]))
    for (const name of takes) assert.ok(used.has(name), `${action.name}: ${name} does nothing`)
    for (const name of used) assert.ok(takes.includes(name) || ['model', 'new'].includes(name), `${action.name}: {${name}} is never given`)
    assert.ok(['reads', 'changes'].includes(action.effect))
    assert.equal(action.effect === 'changes', !!action.ask, `${action.name}: what changes something is asked first`)
  }
  const names = card.actions.flatMap(a => [a.name, ...(a.also ?? [])])
  assert.equal(new Set(names).size, names.length, 'two actions have the same name')
})

const tool = (process.env.CHIMERAEDIT_TOOL ? [process.env.CHIMERAEDIT_TOOL]
  : [join(root, 'dist/chimeraEDIT.app/Contents/Helpers/chimeraedit'), '/Applications/chimeraEDIT.app/Contents/Helpers/chimeraedit', join(homedir(), 'Applications/chimeraEDIT.app/Contents/Helpers/chimeraedit'),
    join(root, '.build/release/chimeraedit'), join(root, '.build/debug/chimeraedit')]).find(existsSync)
const skip = process.platform !== 'darwin' ? 'only on a Mac' : !tool ? 'no chimeraedit here' : false

/// A home of its own with a clip and a song in it, and Chimera's way of calling the program there: only the card's folders and the place for new files
/// can be written, and there is no network but this computer's.
function chat() {
  const base = realpathSync(mkdtempSync(join(tmpdir(), 'chimeraedit-card-')))
  const home = join(base, 'home'), work = join(base, 'chat'), temp = join(base, 'tmp')
  for (const folder of ['Library/Application Support', 'Library/Caches', 'Movies']) mkdirSync(join(home, folder), { recursive: true })
  mkdirSync(work); mkdirSync(temp)
  const full = path => path.replace(/^~/, home)
  // Chimera follows links in the folders of a card, so a folder that has moved and left a link is open at both ends.
  const both = path => [full(path), ...(existsSync(full(path)) ? [realpathSync(full(path))] : [])]
  const places = list => [...new Set(list.flatMap(both))].map(path => `(subpath "${path}")`).join(' ')
  const fence = () => `(version 1)(allow default)(deny file-write*)(allow file-write* ${places(card.fence.write)} (subpath "${work}") (subpath "${temp}") (subpath "/dev"))
    (deny file-read* (subpath "${home}/Library"))(allow file-read* ${places([...card.fence.read, ...card.fence.write])})(allow file-read-metadata (subpath "${home}/Library"))
    (deny network*)(allow network* (remote ip "localhost:*") (local ip "localhost:*"))(deny appleevent-send)(deny process-exec* (literal "/usr/bin/open") (literal "/usr/bin/osascript"))`
  const env = { HOME: home, CFFIXED_USER_HOME: home, TMPDIR: temp, PATH: '/usr/bin:/bin', ...(process.env.CHIMERAEDIT_RESOURCES ? { CHIMERAEDIT_RESOURCES: process.env.CHIMERAEDIT_RESOURCES } : {}) }
  return {
    base, home, work,
    file: name => join(home, 'Movies', name),
    call(name, given = {}) {
      const action = card.actions.find(a => a.name === name), all = { ...given, model: 'a-small-model' }
      for (const need of action.needs ?? []) assert.notEqual(given[need], undefined, `${name} needs ${need}`)
      if (action.new) all.new = join(work, fill(action.new, all))
      const run = spawnSync('/usr/bin/sandbox-exec', ['-p', fence(), tool, ...fill(action.run ?? card.run, all)], { input: JSON.stringify(fill(action.send, all)), env, cwd: work, encoding: 'utf8', timeout: 240_000 })
      let answer
      try { answer = JSON.parse(run.stdout) } catch { assert.fail(`${name}: no JSON came back: ${run.stdout.slice(0, 300)} ${run.stderr.slice(0, 600)}`) }
      return { ok: answer[card.answer.ok], says: answer[card.answer.say], notes: answer[card.answer.notes], new: all.new, status: run.status }
    },
    gone() { rmSync(base, { recursive: true, force: true }) },
  }
}

/// Two seconds of a tone, as a .wav.
function tone(path, seconds = 4) {
  const rate = 24_000, count = rate * seconds, data = Buffer.alloc(44 + count * 2)
  data.write('RIFF', 0); data.writeUInt32LE(36 + count * 2, 4); data.write('WAVEfmt ', 8); data.writeUInt32LE(16, 16); data.writeUInt16LE(1, 20); data.writeUInt16LE(1, 22)
  data.writeUInt32LE(rate, 24); data.writeUInt32LE(rate * 2, 28); data.writeUInt16LE(2, 32); data.writeUInt16LE(16, 34); data.write('data', 36); data.writeUInt32LE(count * 2, 40)
  for (let i = 0; i < count; i++) data.writeInt16LE(Math.round(Math.sin(i / rate * 2 * Math.PI * 440) * 12_000 * Math.exp(-(i % (rate / 2)) / 2_000)), 44 + i * 2)
  writeFileSync(path, data)
}

/// A picture of colored fields, as a .bmp.
function picture(path, shift = 0) {
  const w = 320, h = 180, row = w * 3, data = Buffer.alloc(54 + row * h)
  data.write('BM', 0); data.writeUInt32LE(data.length, 2); data.writeUInt32LE(54, 10); data.writeUInt32LE(40, 14); data.writeInt32LE(w, 18); data.writeInt32LE(h, 22); data.writeUInt16LE(1, 26); data.writeUInt16LE(24, 28); data.writeUInt32LE(row * h, 34)
  for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) data.set([(x + shift) & 255, (y * 2) & 255, ((x >> 5) + (y >> 5) + shift) % 2 ? 220 : 40], 54 + y * row + x * 3)
  writeFileSync(path, data)
}

test('a chat makes a video with it, inside the fence', { skip }, () => {
  const c = chat()
  try {
    tone(c.file('song.wav')); picture(c.file('one.bmp')); picture(c.file('two.bmp'), 60)
    const none = c.call('projects')
    assert.ok(none.ok, none.says)
    const made = c.call('make', { project: 'Beach day', media: [c.file('one.bmp'), c.file('two.bmp')], music: c.file('song.wav'), seconds: 4, shape: 'vertical', title: 'HELLO', style: 'old camcorder' })
    assert.ok(made.ok, made.says)
    assert.match(made.says, /1080×1920/)
    assert.match(made.says, /HELLO/)
    assert.match(made.says, /Camcorder/)
    assert.ok(statSync(made.new).size > 5_000, 'no picture of what was made')
    const read = c.call('projects', { project: 'Beach day' })
    assert.match(read.says, /HELLO/)
    const plain = c.call('make', { project: 'Plain', media: [c.file('one.bmp')] })
    assert.ok(plain.ok, plain.says)
    assert.match(c.call('projects').says, /Beach day|beach-day/)
    const look = c.call('look', { project: 'Beach day' })
    assert.ok(look.ok, look.says)
    assert.ok(statSync(look.new).size > 5_000)
    const film = c.call('export', { project: 'Beach day' })
    assert.ok(film.ok, film.says)
    assert.equal(readFileSync(film.new).subarray(4, 8).toString(), 'ftyp')
    assert.deepEqual(readdirSync(c.work).sort(), ['Beach day.jpg', 'Beach day.mp4', 'Plain.jpg'])
    const no = c.call('look', { project: 'Never made' })
    assert.equal(no.ok, false)
    assert.match(no.says, /no project/)
  } finally { c.gone() }
})

test('a first start inside the fence brings along the work from before the new name', { skip }, () => {
  const c = chat()
  try {
    picture(c.file('one.bmp'))
    assert.ok(c.call('make', { project: 'From before', media: [c.file('one.bmp')] }).ok)
    const support = join(c.home, 'Library/Application Support'), caches = join(c.home, 'Library/Caches')
    renameSync(join(support, 'chimeraEDIT'), join(support, 'chimeraVFX'))
    if (existsSync(join(caches, 'engineering.chimera.edit'))) renameSync(join(caches, 'engineering.chimera.edit'), join(caches, 'engineering.chimera.vfx'))
    // Looks of ChimeraFX Studio: another program's folder, which the fence only lets it read.
    mkdirSync(join(support, 'ChimeraFX/chimeraVFX'), { recursive: true })
    writeFileSync(join(support, 'ChimeraFX/chimeraVFX/gfxr.session.json'), '{}')
    const read = c.call('projects')
    assert.ok(read.ok, read.says)
    assert.match(read.says, /From before|from-before/)
    assert.ok(statSync(join(support, 'chimeraEDIT/Projects')).isDirectory())
    assert.ok(lstatSync(join(support, 'chimeraVFX')).isSymbolicLink())
    assert.equal(readlinkSync(join(support, 'chimeraVFX')), 'chimeraEDIT')
    assert.ok(c.call('look', { project: 'From before' }).ok)
    assert.equal(readFileSync(join(support, 'ChimeraFX/chimeraVFX/gfxr.session.json'), 'utf8'), '{}')
  } finally { c.gone() }
})
