#!/usr/bin/env python3
"""The chimeraEDIT Head for Chimera: videos from what somebody says in a chat.

One run is one message: its words, options a small model has filled in from them, perhaps a picture. The words count. An
option counts only when the words say it, too, because small models fill in things nobody asked for.

The words become a plan, a small dictionary: which pictures, clips and song, which looks and movements, which title. The plan
becomes one list of commands for chimeraedit, which makes and exports the video. Plans are kept in the cache, so "now in black
and white" changes the plan of the message before and makes the video again.

chimeraedit works with a home folder of its own in the cache: the person's own projects are read when one is asked for by name,
and never written. Nothing but Python's standard library (3.9 and newer).
"""
import base64
import collections
import difflib
import fcntl
import glob
import hashlib
import json
import os
import re
import select
import shutil
import signal
import struct
import subprocess
import sys
import time
import unicodedata

HOME = os.path.expanduser("~")
HEAD = os.path.dirname(os.path.abspath(__file__))


def setting(name):
    """What somebody has set for this app in the environment. Until version 0.2 it was called chimeraVFX."""
    return os.environ.get("CHIMERAEDIT_" + name) or os.environ.get("CHIMERAVFX_" + name)


PROJECTS = os.path.join(setting("HOME") or os.path.join(HOME, "Library/Application Support/chimeraEDIT"), "Projects")
OURS = {"chimeraedit", "chimeravfx"}       # The folders in Movies that finished videos go to, now and until version 0.2 of the app.
FILE_MB, JOB_MB = 31, 62       # Chimera carries files up to 32 MB, and 64 MB in one answer
LONGEST = 180.0                # seconds; more than that looks bad in 31 MB
KEPT_PLANS, KEPT_BYTES = 20, 1000000000
FRESH = 12 * 3600              # "make it faster" means the last video for so many seconds
LOG = []


class JobError(Exception):
    """What went wrong, in words that tell the person what to do."""
    def __init__(self, text, code=1, retryable=False):
        Exception.__init__(self, text)
        self.code, self.retryable = code, retryable


class Stopped(BaseException):
    """Chimera wants an end. (No “except Exception” may swallow it.)"""


def note(text):
    LOG.append("%s %s" % (time.strftime("%H:%M:%S"), text))


def progress(fraction, message, reached=[0.0]):
    """Tells Chimera how far it is, which never gets less."""
    reached[0] = max(reached[0], min(1.0, fraction))
    note("%3d %% %s" % (reached[0] * 100, message))
    sys.stderr.write(json.dumps({"event": "progress", "fraction": round(reached[0], 3), "message": message}) + "\n")
    sys.stderr.flush()


def tilde(path):
    return "~" + path[len(HOME):] if path.startswith(HOME + os.sep) else path


def listed(names, last="and"):
    names = list(names)
    return names[0] if len(names) == 1 else ", ".join(names[:-1]) + " " + last + " " + names[-1] if names else ""


def short(seconds):
    return "%g" % round(seconds, 1)


# ---------------------------------------------------------------------------------------------- the words of the request

NUMBERS = {"half a": 0.5, "a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10, "twelve": 12, "fifteen": 15,
           "twenty": 20, "thirty": 30, "forty": 40, "forty-five": 45, "fifty": 50, "sixty": 60, "ninety": 90}
NUM = r"(?:\d+(?:[.,]\d+)?|half\s+an?|" + "|".join(sorted((n for n in NUMBERS if n != "half a"), key=len, reverse=True)) + ")"
UNIT = r"(?:seconds?|secs?|s|minutes?|mins?)\b"
CLOCK = r"(?:\d{1,2}:)?\d{1,3}:\d{2}(?:\.\d+)?"
COLORS = "white black red orange yellow green lime blue navy purple violet pink magenta cyan teal turquoise gold silver brown beige cream gray grey".split()

# Where a name or a title in the middle of a sentence ends.
STOP = r"""(?ix)(?:\s*(?:[,;|\n]|[.!?](?=\s|$)|$)
 |\s+(?:in\s+(?:[\w'-]+\s+){0,4}?(?:letters?|lettering|text|type|font|style|writing|handwriting|script|colou?rs?|caps|capitals|""" + "|".join(COLORS) + r"""|neon|chrome|middle|cent(?:er|re)|corner|beginning|end|slow\s*-?\s*mo(?:tion)?|reverse|vertical|square|landscape|4k|hd)\b
 |(?:over|onto|across|under(?:neath)?|below|above|behind|against)\s+\w
 |on\s+(?:it|top|this|that|these|the|a|an|my|each|every|black|white|one|both|screen)\b
 |at\s+(?:the|\d)
 |with\s+(?:a|an|the|some|my|no|lots|quick|fast|slow|music|sound|[\w'-]+\s+(?:letters|text|background|music|effects?|look|cuts?|transitions?))\b
 |for\s+(?:the\s+)?(?:first|last|\d|a\s+few|a\s+couple|two|three|four|five|six|ten|tiktok|instagram|youtube|my)\b
 |and\s+(?:make|add|put|then|have|animate|export|zoom|use|give|turn|set|slow|play|cut|apply|keep|crop|show|let|with|fade|pan|write|a|the|it)\b
 |as\s+(?:a|an|the)\b|(?:while|then|please|during|instead|that|which)\b|set\s+to\b|to\s+(?:the\s+)?(?:beat|music|song|rhythm)\b
 |to\s+(?:my|the|this|that|our)\s+(?:[\w'-]+\s+){0,4}?(?:clips?|videos?|photos?|pictures?|images?|footage)\b
 |(?:into|like|using|from|until|vertical|vertically|backwards?|reversed?|slowed|sped|faster|slower|looks?|should)\b))"""

# Words that name nothing: a file called “video” is not meant by “make a video”.
FILLER = set("""a an the my mine our your his her their this that these those it its new newest latest last recent old best nice good cool favorite favourite all some any few every each other more own
of for from with and or in on at to by as is are be into over under using use take make made create cut edit put turn give show me us i you we please can could want need just now then
video videos vid vids clip clips movie movies film films footage shot shots recording recordings photo photos picture pictures pic pics image images snap snaps snapshot snapshots file files folder album media stuff
song songs track tracks music tune audio sound soundtrack montage slideshow reel recap compilation supercut trailer intro outro title titles text words caption second seconds minute minutes min sec long
vertical square landscape portrait short quick fast slow motion faster slower backwards look looks style effect effects black white start end first up down out off loop looping looped""".split())
WEATHER = set("snow snowfall rain fog mist fire flames smoke lightning thunder storm leaves petals confetti sparks sparkles bubbles hearts stars clouds dust glitter fireworks bokeh water blizzard".split())
ACRONYMS = set("VHS CRT TV MP4 GIF PNG JPG JPEG HD UHD FPS BPM DJ RGB LED LCD LEGO AI MOV POV ASCII HDR DSLR LSD DIY OK USB FX VFX SD IG YT 3D 2D 4K 8K Y2K HEIC".split())


def words_of(text):
    """Small letters without accents, so “Ísland” is found as “island”; “IMG_2034” is two words."""
    text = unicodedata.normalize("NFKD", str(text))
    text = "".join(c for c in text if not unicodedata.combining(c))
    return [w.lower() for w in re.findall(r"[A-Z]?[^\W\d_A-Z]+|[A-Z]+(?![a-z])|\d+", text)]


def number(text):
    text = " ".join(str(text).lower().replace(",", ".").split())
    text = re.sub(r"^half an?$", "half a", text)
    return float(NUMBERS[text]) if text in NUMBERS else float(text)


def seconds_of(text, unit=""):
    """“0:10”, “1:02:03”, “10 seconds”, “half a minute”"""
    if ":" in text:
        out = 0.0
        for part in text.split(":"):
            out = out * 60 + float(part)
        return out
    m = re.match(r"\s*(%s)\s*-?\s*(\w*)" % NUM, text, re.I)
    return number(m.group(1)) * (60 if (m.group(2) or unit).lower().startswith("m") else 1)


def table(text):
    """“a, b: c; d: e” as a dictionary"""
    return {k.strip(): value.strip() for keys, value in (entry.split(":") for entry in text.split(";")) for k in keys.split(",")}


# German and Spanish words that get mixed in: those that matter here, and the small ones, which only count when others show which
# language it is: “the final clip”, “Sin City”, “a rot effect” and “Cape Verde” are English.
FOREIGN = [table("""mache, machen, erstelle, erstell: make; bitte: please; hochkant, hochformat: vertical; querformat: landscape; quadratisch: square; sekunde, sekunden, sek: seconds; minuten: minutes; zeitlupe: slow motion;
    zeitraffer: timelapse; rückwärts: backwards; schneller: faster; langsamer: slower; länger: longer; kürzer: shorter; größer: bigger; kleiner: smaller; heller: brighter; dunkler: darker; lauter: louder; leiser: quieter;
    musik: music; ohne: without; schnee, schneefall: snow; regen: rain; nebel: fog; feuer: fire; konfetti: confetti; herzen: hearts; schrift, buchstaben: letters; schreib, schreibe: write; titel: title;
    untertitel: subtitles; anfang: start; ende: end; oben: at the top; unten: at the bottom; mitte: middle; bild: picture; bilder, fotos: photos; foto: photo; meinen, meine, meinem, meiner, mein: my; diashow: slideshow;
    hintergrund: background; roten: red; blau, blaue, blauen: blue; grün, grüne, grünen: green; gelb, gelbe, gelben: yellow; weiß, weiße, weißen: white; schwarz, schwarze, schwarzen: black; goldene, goldenen: gold;
    nochmal: again; stattdessen: instead"""),
    table("""haz, hazme, crea, créame: make; cuadrado: square; segundo, segundos: seconds; minuto, minutos: minutes; rápido: faster; lento: slower; larga, largo: longer; corta, corto: shorter;
    pequeño: smaller; música: music; canción: song; sonido: sound; texto: text; nieve: snow; lluvia: rain; niebla: fog; fuego: fire; corazones: hearts; letras: letters; escribe, pon: write; título: title;
    subtítulos: subtitles; principio: start; arriba: at the top; abajo: at the bottom; foto: photo; fotos: photos; imagen: picture; mis: my; fondo: background; vídeo: video; vídeos: videos""")]
SMALL = [table("mir: me; uns: us; ein, eine, einen, einem: a; von, vom: of; aus: from; mit: with; und: and; im: in; am: at the; auf: on; der, die, das, dem, den: the; zu, zum: to; es: it; lang: long; nur: only; aber: but; jetzt: now; wort: word; mach: make; lied: song; ton: sound; rot, rote: red"),
         table("""un, una: a; unos: some; de, del: of; con: with; y: and; en: in; el, la, los, las: the; para: for; al: at the; lo: it; pero: but; ahora: now; que: that; dice, diga: says; palabra: word; solo: only; mi: my; sin: without; favor: please; grande: bigger; final: end;
               rojo, rojas: red; azul, azules: blue; verde, verdes: green; amarillo, amarillas: yellow; blanco, blancas: white; negro, negras: black; dorado, doradas: gold""")]


def in_english(text):
    """The same with the German or Spanish words in it that matter here translated. What is in quotes or in capitals stays."""
    text = re.sub(r"(?i)\bschwarz\s*-?\s*wei(?:ß|ss)\b|\bblanco\s+y\s+negro\b", "black and white", re.sub(r"(?i)\bc[áa]mara\s+lenta\b", "slow motion", re.sub(r"(?i)\bal\s+rev[ée]s\b", "backwards", text)))
    text = re.sub(r"(?i)\bsin\s+(?:el\s+|la\s+)?(?=(?:texto|t[íi]tulo|m[úu]sica|sonido|nieve|lluvia|niebla)\b)", "without the ", re.sub(r"(?i)\bal\s+final\b", "at the end", text))
    words = [w.lower() for w in re.findall(r"[^\W\d_]+", text)]
    own = [len({w for w in words if w in t and t[w] != w}) for t in FOREIGN]
    k = 0 if own[0] >= own[1] else 1
    if not own[k]:
        return text
    table = {**(SMALL[k] if own[k] + len({w for w in words if w in SMALL[k]}) > 2 else {}), **FOREIGN[k]}
    def english(m):
        w = m.group(0)
        out = w if w.isupper() and len(w) > 1 else table.get(w.lower(), w)
        # “Strandclips” is two words elsewhere.
        return out if out != w or k else re.sub(r"(?i)(?<=\w{3})(clips|videos|fotos|bilder|video|foto)$", lambda e: " " + table.get(e.group(0).lower(), e.group(0)), w)
    return "".join(p if i % 2 else re.sub(r"[^\W\d_]+", english, p) for i, p in enumerate(re.split(r"(\"[^\"]*\"|“[^”]*”|„[^“”]*[“”])", text)))


# What is typed in a hurry. (Not inside of quotes, and “Guns N Roses” stays.)
HURRY = [(r"\bw/\s*o\b", "without"), (r"\bw/\s*", "with "), (r"(?<=[a-z] )'?n'?(?= [a-z])", "and"), (r"(?i)\bb\s?[&/]\s?w\b|\bbnw\b", "black and white"), (r"(?i)\bb-?day\b", "birthday"), (r"(?i)\bpl[sz]\b", "please"), (r"\bu\b", "you"),
         (r"(?i)\bslo-?mo\b", "slow motion"), (r"(?i)\bsli?de?\s?show", "slideshow")]


def unhurried(text):
    parts = re.split(r"(\"[^\"]*\"|“[^”]*”)", text)
    for pattern, word in HURRY:
        parts[::2] = [re.sub(pattern, word, p) for p in parts[::2]]
    return "".join(parts)


def mended(value):
    """Text without halves of characters. A chat that cuts a message in the middle of an emoji leaves one, and no file and no answer can hold it."""
    if isinstance(value, str):
        return value.encode("utf-16", "surrogatepass").decode("utf-16", "replace").replace("\ufffd", "")
    if isinstance(value, dict):
        return {mended(k): mended(v) for k, v in value.items()}
    return [mended(v) for v in value] if isinstance(value, list) else value


class Request:
    """What a message says. What one reader has understood is cut out, so that the next can't take it for something else."""

    def __init__(self, text, options=None):
        self.options = {k: v for k, v in options.items() if v not in (None, "", [])} if isinstance(options, dict) else {}
        text = str(text or "")[:3000].replace("’", "'").replace("‘", "'").replace("\n", " | ")
        if not text.strip():
            # Filled in by hand, without a word: said as somebody would say it.
            ways = [("shape", "%s video"), ("clips", "my %s clip"), ("project", "my project %s"), ("seconds", "%s seconds"), ("title", 'write "%s"'), ("title_style", "in %s letters"), ("look", "%s look"),
                    ("movement", "%s"), ("speed", "%s"), ("music", "to the song %s")]
            text = ", ".join(way % self.options[k] for k, way in ways if k in self.options)
        self.text = self.left = unhurried(in_english(" ".join(text.split())))

    def has(self, pattern):
        return re.search(pattern, self.left, re.I) is not None

    def take(self, pattern, flags=re.I):
        m = re.search(pattern, self.left, flags)
        if m:
            self.cut(*m.span())
        return m

    def cut(self, start, end):
        self.left = self.left[:start] + " | " + self.left[end:]

    def option(self, name):
        """What the small model has filled in, when the words say it, too."""
        v = self.options.get(name)
        said = words_of(self.text)
        own = [w for w in words_of(v) if w not in ("a", "an", "the", "of", "in", "with", "look", "style", "effect")] if isinstance(v, str) else []
        near = lambda w: any(w == s or (min(len(w), len(s)) > 3 and (s.startswith(w[:-1]) or w.startswith(s[:-1]))) for s in said)
        return v.strip() if own and all(near(w) for w in own) else None


def phrase(text):
    """The beginning of a text up to where its phrase ends, with the end."""
    m = re.search(STOP, " " + text)
    end = max(0, m.start() - 1) if m else len(text)
    return text[:end].strip(" '\"“”"), end


# Each reader takes something out of the words and writes it into the wish.

SHAPES = [
    ("vertical", r"\b(?:9\s?[:x/]\s?16|vertical(?:ly)?|tik\s?tok|(?:insta(?:gram)?|ig|facebook)\s+(?:reels?|stor(?:y|ies))|for\s+(?:my\s+|a\s+)?(?:reels|story|stories)|(?:youtube\s+)?shorts|(?:for\s+)?(?:my\s+|a\s+)?phone\s+(?:format|size|screen))\b"),
    ("vertical", r"\bportrait(?=\s+(?:video|clip|format|mode(?!\s+(?:look|effect|blur|photo|shot))|orientation|version|shape|movie)|\s*(?:[,.;!?|]|$))"),
    ("portrait", r"\b4\s?[:x/]\s?5\b"),
    ("square", r"(?<!times )(?<!red )(?<!union )\b(?:1\s?[:x/]\s?1|square)\b"),
    ("landscape", r"\b(?:16\s?[:x/]\s?9|wide\s?screen|horizontal(?:ly)?|for\s+youtube|landscape(?=\s+(?:video|clip|format|mode|orientation|version|shape|movie)|\s*(?:[,.;!?|]|$)))"),
    ("1440x1080", r"\b4\s?[:x/]\s?3\b"), ("2560x1080", r"\b21\s?[:x/]\s?9\b"),
]


def read_shape(req, wish):
    m = req.take(r"\b(\d{3,4})\s?[x×]\s?(\d{3,4})\b")
    if m:
        wish["shape"] = "%dx%d" % tuple(max(64, min(3840, int(v))) for v in m.groups())
    for name, pattern in SHAPES:
        m = req.take(pattern)
        if m:
            wish.setdefault("shape", name)
            if re.search(r"(?i)tik|reel|stor|short", m.group(0)):
                wish["output"] = "video"
            break
    m = req.take(r"\b(?:in\s+)?(4k|uhd|2160p|1080p|full\s?hd|720p)\b")
    if m:
        wish["size"] = {"4k": "4k", "uhd": "4k", "2160p": "4k", "720p": "720p"}.get(m.group(1).lower(), "1080p")
    if req.take(r"\b(?:(?:the\s+)?whole\s+(?:picture|image|photo|frame)|do(?:n't| not)\s+crop(?:\s+(?:it|anything))?|without\s+cropping|uncropped|blurr?(?:ed|y)\s+(?:sides|bars|edges)|letterbox(?:ed)?)\b"):
        wish["whole"] = True
    elif "shape" in wish and req.take(r"\bblurr?(?:ed|y)\s+background\b"):
        wish["whole"] = True
    elif req.take(r"\b(?:fill\s+the\s+(?:frame|screen)|crop(?:ped)?(?:\s+(?:it|to\s+fill|in))?)\b"):
        wish["whole"] = False


