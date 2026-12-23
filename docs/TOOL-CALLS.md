# Tool calls: how they are read here, and how they are tested

For whoever works on tool calls, here or in another app of the Chimera family. chimeraVFX is a video editor that local models of two to four billion
parameters are to work with. This page says what such models send, what helped, and how to measure it.

Most of it doesn't need the app. The definitions, the scripted model and the harness are plain files that need nothing but Node 18, on
any system. Only chimeraVFX itself and its Swift tests need a Mac (macOS 14 or newer, Apple silicon).

| You want | Look at |
|---|---|
| to see what a chat app does with broken calls, empty replies and errors, without a model | [fake-model.mjs](../scripts/tool-calls/fake-model.mjs), a model server that says what a file tells it to. [run.test.mjs](../scripts/tool-calls/run.test.mjs) tests our own chat loop with it |
| to see whether a model gets a whole job done | [tasks.mjs](../scripts/tool-calls/tasks.mjs): eight editing jobs, and the checks for them |
| the harness for that, which also takes other MCP servers | [run.mjs](../scripts/tool-calls/run.mjs), and a small [example](../scripts/tool-calls/example) to begin with |
| the tools exactly as a model is shown them | [tools/basic.json](tools/basic.json) (31 tools), [tools/full.json](tools/full.json) (47): the server's `instructions`, and `tools` as MCP lists them. For OpenAI's chat API and Ollama each one becomes `{"type": "function", "function": {"name", "description", "parameters": its inputSchema}}`, and the instructions go into the system message |
| calls as small models, and agents used to other programs, send them, and how they are read, in Swift | [Call.swift](../Sources/VFXAgent/Call.swift), [Spoken.swift](../Sources/VFXAgent/Spoken.swift), [Habits.swift](../Sources/VFXAgent/Habits.swift), and their tests: [ForgivingTests](../Tests/VFXAgentTests/ForgivingTests.swift), [WrongTurnTests](../Tests/VFXAgentTests/WrongTurnTests.swift), [SloppyTests](../Tests/VFXAgentTests/SloppyTests.swift), [SpokenTests](../Tests/VFXAgentTests/SpokenTests.swift), [NameTests](../Tests/VFXAgentTests/NameTests.swift), [BatchTests](../Tests/VFXAgentTests/BatchTests.swift) |
| the table that tools, help and docs are made from | [Ops.swift](../Sources/VFXAgent/Ops.swift), and the files named `…Ops.swift` beside it |
| how a Head for Chimera turns a chat message into calls | [Resources/chimera-head](../Resources/chimera-head), [HeadTests](../Tests/VFXAgentTests/HeadTests.swift) |
| all commands, for using them | [AGENTS.md](../AGENTS.md) |

## What a model is shown

- **One plain type for each argument.** No lists of types, and nothing defined inside an object: the chat templates of many local models can't write
  them down. Where an object is needed (`settings`, `set`, `ops`), the list only says that it is one, and the description says in words what goes in.
  What can be a number or a word ("3.5", "end-2", "beat 8") is a string; which words a time can have is said once, in the server's instructions.
- **What is declared counts more than what is described.** One argument was described as "a list of lines" and declared as a list of objects by mistake.
  Models sent objects.
- **Few words.** Every definition is in the model's head with every step. The small set has 19,400 characters, the usual one 36,300, all
  92 commands would be 73,100. Tests hold the sets to their size (`toolListsAreShort`).
- **Less is shown than works.** Arguments that are seldom needed are left out of the list. They work all the same, and `help` tells about them.
- **Small models send examples as they are**, with names, paths and values. So every example works when it is copied (`everyExampleWorks` runs them),
  does no harm, and has nothing in it that looks like a real path or id. Ours for `import_media` still names
  `/Users/me/Movies/Rome`, and in seven runs small models went on with such paths 26 times after an error had shown it.
- **One table for everything.** Tools, help, command line and docs are made from it, so they can't say different things.

## What models send, and what becomes of it

In 328 recorded runs with 4,645 calls small models sent these again and again: the same call once more (624 times), the project made once more (249),
empty arguments (38), files that aren't there (33). The tool they made up most was `apply_effect`. The other names in this table are what other programs
and their agents use. The rule behind it: do what is meant when only one thing can be meant, say how it was read, and never drop anything in silence.

