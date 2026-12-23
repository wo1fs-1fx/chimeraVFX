#!/usr/bin/env node
// Lets a local model edit videos through chimeraVFX's tools, and checks what came of it. docs/TOOL-CALLS.md tells more.
//
//   node scripts/tool-calls/run.mjs --model qwen3.5:2b
//
// It needs node 18 or newer, a chimeravfx (built here with "swift build --product chimeravfx", or installed), and a server that speaks
// OpenAI's chat API with tools: Ollama, llama.cpp (llama-server --jinja), LM Studio, vLLM.
//
//   --url http://127.0.0.1:11434/v1   where the model is served; this is Ollama's address
//   --only looks,grade                some of the tasks; --list shows all of them
//   --repeat 3                        each task that often: one run says little about a small model
//   --tools basic                     the tools it is shown: basic, full (as usual), all, or names with commas
//   --tool path/to/chimeravfx         another build of the tool
//   --tasks my-tasks.mjs              other tasks
//   --server "node my-server.mjs"     another MCP server on standard input and output, with tasks of its own
//   --steps 40  --temperature 0.3  --no-think  --out folder
//   --read folder/looks-1.json        what a model did in one task, call by call
//
// Everything happens in a temporary folder of its own. A model may name any path it likes, so on a Mac the tool runs in a sandbox that can't
// write anywhere else in /Users or on other disks, and “~” leads into that folder. It never talks to a chimeraVFX that is open.

