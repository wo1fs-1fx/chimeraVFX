// Four short videos and a song for the tasks, made by chimeraVFX itself, so that nobody has to bring any. Their lengths and frame rates
// matter: the tasks count on them.

import { existsSync, mkdirSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'

const videos = [
  { file: 'coast.mp4', generator: 'poolWater', seconds: 6, fps: 30, sound: true },
  { file: 'hills60.mp4', generator: 'aurora', seconds: 5, fps: 60, sound: true },
  { file: 'zebra25.mp4', generator: 'stripes', seconds: 4, fps: 25, sound: true },
  { file: 'parrot2398.mov', generator: 'confetti', seconds: 4, fps: 23.976, sound: false },
]

/// Puts what is missing into `folder`. `call` calls a tool of chimeravfx.
export async function makeClips(folder, call) {
  mkdirSync(folder, { recursive: true })
  if (!existsSync(join(folder, 'song.wav'))) writeFileSync(join(folder, 'song.wav'), wav(24, song))
  if (!existsSync(join(folder, 'wind.wav'))) writeFileSync(join(folder, 'wind.wav'), wav(6, wind))
  const must = async (name, args) => { const r = await call(name, args); if (r.bad) throw new Error(`${name}: ${r.text}`) }
  for (const v of videos) {
    const file = join(folder, v.file), project = v.file.replace(/\..*/, '')
    if (existsSync(file)) continue
    await must('create_project', { name: project, width: 1920, height: 1080, fps: v.fps })
    await must('add_generator', { project, generator: v.generator, duration: v.seconds })
    if (v.sound) await must('add_clip', { project, media: join(folder, 'wind.wav'), at: 0, end: 'end' })
    await must('export_video', { project, file, wait: 120 })
    if (!existsSync(file)) throw new Error(`${v.file} wasn't written.`)
  }
}

// MARK: Sound

const rate = 44100

/// Drums at 120 beats a minute, the first one at 0, over a bass that changes with every bar.
function song(t) {
  const beat = t % 0.5, bar = Math.floor(t / 2) % 4, off = (t + 0.25) % 0.5
  const kick = Math.sin(2 * Math.PI * (50 * beat + 5 * (1 - Math.exp(-beat * 30)))) * Math.exp(-beat * 9)
  const hat = (Math.random() * 2 - 1) * Math.exp(-off * 70)
  const bass = Math.sin(2 * Math.PI * [55, 65.41, 49, 73.42][bar] * t) * Math.min(1, beat * 12)
  return kick * 0.7 + hat * 0.12 + bass * 0.18
}

const wind = t => (Math.random() * 2 - 1) * 0.02 * (1 + Math.sin(t * 2))

/// One channel of 16 bits.
function wav(seconds, sound) {
  const n = Math.round(seconds * rate), b = Buffer.alloc(44 + n * 2)
  b.write('RIFF', 0); b.writeUInt32LE(36 + n * 2, 4); b.write('WAVEfmt ', 8); b.writeUInt32LE(16, 16); b.writeUInt16LE(1, 20); b.writeUInt16LE(1, 22)
  b.writeUInt32LE(rate, 24); b.writeUInt32LE(rate * 2, 28); b.writeUInt16LE(2, 32); b.writeUInt16LE(16, 34); b.write('data', 36); b.writeUInt32LE(n * 2, 40)
  for (let i = 0; i < n; i++) b.writeInt16LE(Math.round(Math.max(-1, Math.min(1, sound(i / rate))) * 32000), 44 + i * 2)
  return b
}
