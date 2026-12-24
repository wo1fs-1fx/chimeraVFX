#!/usr/bin/env node
// Lets a local model work with the tools of an MCP server, and checks what came of it: chimeraEDIT's tools with eight editing jobs, or another
// server with tasks of its own. docs/TOOL-CALLS.md tells more.
//
//   node scripts/tool-calls/run.mjs --model qwen3.5:2b
//   node scripts/tool-calls/run.mjs --model qwen3.5:2b --server "node my-server.mjs" --tasks my-tasks.mjs
//
// It needs Node 18 or newer, and a server that speaks OpenAI's chat API with tools and gives the model 32,768 tokens of context: Ollama
// (OLLAMA_CONTEXT_LENGTH=32768), llama.cpp (llama-server --jinja -c 32768), LM Studio, vLLM. Without --server it also needs a chimeraedit: built
// here with "swift build --product chimeraedit", on a Mac only, or installed.
//
//   --url http://127.0.0.1:11434/v1   where the model is served; this is Ollama's address
//   --only looks,grade                some of the tasks; --list shows all of them
//   --repeat 3                        each task that often: one run says little about a small model
//   --tools basic                     the tools of chimeraedit it is shown: basic, full (as usual), all, or names with commas
//   --tool path/to/chimeraedit         another build of it; without this the newest one that was built here
//   --tasks my-tasks.mjs              other tasks: scripts/tool-calls/choices.mjs has 27 single choices, two or three minutes a round
//   --server "node my-server.mjs"     another MCP server on standard input and output
//   --offline                         on a Mac: that server reaches neither the network nor other apps
//   --steps 40  --temperature 0.3  --no-think
//   --out folder                      where the results go; without it every measurement has a new folder
//   --keep                            keeps the projects and videos that were made, too (up to 50 MB for a task)
//   --read folder/looks-1.json        what a model did in one task, call by call
//
// A model may name any path it likes. So “~” is a temporary folder for the server, and on a Mac it runs in a sandbox that can't write anywhere else in
// /Users, /Applications and /opt or on other disks. That is all: it can still read every file, use the network and open apps, and on other systems
// there is no sandbox. Whatever a tool sends, buys or deletes elsewhere really happens. chimeraedit never talks to one that is open.
//
// It ends with 0 when every task was tried, whether the model did it or not, with 1 when some have no result, and with 2 when it couldn't begin.

import { spawn } from 'node:child_process'
import { existsSync, mkdirSync, readFileSync, realpathSync, rmSync, statSync, writeFileSync } from 'node:fs'
import http from 'node:http'
import https from 'node:https'
import { tmpdir } from 'node:os'
import { dirname, join, resolve } from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'
import { makeClips } from './clips.mjs'

const here = dirname(fileURLToPath(import.meta.url)), repo = resolve(here, '../..')
const options = { url: 'http://127.0.0.1:11434/v1', tools: 'full', steps: 40, temperature: 0.3, repeat: 1,
  model: '', only: '', tool: '', tasks: '', server: '', out: '', read: '', list: false, keep: false, offline: false, 'no-think': false }
