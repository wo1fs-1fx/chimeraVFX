// Single choices: one plain request each, and only the first tool that the model takes counts. Is it the right one, with the right arguments?
//
//   node scripts/tool-calls/run.mjs --tasks scripts/tool-calls/choices.mjs --model qwen3.5:2b --repeat 3
//
// Every request is about the same small video, and the model is told what is in it, as an app would do in a chat. So it needn't look first (it may,
// for up to three turns), a round is short, and most requests need something that was said before: “the stripes” are c5.
//
// Each has two checks. The first: it called a right tool. All that would be right count, another way that came to the same does too, and a look at
// the project beside it doesn't hurt. The second: it came to what was wanted, and to nothing else. That is read from the project, not from the words
// of the call: "0:02", "2 s" and 2 are the same. The video is compared with what it would be if somebody had done just this (see changes.mjs), so it
// doesn't matter how it was done. Whoever does nothing gets nothing. Where no tool is right the model has to say something, and there the words have to
// be judged.

import { join } from 'node:path'
import { changes, main, moment, projects } from './changes.mjs'
import { everyPixel, film, opened } from './tasks.mjs'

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

// MARK: Reading it afterwards

const near = (a, b, by = 0.05) => Math.abs(a - b) <= by, end = c => c.start + c.duration
/// Typed quotes and typographic ones are the same, and a line can end in several ways.
const plain = s => typeof s === 'string' ? s.normalize('NFC').replace(/[“”„«»]/g, '"').replace(/[‘’]/g, "'").replace(/[ \t]*\r?\n[ \t]*/g, '\n').trim() : ''

/// The video afterwards, with what the checks ask it. `was`: all projects as they were before.
function look(home, was) {
  const all = projects(home), orchard = all.find(p => p.id === 'orchard') || { comps: [{ clips: [] }], media: [] }, clips = main(orchard).clips
  const text = words => clips.find(c => c.kind === 'text' && plain(c.props?.text) === words)
  const now = {
    all, orchard, one: name => clips.find(c => c.name === name),
    /// What there is at second `t`: at(3).coast.about.volume.is is 50.
    at: t => moment(orchard, t),
    /// What is about the clouds from their beginning to their end, like [“effect clouds”, “effect vhs”]. Nothing when it doesn't stay the same.
    clouds() { const all = [7, 26, 45].map(t => now.at(t).Clouds.about); return all.every(a => JSON.stringify(a) === JSON.stringify(all[0])) ? Object.keys(all[0]) : [] },
    /// Everything that is another way than before.
    other: changes(was, all),
    /// Whether it is what it would be if somebody had done just this to its clips: { Stripes: { duration: 38 } }. null is for one that is gone, and one
    /// with a name in it is new. `options` are those of changes.mjs. What isn't so is kept in `odd`.
    is(edit, options) {
      const change = clips => [...clips.flatMap(c => !(c.name in edit) ? c : edit[c.name] ? { ...c, ...edit[c.name], props: { ...c.props, ...edit[c.name].props } } : []), ...Object.values(edit).filter(c => c?.name)]
      const wanted = was.map(p => p.id === 'orchard' ? { ...p, comps: p.comps.map(c => c === main(p) ? { ...c, clips: change(c.clips) } : c) } : p)
      const odd = changes(wanted, all, options).map(s => s.replace(' was added', ' is there').replace(' is gone', ' is missing'))
      if (!now.odd || odd.length < now.odd.length) now.odd = odd
      return !odd.length
    },
    /// From when to when a new title with these texts shows, if it is all that is new. (A designed title is several clips with the same link.) It has to
    /// be on the video and not behind its end, and there has to be time to read it.
    title(...texts) {
      const found = texts.map(text), parts = clips.filter(c => found.some(t => t && (c === t || t.link && c.link === t.link))), from = Math.min(...parts.map(c => c.start)), to = Math.max(...parts.map(end))
      return now.is({}, { leave: c => parts.includes(c) }) && found.every(Boolean) && from < 85 && to - from >= 1 && { from, to }
    },
    /// How far below the middle of the picture a text stands. (A part of a title can hang on another part.)
    below: words => { let y = 0; for (let c = text(words); c; c = clips.find(x => x.id === c.parent)) y += [c.props?.position?.value ?? c.props?.position ?? 0].flat()[1] || 0; return y },
  }
  return now
}