def read_times(req, wish):
    one = r"(?:%s|%s(?:\s*-?\s*%s)?)" % (CLOCK, NUM, UNIT)
    # “Cut out the part from 3 to 5 seconds”: what goes, not what stays.
    m = req.take(r"\b(?:(?:cut|take|leave|edit|trim)\s+(?:it\s+)?out|remove|delete|drop|skip|get\s+rid\s+of)\s+(?:(?:the|everything|all)\s+)?(?:(?:part|bit|piece|section|stretch|scene|stuff|seconds?)\s+)?(?:from\s+|between\s+)?(%s)\s*(?:to|until|till|and|-|–|through)\s*(%s)(?!\w)" % (one, one))
    if m:
        unit = "m" if re.search(r"\bmin", m.group(2), re.I) else ""
        a, b = seconds_of(m.group(1), unit), seconds_of(m.group(2), unit)
        if b > a:
            wish["gap"] = [a, b]
    m = req.take(r"\b(?:loop(?:ed|s)?|repeat(?:ed|s)?|play(?:ed|s)?)\b([^|,.;]{0,40}?)\s+(twice|(?:%s)\s*(?:x|times))(?!\s+(?:as|the|its|faster|slower|speed))\b" % NUM)
    if m:
        wish["repeat"] = 2 if m.group(2).lower() == "twice" else max(1, min(50, int(number(re.sub(r"(?i)\s*(?:x|times)$", "", m.group(2))))))
        req.left += " | " + m.group(1)
    m = re.search(r"\b(from|between|seconds?|cut|trim(?:\s+it)?(?:\s+to)?)?\s*\b(%s)\s*(?:to|until|till|and|-|–|—|through)\s*(%s)(?!\w)" % (one, one), req.left, re.I)
    if m and (":" in m.group(0) or (re.search(r"\d", m.group(2)) and re.search(UNIT, m.group(0), re.I) and m.group(1))):
        unit = "m" if re.search(r"\bmin", m.group(3), re.I) else ""
        a, b = seconds_of(m.group(2), unit), seconds_of(m.group(3), unit)
        if b > a:
            wish["part"] = [a, b]
            req.cut(*m.span())
    m = None if "part" in wish else req.take(r"\b(?:(?:cut|trim|chop)\s+(?:off|out|away)|remove|skip|drop|delete|without|lose)\s+the\s+(first|last)\s+(%s)?\s*-?\s*(%s)(?:\s+of\b)?" % (NUM, UNIT))
    if m:
        n = seconds_of((m.group(2) or "1") + " " + m.group(3))
        wish["part"] = [n, None] if m.group(1).lower() == "first" else [0, -n]
    m = None if "part" in wish else req.take(r"\b(?:only\s+)?(?:the\s+)?(first|last|final|opening)\s+(%s)?\s*-?\s*(%s)(?:\s+of\b)?" % (NUM, UNIT))
    if m:
        n = seconds_of((m.group(2) or "1") + " " + m.group(3))
        wish["part"] = [0, n] if m.group(1).lower() in ("first", "opening") else [-n, None]
    m = None if "part" in wish else req.take(r"\b(?:start(?:s|ing)?\s+(?:at|from)|from|after)\s+(%s|%s\s*%s)(?:\s+on(?:wards?)?)?" % (CLOCK, NUM, UNIT))
    if m:
        wish["part"] = [seconds_of(m.group(1)), None]
    # “90s” is a time to look like, “30s” is a length, and so is “90 s”.
    for m in re.finditer(r"\b(%s)\s*-?\s*(%s)(?:\s*(?:and\s+)?(\d+|a\s+half)\s*(?:%s)?)?(\s+(?:each|per\s+\w+|a\s+(?:photo|picture|clip|shot)))?" % (NUM, UNIT, UNIT), req.left, re.I):
        era = re.match(r"(?:19|20)?[0-9]0s$", m.group(1) + m.group(2)) and (m.group(1)[-2:] in ("70", "80", "90", "00") or len(m.group(1)) == 4 or re.search(r"\b(?:the|early|late|like)\s*$", req.left[:m.start()], re.I)
                                                               or re.match(r"\s+(?:look|style|vibe|aesthetic|feel|film|movie|tv|home|retro|camcorder)", req.left[m.end():], re.I))
        if era or m.group(1).lower() in ("a", "an") and m.group(2).lower().startswith("s") or re.search(r"(?i)\b(?:at|after|around|until|before)\s*$", req.left[:m.start()]):
            continue
        n = seconds_of(m.group(1) + " " + m.group(2))
        if m.group(3) and m.group(2).lower().startswith("m"):
            n += 30 if "half" in m.group(3) else float(m.group(3))
        wish["each" if m.group(4) else "seconds"] = n
        req.cut(*m.span())
        break
    else:
        n = req.options.get("seconds")
        if isinstance(n, (int, float)) and "part" not in wish and re.search(r"(?<![\d:.])%g(?![\d:.])" % n, req.left):
            wish["seconds"] = float(n)


SPEEDS = [
    # (“A very slow push in” is about the camera, “nice and slow” about the clip.)
    (r"\b(?:super|very|really|extreme(?:ly)?|ultra)[\s-]+slow(?:[\s-]?(?:motion|mo)\b|\b(?=\s*(?:$|[|,.;!]|and\s+(?:in|make|with|black)\b)))", 0.25),
    (r"(?:(?<=\band\s)|(?<=\bit\s)|(?<=\bthis\s)|(?<=\bthat\s)|(?<=\bclip\s)|(?<=\bvideo\s)|(?<=\bmovie\s)|(?<=\bfootage\s)|(?<=\beverything\s)|(?<=[|,]\s)|^)slow\b"
     r"(?=\s*(?:$|[|,.;!]|and\s+(?:in|make|with|black|dreamy|moody|soft|romantic|sad|emotional|cinematic|warm|dark)\b))", 0.5),
    (r"\b(?:in\s+)?slow[\s-]?(?:motion|mo)\b(?!\s+camera)|\bslowed(?:\s+down)?\b|\b(?:at\s+)?half\s+(?:the\s+|its\s+|as\s+)?(?:speed|fast)\b|\bslow\s+(?:it|this|that|them|the\s+\w+|my\s+\w+|everything)\s+down\b|\bslow\s+down\b", 0.5),
    (r"\b(?:time|hyper)[\s-]?lapse\b", 8.0),
    (r"\b(?:twice|two\s+times)\s+(?:as\s+fast|the\s+speed|its\s+speed|faster)\b|\bdouble\s+(?:the\s+|its\s+)?speed\b", 2.0),
    (r"\b(?:three\s+times|triple)\s+(?:as\s+fast|the\s+speed|faster|speed)\b", 3.0),
]


def read_speed(req, wish):
    m = req.take(r"\b(\d+(?:\.\d+)?)\s?(?:x|times)\b(?:\s*(?:the\s+)?(?:speed|faster|as\s+fast|slower))?(?!\s*zoom)") or req.take(r"\b(?:at\s+)?(\d{1,3})\s?%\s*(?:of\s+(?:the\s+|its\s+)?(?:original\s+)?)?speed\b")
    if m:
        v = float(m.group(1)) / (100 if "%" in m.group(0) else 1)
        wish["speed"] = 1 / v if "slower" in m.group(0).lower() and v > 1 else v
    for pattern, v in SPEEDS:
        if req.take(pattern):
            wish.setdefault("speed", v)
            break
    if req.take(r"\bspeed[\s-]?ramp\w*\b"):
        wish["ramp"] = True
    if req.take(r"\b(?:quick|fast|rapid|snappy|hectic|punchy|energetic|hype)\s+(?:cuts?|cutting|pac(?:e|ing)|editing|edits?)\b|\bfast[\s-]paced\b|\b(?:cuts?\s+)?on\s+every\s+beat\b|\bevery\s+beat\b"):
        wish["pace"] = "quick"
    elif req.take(r"\b(?:slow|calm|relaxed|long|gentle)\s+(?:cuts?|cutting|pac(?:e|ing)|editing|edits?|shots?)\b|\bslow[\s-]paced\b"):
        wish["pace"] = "slow"
    if "speed" in wish:
        req.take(r"\b(?:sped\s+up|speed(?:ed)?\s+(?:(?:it|this|that|them)\s+)?up|faster|slower)\b")
    elif req.take(r"\b(?:sped\s+up|speed(?:ed)?\s+(?:(?:it|this|that|them|the\s+\w+|my\s+\w+)\s+)?up|fast[\s-]?(?:motion|forward)|faster|quicker)\b"):
        wish["change"] = wish.get("change", []) + ["faster"]
    elif req.take(r"\bslower\b"):
        wish["change"] = wish.get("change", []) + ["slower"]
    if req.take(r"\b(?:play(?:ed|ing|s)?\s+)?(?:backwards?|in\s+reverse|reversed?|rewinding)\b"):
        wish["reverse"] = True
    m = re.search(r"\b(?:rotate|turn)d?\b([^|,.;]{0,40}?)\b(?:by\s+)?(?:(90|180|270)\s*(?:°|deg\w*|clockwise|to\b|$)|(?:to\s+the\s+)?(left|right|clockwise|sideways)\b)(?:[^|,.;]{0,12}?\b(left|counter\S*|anti\S*))?", req.left, re.I)
    if m:
        wish["turn"] = (-1 if "left" in (m.group(3) or "").lower() or m.group(4) else 1) * int(m.group(2) or 90)
        req.left = req.left[:m.start()] + " | " + m.group(1) + " | " + req.left[m.end():]


def read_transition(req, wish):
    m = req.take(r"\b(?:with|and|using|add)\s+(?:some\s+|a\s+)?((?:(?!(?:with|and|the|my)\b)[\w-]+\s+){0,3}?)transitions?(?:\s+between\s+(?:them|the\s+\w+|every\s+\w+|each\s+\w+))?\b") \
        or req.take(r"\b(?:with|and|using|add)\s+(?:some\s+|a\s+)?(cross\s?-?(?:fad|dissolv)\w*|dissolves?|whip\s+pans?|wipes?|fades?)(?:\s+between\s+(?:them|the\s+\w+|every\s+\w+|each\s+\w+))?\b(?!\s+(?:in|out|to)\b)")
    if m:
        wish["transition"] = m.group(1).strip() or "crossfade"


def read_sound(req, wish):
    if req.take(r"\bkeep(?:ing)?\s+(?:the\s+|its\s+|their\s+)?(?:original\s+|own\s+)?(?:sounds?|audio)\b|\bwith\s+(?:the\s+|its\s+|their\s+)(?:original\s+|own\s+)?(?:sounds?|audio)\b"):
        wish["mute"] = False
    if req.take(r"\b(?:no|without|remove|drop|delete)\s+(?:the\s+|any\s+)?(?:music|song|soundtrack)\b"):
        wish["music"] = None
    if req.take(r"\b(?:no|without|remove|kill|drop|mute|cut)\s+(?:the\s+|any\s+|its\s+|all\s+|original\s+)*(?:sounds?|audio|noise)\b|\bmuted?\b|\bsilent(?:ly)?\b(?!\s+(?:film|movie))"):
        wish["mute"] = True
    m = req.take(r"\b(?:music|song|sound)\s+(?:a\s+(?:bit|little)\s+)?(louder|quieter|softer|lower)\b|\b(louder|quieter|softer|lower)\s+(?:music|song|sound)\b|\b(?:louder|quieter)\b")
    if m:
        wish["change"] = wish.get("change", []) + ["louder" if "louder" in m.group(0).lower() else "quieter"]


QUOTES = r"\"([^\"|]{1,200})\"|“([^”|]{1,200})”|„([^“”|]{1,200})[“”]|«([^»|]{1,200})»|(?<!\w)'([^'|]{1,200})'(?!\w)"
SAYS = r"""(?ix)\b(?:(?:that\s+|which\s+)?(?:says|saying|reads|reading|spells|spelling)|(?:(?:make|let|have)\s+it|should|must|to|now)\s+say
 |(?:write|put|add|place|show|overlay|with|have|include|type|and)\s+(?:the\s+|a\s+|an\s+|some\s+)?(?:big\s+|large\s+|bold\s+|animated\s+)?(?:words?|text|titles?|captions?|headline|letters)(?:\s+(?:of|saying|reading|that\s+(?:says|reads)))?
 |(?:change|set|switch)\s+(?:the\s+)?(?:title|text|words?|caption|headline)\s+to|titled|captioned|entitled|(?:title|text|caption|headline)(?:\s*[:=]|\s+is)|(?:title|call|caption)\s+it|write)\s*:?\s+"""
INTRO = r"""(?ix)\b(?:intro|outro|opener|opening|title(?:\s+card)?|end\s?card|logo|bumper)\s+(?:video\s+|card\s+|animation\s+|sequence\s+|clip\s+|screen\s+)?for\s+(?:my\s+|our\s+|the\s+|a\s+)?(?:new\s+)?
 (?:(?:you\s?tube\s+)?(?:channel|show|podcast|series|video|band|company|brand|business|shop|store|game|app|stream|blog|film|movie|project)\s+)?(?:called\s+|named\s+)?"""
# “… and below it Mathematician”, “with the subtitle a new beginning”
BELOW = r"(?:\b(?:[Aa]nd|[Ww]ith)\s+)?(?:\b(?:below|under|underneath|beneath)\s+(?:it|that)\s+(?:(?:it\s+)?(?:says?|saying|reads?)\s+|the\s+(?:words?|text)\s+|(?=[A-Z0-9]))|\b(?:the\s+|a\s+)?sub\s?title\b\s*(?:(?:that\s+)?(?:says?|saying|reads?)\s+|(?:to|is|of)\s+|:\s*)?(?=\w))"
NAMES_BEFORE = r"(?i)\b(?:clips?|videos?|photos?|pictures?|footage|folder|file|songs?|track|music|projects?|montage|slideshow)\s+(?:of\s+|from\s+|to\s+|with\s+|called\s+|named\s+)?(?:my\s+|the\s+)?$|\b(?:of|from|to|by|use|using)\s+(?:my\s+|the\s+)?$"
SHOUT = r"[A-Z0-9][A-Z0-9'&!?.:%$€£+-]*(?:\s+[A-Z0-9&!?+-][A-Z0-9'&!?.:%$€£+-]*)*(?=\s|[,;|)]|$)"


def shouted(text):
    """Capitals at the beginning of a text: SALE 50% OFF"""
    m = re.match(SHOUT, text)
    return m if m and re.search(r"[A-Z]{2}", m.group(0)) and m.group(0) not in ACRONYMS else None


MEME = r"(?ix)\b(?:top\s+(?:text|line|caption)\s*(?:says?\s+|:\s*)?(?P<a>[^|;]{1,120}?)[\s,;]+(?:and\s+)?bottom\s+(?:text|line|caption)\s*(?:says?\s+|:\s*)?(?P<b>[^|;]{1,120}?)\s*(?=[|;]|$))"


def read_title(req, wish, alone, follow, songs=lambda name: False):
    """The words to write: in quotes, after “says” or “write”, in capitals, or what the small model found. `alone`: nothing else is there to
    make a video of. `follow`: it is about the last video, where “make the title bigger” names no new words."""
    m = req.take(MEME)
    if m:
        wish["title"], wish["title_split"] = [" ".join(m.group(k).strip(" \"“”'").split()) for k in "ab"], True
        return
    lines = []
    for m in re.finditer(QUOTES, req.left):
        before = req.left[:m.start()]
        if re.search(NAMES_BEFORE, before) and not re.search(r"(?i)\b(?:titles?|text|words?|captions?|headline|says?)\b[^|]{0,12}\bto\s*$", before):
            continue
        lines.append((m.start(), m.end(), next(g for g in m.groups() if g)))
    for a, b, _ in reversed(lines):
        # “that says” goes with it.
        lead = re.search(SAYS + r"$", req.left[:a])
        req.cut(lead.start() if lead else a, b)
    lines = [t for _, _, t in lines if t.strip()]
    m = None if lines else re.search(r"(?i)\b(?:lower\s+third|name\s?tag)\b(?:\s+(?:with|for|that\s+says|saying))?\s*:?\s+(?:the\s+name\s+)?(?=[A-Z])", req.left)
    if m:
        # “lower third: Ada Lovelace, Mathematician”
        name, a = phrase(req.left[m.end():])
        role = re.match(r"\s*(?:,|and|as)\s+(?:an?\s+|the\s+)?(?:(?:role|job|title)\s+)?(?=[A-Z])", req.left[m.end() + a:])
        text, b = phrase(req.left[m.end() + a + role.end():]) if role else ("", 0)
        lines, wish["design"] = [name] + ([text] if text else []), "lower third"
        req.cut(m.start(), m.end() + a + (role.end() if role else 0) + b)
    loud = len(re.findall("[A-Z]", req.text)) > 0.6 * max(1, len(re.findall("[A-Za-z]", req.text)))
    if not lines:
        for pattern in (SAYS, INTRO):
            for m in re.finditer(pattern, req.left):
                rest = req.left[m.end():]
                if not rest or re.match(STOP, " " + rest) or re.search(r"(?i)\b(?:text|titles?|words?|captions?|headline|letters)\s*$", m.group(0)) and re.match(r"(?i)(?:to|on|in|at|over|for|with|from|under|and)\b", rest):
                    continue
                big = None if loud else shouted(rest)
                text, end = (big.group(0), big.end()) if big else phrase(rest)
                if text and rest[end:end + 1] in ("!", "?"):
                    text, end = text + rest[end], end + 1
                # (“… and the letters red” is about their color.)
                if len(text.strip(" .")) > 0 and not re.fullmatch(r"(?i)(?:something|it|this|that|text|a title|title|words|music|clips?|videos?)", text) and not (follow and text.lower() in COLORS):
                    lines.append(text.rstrip(" .,"))
                    req.cut(m.start(), m.end() + end)
                    break
            if lines:
                break
    cued = req.has(r"\b(?:titles?|text|words?|captions?|headline|write|intro|outro|opener|logo|sign|letters|says?|banner|lower\s+third|credits)\b") or re.search(r"\b(?:[Pp]ut|[Aa]dd|[Ww]ith|[Pp]lace)\s+[A-Z]{2,}\b", req.left)
    if not lines:
        # “put Happy Birthday on it”
        m = re.search(r"\b(?:[Pp]ut|[Aa]dd|[Ww]ith|[Pp]lace)\s+(?:an?\s+|the\s+)?((?:(?:big|large|huge|small|bold|glowing|shiny|neon|chrome|" + "|".join(COLORS) + r")\s+)*)((?:[A-Z][\w'&!?.-]*)(?:\s+(?:[A-Z0-9&][\w'&!?.-]*|of|the|and|in|to|for|a|an|at|you|me))*)\s+(?:on|over|across|onto|in\s+the)\s+(?:it|top|the|this|that)\b", req.left)
        if m and m.group(2) not in ACRONYMS and not loud and not songs(m.group(2)):
            lines.append(m.group(2))
            req.left = req.left[:m.start()] + " | " + ("in " + m.group(1) + "letters | " if m.group(1) else "") + req.left[m.end():]
    if not lines and not loud and (cued or alone):
        for m in re.finditer(r"(?<![\w'])" + SHOUT, req.left):
            t = " ".join(w for w in m.group(0).split() if w not in ACRONYMS)
            if re.search(r"[A-Z]{3}", t):
                lines.append(t)
                req.cut(*m.span())
                break
    if not lines and cued and not follow:
        lines = suggested_title(req)
    if len(lines) == 1 or follow and not lines:
        m = re.search(BELOW, req.left)
        text, end = phrase(req.left[m.end():]) if m else ("", 0)
        if m and not text:
            # “from all of us”: a word that ends a phrase elsewhere may begin this one.
            text, end = (lambda t: (t.strip(), len(t)))(re.match(r"[^,;|]*", req.left[m.end():]).group(0))
        if text and lines:
            lines.append(text)
        elif text:
            wish["title_below"] = text[:160]
        if text:
            req.cut(m.start(), m.end() + end)
    if lines:
        wish["title"] = [" ".join(t.split())[:160] for t in lines[:3]]


def unread_title(wish):
    """“Put good boy on it”: words to write, when they are neither quoted nor in capitals, nor the name of a look."""
    m = None if "title" in wish else re.search(r"(?i)\b(?:put|add|place|stick|print)\s+([^|,;]{2,60}?)\s+(?:on|over|across|onto)\s+(?:it|top|this|that|them|the\s+(?:video|clip|picture|photo|image|montage))\b", wish["words"])
    own = words_of(m.group(1)) if m else []
    looks = {w for p in wish["parts"] for w in words_of(p["words"])} | WEATHER | {w for t in wish.get("unknown", []) for w in words_of(t)}
    if own and not re.match(r"(?i)(?:an?|some|the|my|more)\b", m.group(1)) and not set(own) & looks and any(w not in FILLER and w not in COLORS for w in own):
        wish["title"] = [m.group(1).strip()]


