#!/usr/bin/env node
// A model that says what a file tells it to. For testing what an app does with calls, good and broken ones, without a model and in no time.
//
//   node scripts/tool-calls/fake-model.mjs turns.json 18440
//   node scripts/tool-calls/fake-model.mjs turns.json 18440 asked.jsonl      and every request that it gets is kept there, a line for each
//
// It speaks OpenAI's chat API (http://127.0.0.1:18440/v1) and Ollama's (http://127.0.0.1:18440), in one piece or streamed, as it is asked to.
// turns.json is a list with one entry for each turn of the model; the last one is said again and again. An entry can have:
//
//   "calls": [{"name": "get_weather", "arguments": {"city": "Lisbon"}}]    arguments that are a string are sent as they are, broken or not
//   "says": "It is 21 degrees."      "thinks": "I have to look that up."
//   "cut": true                      it ran out of tokens there
//   "fails": 500                     no answer, but this error of the server
//   "lost": true                     “200 OK” with nothing in it and no token counted, as servers send it whose graphics processor failed
//   "waits": 5                       seconds before it answers
//
// Which turn it is, is counted from the model's messages in the request, and from what failed before. A request that has no more of them than one that was
// answered already is another chat, which begins with the first turn. So chats can come one after the other, and several at once as long as nothing fails.
//
// Like Ollama it refuses a talk with a call in it whose arguments can't be read: an app must not send those back as they came.

import { appendFileSync, readFileSync, realpathSync } from 'node:fs'
import { createServer } from 'node:http'
import { setTimeout as pause } from 'node:timers/promises'
import { fileURLToPath } from 'node:url'

