#!/usr/bin/env node
// A model that says what a file tells it to: OpenAI's chat API with prepared answers. For testing what an app does with calls, without a model.
//   node fake-model.mjs script.json [port]
// script.json: [{"calls": [{"name": "get_weather", "arguments": "{…}" or {…}}], "says": "text"}, …], one entry for each turn of the model.
// (Which turn it is, is counted from the assistant's messages in the request, so several conversations can go on at once.)
import { createServer } from 'node:http'
import { readFileSync } from 'node:fs'
const [file, port = 18440] = process.argv.slice(2), turns = JSON.parse(readFileSync(file))
createServer((q, r) => {
  const send = j => { r.setHeader('content-type', 'application/json'); r.end(JSON.stringify(j)) }
  if (q.method === 'GET') return send({ object: 'list', data: [{ id: 'fake', object: 'model' }] })
  let body = ''
  q.on('data', d => body += d).on('end', () => {
    const n = JSON.parse(body).messages.filter(m => m.role === 'assistant').length, t = turns[Math.min(n, turns.length - 1)]
    const tool_calls = t.calls?.map((c, i) => ({ id: `call_${n}_${i}`, type: 'function', function: { name: c.name, arguments: typeof c.arguments === 'string' ? c.arguments : JSON.stringify(c.arguments) } }))
    send({ id: 'x', object: 'chat.completion', model: 'fake', choices: [{ index: 0, finish_reason: tool_calls ? 'tool_calls' : 'stop', message: { role: 'assistant', content: t.says ?? '', ...(tool_calls && { tool_calls }) } }], usage: { prompt_tokens: 1, completion_tokens: 1 } })
  })
}).listen(Number(port), '127.0.0.1', () => console.error(`A model that isn't one: http://127.0.0.1:${port}/v1`))
