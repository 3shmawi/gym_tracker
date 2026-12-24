"""Soundtrack: D=<seconds> python3 music.py a|b|trainee|coach|gym|desk out.wav [cues.json] (120 BPM, A minor, bar = 2 s).

Without cues.json: the stand-alone 16 s intro. With it: the whole film; the cues (cuts, taps, notifications, records)
come from the page itself (render.js cues), so every sound sits on what is on screen."""
import json
import sys
import numpy as np
import synth as S
from synth import SR, put, t_arr, lp, hp, bp, note, rng

V, OUT = sys.argv[1], sys.argv[2]


def sub(t, g=1.0):
    n = int(.9 * SR); tt = t_arr(n)
    f = 36 + 60 * np.exp(-tt * 16)
    put(np.sin(2 * np.pi * np.cumsum(f) / SR) * np.exp(-tt * 4.2), t, 1.0 * g)


def clang(t, g=1.0):
    """A plate against the collar: inharmonic steel partials and a short noise hit."""
    n = int(1.1 * SR); tt = t_arr(n)
    s = sum(np.sin(2 * np.pi * f * tt + k) * np.exp(-tt * d) * a for k, (f, d, a) in enumerate(
        [(311, 9, .8), (547, 11, .7), (893, 14, .55), (1420, 17, .45), (2310, 22, .3), (3720, 30, .2)]))
    s += bp(rng.standard_normal(n), 1200, 7000) * np.exp(-tt * 55) * 1.6
    put(s, t, .26 * g, -.25); put(s, t + .007, .26 * g, .25)


def heart(t, g=1.0):
    for dt, a in ((0, 1), (.17, .6)):
        n = int(.22 * SR); tt = t_arr(n)
        put(np.sin(2 * np.pi * (52 + 26 * np.exp(-tt * 40)) * tt) * np.exp(-tt * 17), t + dt, .8 * a * g)


def scratch(t, g=1.0):
    n = int(.14 * SR); k = np.linspace(0, 1, n)
    put(hp(rng.standard_normal(n), 2500) * np.sin(np.pi * k) * (1 + .5 * np.sin(k * 90)), t, .3 * g)


def intro():
    # 0-4 heartbeat, plates, countdown
    for b in np.arange(0, 2, .5):
        heart(b, 1.0)
    for i, h in enumerate((.5, 1.0, 1.5)):
        S.whoosh(h, .4, 1.1 + .2 * i); sub(h, .9 + .1 * i); clang(h, .9 + .15 * i)
    for i, b in enumerate((2.0, 2.5, 3.0)):
        S.kick(b, .8); S.tapfx(b, 1.5, 1100); S.blip(b, 880, 1.2)
        for q in (.125, .25, .375):
            S.hat(b + q, .5 + .2 * i)
    S.blip(3.5, 1760, 1.4); sub(3.5, 1.1); S.impact(3.5, .55); clang(3.5, .5)
    # 4-7 the drop to a low hum
    n = int(3.1 * SR); tt = t_arr(n)
    hum = (np.sin(2 * np.pi * 55 * tt) + .5 * np.sin(2 * np.pi * 82.5 * tt) + .25 * np.sin(2 * np.pi * 110.6 * tt)) * (1 + .15 * np.sin(2 * np.pi * .7 * tt))
    put(hum * np.minimum(1, tt / .25) * np.clip((3.1 - tt) / .3, 0, 1), 4.0, .17)
    if V == 'a':
        for t in (4.6, 4.95, 5.2, 5.4, 5.6, 5.8, 6.1, 6.5):      # the reel ticks
            S.tapfx(t + .08, 1.1, 1500); S.blip(t + .08, 420, .5)
    else:
        for i in range(14):                                       # numbers drifting in
            S.blip(4.5 + i * .09, note([69, 72, 76, 79, 81][i % 5]), .38)
        for i in range(4):
            S.blip(5.0 + i * .5, note([76, 72, 81, 77][i]), .8)
    for b in (5.0, 6.0):
        heart(b, .55)
    # 7-9 riser and the four memories
    S.riser(6.6, 9.0, 1.5)
    m = int(2 * SR); k = np.linspace(0, 1, m)
    put(np.sin(2 * np.pi * np.cumsum(110 * 2 ** (k * 2.2)) / SR) * k ** 2, 7.0, .22)
    for i in range(4):
        a = 7 + i * .5
        S.kick(a, .85); S.whoosh(a, .25, .9); scratch(a + .2, 1.5 if V == 'a' else 1.9); S.clap(a + .25, .9)
        if V == 'b':
            clang(a, .18)
    # 10 THE DROP, then the full groove
    S.impact(10.0, 1.7); sub(10.0, 1.3); clang(10, .5); S.sparkle(10.12, 1.1)
    PROG = ['Am', 'F', 'C']
    for b, ch in enumerate(PROG):
        t0 = 10 + b * 2
        S.pad(t0, ch, 2.05, 1.0, 2600)
        root = S.CH[ch][1]
        for q in range(4):
            tq = t0 + q * .5
            if q or b:
                S.kick(tq)
            if q in (1, 3):
                S.clap(tq, 1.0)
            S.hat(tq + .25, 1.1, open_=q == 3)
            if b:
                S.hat(tq + .125, .6); S.hat(tq + .375, .6)
            S.bass(tq + .25, note(root), .22, 1.0)
        for j, mm in enumerate(([76, 74, 72, 74, 76, 79, 81, 79], [72, 76, 77, 76, 72, 77, 81, 84], [79, 76, 72, 76, 79, 84, 88, 84])[b]):
            S.pluck(t0 + j * .25, note(mm), .85, (-.4, .4)[j % 2])
    for i in range(6):
        S.whoosh(12 + i * .5, .45, 1.2, (-.5, .5)[i % 2]); S.tapfx(12 + i * .5, .8, 2000)
    S.whoosh(15.5, .7, 1.4); sub(15.5, .8); S.ding(15.5, .8)


