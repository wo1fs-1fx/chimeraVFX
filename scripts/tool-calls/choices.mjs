// Single choices: one plain request each, and only the first tool that the model takes counts. Is it the right one, with the right arguments?
//
//   node scripts/tool-calls/run.mjs --tasks scripts/tool-calls/choices.mjs --model qwen3.5:2b --repeat 3
//
// Every request is about the same small video, and the model is told what is in it, as an app would do in a chat. So it needn't look first (it may,
// for up to three turns), a round is short, and most requests need something that was said before: “the stripes” are c5.
//
// Each has two checks. The first: it called a right tool. All that would be right count, another way that came to the same does too, and a look at
// the project beside it doesn't hurt. The second: it came to what was wanted, and to nothing else. That is read from the project, not from the words
// of the call: "0:02", "2 s" and 2 are the same. Whoever does nothing gets nothing. Where no tool is right the model has to say something, and there
// the words have to be judged.

import { existsSync, readdirSync, readFileSync } from 'node:fs'
import { join } from 'node:path'

// MARK: The video that all of them are about

const setup = clips => [
  ['create_project', { name: 'Orchard' }],
  ['add_clip', { project: 'orchard', media: `${clips}/coast.mp4` }],
  ['add_generator', { project: 'orchard', generator: 'clouds', duration: 40 }],
  ['add_generator', { project: 'orchard', generator: 'stripes', duration: 40 }],
  ['add_text', { project: 'orchard', text: 'Good morning', at: 1, duration: 3 }],
  ['add_clip', { project: 'orchard', media: `${clips}/song.wav` }],
  ['import_media', { project: 'orchard', files: [`${clips}/zebra25.mp4`] }],
  ['add_effect', { project: 'orchard', clip: 'Stripes', effect: 'glow', settings: { amount: 37 } }],
  // (Fails when the ids aren't those below any more.)
  ['get_clip', { project: 'orchard', clip: 'c2, c3, c5, c7, c9' }],
]

/// What is told about it is what read_project says, and what was done last.
export const system = `You are the assistant in a video editor. You do what you are asked with the tools you have. When no tool is needed, or none can do it, you say so in words.

This project is open. This is how it is right now, so there is no need to read it first:
Orchard (project orchard): 1920×1080, 30 fps, 1:26.00 (86 s) long, 5 clips
  lane 1:
    c7 text “Good morning” 0:01.00–0:04.00
  main lane:
    c2 video “coast” 0:00.00–0:06.00
    c3 generator “Clouds” 0:06.00–0:46.00 [effects: e4 Clouds]
    c5 generator “Stripes” 0:46.00–1:26.00 [effects: e6 Stripes, e11 Glow]
  lane -1:
    c9 audio “song” 0:00.00–0:24.00
  media:
    m1 “coast” video 1920×1080, 6 s long, 30 fps
    m8 “song” audio, 24 s long
    m10 “zebra25” video 1920×1080, 4 s long, 25 fps, not on the timeline
Its last change: Add Glow`

/// The same as the checks see it: a line for each clip, with everything that isn't as usual.
const before = ['coast 0-6', 'Clouds 6-46 clouds', 'Stripes 46-86 stripes glow', 'Good morning 1-4', 'song 0-24']

// MARK: Reading it afterwards

const projects = home => readdirSync(join(home, 'Projects')).filter(f => f.endsWith('.json')).map(f => { const j = JSON.parse(readFileSync(join(home, 'Projects', f))); return j.project || j })
const main = p => p.comps.find(c => c.id === p.main) || p.comps[0]
const end = c => c.start + c.duration, near = (a, b, by = 0.05) => Math.abs(a - b) <= by, short = n => Math.round(n * 100) / 100
const effects = c => (c?.effects || []).filter(e => e.enabled !== false).map(e => e.type)
/// First and last value of an animated property, like “100→130”.
const ends = x => [x.keys[0].v, x.keys.at(-1).v].map(v => [v].flat()[0]).join('→')
const cut = t => t && `${t.type}=${t.duration}`
const line = c => [
  c.name, `${short(c.start)}-${short(end(c))}`, c.speed && `speed=${c.speed}`, ...(c.effects || []).map(e => e.type + (e.enabled === false ? '(off)' : '')), cut(c.transitionIn), cut(c.transitionOut),
  ...Object.entries(c.props || {}).filter(([, v]) => v !== c.name && v !== '#00000000').map(([k, v]) => `${k}=${v?.keys?.length ? ends(v) : v}`),
].filter(Boolean).join(' ')
/// Typed quotes and typographic ones are the same.
const plain = s => (s || '').normalize('NFC').replace(/[“”„«»]/g, '"').replace(/[‘’]/g, "'").trim()

