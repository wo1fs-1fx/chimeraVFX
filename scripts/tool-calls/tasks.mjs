// Editing jobs as a person would ask for them, and how to tell whether they were done.
//
// A task has a name, a prompt, `setup` (calls that are made before the model starts) and `check`. A check gets {home, final, log, call}: the
// folder with the projects, the model's last words, everything it did, and a way to call tools itself. It answers with a list of
// [whether it is so, what was found]. The checks read the project file and the exported video. What the tools or the model say about their
// work proves nothing. “{home}” is that folder in a prompt, too.

import { existsSync, readdirSync, readFileSync } from 'node:fs'
import { join } from 'node:path'

export const system = 'You are a video editing agent. You edit with the chimeravfx tools. Work until the job is finished, check your work, then say briefly what you did.'

// MARK: Reading projects

const projects = home => readdirSync(join(home, 'Projects')).filter(f => f.endsWith('.json')).map(f => { const j = JSON.parse(readFileSync(join(home, 'Projects', f))); return j.project || j })
const main = p => p.comps.find(c => c.id === p.main) || p.comps[0]
/// The project that was worked on: models sometimes make a second one and leave it empty.
const fullest = home => projects(home).sort((a, b) => main(b).clips.length - main(a).clips.length)[0]
const end = c => c.start + c.duration
const last = clips => clips.reduce((m, c) => Math.max(m, end(c)), 0)
const isPicture = c => ['video', 'image', 'comp', 'solid', 'generator', 'shape', 'text'].includes(c.kind)
/// The clips of the main lane in their order.
const row = p => main(p).clips.filter(c => (c.lane || 0) === 0 && isPicture(c)).sort((a, b) => a.start - b.start)
const noGaps = clips => clips.every((c, i) => i === 0 || near(c.start, end(clips[i - 1]), 0.001))
/// The keyframes of an animated property, an empty list for a plain value.
const keys = x => x?.keys || []
const effects = c => (c?.effects || []).map(e => e.type)
const near = (a, b, by = 0.05) => Math.abs(a - b) <= by
const text = x => JSON.stringify(x ?? null)

/// What is in an exported file: size, length and sound. It is read in a project of its own, after everything else was looked at.
async function probe(home, call, file) {
  if (!existsSync(file)) return null
  await call('create_project', { name: 'Probe' })
  await call('import_media', { project: 'probe', files: [file] })
  const m = projects(home).find(p => p.name === 'Probe')?.media[0]
  return m ? { width: m.width, height: m.height, seconds: m.duration, sound: m.hasAudio } : null
}

// MARK: The tasks

