// The harness itself, tested without a model and without chimeraedit: the model is a script, and the MCP server is this file, too.
//
//   node --test scripts/tool-calls/*.test.mjs

import assert from 'node:assert/strict'
import { spawn } from 'node:child_process'
import { existsSync, mkdtempSync, readFileSync, realpathSync, rmSync, writeFileSync } from 'node:fs'
import { homedir, tmpdir } from 'node:os'
import { dirname, join } from 'node:path'
import { createInterface } from 'node:readline'
import { after, describe, test } from 'node:test'
import { fileURLToPath } from 'node:url'
import { fakeModel } from './fake-model.mjs'

const self = fileURLToPath(import.meta.url), here = dirname(self), mac = process.platform === 'darwin'
if (process.argv[2] === 'serve') serve(process.argv[3]); else tests()

// MARK: The server

/// An MCP server with a few tools and, if `how` says so, bad habits.
function serve(how) {
  if (how === 'gone') { console.error('no license found'); process.exit(3) }
  if (how === 'stubborn') { process.on('SIGTERM', () => {}); setTimeout(() => process.exit(), 60000) }
  const tool = (name, argument) => ({ name, description: `${name}, for a test`, inputSchema: { type: 'object', properties: argument ? { [argument]: { type: 'string' } } : {} } })
  const say = m => process.stdout.write(JSON.stringify({ jsonrpc: '2.0', ...m }) + '\n'), text = (text, isError = false) => ({ content: [{ type: 'text', text }], isError })
  const tools = {
    weather: a => a.city ? text(`${a.city}: 21 degrees`) : text('Which city?', true),
    save: a => { try { writeFileSync(a.file.replace(/^~/, homedir()), 'x'); return text(`Saved ${a.file.replace(/^~/, homedir())}`) } catch (e) { return text(e.code, true) } },
    visit: a => fetch(a.url).then(r => text(`It says ${r.status}`), e => text(e.cause?.code || e.message, true)),
    number: () => text(String(process.pid)),
    die: () => process.exit(3),
  }
  let answered = null
  createInterface({ input: process.stdin }).on('line', async l => {
    const { id, method, params, result } = JSON.parse(l)
    if (!method) return answered?.(result)
    if (method === 'initialize') return say({ id, result: { protocolVersion: params.protocolVersion, capabilities: { tools: {} }, serverInfo: { name: 'test', version: '1' }, instructions: 'Ask for one city at a time.' } })
    if (method === 'tools/list') {
      if (how === 'locked') return say({ id, error: { code: -32000, message: 'the database is locked' } })
      const all = [tool('weather', 'city'), tool('save', 'file'), tool('visit', 'url'), tool('number'), tool('die')], from = Number(params.cursor || 0)
      return say({ id, result: { tools: all.slice(from, from + 2), ...(from + 2 < all.length && { nextCursor: String(from + 2) }) } })
    }
    if (method !== 'tools/call') return
    // A server may ask, too, and it counts for itself: its question can have the number of the call that waits.
    if (how === 'asks') { say({ id, method: 'ping' }); await new Promise(done => { answered = done }) }
    say({ id, result: await tools[params.name](params.arguments) })
  })
}

// MARK: The tests