# ---------------- the film after the intro ----------------
ARP = {'Am': [69, 72, 76, 81], 'F': [69, 72, 77, 81], 'C': [67, 72, 76, 79], 'G': [67, 71, 74, 79]}
SONG = {  # chords, arpeggio order, bass rhythm (in beats of the bar)
    0: (['Am', 'F', 'C', 'G'], [0, 1, 2, 1, 3, 2, 1, 2], (.5, 1.5, 2.5, 3.5)),
    1: (['F', 'G', 'Am', 'C'], [0, 2, 1, 3, 2, 1, 0, 1], (0, .75, 2, 2.75)),
    2: (['Am', 'C', 'G', 'F'], [3, 2, 1, 0, 1, 2, 3, 2], (.5, 1.5, 2.5, 3.5)),
    3: (['Am', 'Am', 'F', 'G'], [0, 0, 2, 0, 3, 0, 2, 1], (0, .5, 1.5, 2, 2.5, 3.5)),
}


def bar(t0, ch, song, lvl, i):
    """One 2 s bar. lvl 0: pad and arpeggio, 1: light beat, 2: full groove, 3: full with a lead."""
    _, arp, bs = SONG[song]; root = S.CH[ch][1]
    S.pad(t0, ch, 2.05, (1.15, 1.0, .9, .9)[lvl], (1500, 2000, 2600, 3000)[lvl])
    for j in range(8):
        S.pluck(t0 + j * .25, note(ARP[ch][arp[j]] + (12 if lvl == 3 and j % 4 == 2 else 0)), (.6, .7, .8, .85)[lvl], (-.4, .4)[j % 2])
    if lvl == 0:
        return
    for q in range(4):
        tq = t0 + q * .5
        if lvl > 1 or q in (0, 2):
            S.kick(tq, .95 if lvl > 1 else .8)
        if q in (1, 3):
            S.clap(tq, 1.0 if lvl > 1 else .55)
        S.hat(tq + .25, 1.0, open_=lvl > 1 and q == 3)
        if lvl > 1:
            S.hat(tq + .125, .5); S.hat(tq + .375, .5)
    for b in bs:
        S.bass(t0 + b * .5, note(root), .22, 1.0 if lvl > 1 else .8)
    if lvl == 3:
        for b, k in ((0, 3), (.75, 2), (1.5, 1), (2.5, 2), (3.25, 3)):
            S.blip(t0 + b * .5, note(ARP[ch][k] + 12), .55)
    if i % 4 == 3 and lvl > 1:                                  # a small fill before the next four bars
        for k in range(3):
            S.clap(t0 + 1.625 + k * .125, .35 + .15 * k)


def ending(e, d):
    S.impact(e, 1.35); sub(e, 1.1); S.sparkle(e + .1, 1.0); S.pad(e, 'C', d - e - .1, 1.5, 2400)
    for j, mm in enumerate((72, 76, 79, 84, 88)):
        S.pluck(e + j * .125, note(mm), 1.0, (-.4, .4)[j % 2])
    S.ding(e + 1.0, .8)