for (let i = 2; i < process.argv.length; i++) {
  if (['-h', '--help'].includes(process.argv[i])) { console.log(readFileSync(fileURLToPath(import.meta.url), 'utf8').split('\n\nimport')[0].replace(/^(#!.*\n|\/\/ ?)/gm, '')); process.exit() }
  const [, name, value] = process.argv[i].match(/^--([^=]+)(?:=(.*))?$/s) || []
  if (!(name in options)) stop(`There is no option “${process.argv[i]}”. It takes: ${Object.keys(options).map(k => '--' + k).join(', ')}`)
  options[name] = typeof options[name] === 'boolean' ? true : value ?? process.argv[++i] ?? stop(`--${name} needs a value.`)
}
for (const k of ['steps', 'repeat', 'temperature']) if (!(Number(options[k]) >= (k === 'temperature' ? 0 : 1))) stop(`--${k} needs a number, not “${options[k]}”.`)
if (options.read) { read(options.read); process.exit() }

if (options.server && !options.tasks) stop('--server needs --tasks, too: the usual ones are for chimeraedit.')
const work = join(realpathSync(tmpdir()), 'tool-calls'), clips = join(work, 'clips'), file = options.tasks ? resolve(options.tasks) : join(here, 'tasks.mjs')
const { default: tasksWith, system } = await import(pathToFileURL(file).href).catch(e => stop(`${file} can't be used: ${e.message}`))
if (typeof tasksWith !== 'function') stop(`${file} has to export a function that returns the tasks: export default () => [{ name, prompt, check }]`)
const all = tasksWith({ clips }), only = options.only.split(',').map(s => s.trim()).filter(Boolean), odd = only.filter(n => !all.some(t => t.name === n))
if (options.list) { for (const t of all) console.log(`${t.name}: ${t.prompt}\n`); process.exit() }
if (odd.length) stop(`There is no task “${odd.join('”, “')}”. There are: ${all.map(t => t.name).join(', ')}`)
const tasks = all.filter(t => !only.length || only.includes(t.name))

// MARK: The tools

function findTool() {
  if (options.tool) return existsSync(options.tool) ? resolve(options.tool) : stop(`There is no tool at ${options.tool}.`)
  // The newest of those built here: an old release build beside a new debug build would be measured without a word.
  const built = ['.build/release/chimeraedit', '.build/debug/chimeraedit', 'dist/chimeraEDIT.app/Contents/Helpers/chimeraedit'].map(p => join(repo, p)).filter(p => existsSync(p))
  const newest = built.sort((a, b) => statSync(b).mtimeMs - statSync(a).mtimeMs)[0], own = '/Applications/chimeraEDIT.app/Contents/Helpers/chimeraedit'
  return newest || (existsSync(own) ? own : stop(`There is no chimeraedit yet. ${process.platform === 'darwin' ? 'Build it: swift build --product chimeraedit' : 'It can only be built on a Mac. With --server and --tasks this works with any other MCP server.'}`))
}

const running = new Set()

/// A client of an MCP server that it starts: messages are lines of JSON on standard input and output. It can write into `home`, and into `more`.
class Server {
  constructor(home, ...more) {
    const user = join(home, 'user')
    for (const d of ['Movies', 'Desktop', 'Downloads', 'Documents']) mkdirSync(join(user, d), { recursive: true })
    const tool = options.server ? null : findTool()
    // (A path with spaces stands in quotes.)
    let command = tool ? [tool, '--offline', 'mcp', '--tools', options.tools] : [...options.server.matchAll(/"([^"]*)"|'([^']*)'|(\S+)/g)].map(m => m[1] ?? m[2] ?? m[3])
    if (process.platform === 'darwin') {
      const list = folders => folders.map(f => ` (subpath ${JSON.stringify(f)})`).join(''), shut = options.offline ? '(deny network*)(deny appleevent-send)(deny lsopen)' : ''
      command = ['/usr/bin/sandbox-exec', '-p', `(version 1)(allow default)(deny file-write*${list(['/Users', '/Volumes', '/Applications', '/opt', work])})(allow file-write*${list([home, ...more])})${shut}`, ...command]
    }
    const env = { ...process.env, HOME: user, CFFIXED_USER_HOME: user, CHIMERAEDIT_HOME: home }
    for (const k in env) if (/^XDG_/.test(k)) delete env[k]
    // (Inside the app the tool has its own.)
    if (tool && !tool.includes('.app/')) env.CHIMERAEDIT_RESOURCES ??= join(repo, 'Resources')
    this.process = spawn(command[0], command.slice(1), { env, stdio: ['pipe', 'pipe', 'pipe'] })
    this.next = 1; this.waiting = new Map(); this.errors = ''; this.ended = null
    running.add(this.process)
    let rest = ''
    this.process.stdout.setEncoding('utf8').on('data', d => {
      rest += d
      for (let i; (i = rest.indexOf('\n')) >= 0; rest = rest.slice(i + 1)) {
        let m; try { m = JSON.parse(rest.slice(0, i)) } catch { continue }
        if (m?.method) { if (m.id != null) this.send({ id: m.id, ...(m.method === 'ping' ? { result: {} } : { error: { code: -32601, message: `There is no ${m.method} here.` } }) }); continue }
        this.waiting.get(m?.id)?.(m)
        this.waiting.delete(m?.id)
      }
    })
    this.process.stderr.setEncoding('utf8').on('data', d => { this.errors = (this.errors + d).slice(-3000) })
    const end = why => { running.delete(this.process); this.ended ??= `The MCP server ended (${why}). ${this.errors}`.trim(); for (const f of this.waiting.values()) f({ error: { message: this.ended } }); this.waiting.clear() }
    // (Its last words can come after it is gone.)
    this.process.on('close', end).on('error', e => end(e.message))
    this.process.stdin.on('error', () => {})
  }

  send(message) { this.process.stdin.write(JSON.stringify({ jsonrpc: '2.0', ...message }) + '\n') }

  ask(method, params, seconds = 180) {
    if (this.ended) return { error: { message: this.ended } }
    const id = this.next++
    return new Promise(done => {
      const late = setTimeout(() => { this.waiting.delete(id); done({ error: { message: `No answer to ${method} in ${seconds} seconds.` } }) }, seconds * 1000)
      this.waiting.set(id, m => { clearTimeout(late); done(m) })
      this.send({ id, method, params })
    })
  }

  async start() {
    const hello = await this.ask('initialize', { protocolVersion: '2025-06-18', capabilities: {}, clientInfo: { name: 'tool-calls', version: '1' } }, 30)
    if (hello.error) throw new Error(/sandbox_apply/.test(hello.error.message) ? 'This shell is in a sandbox already, and macOS allows none inside another. Run this from a shell without one.' : `The MCP server didn't start. ${hello.error.message}`)
    this.send({ method: 'notifications/initialized' })
    this.instructions = hello.result.instructions || ''
    this.tools = []
    for (let cursor; ;) {
      const { result, error } = await this.ask('tools/list', cursor ? { cursor } : {})
      if (error) throw new Error(`The MCP server doesn't list its tools: ${error.message}`)
      this.tools.push(...result.tools || [])
      if (!(cursor = result.nextCursor)) break
    }
    return this
  }

  /// Calls a tool. `text` is what the model gets to read, `bad` whether it is an error.
  async call(name, args) {
    const r = await this.ask('tools/call', { name, arguments: args })
    if (r.error) return { text: `Error: ${r.error.message}`, bad: true, pictures: 0 }
    const parts = r.result.content || [], text = parts.filter(p => p.type === 'text').map(p => p.text).join('\n')
    return { text, bad: !!r.result.isError, pictures: parts.filter(p => p.type === 'image').length }
  }

  end() {
    if (this.ended) return
    return new Promise(done => {
      const late = setTimeout(() => { this.process.kill('SIGKILL'); done() }, 3000)
      this.process.on('close', () => { clearTimeout(late); done() })
      this.process.stdin.end()
      this.process.kill()
    })
  }
}

// MARK: The model

/// Not with fetch: that gives up when nothing has come for five minutes, and a small model can think longer than that.
function ask(path, body, seconds) {
  const url = new URL(options.url.replace(/\/$/, '') + path)
  return new Promise((done, fail) => {
    const q = (url.protocol === 'https:' ? https : http).request(url, { method: body ? 'POST' : 'GET', headers: { 'content-type': 'application/json' }, signal: AbortSignal.timeout(seconds * 1000) }, r => {
      let text = ''
      r.setEncoding('utf8').on('data', d => { text += d }).on('error', fail).on('end', () => {
        if (r.statusCode >= 400) return fail(new Error(`the model server says ${r.statusCode}: ${text.slice(0, 500)}`))
        try { done(JSON.parse(text)) } catch { fail(new Error(`the model server sent no JSON: ${text.slice(0, 200)}`)) }
      })
    })
    q.on('error', e => fail(new Error(e.name === 'AbortError' || e.name === 'TimeoutError' ? `the model server didn't answer in ${seconds} seconds` : `the model server can't be reached: ${e.code || e.message}`))).end(body && JSON.stringify(body))
  })
}

async function chooseModel() {
  let names
  try { names = ((await ask('/models', null, 10)).data || []).map(m => m.id) } catch (e) { stop(`No model server answers at ${options.url} (${e.message}). Start one, or say where it is with --url.`) }
  if (!options.model) return names.length === 1 ? names[0] : stop(`Say which model with --model. There ${names.length ? `are: ${names.join(', ')}` : 'are none at ' + options.url}`)
  if (names.length && ![options.model, options.model + ':latest'].some(n => names.includes(n))) console.error(`${options.url} doesn't list a model “${options.model}”, only: ${names.join(', ')}`)
  return options.model
}

/// How thinking is turned off: Ollama knows the one name, llama.cpp and others the other. A server that refuses the first gets only the second.
const silent = { chat_template_kwargs: { enable_thinking: false } }, ways = options['no-think'] ? [{ reasoning_effort: 'none', ...silent }, silent] : [{}]

async function chat(messages, tools) {
  const body = { model: options.model, messages, tools, tool_choice: 'auto', temperature: Number(options.temperature), max_tokens: 6000 }
  try { return await ask('/chat/completions', { ...body, ...ways[0] }, 900) } catch (e) {
    if (ways.length < 2 || !/ says 4\d\d/.test(e.message)) throw e
    ways.shift()
    return chat(messages, tools)
  }
}

// MARK: One task

/// What a model sends that isn't JSON goes back to it as an empty call: some servers refuse a whole talk with such a thing in it.
function understood(c, id) {
  const { name, arguments: sent } = c.function
  try { return { id: c.id || id, name, sent: typeof sent === 'string' ? sent || '{}' : JSON.stringify(sent ?? {}), args: (typeof sent === 'string' ? JSON.parse(sent || '{}') : sent) ?? {} } } catch { return { id: c.id || id, name, sent: '{}', args: null, odd: sent } }
}

let current = null
process.on('exit', () => {
  for (const p of running) p.kill('SIGKILL')
  if (current && !options.keep) try { rmSync(current, { recursive: true, force: true }) } catch {}
})
for (const s of ['SIGINT', 'SIGTERM']) process.on(s, () => process.exit(130))

async function run(task, turn) {
  const name = `${plain(task.name)}-${turn}`, home = join(place, name), log = [], began = Date.now()
  rmSync(home, { recursive: true, force: true })
  mkdirSync(home)
  current = home
  const filled = x => JSON.parse(JSON.stringify(x).replaceAll('{home}', JSON.stringify(home).slice(1, -1)))
  let server, before, calls = 0, errors = 0, context = 0, written = 0, reminded = false, final = '', trouble = null, broken = false, checks = []
  const call = (name, args) => server.call(name, args)
  try {
    server = await new Server(home).start()
    for (const [name, args] of filled(task.setup || [])) {
      const r = await call(name, args)
      log.push({ setup: name, args, result: r.text })
      if (r.bad) throw new Error(`the setup failed: ${r.text}`)
    }
    // (What a task wants to remember of how it was. Its check gets it back.)
    before = await task.before?.({ home, call })
    const tools = server.tools.map(t => ({ type: 'function', function: { name: t.name, description: t.description, parameters: t.inputSchema } }))
    const messages = [{ role: 'system', content: `${system || 'You do what you are asked with the tools you have. Work until the job is finished, check your work, then say briefly what you did.'}\n\n${server.instructions}`.trim() }, { role: 'user', content: filled(task.prompt) }]
    for (let step = 1; ; step++) {
      // (A task can have `steps` of its own: 1 is for looking at nothing but the first thing a model does. With `over` it says itself when it is at its end.)
      if (task.over?.(log)) break
      if (step > (task.steps || options.steps)) { if (!task.steps) trouble = `not finished after ${options.steps} turns`; break }
      const j = await chat(messages, tools), { message, finish_reason } = j.choices[0], wanted = (message.tool_calls || []).map((c, i) => understood(c, `call_${step}_${i}`)), said = message.content?.trim() || ''
      const thoughts = message.reasoning || message.reasoning_content
      // A server whose graphics processor failed can say that all is well and send nothing, again and again. A model that has nothing to say has at least read what it was asked.
      if (!wanted.length && !said && !thoughts && j.usage && !j.usage.prompt_tokens && !j.usage.completion_tokens) throw new Error('the model server answered with nothing at all, not one token was read. If it goes on like that, start it anew.')
      context = Math.max(context, j.usage?.prompt_tokens || 0); written += j.usage?.completion_tokens || 0
      messages.push({ role: 'assistant', content: message.content || '', ...(wanted.length && { tool_calls: wanted.map(c => ({ id: c.id, type: 'function', function: { name: c.name, arguments: c.sent } })) }) })
      if (thoughts) log.push({ thinks: thoughts })
      if (wanted.length && said) log.push({ says: said })
      // Models that think often have the answer in their thoughts and send nothing. Without a word that would count as finished.
      if (!wanted.length && !said && finish_reason !== 'length' && !reminded) {
        reminded = true
        log.push({ reminded: 'The reply was empty.' })
        messages.push({ role: 'user', content: 'Your last message was empty. If you are done, say what you did. If not, go on with a tool.' })
        continue
      }
      if (!wanted.length) {
        final = message.content || ''
        log.push({ says: final })
        if (finish_reason === 'length') trouble = 'ran out of tokens'
        else if (/<tool_call>|<function=|"name"\s*:\s*"[\w.-]+"\s*,\s*"(arguments|parameters)"\s*:/.test(said)) trouble = 'wrote its call as text, so nobody made it'
        break
      }
      for (const c of wanted) {
        const r = c.args ? await call(c.name, c.args) : { text: `Error: The arguments are not valid JSON: ${String(c.odd).slice(0, 300)}`, bad: true, pictures: 0 }
        calls++
        if (r.bad) errors++
        log.push({ call: c.name, args: c.args ?? c.odd, bad: r.bad, result: r.text, pictures: r.pictures })
        if (server.ended) throw new Error(`${server.ended} That was during ${c.name}.`)
        messages.push({ role: 'tool', tool_call_id: c.id, content: (r.text || 'ok') + (r.pictures ? `\n[${r.pictures} picture(s) made; you can't see pictures, rely on the numbers]` : '') })
      }
    }
  } catch (e) { broken = true; trouble = `no result: ${e.message}` }
  if (!broken) try { checks = (await task.check({ home, final, log, call, before })).map(([ok, what]) => ({ ok: !!ok, what })) } catch (e) { checks = [{ ok: false, what: `The check itself failed: ${e.message}` }] }
  await server?.end()
  const passed = checks.filter(c => c.ok).length, whole = !broken && !trouble && passed > 0 && passed === checks.length
  const row = { task: task.name, turn, whole, passed, of: checks.length, calls, errors, seconds: Math.round((Date.now() - began) / 1000), context, written, reminded, silent: !trouble && !task.steps && !final.trim(), trouble, broken }
  writeFileSync(join(out, `${name}.json`), JSON.stringify({ model: options.model, server: options.server || `chimeraedit, tools ${options.tools}`, ...row, prompt: filled(task.prompt), checks, final, log, stderr: server?.errors }, null, 1))
  const title = `${task.name}${options.repeat > 1 ? ` ${turn}` : ''}`
  console.log(broken ? `----  ${title}: ${trouble}` : `${whole ? 'PASS' : 'FAIL'}  ${title}: ${passed} of ${checks.length} checks, ${calls} calls (${errors} errors), ${row.seconds} s, context ${context}${reminded ? ', one empty reply' : ''}${row.silent ? ', ended without a word' : ''}${trouble ? `, ${trouble}` : ''}`)
  for (const c of checks) if (!c.ok) console.log(`      ✗ ${c.what}`)
  if (!options.keep) rmSync(home, { recursive: true, force: true, maxRetries: 5 })
  current = null
  return row
}

// MARK: Reading a run, and ending

function read(file) {
  if (!existsSync(file)) stop(`There is no file ${file}.`)
  const r = JSON.parse(readFileSync(file)), inner = s => s.replaceAll('\n', '\n    ')
  console.log(`${r.task}, ${r.model}: ${r.passed} of ${r.of} checks\n\n${r.prompt}\n`)
  for (const m of r.log) {
    if (m.setup) console.log(`  (before it began: ${m.setup} ${JSON.stringify(m.args)})`)
    else if (m.call) console.log(`→ ${m.call} ${typeof m.args === 'string' ? m.args : JSON.stringify(m.args)}\n    ${m.bad ? '(error) ' : ''}${inner(m.result)}`)
    else if (m.thinks) console.log(`  (thinks: ${inner(m.thinks.trim())})`)
    else if (m.reminded) console.log(`  (${m.reminded} It was asked to go on.)`)
    else if (m.says != null) console.log(`“${m.says}”`)
  }
  console.log()
  for (const c of r.checks) console.log(`${c.ok ? '✓' : '✗'} ${c.what}`)
  if (r.trouble) console.log(`! ${r.trouble}`)
}

function stop(why) { console.error(why); process.exit(2) }
function plain(s) { return s.replace(/[^\w.-]+/g, '-').slice(0, 40) }

/// A folder for this measurement alone, so that none spoils another one, not even at the same time: “hydra-1.0”, “hydra-1.0-2”.
function ownFolder(name) {
  mkdirSync(work, { recursive: true })
  for (let n = 1; ; n++) {
    const f = join(work, n > 1 ? `${name}-${n}` : name)
    try { mkdirSync(f); return f } catch (e) { if (e.code !== 'EEXIST') throw e }
  }
}

// MARK: All of them

options.model = await chooseModel()
const place = ownFolder(plain(options.model)), out = options.out ? resolve(options.out) : place
mkdirSync(out, { recursive: true })
if (process.platform !== 'darwin') console.error('Nothing keeps the server from writing where a model tells it to: there is no sandbox for it on this system.')
try {
  mkdirSync(clips, { recursive: true })
  const home = join(place, 'first'), server = await new Server(home, clips).start()
  if (!server.tools.length) throw new Error('The MCP server has no tools.')
  console.log(`${server.tools.length} tools, ${JSON.stringify(server.tools).length} characters of definitions and ${server.instructions.length} of instructions, from ${options.server || findTool()}. Everything is in ${place}`)
  if (!options.server) await makeClips(clips, (name, args) => server.call(name, args))
  await server.end()
  rmSync(home, { recursive: true, force: true, maxRetries: 5 })
} catch (e) { stop(e.message) }
const rows = []
for (const task of tasks) for (let turn = 1; turn <= options.repeat; turn++) {
  // What isn't the model's fault doesn't count, and is tried once more.
  const r = await run(task, turn)
  rows.push(r.broken ? await run(task, turn) : r)
  writeFileSync(join(out, 'report.json'), JSON.stringify(rows, null, 1))
}
const good = rows.filter(r => !r.broken), sum = (list, f) => list.reduce((n, r) => n + f(r), 0), line = (name, list) =>
  `${name.padEnd(10)}  ${`${sum(list, r => r.passed)}/${sum(list, r => r.of)}`.padStart(7)}  ${`${sum(list, r => +r.whole)}/${list.length}`.padStart(5)}  ${String(sum(list, r => r.calls)).padStart(5)}  ${String(sum(list, r => r.errors)).padStart(6)}  ${String(sum(list, r => r.seconds)).padStart(7)}`
console.log(`\n${options.model}${options['no-think'] ? ', without thinking' : ''}\n${'task'.padEnd(10)}   checks  whole  calls  errors  seconds`)
for (const t of tasks) console.log(line(t.name, good.filter(r => r.task === t.name)))
if (tasks.length > 1) console.log(line('all', good))
if (options.repeat > 1) console.log(`\nChecks in each round: ${Array.from({ length: options.repeat }, (_, i) => sum(good.filter(r => r.turn === i + 1), r => r.passed)).join(', ')}.`)
// (Those with `steps` of their own were ended by the harness: how they ended says nothing about the model.)
const own = good.filter(r => !tasks.find(t => t.name === r.task).steps), mute = own.filter(r => r.silent).length, early = own.filter(r => !r.whole && !r.trouble && !r.silent).length
if (own.length) console.log(`Of ${own.length} runs ${early} ended as if all was done, though it wasn't, and ${mute} without a word.`)
if (good.length < rows.length) { console.log(`${rows.length - good.length} more have no result, because the setup, the MCP server or the model server failed. They aren't counted.`); process.exitCode = 1 }
if (out !== place && !options.keep) rmSync(place, { recursive: true, force: true })
console.log(`\nWhat it did, call by call: node scripts/tool-calls/run.mjs --read ${join(out, `${plain(tasks[0].name)}-1.json`)}`)
