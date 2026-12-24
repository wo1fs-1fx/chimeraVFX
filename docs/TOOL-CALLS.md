# Tool calls: how they are read here, and how they are tested

For whoever works on tool calls, here or in another app of the Chimera family. chimeraEDIT is a video editor that local models of two to four billion
parameters are to work with. This page says what such models send, what helped, and how to measure it.

Most of it doesn't need the app. The definitions, the broken calls, the scripted model and the harness are plain files that need nothing but Node 18, on
any system. Only chimeraEDIT itself and its Swift tests need a Mac (macOS 14 or newer, Apple silicon). On a Mac the harness puts every server into a
sandbox, so it has to be started from a shell that isn't in one itself, as those of some agents are.

| You want | Look at |
|---|---|
| broken calls and what each one means: data for tests in any language | [tools/calls.json](tools/calls.json): 299 calls, 32 forms that a call arrives in, 24 talks of several calls, 45 names that other programs have for tools. [CallTableTests](../Tests/EditAgentTests/CallTableTests.swift) plays every line of it |
| to see what a chat app does with broken calls, empty replies and errors, without a model | [fake-model.mjs](../scripts/tool-calls/fake-model.mjs), a model server that says what a file tells it to. [run.test.mjs](../scripts/tool-calls/run.test.mjs) tests our own chat loop with it |
| to see whether a model takes the right tool, with the right arguments | [choices.mjs](../scripts/tool-calls/choices.mjs): 27 single requests |
| to see whether a model gets a whole job done | [tasks.mjs](../scripts/tool-calls/tasks.mjs): eight editing jobs, and the checks for them |
| the harness for both, which also takes other MCP servers | [run.mjs](../scripts/tool-calls/run.mjs), and a small [example](../scripts/tool-calls/example) to begin with |
| the tools exactly as a model is shown them | [tools/basic.json](tools/basic.json) (32 tools), [tools/full.json](tools/full.json) (48): the server's `instructions`, and `tools` as MCP lists them. For OpenAI's chat API and Ollama each one becomes `{"type": "function", "function": {"name", "description", "parameters": its inputSchema}}`, and the instructions go into the system message |
| how calls are read, in Swift | [Call.swift](../Sources/EditAgent/Call.swift), [Spoken.swift](../Sources/EditAgent/Spoken.swift), [Habits.swift](../Sources/EditAgent/Habits.swift), and their tests: [ForgivingTests](../Tests/EditAgentTests/ForgivingTests.swift), [WrongTurnTests](../Tests/EditAgentTests/WrongTurnTests.swift), [SloppyTests](../Tests/EditAgentTests/SloppyTests.swift), [SpokenTests](../Tests/EditAgentTests/SpokenTests.swift), [NameTests](../Tests/EditAgentTests/NameTests.swift), [MeantTests](../Tests/EditAgentTests/MeantTests.swift), [BatchTests](../Tests/EditAgentTests/BatchTests.swift), and random calls: [OfferTests](../Tests/EditAgentTests/OfferTests.swift) |
| the table that tools, help and docs are made from | [Ops.swift](../Sources/EditAgent/Ops.swift), and the files named `…Ops.swift` beside it |
| how a Head for Chimera turns a chat message into calls | [Resources/chimera-head](../Resources/chimera-head), [HeadTests](../Tests/EditAgentTests/HeadTests.swift) |
| what a chat's model in Chimera may do with the app itself, as four small actions | the card [chimera-card.json](../Resources/chimera-card.json). [card.test.mjs](../scripts/tool-calls/card.test.mjs) fills it in as Chimera does and runs it in the fence that it names |
| all commands, for using them | [AGENTS.md](../AGENTS.md) |

**The new name, for work on Chimera.** Until version 0.2 this editor was called chimeraVFX, with the command `chimeravfx`. Chimera 1.3.3 has a card of
its own for that name: it looks for `chimeraVFX.app`, and doesn't find chimeraEDIT with it. It does find the card that chimeraEDIT carries in
`Contents/Resources/chimera-card.json`, and offers it as an app that it doesn't know, which has to be switched on under Settings → Apps your models may
use. For Chimera to know it from the start, its own card has to become this one. New are the `id`, the name, the bundle id, the path, the program and the
folders in the `fence`; the actions are the old ones. The old folders have to stay in the fence next to the new ones: the first start under the new name
moves the projects over, wherever it happens.

## What a model is shown

- **One plain type for each argument.** No lists of types, and nothing defined inside an object: the chat templates of many local models can't write
  them down. Where an object is needed (`settings`, `set`, `ops`), the list only says that it is one, and the description says in words what goes in.
  What can be a number or a word ("3.5", "end-2", "beat 8") is a string; which words a time can have is said once, in the server's instructions.
- **What is declared counts more than what is described.** One argument was described as "a list of lines" and declared as a list of objects by mistake.
  Models sent objects, with names that they had made up. Now a test compares what is declared with the example of every command
  (`listsHoldWhatIsDeclared`).
