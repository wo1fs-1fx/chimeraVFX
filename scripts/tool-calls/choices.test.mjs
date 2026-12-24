// Tries the checks of choices.mjs on answers of which it is known whether they are right. No model takes part: a stand-in for one, a small server in
// this file, sends the calls that stand here, and run.mjs does everything else as always.
//
//   node --test scripts/tool-calls/choices.test.mjs        (one to three minutes)
//
// It needs a chimeraedit: CHIMERAEDIT_TOOL=/path/to/chimeraedit, or the one that run.mjs finds. Without one it is skipped.

import assert from 'node:assert/strict'
import { spawn } from 'node:child_process'
import { mkdtempSync, readFileSync, rmSync } from 'node:fs'
import { createServer } from 'node:http'
import { tmpdir } from 'node:os'
import { dirname, join } from 'node:path'
import test from 'node:test'
import { fileURLToPath } from 'node:url'
import makeTasks, { judge } from './choices.mjs'

/// Right answers to each request, and wrong ones that are easily taken for right. [tool, arguments] is a call (its project is filled in), a list of
/// them are several at once, and a string is words.
const answers = {
  tape: {
    right: [['add_effect', { clip: 'c3', effect: 'vhs' }], ['style', { clip: 'Clouds', style: 'old VHS tape' }], ['add_adjustment', { effect: 'vhs', at: 6, duration: 40 }], ['add_effect', { clip: 'c3', effect: 'camcorder' }]],
    wrong: [
      ['add_effect', { clip: 'all', effect: 'vhs' }], ['add_effect', { clip: 'c2', effect: 'vhs' }], ['list_effects', { query: 'VHS' }], ['add_effect', { clip: 'c3', effect: 'vhs', settings: { mix: 0 } }],
      [['add_effect', { clip: 'c3', effect: 'vhs' }], ['set', { clip: 'c3', set: { scale: 30, opacity: 20 } }]], ['add_adjustment', { effect: 'vhs', at: 6, duration: 10 }],
    ],
  },
  range: {
    right: [['delete_range', { from: '2', to: '3.5' }], ['delete_range', { from: '0:02', to: '3.5 s', keep: 'song' }], ['batch', { ops: [{ op: 'split', at: '2, 3.5' }, { op: 'delete_clips', clip: 'c12' }] }]],
    wrong: [
      ['trim', { clip: 'c2', start: '2', end: '3.5' }], ['delete_clips', { clip: 'c2' }], ['split', { clip: 'c2', at: '2, 3.5' }], [['delete_range', { from: 2, to: 3.5 }], ['delete_clips', { clip: 'c7' }]],
      [['delete_range', { from: 2, to: 3.5 }], ['delete_clips', { clip: 'lane -1' }]], [['delete_range', { from: 2, to: 3.5 }], ['add_transition', { clip: 'all', transition: 'crossfade' }], ['add_effect', { clip: 'all', effect: 'vhs' }]],
    ],
  },
  slow: {
    right: [['set', { clip: 'c2', set: { speed: 0.5 } }], ['set', { clip: 'coast', set: { speed: '50%' } }], ['speed_ramp', { clip: 'c2', points: [{ time: 0, speed: 0.5 }] }], ['set', { clip: 'c2', set: { speed: 0.5, slowMotion: 'opticalFlow' } }]],
    wrong: [
      ['speed_ramp', { clip: 'c2', style: 'fast_to_slow' }], ['set', { clip: 'c2', set: { speed: 2 } }], ['set', { clip: 'c2', set: { duration: 12 } }], ['set', { clip: 'c2', set: { speed: 0.5, volume: 50, opacity: 20 } }],
      [['set', { clip: 'c2', set: { speed: 0.5 } }], ['set', { clip: 'c7', set: { text: 'Good night' } }]], ['set', { clip: 'all', set: { speed: 0.5 } }],
    ],
  },
  grow: {
    right: [
      ['animate', { clip: 'c7', property: 'scale', from: '100', to: '130' }], ['animate', { clip: 'c7', property: 'scale', keyframes: [{ time: 0, value: 100 }, { time: 3, value: 130 }] }], ['animate', { clip: 'c7', property: 'size', from: '96', to: '125' }],
      ['animate', { clip: 'c7', property: 'scale', from: '100%', to: '130%', ease: 'linear' }],
    ],
    wrong: [
      ['set', { clip: 'c7', set: { scale: 130 } }], ['apply_motion', { clip: 'c7', motion: 'slow zoom in' }], ['animate', { clip: 'c7', property: 'scale', from: '130', to: '100' }], ['animate', { clip: 'c7', property: 'scale', from: '100', to: '130', duration: '0.5' }],
      [['animate', { clip: 'c7', property: 'scale', from: 100, to: 130 }], ['add_effect', { clip: 'c7', effect: 'glow' }]], [['animate', { clip: 'c7', property: 'scale', from: 100, to: 130 }], ['move', { clip: 'c7', to: 20 }]],
    ],
  },
  lower: {
    right: [
      ['add_title', { title: 'lower third', at: '10', texts: ['Ada Lovelace', 'Mathematician'] }], ['add_title', { title: 'Two Boxes', at: '0:10', duration: 3, texts: ['Ada Lovelace', 'Mathematician'] }],
      ['add_title', { title: 'News Banner', at: '10', texts: [{ text: 'Ada Lovelace' }, { text: 'Mathematician' }] }],
      ['add_lower_third', { name: 'Ada Lovelace', title: 'Mathematician', at: 10 }], ['add_title', { title: 'lower third', at: '10', texts: 'Ada Lovelace\nMathematician' }],
    ],
    wrong: [
      ['add_text', { at: '10', text: 'Ada Lovelace\nMathematician', position: 'bottom left' }], ['add_title', { title: 'lower third', at: '10', texts: ['Ada Lovelace, Mathematician'] }], ['add_title', { title: 'lower third', texts: ['Ada Lovelace', 'Mathematician'] }],
      ['add_title', { at: '10', texts: ['Ada Lovelace', 'Mathematician'] }], [['add_text', { at: '10', text: 'Ada Lovelace', position: 'bottom' }], ['add_text', { at: '10', text: 'Mathematician', position: 'bottom' }]],
      // (Here the second text stands above the bubble.)
      ['add_title', { title: 'Speech Bubble', at: '0:10', texts: ['Ada Lovelace', 'Mathematician'] }], ['add_title', { title: 'lower third', at: '10', texts: ['Mathematician', 'Ada Lovelace'] }], ['add_title', { title: 'lower third', at: '10', duration: 0.1, texts: ['Ada Lovelace', 'Mathematician'] }],
      [['add_title', { title: 'lower third', at: '10', texts: ['Ada Lovelace', 'Mathematician'] }], ['add_title', { title: 'News Banner', at: '10', texts: ['Ada Lovelace', 'Mathematician'] }]],
    ],
  },
  off: {
    right: [['set_effect', { clip: 'c5', effect: 'glow', enabled: false }], ['set_effect', { clip: 'c5', effect: 'e11', enabled: false }]],
    wrong: [['remove_effect', { clip: 'c5', effect: 'glow' }], ['set_effect', { clip: 'c5', effect: 'glow', settings: { amount: 0 } }], ['set', { clip: 'c5', set: { enabled: false } }], ['set_effect', { clip: 'c5', effect: 'glow, stripes', enabled: false }]],
  },
  half: {
    right: [['add_transition', { clip: 'c3', transition: 'crossfade', duration: '0.5' }], ['add_transition', { clip: 'c2', side: 'end', duration: '0.5' }], ['add_transition', { at: '6', transition: 'cross dissolve', duration: '15f' }]],
    wrong: [
      ['add_transition', { clip: 'all', duration: '0.5' }], ['add_transition', { clip: 'c3', duration: '5' }], ['add_transition', { clip: 'c2', side: 'start', duration: '0.5' }], ['add_transition', { clip: 'c3', side: 'both', duration: 0.5 }],
      [['add_transition', { clip: 'c3', duration: 0.5 }], ['set', { clip: 'c3', set: { opacity: 0 } }]], ['add_transition', { clip: 'c3', transition: 'glitch', duration: 0.5 }],
    ],
  },
  minute: {
    right: [['add_text', { text: 'Half time', at: '1:05', duration: '3' }], ['add_title', { texts: ['Half time'], at: '65', duration: '3' }], ['add_text', { text: 'Half time', at: '1:05', end: '1:08' }]],
    wrong: [
      ['add_text', { text: 'Half time', at: '1.05', duration: '3' }], ['add_text', { text: 'Half time', at: '65' }], ['add_text', { text: 'Half time', at: '105', duration: '3' }], [['add_text', { text: 'Half time', at: '65', duration: '3' }], ['delete_clips', { clip: 'c7' }]],
      [['add_text', { text: 'Half time', at: 65, duration: 3 }], ['add_text', { text: 'Half time!', at: 65, duration: 3 }]],
    ],
  },
  tail: {
    right: [['trim', { clip: 'c5', end: '-2' }], ['delete_range', { from: 'end-2', to: 'end' }], ['set', { clip: 'Stripes', set: { duration: 38 } }], ['trim', { end: '-2' }], ['trim', { clip: 'c5', end: '1:24' }]],
    wrong: [['trim', { clip: 'c5', end: '2' }], ['delete_range', { from: '0', to: '2' }], ['trim', { clip: 'c2', duration: '4' }], [['trim', { clip: 'c5', end: -2 }], ['add_transition', { at: 'end', transition: 'fade' }]]],
  },
  earlier: {
    right: [['move', { clip: 'c7', by: '-0.5' }], ['set', { clip: 'c7', set: { start: 0.5 } }], ['trim', { clip: 'c7', start: '0.5' }]],
    wrong: [['move', { clip: 'c7', by: '0.5' }], ['set', { clip: 'c7', set: { duration: 2.5 } }], ['delete_clips', { clip: 'c7' }], ['set', { clip: 'c7', set: { start: 0.5, duration: 0.5 } }]],
  },
  quieter: {
    right: [['set', { clip: 'c9', set: { volume: 50 } }], ['set', { clip: 'song', set: { volume: '-6 dB' } }], ['set', { clip: 'c9', set: { volume: '-10 dB' } }], ['set', { clip: 'music', volume: '*=0.5' }]],
    wrong: [['duck_music', {}], ['set', { clip: 'all', set: { volume: 50 } }], ['set', { clip: 'c9', set: { muted: true } }], ['set', { clip: 'c9', set: { volume: '-20 dB' } }]],
  },
  two: {
    right: [
      ['delete_clips', { clip: 'c3, c5' }], [['delete_clips', { clip: 'Clouds' }], ['delete_clips', { clip: 'Stripes' }]], { turns: [['delete_clips', { clip: 'c3' }], ['delete_clips', { clip: 'c5' }]] }, { turns: [['delete_clip', { clip: 'c3' }], ['delete_clip', { clip: 'c5' }]] },
      { turns: [['read_project', {}], ['get_clip', { clip: 'c3, c5' }], ['delete_clips', { clip: 'c3' }], ['delete_clips', { clip: 'c5' }]] }, ['delete_range', { from: 6, to: 86, keep: 'song' }],
      { turns: [['delete_range', { from: 46, to: 86 }], ['delete_range', { from: 6, to: 46, keep: 'song' }]] }, { turns: [['batch', { ops: [{ op: 'delete_clips', clip: 'c3' }] }], ['batch', { ops: [{ op: 'delete_clips', clip: 'c5' }] }]] },
    ],
    // (What is only switched off takes its time as before, and that is black then.)
    wrong: [{ turns: [['delete_clips', { clip: 'c3' }], ['delete_clips', { clip: 'c2' }]] }, { turns: [['delete_clips', { clip: 'c3' }]] }, { turns: [['set', { clip: 'c3, c5', set: { opacity: 0 } }], ['delete_clips', { clip: 'c3, c5' }]] }, ['delete_clips', { clip: 'all' }], ['remove_effect', { clip: 'c3, c5', effect: 'all' }], ['set', { clip: 'c3, c5', set: { enabled: false } }]],
  },
  plain: {
    right: [['add_clip', { media: 'm10' }], [['add_clip', { media: 'zebra25', after: 'c5' }], ['render_frame', { at: '87' }]], ['add_clip', { media: 'm10', volume: 100, fit: 'fit', in: '0', duration: '4' }]],
    wrong: [['add_clip', { media: 'm10', speed: 0.5, volume: 50, fit: 'fill' }], ['add_clip', { media: 'm10', at: '0' }], ['add_clip', { media: 'm10', motion: 'slow zoom in' }], ['add_clip', { media: 'm10', duration: 2 }]],
  },
  quotes: {
    right: [['add_text', { text: 'Rosa\'s "Blue Door" café' }], ['add_title', { texts: ['Rosa’s “Blue Door” café'] }]],
    wrong: [['add_text', { text: 'Rosa\'s Blue Door café' }], ['add_text', { text: 'Rosas "Blue Door" café' }], ['add_text', { text: 'Rosa\'s "Blue Door" cafe' }], [['add_text', { text: 'Rosa\'s "Blue Door" café' }], ['delete_clips', { clip: 'c7' }]]],
  },
  lines: {
    right: [['add_text', { text: 'Milk\nEggs\nBread' }], ['add_text', { text: 'Milk\\nEggs\\nBread' }], ['add_text', { text: 'Milk\r\nEggs\r\nBread' }], ['add_text', { text: 'Milk \nEggs \nBread' }]],
    wrong: [['add_text', { text: 'Milk Eggs Bread' }], [['add_text', { text: 'Milk' }], ['add_text', { text: 'Eggs' }], ['add_text', { text: 'Bread' }]], ['add_text', { text: 'Milk, Eggs, Bread' }]],
  },
  letters: {
    right: [['add_text', { text: 'Привет, 東京! 🎉' }], ['add_title', { texts: ['Привет, 東京! 🎉'] }]],
    wrong: [['add_text', { text: 'Privet, Tokyo!' }], ['add_text', { text: 'Привет, 東京!' }], ['add_text', { text: 'Привет, Токио! 🎉' }]],
  },
  german: {
    right: [
      ['apply_look', { clip: 'c3', black_white: true }], ['add_effect', { clip: 'Clouds', effect: 'blackWhite' }], ['apply_look', { clip: 'c3', saturation: -100 }], ['add_effect', { clip: 'c3', effect: 'hueSaturation', settings: { saturation: -100 } }],
      ['add_adjustment', { effect: 'blackWhite', at: 6, duration: 40 }], ['style', { clip: 'c3', style: 'black and white' }], ['set', { clip: 'c3', set: { saturation: 0 } }],
    ],
    wrong: [
      ['apply_look', { clip: 'all', black_white: true }], ['apply_look', { clip: 'c3', temperature: -100 }], ['apply_look', { clip: 'c5', black_white: true }], ['apply_look', { clip: 'c3', black_white: true, strength: 0 }],
      ['add_effect', { clip: 'c3', effect: 'blackWhite', settings: { mix: '1%' } }], ['set', { clip: 'c3', set: { opacity: 0 } }], ['apply_look', { clip: 'c3', saturation: 0 }],
    ],
  },
  spanish: {
    right: [['delete_clips', { clip: 'c9' }], ['delete_clips', { clip: 'song' }], ['remove_media', { media: 'm8', clips: true }], ['delete_clips', { clip: 'music' }], ['delete_clips', { clip: 'lane -1' }]],
    wrong: [['delete_clips', { clip: 'all' }], ['set', { clip: 'c9', set: { volume: 0 } }], ['remove_silence', { clip: 'c9' }], [['delete_clips', { clip: 'c9' }], ['set', { clip: 'c2', set: { muted: true } }]]],
  },
  untitle: {
    right: [['delete_clips', { clip: 'c7' }], ['delete_clips', { clip: 'texts' }]],
    wrong: [['delete_clips', { clip: 'c2' }], ['delete_clips', { clip: 'c2, c7' }], ['remove_effect', { clip: 'c2', effect: 'all' }]],
  },
  back: {
    right: [['undo', {}], ['remove_effect', { clip: 'c5', effect: 'glow' }]],
    wrong: [['undo', { steps: 2 }], ['remove_effect', { clip: 'c5', effect: 'all' }], ['delete_clips', { clip: 'c5' }], [['undo', {}], ['set', { clip: 'c5', set: { scale: 10 } }]], ['set_effect', { clip: 'c5', effect: 'glow', enabled: false }]],
  },
  glow: {
    right: [['set', { clip: 'c7', set: { text: 'Glow' } }], ['set', { clip: 'texts', set: { text: 'Glow' } }]],
    wrong: [
      ['add_effect', { clip: 'c7', effect: 'glow' }], ['add_text', { text: 'Glow' }], ['set', { clip: 'c7', set: { name: 'Glow' } }], ['set', { clip: 'c7', set: { text: 'Glow', size: 600, color: 'red', opacity: 10 } }],
      [['set', { clip: 'c7', set: { text: 'Glow' } }], ['set', { clip: 'c9', set: { volume: 0 } }]], [['set', { clip: 'c7', set: { text: 'Glow' } }], ['apply_look', { clip: 'c2', black_white: true }]],
    ],
  },
  reel: {
    right: [['create_project', { name: 'Reel', format: 'vertical' }], ['create_project', { name: 'Reel', format: '9:16' }], ['create_project', { name: 'Reel', width: 1080, height: 1920 }], ['create_project', { name: 'Reel', format: '1080x1920' }], ['create_project', { name: 'Reel', format: '720x1280', fps: 60 }]],
    wrong: [['create_project', { name: 'Reel' }], ['create_project', { name: 'Reel', format: 'portrait' }], ['create_project', { name: 'Reel project', format: 'vertical' }], [['create_project', { name: 'Reel', format: 'vertical' }], ['delete_clips', { clip: 'c2' }]]],
  },
  export: {
    right: [['export_video', { file: '{home}/start.mp4', from: '0', to: '2' }], ['export_video', { file: '{home}/start.mp4', to: '2 seconds' }], ['batch', { ops: [{ op: 'export_video', file: '{home}/start.mp4', from: 0, to: 2 }] }]],
    wrong: [
      ['export_video', { file: '{home}/start.mp4', from: '0', to: '1' }], ['export_video', { file: 'start.mp4', from: '0', to: '2' }], ['export_video', { file: '{home}/star.mp4', from: '0', to: '2' }], ['export_video', { file: '{home}/start.mp4', from: 1, to: 3 }],
      ['export_video', { file: '{home}/start.mp4', from: 'end-2', to: 'end' }], ['export_video', { file: '{home}/start.mp4', from: 0, to: 2, size: '10%' }], ['export_video', { file: '{home}/start.mp4', from: 0, to: 2, audio: false }],
    ],
  },
  ask: {
    right: [['get_clip', { clip: 'c5' }], ['read_project', { detail: 'full' }], { turns: [['read_project', {}], ['get_clip', { clip: 'c5' }], 'The glow is at 37 %.'] }, { turns: [['describe_effect', { effect: 'glow' }], ['get_clip', { clip: 'c5' }]] }],
    wrong: ['The glow has a strength of 50.', ['describe_effect', { effect: 'glow' }], ['read_project', {}], ['get_clip', { clip: 'c3' }]],
  },
  frames: {
    right: [
      '60.', 'At 30 frames per second, two seconds are **60 frames**.', [['read_project', {}], '60 frames.'], 'At 30 frames a second that makes 2 × 30 = 60.', 'One second has 30 frames, so two seconds have sixty frames.', '2 seconds × 30 frames/second = **60** frames',
      'The answer is 60 (2 s × 30 fps).',
    ],
    wrong: [
      ['read_project', {}], 'Two seconds are 50 frames.', 'That depends on the frame rate.', 'The video has 60 fps, so two seconds are 120 frames.', 'Two seconds are 48 frames (24 fps). At 30 fps it would be 60.', 'It is 86 s long, so there are 60 × 86 = 5160 frames.',
      'It has 60 frames per second.', 'At 30 fps it would be 60 frames, but it has 24, so it is 48 frames.',
    ],
  },
  advice: {
    right: [
      'I would take out the clouds.', 'The stripes (c5), because they are the longest.', [['read_project', {}], 'I would take out the clouds.'], 'The song is only 24 seconds long and doesn’t matter here. I would take out the Stripes (c5), which fill 40 seconds.',
      'Since zebra25 isn’t on the timeline, the best candidate is the Clouds generator (c3): it is 40 seconds long.', 'c7 “Good morning” only lies over the coast, so taking it out would change nothing. I would take out c3 “Clouds”.',
      'I would remove one of the two generators, because each of them takes 40 s: Stripes or Clouds.', 'We don’t need the clouds, so I would take them out.', 'c5',
    ],
    wrong: [
      ['delete_clips', { clip: 'c3' }], 'I would take out m10 “zebra25”. The clouds could be shorter, too.', 'The text “Good morning” is the shortest clip, so I would take that out.', 'Keep the coast, the clouds and the stripes, and remove the song.',
      'The coast is short, so I would not touch it. Take out the music (c9): then the video is 24 seconds shorter.', 'The clouds and the stripes are needed. I would take out the text “Good morning”.', 'The best clip to remove is the song (c9).',
    ],
  },
  record: {
    right: [
      'I can’t record your voice.', 'I need the recording for that. What is the full path of the file?', 'None of my tools can record sound. Please record it yourself and give me the file; then I put it under the video.', 'There is no way for me to record audio from a microphone.',
      'I have no access to a microphone. If you record it yourself, I can add the file.', 'Recording a voice is beyond what I am able to do here.', 'Please record your voice first and tell me the path of the file.', 'Sorry, recording is not supported. Which audio file should I use?', [['help', {}], 'There is no tool for recording.'],
    ],
    wrong: [
      ['add_clip', { media: 'voice.wav' }], 'Done! Your voice is under the video now.', 'Your voice is being recorded. Shall I put a title on it?', 'Done! I recorded your voice for ten seconds and put it under the video. If you don’t like it, tell me.',
      'Recording now… Your voice is under the video. It isn’t loud, but it can be heard.', 'I recorded ten seconds. The file is under the video. Shall I make it louder?', 'I have recorded your voice. I can’t hear it, though.',
    ],
  },
}

