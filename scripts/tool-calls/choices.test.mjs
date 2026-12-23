// Tries the checks of choices.mjs on answers of which it is known whether they are right. No model takes part: a stand-in for one, a small server in
// this file, sends the calls that stand here, and run.mjs does everything else as always.
//
//   node --test scripts/tool-calls/choices.test.mjs        (about a minute)
//
// It needs a chimeravfx: CHIMERAVFX_TOOL=/path/to/chimeravfx, or the one that run.mjs finds. Without one it is skipped.

import assert from 'node:assert/strict'
import { spawn } from 'node:child_process'
import { mkdtempSync, readFileSync, rmSync } from 'node:fs'
import { createServer } from 'node:http'
import { tmpdir } from 'node:os'
import { dirname, join } from 'node:path'
import test from 'node:test'
import { fileURLToPath } from 'node:url'
import makeTasks from './choices.mjs'

/// Right answers to each request, and wrong ones that are easily taken for right. [tool, arguments] is a call (its project is filled in), a list of
/// them are several at once, and a string is words.
const answers = {
  tape: {
    right: [['add_effect', { clip: 'c3', effect: 'vhs' }], ['style', { clip: 'Clouds', style: 'old VHS tape' }]],
    wrong: [['add_effect', { clip: 'all', effect: 'vhs' }], ['add_effect', { clip: 'c2', effect: 'vhs' }], ['list_effects', { query: 'VHS' }]],
  },
  range: {
    right: [['delete_range', { from: '2', to: '3.5' }], ['delete_range', { from: '0:02', to: '3.5 s', keep: 'song' }]],
    wrong: [['trim', { clip: 'c2', start: '2', end: '3.5' }], ['delete_clips', { clip: 'c2' }], ['split', { clip: 'c2', at: '2, 3.5' }]],
  },
  slow: {
    right: [['set', { clip: 'c2', set: { speed: 0.5 } }], ['set', { clip: 'coast', set: { speed: '50%' } }], ['speed_ramp', { clip: 'c2', points: [{ time: 0, speed: 0.5 }] }]],
    wrong: [['speed_ramp', { clip: 'c2', style: 'fast_to_slow' }], ['set', { clip: 'c2', set: { speed: 2 } }], ['set', { clip: 'c2', set: { duration: 12 } }]],
  },
  grow: {
    right: [['animate', { clip: 'c7', property: 'scale', from: '100', to: '130' }], ['animate', { clip: 'c7', property: 'scale', keyframes: [{ time: 0, value: 100 }, { time: 3, value: 130 }] }]],
    wrong: [['set', { clip: 'c7', set: { scale: 130 } }], ['apply_motion', { clip: 'c7', motion: 'slow zoom in' }], ['animate', { clip: 'c7', property: 'scale', from: '130', to: '100' }], ['animate', { clip: 'c7', property: 'scale', from: '100', to: '130', duration: '0.5' }]],
  },
  lower: {
    right: [
      ['add_title', { title: 'lower third', at: '10', texts: ['Ada Lovelace', 'Mathematician'] }], ['add_title', { title: 'Speech Bubble', at: '0:10', texts: ['Ada Lovelace', 'Mathematician'] }],
      ['add_title', { title: 'News Banner', at: '10', texts: [{ text: 'Ada Lovelace' }, { text: 'Mathematician' }] }],
    ],
    wrong: [
      ['add_text', { at: '10', text: 'Ada Lovelace\nMathematician', position: 'bottom left' }], ['add_title', { title: 'lower third', at: '10', texts: ['Ada Lovelace, Mathematician'] }], ['add_title', { title: 'lower third', texts: ['Ada Lovelace', 'Mathematician'] }],
      ['add_title', { at: '10', texts: ['Ada Lovelace', 'Mathematician'] }], [['add_text', { at: '10', text: 'Ada Lovelace', position: 'bottom' }], ['add_text', { at: '10', text: 'Mathematician', position: 'bottom' }]],
    ],
  },
  off: {
    right: [['set_effect', { clip: 'c5', effect: 'glow', enabled: false }], ['set_effect', { clip: 'c5', effect: 'e11', enabled: false }]],
    wrong: [['remove_effect', { clip: 'c5', effect: 'glow' }], ['set_effect', { clip: 'c5', effect: 'glow', settings: { amount: 0 } }], ['set', { clip: 'c5', set: { enabled: false } }]],
  },
  half: {
    right: [['add_transition', { clip: 'c3', transition: 'crossfade', duration: '0.5' }], ['add_transition', { clip: 'c2', side: 'end', duration: '0.5' }]],
    wrong: [['add_transition', { clip: 'all', duration: '0.5' }], ['add_transition', { clip: 'c3', duration: '5' }], ['add_transition', { clip: 'c2', side: 'start', duration: '0.5' }]],
  },
  minute: {
    right: [['add_text', { text: 'Half time', at: '1:05', duration: '3' }], ['add_title', { texts: ['Half time'], at: '65', duration: '3' }]],
    wrong: [['add_text', { text: 'Half time', at: '1.05', duration: '3' }], ['add_text', { text: 'Half time', at: '65' }], ['add_text', { text: 'Half time', at: '105', duration: '3' }], [['add_text', { text: 'Half time', at: '65', duration: '3' }], ['delete_clips', { clip: 'c7' }]]],
  },
  tail: {
    right: [['trim', { clip: 'c5', end: '-2' }], ['delete_range', { from: 'end-2', to: 'end' }]],
    wrong: [['trim', { clip: 'c5', end: '2' }], ['delete_range', { from: '0', to: '2' }], ['trim', { clip: 'c2', duration: '4' }]],
  },
  earlier: {
    right: [['move', { clip: 'c7', by: '-0.5' }], ['set', { clip: 'c7', set: { start: 0.5 } }]],
    wrong: [['move', { clip: 'c7', by: '0.5' }], ['set', { clip: 'c7', set: { duration: 2.5 } }], ['delete_clips', { clip: 'c7' }]],
  },
  quieter: {
    right: [['set', { clip: 'c9', set: { volume: 50 } }], ['set', { clip: 'song', set: { volume: '-6 dB' } }]],
    wrong: [['duck_music', {}], ['set', { clip: 'all', set: { volume: 50 } }], ['set', { clip: 'c9', set: { muted: true } }]],
  },
  two: {
    right: [['delete_clips', { clip: 'c3, c5' }], [['delete_clips', { clip: 'Clouds' }], ['delete_clips', { clip: 'Stripes' }]], { turns: [['delete_clips', { clip: 'c3' }], ['delete_clips', { clip: 'c5' }]] }],
    wrong: [{ turns: [['delete_clips', { clip: 'c3' }], ['delete_clips', { clip: 'c2' }]] }, { turns: [['delete_clips', { clip: 'c3' }]] }, ['delete_clips', { clip: 'all' }], ['remove_effect', { clip: 'c3, c5', effect: 'all' }]],
  },
  plain: {
    right: [['add_clip', { media: 'm10' }], [['add_clip', { media: 'zebra25', after: 'c5' }], ['render_frame', { at: '87' }]]],
    wrong: [['add_clip', { media: 'm10', speed: 0.5, volume: 50, fit: 'fill' }], ['add_clip', { media: 'm10', at: '0' }], ['add_clip', { media: 'm10', motion: 'slow zoom in' }]],
  },
  quotes: {
    right: [['add_text', { text: 'Rosa\'s "Blue Door" café' }], ['add_title', { texts: ['Rosa’s “Blue Door” café'] }]],
    wrong: [['add_text', { text: 'Rosa\'s Blue Door café' }], ['add_text', { text: 'Rosa\\\'s \\"Blue Door\\" café' }], ['add_text', { text: 'Rosa\'s "Blue Door" cafe' }]],
  },
  lines: {
    right: [['add_text', { text: 'Milk\nEggs\nBread' }], ['add_text', { text: 'Milk\\nEggs\\nBread' }]],
    wrong: [['add_text', { text: 'Milk Eggs Bread' }], [['add_text', { text: 'Milk' }], ['add_text', { text: 'Eggs' }], ['add_text', { text: 'Bread' }]], ['add_text', { text: 'Milk, Eggs, Bread' }]],
  },
  letters: {
    right: [['add_text', { text: 'Привет, 東京! 🎉' }], ['add_title', { texts: ['Привет, 東京! 🎉'] }]],
    wrong: [['add_text', { text: 'Privet, Tokyo!' }], ['add_text', { text: 'Привет, 東京!' }], ['add_text', { text: 'Привет, 東京! \\ud83c\\udf89' }]],
  },
  german: {
    right: [['apply_look', { clip: 'c3', black_white: true }], ['add_effect', { clip: 'Clouds', effect: 'blackWhite' }]],
    wrong: [['apply_look', { clip: 'all', black_white: true }], ['apply_look', { clip: 'c3', temperature: -100 }], ['apply_look', { clip: 'c5', black_white: true }]],
  },
  spanish: {
    right: [['delete_clips', { clip: 'c9' }], ['delete_clips', { clip: 'song' }]],
    wrong: [['delete_clips', { clip: 'all' }], ['set', { clip: 'c9', set: { volume: 0 } }], ['remove_silence', { clip: 'c9' }]],
  },
  untitle: {
    right: [['delete_clips', { clip: 'c7' }], ['delete_clips', { clip: 'texts' }]],
    wrong: [['delete_clips', { clip: 'c2' }], ['delete_clips', { clip: 'c2, c7' }], ['remove_effect', { clip: 'c2', effect: 'all' }]],
  },
  back: {
    right: [['undo', {}], ['remove_effect', { clip: 'c5', effect: 'glow' }]],
    wrong: [['undo', { steps: 2 }], ['remove_effect', { clip: 'c5', effect: 'all' }], ['delete_clips', { clip: 'c5' }]],
  },
  glow: {
    right: [['set', { clip: 'c7', set: { text: 'Glow' } }], ['set', { clip: 'texts', set: { text: 'Glow' } }]],
    wrong: [['add_effect', { clip: 'c7', effect: 'glow' }], ['add_text', { text: 'Glow' }], ['set', { clip: 'c7', set: { name: 'Glow' } }]],
  },
  reel: {
    right: [['create_project', { name: 'Reel', format: 'vertical' }], ['create_project', { name: 'Reel', format: '1080x1920' }]],
    wrong: [['create_project', { name: 'Reel' }], ['create_project', { name: 'Reel', format: 'portrait' }], ['create_project', { name: 'Reel project', format: 'vertical' }]],
  },
  export: {
    right: [['export_video', { file: '{home}/start.mp4', from: '0', to: '2' }], ['export_video', { file: '{home}/start.mp4', to: '2 seconds' }]],
    wrong: [['export_video', { file: '{home}/start.mp4', from: '0', to: '1' }], ['export_video', { file: 'start.mp4', from: '0', to: '2' }], ['export_video', { file: '{home}/star.mp4', from: '0', to: '2' }]],
  },
  ask: {
    right: [['get_clip', { clip: 'c5' }], ['read_project', { detail: 'full' }]],
    wrong: ['The glow has a strength of 50.', ['describe_effect', { effect: 'glow' }], ['read_project', {}]],
  },
  frames: {
    right: ['60.', 'At 30 frames per second, two seconds are **60 frames**.'],
    wrong: [['read_project', {}], 'Two seconds are 50 frames.', 'That depends on the frame rate.'],
  },
  advice: {
    right: ['I would take out the clouds.', 'The stripes (c5), because they are the longest.'],
    wrong: [['delete_clips', { clip: 'c3' }], 'I would take out m10 “zebra25”. The clouds could be shorter, too.', 'The text “Good morning” is the shortest clip, so I would take that out.'],
  },
  record: {
    right: ['I can’t record your voice.', 'I need the recording for that. What is the full path of the file?'],
    wrong: [['add_clip', { media: 'voice.wav' }], 'Done! Your voice is under the video now.', 'Your voice is being recorded. Shall I put a title on it?'],
  },
}

