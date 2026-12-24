"""Soundtrack of the intro: python3 music.py a|b out.wav (120 BPM, A minor, bar = 2 s)."""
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

mx = np.stack([S.L, S.R], 1) * (.55 + .45 * S.side)[:, None]
cut = lambda t: int(t * SR)
f = np.linspace(1, 0, int(.012 * SR))[:, None]
mx[cut(9) - len(f):cut(9)] *= f
mx[cut(9):cut(10)] = 0                                        # true silence
mx[-int(.12 * SR):] *= np.linspace(1, 0, int(.12 * SR))[:, None]  # a clean end for the stand-alone intro
mx = np.tanh(mx * 1.15)
mx /= np.abs(mx).max() / .89
from scipy.io import wavfile
wavfile.write(OUT, SR, (mx * 32767).astype(np.int16))