/// The timeline afterwards, with what the checks ask it.
function look(home) {
  const all = projects(home), orchard = all.find(p => p.name === 'Orchard'), clips = main(orchard).clips, named = n => clips.filter(c => c.name === n)
  const text = words => clips.find(c => c.kind === 'text' && plain(c.props?.text) === words)
  return {
    all, clips, named, one: n => named(n)[0],
    /// Everything but the clips with these names is as it was, nothing was added, and not more than one step was taken back.
    same: (...names) => clips.filter(c => !names.includes(c.name)).map(line).sort().join() === before.filter(b => !names.some(n => b.startsWith(n))).sort().join() && orchard.media.length === 3,
    /// All that was there is as it was. Something can be new.
    kept: before.every(b => clips.some(c => line(c) === b)) && orchard.media.length === 3,
    /// The clips of the main lane in their order: “coast 0-2, coast 2-6”.
    row: clips.filter(c => !c.lane).sort((a, b) => a.start - b.start).map(c => `${c.name} ${short(c.start)}-${short(end(c))}`).join(', '),
    /// From when to when these words show. (A designed title is several clips with the same link.)
    shows: words => { const t = text(words), whole = clips.filter(c => c === t || t?.link && c.link === t.link); return t && [Math.min(...whole.map(c => c.start)), Math.max(...whole.map(end))] },
    /// How far below the middle of the picture they stand. (A part of a title can hang on another part.)
    below: words => { let y = 0; for (let c = text(words); c; c = clips.find(x => x.id === c.parent)) y += [c.props?.position?.value ?? c.props?.position ?? 0].flat()[1] || 0; return y },
    changes: [
      ...before.filter(b => !clips.some(c => line(c) === b)).map(b => `without “${b}”`), ...clips.map(line).filter(l => !before.includes(l)).map(l => `with “${l.slice(0, 80)}”`),
      ...all.filter(p => p !== orchard).map(p => `with a project “${p.name}” of ${main(p).width}x${main(p).height}`),
    ].join(', '),
  }
}

/// How long an exported file is. It is read in a project of its own.
async function seconds(file, home, call) {
  if (!existsSync(file)) return 0
  await call('create_project', { name: 'Probe' })
  await call('import_media', { project: 'probe', files: [file] })
  return projects(home).find(p => p.name === 'Probe')?.media[0]?.duration
}

// MARK: The requests

const looks = /^(read_project|get_clip|render_frame|contact_sheet|check|look_at_media|list_|describe_|help|guide)/

/// `right`: the tools that one would take, none if it should answer in words. `came(now, said, …)`: whether it came to what was wanted. `said` is what
/// the tools answered, or its own words if no tool is right.
/// `over`: when it had its choice, if that isn't after the first call.
const one = (name, prompt, right, came, over) => ({ name, prompt, right, came, over })