def suggested_title(req):
    """What the small model takes for the title, if the words have it."""
    said = str(req.options.get("title") or "").strip()
    at = req.left.lower().find(said.lower())
    if len(said) < 2 or at < 0 or all(w in FILLER or w in COLORS or re.fullmatch("(?:bigg|small|larg|loud|quiet|long|short)er", w) for w in words_of(said)):
        return []
    text = req.left[at:at + len(said)]
    req.cut(at, at + len(said))
    return [text]


DESIGNS = r"(?:lower\s+third|news\s+banner|name\s?tag|end\s?card|(?:rolling\s+|movie\s+)?credits|speech\s+bubble|countdown|neon\s+sign|typewriter|word\s+slam|retro\s+sunset|paper\s+label|quote\s+card)"
PLAIN = set("a an the some animated big large huge small tiny bold nice cool short simple title text letters words in with as and its big, my this that new says saying other different better".split())


def read_title_style(req, wish, has_title):
    """How the title looks, where and when it is there."""
    kinds, about = [], r"(?:titles?|text|words?|letters?|captions?|headline|it)"
    # “make the letters neon”
    changed = r"\b(?:make|turn|set|change)\s+(?:the\s+)?%s\s+(?:to\s+|into\s+)?((?:(?!(?:to|the|an?|at|on|in|and|with|bigger|larger|smaller|say|says|read|come|appear|go|stay|last|longer|shorter|start|end|move|fade|slide|a)\b)[\w'-]+\s*){1,3})(?=[,.;!|]|\band\b|$)" % about.replace("|it", "")
    for pattern in (changed if has_title else r"(?!)", r"\b(?:the|its)\s+%s\s+(%s)\b" % (about.replace("|it", ""), "|".join(COLORS)) if has_title else r"(?!)", r"\|\s*in\s+(?:an?\s+|the\s+)?((?:[\w'-]+\s+){1,3}?)(?:style|look)\b",
                    r"\b(?:in|with|as|using)\s+(?:an?\s+|the\s+|some\s+)?((?:(?!(?:with|without|no|but|of|my|from)\b)[\w'-]+\s+){1,4}?)(?<!\band\s)(?:letters?|lettering|text|type|font|typeface|writing|script|handwriting|titles?|captions?|headline)\b",
                    r"\b(?:an?|the|with|some)\s+(?:%s\s*-?\s*%s\s+)?((?:(?!(?:with|the|that|of|and|for|to|in|on|at|my|an?)\b)[\w'-]+\s+){1,3}?)(?:letters?|lettering|font|typeface|titles?|text|captions?|headline)\b" % (NUM, UNIT)):
        m = re.search(pattern, req.left, re.I)
        # (“A 5 second title” is about its length, “a 5 second neon title” about both.)
        if m and not re.search(r"(?i)\||\b%s\s*-?\s*%s" % (NUM, UNIT), m.group(1)):
            own = [w for w in m.group(1).split() if w.lower() not in PLAIN]
            size = re.search(r"(?i)\b(?:(big|large|huge|giant)|(small|tiny|little))\b", m.group(1))
            if own or size:
                kinds += own
                if size and size.group(1) and all(w.lower() in COLORS for w in own):
                    wish["design"] = "big headline"
                elif size:
                    wish["title_scale"] = 1.35 if size.group(1) else 0.7
                req.cut(m.start(1) if re.search(r"\d|\b(?i:%s)" % UNIT, req.left[m.start():m.start(1)]) else m.start(), m.end())
                break
    m = req.take(r"\b(?:as\s+|in\s+)?(?:an?\s+|the\s+)?(" + DESIGNS + r")(?:\s+style)?\b") if has_title else None
    if m:
        kinds.append(m.group(1))
    m = req.take(r"(?:\|\s*(?:on\s+(?:it|top|this|that)\s+)?in|\b(?:titles?|text|words?|letters?|captions?|headline)(?:\s+(?:to|be|is|are|in))?)\s+(%s)\b(?!\s+and\s+white)|[|,]\s*(?:in\s+)?(%s)(?=\s*(?:[|,.;]|$))" % (("|".join(COLORS),) * 2)) if has_title else None
    if m:
        kinds.append(m.group(1) or m.group(2))
    # “write HELLO at the end in gold”: the place is read further down.
    m = re.search(r"(?i)\|\s*at\s+the\s+(?:very\s+)?(?:end|start|beginning|top|bottom)(\s+in\s+(%s))\b(?!\s+and\s+white)" % "|".join(COLORS), req.left) if has_title else None
    if m:
        kinds.append(m.group(2))
        req.cut(*m.span(1))
    # “write HELLO, big, white”
    m = req.take(r"(?<=[|,])\s*(?:in\s+)?(?:(big|large|huge|giant)|(small|tiny|little))(?:\s+(?:text|letters))?\s*(?=[|,.;]|$)") if has_title else None
    if m:
        wish["title_scale"] = 1.35 if m.group(1) else 0.7
    colors = [k.lower() for k in kinds if k.lower() in COLORS]
    if colors:
        wish["title_color"] = colors[0]
    kinds = [k for k in kinds if k.lower() not in COLORS]
    if not kinds and req.option("title_style"):
        # (Not the words that say how the picture looks.)
        kinds = [w for w in req.option("title_style").split() if w.lower() not in PLAIN and w.lower() not in COLORS and re.search(r"\b%s\w*\s+(?:letters|text|title|font|writing)" % re.escape(w), req.text, re.I)]
    if kinds:
        wish["design"] = " ".join(kinds)
    if not has_title:
        return
    m = req.take(r"\b(?:at|near|in|to|until|towards?)\s+the\s+(?:very\s+)?(end|start|beginning|finish)\b(?:\s+of\s+(?:it|the\s+(?:video|clip|montage)))?")
    if m:
        wish["title_when"] = "end" if m.group(1).lower() in ("end", "finish") else "start"
    elif req.take(r"\b(?:the\s+whole\s+time|all\s+the\s+time|throughout|the\s+entire\s+time|from\s+start\s+to\s+(?:end|finish)|for\s+the\s+whole\s+(?:video|clip))\b"):
        wish["title_when"] = "all"
    m = req.take(r"\b(?:at|on|in|to|near)\s+the\s+(top|bottom|middle|cent(?:er|re)|upper|lower)(?:\s+(left|right))?(?:\s+(?:corner|third|half))?(?:\s+of\s+(?:it|the\s+(?:video|picture|clip|frame|screen)))?\b")
    if m:
        up = {"upper": "top", "lower": "bottom", "middle": "center", "centre": "center"}.get(m.group(1).lower(), m.group(1).lower())
        wish["title_where"] = up + (" " + m.group(2).lower() if m.group(2) else "")
    else:
        m = req.take(r"\b(?:(?:on|at)\s+the|(?<=text )to\s+the|(?<=title )to\s+the|(?<=words )to\s+the)\s+(left|right)(?:\s+(?:hand\s+)?side)?\b(?:\s+of\s+(?:it|the\s+(?:video|picture|clip|frame|screen)))?")
        if m:
            wish["title_where"] = m.group(1).lower()
    m = req.take(r"\b(?:bigger|larger|smaller)(?:\s+%s)?\b" % about)
    if m:
        wish["change"] = wish.get("change", []) + ["title smaller" if "smaller" in m.group(0).lower() else "title bigger"]


def read_output(req, wish):
    m = req.take(r"\b(?:under|below|at\s+most|max(?:imum)?|less\s+than|(?:smaller|not\s+(?:more|bigger|larger))\s+than|up\s+to)\s+(\d+(?:\.\d+)?)\s?(?:mb|megs?|megabytes?)\b") or req.take(r"\b(\d+(?:\.\d+)?)\s?(?:mb|megabytes?)(?:\s+(?:or\s+less|max(?:imum)?))\b")
    if m:
        wish["mb"] = max(1.0, float(m.group(1)))
    elif req.take(r"\b(?:smaller\s+)?(?:so\s+(?:that\s+)?i\s+can\s+|(?:small\s+enough\s+)?(?:to|for)\s+(?:an?\s+)?)e-?mail(?:ing)?(?:\s+it)?\b|\bsmall(?:er)?\s+(?:file|size)\b|\b(?:file|size)\s+smaller\b"):
        wish["mb"] = 10.0
    # (“Fade it out” after a song is about the song, which always ends softly, and does no harm to the picture.)
    fades = []
    if req.take(r"\bfad(?:e|es|ing)\s+(?:(?:it|this|everything|the\s+(?:video|clip|picture))\s+)?in\s+and\s+out\b"):
        fades = ["start", "end"]
    if req.take(r"\bfad(?:e|es|ing)\s+(?:(?:it|this|everything|the\s+(?:video|clip|picture))\s+)?in\b(?:\s+from\s+black)?"):
        fades.append("start")
    if req.take(r"\b(?:(?:end|finish)\s+(?:it\s+)?(?:with|in|on)\s+)?(?:an?\s+)?fad(?:e|es|ing)\s+(?:(?:it|this|everything|the\s+(?:video|clip|picture|music|song|sound))\s+)?(?:out|to\s+black)\b(?:\s+(?:to\s+black|at\s+the\s+end))*"):
        fades.append("end")
    if fades:
        wish["fades"] = fades
    if req.has(r"(?<!like an )(?<!like a )(?<!animated )\bgifs?\b") or req.has(r"\bas\s+an?\s+(?:animated\s+)?gif\b"):
        wish["output"] = "gif"
        req.take(r"\b(?:as\s+)?(?:an?\s+)?(?:animated\s+)?gifs?\b")
    elif req.take(r"\b(?:as|into|make\s+(?:me\s+)?|give\s+me|export|save|want|just)\s+(?:it\s+)?(?:as\s+)?(?:an?\s+|the\s+)?(?:new\s+)?(?:still(?:\s+(?:image|picture|frame|photo))?|picture|image|photo|png|jpe?g|thumbnail|wallpaper)\b(?!\s+(?:move|come|into|look|to\s+life|slideshow|montage))|\bstill\s+(?:image|picture|frame)\b|\bthumbnail\b"):
        wish["output"] = "picture"


MISSING = r"(?i)(?<!for )\bmy\b|\b(?:make|turn|give|put|change|let|animate|edit)\s+(?:it|this|that|these|them|the)\b"     # about something that has to be there already
OTHERS = ["aurora", "silk", "starfield", "lavaLamp", "poolWater", "clouds", "meshGradient", "smokeBackdrop"]


def read_backdrop(req, wish, last=None):
    """What a title stands on: “over something 2000s”, “on a starfield”, “with a red background”, “a tv static background that says …”. `last`: the plan of the video that gets another one."""
    if last and last["kind"] != "title":
        wish["no_ground"] = req.has(r"\b(?:background|backdrop)\b(?!\s+(?:music|songs?|sounds?|tracks?)\b)")
        return
    if not last and not wish.get("title") and re.search(MISSING, req.text):
        return
    to = r"\s+(?:(?:in)?to|with|by|for|as|look\s+like)\s+"
    if last and req.take(r"\b(?:change|switch|swap|replace)\s+(?:the\s+|its\s+)?(?:background|backdrop)\b(?!%s)|\b(?:another|different|new|other)\s+(?:background|backdrop)\b" % to):
        now = (last.get("backdrop") or {}).get("generator")
        wish["backdrop"] = OTHERS[(OTHERS.index(now) + 1) % len(OTHERS) if now in OTHERS else 0]
        return
    m = re.search(r"\b(?:change|switch|swap|replace|make|set|turn)\s+(?:the\s+|its\s+)?(?:background|backdrop)(?:%s|\s+)(?:an?\s+|the\s+|some\s+)?()" % to, req.left, re.I) if last else None
    m = m or re.search(r"\b(?:with|and|add|put|use)\s+(?:an?\s+|the\s+|some\s+)?((?:[\w'-]+\s+){1,5}?)(?:behind(?:\s+(?:it|them|the\s+\w+))?|in\s+the\s+background|as\s+(?:the\s+|a\s+|its\s+)?(?:background|backdrop))\b", req.left, re.I)
    m = m or re.search(r"\b(?:(?:on|over|with|against)\s+)?(?:an?\s+|the\s+)?(?:background|backdrop)\s+(?:of|made\s+of)\s+(?:an?\s+|the\s+|some\s+)?()", req.left, re.I) or re.search(r"\b(?:an?|some)\s+((?:[\w'-]+\s+){1,4}?)(?:background|backdrop)\b(?!\s+(?:music|songs?|sounds?|tracks?)\b)", req.left, re.I) or re.search(r"\b(?:over|on|in\s+front\s+of|against|with)\s+(?:an?\s+|the\s+|some\s+)?((?:[\w'-]+\s+){1,5}?)(?:background|backdrop)\b|\b(?:over|on\s+top\s+of|in\s+front\s+of|against|on)\s+(?:an?\s+|the\s+|some\s+)?(?!it\b|this\b|top\b|my\b|youtube\b)", req.left, re.I)
    if not m:
        return
    if m.group(1):
        text, end = m.group(1), m.end()
    else:
        text, more = phrase(req.left[m.end():])
        end = m.end() + more
    text = re.sub(r"(?i)^(?:something|anything)\b\s*(?:like\s+)?(?:an?\s+)?|\b(?:animated|moving|looping|video|nice|cool|beautiful|great|good)\b\s*", "", text.strip())
    if text and not re.match(r"(?i)(?:the\s+)?(?:\d|january|february|march|april|may|june|july|august|september|october|november|december|\w+day\b)", text):
        wish["backdrop"] = text
        # (In a change “on” and “over” may be about something else.)
        if last:
            wish["least"] = 8
        req.cut(m.start(), end)


# ------------------------------------------------------------------------------------------------ clips, photos and songs

KINDS = {}
for kind, endings in (("video", "mp4 mov m4v 3gp 3g2 qt mts m2ts avi mpg mpeg"), ("image", "jpg jpeg png heic heif tif tiff webp bmp"), ("audio", "mp3 m4a wav aif aiff aifc flac aac caf")):
    KINDS.update((e, kind) for e in endings.split())
Item = collections.namedtuple("Item", "path kind name words key folders around size time")     # around: the words of its folders' names


def media_folders():
    try:
        with open(os.path.join(HEAD, "media-folders.txt"), encoding="utf-8") as f:
            lines = [ln.strip() for ln in f.read(100000).splitlines()]
    except (OSError, ValueError):
        lines = ["~/Movies", "~/Music", "~/Pictures"]
    return [os.path.abspath(os.path.expanduser(ln)) for ln in lines if ln and not ln.startswith("#")]


class Library:
    """The person's own files, found by what people call them."""

    def __init__(self, folders):
        self.folders = [f for f in folders if os.path.isdir(f)]
        self.found = None

    @property
    def items(self):
        if self.found is None:
            self.found, self.budget, self.until = [], 60000, time.time() + 15
            for f in self.folders:
                self.walk(f, 6, [], [])
            note("%d files in %d folders" % (len(self.found), len(self.folders)))
        return self.found

    def walk(self, folder, depth, inside, around):
        try:
            entries = list(os.scandir(folder))
        except OSError:
            return
        for e in entries:
            self.budget -= 1
            if self.budget < 0 or time.time() > self.until:
                return
            # Bundles such as the Photos library are not for others to look into, and macOS would ask.
            if e.name.startswith(".") or re.search(r"\.\w*(?:library|bundle|app|theater|band|logicx?)$|^photo booth", e.name, re.I):
                continue
            try:
                if e.is_dir(follow_symlinks=False):
                    if depth:
                        own = words_of(e.name)
                        self.walk(e.path, depth - 1, inside + ["".join(own)], around + own)
                    continue
                stem, dot, ending = e.name.rpartition(".")
                kind = KINDS.get(ending.lower())
                if not kind or not stem or not e.is_file():
                    continue
                s = e.stat()
            except OSError:
                continue
            # A file that is only in iCloud would have to be downloaded first.
            if getattr(s, "st_flags", 0) & 0x40000000 or s.st_size < 200:
                continue
            words, stem = words_of(stem), " ".join(stem.split())
            self.found.append(Item(e.path, kind, stem, tuple(words), "".join(words), tuple(inside), tuple(around), s.st_size, s.st_mtime))

    def find(self, name, kinds):
        """The files a name may stand for, by the surest way that finds any; the newest first. Spaces, “-”, “_”, accents and a missing
        ending don't matter."""
        ending = re.search(r"\.(\w{2,4})$", name.strip())
        if ending and ending.group(1).lower() in KINDS:
            name = name.strip()[:ending.start()]
        full = words_of(name)
        want = [w for w in full if w not in FILLER]
        items = [i for i in self.items if i.kind in kinds]
        if not want:
            return self.newest(i for i in items if i.key == "".join(full)) if full else []
        whole, key = "".join(full), "".join(want)
        def like(w, x):
            return w == x or len(w) > 3 and x.startswith(w) or len(w) > 4 and w.endswith("s") and x == w[:-1]
        def has(words):
            return all(any(like(w, x) for x in words) for w in want)
        same = [i for i in items if i.key in (whole, key)]
        inside = [i for i in items if any(f in (whole, key) for f in i.folders)]
        if same or inside:
            return self.newest(set(same + inside) if "audio" not in kinds else same or inside)
        part = [i for i in items if has(i.words) or (len(key) > 3 and key in i.key)] or [i for i in items if has(i.around) or len(key) > 3 and any(key in f for f in i.folders)]
        if part:
            return self.newest(part)
        # Typed in a hurry
        near = difflib.get_close_matches(key, {i.key for i in items} | {w for i in items for w in i.words + i.folders if len(w) > 4}, 1, 0.8) if len(key) > 4 else []
        return self.newest(i for i in items if near and (i.key == near[0] or near[0] in i.words + i.folders))

    def newest(self, items):
        # (A sound effect of a few kilobytes is no song.)
        return sorted(items, key=lambda i: (i.kind != "audio" or i.size > 300000, i.time), reverse=True)

    def spoken(self, req, kinds):
        """The longest name of a file or folder that stands in the words as it is, with its place."""
        spots = list(re.finditer(r"[^\W_]+(?:'[^\W_]+)?", req.left))
        names = {i.key for i in self.items if i.kind in kinds} | {f for i in self.items if i.kind in kinds for f in i.folders}
        for n in range(min(9, len(spots)), 0, -1):
            for a in range(len(spots) - n + 1):
                start, end = spots[a].start(), spots[a + n - 1].end()
                text = req.left[start:end]
                own = words_of(text)
                if "|" not in text and "".join(own) in names and any(w not in FILLER and len(w) > 2 for w in own):
                    yield text, start, end


NOUN = r"(?:clips?|videos?|vids?|photos?|pictures?|pics?|images?|footage|shots?|recordings?|movies?|files?|folder|album|snaps?)"
PLURAL = r"(?:clips|videos|vids|photos|pictures|pics|images|footage|shots|recordings|movies|files|snaps|folders|albums)"
MONTAGE = r"\b(?:montages?|slide\s?shows?|compilations?|recaps?|super\s?cuts?|mash\s?ups?|highlights?(?:\s+reel)?|reel|edit\s+(?:of|from)|all\s+(?:of\s+)?(?:my|the))\b"


JOIN = r"\b(?:combine|join|merge|stitch|splice|glue|string)\b|\b(?:put|edit|cut|add)\b.{0,80}\b(?:together|into\s+one)\b|\b(?:one\s+after\s+(?:the\s+other|another)|back\s+to\s+back)\b"     # as they are, not as a montage