import { spawn } from 'node:child_process'
import { existsSync, mkdirSync, readFileSync, realpathSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { dirname, join, resolve } from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'
import { makeClips } from './clips.mjs'

const here = dirname(fileURLToPath(import.meta.url)), repo = resolve(here, '../..')
const options = { url: 'http://127.0.0.1:11434/v1', tools: 'full', steps: 40, temperature: 0.3, repeat: 1, tasks: join(here, 'tasks.mjs'),
  model: '', only: '', tool: '', server: '', out: '', read: '', list: false, 'no-think': false }
for (let i = 2; i < process.argv.length; i++) {
  const [, name, value] = process.argv[i].match(/^--([^=]+)(?:=(.*))?$/s) || []
  if (!(name in options)) stop(`There is no option “${process.argv[i]}”. It takes: ${Object.keys(options).map(k => '--' + k).join(', ')}`)
  options[name] = typeof options[name] === 'boolean' ? true : value ?? process.argv[++i] ?? stop(`--${name} needs a value.`)
}
if (options.read) { read(options.read); process.exit() }

const work = join(realpathSync(tmpdir()), 'chimeravfx-tool-calls'), clips = join(work, 'clips')
const { default: tasksWith, system } = await import(pathToFileURL(resolve(options.tasks)).href).catch(e => stop(`${resolve(options.tasks)} can't be used: ${e.message}`))
if (typeof tasksWith !== 'function') stop(`${resolve(options.tasks)} has to export a function that returns the tasks: export default () => [{ name, prompt, check }]`)
const all = tasksWith({ clips }), only = options.only.split(',').filter(Boolean)
if (options.list) { for (const t of all) console.log(`${t.name}: ${t.prompt}\n`); process.exit() }
const tasks = all.filter(t => !only.length || only.includes(t.name))
if (!tasks.length) stop(`There is no task “${options.only}”. There are: ${all.map(t => t.name).join(', ')}`)

// MARK: The tool

function findTool() {
  const places = [options.tool, join(repo, '.build/release/chimeravfx'), join(repo, '.build/debug/chimeravfx'), join(repo, 'dist/chimeraVFX.app/Contents/Helpers/chimeravfx'), '/Applications/chimeraVFX.app/Contents/Helpers/chimeravfx']
  const found = (options.tool ? places.slice(0, 1) : places.slice(1)).map(p => resolve(p)).find(existsSync)
  return found || stop(options.tool ? `There is no tool at ${options.tool}.` : 'There is no chimeravfx yet. Build it: swift build --product chimeravfx')
}

/// A client of an MCP server that it starts: messages are lines of JSON on standard input and output.
class Server {
  constructor(home) {
    const user = join(home, 'user')
    for (const d of ['Movies', 'Desktop', 'Downloads', 'Documents']) mkdirSync(join(user, d), { recursive: true })
    const tool = options.server ? null : findTool()
    let command = options.server ? options.server.split(' ').filter(Boolean) : [tool, '--offline', 'mcp', '--tools', options.tools]
    if (process.platform === 'darwin') {
      command = ['/usr/bin/sandbox-exec', '-p', `(version 1)(allow default)(deny file-write* (subpath "/Users") (subpath "/Volumes"))(allow file-write* (subpath ${JSON.stringify(work)}))`, ...command]
    }
    const env = { ...process.env, CHIMERAVFX_HOME: home, CFFIXED_USER_HOME: user }
    // (Inside the app the tool has its own.)
    if (tool && !tool.includes('.app/')) env.CHIMERAVFX_RESOURCES ??= join(repo, 'Resources')
    this.process = spawn(command[0], command.slice(1), { env, stdio: ['pipe', 'pipe', 'pipe'] })
    this.next = 1; this.waiting = new Map(); this.errors = ''
    let rest = ''
    this.process.stdout.setEncoding('utf8').on('data', d => {
      rest += d
      for (let i; (i = rest.indexOf('\n')) >= 0; rest = rest.slice(i + 1)) {
        let m; try { m = JSON.parse(rest.slice(0, i)) } catch { continue }
        this.waiting.get(m.id)?.(m)
        this.waiting.delete(m.id)
      }
    })
    this.process.stderr.setEncoding('utf8').on('data', d => { this.errors = (this.errors + d).slice(-3000) })
    const end = why => { for (const f of this.waiting.values()) f({ error: { message: `The server ended (${why}). ${this.errors}` } }); this.waiting.clear() }
    this.process.on('exit', end).on('error', e => end(e.message))
    this.process.stdin.on('error', () => {})
  }

  ask(method, params, seconds = 180) {
    const id = this.next++
    return new Promise(done => {
      const late = setTimeout(() => { this.waiting.delete(id); done({ error: { message: `No answer to ${method} in ${seconds} seconds.` } }) }, seconds * 1000)
      this.waiting.set(id, m => { clearTimeout(late); done(m) })
      this.process.stdin.write(JSON.stringify({ jsonrpc: '2.0', id, method, params }) + '\n')
    })
  }

  async start() {
    const hello = await this.ask('initialize', { protocolVersion: '2025-06-18', capabilities: {}, clientInfo: { name: 'tool-calls', version: '1' } }, 30)
    if (hello.error) throw new Error(hello.error.message)
    this.process.stdin.write('{"jsonrpc":"2.0","method":"notifications/initialized"}\n')
    this.instructions = hello.result.instructions || ''
    this.tools = (await this.ask('tools/list', {})).result?.tools || []
    return this
  }

  /// Calls a tool. `text` is what the model gets to read, `bad` whether it is an error.
  async call(name, args) {
    const r = await this.ask('tools/call', { name, arguments: args })
    if (r.error) return { text: `Error: ${r.error.message}`, bad: true, pictures: 0 }
    const parts = r.result.content || [], text = parts.filter(p => p.type === 'text').map(p => p.text).join('\n')
    return { text, bad: !!r.result.isError, pictures: parts.filter(p => p.type === 'image').length }
  }

  end() { this.process.stdin.end(); this.process.kill() }
}

// MARK: The model

async function ask(path, body, seconds) {
  const r = await fetch(options.url.replace(/\/$/, '') + path, { signal: AbortSignal.timeout(seconds * 1000), ...(body && { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify(body) }) })
  const text = await r.text()
  if (!r.ok) throw new Error(`The model server says ${r.status}: ${text.slice(0, 500)}`)
  return JSON.parse(text)
}

async function chooseModel() {
  let names
  try { names = ((await ask('/models', null, 10)).data || []).map(m => m.id) } catch (e) { stop(`No model server answers at ${options.url} (${e.cause?.code || e.message}). Start one, or say where it is with --url.`) }
  if (options.model) return options.model
  return names.length === 1 ? names[0] : stop(`Say which model with --model. There ${names.length ? `are: ${names.join(', ')}` : 'are none at ' + options.url}`)
}

/// How thinking is turned off: Ollama knows the one name, llama.cpp and others the other. A server that refuses the first gets only the second.
const silent = { chat_template_kwargs: { enable_thinking: false } }, ways = options['no-think'] ? [{ reasoning_effort: 'none', ...silent }, silent] : [{}]

async function chat(messages, tools) {
  const body = { model: options.model, messages, tools, tool_choice: 'auto', temperature: Number(options.temperature), max_tokens: 6000 }
  try { return await ask('/chat/completions', { ...body, ...ways[0] }, 600) } catch (e) {
    if (ways.length < 2 || !/ says 4\d\d/.test(e.message)) throw e
    ways.shift()
    return chat(messages, tools)
  }
}

// MARK: One task

async function run(task, turn) {
  const name = `${task.name.replace(/[^\w.-]+/g, '-')}-${turn}`, home = join(work, 'homes', name)
  rmSync(home, { recursive: true, force: true })
  mkdirSync(home, { recursive: true })
  const filled = x => JSON.parse(JSON.stringify(x).replaceAll('{home}', JSON.stringify(home).slice(1, -1)))
  const server = await new Server(home).start(), call = (name, args) => server.call(name, args)
  const tools = server.tools.map(t => ({ type: 'function', function: { name: t.name, description: t.description, parameters: t.inputSchema } }))
  const messages = [{ role: 'system', content: `${system || 'You do what you are asked with the tools you have. Work until the job is finished, check your work, then say briefly what you did.'}\n\n${server.instructions}` }, { role: 'user', content: filled(task.prompt) }]
  const log = [], began = Date.now()
  let calls = 0, errors = 0, context = 0, written = 0, reminded = false, final = '', trouble = null
  try {
    for (const [name, args] of filled(task.setup || [])) {
      const r = await call(name, args)
      log.push({ setup: name, args, result: r.text })
      if (r.bad) throw new Error(`The setup failed: ${r.text}`)
    }
    for (let step = 1; ; step++) {
      if (step > options.steps) { trouble = `not finished after ${options.steps} turns`; break }
      const j = await chat(messages, tools), { message, finish_reason } = j.choices[0], wanted = message.tool_calls || []
      context = Math.max(context, j.usage?.prompt_tokens || 0); written += j.usage?.completion_tokens || 0
      messages.push({ role: 'assistant', content: message.content || '', ...(wanted.length && { tool_calls: wanted }) })
      const thoughts = message.reasoning || message.reasoning_content
      if (thoughts) log.push({ thinks: thoughts })
      // Models that think sometimes have the answer in their thoughts and send nothing. Without a word that would count as finished.
      if (!wanted.length && !message.content?.trim() && finish_reason !== 'length' && !reminded) {
        reminded = true
        log.push({ reminded: 'The reply was empty.' })
        messages.push({ role: 'user', content: 'Your last message was empty. Go on with a tool, or answer.' })
        continue
      }
      if (!wanted.length) { final = message.content || ''; log.push({ says: final }); if (finish_reason === 'length') trouble = 'ran out of tokens'; break }
      for (const c of wanted) {
        let args = c.function.arguments
        try { if (typeof args === 'string') args = JSON.parse(args || '{}') } catch { args = null }
        const r = args ? await call(c.function.name, args) : { text: 'Error: The arguments are not valid JSON.', bad: true, pictures: 0 }
        calls++
        if (r.bad) errors++
        log.push({ call: c.function.name, args: args ?? c.function.arguments, bad: r.bad, result: r.text, pictures: r.pictures })
        messages.push({ role: 'tool', tool_call_id: c.id, content: (r.text || 'ok') + (r.pictures ? `\n[${r.pictures} picture(s) made; you can't see pictures, rely on the numbers]` : '') })
      }
    }
  } catch (e) { trouble = e.message }
  let checks
  try { checks = (await task.check({ home, final, log, call })).map(([ok, what]) => ({ ok: !!ok, what })) } catch (e) { checks = [{ ok: false, what: `The check itself failed: ${e.message}` }] }
  server.end()
  const passed = checks.filter(c => c.ok).length, whole = passed === checks.length && !trouble
  const row = { task: task.name, turn, whole, passed, of: checks.length, calls, errors, seconds: Math.round((Date.now() - began) / 1000), context, written, reminded, trouble }
  writeFileSync(join(out, `${name}.json`), JSON.stringify({ model: options.model, tools: options.tools, ...row, prompt: filled(task.prompt), checks, final, log, stderr: server.errors }, null, 1))
  console.log(`${whole ? 'PASS' : 'FAIL'}  ${task.name}${options.repeat > 1 ? ` ${turn}` : ''}: ${passed} of ${checks.length} checks, ${calls} calls (${errors} errors), ${row.seconds} s, context ${context}${reminded ? ', one empty reply' : ''}${trouble ? `, ${trouble}` : ''}`)
  for (const c of checks) if (!c.ok) console.log(`      ✗ ${c.what}`)
  return row
}

// MARK: Reading a run, and ending

function read(file) {
  const r = JSON.parse(readFileSync(file)), inner = s => s.replaceAll('\n', '\n    ')
  console.log(`${r.task}, ${r.model}: ${r.passed} of ${r.of} checks\n\n${r.prompt}\n`)
  for (const m of r.log) {
    if (m.call) console.log(`→ ${m.call} ${typeof m.args === 'string' ? m.args : JSON.stringify(m.args)}\n    ${m.bad ? '(error) ' : ''}${inner(m.result)}`)
    else if (m.thinks) console.log(`  (thinks: ${inner(m.thinks.trim())})`)
    else if (m.reminded) console.log(`  (${m.reminded} It was asked to go on.)`)
    else if (m.says != null) console.log(`“${m.says}”`)
  }
  console.log()
  for (const c of r.checks) console.log(`${c.ok ? '✓' : '✗'} ${c.what}`)
  if (r.trouble) console.log(`! ${r.trouble}`)
}

function stop(why) { console.error(why); process.exit(2) }

// MARK: All of them

options.model = await chooseModel()
const out = resolve(options.out || join(work, `out-${options.model.replace(/[^\w.-]+/g, '-')}`))
mkdirSync(out, { recursive: true })
if (process.platform !== 'darwin') console.error('Nothing keeps the server from writing where a model tells it to: there is no sandbox for it on this system.')
if (!options.server) {
  const home = join(work, 'homes', 'clips')
  mkdirSync(home, { recursive: true })
  const server = await new Server(home).start()
  console.log(`${server.tools.length} tools, ${JSON.stringify(server.tools).length} characters of definitions and ${server.instructions.length} of instructions. Everything is in ${work}`)
  await makeClips(clips, (name, args) => server.call(name, args))
  server.end()
}
const rows = []
for (const task of tasks) for (let turn = 1; turn <= options.repeat; turn++) rows.push(await run(task, turn))
writeFileSync(join(out, 'report.json'), JSON.stringify(rows, null, 1))
const sum = (list, f) => list.reduce((n, r) => n + f(r), 0), line = (name, list) =>
  `${name.padEnd(10)}  ${`${sum(list, r => r.passed)}/${sum(list, r => r.of)}`.padStart(7)}  ${`${sum(list, r => +r.whole)}/${list.length}`.padStart(5)}  ${String(sum(list, r => r.calls)).padStart(5)}  ${String(sum(list, r => r.errors)).padStart(6)}  ${String(sum(list, r => r.seconds)).padStart(7)}`
console.log(`\n${options.model}\n${'task'.padEnd(10)}   checks  whole  calls  errors  seconds`)
for (const t of tasks) console.log(line(t.name, rows.filter(r => r.task === t.name)))
if (tasks.length > 1) console.log(line('all', rows))
console.log(`\nWhat it did, call by call: node scripts/tool-calls/run.mjs --read ${join(out, `${tasks[0].name}-1.json`)}`)