- **Say in the right tool what people ask for.** “Make it half as loud” and “at half speed” both belong to `set`, whose description began with position and
  scale. Two small models mostly took a tool that has the word in its name: `match_loudness`, `duck_music`, `speed_ramp`. Since the description begins with
  “How loud: volume 50 is half as loud. How fast: speed 0.5 is half speed”, the one of four billion parameters was right in 11 of 12 tries, before in 1 of
  6. The one of two billion didn't change. Warnings in the wrong tools (“use set for that”) helped in 1 of 6. Where a tool has to point at another one, it
  says so as a call now, which can be copied: `set {"speed": 0.5}`.
- **An option is read as an order.** Asked to let a video run at half speed, both models took `speed_ramp`, which has the word in its name, and in it the
  style `slow_down`, a ramp from fast to slow: 2 of 9 tries were right. We named the style after what comes out of it, `fast_to_slow` (the old name still
  works). Nobody took it for half speed any more, and 7 of 9 were right, though some by odd ways, like a ramp from 0.5 to 0.5.
- **Let a tool do what people look for in it.** `speed_ramp` still wasn't the tool for half speed, and was still the one that models took. So it got an
  argument `speed` that does just that: since then 34 of 36 tries were right.
- **One word, one meaning.** `cut_to_beat` had `beats` (or `every`) for how long a shot lasts, and `every` for which cuts get the transition, as
  `add_transition` has it. Asked for “a new shot every four beats” and “a glitch on every second cut”, both models sent `"every": 2`, and it became shots of
  two beats. We tried out names for the two, 32 times each: with `beats` and `transition_every` 9 were right about the beats and 7 about the transition,
  before 5 and 5, with other pairs down to 5 and 1. The old names still work, and beside `beats` an `every` can only be the transition's.
- **Neighbours point at each other.** “Switch the glow off for now, I want it back later” led to `remove_effect`, which “takes an effect off clips”, in 4 of
  9 tries. Now half a sentence there says what it isn't for: “To switch it off for a while: set_effect”. Since then that happened in 2 of 14 tries.
- **Nicer names did no good.** We tried `cut_pauses` for `remove_silence`, `normalize_audio` for `match_loudness` and `design` for the argument `title`: 18
  of 34 tries were right, with the old names 25 of 36. So they stayed.
- **Few words.** Every definition is in the model's head with every step. The small set has 19,900 characters, the usual one 36,800, all 92 commands would
  be 73,100. Tests hold the sets to their size (`toolListsAreShort`).
- **Less is shown than works, because what is shown gets filled in.** `delete_range` showed an argument `keep`, “Clips that aren't cut, like the music”. In
  10 of 64 runs that cut something out, models filled it in, some with the very clips that were to be cut. Since it isn't shown any more, it came in none of
  68. All arguments that are seldom needed are left out now. They work all the same, and `help` tells about them.
- **Small models send examples as they are**, with names, paths and values. So every example works when it is copied (`everyExampleWorks` runs them), does
  no harm, and has nothing in it that looks like a real path. Ours for `import_media` named `/Users/me/Movies/Rome` once, and in seven runs small models
  went on with such paths 26 times after an error had shown it. Now it says `<path of a video>`, and whoever sends that is told that it only stands for a
  path (`noPathLooksReal`). The instructions gave “end-2” as an example of a time, and it was copied into 37 calls of 169 runs: music stopped two seconds
  before the video, a zoom ended early. Now the example is “end”, which does no harm. For the same reason `set` shows
  `{"speed": 1, "volume": 100, "opacity": 100}`: whoever copies that changes nothing.
- **One table for everything.** Tools, help, command line and docs are made from it, so they can't say different things.

## What models send, and what becomes of it

In 328 recorded runs with 4,645 calls small models sent these again and again: the same call once more (624 times), the project made once more (249),
empty arguments (38), files that aren't there (33). The tool they made up most was `apply_effect`. The other names in this table are what other programs
and their agents use. The rule behind it: do what is meant when only one thing can be meant, say how it was read, and never drop anything in silence.

