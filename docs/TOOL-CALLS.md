# Tool calls: how they are taken here, and how they are tested

For whoever works on tool calls, here or in another app of the Chimera family. chimeraVFX is a video editor that local models of two to four
billion parameters are to work with. This page says what they really send, what helped, and how to measure it. You don't need the app to use
most of it: the tool definitions and the harness are plain files.

| You want | Look at |
|---|---|
| the tools exactly as a model is shown them | [tools/basic.json](tools/basic.json) (31 tools), [tools/full.json](tools/full.json) (47): the server's `instructions`, and `tools` as MCP lists them |
| real calls of small models, with what each one has to do | [ForgivingTests](../Tests/VFXAgentTests/ForgivingTests.swift), [WrongTurnTests](../Tests/VFXAgentTests/WrongTurnTests.swift), [SloppyTests](../Tests/VFXAgentTests/SloppyTests.swift), [SpokenTests](../Tests/VFXAgentTests/SpokenTests.swift), [NameTests](../Tests/VFXAgentTests/NameTests.swift) |
| to let a model work and check what it did | [scripts/tool-calls/run.mjs](../scripts/tool-calls/run.mjs), which also takes other MCP servers |
| the table that tools, help and docs are made from | [Ops.swift](../Sources/VFXAgent/Ops.swift), and the files named `…Ops.swift` beside it |
| how a Head for Chimera turns a chat message into calls | [Resources/chimera-head](../Resources/chimera-head), [HeadTests](../Tests/VFXAgentTests/HeadTests.swift) |
| all commands, for using them | [AGENTS.md](../AGENTS.md) |

## What a model is shown

- **One plain type for each argument.** No lists of types and no objects inside objects: the chat templates of many local models can't write
  them down. What can be a number or a word ("3.5", "end-2", "beat 8") is a string, and its description says what fits.
- **Few words.** Every definition is in the model's head with every step. The small set has 19,400 characters, the usual one 36,200, all 92
  commands would be 72,800. Tests hold the sets to their size (`toolListsAreShort`).
- **Less is shown than works.** Arguments that are seldom needed are left out of the list. They work all the same, and `help` tells about them.
- **Examples that work when they are copied**, because small models copy them, with names and paths. Each one is run by a test (`everyExampleWorks`),
  and none has a path that looks real.
- **One table for everything.** Tools, help, command line and docs are made from it, so they can't say different things.

## What models send, and what happens then

Most of these were really sent by small models, again and again. The rest are names that other programs and their agents use. The rule behind the table:
do what is meant when only one thing can be meant, say how it was read, and never drop anything in silence.

| Sent | What becomes of it | Test |
|---|---|---|
| arguments in a box (`args`, `parameters`, `input`), as a string of JSON, or the whole call as JSON-RPC | unpacked | `commandsInBoxes`, `wrappings` |
| every argument filled in: `""`, `null`, or words copied from the description ("plain box") | taken as not given | `theWordsOfADescriptionAreNoValue` |
| another name: `split_time` for `at`, `textColor`, `start_ms`, `durationInFrames` | understood, with its unit; a guess is told in a note | `namesWithMoreWordsAndUnits`, `argumentsOfOtherPrograms` |
| a tool that isn't there: `mute`, `zoom_in`, `add_vhs`, `concat_videos` | the command that does it, with a note what it is called here | `commandsOfOtherPrograms`, `habitsLeadSomewhere` |
| a value in the wrong place: an effect as a movement, a mask as an effect, "solid black" as a file | handed to where it belongs | `inTheWrongPlace`, `setLeadsToTheOtherCommands` |
| files that were made up, `/Users/me/Movies/beach.mp4` | an error with what there is, or how to do it without a file | `filesThatWereMadeUp`, `madeUpNames` |
| no `project`, though it is needed | the one of the last call, and a note that says so | `aForgottenProject` |
| the same call again and again | see below | `theSameCallAgain` |
| the project made once more, in the middle of the work | the first one comes back, with what is in it | `beginningOverAgain` |
| "undo it, then do this instead", of which only the second half comes | the undo is done, if that was the last change | `theUndoIsForgotten` |