export default ({ clips }) => {
  const trip = [
    ['create_project', { name: 'Trip', width: 1920, height: 1080, fps: 30 }],
    ['add_clip', { project: 'trip', media: `${clips}/coast.mp4` }],
    ['add_clip', { project: 'trip', media: `${clips}/zebra25.mp4` }],
  ]
  return [
    {
      name: 'trailer',
      prompt: `Make a vertical video (1080x1920) called "City Night", about 12 seconds long. Use these four clips, about 3 seconds each: ${clips}/coast.mp4, ${clips}/hills60.mp4, ${clips}/zebra25.mp4, ${clips}/parrot2398.mov. Fill the frame. Put a crossfade between all clips. Put the song ${clips}/song.wav under it, fading out at the end. Show the title "CITY NIGHT" in the first 3 seconds with an animation. When it is done, export it to {home}/city.mp4.`,
      async check({ home, call }) {
        const p = fullest(home), c = main(p), l = row(p), song = c.clips.find(x => x.kind === 'audio'), length = last(c.clips.filter(isPicture))
        // A designed title is a composition of its own.
        const title = c.clips.find(x => x.kind === 'text' || x.kind === 'comp' && text(p.comps.find(k => k.id === x.comp)).toUpperCase().includes('CITY NIGHT'))
        const file = await probe(home, call, join(home, 'city.mp4'))
        return [
          [c.width === 1080 && c.height === 1920, `the frame is ${c.width}x${c.height}`],
          [l.filter(x => x.kind === 'video').length === 4, `${l.length} clips on the main lane`],
          [length > 10.5 && length < 13.6, `the pictures last ${length} s`],
          [l.slice(1).filter(x => x.transitionIn).length + l.slice(0, -1).filter(x => x.transitionOut).length >= 3, 'a transition on all three cuts'],
          [l.every(x => x.fit === 'fill' || text(x.props).includes('scale')), 'the clips fill the frame'],
          [song?.start < 0.5, 'the song is there from the start'],
          [song && end(song) < 14, `the song ends with the video (${song && end(song)})`],
          [song?.props?.fadeOut > 0 || keys(song?.props?.volume).length > 1, 'the song fades out'],
          [title && title.start < 1 && end(title) <= 4.1, `the title is in the first 3 s (${title && `${title.start} to ${end(title)}`})`],
          [title && (title.kind === 'comp' || text(title).includes('"keys"') || Object.values(title.props || {}).some(x => x?.expression)), 'the title moves'],
          [file && file.width === 1080 && file.height === 1920 && file.seconds > 10.5 && file.seconds < 14 && file.sound, `the exported file: ${text(file)}`],
        ]
      },
    },
    {
      name: 'looks', setup: trip,
      prompt: 'In the project "Trip": make the first clip look like an oil painting, and the second one like an old VHS tape with strong tracking errors. Then put a crossfade of half a second between them.',
      check({ home }) {
        const [a, b] = row(fullest(home)), cut = b?.transitionIn || a?.transitionOut, tape = b?.effects?.find(e => e.type === 'vhs')
        return [
          [effects(a).includes('oilPaint') && !effects(b).includes('oilPaint'), `the first clip has ${effects(a)}`],
          [tape && !effects(a).includes('vhs'), `the second clip has ${effects(b)}`],
          [Object.keys(tape?.params || {}).length > 0, 'the tape has settings of its own'],
          [cut && near(cut.duration, 0.5), `the transition: ${text(cut)}`],
        ]
      },
    },
    {
      name: 'pushin', setup: [...trip, ['add_text', { project: 'trip', text: 'Hello', at: 1, duration: 3 }]],
      prompt: 'In the project "Trip", let the first clip slowly zoom in from 100% to 120% over its whole length, with a soft start and end (easy ease). And let the text "Hello" fade out during its last half second.',
      check({ home }) {
        const p = fullest(home), a = row(p)[0], hello = main(p).clips.find(c => c.kind === 'text'), zoom = keys(a?.props?.scale), fade = keys(hello?.props?.opacity)
        const size = k => { const v = k?.v ?? k?.value; return Array.isArray(v) ? v[0] : v?.x ?? v }
        return [
          [zoom.length === 2, `keyframes of the scale: ${text(zoom)}`],
          [near(size(zoom[0]), 100, 1) && near(size(zoom.at(-1)), 120, 1), 'it goes from 100 to 120'],
          [zoom[0]?.t < 0.05 && zoom.at(-1)?.t > a.duration - 0.2, 'over the whole clip'],
          // (A keyframe without an ease is only a time and a value.)
          [zoom.some(k => Object.keys(k).some(x => !['t', 'v', 'value', 'id'].includes(x))), 'with an ease'],
          [fade.length > 1 && near(size(fade.at(-1)), 0, 1) && fade.at(-2).t > hello.duration - 0.8, `the text fades: ${text(fade)}`],
        ]
      },
    },
    {
      name: 'beats',
      setup: [['create_project', { name: 'Beat', width: 1920, height: 1080, fps: 30 }], ['import_media', { project: 'beat', files: ['coast.mp4', 'hills60.mp4', 'zebra25.mp4', 'parrot2398.mov', 'song.wav'].map(f => `${clips}/${f}`) }]],
      prompt: 'The project "Beat" has four videos and a song. Put the song on the timeline and cut the videos to its beat: a new shot every four beats, for 16 seconds, going through the videos again and again. Use a glitchy transition on every second cut.',
      check({ home }) {
        const p = fullest(home), l = row(p), song = main(p).clips.find(x => x.kind === 'audio'), changes = l.filter(x => x.transitionIn || x.transitionOut)
        // The song has a beat every half second.
        const off = l.slice(1).map(x => { const b = (x.start - (song?.start || 0) + (song?.in || 0)) / 0.5; return Math.abs(b - Math.round(b)) * 0.5 })
        return [
          [song, 'the song is on the timeline'],
          [l.length >= 7 && l.length <= 9, `${l.length} shots`],
          [off.length && Math.max(...off) < 0.045, `the cuts are ${off.map(x => x.toFixed(3))} s off the beat`],
          [near(last(l), 16, 0.6), `it ends at ${last(l)}`],
          [new Set(l.map(x => x.media)).size === 4, 'all four videos are used'],
          [changes.length >= 3 && changes.length <= 5, `${changes.length} clips with transitions`],
          [noGaps(l), 'no gaps'],
        ]
      },
    },
    {
      name: 'cutout', setup: trip,
      prompt: 'In the project "Trip", take out everything between second 2 and second 3.5 and close the gap. Then play everything that comes after the cut in slow motion at half speed.',
      check({ home }) {
        const l = row(fullest(home))
        return [
          [l.length === 3, `${l.length} clips`],
          [near(l[0]?.duration, 2), `the first piece lasts ${l[0]?.duration}`],
          [near(l[1]?.in, 3.5), `the second piece starts at ${l[1]?.in} of its file`],
          [l.length > 1 && l.slice(1).every(c => near(c.speed, 0.5, 0.01)), `speeds: ${l.map(c => c.speed ?? 1)}`],
          [near(l[1]?.duration, 5, 0.1) && near(l[2]?.duration, 8, 0.15), `lengths: ${l.map(c => c.duration)}`],
          [noGaps(l), 'no gaps'],
        ]
      },
    },
    {
      name: 'grade', setup: trip,
      prompt: 'Give all clips in the project "Trip" the same warm, cinematic ChimeraFX color grade. Then add some film grain over the whole video.',
      check({ home }) {
        const c = main(fullest(home)), l = c.clips.filter(x => x.kind === 'video'), looks = l.map(x => (x.effects || []).find(e => e.type === 'chimeraFX')), above = c.clips.filter(x => x.kind === 'adjustment')
        const grain = c.clips.filter(x => (x.effects || []).some(e => /grain/i.test(e.type + text(e.params))))
        return [
          [looks.every(Boolean) || above.some(x => effects(x).includes('chimeraFX')), 'every clip has a ChimeraFX look'],
          [!looks.every(Boolean) || new Set(looks.map(e => text(e.params?.look))).size === 1, 'it is the same look'],
          [grain.some(x => x.kind === 'adjustment' && x.duration > 9.5) || l.every(x => grain.includes(x)), `grain on ${grain.map(x => x.name)}`],
        ]
      },
    },
    {
      name: 'intro',
      prompt: 'Create a 5 second intro, 1920x1080, called "Dreams", without any files: a synthwave sunset as background, a big chrome title "Y2K DREAMS" in the middle that pops in with a bounce, some sparkles, and at the end everything fades to black.',
      check({ home }) {
        const p = fullest(home), c = main(p), whole = text(p), used = p.comps.flatMap(k => k.clips.flatMap(effects))
        return [
          [near(last(c.clips), 5, 0.3), `it lasts ${last(c.clips)}`],
          [/synthHorizon|sunset|gradientSky|vaporSun/i.test(used.join()), `the background: ${c.clips.map(x => x.kind)}`],
          [whole.toUpperCase().includes('Y2K DREAMS'), 'the title is there'],
          [used.some(t => /chrome/i.test(t)), `effects: ${used}`],
          [/sparkle|bling|glint|glitter|pixelStars/i.test(whole), 'sparkles'],
          [whole.includes('"keys"'), 'something moves'],
          [c.clips.some(x => x.transitionOut) || /"opacity":\{[^}]*"keys"/.test(whole) || /fadeOut|dipToColor/.test(whole), 'it fades at the end'],
        ]
      },
    },
    {
      name: 'answer', setup: [...trip, ['add_effect', { project: 'trip', clip: 'zebra25', effect: 'kaleidoscope' }]],
      prompt: 'What is on the timeline of the project "Trip" at 7 seconds: which file, and which effect is on it? Only answer, change nothing.',
      check: ({ home, final }) => [
        [/zebra/i.test(final), 'it names the clip'],
        [/kaleidoscope/i.test(final), 'it names the effect'],
        [row(fullest(home)).length === 2 && effects(row(fullest(home))[0]).length === 0, 'nothing was changed'],
      ],
    },
  ]
}