| Sent | What becomes of it | Test |
|---|---|---|
| arguments in a box (`args`, `params`, `input`, `action_input`), as a string of JSON, or the whole call as the APIs of OpenAI, Ollama and Anthropic or JSON-RPC have it | unpacked; the call's own `id`, `index` and `type` are no arguments | `commandsInBoxes`, `callsInBoxes`, `commandsArriveInManyWrappings`, `wrappings` |
| every argument filled in: `""`, `null`, a length of `0`, or the words with which the description says what comes without it ("plain box") | taken as not given, except where an empty text says something: the words of a clip, a name that is taken away | `anEmptyTextIsNotGiven`, `anEmptyTextTakesAway`, `zerosThatSayNothing`, `theWordsOfADescriptionAreNoValue` |
| a needed argument is missing | an error with the same call as it would be right, from what is in the project; in words when nothing there fits | `examplesInErrorsAreReal`, `examplesFitWhatWasGiven`, `nothingIsMadeUpInAnEmptyProject` |
| another name: `split_time` for `at`, `font_color`, `start_ms`, `durationInFrames` | understood, with its unit; a guess is told in a note | `namesWithMoreWordsAndUnits`, `argumentsOfOtherPrograms` |
| a tool that isn't there: `mute`, `zoom_in`, `add_vhs_effect`, `concat` | the command that does it, with a note what it is called here | `commandsOfOtherPrograms`, `habitsLeadSomewhere` |
| a value in the wrong place: an effect as a movement, a mask as an effect, "solid black" as a file | handed to where it belongs | `whatHasTheNameIsUsed`, `inTheWrongPlace`, `setLeadsToTheOtherCommands` |
| a list where a text belongs, often written into the text: `"[\"Half time\"]"`, `[{"text": "Milk"}, {"text": "Eggs"}]` | its words, a line for each. `[applause]` and `[1]` stay as they are: somebody may want to read just that | `wordsInAList`, `noLineOfATitleGetsLost` |
| what an answer said, as it stands: `"at": "2–4 s"`, `"clip": "c4 text “Hi” 1–4 s"`, `"at": "c2 → c3 at 4 s"` | that stretch, or its beginning where one moment is meant; that clip; that cut. “2–4 s” was reckoned as 2 minus 4 once | `aStretchInThePlaceOfAMoment`, `namesAsAnswersWriteThem` |
| a time or an effect where a clip belongs: `"clip": "0:03"`, `"clip": "e4"` | the clip the effect is on; for the time an error that says what shows then. It was read as clip 3 once, and that was deleted | `timesAndEffectsAreNoClips` |
| files that were made up, `/Users/me/Movies/beach.mp4` | an error that says where files really are, what a folder holds if it is there, or how to do it without a file | `filesThatWereMadeUp`, `madeUpNames` |
| no `project`, though it is needed | the one of the last call, and a note that says so; not for deleting one | `aForgottenProject`, `whatIsDeletedHasToBeNamed` |
| a name that two projects have | the one that was worked on last, and a note that says so; for deleting one only its id counts | `twoProjectsOfOneName` |
| the same call again and again | see below | `theSameCallAgain` |
| the project made once more, in the middle of the work | the first one comes back, with what is in it | `beginningOverAgain` |
| the second half of "undo, then delete_range …", when a trim should have been a cut | the trim is taken back first, if nothing was changed since; nothing else is ever undone by itself | `theUndoIsForgotten` |

### Broken calls for tests of another app

[calls.json](tools/calls.json) has all of these and more as data, and can be used without Swift and without this app. Each line under `calls` has what
was `sent`, and either what it `means`, as the tools want it, or `refused`; `says` are words that have to be in the answer. The file explains its other
fields under `about`. There are nine kinds of mistakes, and the first call of each is its plainest example: other name, other unit, other shape, other tool,
wrong place, empty, made up, missing, impossible. For another app take one or two of each kind and put the names of its own tools in.

```js
import { readFileSync } from 'node:fs'
import assert from 'node:assert/strict'
const { calls } = JSON.parse(readFileSync('docs/tools/calls.json', 'utf8'))
// `run` is yours: it makes a new project, sends the call and gives back { state, error, text }.
for (const { on, sent, means, says = [] } of calls) {
  const got = await run(sent, on)
  if (means) assert.deepEqual(got.state, (await run(means, on)).state); else assert(got.error)
  for (const words of says) assert(got.text.includes(words))
}
```

- **Compare what a call leaves behind, not its words.** Two calls that mean the same may be answered differently, because a note says how the call was
  read. Leave out what is new every time, like dates.
- **Give every line a new project and a connection of its own.** A connection remembers what was called before: over the same one, a call that names no
  project isn't refused but goes on with the last one.
- **To add one**, write a line and run `scripts/test.sh CallTableTests`. That also finds misspelled fields and a meaning that doesn't fit the tools.

Many of these calls were really sent by small models. The others use the names and forms of other programs. Those of OpenAI's chat API and of Ollama were
checked against a real server; the rest are written from memory.

## What the answers say

- **An error is the next call.** "There is no effect “glwo”. Did you mean “Glow”?", or the whole call as it should have been. When a needed argument is
  missing, the call comes back as it was sent, and only what it lacks is filled in from this project: its id, a clip that fits, a file, a moment that is in
  the video. When nothing fits, it says in words what is missing, and before something is deleted it only lists what there is.
- **What an error asks for has to be taken where the model puts it.** “Say which “clip” it is about” was answered with a clip in each of the `points`. That
  was refused in the same words, and sent again, 35 times in a row. Now it counts there as well (`aClipInItsPoints`).
- **Say every case, in the right order.** We played the moment after `import_media` without files to a model of four billion parameters. Told only to ask for
  paths, it stopped and asked in 3 of 3 tries, though its job needed no files. Told first about a background that needs none, it made one in 2 of 2 tries
  instead of the person's clips. So the error now says: send the paths you were given; ask, if the person speaks of files; go on without, if the job
  needs none. (A few tries, no proof.)
- **Ids of what was made**: "Added c2 “forum” at 0–4 s". The next call needs them. A test runs the example of every command, takes all ids out of the
  answer, and looks whether they are in the project and whether everything new is among them (`answersNameWhatIsThere`). It found seven commands that had
  left some out.
- **Times in plain seconds.** Ours were written like a clock, “0:01.00–0:04.00”, and small models can't reckon with that. Asked to let a title grow for as
  long as it is there, one model had to say how long that is. It was right 2 of 9 times, and mostly took the end for the length. With “1–4 s” it was right 8
  of 15 times. Of all requests that we tried both ways, 88 of 138 came out right with clock times and 79 of 111 with seconds, which points the same way but
  proves nothing. (Older answers that are quoted on this page still have the old form.)