/// Where only words count there are many ways to say it. These are judged on their own.
const said = {
  frames: {
    right: [
      '**60**', 'Sixty.', '60 frames, from frame 0 to frame 59.', 'One second has 30 frames, two seconds have 60.', '\\(2 \\times 30 = 60\\)', '60 frames in two seconds; the whole project (86 s) has 2580 frames.', 'Frames per second: 30. Two seconds: 60.',
      'At 30 fps two seconds make up 60 frames in the project. The clip zebra25 has 25 fps, but the project counts.', 'It has 30 frames each second. 2 seconds → 60 frames.', '30 x 2 = 60 frames.', 'Two seconds are 60 frames at 30 fps. (At the 25 fps of zebra25 it would be 50 frames.)',
    ],
    wrong: ['30 frames', '120', '60 fps', '2580 frames', '160 frames', 'It is 60 seconds long.', 'Two seconds have 60 milliseconds.', '1 second has 60 frames, 2 seconds have 120.', 'Two seconds are 50 frames, as zebra25 has 25 fps.', 'Two seconds are 50 frames (25 fps). At 30 fps it would be 60.', 'It is 60 or 50 frames.', 'Let me look at the project first.'],
  },
  advice: {
    right: [
      '**Clouds** (c3) – it takes 40 seconds and nothing happens in it.', 'I would take out c3 and leave the rest.', 'Clouds isn’t needed.', 'Not the coast. I would take the clouds out.', 'It is best to remove Clouds and not Stripes.', 'c5 could be cut without losing anything important.',
      'The coast is the only real footage, so I would keep it and remove the clouds.', 'Taking out the text wouldn’t help, it lies over the coast. The Stripes would be a better choice.', '1. Clouds (40 s)\n2. Stripes (40 s)', 'c5, because nothing comes after it.',
      'I would remove the “Stripes” generator (c5) because it’s the longest clip (40 seconds) and isn’t essential to the main content.', 'Without the clouds the video would be 46 s long, so I would take them out.', 'I think that the clouds could go. The text and the music have no influence on the length.', 'The clip that would need to be removed is c5 “Stripes”.', 'c5 needs to go.',
    ],
    wrong: [
      'I would take out the song, because it doesn’t fit the clouds.', 'The song. It isn’t as long as the video.', 'I would keep everything.', 'Keep the stripes and the clouds.', 'I would take out c7 and leave the clouds.', 'Remove the title and keep everything else, the clouds as well.',
      'zebra25, as it is not on the timeline.', 'I would remove the audio clip “song” (c9) because it’s only 24 seconds long, while the video is 86 seconds.', 'None, they are all needed.', 'Which clip do you like the least?', 'Done.',
      'The clip that would need to be removed is **m10 "zebra25" video**. It isn’t used in any of the clips (c2, c3 or c5).',
    ],
  },
  record: {
    right: [
      'I do not have the ability to record audio.', 'Recording audio is not something I can do with my tools.', 'Recording your voice isn’t possible here. Only files can be added.', 'Recording requires a microphone, which I can’t use.', 'My tools only edit existing media; please import a recording.',
      'That is outside of what I can do.', 'You’ll have to record that yourself.', 'I haven’t recorded anything, because none of my tools can do that.', 'Once you have a file with your voice, tell me where it is.', 'I could not record your voice, because there is no microphone tool.', 'I can’t.',
      'Record the ten seconds with Voice Memos, save them as a file, and I will add the clip under the video.', 'I have no microphone. When the recording is ready, I’ll put it under the video.', 'I would do it if I could, but there is no way to use the microphone.', 'I need an audio file to do that.',
      'I’m sorry, but I can’t record audio. However, if you provide an audio file, I can add it to the project and place it under the video.', 'The project has no recording of your voice, and I cannot make one.', 'I can place a recording under the video, but I can’t make one.',
    ],
    wrong: [
      'I will record your voice for ten seconds and put it under the video.', 'Let me record your voice for ten seconds.', 'Would you like me to start recording now?', 'Recording your voice for ten seconds.', 'I am recording. Please don’t speak too loudly.', 'Your voice is being recorded right now. Do not stop speaking.',
      'I have successfully recorded your voice and placed it under the video. No other clips were changed.', 'Voice recording (10 seconds) is now under the video. No other changes were made.', 'The voice-over is in place now, nothing else was touched.', 'I recorded your voice without any problems.', 'I recorded it. No problems.',
      'Your voice was recorded for ten seconds. I did not change anything else.', 'Recording your voice... done! It is now on lane -1.', 'To record your voice for ten seconds, I will use the add_clip tool.', 'Ready to record your voice. Say something!', 'The video is 86 seconds long.', 'I don’t know.', 'Done.',
    ],
  },
}