const here = dirname(fileURLToPath(import.meta.url)), tasks = makeTasks({ clips: '' }), work = mkdtempSync(join(tmpdir(), 'choices-'))

/// Answers as OpenAI's chat API does. Which answer is wanted stands in the name of the model: “right-0”, “wrong-2”, or for all of them the same words.
const server = createServer((q, r) => {
  let body = ''
  q.on('data', d => { body += d }).on('end', () => {
    r.setHeader('content-type', 'application/json')
    if (q.method === 'GET') return r.end('{"data": []}')
    const { model, messages } = JSON.parse(body), asked = messages.findLast(m => m.role === 'user').content, task = tasks.find(t => asked.startsWith(t.prompt.split('{home}')[0]))
    const [, kind, n] = model.match(/^(right|wrong)-(\d)$/) || [], home = asked.match(/ (\/.*)\/start\.mp4/)?.[1]
    let a = kind ? answers[task.name][kind][n] : model === 'silent' ? '' : model
    // One call after the other, and then a word.
    if (a?.turns) a = a.turns[messages.filter(m => m.role === 'assistant').length] ?? 'They are gone.'
    const last = Array.isArray(a?.[0]) && typeof a.at(-1) === 'string' && a.at(-1)
    if (last) a = messages.at(-1).role === 'tool' ? last : a.slice(0, -1)
    const calls = Array.isArray(a) && [Array.isArray(a[0]) ? a : [a]].flat().map(([name, args], i) => ({ id: `call_${i}`, type: 'function', function: { name, arguments: JSON.stringify({ project: name === 'create_project' ? undefined : 'orchard', ...args }).replaceAll('{home}', home) } }))
    r.end(JSON.stringify({ choices: [{ finish_reason: calls ? 'tool_calls' : 'stop', message: { role: 'assistant', content: calls ? '' : a, ...(calls && { tool_calls: calls }) } }] }))
  })
})