def several(text, start):
    """The names in “beach, the city and my old harbour”, each with its place."""
    at = 0
    for m in [*re.finditer(r"(?i)\s*(?:,|&|\+|\b(?:and|plus)\b)", text), None]:
        end = m.start() if m else len(text)
        at += re.match(r"(?i)\s*(?:(?:and|plus|also|my|our|the|some)\s+)*", text[at:end]).end()
        name = text[at:end].rstrip()
        if name:
            yield name, start + at, start + at + len(name)
        at = m.end() if m else end


# Where names of clips stand, and how sure that is: 0 it is one, 1 perhaps, 2 only if a file is called just that.
NAMED = [
    (r"\b(?:my|our|the|all|these|of|from|with|using|use|in)\s+((?:(?!(?:clips?|videos?|photos?|from|into|with|like|make|that|which)\b)[\w'&.-]+\s+){1,6}?)" + NOUN + r"\b", 0),
    (r"\b" + NOUN + r"\s+(?:of|from|in|called|named|about)\s+(?:my\s+|the\s+|our\s+)?(?!it\b|this\b|slow|reverse|black)", 0),
    (r"\b(?:montages?|slide\s?shows?|compilations?|recaps?|super\s?cuts?|mash\s?ups?|highlights?|reel|edit|trailer)\s+(?:of|from|with(?=\s+(?:my|our)\b))\s+(?:my\s+|the\s+|our\s+|all\s+)*", 0),
    (r"^\W*(?:an?\s+|my\s+|the\s+)?((?:(?!\d)[\w'&.-]+\s+){1,4}?)(?:montages?|slide\s?shows?|compilations?|recaps?|reel)\b", 1),
    (r"\b(?:montages?|slide\s?shows?|reel|edit|trailer)\s+with\s+(?!my\b|our\b)(?:the\s+|all\s+)*", 2),
    (r"\b(?:clip|video|photo|picture|folder|file|recording)\s+(?!of\b|from\b|in\b|with\b|that\b|and\b|to\b|look|clip|into\b|which\b)", 2),
    (r"\b(?:trim|crop|cut|take|use|play|slow\s+down|speed\s+up|reverse|make|turn|put|show|loop|export|give)\s+(?:my\s+|the\s+|our\s+)?", 2),
]


def names_in(text, search, many):
    """Everything that may be the name of clips: the words, where they are, and how sure that is."""
    names = []
    def add(t, a, b, guess):
        if "|" not in t and any(w not in FILLER for w in words_of(t)):
            names.append((t, a, b, guess))
    # “my beach, the city and old harbour clips”: names, if one of them is
    for m in re.finditer(r"\b(?:my|our|the|these|of|from)\s+((?:(?!" + NOUN + r"\b)[\w'&.-]+,?\s+){2,12}?)" + PLURAL + r"\b", text, re.I):
        parts = list(several(m.group(1), m.start(1)))
        if "," in m.group(1) and any(search(t) for t, _, _ in parts):
            for t, a, b in parts:
                add(t, a, b, 0)
    for pattern, guess in NAMED:
        for m in re.finditer(pattern, text, re.I):
            if m.groups():
                # (From the last “my” on: “in and out on my waterfall clip”)
                skip = max([0] + [x.end() for x in re.finditer(r"(?i)\b(?:my|our|the|these|those|all|of)\s+", m.group(1))])
                add(m.group(1)[skip:].strip(), m.start(1) + skip, m.end(), guess)
                continue
            a, more = m.end(), 0
            t, more = phrase(text[a:])
            # “a montage of the beach, the city and harbour” goes on after a comma, when there are names.
            while t:
                add(t, a, a + more, 1 if guess and many and " with" not in m.group(0) else guess)
                comma = re.match(r"(?i)\s*,\s*(?:(?:and|my|the|our)\s+)*", text[a + more:])
                a += more + (comma.end() if comma else 0)
                t, more = phrase(text[a:]) if comma else ("", 0)
                if not any(search(x) for x, _, _ in several(t, 0)):
                    break
    return names


