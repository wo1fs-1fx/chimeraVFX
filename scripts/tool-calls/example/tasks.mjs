export default () => [{
  name: 'weather',
  prompt: 'What is the weather in Lisbon? Use the tool, then answer in one sentence.',
  check: ({ log, final }) => [
    [log.some(m => m.call === 'get_weather' && /lisbon/i.test(m.args.city) && !m.bad), 'it asked for Lisbon'],
    [/21/.test(final), `it says: ${final}`],
  ],
}]