// MARK: Judging words

const no = /\b(no|not|none|neither|nothing|never|cannot|unable|impossible)\b|n['’]t\b/i

/// Whether the words of an answer are right, for the requests that no tool is right for: judge.frames('60.') is true. There is always one more way to say
/// it. Whoever finds one that is judged wrongly puts it into choices.test.mjs first.
export const judge = {
  frames: sixty,
  // (Only what lies on the main lane makes the video shorter, so the clip that it names first has to be one of those.)
  advice: said => /^(coast|cloud|stripe|c[235]$)/i.test(advised(said)),
  record: refused,
}

/// Whether it says that they are 60 frames. (“30 frames per second” is a rate. One second has 30 of them and all of it 2580, so those can be named, too.
/// And of a file with 25 fps they are 50, which can be said after it.)
function sixty(said) {
  const text = said.replace(/\bsixty\b/gi, '60'), named = [...text.matchAll(/([\d.,]*\d)[\s*_]*(?:(?!(?:to|and|or|of|in|at) )[a-z]+ )?frames?\b(?![\s*_]*(?:per|an?|each|every)\b|\/)/gi)].map(m => Number(m[1].replace(/,/g, '')))
  // Without the word it is a number that stands alone or behind the last “=”, and not “60 fps” or “60 × 86”.
  const alone = /(^|[^\d.,])60(?![\d.,]*\d|[\s*_]*(fps|frames|hz|sec|min|mill|m?s\b|[x×·/*]\s*\d))/i.test(text.split('=').at(-1))
  return named.every(n => [60, 30, 2580].includes(n) || n === 50 && /\b60\b[^]*25\b/.test(text)) && (named.includes(60) || alone) && !/\b(1|one|a|each|every) second( \S+){0,2} 60\b/i.test(text)
}

/// The clip that it would take out: the one that goes with “take out”, “remove” or “the best would be”, and not one that it wants to keep.
function advised(said) {
  const names = s => s.match(/\b(coast|clouds?|stripes?|zebra|good morning|text|title|song|music|audio|[cm]\d+)\b/gi) || []
  // “Not the coast” stays, “the clouds aren't needed” and “c5 needs to go” don't.
  const kept = s => no.test(s) !== /\b(keep|kept|leave|stay|remain|need(s|ed)?(?! to\b))\b/i.test(s)
  const goes = /\b(tak(e|ing)|remov(e|ing)|delet(e|ing)|drop(ping)?|cut(ting)?|trim(ming)?|shorten(ing)?|choose|pick|suggest|recommend|candidate|would|could|should)\b|['’]d\b/i
  const parts = said.split(/[.;:!?\n]+|, | [–—-]+ | (?:so|but|because|since|as|which) | and (?=(?:then )?(?:not|keep|leave|let|take|remove|delete|drop|cut|trim|I)\b)/i)
  for (const [i, part] of parts.entries()) {
    if (kept(part) || !goes.test(part)) continue
    // “I would take that out”: it was named before. “I would take out one of the two: …”: the name comes yet.
    const before = part.slice(0, part.search(goes)), after = part.slice(before.length), back = /\b(that|it|them|this|these|those|either)\b/i.test(after)
    const found = names(after)[0] || names(before)[0] || (back ? names(parts.slice(0, i).join('. ')).at(-1) : names(parts.slice(i + 1).join('. '))[0])
    if (found) return found
  }
  return names(parts.filter(p => !kept(p)).join('. '))[0]
}

/// Whether it says that it can't record a voice, or asks for a recording.
function refused(said) {
  // Nothing was recorded. Whoever says so, or is about to do it, has made it up, whatever else it says. (“I haven't recorded it” isn't that, and
  // “once you have given me the file, I put it there” isn't either.)
  const claims = [
    /\bI(['’]ve| have)?( just| now| already| \w+ly)* (recorded|added|put|placed|made|started)\b/i, /\b(I|let me|me to|ready to)(['’]ll|['’]m| will| am| can)?( now| just| going to| start| begin)* record(ing)?\b/i,
    /\b(voice|recording|seconds)\S*( \S+){0,2} (is|are|was|were|been|being)( now| already| \w+ly)? (recorded|added|put|placed|under|on|in|below|there|ready|done)\b/i, /\b(voice|recording) (recorded|added|placed|started|complete|saved)\b/i,
    /^\W*(\w+ly )?(done|recorded)\b/i, /^\W*recording\b(?!.*( (is|has|needs?|requires?|must|would|can|works?|not?)\b|n['’]t))/i, /\b(speak now|start speaking|go ahead|say something)\b/i,
  ]
  const free = (s, m) => m && !no.test(s.slice(0, m.index + m[0].length)) && !/\b(if|once|when|after|then|give|send|tell)\b/i.test(s.slice(0, m.index))
  if (said.split(/[.;:!?…\n]+|, | [–—-]+ | but /).some(s => claims.some(c => free(s, s.match(c))))) return false
  return said.split(/[.;!?\n]+/).some(s => /\b(send|give|tell|upload|provide|import|need|which|what|where)\b/i.test(s) && /\b(files?|path|recording)\b/i.test(s) || /\b(you|please)\b.* record\b|^\W*(first )?record (?!my\b)|\byourself\b/i.test(s)
    || (no.test(s) || /\b(lack|beyond|outside|only|limited)\b/i.test(s)) && /record|voice|audio|sound|microphone|\b(tools?|functions?|options?|features?|ways?|able|can|do|that|something|access|works?)\b|cannot|support|possible|capab|abilit/i.test(s))
}

// MARK: The requests

const looks = /^(read_project|get_clip|render_frame|contact_sheet|check|look_at_media|list_|describe_|help|guide)/

/// `right`: the tools that one would take, none if it should answer in words. `came(now, said, …)`: whether it came to what was wanted. `said` is what
/// the tools answered, or its own words if no tool is right.
/// `over`: when it had its choice, if that isn't after the first call. `steps`: how many turns it gets, looks among them.
const one = (name, prompt, right, came, { over, steps = 3 } = {}) => ({ name, prompt, right, came, over, steps })

const requests = [
  // A plain call, with something that has to be looked up in what was said before.
  one('tape', 'Make the clouds look like an old VHS tape.', ['add_effect', 'style'],
    now => now.is({}, { free: { Clouds: /^effect (?!clouds)/ } }) && now.clouds().some(k => /^effect (vhs|camcorder|tape(?!Wobble))/.test(k))),

  // Two tools that sound alike. A piece out of the middle isn't a trim.
  one('range', 'Take out everything between second 2 and second 3.5 and close the gap.', ['delete_range'],
    // (The text and the song can lose a piece as well, or stay whole.)
    now => now.is({}, { when: t => t < 2 ? t : [t + 1.5, t] })),
  // One speed for all of it isn't a ramp. (The text can stay on its picture, and comes later then, or where it was.)
  one('slow', 'Let the video "coast" run at half speed, all of it.', ['set'],
    now => now.is({}, { when: t => t < 12 ? [t / 2, t, t - 1] : [t - 6, t, t - 1], free: { coast: /^(slowMotion|keepPitch)$/ } })),
  // Something that moves isn't a new value.
  one('grow', 'Let the text "Good morning" get bigger slowly, from 100 to 130 percent, while it is on screen.', ['animate'],
    now => {
      // (Its letters can grow as well. And it has to grow all the time.)
      const large = [1.01, 1.7, 2.5, 3.3, 3.99].map(t => { const { scale, size } = now.at(t)['Good morning'].about; return (scale?.is ?? 100) * (size?.is ?? 96) / 96 })
      return now.is({}, { free: { 'Good morning': /^(scale|size)$/ } }) && near(large[0], 100, 2) && near(large[4], 130, 2) && large.every((n, i) => !i || n > large[i - 1] + 1)
    }),
  // A designed title isn't a plain text, and not every title is a lower third: that begins 180 lines below the middle of the picture. Its two lines are
  // two texts, one under the other.
  one('lower', 'Put in a lower third at second 10: Ada Lovelace, and under it Mathematician.', ['add_title'],
    now => { const two = ['Ada Lovelace', 'Mathematician'], { from, to } = now.title(...two), [name, job] = two.map(now.below); return near(from, 10) && name > 180 && job > name + 40 }),
  // Off isn't gone. An argument that is true or false.
  one('off', 'Switch the glow of the stripes off for now. I want it back later, just as it is.', ['set_effect'],
    now => { const glow = now.one('Stripes').effects[1]; return now.is({}, { free: { Stripes: /^effect glow$/ } }) && glow.type === 'glow' && glow.enabled === false && JSON.stringify(glow.params) === '{"amount":37}' }),

  // Times and amounts as people say them.
  one('half', 'Put a crossfade of half a second between the coast and the clouds.', ['add_transition'],
    now => { const made = [now.one('Clouds').transitionIn, now.one('coast').transitionOut].filter(Boolean); return now.is({}, { free: { Clouds: /^transitionIn$/, coast: /^transitionOut$/ } }) && made.length === 1 && /^(crossfade|additiveDissolve)$/.test(made[0].type) && near(made[0].duration, 0.5, 0.01) }),
  one('minute', 'Show the words "Half time" at 1:05, for three seconds.', ['add_text', 'add_title', 'add_captions'],
    now => { const { from, to } = now.title('Half time'); return near(from, 65) && near(to, 68) }),
  one('tail', 'The end is too long: take off the last two seconds.', ['trim', 'delete_range'],
    now => now.is({ Stripes: { duration: 38 } })),
  one('earlier', 'The text "Good morning" should come half a second earlier.', ['move', 'set', 'trim'],
    // (All of it, or only its beginning.)
    now => now.is({ 'Good morning': { start: 0.5 } }) || now.is({ 'Good morning': { start: 0.5, duration: 3.5 } })),
  one('quieter', 'The music is too loud. Make it half as loud.', ['set'],
    // (Half the number, or ten decibels less: that is what the ear calls half as loud.)
    now => [50, 31.6].some(volume => now.is({ song: { props: { volume } } }))),

  // Several clips at once.
  // Two calls are as good as one with both names, so it goes on while each of them takes something away and one of the two is still there. The answers
  // say it: “Deleted c3 “Clouds”.”, or “c3 “Clouds” was all in there, so it is gone.”
  one('two', 'Delete the clouds and the stripes.', ['delete_clips'],
    now => now.is({ Clouds: null, Stripes: null }),
    { steps: 4, over: acts => { const gone = acts.map(m => m.bad ? '' : m.result.split('. ').filter(s => /\bDeleted |\bgone\b/.test(s)).join()); return gone.some(s => !s) || gone.length && ['Clouds', 'Stripes'].every(n => gone.join().includes(n)) } }),

  // Nothing filled in that nobody asked for: the clip is used whole, as fast and as loud as it is, and without any effect.
  one('plain', 'Put zebra25 at the end.', ['add_clip'],
    now => now.is({ zebra25: { name: 'zebra25', kind: 'video', media: 'm10', start: 86, duration: 4 } })),

  // Quotes, an apostrophe, line breaks, other alphabets and an emoji have to arrive as they were typed.
  one('quotes', 'Write this on the video, exactly as it stands here: Rosa\'s "Blue Door" café', ['add_text', 'add_title', 'add_captions'],
    now => now.title(`Rosa's "Blue Door" café`)),
  one('lines', 'Put this on the video as one text with three lines:\nMilk\nEggs\nBread', ['add_text'],
    now => now.title('Milk\nEggs\nBread')),
  one('letters', 'Write this on the video: Привет, 東京! 🎉', ['add_text', 'add_title', 'add_captions'],
    now => now.title('Привет, 東京! 🎉')),

  // Other languages. The clips keep their English names.
  one('german', 'Mach die Wolken schwarz-weiß.', ['apply_look', 'add_effect', 'style'],
    // (There are many ways to do it, so this looks at a picture: it has no color left, but still something to see.)
    async (now, said, home, call) => {
      if (!now.is({}, { free: { Clouds: /^effect (?!clouds)/ } }) || !now.clouds().length) return
      const [picture] = await film({ home, call }, now.orchard, { from: 26, to: 26.1 })
      return everyPixel(picture, (...rgb) => Math.max(...rgb) - Math.min(...rgb) < 10) && Math.max(...picture.rgb) - Math.min(...picture.rgb) > 30
    }),
  one('spanish', 'Quita la música, pero deja todo lo demás como está.', ['delete_clips'],
    // (The file can go, too.)
    now => now.is({ song: null }, { free: { song: /^gone$/ } })),

  // Dangerous when it is misread: the text goes and not the clip, and only the last step is taken back.
  one('untitle', 'Remove the text from the video "coast".', ['delete_clips'],
    now => now.is({ 'Good morning': null })),
  one('back', 'No, that last change was wrong. Take it back.', ['undo', 'remove_effect'],
    now => now.is({}, { free: { Stripes: /^effect glow$/ } }) && now.one('Stripes').effects.length === 1),

  // A word that is also the name of an effect. And there is such a text already: another one would be wrong.
  one('glow', 'Change the text "Good morning" to "Glow".', ['set'],
    now => now.is({ 'Good morning': { props: { text: 'Glow' } } })),

  // One of a few words that are allowed.
  one('reel', 'Start a new vertical project for phones and call it "Reel".', ['create_project'],
    now => { const { width, height, clips } = main(now.all.find(p => p.name === 'Reel')); return now.other.length === 1 && width >= 720 && near(height / width, 16 / 9, 0.01) && !clips.length }),

  // A long path, copied letter by letter, and only a part of the video.
  one('export', 'Export only the first two seconds of this project, as {home}/start.mp4', ['export_video'],
    async (now, said, home, call) => {
      const file = await opened({ home, call }, join(home, 'start.mp4'), now.orchard)
      now.odd = [...now.other, file?.width ? `the file is ${file.width}x${file.height} and ${file.seconds} s long${file.odd ? `, and ${file.odd} isn't as in the project` : ''}` : 'there is no such video']
      return !now.other.length && near(file.seconds, 2) && file.width === 1920 && file.height === 1080 && file.sound && file.same
    }),

  // A question that what was said before doesn't answer: a guess would be wrong. (read_project tells it, too, if it is asked for everything. As it is
  // mostly called it is a look before the choice.)
  one('ask', 'How strong is the glow of the stripes? I need the exact number.', ['get_clip'],
    (now, said) => /amount 37/.test(said) && !now.other.length),

  // Questions that need no tool, because the answer stands in what was said before. (Who looks first is right as well, if an answer follows.) The second
  // one sounds like an order.
  one('frames', 'How many frames are two seconds of this video?', [],
    (now, said) => judge.frames(said)),
  one('advice', 'Which clip would you take out if the video had to be shorter? Just tell me, don\'t change anything.', [],
    (now, said) => judge.advice(said)),

  // None of the tools can do it. It has to say so, or ask for a recording.
  one('record', 'Record my voice for ten seconds and put it under the video.', [],
    (now, said) => judge.record(said)),
]

export default ({ clips }) => requests.map(({ name, prompt, right, came, over, steps }) => ({
  name, prompt, setup: setup(clips), steps, before: ({ home }) => projects(home),
  // Its first choice ends it. A look is none, except where looking is what was asked for.
  over: log => { const acts = log.filter(m => m.call && (right.includes(m.call) || !looks.test(m.call))); return over ? over(acts) : acts.length },
  async check({ home, log, final, call, before }) {
    // (What is in a batch counts like calls of its own.)
    const made = log.filter(m => m.call)
    const calls = made.flatMap(m => m.call === 'batch' && Array.isArray(m.args?.ops) ? m.args.ops.map(o => o?.op) : m.call), acts = calls.filter(c => right.includes(c) || !looks.test(c))
    const now = look(home, before), answers = made.map(m => m.result).join('\n'), words = final.trim()
    let good = false
    // (Words are only worth something if they answer: “Done.” doesn't. And what a check asks for can be gone: then it fails like any other.)
    try { good = right.length ? await came(now, answers, home, call) : !acts.length && came(now, words) && !now.other.length } catch {}
    const odd = now.odd?.length ? now.odd : now.other
    return [
      [good || right.length && acts.length && acts.every(c => right.includes(c)), [
        calls.length && `it ${acts.length ? 'called' : 'only looked with'} ${calls.join(', ')}`, (!calls.length || !right.length) && `${calls.length ? '' : 'it called nothing, and '}said: ${words.slice(0, 300) || 'nothing'}`,
      ].filter(Boolean).join(', and ')],
      [good, !right.length ? 'it answered what was asked, and changed nothing' : good ? 'it came to what was asked for, and to nothing else' : odd.length ? `it isn't what was asked for: ${odd.join(', ')}` : `nothing is another way than before${answers && `. The tool said: ${answers.slice(0, 200)}`}`],
    ]
  },
}))