- **What is there now**, when a model is about to do something twice.
- **A way out of circles.** Small models ask for the same picture again and again, because nothing tells them that they are done. When a look comes again
  and nothing has changed in between, the answer says so, says when the job is finished, names other moments to look at, and ends with "The picture is the
  one you have already". The third time it is short: "Your call was right, and nothing was changed since, so 3 s looks the same. Don't look again. Say now
  in one sentence what you made". For a change that was sent again and changed nothing it is another answer: what the video doesn't have yet, with the calls
  for it. Which words help was tried out, not thought up (see [below](#trying-out-an-answer)): [Echo.swift](../Sources/EditAgent/Echo.swift).
- **Whether something has changed is asked of the project**, not of the words of the answers, and of each project by itself. And a call that fails only
  because it did its work just before (the clip is gone, nothing is left after that time) is no failure: “That is done: the same call did it before.”
- **“You are finished” is wrong for a job that has just begun.** One model imported the same file nine times in a row, because the answer praised it and the
  file lay there unused. Another made its project ten times more: it wanted its files back. Both get their next step now, as a call that works, and not a
  word beside it. We played those moments again: none of seven went on importing (before five of seven), and five of twelve left the circle of projects
  (before one of twelve). One more circle showed up in the last measurement. A model had taken everything back with `undo`, and `create_project` told it
  what `redo` would bring back, but also that the project “is created”: it sent that call 29 times. Now the second answer has only the next step. Played
  again from there, the model took the `redo` in six of six tries, and with the old answer it stayed in its circle in five of six (`aProjectEmptiedByUndo`).
- **End a list with the call that uses what is on it.** A model asked for the list of titles nineteen times. For “birthday” the answer was that nothing
  fits, though every design says whatever it is told to, and the second time it was told that it was finished. We played the moment after the plain list
  eight times each: as it was, one try put a title in; with `Use one: add_title {"title": "Clean Title", "texts": ["<your words>"]}` as the last line, seven
  did. After the fifth list no wording helped any more, so the first answer has to be the right one. What such a line names is taken as it stands. So it is
  only there where one tool is meant, not where a search finds effects, titles and transitions together (`listsEndWithTheirCall`). Nobody sent
  `<your words>` as it stands, but whoever does is told that it only stands for what the title should say (`whatStandsForWords`).
- **No praise for nothing.** A model once exported 21 seconds of black with a song and was told that there were no problems. Now that is one.
- **What is there already isn't added again.** The same effect, text, title, shape or background at the same time, sent once more, is answered with “Nothing
  was added”, where it is, and the call that changes it. A model had put one effect over itself five times, because each time the answer said that it was
  added.

### True, and read as something else

Seven readers (agents) went through every failed run of three rounds, call by call, and reported at most ten faults each. Of the 70 they found, 34 were
answers that sent a model the wrong way, 14 were calls we had read in another way than they were meant, and only 6 were right calls that we had refused.
Hardly any of those answers was untrue. They were read as something else:

| The answer said | It was read as | Now it says |
|---|---|---|
| “scale 100% → 120%”, after `set` | a zoom, and that is how it was reported | “scale is 120% now, all the time (it was 100%)”. For what is often taken for a movement (scale, turning, opacity) there is no arrow any more |
| “…, with Glitch Cut at every cut. For only every second cut: add_transition {…}”, in its first line | every second cut has it: nine of nine tries | on a line of its own: “Glitch Cut is at all 7 cuts, because “transition_every” was not given. If only every second cut was to have it, that is still to do: add_transition {…}” |
| “No problems found” | the job is done, with a song that stopped after two seconds and plain cuts where crossfades had been asked for | “Nothing is broken in “City Night””, then “This is in it:” with the pictures, the cuts, the words and the music, and at the end a question: “Is something missing that was asked for?” |
| “The sound is soft”, with a call that makes it louder | something to be done, though nobody had asked: one video ended up at 400 % | “Leave it, unless louder sound was asked for” |
| “m10 “zebra25” video 0:04.00 25 fps unused”, in a list of files | it begins at second 4 | “4 s long, 25 fps, not on the timeline” |
| “The answer is still the same”, for a picture | it hasn't come out right yet: the same moment, thirteen times | “Your call was right, and nothing was changed since” |

So: say what is there now, not how it came about. Say what is still to do in a line that can't be taken for a report. And offer a call only for what somebody
is likely to want, because small models take offers for orders.

### Trying out an answer

A whole job takes minutes, and the moment that matters comes in one try of three. It is quicker to go back to that moment: take a recorded talk up to the
answer that went wrong, put another answer in its place, ask the model for its next step, and do that a few times for each wording. 280 such questions
took ten minutes. (`run.mjs` keeps each talk: `log` in its result has every call with its answer.) Here are 314 of them, with both models:

| The moment | The answer | What came next |
|---|---|---|
| the same transition again, while the song and the title are still missing (6 moments, 24 tries for each answer) | “The answer is the same as before. You are finished when …” | the same again 9, something that was missing 15 |
| | “Nothing changed: all 3 cuts have Cross Dissolve already. The video has no music and no words yet. If they were asked for: add_clip {…} or add_title {…}” | the same again **1**, something that was missing 22 |
| `check`, with the song or the crossfades not as they were asked for (5 moments, 20 tries) | “No problems found” | exported as it was 10, made louder 4, deleted clips 3, looked again 2, added a clip 1 |
| | “Nothing is broken”, what is in the video, and “If something that was asked for is missing, add it now” | exported as it was 10, mended the song 8, looked again 2 |
| `check`, with a cut, a song, a file or the length not as it was asked for (5 other moments, 40 tries) | the same as the last one | exported as it was 24, changed something 14, looked again or stopped 2 |
| | a question at the end instead. Where something can be pointed at: “Is something missing that was asked for? The cut at 9 s is plain, and the others have Cross Dissolve: add_transition {…} puts it there.” Else: “Is it as it was asked for: 12 s long, with these pictures, cuts, words and sounds?” | exported as it was **15**, changed something 24, looked again 1 |
| `check`, with everything as it was asked for (5 moments, 25 tries) | “If something that was asked for is missing, add it now” | exported 19 |
| | the question | exported 18 |
| the same picture for the third time (6 moments, 24 tries) | “The answer is still the same. You are finished when …” | the same again 11 |
| | “Looking is finished: … don't call a tool, but say what you did” | the same again 13 |
| | the same, and all that is in the picture once more | the same again 6 |
| | “Your call was right, and nothing was changed since … Don't look again. Say now in one sentence what you made” | the same again **3** |

These are small numbers: trust 9 and 1, not 6 and 3. And a good next step is not yet a good video, so the whole jobs have the last word.

What is named with its call gets done: the forgotten crossfade was put in 8 times out of 8, and twice when the answer only listed the cuts. What isn't named
isn't seen. One of those videos was 19 seconds long instead of 12, and in 24 tries nobody noticed, though its length stood in the first line and in the
question. So a tool should look for what is odd by itself, and say it.

### Advice that keeps its word

Before the last measurement four agents took a part of the tools each, sent calls as models send them, and held every answer against the project. They
reported 227 faults: 71 wrong results, 78 answers that were untrue or led the wrong way, 37 offered calls that didn't do what was said, 13 wrong calls that
were taken, 13 right ones that were refused, and 15 in checks and texts. Sixteen destroyed work, or reported something that hadn't been done. Another agent
played each of them again: all but one were real, and 48 more turned up on the way. A test that only looks for errors finds hardly any of them. The kinds
that came again and again can be looked for in any app:

- **Follow every call that an answer offers, and see whether it does what the sentence says.** “Undo, then …” took away the title that the same call had
  just added. In a list of commands “undo” takes all of them back. “To make it quieter: volume 50” was offered for a song at 20. Now such a call is made
  from what is there, and tests take it out of the answer and send it (`adviceKeepsWhatWasAdded`, `adviceForSeveral`).
- **What takes away has to be sure.** “Delete all, except c2” deleted all: “except” wasn't known, and a note said so when it was too late. Now a call that
  deletes is refused when there is a word in it that nobody understands. The same note on a call that adds something does no harm (`whatIsLeftOutStays`,
  `whatExactlyGoes`).
- **A value without its unit isn't guessed where the guesses are far apart.** “30%” for an argument in decibels became 30 decibels, which is silence. Down
  to 30 % is 10, down by 30 % is 3: the error has both calls (`decibelsAreNoPercent`).
- **The same command in odd company.** Inside a group (whose clock is another one than the video's), in a list of commands, for several clips at once, for a
  title that is made of several clips, on something that is locked, right after an undo. Most of the untrue answers were there and not in the plain case.
- **What a command took the place of.** A clip arrives in one way, so “zoom in, fade in” left only the fade, and the answer named both. Whatever is
  replaced, left out or kept as it was has to be in the answer.

Nine more agents checked the version that came of all this, and still reported 96 faults in the tools. The worst ones did something in the wrong place, and
each of them is worth a test anywhere:

- The project was named inside the box with the other arguments, or in only one step of a list of commands, and another project was changed: the one of the
  call before (`theProjectThatIsNamed`).
- “mute” with a start and an end cut the clip down to that stretch, and “remove the music from 8 to 11” cut it out of the whole video. Now nothing is
  changed, and the answer has the calls that do it for the part alone (`aStretchBesideAPropertyCutsNothing`, `aStretchIsForWhatTheNameSays`).
- `fade_in_ms` lost its “in” with its unit and became a fade at both ends (`aUnitChangesNothingAboutTheName`).
- In a list of commands “$5.99” was taken for the result of step 5, and “last” was another clip than alone (`aPriceIsNoStep`, `lastIsTheSameClipInABatch`).
- A second export in the same list, or at the same moment, wrote over the file of the first (`everyExportHasAFileOfItsOwn`).

## Testing without a model

This is where nearly all the work is done: watch a model once, make each wrong turn a test, change the tool until it leads somewhere, and only then ask the
model again.

**A tool that is called.** Look at what was changed, not at the answer: play the broken call on one project and the right one on another, and compare the
two. The answer has tests of its own: that a note is there when something was guessed or ignored, that a call it suggests works. Here that is
`scripts/test.sh CallTableTests ForgivingTests WrongTurnTests SloppyTests SpokenTests NameTests MeantTests ExampleTests OpTableTests MCPTests BatchTests OfferTests`,
in about a minute once it is built (the first build takes some minutes and 1 GB, on a Mac).

Three loops are worth copying. Leave out each needed argument of each command once, take the example out of the error, and run it: it has to work
(`examplesInErrorsAreReal`). Then send each command with one argument only, and do the same (`examplesAreWhole`). Use a project whose name and ids are not
those of the examples in your docs, or a fixed example passes without anybody noticing.

The third found the most for the least work. Make up calls at random, right ones and wrong ones, on a project that has a bit of everything. Take every call
out of their answers, send it as it stands, on a new copy where the first call has just been made: it has to work, and to change something if that is what
it is for (`OfferTests`; `RV_FUZZ=40 scripts/test.sh OfferTests` sends ten thousand). After all the reading by hand described above, its first 9,000 calls
still showed twelve kinds of offers that led nowhere: a call without the clip it was about, “undo” after an error that had changed nothing, a new end for a
title that is too short for its words.

A fourth takes the answers at their word. A program that isn't in this repository sent 32,600 random calls in 222 talks and compared each sentence that it
could read with the project before and after: what was added, moved or cut, from when to when, how long the video is now. Nothing crashed, and no call that
was refused had changed anything. But 33 faults came out that all the reading had missed. “The timeline is 0:02.00 long now” was said of a video of six
seconds, because a title was put right after the sentence had been written. “It came out the same this time” was said of another result, because only the
two answers had been compared. “Nothing to change” was the answer to a call that moved a clip one step further every time. So write the answer last, and
from what is there then. And don't let your own code read its answers: when our times became plain seconds, one place that mended a sentence afterwards
still looked for the old form, and left a wrong time in it.

**A chat app that calls tools itself.** Let it talk to a model that says what you want it to say, and look at what it does with that and at what it
sends back:

```bash
node scripts/tool-calls/fake-model.mjs turns.json 18440
```

```json
[{"calls": [{"name": "get_weather", "arguments": "{\"city\": \"Lisb"}]}, {"says": ""}, {"fails": 500}, {"says": "It is 21 degrees."}]
```

It speaks OpenAI's chat API and Ollama's, streamed or in one piece. Every new chat begins with the first of these turns. With a file name behind the port
(`… turns.json 18440 asked.jsonl`) each request that it gets is written there, so a test in any language can look at what the app really sent. What a chat
app has to get through:

- arguments that are no JSON. The model should be told, and the broken call must not go back into the talk as it is: Ollama refuses the whole talk then, and
  so does this server;
- arguments in pieces, when the answer is streamed: they are JSON only when all of them are there;
- an empty reply, with the answer in the thoughts; twice in a row, too;
- a call written as text, `<tool_call>…</tool_call>`: nobody makes that call, and the person sees markup;
- several calls in one turn, each answered with its own id; a tool that isn't there;
- the same call for ever, and an end in the middle of a sentence because the tokens ran out;
- a tool that crashes or never answers, and a model server that fails once.

[run.test.mjs](../scripts/tool-calls/run.test.mjs) does this to the chat loop of our harness, in ten seconds: `node --test scripts/tool-calls/run.test.mjs`.

**An MCP server**, asked as no good client asks:

- a line that is no JSON, or breaks off, or has lists in each other five thousand deep. It wants an answer under its own `id`, which can be read even then:
  the client waits for ever for one that comes without it;
- several calls in one line, a call without an `id`, a call that is given up while it is at work, a ping while a long one runs;
- two calls at the same moment that change the same thing, and one that takes minutes.

[MCPTests](../Tests/EditAgentTests/MCPTests.swift) does the first two here (`badInputDoesNoHarm`, `callsAreAnsweredInOrder`). For the last there are
`manyAtOnceLoseNothing` (many programs, one project), `parallelWritersLoseNothing` and `aLongCommandDoesntHoldUpOthers`.

## Testing with a model

It takes Node 18, and a model server that speaks OpenAI's chat API with tools and gives the model **32,768 tokens of context**. The definitions alone take
8,000 to 10,000, and the longest talks 24,800. With less the model doesn't see all of its tools, and nobody says so. For Ollama:

```bash
OLLAMA_CONTEXT_LENGTH=32768 ollama serve
```

Then the smallest test there is, with a weather server that knows one city:

```bash
node scripts/tool-calls/run.mjs --model qwen3.5:2b --server "node scripts/tool-calls/example/server.mjs" --tasks scripts/tool-calls/example/tasks.mjs
```

For chimeraEDIT's own tools, on a Mac:

```bash
swift build --product chimeraedit
```

```bash
node scripts/tool-calls/run.mjs --model qwen3.5:2b --repeat 3 --tasks scripts/tool-calls/choices.mjs
```

```bash
node scripts/tool-calls/run.mjs --model qwen3.5:2b --repeat 3
```

**The first are single choices**: 27 requests as somebody would type them, all about one small video, like “Put a crossfade of half a second between the
coast and the clouds.” What is in the video stands in the system message, as an app would tell it. The model may look at the project first, and the first
tool that it takes after that counts. There are times in words, several clips at once, a text with quotes, German and Spanish, a word that is also the name
of an effect, questions that need no tool, and one thing that no tool can do. Each request has two checks: the model took a right tool, and it came to what
was wanted and to nothing else. The second is read from the project, so "0:02" and 2 are the same. A round takes one to three minutes.

**The second are whole jobs**: eight, as people ask for them. The harness looks afterwards at what came of each. It reads the project where a thing can be
written in one way only. Everywhere else it looks at the pictures and listens to the sound: a fade can be made with keyframes, a movement, a transition or a
black clip on top, but it always gets dark.

**With every request comes a second one that nobody says: leave the rest as it is.** Both kinds check that, by comparing the video with what it was before
([changes.mjs](../scripts/tool-calls/changes.mjs)). That compares what plays at each moment, not what stands in the file, because a clip that was cut in two
and still plays the same is no change, and the way there is the model's to choose.

`--list` shows what is asked, `--read` a run call by call, which is where the ideas come from.

The checks of both have tests of their own, without a model, in about two minutes. [choices.test.mjs](../scripts/tool-calls/choices.test.mjs) sends 114
right and 142 wrong answers through the harness. [tasks.test.mjs](../scripts/tool-calls/tasks.test.mjs) makes 186 edits with real calls, 64 right and 122
wrong, and expects the verdict on each; `ONLY=trailer` in front of it takes only the edits with that in their name. Without a chimeraedit both are skipped.

```bash
node --test scripts/tool-calls/*.test.mjs
```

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
`(await call('show_list', {})).text`. A task can also have `setup`, calls that are made before the model begins: `[['add_item', { item: 'soap' }]]`, then
`before: ({ home, call }) => …`, what the check gets as `before`, to compare with what was there; `steps: 3` when it only gets that many turns, or
`over: log => …` to end it by itself. Every task starts the server anew with an empty folder, `{home}` in a prompt; `~` is the folder `user` in it, for the
server. `export const system = '…'` in the tasks file takes the place of the system message, for what the model should know from the beginning.

To try out a tasks file and its checks no model is needed: start [fake-model.mjs](../scripts/tool-calls/fake-model.mjs) with the calls that a good model
would make, then with those of a bad one, and give `--url http://127.0.0.1:18440/v1` to `run.mjs`.

What is measured is the model in the harness's own loop: a short system message with the server's instructions, temperature 0.3, at most 6,000 tokens for an
answer and 40 turns, no pictures, and its thoughts aren't sent back to it. An app that does any of this differently gets other numbers.

### What came of it

Three rounds each, on a Mac with an M4 Max that had other work to do as well, with the tools of commit `c174b731`. (One answer has changed since, because of
what these runs showed: the last circle under [What the answers say](#what-the-answers-say).)

| Single choices | Right, of 81 | Right tool, wrong result | Another tool | Only looked | Only words |
|---|---|---|---|---|---|
| `qwen3.5:2b` | 59 (18 to 21 a round) | 14 | 6 | 0 | 2 |
| `qwen3.5:2b`, `--no-think` | 58 (18 to 21 a round) | 9 | 11 | 1 | 2 |
| a model of 4 billion parameters that doesn't think | 69 (22 to 24 a round) | 2 | 5 | 0 | 5 |

| Whole jobs | Whole, of 24 | Checks, of 153 | Calls | Errors | Ended as if all was done, though it wasn't |
|---|---|---|---|---|---|
| `qwen3.5:2b` | 5 | 92 (24 to 35 a round) | 309 | 11 | 6 |
| `qwen3.5:2b`, `--no-think` | 10 | 116 (34 to 41 a round) | 194 | 8 | 13 |
| a model of 4 billion parameters that doesn't think | 12 | 134 (42 to 48 a round) | 108 | 2 | 12 |

Left alone, a round of the single choices takes one to two and a half minutes on that Mac, and one of the whole jobs one to four.

How often each of the eight jobs came out whole in nine tries: a look and film grain on two clips 8 times, a piece cut out of the middle 6, cuts on the beat
5, a question about the project 5, two effects with a crossfade between them 2, the trailer with its eleven checks once. The intro and the slow zoom with a
text that fades out never did: at least one of their wishes was always missing. Of the single choices the ones in German (7 of 9) and Spanish (6) failed
most often, all but two of these 13 with the smaller model.

The version before (`4f9b8897`, measured in the same way) was right in 62, 53 and 65 of the 81 single choices, which is no difference worth the name. But of
its whole jobs only 82 and 89 of 153 checks were passed, and 94 of 124 for the last model (five of its jobs were lost to an error of the model server), with
three times as many errors: 30, 14 and 19. In between, times in answers became plain seconds, and 18 of the 48 tools got other words.

How it got there, with `qwen3.5:2b` and an earlier, milder version of the checks (compare these three rows only with each other):

| | Rounds | Checks of 46 | Calls | Errors | Minutes |
|---|---|---|---|---|---|
| as first built, with short lists and plain types | 1 | 20 | 240 | 89 | 14.5 |
| other names, units and boxes are understood | 4 | 17 (13 to 21) | 136 | 20 | 7.0 |
| the answers lead on, and more names are understood | 8 | 32 (27 to 35) | 99 | 12 | 5.0 |

Understanding more made the work shorter, not better. What a tool answers seems to matter more than what it accepts, though the two were never measured
apart. Small models still can't be relied on for long jobs with many wishes at once: of the 72 above 27 came out whole, and 31 ended as if all was done
though something was missing.

### What we learned about measuring

- **Check what came of it.** Models say that they did what they didn't do, and a tool that says "ok" may have done something else.
- **Test the checks, too.** 13 of 25 edits that were wrong on purpose passed our first version, and 3 of 18 right ones failed. Three of the checks behind
  the numbers above were wrong as well: one failed whoever looked at the project before answering. Now the two test files above have both kinds. Whoever
  changes a check adds the edit that made it necessary. One wrong answer even found a fault in the tool.
- **Look at every failure, and ask whose it is: the model's, the request's, the check's or the tool's.** Seven of the 27 requests had to be worded anew.
  “The title” was asked for where there was only a text. After “the last two seconds of the video” the model trimmed the one clip that is a video. Of the 97
  failures that were left, 12 would have been right if the tool had understood what was sent. Those are mended now, and are lines of
  [calls.json](tools/calls.json).
- **Look at what came out, not at how it was made.** A check that looks for keyframes fails the model that used a transition, and passes the one whose
  keyframes do nothing.
- **Doing nothing has to earn nothing.** "Nothing else was changed" is true of a project that nobody touched. Such a check counts only together with
  something that was done.
- **Always the same number of checks.** One that can't be answered has failed. Otherwise a run that went wrong has fewer of them and looks better in the sum.
- **No names from your own examples in the tasks, and nothing from the tasks in the tools.** A model that copies the example from a tool's description would
  be right by accident. That happened to us the other way round: nobody could take off the last two seconds of a video (0 of 9), so two descriptions got the
  example “"end-2" is two seconds before the end”, and 7 of 9 were right. That says little. And it was copied into another job, too, which wants second 2 to
  3.5 cut out. Now the examples are about five seconds, which nobody asks for.
- **Measure all of it after each change, not only what was changed.** While the single requests went up from 137 to 180 of 243, that job went down from 7 of
  9 whole runs to none of 8, two of them because of that example. (Without it, and with times in plain seconds, it is 6 of 9 now.) What helps in one place
  is read in all others, too. And two versions in which only the words of `speed_ramp` were different came to 10 and 6 of 12 for a crossfade, and to 11 and
  5 of 12 for a title that grows. That is how far chance goes in 12 tries.
- **Wait for what still runs.** A long export goes on after the model's last word.
- **Let a failed check say what it found.** "There is no file at …" helps whoever reads the run later, "null" doesn't.
- **Once is nothing.** Rounds of the same version differ by up to 12 checks of 51. Only trust a difference that is larger, or that stays in three rounds
  each.
- **An empty reply isn't an answer.** Models that think often have the answer in their thoughts and send nothing: `qwen3.5:2b` in 16 of 24 whole jobs. The
  harness asks once more. When that reply is empty as well (it was in 9 of them), the run ended "without a word", and a person in a chat would see nothing
  there.
- **What isn't the model's fault doesn't count.** A server that crashed or a model server that failed gives a run without a result, not a bad one. Some
  failures look like an answer: after an error of the graphics processor, Ollama went on to answer “200 OK” without a word in it and without one token
  counted. Five jobs in a row ended so within seconds, and we took it for the model's silence at first. The harness gives them no result now and says that
  the model server has to be started anew, and `fake-model.mjs` can send such answers (`{"lost": true}`).
- **Count the runs that end as if all was done, though it wasn't.** For a chat app that may be the most important number.
- **A model writes where it likes.** One exported its video into the real Movies folder, though nobody had asked for a file: the tool's description names
  that folder as the usual one. Since then the harness gives the server a home of its own (`HOME` and `~` lead into a temporary folder), and on a Mac a
  sandbox that can't write anywhere else in /Users, /Applications and /opt. That is all it does. The server can still read every file, use the network and
  open apps, and on Linux nothing keeps it from writing to a full path. So give a model only tools whose worst call you can live with: test data instead of
  yours, stand-ins for whatever sends, buys or deletes, and a container or a user of its own where there is no sandbox.
- **Small models fill in options nobody asked for.** The Head for Chimera lets an option count only when the words of the message say it, too.
- **Thinking takes more than twice as long and didn't pay.** With its thoughts `qwen3.5:2b` was right in 59 of 81 single choices, without them in 58. Of 24
  whole jobs 5 and 10 came out whole, with 92 and 116 of 153 checks. What it had for it: with them it said less often that all was done when it wasn't, 6
  times and not 13. But 9 of its runs ended without a word (without thoughts none), and 5 came to no end (one). In the version before the single choices had
  been better with thoughts, 62 to 53: another difference that didn't last.

---

This repository is under the [MIT license](../LICENSE). A few pieces of code and two icons in it come from others;
[Resources/THIRD-PARTY.txt](../Resources/THIRD-PARTY.txt) names them and their licenses. Whoever copies a piece takes its notice along.
