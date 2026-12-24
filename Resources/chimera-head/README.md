# chimeraEDIT (a Head for Chimera)

Makes and changes videos right in a chat, with the chimeraEDIT app on this Mac. It needs chimeraEDIT in Applications.
Everything happens on this Mac; nothing goes to the internet.

## What to ask

| Say | You get |
|---|---|
| (with a picture) "make this a 6 second vertical clip, slow push in, VHS look, and write SALE on it" | an MP4 |
| (with a picture) "make this look like an oil painting", "… like a CRT screen", "dithered" | a picture |
| "a 30 second montage of my beach clips to my song, vertical, with quick cuts" | a montage cut to the beat |
| "my Rome photos as a slideshow with music, 3 seconds each" | a slideshow |
| "put clip1.mp4 and clip2.mp4 together", then "the second clip first", "without the last clip", "with crossfades" | the clips in full, one after the other |
| "take my zebra clip from 0:10 to 0:25, in slow motion, black and white" | that part of the clip |
| "cut out 3 to 5 seconds of my lake clip, loop it twice and fade out", "make it smaller so I can email it" | the clip, changed |
| "an intro that says CHIMERA in chrome letters over something 2000s" | an animated title |
| "export my project Trip to Rome", "… as a vertical video" | your project as an MP4; the project itself stays as it is |
| "now in black and white", "make the video faster", "put the title at the end", "without the snow", "undo the last change to the video" | the last video, changed |

Lengths ("8 seconds"), shapes ("vertical", "square", "16:9", "for TikTok"), looks ("old camcorder", "dreamy", "neon noir"),
weather ("snow", "confetti"), movements ("zoom out", "pan left", "parallax") and titles ("in neon letters", "at the top")
can all go into one message. Videos are at most three minutes long and always small enough for a chat. Common German and
Spanish words are understood as well.

It can't write subtitles, speak, steady a shaky clip, take people or things out of a picture or make them move, or show two
clips side by side; it says so when you ask. Some of that chimeraEDIT itself can do.

Chimera chooses the Head by the words of a message. When it answers with text instead, say what you want made: "make the
**video** longer", not only "longer".

## Your clips and songs

Name them as the files or their folders are called ("my beach, harbour and old city clips"); spaces, capitals and endings
don't matter. The Head looks in the folders listed in `media-folders.txt`, beside this file: Movies, Music and Pictures
until you change it. Open it with TextEdit and add a folder per line. An update keeps your list, and whatever else you put
beside it.

## Going on by hand

The last four videos can be opened in chimeraEDIT, with all their clips, titles and effects: Agents → Chimera.

## Lending

Other people in your network can't use this Head until you switch that on in Chimera (Settings → Heads). Then they could
also ask for clips, songs and projects of yours by name. Your own computers can use it either way.

## Where things are

Chimera runs the Head in its sandbox: without internet, and with nothing of your home folder but the media folders and
chimeraEDIT's projects, which it only reads. Its own files are in `plugin-cache/chimeraedit` in Chimera's data folder:
what the last 20 videos were made of, for changes, and `last-job.log`, about the last one. It never keeps more than 1 GB.