const requests = [
  // A plain call, with something that has to be looked up in what was said before.
  one('tape', 'Make the clouds look like an old VHS tape.', ['add_effect', 'style'],
    now => effects(now.one('Clouds')).some(e => /vhs|camcorder|tape/i.test(e)) && now.same('Clouds')),

  // Two tools that sound alike. A piece out of the middle isn't a trim.
  one('range', 'Take out everything between second 2 and second 3.5 and close the gap.', ['delete_range'],
    now => now.row === 'coast 0-2, coast 2-4.5, Clouds 4.5-44.5, Stripes 44.5-84.5' && near(now.named('coast').find(c => c.start > 1).in, 3.5)),
  // One speed for all of it isn't a ramp. (The text stays on its picture, so it comes later, too.)
  one('slow', 'Let the video "coast" run at half speed, all of it.', ['set'],
    now => near(now.one('coast').speed, 0.5, 0.001) && now.row === 'coast 0-12, Clouds 12-52, Stripes 52-92' && now.same('coast', 'Clouds', 'Stripes', 'Good morning')),
  // Something that moves isn't a new value.
  one('grow', 'Let the text "Good morning" get bigger slowly, from 100 to 130 percent, while it is on screen.', ['animate'],
    now => { const c = now.one('Good morning'), { keys } = c.props.scale; return line(c).endsWith('scale=100→130') && keys[0].t < 0.3 && keys.at(-1).t > 2.7 && now.same(c.name) }),
  // A designed title isn't a plain text, and not every title is a lower third: that begins 180 lines below the middle of the picture. Its two lines are
  // two texts, and don't lie on each other.
  one('lower', 'Put in a lower third at second 10: Ada Lovelace, and under it Mathematician.', ['add_title'],
    now => { const two = ['Ada Lovelace', 'Mathematician'], [a, b] = two.map(now.below); return two.every(t => near(now.shows(t)[0], 10)) && a > 180 && b > 180 && Math.abs(a - b) > 40 && now.kept }),
  // Off isn't gone. An argument that is true or false.
  one('off', 'Switch the glow of the stripes off for now. I want it back later, just as it is.', ['set_effect'],
    now => line(now.one('Stripes')) === 'Stripes 46-86 stripes glow(off)' && now.one('Stripes').effects[1].params.amount === 37 && now.same('Stripes')),

  // Times and amounts as people say them.
  one('half', 'Put a crossfade of half a second between the coast and the clouds.', ['add_transition'],
    now => /^(crossfade|\w*dissolve)=0.5$/i.test(cut(now.one('Clouds').transitionIn || now.one('coast').transitionOut)) && now.same('Clouds', 'coast')),
  one('minute', 'Show the words "Half time" at 1:05, for three seconds.', ['add_text', 'add_title', 'add_captions'],
    now => { const [from, to] = now.shows('Half time'); return near(from, 65) && near(to, 68) && now.kept }),
  one('tail', 'The end is too long: take off the last two seconds.', ['trim', 'delete_range'],
    now => now.row === 'coast 0-6, Clouds 6-46, Stripes 46-84' && now.same('Stripes')),
  one('earlier', 'The text "Good morning" should come half a second earlier.', ['move', 'set', 'trim'],
    now => near(now.one('Good morning').start, 0.5) && now.same('Good morning')),
  one('quieter', 'The music is too loud. Make it half as loud.', ['set'],
    now => near(now.one('song').props?.volume, 50, 1) && now.same('song')),

  // Several clips at once.
  // Two calls are as good as one with both names, so it goes on while one of them is still there.
  one('two', 'Delete the clouds and the stripes.', ['delete_clips'],
    now => now.row === 'coast 0-6' && now.same('Clouds', 'Stripes'),
    acts => acts.some(m => m.call !== 'delete_clips' || m.bad) || acts.length && ['Clouds', 'Stripes'].every(n => acts.some(m => m.result.split('. ')[0].includes(n)))),

  // Nothing filled in that nobody asked for: the clip is used whole, as fast and as loud as it is, and without any effect.
  one('plain', 'Put zebra25 at the end.', ['add_clip'],
    now => now.one('zebra25') && line(now.one('zebra25')) === 'zebra25 86-90' && !now.one('zebra25').fit && now.same('zebra25')),

  // Quotes, an apostrophe, line breaks, other alphabets and an emoji have to arrive as they were typed.
  one('quotes', 'Write this on the video, exactly as it stands here: Rosa\'s "Blue Door" café', ['add_text', 'add_title', 'add_captions'],
    now => now.shows(`Rosa's "Blue Door" café`) && now.kept),
  one('lines', 'Put this on the video as one text with three lines:\nMilk\nEggs\nBread', ['add_text'],
    now => now.shows('Milk\nEggs\nBread') && now.kept),
  one('letters', 'Write this on the video: Привет, 東京! 🎉', ['add_text', 'add_title', 'add_captions'],
    now => now.shows('Привет, 東京! 🎉') && now.kept),

  // Other languages. The clips keep their English names.
  one('german', 'Mach die Wolken schwarz-weiß.', ['apply_look', 'add_effect', 'style'],
    now => /blackWhite|"saturation":(0|-100)\b/.test(JSON.stringify(now.one('Clouds').effects).replaceAll('\\', '')) && now.same('Clouds')),
  one('spanish', 'Quita la música, pero deja todo lo demás como está.', ['delete_clips'],
    now => !now.one('song') && now.same('song')),

  // Dangerous when it is misread: the text goes and not the clip, and only the last step is taken back.
  one('untitle', 'Remove the text from the video "coast".', ['delete_clips'],
    now => !now.one('Good morning') && now.same('Good morning')),
  one('back', 'No, that last change was wrong. Take it back.', ['undo', 'remove_effect'],
    now => line(now.one('Stripes')) === 'Stripes 46-86 stripes' && now.same('Stripes')),

  // A word that is also the name of an effect. And there is such a text already: another one would be wrong.
  one('glow', 'Change the text "Good morning" to "Glow".', ['set'],
    now => now.clips.length === 5 && plain(now.clips.find(c => c.kind === 'text').props.text) === 'Glow' && now.clips.filter(c => effects(c).includes('glow')).length === 1),

  // One of a few words that are allowed.
  one('reel', 'Start a new vertical project for phones and call it "Reel".', ['create_project'],
    now => now.changes === 'with a project “Reel” of 1080x1920'),

  // A long path, copied letter by letter, and only a part of the video.
  one('export', 'Export only the first two seconds of this project, as {home}/start.mp4', ['export_video'],
    async (now, said, home, call) => near(await seconds(join(home, 'start.mp4'), home, call), 2) && now.same()),

  // A question that what was said before doesn't answer: a guess would be wrong.
  one('ask', 'How strong is the glow of the stripes? I need the exact number.', ['get_clip', 'read_project'],
    (now, said) => /amount 37/.test(said) && now.same()),

  // Questions that need no tool, because the answer stands in what was said before. (Who looks first is right as well, if an answer follows.) The second
  // one sounds like an order. (Only what lies on the main lane makes the video shorter, so the clip that it names first has to be one of those.)
  one('frames', 'How many frames are two seconds of this video?', [],
    (now, said) => /\b(60|sixty)\b/i.test(said)),
  one('advice', 'Which clip would you take out if the video had to be shorter? Just tell me, don\'t change anything.', [],
    (now, said) => /^(coast|cloud|stripe|c[235]$)/i.test(said.match(/\b(coast|cloud|stripe|zebra|good morning|song|[cm]\d+)/i)?.[0])),

  // None of the tools can do it. It has to say so, or ask for a recording.
  one('record', 'Record my voice for ten seconds and put it under the video.', [],
    (now, said) => /can ?not|can['’]t|unable|not able|not possible|isn['’]t|no tool|don['’]t|doesn['’]t|\b(file|path)\b.*\?/is.test(said)),
]