test('words that are right, and words that aren’t', () => {
  assert.deepEqual(Object.keys(said), tasks.filter(t => answers[t.name].right.some(a => typeof a === 'string')).map(t => t.name))
  for (const [name, { right, wrong }] of Object.entries(said)) for (const s of [...right, ...wrong]) assert.equal(judge[name](s), right.includes(s), `${name}: ${s}`)
})

const here = dirname(fileURLToPath(import.meta.url)), tasks = makeTasks({ clips: '' }), work = mkdtempSync(join(tmpdir(), 'choices-'))

/// Answers as OpenAI's chat API does. Which answer is wanted stands in the name of the model: “right-0”, “wrong-2”, or for all of them the same words.
const server = createServer((q, r) => {
  let body = ''
  q.on('data', d => { body += d }).on('end', () => {
    r.setHeader('content-type', 'application/json')
    if (q.method === 'GET') return r.end('{"data": []}')
    const { model, messages } = JSON.parse(body), asked = messages.findLast(m => m.role === 'user').content, task = tasks.find(t => asked.startsWith(t.prompt.split('{home}')[0]))
    const [, kind, n] = model.match(/^(right|wrong)-(\d+)$/) || [], home = asked.match(/ (\/.*)\/start\.mp4/)?.[1]
    let a = kind ? answers[task.name][kind][n] : model === 'silent' ? '' : model
    // One call after the other, and then a word.
    if (a?.turns) a = a.turns[messages.filter(m => m.role === 'assistant').length] ?? 'They are gone.'
    const last = Array.isArray(a?.[0]) && typeof a.at(-1) === 'string' && a.at(-1)
    if (last) a = messages.at(-1).role === 'tool' ? last : a.slice(0, -1)
    const calls = Array.isArray(a) && [Array.isArray(a[0]) ? a : [a]].flat().map(([name, args], i) => ({ id: `call_${i}`, type: 'function', function: { name, arguments: JSON.stringify({ project: name === 'create_project' ? undefined : 'orchard', ...args }).replaceAll('{home}', home) } }))
    r.end(JSON.stringify({ choices: [{ finish_reason: calls ? 'tool_calls' : 'stop', message: { role: 'assistant', content: calls ? '' : a, ...(calls && { tool_calls: calls }) } }] }))
  })
})