function tests() {
  const temp = realpathSync(mkdtempSync(join(tmpdir(), 'tool-calls-test-'))), folders = [], tasks = join(temp, 'tasks.mjs')
  after(() => rmSync(temp, { recursive: true, force: true }))
  writeFileSync(tasks, `const call = ({ log }) => [log.some(m => m.call && !m.bad), 'a call worked']
export default () => [
  { name: 'weather', prompt: 'What is the weather in Lisbon?', check: r => [call(r), [/21/.test(r.final), 'it says 21']] },
  { name: 'first', prompt: 'What is the weather in Lisbon?', steps: 1, check: r => [call(r)] },
  { name: 'choice', prompt: 'What is the weather in Lisbon?', steps: 3, over: log => log.some(m => m.call === 'weather'), check: r => [call(r)] },
  { name: 'nothing', prompt: 'What is the weather in Lisbon?', check: () => [] },
  { name: 'before', prompt: 'What is the weather in Lisbon?', setup: [['number', {}]], before: async ({ call }) => (await call('weather', { city: 'Rome' })).text, check: r => [call(r), [r.before === 'Rome: 21 degrees', 'it gets ' + r.before]] },
]`)

  const node = (...args) => new Promise(done => {
    const p = spawn(process.execPath, args, { env: { ...process.env, TMPDIR: temp }, timeout: 40000, killSignal: 'SIGKILL' })
    let text = ''
    for (const s of [p.stdout, p.stderr]) s.setEncoding('utf8').on('data', d => { text += d })
    p.on('close', code => done({ code, text }))
  })
  /// What becomes of a task when the model says `turns`.
  const run = async (turns, { how = 'well', task = 'weather', more = [] } = {}) => {
    const model = await fakeModel(turns), began = Date.now()
    const r = await node(join(here, 'run.mjs'), '--url', `${model.address}/v1`, '--server', `"${process.execPath}" "${self}" serve ${how}`, '--tasks', tasks, '--only', task, ...more)
    model.close()
    const folder = r.text.match(/Everything is in (.*)/)?.[1], file = f => JSON.parse(readFileSync(join(folder, f)))
    if (folder) folders.push(folder)
    return { ...r, asked: model.asked, address: model.address, folder, seconds: (Date.now() - began) / 1000, report: folder && existsSync(join(folder, 'report.json')) ? file('report.json') : [], log: folder && existsSync(join(folder, `${task}-1.json`)) ? file(`${task}-1.json`).log : [] }
  }
  const calls = (name, args) => ({ calls: [{ name, arguments: args }] }), lisbon = calls('weather', { city: 'Lisbon' }), done = { says: 'It is 21 degrees.' }

  describe('the harness', { concurrency: 6 }, () => {
    test('a call and an answer', async () => {
      const r = await run([lisbon, done])
      assert.match(r.text, /5 tools, .*\nPASS  weather: 2 of 2 checks, 1 calls \(0 errors\)/)
      assert.equal(r.code, 0)
      assert.equal(r.report[0].whole, true)
      const [first, second] = r.asked
      assert.deepEqual(first.tools.map(t => t.function.name), ['weather', 'save', 'visit', 'number', 'die'])
      assert.equal(first.tools[0].type, 'function')
      assert.equal(first.tools[0].function.parameters.properties.city.type, 'string')
      assert.match(first.messages[0].content, /Ask for one city at a time/)
      assert.deepEqual(second.messages.at(-1), { role: 'tool', tool_call_id: second.messages.at(-2).tool_calls[0].id, content: 'Lisbon: 21 degrees' })
    })
    test('it says so and does nothing', async () => {
      const r = await run([done])
      assert.match(r.text, /FAIL  weather: 1 of 2 checks, 0 calls[^]*✗ a call worked[^]*Of 1 runs 1 ended as if all was done/)
      assert.equal(r.code, 0)
    })
    test('no check is no success', async () => assert.match((await run([lisbon, done], { task: 'nothing' })).text, /FAIL  nothing: 0 of 0/))
    test('only the first thing it does', async () => {
      const r = await run([lisbon, done], { task: 'first' })
      assert.match(r.text, /PASS  first: 1 of 1 checks, 1 calls/)
      assert.equal(r.asked.length, 1)
      // The harness ended it: how it ended says nothing about the model.
      assert.doesNotMatch(r.text, /without a word|not finished/)
    })
    test('a task that says itself when it is over', async () => {
      const [look, never] = await Promise.all([run([calls('number', {}), lisbon, done], { task: 'choice' }), run(Array(4).fill(calls('number', {})), { task: 'choice' })])
      assert.match(look.text, /PASS  choice: 1 of 1 checks, 2 calls/)
      assert.equal(look.asked.length, 2)
      assert.equal(never.asked.length, 3)
    })
    test('a task that remembers how it was before', async () => {
      const r = await run([lisbon, done], { task: 'before' })
      assert.match(r.text, /PASS  before: 2 of 2 checks, 1 calls/)
      assert.equal(r.asked[0].messages.length, 2)
    })
    test('arguments that are no JSON', async () => {
      const r = await run([calls('weather', '{"city": "Lisb'), lisbon, done])
      assert.match(r.text, /PASS  weather: 2 of 2 checks, 2 calls \(1 errors\)/)
      const [said, told] = r.asked[1].messages.slice(-2)
      assert.equal(said.tool_calls[0].function.arguments, '{}')
      assert.match(told.content, /not valid JSON: \{"city": "Lisb/)
    })
    test('an empty reply is asked about once', async () => {
      const [once, twice] = await Promise.all([run([{ thinks: 'It is 21 degrees.' }, lisbon, done]), run([lisbon, {}, {}])])
      assert.match(once.text, /PASS  weather: .*, one empty reply/)
      assert.match(once.asked[1].messages.at(-1).content, /Your last message was empty/)
      assert.match(twice.text, /FAIL  weather: .*, ended without a word[^]*and 1 without a word/)
    })
    test('a call that is only text, and an end in the middle', async () => {
      const [text, cut, never] = await Promise.all([run([{ says: '<tool_call>{"name": "weather", "arguments": {"city": "Lisbon"}}</tool_call>' }]), run([lisbon, { says: 'It is 21', cut: true }]), run([lisbon], { more: ['--steps', '3'] })])
      assert.match(text.text, /FAIL .*wrote its call as text/)
      assert.match(cut.text, /FAIL  weather: 2 of 2 checks.*ran out of tokens/)
      assert.match(never.text, /FAIL .* 3 calls .*not finished after 3 turns/)
    })
    test('what the model can do nothing about is tried again and not counted', async () => {
      const [once, always, dead] = await Promise.all([run([{ fails: 500 }, lisbon, done]), run([{ fails: 503 }]), run([calls('die'), done], { how: 'well' })])
      assert.match(once.text, /----  weather: no result: the model server says 500[^]*PASS  weather/)
      assert.equal(once.code, 0)
      for (const r of [always, dead]) { assert.match(r.text, /1 more have no result/); assert.equal(r.code, 1); assert.equal(r.report[0].broken, true); assert.doesNotMatch(r.text, /PASS|FAIL/) }
      assert.match(dead.text, /The MCP server ended \(3\)\. That was during die/)
      assert.ok(dead.seconds < 20)
    })
    test('an answer without a single token comes from the server, not from the model', async () => {
      const [once, middle] = await Promise.all([run([{ lost: true }, lisbon, done]), run([lisbon, { lost: true }])])
      assert.match(once.text, /----  weather: no result: the model server answered with nothing at all[^]*PASS  weather: 2 of 2 checks, 1 calls/)
      assert.equal(once.code, 0)
      assert.match(middle.text, /1 more have no result/)
      assert.doesNotMatch(middle.text, /PASS|FAIL|one empty reply/)
    })
    test('servers that are strange', async () => {
      const [asks, stubborn, locked, gone, none] = await Promise.all([run([lisbon, done], { how: 'asks' }), run([calls('number'), done], { how: 'stubborn' }), run([done], { how: 'locked' }), run([done], { how: 'gone' }), node(join(here, 'run.mjs'), '--server', 'there-is-no-such-server', '--tasks', tasks, '--url', 'http://127.0.0.1:9')])
      assert.match(asks.text, /PASS/)
      assert.match(stubborn.text, /PASS/)
      assert.throws(() => process.kill(Number(stubborn.log.find(m => m.call).result), 0), { code: 'ESRCH' })
      assert.match(locked.text, /doesn't list its tools: the database is locked/)
      assert.match(gone.text, /didn't start\..*\(3\)\. no license found/)
      assert.match(none.text, /No model server answers at http:\/\/127\.0\.0\.1:9 /)
      for (const r of [locked, gone, none]) { assert.equal(r.code, 2); assert.doesNotMatch(r.text, /\n\s+at /) }
    })
    test('its home is a folder of the harness', async () => {
      const r = await run([calls('save', { file: '~/Movies/holiday.txt' }), calls('save', { file: join(temp, 'tool-calls/clips/coast.mp4') }), done])
      const [home, clips] = r.log.filter(m => m.call)
      assert.ok(home.result.startsWith(`Saved ${r.folder}/weather-1/`), home.result)
      if (mac) assert.match(clips.result, /EPERM/)
      assert.equal(existsSync(join(r.folder, 'weather-1')), false)
    })
    test('without the network', { skip: !mac }, async () => {
      const other = await fakeModel([done]), visit = calls('visit', { url: `${other.address}/v1/models` })
      const [open, shut] = await Promise.all([run([visit, done]), run([visit, done], { more: ['--offline'] })])
      other.close()
      assert.equal(open.log.find(m => m.call).result, 'It says 200')
      assert.equal(shut.log.find(m => m.call).bad, true)
    })
    test('thinking is turned off in the way the server knows', async () => {
      const r = await run([{ fails: 400 }, lisbon, done], { more: ['--no-think'] })
      assert.match(r.text, /PASS/)
      assert.deepEqual(r.asked.map(b => [b.reasoning_effort, b.chat_template_kwargs.enable_thinking]), [['none', false], [undefined, false], [undefined, false]])
    })
    test('the example, with calls that go wrong', async () => {
      const r = await run([lisbon, calls('get_weather', {}), calls('get_weather', { city: 'Rome' }), calls('get_weather', { city: 'Lisbon' }), done], { more: ['--server', `"${process.execPath}" "${join(here, 'example/server.mjs')}"`, '--tasks', join(here, 'example/tasks.mjs')] })
      assert.deepEqual(r.log.filter(m => m.call).map(m => m.result), ['There is no tool “weather”. There is: get_weather', 'Which city? Send its name as “city”: {"city": "Lisbon"}', 'Nothing is known about “Rome”. There is: Lisbon', 'Lisbon: sunny, 21 °C'])
      assert.match(r.text, /PASS  weather: 2 of 2 checks, 4 calls \(3 errors\)/)
    })
    test('options that make no sense', async () => {
      const wrong = [[['--only', 'wether'], /no task “wether”\. There are: weather, first/], [['--repeat', 'many'], /needs a number/], [['--steps', '0'], /needs a number/], [['--modle', 'x'], /no option “--modle”/], [['--read', 'nowhere.json'], /no file nowhere\.json/]]
      for (const [r, words] of await Promise.all(wrong.map(async ([more, words]) => [await run([done], { more }), words]))) { assert.match(r.text, words); assert.equal(r.code, 2) }
      const r = await node(join(here, 'run.mjs'), '--server', 'x')
      assert.match(r.text, /needs --tasks/)
    })
    test('reading a run', async () => {
      const r = await run([{ thinks: 'I look it up.', says: 'One moment.', ...lisbon }, done]), told = await node(join(here, 'run.mjs'), '--read', join(r.folder, 'weather-1.json'))
      assert.match(told.text, /\(thinks: I look it up\.\)\n“One moment\.”\n→ weather \{"city":"Lisbon"\}\n    Lisbon: 21 degrees\n“It is 21 degrees\.”\n\n✓ a call worked\n✓ it says 21/)
    })
  })

  test('no two measurements had the same folder', () => assert.equal(new Set(folders).size, folders.length))

  test('the model that is a script, streamed', async () => {
    const said = '{"city": "Lisb', model = await fakeModel([{ thinks: 'Let me look.', says: 'One moment, please 🌍.', ...calls('weather', said) }, lisbon])
    const ask = (path, messages) => fetch(model.address + path, { method: 'POST', body: JSON.stringify({ model: 'fake', stream: true, messages }) }).then(r => r.text())
    const parts = (await ask('/v1/chat/completions', [])).split('\n\n').filter(l => l.startsWith('data: {')).map(l => JSON.parse(l.slice(6)).choices[0]), all = f => parts.map(p => f(p.delta) || '').join('')
    assert.equal(all(d => d.tool_calls?.[0].function.arguments), said)
    assert.equal(all(d => d.content), 'One moment, please 🌍.')
    assert.equal(all(d => d.reasoning_content), 'Let me look.')
    assert.equal(parts.at(-1).finish_reason, 'tool_calls')
    const lines = (await ask('/api/chat', [{ role: 'assistant', content: '' }])).trim().split('\n').map(l => JSON.parse(l))
    assert.deepEqual(lines.find(l => l.message.tool_calls).message.tool_calls, [{ id: 'call_1_0', function: { index: 0, name: 'weather', arguments: { city: 'Lisbon' } } }])
    assert.equal(lines.at(-1).done, true)
    model.close()
  })

  test('the model that is a script, chat after chat', async () => {
    const kept = [], model = await fakeModel([calls('weather', '{"city": "Lisb'), { says: '' }, { fails: 500 }, done], 0, b => kept.push(b))
    const send = (path, body, method = 'POST') => fetch(model.address + path, { method, body: body && JSON.stringify(body) }), user = { role: 'user', content: 'Lisbon?' }, answer = { role: 'assistant', content: '' }
    // How each turn is answered: with a call, with words, or with an error. An app goes on when it got an answer, and tries again when it didn't.
    const chat = async (path, first) => {
      const talk = [user], got = []
      for (let i = 0; i < 4; i++) {
        const r = await send(path, { messages: talk, stream: false }), j = await r.json(), m = j.message || j.choices?.[0].message
        got.push(m ? m.tool_calls ? 'call' : m.content : r.status)
        if (m) talk.push(answer, user)
      }
      assert.deepEqual(got, [first, '', 500, 'It is 21 degrees.'], path)
    }
    for (let i = 0; i < 3; i++) await chat('/v1/chat/completions', 'call')
    // Over Ollama's API the arguments are read before they are sent, so it fails there.
    for (let i = 0; i < 2; i++) await chat('/api/chat', 500)
    // A call that nobody can read must not come back.
    const back = sent => send('/v1/chat/completions', { messages: [user, { ...answer, tool_calls: [{ id: '1', type: 'function', function: { name: 'weather', arguments: sent } }] }] })
    assert.deepEqual([(await back('{"city": "Lisb')).status, (await back('{}')).status], [400, 200])
    // Whatever else it is asked, it goes on.
    const others = [['/api/generate', { model: 'fake', keep_alive: -1 }, 'POST', 200], ['/api/delete', { model: 'fake' }, 'DELETE', 404], ['/v1/chat/completions', null, 'POST', 400], ['/', null, 'HEAD', 400], ['/v1/chat/completions', null, 'OPTIONS', 204], ['/v1/models', null, 'GET', 200]]
    for (const [path, body, method, status] of others) assert.equal((await send(path, body, method)).status, status, `${method} ${path}`)
    assert.deepEqual(kept, model.asked)
    model.close()
  })

  test('answers with nothing in them, whether an app keeps them or asks again', async () => {
    const model = await fakeModel([{ lost: true }, calls('number'), { lost: true }, { lost: true }, done])
    for (const path of ['/v1/chat/completions', '/api/chat']) for (const keeps of [false, true, false]) {
      const talk = [{ role: 'user', content: 'Which number?' }], got = []
      for (let i = 0; i < 5; i++) {
        const j = await (await fetch(model.address + path, { method: 'POST', body: JSON.stringify({ messages: talk, stream: false }) })).json(), m = j.message || j.choices[0].message, tokens = j.usage?.prompt_tokens ?? j.prompt_eval_count ?? 0
        got.push(tokens ? m.tool_calls ? 'call' : m.content : 'nothing')
        if (tokens || keeps) talk.push({ role: 'assistant', content: m.content })
      }
      assert.deepEqual(got, ['nothing', 'call', 'nothing', 'nothing', 'It is 21 degrees.'], `${path} ${keeps}`)
    }
    model.close()
  })
}