## What the answers say

What a tool answers mattered more than what it accepts. Between the first two rounds below, other names and boxes came to be understood. The errors fell
from 89 to 6, and not one task more was done.

- **An error is the next call.** "There is no effect “glwo”. Did you mean “Glow”?", or the whole call as it should have been, with the ids that are really there.
- **Ids of what was made**, in every answer: "Added c2 “forum” at 0:00.00–0:04.00". The next call needs them.
- **What is there now**, when a model is about to do something twice.
- **A way out of circles.** Small models ask for the same picture again and again, because nothing tells them that they are done. When a call comes again
  and nothing has changed in between, the answer begins with "You are finished when the video is as it was asked for: then don't call a tool, but say what
  you did", and ends with "The picture is the one you have already". With a model of two billion parameters 12 of 14 such talks ended well, 3 without
  that last line. The wording was tried out, not thought up: [Echo.swift](../Sources/VFXAgent/Echo.swift).
- **No praise for nothing.** A model once exported 21 seconds of black with a song and was told that there were no problems. Now that is one.

## Testing without a model

`scripts/test.sh ForgivingTests WrongTurnTests SloppyTests SpokenTests NameTests ExampleTests OpTableTests MCPTests BatchTests` runs in seconds once it is
built. This is where nearly all the work is done: watch a model once, make each wrong turn a test, change the tool until it leads somewhere, and only then
ask the model again.

A test of a call looks at the project afterwards, not at the answer. The answer has tests of its own: that a note is there when something was
guessed or ignored, that ids in it are real, that a call it suggests works.

## Testing with a model

```bash
swift build --product chimeravfx
```

```bash
node scripts/tool-calls/run.mjs --model qwen3.5:2b --repeat 3
```

Eight editing jobs as people ask for them (`--list` shows them), done over MCP, with any server that speaks OpenAI's chat API (`--url`, Ollama's by default).
It makes its own test clips. The checks read the project file and the exported video. `--read` shows a run call by call, which is where the ideas come from.

**For another app**: `--server "command of an MCP server" --tasks my-tasks.mjs`. A task is a prompt and a check:

```js
export default () => [{
  name: 'weather',
  prompt: 'What is the weather in Lisbon? Use the tool, then answer in one sentence.',
  check: ({ log, final }) => [
    [log.some(m => m.call === 'get_weather' && /lisbon/i.test(m.args.city)), 'it asked for Lisbon'],
    [/21/.test(final), `it says: ${final}`],
  ],
}]
```

What came of it with `qwen3.5:2b`, one round of the eight tasks (46 checks) each time:

| When | Checks | Whole tasks | Calls | Errors | Minutes |
|---|---|---|---|---|---|
| before anything was done for small models | 20 | 1 | 240 | 89 | 14.5 |
| other names, units and boxes are understood | 18 | 1 | 131 | 6 | 5.5 |
| the answers lead on | 38 | 3 | 65 | 5 | 2.4 |

The 38 was a lucky round. Eight more with nearly the same version came to 32 on average, which is the number to believe. Small models are still no good at long
jobs with many wishes at once: they do half of it and say that they are done.

What we learned about measuring:

- **Check what came of it.** Models say that they did what they didn't do, and a tool that says "ok" may have done something else.
- **Once is nothing.** The same model passes a task and fails it a minute later. Repeat, and compare sums.
- **An empty reply isn't an answer.** Models that think sometimes have the answer in `reasoning` and leave `content` empty. The harness asks once more
  and says so. Without that such a run looks like a model that gave up.
- **Count calls and errors, too**, but don't aim at them.
- **A model writes where it likes.** One exported its video into the real Movies folder, because the task named no path. The harness gives the tool a
  sandbox and a home of its own since then. Do the same before you let a model near real tools.
- **Small models fill in options nobody asked for.** The Head for Chimera lets an option count only when the words of the message say it, too.
