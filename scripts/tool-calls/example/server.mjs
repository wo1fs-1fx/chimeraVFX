// The smallest MCP server that the harness can work with: a tool, and three messages it has to answer. Node alone is enough for it.
import { createInterface } from 'node:readline'

const tools = {
  get_weather: {
    description: 'The weather in a city today.',
    inputSchema: { type: 'object', properties: { city: { type: 'string', description: 'Its name, like Rome' } }, required: ['city'] },
    run({ city }) {
      // An error says what to send instead: the model goes by nothing else.
      if (!city) throw new Error('Which city? Send its name as “city”: {"city": "Lisbon"}')
      if (!/lisbon/i.test(city)) throw new Error(`Nothing is known about “${city}”. There is: Lisbon`)
      return 'Lisbon: sunny, 21 °C'
    },
  },
}

createInterface({ input: process.stdin }).on('line', line => {
  const { id, method, params } = JSON.parse(line)
  if (id === undefined) return      // a notification: nobody waits for an answer
  const send = result => console.log(JSON.stringify({ jsonrpc: '2.0', id, result }))
  const say = (text, isError = false) => send({ content: [{ type: 'text', text }], isError })
  if (method === 'initialize') send({ protocolVersion: params.protocolVersion, capabilities: { tools: {} }, serverInfo: { name: 'weather', version: '1' } })
  else if (method === 'tools/list') send({ tools: Object.entries(tools).map(([name, { run, ...t }]) => ({ name, ...t })) })
  else if (method === 'tools/call') try {
    if (!Object.hasOwn(tools, params.name)) throw new Error(`There is no tool “${params.name}”. There is: ${Object.keys(tools).join(', ')}`)
    say(tools[params.name].run(params.arguments ?? {}))
  } catch (e) { say(e.message, true) }
  else console.log(JSON.stringify({ jsonrpc: '2.0', id, error: { code: -32601, message: `There is no ${method} here.` } }))
})
