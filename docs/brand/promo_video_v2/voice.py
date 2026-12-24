"""Cuts the voice-over take into lines: python3 voice.py → build/vo/01.wav … 50.wav and build/vo/lines.json.

build/vo/take.mp3: VOICE.txt read in one go (ElevenLabs). build/vo/take.json: its word times (ElevenLabs speech-to-text)."""
import difflib
import json
import re
import subprocess
import numpy as np
from scipy.io import wavfile

SR = 48000
plain = lambda s: re.sub(r'[^\w ]', '', re.sub('[\u064b-\u0652]', '', s)).replace('أ', 'ا').replace('إ', 'ا').replace('آ', 'ا').replace('ة', 'ه').replace('ى', 'ي').strip()
lines = [l.strip() for l in open('VOICE.txt') if l.strip()]
words = [w for w in json.load(open('build/vo/take.json'))['words'] if w['type'] == 'word']
pcm = subprocess.run(['ffmpeg', '-loglevel', 'error', '-i', 'build/vo/take.mp3', '-ar', str(SR), '-ac', '1', '-f', 'f32le', '-'], capture_output=True).stdout
x = np.frombuffer(pcm, np.float32)

want = [(plain(w), i) for i, l in enumerate(lines) for w in l.replace('..', ' ').split()]
heard = [plain(w['text']) for w in words]
where = [None] * len(want)
for op, a, b, c, d in difflib.SequenceMatcher(None, [w for w, _ in want], heard, autojunk=False).get_opcodes():
    for k in range(a, b):
        if c < d:
            where[k] = (min(d - 1, c + (k - a) * (d - c) // (b - a)), min(d - 1, c + ((k - a + 1) * (d - c) - 1) // (b - a)))
span = []
for i in range(len(lines)):
    k = [where[j] for j, (_, n) in enumerate(want) if n == i and where[j]]
    span.append((min(a for a, _ in k), max(b for _, b in k)))

rms = lambda a, b: float(np.sqrt((x[int(a * SR):int(b * SR)] ** 2).mean())) if b - a > .005 else 1
def quiet(a, b):
    """The middle of the quietest 60 ms between two words."""
    t = np.arange(a, max(a + .001, b - .06), .01); return float(min(t, key=lambda q: rms(q, q + .06))) + .03 if b - a > .08 else (a + b) / 2
cuts = [0.0] + [quiet(words[span[i][1]]['end'] - .04, words[span[i + 1][0]]['start'] + .04) for i in range(len(lines) - 1)] + [len(x) / SR]
out = []
for i, l in enumerate(lines):
    a, b = cuts[i], cuts[i + 1]; hop = .01
    loud = [t for t in np.arange(a, b - hop, hop) if rms(t, t + hop) > .012]; a2, b2 = max(a, loud[0] - .03), min(b, loud[-1] + .12)
    y = x[int(a2 * SR):int(b2 * SR)].copy(); f = int(.012 * SR); y[:f] *= np.linspace(0, 1, f); y[-f:] *= np.linspace(1, 0, f)
    y *= .1 / np.sqrt((y[np.abs(y) > .01] ** 2).mean())
    wavfile.write(f'build/vo/{i + 1:02}.wav', SR, (np.clip(y, -1, 1) * 32767).astype(np.int16))
    said = ' '.join(heard[span[i][0]:span[i][1] + 1]); ref = ' '.join(w for w, n in want if n == i)
    out.append({'n': i + 1, 'd': round(b2 - a2, 2), 'text': re.sub('[\u064b-\u0652]', '', l)}); print(f"{i + 1:02} {b2 - a2:5.2f} edge {rms(a2, a2 + .02):.3f} {rms(b2 - .02, b2):.3f} {'ok  ' if said == ref else 'DIFF'} {ref}" + ('' if said == ref else f'  |  {said}'))
json.dump(out, open('build/vo/lines.json', 'w'), ensure_ascii=False, indent=0)