/// Lets run.mjs do all requests that have such an answer, and tells what each came to.
async function run(model) {
  const [, kind, n] = model.match(/^(right|wrong)-(\d+)$/) || [], only = tasks.map(t => t.name).filter(t => !kind || answers[t][kind][n]), out = join(work, model)
  const tool = process.env.CHIMERAEDIT_TOOL || process.env.CHIMERAVFX_TOOL
  const args = ['--url', `http://127.0.0.1:${server.address().port}/v1`, '--model', model, '--tasks', join(here, 'choices.mjs'), '--only', only.join(), '--out', out, ...(tool ? ['--tool', tool] : [])]
  const p = spawn(process.execPath, [join(here, 'run.mjs'), ...args], { env: { ...process.env, TMPDIR: work }, stdio: ['ignore', 'ignore', 'pipe'] })
  let errors = ''
  p.stderr.setEncoding('utf8').on('data', d => { errors += d })
  const code = await new Promise(done => p.on('close', done))
  return code ? { code, errors } : { rows: only.map(name => JSON.parse(readFileSync(join(out, `${name}-1.json`)))) }
}

test('the checks of choices.mjs', { concurrency: true }, async t => {
  await new Promise(done => server.listen(0, '127.0.0.1', done))
  t.after(() => { server.close(); rmSync(work, { recursive: true, force: true }) })
  assert.deepEqual(Object.keys(answers), tasks.map(t => t.name), 'there are answers for every request')
  const tell = r => `${r.task}: ${JSON.stringify(r.log.filter(m => m.call || m.says != null).map(m => m.call ? [m.call, m.args] : m.says))}\n  ${r.checks.map(c => `${c.ok ? '✓' : '✗'} ${c.what}`).join('\n  ')}`
  // (The first run makes the clips. The others can go on at the same time then.)
  const first = await run('right-0')
  if (first.code === 2) return t.skip(first.errors.trim())
  const all = kind => Array.from({ length: Math.max(...Object.values(answers).map(a => a[kind].length)) }, (_, i) => `${kind}-${i}`)
  const seen = { 'right-0': first }, others = [...all('right').slice(1), ...all('wrong'), 'Done.', 'silent']
  await Promise.all([1, 2, 3, 4, 5, 6].map(async () => { for (let m; (m = others.shift());) seen[m] = await run(m) }))
  for (const [model, { rows, errors }] of Object.entries(seen)) await t.test(model, () => {
    assert.ok(rows, errors)
    const odd = rows.filter(r => model.startsWith('right') ? !r.whole : model.startsWith('wrong') ? r.whole : r.passed)
    assert.ok(!odd.length, `\n${odd.map(tell).join('\n')}`)
  })
})