def cues(c):
    for t in c['cuts']:
        S.whoosh(t, .45, 1.0, (-.4, .4)[int(t) // 2 % 2]); S.tapfx(t, .6, 900)
    for k, t in c['events']:
        if k == 'tap': S.tapfx(t, 1.4, 1700)
        elif k == 'push': S.ding(t, 1.0)
        elif k == 'win': S.sparkle(t, .8); S.blip(t, note(88), .9)
        elif k == 'ok': S.blip(t, note(81), 1.2); S.blip(t + .09, note(88), 1.2)
        elif k == 'no': S.blip(t, note(57), 1.7); S.blip(t + .13, note(52), 1.7)
        elif k == 'rep': S.tapfx(t, 1.0, 420); S.blip(t, note(76), .7)
        elif k == 'pop': S.tapfx(t, .8, 2300)


def hook_trainee():
    for i, h in enumerate((0, .5, 1.0)):
        sub(h, .9 + .1 * i); clang(h, .9 + .15 * i)
        if i: S.whoosh(h, .35, 1.1)
    for q in np.arange(0, 3, .5): heart(q, .8)
    for i in range(14): S.tapfx(1.0 + i / 7, 1.0, 1400); S.blip(1.0 + i / 7, 420, .4)
def hook_coach():
    for i in range(14): S.blip(max(0, -.1 + i * .15), note([76, 81, 79, 84][i % 4]), 1.0); S.tapfx(max(0, -.1 + i * .15), .8, 2100)
    for q in np.arange(0, 3, .5): S.kick(q, .7)
def hook_gym():
    for i in range(40): scratch(.2 + i * .045, .8)
    for q in np.arange(0, 3, .5): S.kick(q, .7); S.hat(q + .25, .8)
    S.whoosh(2.5, .6, 1.4); S.ding(2.75, .7)
def hook_desk():
    for q in np.arange(0, 3, .25): S.tapfx(q, .9, 1000 if q % .5 else 1400)        # the clock on the wall
    for q in np.arange(0, 3, .5): S.kick(q, .7)
    for i in range(6): scratch(i * .45, 1.2)


def film(c):
    d, e = S.D, c['end']; cues(c)
    if V.startswith('demo'):
        ch = [0]; first = 0
    elif V in 'ab':
        ch = [16, 108, 144, 188]; first = 16
    else:
        globals()['hook_' + V](); S.riser(1.4, 3.0, 1.1); S.pad(0, 'Am', 3.0, .9, 1200)
        S.impact(3.0, 1.3); sub(3, 1.0); S.sparkle(3.1, .9); S.pad(3.0, 'Am', 1.0, 1.0, 2400); ch = [4]; first = 4
    for i in range(int((e - first) / 2)):
        t = first + i * 2; k = max(n for n, x in enumerate(ch) if x <= t); song = k if V in 'ab' else {'trainee': 0, 'coach': 1, 'gym': 2, 'desk': 3}.get(V, 2)
        since = (t - ch[k]) / 2; ends = (ch[k + 1] if k + 1 < len(ch) else e) - t
        if V in 'ab':
            lvl = [2, 2, 3, 3, 1, 1, 2, 2, 3, 3, 2, 1][int(since) % 12]
            if k and since < 1: lvl = 0                          # the chapter title breathes
            if t >= 232: lvl = 3
        else:
            lvl = [2, 2, 2, 3, 3, 3][i % 6]
        bar(t, SONG[song][0][i % 4], song, lvl, i)
        if ends == 2:
            S.riser(t, t + 2, 1.0)
        if k and since == 0 and V in 'ab':
            S.impact(t, 1.1); sub(t, 1.0); S.sparkle(t + .1, .7)
    ending(e, d)


def react(c, far, stops):
    """The music follows the picture. far: seconds where the whole page is seen from afar (the beat sounds as if it were in
    the next room, and opens when the part rises out of it); stops: moments the beat falls silent for half a second."""
    e = c['end']
    for i in range(int(e / 2) + 1):
        if i * 2 < e:
            bar(i * 2, SONG[2][0][i % 4], 2, 2 if i % 3 < 2 else 3, i)
    for ch in (S.L, S.R):
        ch[int(e * SR):] = 0
        for a, b in far:
            i, j = int(a * SR), int(b * SR)
            ch[i:j] = lp(ch[:j + SR // 10], 420)[i:j] * 1.25
        for t in stops:
            i, j = int(t * SR), int((t + .5) * SR); g = np.linspace(1, 0, int(.012 * SR)); ch[i:i + len(g)] *= g; ch[i + len(g):j] = 0
    for a, b in far:
        S.riser(max(a, b - .8), b, .9); S.impact(b, 1.0); sub(b, 1.0)
    cues(c); ending(e, S.D)


CUES = json.load(open(sys.argv[3])) if len(sys.argv) > 3 else None
if V in 'ab':
    intro()
if CUES and V.startswith('demo'):
    react(CUES, [(0, 1), (6, 7)], [9])
elif CUES:
    film(CUES)

mx = np.stack([S.L, S.R], 1) * (.55 + .45 * S.side)[:, None]
cut = lambda t: int(t * SR)
f = np.linspace(1, 0, int(.012 * SR))[:, None]
if V in 'ab':
    mx[cut(9) - len(f):cut(9)] *= f
    mx[cut(9):cut(10)] = 0                                    # true silence
z = int((.9 if CUES else .12) * SR)
mx[-z:] *= np.linspace(1, 0, z)[:, None]                      # a clean end
mx = np.tanh(mx * 1.15)
mx /= np.abs(mx).max() / .89
from scipy.io import wavfile
wavfile.write(OUT, SR, (mx * 32767).astype(np.int16))