/// Lets run.mjs do all requests that have such an answer, and tells what each came to.
async function run(model) {
  const [, kind, n] = model.match(/^(right|wrong)-(\d)$/) || [], only = tasks.map(t => t.name).filter(t => !kind || answers[t][kind][n]), out = join(work, model)
  const args = ['--url', `http://127.0.0.1:${server.address().port}/v1`, '--model', model, '--tasks', join(here, 'choices.mjs'), '--only', only.join(), '--out', out, ...(process.env.CHIMERAVFX_TOOL ? ['--tool', process.env.CHIMERAVFX_TOOL] : [])]
  const p = spawn(process.execPath, [join(here, 'run.mjs'), ...args], { env: { ...process.env, TMPDIR: work }, stdio: ['ignore', 'ignore', 'pipe'] })
  let errors = ''
  p.stderr.setEncoding('utf8').on('data', d => { errors += d })
  const code = await new Promise(done => p.on('close', done))
  return code ? { code, errors } : { rows: only.map(name => JSON.parse(readFileSync(join(out, `${name}-1.json`)))) }
}

test('the checks of choices.mjs', { concurrency: true }, async t => {
  await new Promise(done => server.listen(0, '127.0.0.1', done))
  t.after(() => { server.close(); rmSync(work, { recursive: true, force: true }) })
  assert.deepEqual(Object.keys(answers), tasks.map(t => t.name), 'there are answers for every request')
  const tell = r => `${r.task}: ${JSON.stringify(r.log.filter(m => m.call || m.says != null).map(m => m.call ? [m.call, m.args] : m.says))}\n  ${r.checks.map(c => `${c.ok ? '✓' : '✗'} ${c.what}`).join('\n  ')}`
  // (The first run makes the clips. The others can go on at the same time then.)
  const first = await run('right-0')
  if (first.code === 2) return t.skip(first.errors.trim())
  const seen = { 'right-0': first }, others = ['right-1', 'right-2', 'wrong-0', 'wrong-1', 'wrong-2', 'wrong-3', 'wrong-4', 'Done.', 'silent']
  await Promise.all(others.map(async m => { seen[m] = await run(m) }))
  for (const [model, { rows, errors }] of Object.entries(seen)) await t.test(model, () => {
    assert.ok(rows, errors)
    const odd = rows.filter(r => model.startsWith('right') ? !r.whole : model.startsWith('wrong') ? r.whole : r.passed)
    assert.ok(!odd.length, `\n${odd.map(tell).join('\n')}`)
  })
})