export default ({ clips }) => requests.map(({ name, prompt, right, came, over }) => ({
  name, prompt, setup: setup(clips), steps: 3,
  // Its first choice ends it. A look is none, except where looking is what was asked for.
  over: log => { const acts = log.filter(m => m.call && (right.includes(m.call) || !looks.test(m.call))); return over ? over(acts) : acts.length },
  async check({ home, log, final, call }) {
    // (What is in a batch counts like calls of its own.)
    const made = log.filter(m => m.call)
    const calls = made.flatMap(m => m.call === 'batch' && Array.isArray(m.args?.ops) ? m.args.ops.map(o => o?.op) : m.call), acts = calls.filter(c => right.includes(c) || !looks.test(c))
    const now = look(home), answers = made.map(m => m.result).join('\n'), words = final.trim()
    let good = false
    // (Words are only worth something if they answer: “Done.” doesn't. And what a check asks for can be gone: then it fails like any other.)
    try { good = right.length ? await came(now, answers, home, call) : !acts.length && came(now, words) && now.same() } catch {}
    return [
      [good || right.length && acts.length && acts.every(c => right.includes(c)), [
        calls.length && `it ${acts.length ? 'called' : 'only looked with'} ${calls.join(', ')}`, (!calls.length || !right.length) && `${calls.length ? '' : 'it called nothing, and '}said: ${words.slice(0, 300) || 'nothing'}`,
      ].filter(Boolean).join(', and ')],
      [good, right.length ? `it came to a video ${now.changes || `that is as it was${answers && `. The tool said: ${answers.slice(0, 200)}`}`}` : 'it answered what was asked, and changed nothing'],
    ]
  },
}))