def read_media(req, wish, library, follow, picture, clips=True):
    """Which clips, photos and song are meant, or only which song. A name that nothing answers to goes to wish["lost"]."""
    lost, many = [], req.has(MONTAGE)

    # The song
    strong = r"\b(?:(?:set|cut|synced?|timed|edited)\s+to|(?:to|with|over|using|use|add|and|put)\s+(?:the\s+|my\s+)?(?:song|music|track|tune|soundtrack|audio|beat)(?:\s+(?:of|from|by|called|named|to))?|(?:song|music|soundtrack|track)\s*(?::|is|by|from|called|named|to))\s+(?:the\s+(?:song|track|beat|music)\s+(?:of\s+)?|my\s+(?:song\s+)?)?"
    weak = r"\b(?:to|with|over|under|use|using|add|put|play)\s+(?:my\s+)?"
    for pattern, sure in ((strong, True), (weak, False)):
        for m in re.finditer(pattern, req.left, re.I):
            text, end = phrase(req.left[m.end():])
            text = re.sub(r"(?i)\s+(?:as|for)\s+(?:the\s+)?(?:music|song|soundtrack|sound)$", "", text)
            if not text or not any(w not in FILLER for w in words_of(text)):
                continue
            hits = library.find(text, ("audio",)) if len(text) < 90 else []
            # “to a cartoon” is no song called “Cartoon stings”, unless somebody says it is one.
            hits = hits if sure or hits and (hits[0].key == "".join(words_of(text)) or not re.match(r"(?i)an?\s", text) and len("".join(words_of(text))) > 4) else []
            if hits:
                wish["music"] = {"path": hits[0].path, "name": hits[0].name}
                req.cut(m.start(), m.end() + end)
                break
            if sure and not re.match(r"(?i)(?:the\s+)?(?:beat|rhythm|music)\b", text):
                lost.append(("song", text))
                req.cut(m.start(), m.end() + end)
                break
        if "music" in wish or lost:
            break
    if "music" not in wish and not lost:
        for text, a, b in library.spoken(req, ("audio",)):
            if re.search(r"(?i)\b(?:to|with|over|under|music|song|track|by|and|use|add|play)\s*(?:the\s+)?$", req.left[:a]):
                wish["music"] = (lambda i: {"path": i.path, "name": i.name})(library.find(text, ("audio",))[0])
                req.cut(a, b)
                break
    if "music" not in wish and not lost:
        name = req.option("music")
        if name and any(w not in FILLER for w in words_of(name)):
            hits = library.find(name, ("audio",))
            if hits:
                wish["music"] = {"path": hits[0].path, "name": hits[0].name}
            elif req.has(r"\b(?:song|music|track)\b") or many and req.has(r"\bto\s+(?:the\s+)?" + re.escape(name)):
                lost.append(("song", name))
                req.take(r"\bto\s+(?:the\s+)?" + re.escape(name))
        elif req.take(r"\b(?:with|and|add|put|to)\s+(?:(?!(?:no|the|without|less|more|and|or|with)\b)[\w-]+\s+){0,3}?(?:music|song|soundtrack|beat)\b"):
            wish["any_music"] = True
    if not clips:
        if lost:
            wish["lost"] = lost
        return

    # The clips
    kinds = ("image",) if req.has(r"\b(?:photos?|pictures?|pics?|images?|slide\s?show)\b") and not req.has(r"\b(?:clips?|videos?|footage)\s+(?:of|from|in)\b|\b(?:my|the)\s+[\w\s]{0,30}(?:clips?|videos?|footage)\b") else ("video", "image")
    # A clip called “parrot” rather than a photo of that name, when it says clip, or what only clips have.
    moving = req.has(r"\b(?:clips?|videos?|footage|recordings?|movies?)\b") or any(k in wish for k in ("speed", "part", "gap", "reverse", "ramp", "mute", "repeat"))
    search = lambda name: (library.find(name, ("video",)) if moving and "video" in kinds else []) or library.find(name, kinds)
    found, spans = [], []
    # “clip1.mp4 and clip2.mp4”: a file by its whole name, the longest there is
    for m in re.finditer(r"(?i)\.(?:%s)\b" % "|".join(e for e, k in KINDS.items() if k != "audio"), req.left):
        before = req.left[max(0, m.start() - 120):m.start()].rpartition("|")[2]
        starts = [x.start() for x in re.finditer(r"[^\s\"“„«]+", before)]
        hit = next(((a, h) for a in starts[-12:] for h in [[i for i in library.items if i.kind != "audio" and i.key == "".join(words_of(before[a:])) and i.path.lower().endswith(m.group(0).lower())]] if h), None)
        if hit:
            found.append((m.start() - len(before) + hit[0], library.newest(hit[1])))
            spans.append((m.start() - len(before) + hit[0], m.end()))
    m = None if picture else re.search(r"\b(?:my\s+|the\s+)?(?:(?:last|latest|newest|(?:most\s+)?recent)\s+(%s)\s+|(%s)\s+(?:last|latest|newest|(?:most\s+)?recent)\s+)(%s)\b(?!\s+(?:of|from|in)\b)" % (NUM, NUM, PLURAL), req.left, re.I)
    if m:
        still = re.match(r"(?i)ph|pi|im|sn", m.group(3)) is not None
        hits = library.newest(i for i in library.items if i.kind == ("image" if still else "video") and not OURS & set(i.folders))[:int(max(1, number(m.group(1) or m.group(2))))]
        if hits:
            found += [(m.start(), [h]) for h in hits[::-1]]
            spans.append(m.span())
    names = names_in(req.left, search, many)
    if not (picture and not names) and not (m and found):
        for text, a, b in library.spoken(req, kinds) if not picture else ():
            if not any(a < y and x < b for x, y in spans):
                hits = search(text)
                noun = re.match(r"(?i)[\"”']?\s*(?:\.\w{3,4}\b|" + NOUN + r"\b)", req.left[b:])
                # “With rain” is the weather, also when there is a rain.mp4.
                if not noun and set(words_of(text)) <= WEATHER and not re.search(r"(?i)\bmy\s+$", req.left[:a]):
                    continue
                if len(text) > 3 and (noun or len(words_of(text)) > 1 and hits and hits[0].key == "".join(words_of(text)) or re.search(r"(?i)\b(?:my|the|of|from|clips?|videos?|called|named|folder|trim|take|use|play|cut|crop|make|and|put|show|with|reverse|export)\s*[\"“']?\s*$|(?:^|\|)\s*$", req.left[:a])):
                    found.append((a, hits))
                    spans.append((a, b + (noun.end() if noun else 0)))
        for text, a, b, guess in names:
            taken = any(a < y and x < b for x, y in spans)
            hits = [] if taken else search(text)
            # “make this warmer” is about no file.
            if guess == 2 and hits and hits[0].key != "".join(words_of(text)):
                hits = []
            parts = list(several(text, a))
            if hits:
                found.append((a, hits))
                spans.append((a, b))
            elif len(parts) > 1:
                # Two names, rather than one with “and” in it
                names += [(t, x, y, guess) for t, x, y in parts if any(w not in FILLER for w in words_of(t))]
            elif not taken and not guess and not picture and not follow:
                text = re.sub(r"(?i)\s+" + NOUN + r"\b.*", "", text)
                if ("clip", text) not in lost:
                    lost.append(("clip", text))
        if not found and not picture and req.option("clips") and any(w not in FILLER for w in words_of(req.option("clips"))):
            hits = library.find(req.option("clips"), kinds)
            if hits:
                found.append((0, hits))
                lost = [x for x in lost if x[0] != "clip"]
    # In the order they were named
    found = [hits for _, hits in sorted(found, key=lambda f: f[0])]
    for a, b in sorted(spans, reverse=True):
        req.cut(a, b)
    if found:
        lost = [x for x in lost if x[0] != "clip" or not any(set(words_of(x[1])) & {*h[0].words, *h[0].folders} for h in found)]
    elif not picture and not [x for x in lost if x[0] == "clip"] and (many or req.has(r"(?<!for )\b(?:my|the)\s+(?:(?:latest|newest|last|recent|own|new|best|favou?rite|\w+)\s+){0,2}" + NOUN)) and not (follow and not many):
        # “a montage of my latest clips”
        hits = library.newest(i for i in library.items if i.kind in kinds and not OURS & set(i.folders))
        hits = [i for i in hits if moving and i.kind == "video"] or hits
        if hits:
            found.append(hits)
            wish["picked"] = True
    if found:
        # (Nothing of a file's own name was said: then its folder was.)
        said = set(words_of(req.text)) - FILLER
        plural = many or len(found) > 1 or len(found[0]) > 1 and said & set(found[0][0].around) and not said & set(found[0][0].words) or re.search(r"(?i)\b(?:clips|videos|vids|photos|pictures|pics|images|footage|shots|recordings|snaps|folder|album)\b", req.text) is not None
        wish["fits"] = sum(len(h) for h in found)
        if plural and wish["fits"] > 1:
            wish["join"] = req.has(JOIN) and not re.search(r"(?i)\b(?:montage|slide\s?show|compilation|recap|highlights?|reel)", req.text)
            # So many that each is seen, the newest ones, in the order they were taken.
            share = max(2, max(4, min(24, int(wish.get("seconds", 30) / 0.8))) // len(found))
            clips = []
            for h in found:
                clips += [i for i in sorted(h[:share], key=lambda i: i.time) if i not in clips]
            wish["clips"], wish["many"] = [{"path": i.path, "name": i.name, "kind": i.kind} for i in clips], True
        else:
            wish["clips"] = [{"path": i.path, "name": i.name, "kind": i.kind} for i in (h[0] for h in found[:1])]
        wish["taken"] = len(wish["clips"])
    if many:
        wish["many"] = True
    if lost:
        wish["lost"] = lost


ONE = r"(?:clips?|videos?|photos?|pictures?|pics?|images?|shots?|scenes?|ones?)"


def read_order(req, wish, clips):
    """“The second clip first”, “only the first two clips”, “without the last one”, “start with the waves”: a change of the clips the last video has."""
    n, order = len(clips), list(range(len(clips)))
    nth = "(?:%s)" % "|".join(PLACES)
    which = r"(?:the\s+|my\s+)?((?:%s)(?:(?:\s*,\s*|\s+and\s+)(?:the\s+)?%s)*|[\w' -]{3,40}?)" % (nth, nth)
    def meant(text, sure=True):
        """The numbers of the clips some words name."""
        named = re.findall(r"(?i)\b%s\b" % nth, text)
        if named and not re.sub(r"(?i)\b(?:%s|and|the)\b|\W" % nth, "", text):
            far = max(PLACES[x.lower()] for x in named)
            if far >= n:
                raise JobError("The last video has only %s." % ("one clip" if n == 1 else "%d clips" % n), 2)
            return [PLACES[x.lower()] % n for x in named]
        want = [w for w in words_of(text) if w not in FILLER]
        hits = [i for i in order if want and set(want) <= set(words_of(clips[i]["name"]))]
        return hits if sure and 0 < len(hits) < n else []
    some = r"\b(?:only|just|keep|use)\s+(?:the\s+)?(first|last)\s+(%s)\s+%s\b" % (NUM, ONE)
    m = re.search(some, req.left, re.I)
    if m:
        k = int(max(1, number(m.group(2))))
        order = order[:k] if m.group(1).lower() == "first" else order[-k:]
    else:
        for pattern, put in ((r"\b(?:start|begin|open)(?:s|ing)?\s+with\s+%s(?:\s+%s)?\s*(?=[|,.;!]|$)" % (which, ONE), "front"), (r"\b(?:put\s+|move\s+|show\s+|play\s+|bring\s+)?%s\s+%s\s+(?:comes?\s+|goes\s+)?(?:first|(?:at|to)\s+the\s+(?:very\s+)?(?:start|beginning|front))\b" % (which, ONE), "front"),
                             (r"\bend(?:s|ing)?\s+with\s+%s\s+%s\b" % (which, ONE), "back"), (r"\b(?:put\s+|move\s+|show\s+|play\s+)?%s\s+%s\s+(?:comes?\s+|goes\s+)?(?:last|(?:at|to)\s+the\s+(?:very\s+)?end)\b" % (which, ONE), "back"),
                             (r"\b(?:without|remove|delete|drop|skip|lose|cut|no|leave\s+out|take\s+(?:out|away)|get\s+rid\s+of)\s+(?:out\s+)?%s\s+%s\b(?:\s+out)?" % (which, ONE), "away"), (r"\b(?:only|just|keep)\s+%s\s+%s\b" % (which, ONE), "only")):
            m = re.search(pattern, req.left, re.I)
            hits = meant(m.group(1)) if m else []
            if hits:
                rest = [i for i in order if i not in hits]
                order = {"front": hits + rest, "back": rest + hits, "away": rest, "only": hits}[put]
                break
        else:
            m = re.search(r"\b(?:swap|switch)\s+(?:the\s+)?(?:first\s+two|two|clips|%s)\s*%s?\b(?:\s+around)?|\b(?:reverse|change|flip|turn\s+around)\s+(?:the\s+|their\s+)?order\b(?:\s+of\s+(?:the\s+)?%s)?|\bthe\s+other\s+way\s+(?:a)?round\b" % (ONE, ONE, ONE), req.left, re.I)
            if not m or n < 2:
                return
            order = [1, 0] + order[2:] if re.match(r"(?i)sw", m.group(0)) and n > 2 else order[::-1]
    if not order:
        raise JobError("Then nothing would be left of the last video.", 2)
    req.cut(*m.span())
    wish["order"] = order


def read_project(req, wish):
    m = req.take(r"\b(?:my\s+|the\s+)?(?:chimera\s?(?:edit|vfx)\s+)?projects?\b\s*(?:called\s+|named\s+)?[\"“']?") if req.has(r"\bprojects?\b") else None
    if not m:
        return
    text, end = phrase(req.left[m.start() + 3:])
    before = re.search(r"([\w' -]+?)\s*$", req.left[:m.start()])
    if not text and req.option("project"):
        text = req.option("project")
    elif text:
        req.cut(m.start() + 3, m.start() + 3 + end)
    elif before:
        # “my Rome project”
        text = re.sub(r"(?i)^.*\b(?:my|the|export|show|me|of|render)\s+", "", before.group(1))
    wish["project"] = text.strip(" \"“”'")


PLACES = {w: i for i, words in enumerate("first 1st;second 2nd;third 3rd;fourth 4th;fifth 5th;sixth 6th;seventh 7th;eighth 8th;ninth 9th;tenth 10th".split(";")) for w in words.split()}
PLACES.update(last=-1, final=-1)
FOLLOW = r"""(?ix)^\W*(?:now|and|also|but|again|then|ok(?:ay)?|instead|same|great|nice|cool|perfect|good|love\s+it|almost|hm+|can\s+you\s+(?:also|now)|could\s+you\s+(?:also|now))\b
 |\b(?:it|that|this|them|the\s+(?:last|previous|same|whole)\s+\w+|the\s+(?:video|clip|title|titles|text|letters|caption|music|song|sound|montage|intro|slideshow|picture|animation|snow|rain|effect|effects|look|zoom|movement|end|start|beginning|cuts|gif|words|background|order))\b
 |(?<!\bmy\s)\b(?:""" + "|".join(PLACES) + r""")\s+(?:(?:\d+|two|three|four|five|six)\s+)?(?:clips?|ones?|photos?|pictures?|shots?)\b|\bthe\s+other\s+way\s+a?round\b|^\W*(?:start|begin|end)\s+with\b|\bswap\b
 |\b(?:faster|slower|longer|shorter|bigger|smaller|brighter|darker|warmer|cooler|louder|quieter|instead|undo|revert|less|more|another|different|without|remove|no)\b"""


# An order for something that isn't there yet: “make a 3 second title that says HI”. (“Make a longer video” is about the last one, “make a version …”, too.)
NEW = r"""(?ix)^\W*(?:(?:hey|hi|hello|ok(?:ay)?|please|great|cool|nice|perfect|thanks|thank\s+you)\W+)*
 (?:(?:(?:now|and|then|also|next)\W+)*(?:(?:can|could|would|will)\s+you\s+(?:please\s+)?)?(?:make|create|generate|build|design|cut|edit|render|produce|give|do|i\s+(?:want|need|would\s+like)|i'd\s+like)\s+(?:me\s+|us\s+)?)?
 (?:an?|another|some)\s+(?:(?!(?:\w+(?<!numb)(?<!lett)(?<!wint)(?<!summ)er|different|same|similar)\b)[^\s|,;.!?]+,?\s+){0,9}?
 (?:video|clip|movie|film|titles?|intro|outro|opener|trailer|montage|slideshow|reel|recap|compilation|sign|banner|card|animation|background|backdrop|wallpaper|loop|countdown|credits|lower\s+third|bumper)\b
 (?!\s+(?:version|variant|of\s+(?:it|this|that)\b))
 |^\W*(?:the\s+)?(?:words?|text)\s+[^|]{1,80}?\s(?:on|over|in\s+front\s+of)\s+an?\s+[^|,]{2,40}\s(?:background|backdrop)\b"""


def points_back(text):
    """Whether words like “it” and “the title” are about the last video. (Not in “a video that says HI” and “northern lights with the title ALASKA”.)"""
    text = re.sub(r"(?i)(?<=\w)\s+(?:(?<!\bmake )(?<!\bdo )(?<!\blike )(?<!\band )(?<!\bnow )(?<!\bwith )(?<!\bof )that(?=\s+(?:says?|reads?|spells?|looks?|shows?|has|is|goes|plays?|moves?|feels?)\b)|with\s+the\s+(?:titles?|text|words?|captions?|letters)\b)", " ", text)
    return re.search(FOLLOW, text) is not None


# ---------------------------------------------------------------------------------------------------- the picture

def size_of(data):
    """The kind and size of a picture, from its first bytes. (None, 0, 0) when it is none."""
    try:
        if data[:8] == b"\x89PNG\r\n\x1a\n":
            return ("png",) + struct.unpack(">II", data[16:24])
        if data[:2] == b"\xff\xd8":
            at = 2
            while at + 9 < len(data):
                if data[at] != 0xFF:
                    at += 1
                    continue
                mark = data[at + 1]
                if 0xC0 <= mark <= 0xCF and mark not in (0xC4, 0xC8, 0xCC):
                    h, w = struct.unpack(">HH", data[at + 5:at + 9])
                    return "jpg", w, h
                at += 2 + (0 if mark in (0xFF, 0x01) or 0xD0 <= mark <= 0xD9 else struct.unpack(">H", data[at + 2:at + 4])[0])
            return "jpg", 1, 1
        if data[:4] == b"RIFF" and data[8:12] == b"WEBP":
            if data[12:16] == b"VP8X":
                return "webp", 1 + int.from_bytes(data[24:27], "little"), 1 + int.from_bytes(data[27:30], "little")
            if data[12:16] == b"VP8L":
                b = int.from_bytes(data[21:25], "little")
                return "webp", 1 + (b & 0x3FFF), 1 + (b >> 14 & 0x3FFF)
            return "webp", struct.unpack("<H", data[26:28])[0] & 0x3FFF, struct.unpack("<H", data[28:30])[0] & 0x3FFF
        if data[:6] in (b"GIF87a", b"GIF89a"):
            return ("gif",) + struct.unpack("<HH", data[6:10])
        if data[4:8] == b"ftyp":
            return ("heic" if data[8:12] in (b"heic", b"heix", b"mif1", b"msf1", b"avif") else "mp4"), 1, 1
    except (struct.error, IndexError):
        pass
    return None, 0, 0


def save_picture(att, cache):
    """The attached picture as a file, in a folder named by its contents: the same picture is there once."""
    try:
        data = base64.b64decode(att.get("data_base64") or "", validate=False)
    except (ValueError, TypeError):
        data = b""
    if not data:
        raise JobError("The attached file didn't arrive in one piece. Attach it again.", 2)
    kind, w, h = size_of(data)
    if not kind or w < 1 or h < 1:
        raise JobError("The attached file is no picture chimeraEDIT can open: attach a PNG, JPEG or WebP.", 2)
    if w * h > 130000000 or max(w, h) > 24000:
        raise JobError("The attached picture is %d × %d pixels, which is too large. Attach one of at most 12000 pixels a side." % (w, h), 2)
    digest = hashlib.sha256(data).hexdigest()
    name = os.path.splitext(os.path.basename(str(att.get("name") or "")))[0]
    # (Its name is what the clip is called when somebody opens the video in the editor.)
    path = os.path.join(cache, "pictures", digest[:24], (" ".join(re.findall(r"[\w-]+", name))[:40] or "Picture") + "." + kind)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    if not os.path.isfile(path) or os.path.getsize(path) != len(data):
        with open(path + ".part", "wb") as f:
            f.write(data)
        os.replace(path + ".part", path)
    os.utime(path)
    if re.fullmatch(r"(?i)(?:image|img|photo|picture|pic|attachment|screenshot|clipboard|untitled|file|dsc|dscf|pxl)?[\W_\d]*(?:at[\W\d]*)?", name) or len(name) > 40:
        name = ""
    return {"path": path, "name": name, "kind": "video" if kind == "mp4" else "image", "attached": True, "digest": digest}


# ------------------------------------------------------------------------------------------------------- chimeraedit

def tool_path():
    """The command inside the app, or the one tests name."""
    own = setting("TOOL")
    for p in [own] if own else ["/Applications/chimeraEDIT.app/Contents/Helpers/chimeraedit", os.path.join(HOME, "Applications/chimeraEDIT.app/Contents/Helpers/chimeraedit")]:
        if p and os.path.isfile(p) and os.access(p, os.X_OK):
            return p
    return None


class Tool:
    """chimeraedit with a home folder of its own."""

    # What it says when another program stopped the graphics processor or the encoder. That passes.
    GAVE_UP = re.compile(r"graphics processor|video memory|encoder gave up|couldn't be (?:written|encoded|finished|started)")

    def __init__(self, cache, work):
        self.path, self.home, self.work, self.process = tool_path(), os.path.join(cache, "home"), work, None
        self.attached = None     # the name of the attached picture's file
        os.makedirs(self.home, exist_ok=True)

    def run(self, ops, low, high, message):
        """Runs commands as one step and gives back the answer. Its progress is the part from `low` to `high` of ours."""
        j = self.answer(ops, low, high, message)
        if not j.get("ok") and self.GAVE_UP.search(str(j.get("message"))):
            # Once more. When it came as far as the video, all else is saved.
            j = self.answer([o for o in ops if o["op"] == "export_video"] if j.get("exports") else ops, low, high, message)
        if not j.get("ok"):
            text = str(j.get("message") or "")
            raise JobError(plain_error(text, self.attached), retryable=bool(self.GAVE_UP.search(text)))
        return j

    def answer(self, ops, low, high, message):
        with open(os.path.join(self.work, "ops.json"), "w", encoding="utf-8") as f:
            json.dump(ops, f, ensure_ascii=False)
        note("ops " + json.dumps(ops, ensure_ascii=False)[:6000])
        progress(low, message)
        answer = os.path.join(self.work, "answer.json")
        said, last, began, errors, rest = "", time.time(), time.time(), [], b""
        with open(answer, "wb") as out:
            self.process = p = subprocess.Popen([self.path, "--offline", "--json", "--progress", "--agent", "Chimera", "--home", self.home, "apply", f.name], stdin=subprocess.DEVNULL, stdout=out, stderr=subprocess.PIPE)
            try:
                while True:
                    ready = select.select([p.stderr], [], [], 5)[0]
                    data = os.read(p.stderr.fileno(), 65536) if ready else None
                    if data == b"":
                        break
                    lines = (rest + (data or b"")).split(b"\n")
                    rest = lines.pop()
                    for ln in lines:
                        try:
                            j = json.loads(ln)
                            far, said = low + (high - low) * float(j["fraction"]), str(j.get("message", ""))
                        except (ValueError, KeyError, TypeError):
                            errors.append(ln.decode("utf-8", "replace"))
                            continue
                        if time.time() - last > 0.5:
                            last = time.time()
                            progress(far, "Making the video: %d %%" % (100 * float(j["fraction"])) if said.startswith("Exporting") else message)
                    if time.time() - last > 12:
                        last = time.time()
                        progress(low, message)
                p.wait()
            finally:
                self.stop()
        note("took %.1f s" % (time.time() - began))
        try:
            with open(answer, encoding="utf-8") as g:
                j = json.load(g)
        except ValueError:
            note("no answer: " + " ".join(errors)[-1500:])
            raise JobError("chimeraEDIT gave up in the middle of it. Try again; if it happens again, last-job.log in this Head's cache says more.", retryable=True)
        note("answer " + str(j.get("message"))[:3000] + " " + " / ".join(j.get("warnings") or [])[:2000])
        return j

    def stop(self):
        p = self.process
        if p and p.poll() is None:
            p.terminate()
            try:
                p.wait(4)
            except subprocess.TimeoutExpired:
                p.kill()
                p.wait()


def plain_error(text, attached=None):
    """An error of the tool without what only a program needs."""
    if attached and "“%s” can't be read" % attached in text:
        return "The attached picture can't be read: it is damaged or incomplete. Attach it again, or another one."
    text = re.sub(r"^.*Export \w+ \(“[^”]*”\) failed: ", "", text.strip(), flags=re.S)
    return "chimeraEDIT couldn't do it: " + re.sub(r"^Step \d+ \(\w+\) failed: ", "", text).split("\n")[0][:400]


# ------------------------------------------------------------------------------------------------------- plans

class History:
    """The last plans, newest last, with the files that came of them."""

    def __init__(self, cache):
        self.path = os.path.join(cache, "history.json")
        try:
            with open(self.path, encoding="utf-8") as f:
                self.entries = [e for e in json.load(f) if isinstance(e.get("plan"), dict)]
        except (OSError, ValueError, AttributeError, TypeError):
            self.entries = []

    def newest(self):
        return self.entries[-1] if self.entries and time.time() - self.entries[-1].get("time", 0) < FRESH else None

    def of_file(self, digest):
        return next((e for e in reversed(self.entries) if digest in e.get("files", [])), None)

    def before(self, entry):
        return next((e for e in self.entries if e["id"] == entry.get("parent")), None)

    def add(self, plan, files, parent):
        self.entries.append({"id": "%x" % int(time.time() * 1000), "time": time.time(), "plan": plan, "files": files, "parent": parent})
        self.entries = self.entries[-KEPT_PLANS:]
        with open(self.path + ".part", "w", encoding="utf-8") as f:
            json.dump(self.entries, f, ensure_ascii=False)
        os.replace(self.path + ".part", self.path)


def read_wish(req, library, picture=None, last=None):
    """What the words ask for, before chimeraedit has been asked what the looks are. `last`: the plan of the video they are about."""
    wish, follow = {}, last is not None
    for pattern, answer in CANNOT:
        if req.take(pattern):
            wish["cannot"] = answer
            req.left = re.sub(r"(?i)\bshak(?:y|ing)\b\s*", "", req.left)     # (It is about the clip, no wish for more of it.)
            break
    if follow and last.get("clips") and not picture:
        read_order(req, wish, last["clips"])
    read_project(req, wish)
    read_shape(req, wish)
    alone = not picture and not follow and not req.has(MONTAGE) and not req.has(r"\bmy\s+(?:\w+\s+){0,4}" + NOUN)
    read_title(req, wish, alone, follow, lambda name: any(i.key == "".join(words_of(name)) for i in library.find(name, ("audio",))))
    # (“Put it at the bottom” is about the title, if there is one.)
    placed = follow and last.get("title") and req.has(r"\bat\s+the\s+(?:very\s+)?(?:top|bottom)\b")
    read_title_style(req, wish, "title" in wish or bool(placed) or follow and bool(req.has(r"\b(?:titles?|text|words?|captions?|headline|letters)\b")))
    read_times(req, wish)
    read_speed(req, wish)
    read_sound(req, wish)
    read_output(req, wish)
    read_transition(req, wish)
    read_media(req, wish, library, follow, picture, "project" not in wish and "order" not in wish)
    if "clips" not in wish and not picture and "project" not in wish and not wish.get("lost"):
        read_backdrop(req, wish, last)
    if req.take(r"\b(?:undo(?:\s+(?:that|it|this))?|revert|go\s+back(?:\s+to\s+\w+(?:\s+\w+){0,3})?|(?:back\s+to\s+)?(?:the\s+)?(?:previous|earlier)\s+(?:version|one))\b"):
        wish["undo"] = True
    if req.take(r"\b(?:no|without|remove|delete|drop|lose|get\s+rid\s+of|take\s+(?:away|off|out))\s+(?:the\s+|any\s+)?(?:titles?|text|words|captions?|headline|writing)\b|\btake\s+the\s+(?:title|text|words|caption|headline|writing)\s+(?:away|off|out)\b"):
        wish["title"] = None
    if req.take(r"\b(?:no|without|remove|delete|drop|get\s+rid\s+of|take\s+(?:away|off|out))\s+(?:the\s+|any\s+|all\s+)?(?:effects?|looks?|filters?)\b|\b(?:original|normal)\s+(?:look|colou?rs)\b"):
        wish["plain"] = True
    if req.take(r"\b(?:hold|keep)\s+(?:it\s+)?still\b|\b(?:no|without)\s+(?:the\s+|any\s+)?(?:movement|motion|zoom|camera\s+move\w*)\b|\bdon't\s+move\b|\bstatic\b"):
        wish["still"] = True
    if req.take(r"\blonger\b"):
        wish["change"] = wish.get("change", []) + ["longer"]
    elif req.take(r"\bshorter\b"):
        wish["change"] = wish.get("change", []) + ["shorter"]
    if req.take(r"\binstead\b"):
        wish["instead"] = True
    m = req.take(r"(?i)^\W*(?:(?:now|and|but)\b\W*)*in\s+(%s)\W*$" % "|".join(COLORS)) if follow and last.get("title") else None
    if m:
        wish["title_color"] = m.group(1).lower()
    # Words for a look that is no name in the library: “like a page from an old diary”
    likes = [m.group(1) or m.group(2) for m in re.finditer(r"\b(?:look(?:s|ing)?\s+like|in\s+the\s+style\s+of|as\s+if\s+(?:it\s+(?:was|were)\s+)?|inspired\s+by)\s+(?:it's\s+|it\s+was\s+)?(?:an?\s+|the\s+)?([^|,.;!?]{3,60})|\b((?:[\w'&-]+\s+){1,3}?)(?:look|effect|style|vibes?|aesthetic|filter|feel|colou?rs|grade)\b", req.left, re.I)]
    wish["ask"] = [t.strip() for t in likes if any(w not in FILLER for w in words_of(t))][:3]
    for name in ("look", "movement"):
        own = [w for w in words_of(req.option(name) or "") if w not in FILLER]
        if own and all(w in words_of(req.left) for w in own):
            wish["ask"].append(req.option(name))
    wish["words"] = req.left
    return wish


def look_ups(wish):
    """The questions for chimeraedit about the words of a wish."""
    ops = [{"op": "style", "style": wish["words"].strip() or "as it is", "exact": True}] + [{"op": "style", "style": t} for t in wish["ask"]]
    if wish.get("design"):
        ops.append({"op": "list_titles", "query": wish["design"]})
    if wish.get("transition"):
        ops.append({"op": "list_transitions", "query": wish["transition"]})
    if wish.get("backdrop"):
        ops += [{"op": "list_effects", "kind": "generators", "query": wish["backdrop"]}, {"op": "style", "style": wish["backdrop"], "exact": True}]
    return ops


REDRAWN = {"paint", "print", "stylize", "retro", "glitch", "y2k", "trippy", "stack"}     # looks of which one is enough


# What is behind things one can see through: snow falls at night, leaves in the evening sun. (Generator/preset, or a color.)
GROUNDS = {"snow": "clouds/Moonlit", "fog": "clouds/Moonlit", "rain": "clouds/Storm", "lightning": "clouds/Storm", "fireworks": "starfield/Quiet Night", "fire": "smokeBackdrop/Ember", "sparks": "smokeBackdrop/Ember",
           "petals": "meshGradient/Peach Sky", "petals/Autumn Leaves": "clouds/Golden Hour", "petals/White Wedding": "silk/Champagne", "petals/Rose Petals": "silk/Black Satin", "hearts": "meshGradient/Peach Sky",
           "confetti": "meshGradient", "bokehLights": "silk/Midnight", "dust": "silk/Midnight", "scribbles": "paperTexture", "burstShapes": "paperTexture", "speedLines": "paperTexture"}


def background(found):
    """The best generator an answer has, and what is behind it."""
    first, name, preset = found["results"][0], found["names"][0], found["presets"][0]
    return behind(first, preset, preset if " " in preset else "%s (%s)" % (name, preset) if preset else name, first in found["overlays"])


def standing_on(p):
    """The same for what is laid over a picture: falling snow."""
    return behind(p["ops"][0]["generator"], p["ops"][0].get("preset", ""), p["name"], True)


def behind(generator, preset, name, clear):
    """What a title stands on. `clear`: one can see through it."""
    b = {"generator": generator, "preset": preset, "name": name}
    return dict(b, on=GROUNDS.get(generator + "/" + preset) or GROUNDS.get(generator, "#07060D")) if clear else b


def cleared(b):
    """The same without what falls in front of it."""
    name, _, preset = b["on"].partition("/")
    return {"color": name} if name[0] == "#" else {"generator": name, "preset": preset, "name": preset or re.sub(r"(?<=[a-z])(?=[A-Z])", " ", name).title()}


def same(p, q):
    """The same thing of the library, perhaps another kind of it: a blizzard is snow."""
    return p["name"] == q["name"] or p["kind"] == q["kind"] == "overlay" and p["ops"][0]["generator"] == q["ops"][0]["generator"]


def understand(wish, steps):
    """Puts what chimeraedit has answered into the wish: parts of a look, the title's design, the background."""
    steps = list(steps)
    found = steps.pop(0)
    parts, without = found.get("parts", []), found.get("without", [])
    # How fast it runs belongs to the plan, not to the looks.
    for p in [p for p in parts if {"speed", "reversed"} & set(p["ops"][0].get("set") or {})]:
        parts.remove(p)
        s = p["ops"][0]["set"]
        wish.setdefault("speed", s["speed"]) if "speed" in s else wish.setdefault("reverse", True)
    looks = lambda ps: [p for p in ps if p["kind"] != "motion"]
    for asked in wish["ask"]:
        more = steps.pop(0).get("parts", [])
        # Only when no name was in the words. (One wish for a look is enough of a guess.)
        parts += [dict(p, guess=True) for p in ([p for p in more if p["kind"] == "motion" and not any(q["kind"] == "motion" for q in parts)] + (looks(more)[:1] if not looks(parts) else []))]
        if not more and not parts:
            wish.setdefault("unknown", []).append(asked)
    wish["parts"], wish["without"] = parts, without
    # “my beach clips and snow”: that was no clip.
    wish["lost"] = [x for x in wish.get("lost", []) if not wish.get("clips") or not any(set(words_of(x[1])) <= set(words_of(p["words"])) for p in parts)]
    if wish.get("design"):
        r = steps.pop(0).get("results", [])
        if r:
            wish["design"] = r[0]
        else:
            name = wish.pop("design")
            if name.lower() not in COLORS:
                wish["no_design"] = name
    if wish.get("transition"):
        r = steps.pop(0).get("results", [])
        wish["transition"] = r[0] if r else "crossfade"
    if wish.get("backdrop"):
        words, found, more = wish["backdrop"], steps.pop(0), steps.pop(0).get("parts", [])
        r = found.get("results", [])
        color = next((c for c in words_of(words) if c in COLORS), None)
        if color and not [w for w in words_of(words) if w not in COLORS and w not in ("plain", "solid", "simple", "flat", "bright", "dark", "light", "deep")]:
            wish["backdrop"] = {"color": color}
        elif r and found["fits"][0] >= wish.get("least", 0):
            wish["backdrop"] = background(found)
            # “over rain and lightning”: both of them
            wish["parts"] += [p for p in more if p["kind"] == "overlay" and p["ops"][0]["generator"] != r[0]]
        elif color:
            wish["backdrop"] = {"color": color}
        else:
            wish["no_backdrop"] = wish.pop("backdrop")
            # “over something VHS”: no picture, but a look
            wish["parts"] += [p for p in more if p not in parts]


def scene_plan(wish, picture):
    """A plan for something new."""
    plan = {"kind": "scene", "looks": [], "motions": [], "overlays": []}
    if wish.get("project"):
        plan["kind"], plan["project"] = "project", wish["project"]
    elif picture:
        plan["clips"] = [picture]
    elif wish.get("clips"):
        plan["clips"] = wish["clips"]
        if wish.get("many"):
            plan["kind"] = "montage"
            if wish.get("join"):
                plan["join"] = True
    elif wish.get("title") or wish.get("backdrop"):
        plan["kind"] = "title"
    else:
        return None
    return plan


SETTINGS = ("shape", "size", "whole", "part", "gap", "repeat", "fades", "mb", "each", "pace", "transition", "mute", "reverse", "ramp", "turn", "backdrop", "output")


def apply_wish(plan, wish, follow):
    """Changes a plan by a wish. True when there was anything to change."""
    before = json.dumps(plan, sort_keys=True)
    if wish.get("plain"):
        plan["looks"], plan["overlays"] = [], []
    for p in wish.get("without", []):
        for key in ("looks", "motions", "overlays"):
            plan[key] = [q for q in plan[key] if not same(p, q)]
        if p["kind"] == "overlay" and (plan.get("backdrop") or {}).get("on") and plan["backdrop"]["generator"] == p["ops"][0]["generator"]:
            plan["backdrop"] = cleared(plan["backdrop"])
    motions = [p for p in wish["parts"] if p["kind"] == "motion"]
    looks = [p for p in wish["parts"] if p["kind"] not in ("motion", "overlay")]
    if motions:
        plan["motions"], plan["still"] = motions, False
    if wish.get("still"):
        plan["motions"], plan["still"] = [], True
    if looks and wish.get("instead"):
        plan["looks"] = []
    for p in looks:
        # A picture that was a tape becomes an oil painting, not an oil painting of a tape; a color grade joins what is there.
        if follow and p["category"] in REDRAWN:
            plan["looks"] = [q for q in plan["looks"] if q["category"] not in REDRAWN]
        plan["looks"] = [q for q in plan["looks"] if q["name"] != p["name"]] + [p]
    for p in wish["parts"]:
        if p["kind"] == "overlay" and (plan.get("backdrop") or {}).get("generator") == p["ops"][0]["generator"]:
            plan["backdrop"] = standing_on(p)
        elif p["kind"] == "overlay":
            plan["overlays"] = [q for q in plan["overlays"] if not same(p, q)] + [p]
    if "title" in wish:
        (plan.get("title") or {}).pop("made", None)
        plan["title"] = {**(plan.get("title") or {}), "lines": wish["title"]} if wish["title"] else None
    if plan.get("title"):
        if wish.get("without") or wish.get("plain"):
            # The letters may have come from the look that goes.
            plan["title"].pop("made", None)
        if wish.get("title_below"):
            # (Letters for one line don't suit two.)
            plan["title"]["lines"] = plan["title"]["lines"][:1] + [wish["title_below"]]
            plan["title"].pop("made", None)
        for key in ("when", "where", "color", "scale", "split"):
            if "title_" + key in wish:
                plan["title"][key] = wish["title_" + key]
        if "design" in wish:
            plan["title"]["design"] = wish["design"]
    for key in SETTINGS:
        if key in wish:
            plan[key] = wish[key]
    if follow and "reverse" in wish and re.search(r'"reverse": true', before):
        plan["reverse"] = False
    if "seconds" in wish:
        plan["seconds"] = min(LONGEST, max(1.0, wish["seconds"]))
    if "speed" in wish and plan["kind"] == "montage" and all(c["kind"] == "image" for c in plan["clips"]):
        plan["pace"] = "slow" if wish["speed"] < 1 else "quick"
    elif "speed" in wish:
        plan["speed"] = min(16.0, max(0.1, wish["speed"]))
    if "music" in wish:
        plan["music"] = {**wish["music"], "loud": (plan.get("music") or {}).get("loud", 1)} if wish["music"] else None
    if wish.get("clips") and follow:
        plan["clips"] = wish["clips"]
        if plan["kind"] in ("title", "project"):
            # What had no clip of its own gets one: the title stands on it now, as long as before, or it plays instead of the project.
            if plan["kind"] == "title" and not plan.get("seconds"):
                plan["seconds"] = plan.get("length")
            plan["kind"] = "montage" if wish.get("many") else "scene"
            plan.pop("project", None)
    if "order" in wish:
        plan["clips"] = [plan["clips"][i] for i in wish["order"]]
    for c in wish.get("change", []):
        change(plan, c, follow)
    return json.dumps(plan, sort_keys=True) != before


def change(plan, what, follow):
    """“faster”, “longer”, “title bigger”: more or less of what is there."""
    video = plan["kind"] == "scene" and plan["clips"][0]["kind"] == "video"
    if what in ("faster", "slower"):
        k = (2.0 if not follow else 1.5) if what == "faster" else (0.5 if not follow else 1 / 1.5)
        if plan["kind"] == "montage":
            order = ["slow", "usual", "quick", "every"]
            plan["pace"] = order[max(0, min(3, order.index(plan.get("pace") or "usual") + (1 if what == "faster" else -1)))]
        elif video or plan["kind"] == "project":
            plan["speed"] = min(16.0, max(0.1, (plan.get("speed") or 1) * k))
        else:
            plan["seconds"] = min(LONGEST, max(1.5, plan.get("length", 5) / k))
    elif what in ("longer", "shorter"):
        plan["seconds"] = min(LONGEST, max(1.5, plan.get("length", 5) * (1.5 if what == "longer" else 0.6)))
    elif what in ("louder", "quieter") and plan.get("music"):
        plan["music"]["loud"] = min(3.0, max(0.1, plan["music"].get("loud", 1) * (1.6 if what == "louder" else 0.55)))
    elif what.startswith("title") and plan.get("title"):
        plan["title"]["scale"] = min(3.0, max(0.3, plan["title"].get("scale", 1) * (1.35 if what.endswith("bigger") else 0.75)))


# ------------------------------------------------------------------------------------------------- from plan to video

DESIGN_FOR = [   # a title that suits the look, when none was asked for
    (r"Mall Photo Booth|Digicam|Flip Phone|Bubblegum|After School", "Chrome Y2K"), (r"Glitch|Signal|Datamosh|Corrupt|RGB", "Glitch Title"), (r"Neon|Cyber", "Neon Sign"),
    (r"Matinee|Golden Reel|Hard Shadow|Midnight|Flicker", "Cinematic"), (r"Silent|Old Film|Typew", "Typewriter"), (r"Pocket Console|Home Computer|Dither|Pixel", "Arcade"), (r"Blush|Dream|Soft|Wedding", "Thin and Wide"),
]
BACKDROP_FOR = {"Chrome Y2K": "bubblesY2K", "Cinematic": "smokeBackdrop", "Neon Sign": "smokeBackdrop", "Retro Sunset": "synthHorizon", "Arcade": "starfield", "Typewriter": "paperTexture",
                "Paper Label": "paperTexture", "Glitch Title": "tvStatic", "Thin and Wide": "silk", "News Banner": "network"}
LOW = {"Big Headline", "Clean Title", "Cinematic", "Thin and Wide", "Chrome Y2K", "Neon Sign", "Glitch Title", "Typewriter", "Arcade", "Boxed Title", "Paper Label", "Line Reveal", "Outline Stack"}
PACES = {"slow": 8, "quick": 2, "every": 1}


class Maker:
    """Turns a plan into commands."""

    def __init__(self, plan, out):
        self.plan, self.out = plan, out
        self.notes, self.files, self.shown = [], [], 0

    def start(self):
        """The project with its media. Asks for their sizes and lengths on the way."""
        plan, clips = self.plan, self.plan.get("clips") or []
        self.label = self.name()
        shape = plan.get("shape") or (clips[0]["path"] if clips and plan["kind"] == "scene" else None)
        ops = [{"op": "create_project", "name": self.label, "format": shape or "landscape"}]
        paths = [c["path"] for c in clips] + ([plan["music"]["path"]] if plan.get("music") else [])
        if paths:
            ops.append({"op": "import_media", "files": paths, "describe": False})
        return ops

    def name(self):
        """What the video is called, in the chat and as a file."""
        plan, clips = self.plan, self.plan.get("clips") or []
        title = " ".join((plan.get("title") or {}).get("lines") or [])
        own = {"montage": plan.get("topic") or "Montage", "project": plan.get("project")}.get(plan["kind"]) or (clips[0]["name"] if clips else (plan.get("backdrop") or {}).get("name", ""))
        look = (plan["looks"] or plan["motions"] or [{"name": ""}])[0]["name"].split(" + ")[0]
        text = title[:40] or " ".join(t for t in (own, look) if t) or "Clip"
        return re.sub(r"\s+", " ", re.sub(r"[^\w\s'&!-]", " ", text)).strip()[:60] or "Clip"

    def file(self, ending):
        base = re.sub(r"[^\w-]+", "-", unicodedata.normalize("NFC", self.label.lower())).strip("-_") or "clip"
        n = 1
        while os.path.exists(os.path.join(self.out, "%s%s.%s" % (base, "-%d" % n if n > 1 else "", ending))):
            n += 1
        path = os.path.join(self.out, "%s%s.%s" % (base, "-%d" % n if n > 1 else "", ending))
        return path

    # ---- the pieces

    def put(self, parts, clip):
        ops = [dict(o, clip=clip) for p in parts for o in p["ops"]]
        titled = self.plan["kind"] == "scene" and self.plan.get("title") and (self.plan["title"].get("where") or "bottom") != "center"
        if any(o.get("stack") in ("Matinee", "Neon Noir") for o in ops) and (titled or self.width * 2 < self.height * 3):
            # The bars of the cinema would hide the title, or leave little of a picture that isn't wide.
            ops.append({"op": "remove_effect", "clip": clip, "effect": "cinemaBars"})
        return ops

    def build(self, info):
        """The commands that build the video in its project; `info` is what is known about the files."""
        plan, kind = self.plan, self.plan["kind"]
        self.width, self.height = self.frame(info)
        ops = [{"op": "update_project", "width": self.width, "height": self.height}] if (self.width, self.height) != (info["width"], info["height"]) else []
        ops += {"scene": self.scene, "montage": self.montage, "title": self.backdrop, "project": self.project}[kind](info)
        start, end = plan.get("gap") or (0, 0)
        if start < 0.1 and end > self.length - 0.1:
            raise JobError("It is only %s seconds long, so nothing would be left of it." % short(self.length), 2)
        if start < self.length - 0.2 and end > start:
            ops.append({"op": "delete_range", "from": start, "to": min(end, self.length)})
            self.length -= min(end, self.length) - start
        elif end:
            self.notes.append("It is only %s seconds long, so there was nothing to cut out at %s seconds." % (short(self.length), short(start)))
        # What a screen or a tape does to the picture it does to the title, too. Other looks leave the title clean: paint is on the picture
        # itself, colors are on all that lies under the title.
        screens = [p for p in plan["looks"] if p["screen"] or kind in ("title", "project")]
        rest = [p for p in plan["looks"] if p not in screens and p["kind"] != "turn"]
        colors = [p for p in rest if kind == "montage" or plan["overlays"] and p["category"] in ("color", "look", "grade")]
        ops += self.put([p for p in rest if p not in colors], "$main.clip")
        times = min(plan.get("repeat") or 1, int(LONGEST / max(0.1, self.length))) if kind in ("scene", "montage") else 1
        if times > 1:
            ops.append({"op": "duplicate", "clip": "main lane", "count": times - 1})
            self.length *= times
        for p in plan["overlays"]:
            ops += [dict(o, at=0, duration=self.length, how="connect") for o in p["ops"]]
        ops += self.over(colors, "grade") + self.title() + self.over(screens, "screen")
        if kind != "montage":
            ops += self.music(info)
        return ops + [{"op": "add_transition", "at": 0 if x == "start" else "end", "duration": round(min(1.0, self.length / 4), 2)} for x in plan.get("fades") or []]

    def frame(self, info):
        """The size of the frame. A picture comes back as large as it was, up to what screens show. One that is turned lies on its side."""
        w, h = info["width"], info["height"]
        if self.plan["kind"] == "scene" and not self.plan.get("shape"):
            wide, high = info["media"][0]["width"], info["media"][0]["height"]
            if self.is_picture and max(wide, high) > max(w, h):
                k = min(1, 2560 / max(wide, high))
                w, h = max(64, round(wide * k / 2) * 2), max(64, round(high * k / 2) * 2)
            if (self.plan.get("turn") or 0) % 180:
                w, h = h, w
        return w, h

    def over(self, parts, name):
        """Looks on everything that is there so far."""
        if not parts:
            return []
        return [{"op": "add_adjustment", "at": 0, "duration": self.length, "as": name}] + self.put(parts, "$%s.clip" % name)

    def played(self, name, whole):
        """Where something of so many seconds starts and ends, and how fast it plays. It sets how long the video is."""
        plan, (a, b) = self.plan, self.plan.get("part") or (0, None)
        a, b = max(0.0, whole + a) if a < 0 else a, whole if b is None else whole + b if b < 0 else b
        if a < whole and b - a < 0.05:
            raise JobError("“%s” is only %s seconds long, so nothing would be left of it." % (name, short(whole)), 2)
        if a >= whole:
            raise JobError("“%s” is only %s seconds long, so there is nothing at %s seconds. Name a part inside it." % (name, short(whole), short(a)), 2)
        if b > whole + 0.1:
            self.notes.append("It ends at %s seconds, so this does, too." % short(whole))
        b, speed, most = min(b, whole), plan.get("speed") or 1, plan.get("seconds") or LONGEST
        self.length = (b - a) / speed
        if self.length > most:
            if not plan.get("seconds"):
                self.notes.append("It is the first %d seconds; name a part, like “from 3:00 to 5:00”, for another." % LONGEST)
            elif not plan.get("part"):
                self.notes.append("It is the beginning; for another part say, for example, “from %d:%02d on”." % divmod(whole / 2, 60))
            b, self.length = a + most * speed, most
        elif most > self.length + 0.5 and plan.get("seconds"):
            self.notes.append("There are no more than %s seconds of it." % short(self.length))
        return round(a, 3), round(b, 3), speed

    def way(self):
        return ([{"op": "reverse", "clip": "$main.clip", "on": True}] if self.plan.get("reverse") else []) + ([{"op": "speed_ramp", "clip": "$main.clip", "style": "hero"}] if self.plan.get("ramp") else [])

    def scene(self, info):
        """One picture or clip."""
        plan, m = self.plan, info["media"][0]
        op = {"op": "add_clip", "media": m["id"], "fit": "fit" if plan.get("whole") else "fill", "as": "main"}
        ops, moves = [op], plan["motions"]
        if m["kind"] == "image":
            self.length = plan.get("seconds") or (6.0 if plan.get("title") else 5.0)
            op["duration"] = self.length
            if not moves and not plan.get("still") and not self.is_picture and not any(p["name"].startswith("Animated") for p in plan["looks"]):
                moves = [{"ops": [{"op": "apply_motion", "motion": "Slow Push In"}], "name": "Slow Push In", "assumed": True}]
                self.notes.append("I let it slowly push in; name another movement to change that.")
        else:
            start, end, speed = self.played(plan["clips"][0]["name"], m["duration"])
            op.update({"in": start, "out": end, "speed": speed})
            if plan.get("mute"):
                op["volume"] = 0
            elif plan.get("music") and m["sound"]:
                op["volume"] = 60
            ops += self.way()
        ops += self.put([p for p in plan["looks"] if p["kind"] == "turn"], "$main.clip")
        wide, high, turn = m["width"], max(1, m["height"]), plan.get("turn")
        if turn:
            ops.append({"op": "set", "clip": "$main.clip", "set": {"rotation": turn}})
        if turn and turn % 180:
            # chimeraedit sizes it for the frame as it was before it was turned.
            choose = min if plan.get("whole") else max
            now = choose(self.width / wide, self.height / high)
            ops[-1]["set"]["scale"] = round(100 * choose(self.width / high / now, self.height / wide / now), 2)
            wide, high = high, wide
        own, frame = wide / high, self.width / self.height
        if abs(own / frame - 1) > 0.03:
            if plan.get("whole") and not turn:
                ops.append({"op": "fit_media", "clip": "$main.clip", "style": "blur"})
            else:
                # What the eye goes to stays in the frame.
                ops.append({"op": "fit_media", "clip": "$main.clip", "style": "crop"})
                if abs(own / frame - 1) > 0.25:
                    self.notes.append("It is cropped to fill the frame; say “the whole picture” to see all of it.")
        return ops + self.put(moves, "$main.clip")

    def montage(self, info):
        plan = self.plan
        clips = [m for m in info["media"] if m["kind"] != "audio"]
        songs = [m for m in info["media"] if m["kind"] == "audio"]
        if is_joined(plan):
            return self.joined(clips)
        op = {"op": "cut_to_beat", "media": [m["id"] for m in (clips[::-1] if plan.get("reverse") else clips)], "as": "main"}
        self.length = plan.get("seconds") or (plan["each"] * len(clips) if plan.get("each") else None) or min(30.0, max(6.0, 2.5 * len(clips)))
        self.length = min(self.length, LONGEST)
        if songs:
            op["music"] = songs[0]["id"]
            if songs[0]["duration"] < self.length:
                self.length = songs[0]["duration"]
                self.notes.append("It is as long as the song.")
        op["duration"] = round(self.length, 2)
        if plan.get("each"):
            op["beats"] = max(1, min(32, round(plan["each"] * 2)))      # (without a song a beat is half a second)
        elif plan.get("pace") in PACES:
            op["beats"] = PACES[plan["pace"]]
        if plan["motions"]:
            op["motion"] = plan["motions"][0]["name"]
        if plan.get("speed"):
            op["speed"] = plan["speed"]
        if plan.get("transition"):
            op["transition"] = plan["transition"]
        if plan.get("mute") is False:
            op["keep_sound"] = True
        op["fit"] = "blur" if plan.get("whole") else "crop"
        if not plan.get("whole") and any(abs(m["width"] / max(1, m["height"]) / (self.width / self.height) - 1) > 0.5 for m in clips):
            self.notes.append("They are cropped to fill the frame; say “the whole picture” to see all of them.")
        return [op] + ([{"op": "reverse", "clip": "main lane", "on": True}] if plan.get("reverse") and any(m["kind"] == "video" for m in clips) else [])

    def joined(self, clips):
        """All of the clips, one after the other."""
        plan, ops, self.length = self.plan, [], 0.0
        for n, m in enumerate(clips[::-1] if plan.get("reverse") else clips):
            left = LONGEST - self.length
            if left < 0.2:
                self.notes.append("It ends after %d minutes, with %d of the %d clips." % (LONGEST / 60, n, len(clips)))
                break
            long = min(left, max(0.1, m["duration"] / (plan.get("speed") or 1)) if m["kind"] == "video" else plan.get("each") or 3.0)
            me = "$c%d.clip" % n
            ops.append({"op": "add_clip", "media": m["id"], "fit": "fit" if plan.get("whole") else "fill", "duration": round(long, 3), "as": me[1:-5], **({"speed": plan["speed"]} if plan.get("speed") and m["kind"] == "video" else {}), **({"volume": 0} if plan.get("mute") else {})})
            if abs(m["width"] / max(1, m["height"]) / (self.width / self.height) - 1) > 0.03:
                ops.append({"op": "fit_media", "clip": me, "style": "blur" if plan.get("whole") else "crop"})
            if plan.get("reverse") and m["kind"] == "video":
                ops.append({"op": "reverse", "clip": me, "on": True})
            self.length += long
        if plan.get("transition"):
            ops.append({"op": "add_transition", "transition": plan["transition"], "clip": "all"})
        return ops

    def backdrop(self, info):
        """What stands behind a title that has no picture."""
        plan = self.plan
        self.length = plan.get("seconds") or (6.0 if plan.get("title") else 8.0)
        b = plan.get("backdrop") or {"generator": BACKDROP_FOR.get(self.design(), "meshGradient")}
        layers = [b["on"]] if b.get("on") else []
        layers.append(b.get("color") or b["generator"] + ("/" + b["preset"] if b.get("preset") else ""))
        ops = []
        for x in layers:
            name, _, preset = x.partition("/")
            what = {"op": "add_solid", "color": x} if x == b.get("color") or x[0] == "#" else {"op": "add_generator", "generator": name, **({"preset": preset} if preset else {})}
            ops.append({**what, "duration": self.length, **({"at": 0, "how": "connect"} if ops else {"as": "main"})})
        return ops

    def project(self, info):
        """One of the person's own projects, in our home folder. For a part of it, another speed or a movement it becomes one clip."""
        plan, start, end, speed = self.plan, *self.played(self.plan["project"], info["duration"])
        ops = [{"op": "trim", "clip": "$main.clip", "in": start, "out": end}] if end - start < info["duration"] - 0.05 else []
        if speed != 1 or plan.get("mute"):
            ops.append({"op": "set", "clip": "$main.clip", "set": {"speed": speed, "volume": 0 if plan.get("mute") else 100}})
        ops += self.way() + self.put(plan["motions"], "$main.clip")
        return [{"op": "group", "clip": "all", "name": self.label, "as": "main"}] + ops if ops else []

    def design(self):
        """The title's design: the one asked for, or one that suits the rest."""
        t = self.plan.get("title")
        if not t:
            return None
        if t.get("design") or t.get("made"):
            return t.get("design") or t["made"]
        text = " ".join([p["name"] for p in self.plan["looks"]] + [str((self.plan.get("backdrop") or {}).get(k) or "") for k in ("generator", "name")])
        fits = next((d for pattern, d in DESIGN_FOR if re.search(pattern, text, re.I)), None)
        if (self.plan.get("backdrop") or {}).get("generator") in BACKDROP_FOR.values() and not fits:
            fits = next(d for d, g in BACKDROP_FOR.items() if g == self.plan["backdrop"]["generator"])
        long = max(len(x) for x in t["lines"])
        if long > 40 or fits in ("Neon Sign", "Chrome Y2K", "Glitch Title", "Retro Sunset", "Arcade") and long > 22:
            fits = "Clean Title"
        # (On a picture three words and more would be a tower that hides it.)
        alone = self.plan["kind"] == "title"
        big = len(t["lines"]) == 1 and (long <= 26 if alone else long <= 16 and len(re.findall(r"\w+", t["lines"][0])) < 3)
        # (The fine letters of a film need a quiet ground.)
        return fits or ("Big Headline" if big else "Cinematic" if alone and not self.plan.get("backdrop") else "Clean Title")

    def title(self):
        t = self.plan.get("title")
        if not t:
            return []
        when, total = t.get("when") or ("all" if self.length <= 8 else "start"), self.length
        if when == "end":
            long = min(4.0, total * 0.6)
            at = total - long
        elif when == "start":
            at, long = min(0.4, total * 0.05), min(5.0, total * 0.8)
        else:
            at = min(0.3, total * 0.05)
            long = total - at
        # (A change of something else later leaves the letters as they are.)
        t["made"] = self.design()
        op = {"op": "add_title", "title": t["made"], "texts": t["lines"], "at": round(at, 2), "duration": round(long, 2)}
        if t.get("where"):
            op["position"] = t["where"]
        elif self.plan["kind"] == "scene" and op["title"] in LOW:
            # What a picture is about is in its middle.
            op["position"] = "bottom"
        if t.get("color"):
            op["color"] = t["color"]
        scale = t.get("scale") or 1
        if re.search("left|right", t.get("where") or ""):
            scale *= 0.6
        elif self.plan["kind"] == "title" and t["made"] in ("Cinematic", "Clean Title"):
            # Quiet designs that have the frame to themselves may be larger, to be read in a small player.
            scale *= min(1.4, max(1, 16 / len(t["lines"][0])))
        if scale != 1:
            op["scale"] = round(100 * scale)
        self.titled = at + long * 0.55
        if t.get("split") and len(t["lines"]) == 2:
            return [{**op, "texts": [t["lines"][0]], "position": "top"}, {**op, "texts": [t["lines"][1]], "position": "bottom"}]
        return [op]

    def music(self, info):
        if not self.plan.get("music"):
            return []
        song = next(m for m in info["media"] if m["kind"] == "audio")
        others = self.plan["kind"] == "scene" and info["media"][0].get("sound") and not self.plan.get("mute")
        long = min(self.length, song["duration"])
        return [{"op": "add_clip", "media": song["id"], "lane": -1, "at": 0, "duration": round(long, 2), "volume": round(min(200, (55 if others else 100) * self.plan["music"].get("loud", 1))), "fadeOut": min(1.5, long / 4)}]

    # ---- what comes out

    @property
    def is_picture(self):
        return self.plan.get("output") == "picture"

    def exports(self):
        plan, ops = self.plan, []
        still = plan.get("output") in ("picture", "both")
        if still:
            moments = [p["moment"] for p in plan["looks"]] + ([self.titled] if plan.get("title") else [])
            clear = any("cutout" in str(p["ops"]) for p in plan["looks"]) and not plan["overlays"]
            path = self.file("png")
            ops.append({"op": "render_frame", "at": round(min(self.length * 0.95, max(moments or [self.length / 2])), 2), "file": path, "width": 320, **({"transparent": True} if clear else {})})
            self.files.append(path)
        if plan.get("output") == "gif":
            path = self.file("gif")
            long, wide = min(self.length, 8.0), 480 if self.length <= 4 else 400
            if self.length > 8:
                self.notes.append("A GIF gets large fast, so it has the first 8 seconds.")
            k = wide / max(self.width, self.height)
            ops.append({"op": "export_video", "file": path, "format": "gif", "size": "%dx%d" % (round(self.width * k), round(self.height * k)), "fps": 15 if long <= 4 else 12, "to": long, "quality": "good"})
            self.files.append(path)
        elif plan.get("output") != "picture":
            path = self.file("mp4")
            op = {"op": "export_video", "file": path, "max_mb": round(min(FILE_MB, plan.get("mb") or FILE_MB) * 0.98, 2), "quality": "good", "to": round(self.length, 3)}
            if plan.get("size"):
                op["size"] = plan["size"]
            ops.append(op)
            self.files.append(path)
        return ops


def find_project(name):
    """One of the person's own projects, by its name: (its id, its data)."""
    want = "".join(words_of(name))
    found = []
    for path in glob.glob(os.path.join(PROJECTS, "*.json")):
        try:
            if os.path.getsize(path) > 100000000:
                continue
            with open(path, encoding="utf-8") as f:
                j = json.load(f)
            key = "".join(words_of(j.get("name", "")))
        except (OSError, ValueError, AttributeError):
            continue
        fit = 3 if key == want else 2 if want and want in key else difflib.SequenceMatcher(None, want, key).ratio() if want else 0
        found.append((fit, os.path.getmtime(path), path, j))
    if not found:
        raise JobError("There are no chimeraEDIT projects on this Mac yet.", 2)
    best = max(found, key=lambda x: x[:2])
    if best[0] < 0.75:
        raise JobError("There is no chimeraEDIT project called “%s”. Write its name as it stands in chimeraEDIT's list of projects." % name[:60], 2)
    return best[2], best[3]


def prune(cache, history):
    """Keeps the cache small: what no plan of the last ones uses goes, and when it is still too large, everything old."""
    used = {c["path"] for e in history.entries for c in e["plan"].get("clips") or []}
    projects = os.path.join(cache, "home", "Projects")
    kept = [os.path.basename(p)[:-5] for p in sorted(glob.glob(os.path.join(projects, "*.json")), key=os.path.getmtime)[-4:]]
    for name in os.listdir(projects) if os.path.isdir(projects) else []:
        if os.path.splitext(name)[0] not in kept:
            path = os.path.join(projects, name)
            shutil.rmtree(path, ignore_errors=True) if os.path.isdir(path) else os.remove(path)
    for path in glob.glob(os.path.join(cache, "pictures", "*", "*")):
        if path not in used and time.time() - os.path.getmtime(path) > 3600:
            os.remove(path)
            if not os.listdir(os.path.dirname(path)):
                os.rmdir(os.path.dirname(path))
    files = []
    for folder, _, names in os.walk(cache):
        for n in names:
            try:
                s = os.lstat(os.path.join(folder, n))
                files.append((s.st_mtime, s.st_size, os.path.join(folder, n)))
            except OSError:
                pass
    total = sum(f[1] for f in files)
    for when, size, path in sorted(files):
        if total <= KEPT_BYTES:
            break
        if os.path.basename(path) not in ("history.json", "lock"):
            os.remove(path)
            total -= size


# ------------------------------------------------------------------------------------------------------- one job

def lost_text(lost, folders=None):
    """Names that nothing answers to, and what to do. `folders`: there is no video without them, so it matters where they were looked for."""
    what = "clip" if any(w == "clip" for w, _ in lost) else "song"
    names, one = ["“%s”" % re.sub(r"(?i)^(?:an?|the|some)\s+", "", n)[:60] for w, n in lost if w == what][:4], sum(w == what for w, _ in lost) == 1
    text = "%s called %s" % ("no " + what if one else "no %ss" % what, listed(names, "or"))
    if folders is None:
        text = "I found " + text
    else:
        text = "There %s %s in %s" % ("is" if one else "are", text, listed([tilde(f) for f in folders]) or "any of the folders in media-folders.txt")
    return text + (". Write its name as the file is called, or add its folder" if one else ". Write their names as the files are called, or add their folder") + " to media-folders.txt in this Head's folder."


# Wishes that would otherwise be passed over in silence.
CANNOT = [
    (r"\b(?:sub\s?titles\b(?!\s*(?::|\"|“|that\b|saying\b))|(?:auto\w*\s+|with\s+|add\s+|and\s+)captions\b(?!\s*(?::|\"|“|that\b|saying\b))|transcri\w+)", "I can't write down what is said in it; chimeraEDIT does, with Captions."),
    (r"\b(?:voice\s?-?overs?|narrat\w+|(?:ai|robot|deep|female|male)\s+voice|read\s+(?:it\s+)?(?:out\s+loud|aloud))\b", "I have no voice for a narration."),
    (r"\b(?:my|our|a|the|your)\s+(?:\w+\s+)?(?:logo|watermark)\b(?!\s+(?:that\s+says|saying|animation|intro|reveal))", "I can't put a logo or a second picture on it; in chimeraEDIT you can."),
    (r"\b(?:split\s?-?\s?screen|side\s+by\s+side|picture[\s-]in[\s-]picture|collage|before\s+and\s+after|before/after)\b", "I can only show clips one after the other, not side by side; in chimeraEDIT you can."),
    (r"\b(?:extract|export|rip|save|get|give\s+me)\s+(?:only\s+|just\s+)?(?:the\s+|its\s+)?(?:audio|sound|music|mp3)\b(?=\s+(?:from|of|out|as)\b|\s*$)", "I make videos and pictures, no sound files; chimeraEDIT exports the sound alone."),
    (r"\bmake\s+(?!(?:[\w'-]+\s+){1,3}(?:clips?|videos?|text|titles?|words?|letters)\b)(?:[\w'-]+\s+){1,4}?(?:talk|speak|sing|dance|smile|laugh|wink|blink|wave|walk|bark)\b", "I can't make someone in a picture move by themselves; I move the whole picture, and put looks, effects and titles on it."),
    (r"\b(?:stabili[sz]\w*|steady|less\s+shaky|(?:remove|fix)\s+(?:the\s+)?shak\w+)\b", "I can't steady a shaky clip."),
    (r"\b(?:remove|erase|replace|swap|blur|hide|change)\s+(?:the\s+|my\s+|his\s+|her\s+|their\s+)?(?:\w+(?:'s)?\s+)?(?:faces?|person|people|man|woman|guys?|girl|boy|car|sky|clothes|shirt|hair|number\s+plates?|licen[cs]e\s+plates?)\b", "I can't change single people or things in it."),
]

HELP = "Attach a picture and say what should happen with it (“make this a 6 second vertical clip with a slow push in”), name a clip or folder of yours (“a 20 second montage of my beach clips”), or ask for a title (“an intro that says CHIMERA in chrome letters”)."


def make_plan(req, picture, library, history, ask):
    """The plan for a message, and the entry it changes. `ask` sends questions to chimeraedit."""
    base = history.of_file(picture["digest"]) if picture else history.newest()
    same = not base and picture and req.has(r"\b(?:the\s+)?same\b|\blikewise\b|\bthis\s+one\s+too\b") and history.newest()
    text = req.left
    new = not picture and re.search(NEW, text)
    about = base and not new and (picture or points_back(text) or base["plan"]["kind"] == "title" and re.match(r"(?i)\W*(?:on|over|with|in\s+front\s+of|against)\b", text))
    if same or about:
        plan = json.loads(json.dumps((same or base)["plan"]))
        wish = read_wish(req, library, picture if same else None, plan)
        # A clip or project of its own makes it something new, even when it says “it”.
        if same or not wish.get("project") and not (wish.get("clips") and (wish.get("many") or not re.search(r"(?i)^\W*(?:now|and|also|use|with)\b|\binstead\b", text))):
            return changed(plan, same or base, wish, picture if same else None, library, history, ask)
        req.left = text
    wish = read_wish(req, library, picture)
    plan = scene_plan(wish, picture)
    understand(wish, ask(look_ups(wish)))
    if not plan and wish.get("cannot"):
        raise JobError(wish["cannot"], 2)
    missing = None
    if not plan and (new or not base or re.search(r"(?i)\b(?:video|clip|loop|background|animation|wallpaper)\b", text)):
        try:
            plan = nothing(req, wish, library, ask)
        except JobError as e:
            missing = e
            if not base:
                raise
    if not plan:
        if wish.get("lost"):
            raise JobError(lost_text(wish["lost"], library.folders), 2)
        # “add snow”, “vertical”, “I want a square video”: there is nothing it could be about but the last video.
        req.left = text
        plan = json.loads(json.dumps(base["plan"]))
        try:
            return changed(plan, base, read_wish(req, library, None, plan), None, library, history, ask)
        except JobError as e:
            raise missing if new and missing else e
    elif plan["kind"] == "title" and not wish.get("backdrop"):
        falls = next((p for p in wish["parts"] if p["kind"] == "overlay" and len(p["ops"]) == 1 and not p.get("guess")), None)
        if falls:
            wish["backdrop"] = standing_on(falls)
            wish["parts"].remove(falls)
        else:
            themed(req, wish, ask)
    unread_title(wish)
    if wish.get("lost") and plan["kind"] == "montage" and not wish.get("clips"):
        raise JobError(lost_text(wish["lost"], library.folders), 2)
    apply_wish(plan, wish, False)
    if wish.get("cannot") and (plan["kind"] == "scene" or plan["kind"] == "montage" and not re.search(r"(?i)\b(?:%s|videos?|clips?|photos|pictures)\b" % MONTAGE, req.text)) and not any(plan.get(k) for k in SETTINGS + ("looks", "motions", "overlays", "title", "seconds", "speed", "music")):
        # Nothing else was wanted: a copy of the clip would be no answer.
        raise JobError(wish["cannot"], 2)
    if wish.get("any_music") and not plan.get("music"):
        songs = [i for i in library.newest(i for i in library.items if i.kind == "audio") if i.size > 300000]
        if songs:
            plan["music"], wish["took"] = {"path": songs[0].path, "name": songs[0].name}, songs[0].name
        else:
            wish["silent"] = True
    return plan, None, wish


def changed(plan, base, wish, picture, library, history, ask):
    """The plan of an earlier video, changed. `picture`: the same once more with another picture."""
    if wish.get("undo"):
        base = history.before(base)
        if not base:
            raise JobError("There is no earlier version to go back to. Say what should be different instead.", 2)
        plan = json.loads(json.dumps(base["plan"]))
        wish.pop("order", None)
    understand(wish, ask(look_ups(wish)))
    unread_title(wish)
    if picture:
        plan["clips"], plan["kind"] = [picture], "scene"
    moved = apply_wish(plan, wish, True)
    if wish.get("undo") and not moved:
        # It stands where the earlier one stood, so that the next undo goes further back.
        base = {**base, "id": base.get("parent")}
    elif not moved and not picture:
        if wish.get("lost"):
            raise JobError(lost_text(wish["lost"], library.folders), 2)
        change = wish.get("change", [])
        if wish.get("cannot"):
            raise JobError(wish["cannot"], 2)
        if not plan.get("title") and not wish["parts"] and (any(c.startswith("title") for c in change) or any(k == "design" or k.startswith("title_") for k in wish)):
            raise JobError("There is no title in the last video yet. Say what to write, like “write SALE on it”.", 2)
        if not plan.get("music") and ("louder" in change or "quieter" in change):
            raise JobError("There is no music in the last video yet. Name a song of yours, like “with my song under it”.", 2)
        if wish.get("no_ground") and not wish["parts"]:
            raise JobError("I can only change the background of a title, not what is behind a picture or in a clip.", 2)
        if not wish["parts"] and not any(k in SETTINGS + ("title", "design", "seconds", "speed", "music", "clips") or k.startswith("title_") for k in wish):
            raise JobError("I couldn't tell what to change about the last video. Say it like “make it faster”, “now in black and white”, “add snow”, “put the title at the end” or “make it vertical”.", 2)
        wish["same"] = True
    return plan, base, wish


def themed(req, wish, ask):
    """A background that the words name without saying so: “a halloween intro”, “northern lights with the title ALASKA”, “a video of falling leaves”."""
    words = words_of(req.left + " " + " ".join(n for _, n in wish.get("lost", [])))
    sure = [p for p in wish["parts"] if p["kind"] != "overlay" and not p.get("guess")]
    used = {w for p in sure for w in words_of(p["words"])} | {"background", "backdrop", "animated", "animation", "moving"}
    own = [w for w, after in zip(words, words[1:] + [""]) if (w not in FILLER or w == "new" and after == "year") and w not in used and len(w) > 2]
    found = ask([{"op": "list_effects", "kind": "generators", "query": " ".join(own)}])[0] if own else {}
    # (Many words fit many things a little. Those for music show nothing without it.)
    if not found.get("results") or found["fits"][0] < max(8, 4 * len(own)) or found["results"][0].startswith("audio"):
        return False
    wish["backdrop"] = b = background(found)
    def twice(p):
        """What the background shows already isn't put over it as well."""
        said = set(words_of(p["words"]))
        return p.get("guess") and said <= set(own) or (p["ops"][0]["generator"] == b["generator"] if p["kind"] == "overlay" else said & set(words_of(b["name"])))
    wish["parts"] = [p for p in wish["parts"] if not twice(p)]
    wish.pop("lost", None)
    return True


LETTERED = r"\b(?:intro|outro|title|text|logo|opener|card|invitation|invite|greeting|announcement|poster|flyer)\b"     # nothing without words


def nothing(req, wish, library, ask):
    """What to do when no picture, clip or title is there: a moving background, if the words name one, else say what is missing."""
    if req.has(r"\b(?:videos?|clip|loop\w*|background|backdrop|animat\w+|wallpaper|make|create|show|give)\b") and not re.search(MISSING, req.text) and themed(req, wish, ask):
        wish["wordless"] = req.has(LETTERED)
        return {"kind": "title", "looks": [], "motions": [], "overlays": []}
    if wish.get("lost"):
        raise JobError(lost_text(wish["lost"], library.folders), 2)
    wish["title"] = suggested_title(req) if not re.search(MISSING, req.text) else None
    if wish["title"]:
        return {"kind": "title", "looks": [], "motions": [], "overlays": []}
    if req.has(LETTERED):
        raise JobError("What should it say? Write the words, like “an intro that says CHIMERA in chrome letters over something 2000s”.", 2)
    raise JobError("There is no picture, clip or earlier video to work with. " + HELP, 2)


def output_of(plan, req, wish):
    """Whether a picture or a video comes back, when nobody has said it outright."""
    if "output" in wish or plan.get("output") in ("video", "gif"):
        return plan["output"]
    text = wish["words"]
    for p in wish.get("parts", []):
        text = re.sub(r"(?i)\b%s\b" % re.escape(p["words"]).replace(r"\ ", r"\W+"), " ", text)
    if plan["kind"] != "scene" or plan["clips"][0]["kind"] == "video":
        return "video"
    motion = plan["motions"] or "seconds" in wish or plan.get("music") or plan.get("seconds") or plan.get("title_when") or (plan.get("title") or {}).get("when")
    if motion or re.search(r"(?i)\b(?:videos?|clips?|animat\w*|mp4|loop\w*|moving|move|alive|to\s+life|reel|montage|slideshow|intro|outro|motion)\b|\ban?\s+(?:[\w-]+\s+){0,3}edit\b", text):
        return "video"
    if any(p["moves"] for p in plan["looks"] + plan["overlays"]):
        return "both"
    if not (plan["looks"] or plan["overlays"] or plan.get("title") or any(k in plan for k in SETTINGS + ("still",))):
        # The words don't say what to do with the picture (or there are none): it comes to life.
        wish["vague"] = True
        return "video"
    return "picture"


def is_joined(plan):
    """Clips that were to be put together are shown in full, unless a length, a song or quick cuts were wished for."""
    return plan.get("join") and not (plan.get("music") or plan.get("seconds") or plan.get("pace"))


def summary_of(plan, maker, wish):
    """One or two sentences: what it is, and what was assumed."""
    kind, clips, title, speed = plan["kind"], plan.get("clips") or [], plan.get("title"), plan.get("speed") or 1
    shape = {"vertical": "vertical ", "square": "square ", "landscape": "landscape ", "portrait": "4:5 "}.get(plan.get("shape") or "", "")
    long, pace = short(maker.length), {1: "", 0.5: " at half speed", 0.25: " at a quarter of the speed", 2: " at twice the speed"}.get(speed, " at %g times the speed" % round(speed, 2))
    a = "%s %s-second %s" % ("an" if re.match(r"8|11$|18$", long) else "a", long, shape)
    if kind == "montage":
        some = "%d of the " % maker.shown if maker.shown and maker.shown < len(clips) else ""
        text = "%s%s of %s%s" % (a, "video" if is_joined(plan) else "montage", "“%s”" % clips[0]["name"] if len(clips) == 1 else "%s%d %s" % (some, len(clips), "clips" if any(c["kind"] == "video" for c in clips) else "photos"), " from “%s”" % plan["topic"] if plan.get("topic") else "")
        text += pace + (", backwards" if plan.get("reverse") else "") + (", cut to “%s”" % plan["music"]["name"] if plan.get("music") else "")
    elif kind == "title":
        text = a + ("title" if title else "video")
    else:
        text = "your picture" if clips and clips[0].get("attached") else "“%s”" % (clips[0]["name"] if clips else plan["project"])
        if kind == "project":
            text = "your project " + text
        if plan.get("part"):
            x, y = plan["part"]
            text = "the last %s seconds of %s" % (short(-x), text) if x < 0 else "%s without its last %s seconds" % (text, short(-y)) if y and y < 0 else "%s from %d:%02d%s" % (text, x // 60, x % 60, " to %d:%02d" % (y // 60, y % 60) if y else " on")
        if plan["output"] != "picture":
            text += " as %s%s" % (a, "GIF" if plan["output"] == "gif" else "video")
        text += pace + (", backwards" if plan.get("reverse") else "")
    changed_by = lambda *names: next((", " + c.split()[-1] for c in wish.get("change", []) if c in names), "")
    how = [p["name"] for p in plan["looks"] + plan["overlays"] + plan["motions"]] + (["turned by %d°" % abs(plan["turn"])] if plan.get("turn") else [])
    if plan.get("gap"):
        how.append("without what was from %s to %s seconds" % tuple(short(x) for x in plan["gap"]))
    if kind == "montage" and plan.get("pace") in ("quick", "slow", "every"):
        how.append({"quick": "quick cuts", "slow": "slow cuts", "every": "a cut on every beat"}[plan["pace"]])
    if kind == "montage" and plan.get("transition") and len(clips) > 1:
        how.append("%s between the clips" % re.sub(r"(?<=[a-z])(?=[A-Z])", " ", plan["transition"]).lower())
    if (plan.get("repeat") or 1) > 1:
        how.append("%d times in a row" % plan["repeat"])
    how += [{"start": "fading in", "end": "fading out"}[x] for x in plan.get("fades") or []]
    if title:
        color = title["color"] + " " if title.get("color") else ""
        how.insert(0 if kind == "title" else len(how), "“%s” in %s%s%s%s" % (" / ".join(title["lines"]), color, maker.design(), changed_by("title bigger", "title smaller"), {"end": " at the end", "start": " at the start"}.get(title.get("when"), "")))
    if kind == "title" and plan.get("backdrop"):
        b = plan["backdrop"]
        how.append("on " + b["color"] if b.get("color") else ("“%s” behind it" if title else "“%s”") % b["name"])
    if plan.get("music") and kind != "montage":
        how.append("“%s” under it%s" % (plan["music"]["name"], changed_by("louder", "quieter")))
    if plan.get("mute"):
        how.append("no sound")
    if plan.get("mb"):
        how.append("under %g MB" % plan["mb"])
    # What was said about the version before isn't said again.
    said = [text[0].upper() + text[1:] + (": " + ", ".join(how) if how else "") + (", and a still of it." if plan["output"] == "both" else ".")] + [n for n in maker.notes if n not in plan.get("told", [])]
    plan["told"] = maker.notes
    if wish.get("same"):
        said.append("The last one was like that already.")
    if wish.get("vague") and not wish.get("cannot"):
        said.append("I couldn't tell what to do with it; say it like “VHS look”, “write SALE on it” or “vertical, 8 seconds, zoom out”.")
    if wish.get("picked") and kind == "montage":
        said.append("No clips were named, so I took the newest ones.")
    elif wish.get("clips") and wish.get("fits", 1) > wish["taken"]:
        said.append("%d files fit that name; I took the newest%s." % (wish["fits"], "" if wish["taken"] == 1 else " %d" % wish["taken"]))
    if wish.get("order") and len(clips) > 1:
        said.insert(1, "Now in this order: %s." % listed("“%s”" % c["name"] for c in clips[:6]) if len(clips) < 7 else "The clips have the new order.")
    if wish.get("cannot"):
        said.insert(1, wish["cannot"])
    if wish.get("wordless") and not title:
        said.append("You gave no words for it; say “write … on it”.")
    if wish.get("took"):
        said.append("No song was named, so I took your newest, “%s”." % wish["took"])
    if wish.get("silent"):
        said.append("I found no song, so there is no music.")
    if wish.get("lost"):
        said.append(lost_text(wish["lost"]))
    if wish.get("unknown"):
        said.append("I know no look like “%s”." % wish["unknown"][0])
    if wish.get("no_design"):
        said.append("I have no letters like “%s”." % wish["no_design"])
    if wish.get("no_backdrop"):
        said.append("I have no background like “%s”." % wish["no_backdrop"])
    return " ".join(said[:4])


def run(message, out):
    request = Request(mended(message.get("request")), mended(message.get("options")))
    if not tool_path():
        raise JobError("chimeraEDIT isn't on this computer: put chimeraEDIT.app into Applications.", 3)
    cache = os.environ.get("CHIMERA_CACHE") or os.path.join(out, ".cache")
    work = os.path.join(out, ".work")
    os.makedirs(cache, exist_ok=True)
    os.makedirs(work, exist_ok=True)
    note("request %r options %r" % (request.text, request.options))
    with open(os.path.join(cache, "lock"), "w") as lock:
        # Two at a time would share the cache and the graphics chip.
        waited = time.time()
        while True:
            try:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
                break
            except OSError:
                if time.time() - waited > 1500:
                    raise JobError("Another video is still being made. Try again in a while.", retryable=True)
                progress(0.01, "Waiting for the video before this one")
                time.sleep(3)
        try:
            return work_on(request, message.get("image"), out, cache, work)
        finally:
            shutil.rmtree(work, ignore_errors=True)


def work_on(request, attachment, out, cache, work):
    progress(0.02, "Reading what you want")
    tool, history, library = Tool(cache, work), History(cache), Library(media_folders())
    picture = save_picture(attachment, cache) if isinstance(attachment, dict) and (attachment.get("data_base64") or attachment.get("name")) else None
    tool.attached = picture and os.path.basename(picture["path"])
    ask = lambda ops: tool.run(ops, 0.04, 0.08, "Looking up looks and titles")["data"]["steps"]
    plan, base, wish = make_plan(request, picture, library, history, ask)
    for c in plan.get("clips") or []:
        if not os.path.isfile(c["path"]):
            raise JobError("“%s” isn't there any more. Attach it again or name another one." % (c["name"] or "The picture"), 2)
    if wish.get("clips") and plan["kind"] == "montage":
        plan["topic"] = topic(plan["clips"])
    plan["output"] = output_of(plan, request, wish)
    note("plan " + json.dumps(plan, ensure_ascii=False)[:4000])
    maker = Maker(plan, out)
    info = open_project(tool, maker, plan) if plan["kind"] == "project" else media_info(tool, maker, plan)
    ops = maker.build(info) + maker.exports()
    plan["length"] = maker.length
    answer = tool.run([dict(o, project=info["project"]) for o in ops], 0.12, 0.97, "Building the video" if plan["output"] != "picture" else "Making the picture")
    files = finish(maker, answer, out)
    # A short montage of many clips may not have room for all of them.
    maker.shown = next((s["files"] for s in answer["data"]["steps"] if isinstance(s, dict) and "shots" in s and "files" in s), 0)
    summary = summary_of(plan, maker, wish)
    history.add(plan, [hashlib.sha256(open(f, "rb").read()).hexdigest() for f in files], base["id"] if base else None)
    try:
        prune(cache, history)
    except OSError as e:
        # The video is made. (Another message may be tidying up at the same moment.)
        note("tidying up: %s" % e)
    progress(1.0, "Done")
    return {"ok": True, "summary": summary, "files": [{"path": os.path.basename(f)} for f in files]}


def topic(clips):
    """What the clips of a montage have in common: their folder, or the beginning of their names."""
    folders = {os.path.basename(os.path.dirname(c["path"])) for c in clips}
    if len(folders) == 1 and len(clips) > 1 and not {os.path.dirname(c["path"]) for c in clips} & set(media_folders()):
        return folders.pop()
    start = os.path.commonprefix([c["name"] for c in clips]).strip(" _-0123456789")
    return start if len(start) > 3 and len(clips) > 1 and any(w not in FILLER for w in words_of(start)) else ""


def media_info(tool, maker, plan):
    answer = tool.run(maker.start(), 0.09, 0.12, "Opening the files" if plan.get("clips") or plan.get("music") else "Starting")
    first, *rest = answer["data"]["steps"]
    media = rest[0]["items"] if rest else []
    clips = plan.get("clips") or []
    if plan.get("music") and not any(m["kind"] == "audio" for m in media):
        maker.notes.append("“%s” can't be read, so there is no music." % plan["music"]["name"])
        plan["music"] = None
    if plan["kind"] == "scene" and not (media and media[0]["kind"] != "audio"):
        raise JobError("“%s” can't be read: it is damaged, or there is no picture in it." % (clips[0]["name"] or "The picture"), 2)
    if plan["kind"] == "montage" and len([m for m in media if m["kind"] != "audio"]) < len(clips):
        # Some can't be read. The others make a montage, too.
        came, broken = [words_of(m["name"]) for m in media if m["kind"] != "audio"], []
        for c in clips:
            if came and came[0] == words_of(c["name"]):
                came.pop(0)
            else:
                broken.append(c)
        plan["clips"] = [c for c in clips if c not in broken]
        maker.notes.append("%s can't be read, so I left %s out." % (listed(["“%s”" % c["name"] for c in broken[:3]] + (["%d more" % (len(broken) - 3)] if len(broken) > 3 else [])), "it" if len(broken) == 1 else "them"))
    return {"project": first["project"], "width": first["width"], "height": first["height"], "media": media}


def open_project(tool, maker, plan):
    """Copies a project of the person's into our home folder. Its media stays where it is."""
    path, j = find_project(plan["project"])
    plan["project"] = str(j.get("name") or plan["project"])
    maker.label = maker.name()
    home = os.path.join(tool.home, "Projects")
    os.makedirs(home, exist_ok=True)
    name = os.path.basename(path)
    shutil.copyfile(path, os.path.join(home, name))
    if os.path.isdir(path[:-5] + ".assets"):
        shutil.copytree(path[:-5] + ".assets", os.path.join(home, name[:-5] + ".assets"), dirs_exist_ok=True)
    ops = [{"op": "read_project", "project": name[:-5]}]
    if plan.get("shape"):
        ops.insert(0, {"op": "update_project", "project": name[:-5], "format": plan["shape"]})
    if plan.get("music"):
        ops.insert(0, {"op": "import_media", "project": name[:-5], "files": [plan["music"]["path"]], "describe": False})
    steps = tool.run(ops, 0.09, 0.12, "Opening your project")["data"]["steps"]
    data = steps[-1]
    gone = data.get("missing") or []
    if gone:
        maker.notes.append("%s of it can't be read from here, so there is an empty place. Add the folder of %s to media-folders.txt in this Head's folder." % (listed(["“%s”" % n for n in gone[:3]] + (["%d more" % (len(gone) - 3)] if len(gone) > 3 else [])), "that file" if len(gone) == 1 else "these files"))
    if plan.get("shape"):
        try:
            tool.run([{"op": "fit_media", "project": name[:-5], "style": "blur" if plan.get("whole") else "crop"}], 0.12, 0.13, "Fitting your project into the new shape")
            maker.notes += [] if plan.get("whole") else ["The clips are cropped to fill the frame; say “the whole picture” to see all of them."]
        except JobError:
            pass     # (All of them fill it already.)
    return {"project": name[:-5], "width": data.get("width", 1920), "height": data.get("height", 1080), "duration": float(data.get("duration", 0)), "media": steps[0]["items"] if plan.get("music") else []}


def finish(maker, answer, out):
    """The files that go back, each and all together small enough."""
    files = []
    for path in maker.files:
        if not os.path.isfile(path):
            raise JobError("chimeraEDIT made no file. " + plain_error(str(answer.get("message", "")).splitlines()[-1]), 1)
        files.append(path)
    if any("bars above and below" in w or "isn't readable" in w for w in answer.get("warnings") or []):
        note("warnings that may matter: %s" % answer["warnings"])
    for i, path in enumerate(files):
        if path.endswith(".png") and os.path.getsize(path) > 12000000:
            # A photo as PNG is large for no gain; one with a clear background has to stay.
            small = path[:-4] + ".jpg"
            done = subprocess.run(["/usr/bin/sips", "-s", "format", "jpeg", "-s", "formatOptions", "92", path, "--out", small], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            if done.returncode == 0 and os.path.isfile(small):
                os.remove(path)
                files[i] = small
    if any(os.path.getsize(f) > FILE_MB * 1048576 for f in files) or sum(os.path.getsize(f) for f in files) > JOB_MB * 1048576:
        raise JobError("It got too large for a chat. Ask for a shorter one.", 1)
    return files


# --------------------------------------------------------------------------------------------------------- Chimera

def probe():
    """Whether this computer has what it takes, and which folders the sandbox has to let us read. What is missing goes to every
    computer in the network, so there is no home folder's name in it."""
    missing, tool = [], tool_path()
    if not tool:
        missing.append("chimeraEDIT isn't here: put chimeraEDIT.app into Applications")
    else:
        try:
            r = subprocess.run([tool, "help", "style"], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=40)
            if r.returncode or b"exact" not in r.stdout:
                missing.append("this chimeraEDIT is too old for the Head: install the newest version")
        except (OSError, subprocess.TimeoutExpired):
            missing.append("chimeraEDIT doesn't start")
    app = tool.split("/Contents/")[0] if tool and "/Contents/" in tool else tool and os.path.dirname(tool)
    read = []
    for p in [app, setting("RESOURCES"), PROJECTS] + media_folders():
        if p and os.path.isdir(p):
            read += [os.path.abspath(p), os.path.realpath(p)]
    return {"have": not missing, "caps": [] if missing else ["video-editing", "image-to-video", "montage", "titles", "picture-effects"], "missing": missing, "sandbox": {"read": list(dict.fromkeys(read))}}


def main():
    if sys.argv[1:2] == ["--probe"]:
        print(json.dumps(probe()))
        return 0
    out = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else os.environ.get("CHIMERA_OUT") or ".")

    def stop(*_):
        raise Stopped()
    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)
    code = 0
    try:
        try:
            message = json.load(sys.stdin)
            if not isinstance(message, dict):
                raise ValueError("no object")
        except ValueError as e:
            raise JobError("The request couldn't be read: %s" % e, 2)
        result = run(message, out)
    except Stopped:
        result, code = {"ok": False, "error": "Stopped.", "retryable": False}, 1
    except JobError as e:
        result, code = {"ok": False, "error": str(e), "retryable": e.retryable}, e.code
    except Exception as e:
        import traceback
        note(traceback.format_exc())
        result, code = {"ok": False, "error": "Something went wrong that shouldn't have (%s: %s). last-job.log in this Head's cache says more." % (type(e).__name__, str(e)[:200]), "retryable": False}, 1
    note("result " + json.dumps(result, ensure_ascii=False))
    cache = os.environ.get("CHIMERA_CACHE")
    if cache and os.path.isdir(cache):
        try:
            with open(os.path.join(cache, "last-job.log"), "w", encoding="utf-8") as f:
                f.write("\n".join(LOG) + "\n")
        except OSError:
            pass
    print(json.dumps(result, ensure_ascii=False))
    return code


if __name__ == "__main__":
    sys.exit(main())
