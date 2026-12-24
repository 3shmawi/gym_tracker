"""Voice over music: python3 mix.py music.wav cues.json out.wav. The music steps back under every line (voice.py cuts the lines)."""
import json
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
import numpy as np
from scipy.io import wavfile

SR, SPEED = 48000, 1.1
VOICE = f'atempo={SPEED},highpass=f=75,equalizer=f=3200:t=q:w=1:g=2.5,acompressor=threshold=-22dB:ratio=3:attack=4:release=90:makeup=2'


def load(f, af='anull', ch=2):
    raw = subprocess.run(['ffmpeg', '-loglevel', 'error', '-i', f, '-af', af, '-ar', str(SR), '-ac', str(ch), '-f', 'f32le', '-'], capture_output=True, check=True).stdout
    return np.frombuffer(raw, np.float32).reshape(-1, ch).astype(float)


m = load(sys.argv[1]); v = np.zeros(len(m)); vo = json.load(open(sys.argv[2]))['vo']
with ThreadPoolExecutor(4) as pool:
    takes = list(pool.map(lambda q: load(f'vo/{q[0]:02}.wav', VOICE, 1)[:, 0], vo))
for (n, t), x in zip(vo, takes):
    i = int(t * SR); x = x[:len(v) - i] * (.17 / np.sqrt((x[np.abs(x) > .01] ** 2).mean())); v[i:i + len(x)] += x
def smooth(x, s):
    k = int(s * SR)
    c = np.cumsum(np.concatenate([np.zeros(k // 2 + 1), x, np.zeros(k - k // 2)]))
    return (c[k:] - c[:-k])[:len(x)] / k


duck = smooth((smooth(np.abs(v), .25) > .004).astype(float), .18)
bed = m * .66 * (1 - .62 * duck)[:, None]; out = bed + v[:, None]; on = duck > .9
print('voice over music, dB:', round(20 * np.log10(np.sqrt((v[on] ** 2).mean()) / np.sqrt((bed[on] ** 2).mean())), 1))
wavfile.write(sys.argv[3], SR, (out / max(1, np.abs(out).max() / .97) * 32767).astype(np.int16))