/// Starts it. The server that comes back has an `address`, and in `asked` every request it got: what an app sends is worth a test, too. `keep` gets them
/// as they come.
export async function fakeModel(turns, port = 0, keep = () => {}) {
  let failed = 0, answered = -1, lost = null
  const asked = [], model = 'fake', pieces = s => String(s || '').match(/[^]{1,12}/gu) || []
  const server = createServer(async (q, r) => {
    let text = ''
    try { for await (const d of q.setEncoding('utf8')) text += d } catch { return }
    // (An app that is a web page asks for permission first.)
    for (const k of ['origin', 'headers', 'methods']) r.setHeader(`access-control-allow-${k}`, '*')
    if (q.method === 'OPTIONS') return r.writeHead(204).end()
    const ollama = q.url.startsWith('/api/'), send = (j, status = 200) => r.writeHead(status, { 'content-type': 'application/json' }).end(JSON.stringify(j))
    const fail = (status, why) => send({ error: ollama ? why : { message: why } }, status)
    if (/version/.test(q.url)) return send({ version: '0.0.0' })
    if (/show/.test(q.url)) return send({ capabilities: ['completion', 'tools', 'thinking'] })
    if (q.method === 'GET') return send(ollama ? { models: [{ name: model, model }] } : { object: 'list', data: [{ id: model, object: 'model' }] })
    let body
    try { body = JSON.parse(text) } catch { return fail(400, 'That is no request in JSON.') }
    // (Ollama loads a model, or lets go of it, when it is asked nothing.)
    if (!Array.isArray(body?.messages)) return ollama && /generate|chat/.test(q.url) ? send({ model, done: true }) : fail(404, `Only chats are answered here, and ${q.url} is none.`)
    asked.push(body)
    keep(body)
    const isOdd = c => { try { return typeof c.function.arguments === 'string' && !JSON.parse(c.function.arguments) } catch { return true } }
    if (body.messages.some(m => m?.tool_calls?.some(isOdd))) return fail(400, 'invalid tool call arguments')
    const said = body.messages.filter(m => m?.role === 'assistant').length
    // (An app may ask again after an answer with nothing in it, or go on with that in the talk.)
    if (lost !== null && said > lost) failed--
    lost = null
    if (said <= answered) (failed = 0, answered = -1)
    const n = said + failed, turn = turns[Math.min(n, turns.length - 1)]
    if (turn.waits) await pause(turn.waits * 1000)
    if (turn.fails) { failed++; return fail(turn.fails, 'It fails, as it was told to.') }
    if (turn.lost) { failed++; lost = said }
    const calls = (turn.calls || []).map((c, i) => ({ id: `call_${n}_${i}`, type: 'function', function: { name: c.name, arguments: typeof c.arguments === 'string' ? c.arguments : JSON.stringify(c.arguments ?? {}) } }))
    const says = turn.says || '', thinks = turn.thinks, usage = turn.lost ? { prompt_tokens: 0, completion_tokens: 0, total_tokens: 0 } : { prompt_tokens: 1, completion_tokens: 1, total_tokens: 2 }
    if (ollama) {
      // Arguments are no string here, so broken ones can't be sent.
      let tool_calls
      try { tool_calls = calls.map((c, index) => ({ id: c.id, function: { index, name: c.function.name, arguments: JSON.parse(c.function.arguments) } })) } catch (e) { failed++; return fail(500, `The call can't be read: ${e.message}`) }
      if (!turn.lost) answered = said
      const line = (message, end) => ({ model, created_at: new Date().toISOString(), message: { role: 'assistant', content: '', ...message }, done: !!end, ...end })
      const end = { done_reason: turn.cut ? 'length' : 'stop', ...(!turn.lost && { prompt_eval_count: 1, eval_count: 1 }) }, last = calls.length ? { tool_calls } : {}
      if (body.stream === false) return send(line({ content: says, ...(thinks && { thinking: thinks }), ...last }, end))
      r.writeHead(200, { 'content-type': 'application/x-ndjson' })
      for (const l of [...pieces(thinks).map(thinking => line({ thinking })), ...pieces(says).map(content => line({ content })), ...(calls.length ? [line(last)] : []), line({}, end)]) r.write(JSON.stringify(l) + '\n')
      return r.end()
    }
    if (!turn.lost) answered = said
    const finish_reason = turn.cut ? 'length' : calls.length ? 'tool_calls' : 'stop'
    if (!body.stream) return send({ id: 'fake', object: 'chat.completion', created: 0, model, usage, choices: [{ index: 0, finish_reason, message: { role: 'assistant', content: says, ...(thinks && { reasoning_content: thinks }), ...(calls.length && { tool_calls: calls }) } }] })
    // The arguments of a call come in pieces, and the pieces are no JSON.
    const deltas = [{ role: 'assistant', content: '' }, ...pieces(thinks).map(reasoning_content => ({ reasoning_content })), ...pieces(says).map(content => ({ content })), ...calls.flatMap((c, index) => [
      { tool_calls: [{ ...c, index, function: { name: c.function.name, arguments: '' } }] }, ...pieces(c.function.arguments).map(p => ({ tool_calls: [{ index, function: { arguments: p } }] }))])]
    r.writeHead(200, { 'content-type': 'text/event-stream' })
    const chunk = more => r.write(`data: ${JSON.stringify({ id: 'fake', object: 'chat.completion.chunk', created: 0, model, ...more })}\n\n`)
    for (const delta of deltas) chunk({ choices: [{ index: 0, delta, finish_reason: null }] })
    chunk({ choices: [{ index: 0, delta: {}, finish_reason }] })
    if (body.stream_options?.include_usage) chunk({ choices: [], usage })
    r.end('data: [DONE]\n\n')
  })
  await new Promise((done, fail) => server.on('error', fail).listen(port, '127.0.0.1', done))
  return Object.assign(server, { asked, address: `http://127.0.0.1:${server.address().port}` })
}

if (process.argv[1] && realpathSync(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const [file, port = 18440, asked] = process.argv.slice(2)
  if (!file) { console.error('node fake-model.mjs turns.json [port] [file for what it is asked]'); process.exit(2) }
  const { address } = await fakeModel(JSON.parse(readFileSync(file)), Number(port), body => asked && appendFileSync(asked, JSON.stringify(body) + '\n'))
  console.log(`A model that says what ${file} tells it to: ${address}/v1 as OpenAI's chat API, ${address} as Ollama. It is called “fake”.`)
}