| Sent | What becomes of it | Test |
|---|---|---|
| arguments in a box (`args`, `params`, `input`), as a string of JSON, or the whole call as JSON-RPC | unpacked | `commandsInBoxes`, `wrappings`, `commandsArriveInManyWrappings` |
| every argument filled in: `""`, `null`, or the words with which the description says what comes without it ("plain box") | taken as not given | `commandsArriveInManyWrappings`, `theWordsOfADescriptionAreNoValue` |
| another name: `split_time` for `at`, `font_color`, `start_ms`, `durationInFrames` | understood, with its unit; a guess is told in a note | `namesWithMoreWordsAndUnits`, `argumentsOfOtherPrograms` |
| a tool that isn't there: `mute`, `zoom_in`, `add_vhs_effect`, `concat` | the command that does it, with a note what it is called here | `commandsOfOtherPrograms`, `habitsLeadSomewhere` |
| a value in the wrong place: an effect as a movement, a mask as an effect, "solid black" as a file | handed to where it belongs | `whatHasTheNameIsUsed`, `inTheWrongPlace`, `setLeadsToTheOtherCommands` |
| files that were made up, `/Users/me/Movies/beach.mp4` | an error that says where files really are, what a folder holds if it is there, or how to do it without a file | `filesThatWereMadeUp`, `madeUpNames` |
| no `project`, though it is needed | the one of the last call, and a note that says so; not for deleting one | `aForgottenProject`, `whatIsDeletedHasToBeNamed` |
| a name that two projects have | the one that was worked on last, and a note that says so; for deleting one only its id counts | `twoProjectsOfOneName` |
| the same call again and again | see below | `theSameCallAgain` |
| the project made once more, in the middle of the work | the first one comes back, with what is in it | `beginningOverAgain` |
| the second half of "undo, then delete_range …", when a trim should have been a cut | the trim is taken back first, if nothing was changed since; nothing else is ever undone by itself | `theUndoIsForgotten` |


## What the answers say

- **An error is the next call.** "There is no effect “glwo”. Did you mean “Glow”?", or the whole call as it should have been, with the ids that are really there.
- **Ids of what was made**, in nearly every answer: "Added c2 “forum” at 0:00.00–0:04.00". The next call needs them.
- **What is there now**, when a model is about to do something twice.
- **A way out of circles.** Small models ask for the same picture again and again, because nothing tells them that they are done. When a call comes
  again and nothing has changed in between, the answer begins with "The answer is the same as before. You are finished when the video is as it was asked
  for: then don't call a tool, but say what you did", and if there was a picture, it ends with "The picture is the one you have already". From the third
  time on the answer itself is left out. We played one such moment 14 times to a model of two billion parameters: it answered 12 times instead of calling
  again, and only 3 times without that last line. In real jobs it helps less: 13 of 44 times, 4 of 29 before. The wording was tried out, not
  thought up: [Echo.swift](../Sources/VFXAgent/Echo.swift). As long as nothing is on the timeline, or a check finds something wrong, nothing is finished:
  the answer names the next call instead. Whether nothing has changed is asked of the project, not of the words of the answers, and of each project by itself.
  A call that fails only because it did its work just before (the clip is gone, nothing is left after that time) is no failure: "That is done: the same call
  did it before."
- **No praise for nothing.** A model once exported 21 seconds of black with a song and was told that there were no problems. Now that is one.

## Testing without a model

This is where nearly all the work is done: watch a model once, make each wrong turn a test, change the tool until it leads somewhere, and only then ask the
model again.

**A tool that is called.** Look at what was changed, not at the answer: play the broken call on one project and the right one on another, and compare the
two. The answer has tests of its own: that a note is there when something was guessed or ignored, that a call it suggests works. Here that is
`scripts/test.sh ForgivingTests WrongTurnTests SloppyTests SpokenTests NameTests ExampleTests OpTableTests MCPTests BatchTests`, in seconds once it is
built (the first build takes some minutes and 1 GB, on a Mac).

**A chat app that calls tools itself.** Let it talk to a model that says what you want it to say, and look at what it does with that and at what it
sends back:

```bash
node scripts/tool-calls/fake-model.mjs turns.json 18440
```

```json
[{"calls": [{"name": "get_weather", "arguments": "{\"city\": \"Lisb"}]}, {"says": ""}, {"fails": 500}, {"says": "It is 21 degrees."}]
```

It speaks OpenAI's chat API and Ollama's, streamed or in one piece. What a chat app has to get through:

- arguments that are no JSON. The model should be told, and the broken call must not go back into the talk as it is: Ollama refuses the whole talk then;
- arguments in pieces, when the answer is streamed: they are JSON only when all of them are there;
- an empty reply, with the answer in the thoughts; twice in a row, too;
- a call written as text, `<tool_call>…</tool_call>`: nobody makes that call, and the person sees markup;
- several calls in one turn, each answered with its own id; a tool that isn't there;
- the same call for ever, and an end in the middle of a sentence because the tokens ran out;
- a tool that crashes or never answers, and a model server that fails once.

[run.test.mjs](../scripts/tool-calls/run.test.mjs) does this to the chat loop of our harness, in ten seconds: `node --test scripts/tool-calls/*.test.mjs`.

## Testing with a model

It takes Node 18, and a model server that speaks OpenAI's chat API with tools and gives the model **32,768 tokens of context**. The definitions alone take
8,000 to 10,000, and the longest talks 22,600. With less the model doesn't see all of its tools, and nobody says so. For Ollama:

```bash
OLLAMA_CONTEXT_LENGTH=32768 ollama serve
```

Then the smallest test there is, with a weather server that knows one city:

```bash
node scripts/tool-calls/run.mjs --model qwen3.5:2b --server "node scripts/tool-calls/example/server.mjs" --tasks scripts/tool-calls/example/tasks.mjs
```

For chimeraVFX's own tools, on a Mac (from a shell that isn't in a sandbox itself, as those of some agents are):

```bash
swift build --product chimeravfx
```

```bash
node scripts/tool-calls/run.mjs --model qwen3.5:2b --repeat 3
```

It gives the model eight editing jobs as people ask for them, and reads the
project and the exported video afterwards. `--list` shows what is asked, `--read` a run call by call, which is where the ideas come from.

**For another MCP server**: `--server "node my-server.mjs" --tasks my-tasks.mjs`. A task is a prompt and a check:

```js
export default () => [{
  name: 'weather',
  prompt: 'What is the weather in Lisbon? Use the tool, then answer in one sentence.',
  check: ({ log, final }) => [
    [log.some(m => m.call === 'get_weather' && /lisbon/i.test(m.args.city) && !m.bad), 'it asked for Lisbon'],
    [/21/.test(final), `it says: ${final}`],
  ],
}]
```

A check gets `log` (each call with `args`, `bad` and `result`), `final` (the last words), `home` (the server's folder) and `call`, to ask a tool yourself:
`(await call('show_list', {})).text`. A task can also have `setup`, calls that are made before the model begins: `[['add_item', { item: 'soap' }]]`, and
`steps: 1` when only the model's first turn counts. Every task starts the server anew with an empty folder, `{home}` in a prompt.

What is measured is the model in the harness's own loop: a short system message with the server's instructions, temperature 0.3, at most 6,000 tokens for an
answer and 40 turns, no pictures, and its thoughts aren't sent back to it. An app that does any of this differently gets other numbers.

### What came of it

Three rounds of the eight jobs each (46 checks a round), with Ollama 0.40.21:

| Model | Checks in each round | Whole jobs of 24 | Calls | Errors |
|---|---|---|---|---|
| `qwen3.5:2b` (2 billion parameters, 8 bits, thinks) | 32, 31, 34 | 5 | 395 | 45 |
| a model of 4 billion parameters that doesn't think | 31, 37, 33 | 7 | 143 | 26 |

How it got there, with `qwen3.5:2b`:

| | Rounds | Checks of 46 | Calls | Errors | Minutes |
|---|---|---|---|---|---|
| as first built, with short lists and plain types | 1 | 20 | 240 | 89 | 14.5 |
| other names, units and boxes are understood | 4 | 17 (13 to 21) | 136 | 20 | 7.0 |
| the answers lead on, and more names are understood | 8 | 32 (27 to 35) | 99 | 12 | 5.0 |

Understanding more made the work shorter, not better. What a tool answers seems to matter more than what it accepts, though the two were never measured
apart. Small models are still no good at long jobs with many wishes at once: they do half of it and say that they are done.

### What we learned about measuring

- **Check what came of it.** Models say that they did what they didn't do, and a tool that says "ok" may have done something else.
- **Test the checks, too.** 13 of 25 edits that were wrong on purpose passed this version of them, and 3 of 18 right ones failed. Stricter ones are being made.
- **Once is nothing.** Rounds of the same version differ by up to 6 checks of 46. Only trust a difference that is larger, or that stays in three rounds each.
- **An empty reply isn't an answer.** Models that think often have the answer in their thoughts and send nothing: `qwen3.5:2b` in 15 of 24 runs. The harness
  asks once more. When that reply is empty as well, the run ended "without a word", and a person in a chat would see nothing there.
- **What isn't the model's fault doesn't count.** A server that crashed or a model server that failed gives a run without a result, not a bad one.
- **Count the runs that end as if all was done, though it wasn't.** For a chat app that may be the most important number.
- **A model writes where it likes.** One exported its video into the real Movies folder, though nobody had asked for a file: the tool's description names
  that folder as the usual one. Since then the harness gives the server a home of its own (`HOME` and `~` lead into a temporary folder), and on a Mac a
  sandbox that can't write anywhere else in /Users, /Applications and /opt. That is all it does. The server can still read every file, use the network and
  open apps, and on Linux nothing keeps it from writing to a full path. So give a model only tools whose worst call you can live with: test data instead of
  yours, stand-ins for whatever sends, buys or deletes, and a container or a user of its own where there is no sandbox.
- **Small models fill in options nobody asked for.** The Head for Chimera lets an option count only when the words of the message say it, too.
