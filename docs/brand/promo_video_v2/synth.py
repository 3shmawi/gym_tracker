"""Synth voices from the first promo (docs/brand/promo_video/music.py): same sound, any length."""
import os
import numpy as np
from scipy.signal import butter, sosfilt
from scipy.io import wavfile

SR = 44100
D = float(os.environ.get('D', 16))
N = int(SR * D)
BEAT = 0.5
rng = np.random.default_rng(4)
L = np.zeros(N)
R = np.zeros(N)
side = np.ones(N)  # sidechain envelope (filled by kicks)


def t_arr(n):
    return np.arange(n) / SR


def put(sig, t, gain=1.0, pan=0.0):
    i = int(t * SR)
    if i >= N:
        return
    sig = sig[: N - i]
    l = np.cos((pan + 1) * np.pi / 4)
    r = np.sin((pan + 1) * np.pi / 4)
    L[i:i + len(sig)] += sig * gain * l
    R[i:i + len(sig)] += sig * gain * r


def lp(x, f, order=2):
    return sosfilt(butter(order, f, 'low', fs=SR, output='sos'), x)


def hp(x, f, order=2):
    return sosfilt(butter(order, f, 'high', fs=SR, output='sos'), x)


def bp(x, lo, hi):
    return sosfilt(butter(2, [lo, hi], 'band', fs=SR, output='sos'), x)


def saw(f, dur, detune=0.0):
    t = t_arr(int(dur * SR))
    ph = (t * f * (1 + detune)) % 1.0
    return 2 * ph - 1


def env_adsr(n, a=.01, d=.1, s=.7, r=.2):
    e = np.ones(n) * s
    na, nd, nr = int(a * SR), int(d * SR), int(r * SR)
    na = max(na, 1)
    e[:na] = np.linspace(0, 1, na)
    e[na:na + nd] = np.linspace(1, s, len(e[na:na + nd]))
    if nr > 0:
        e[-nr:] *= np.linspace(1, 0, nr)
    return e


def kick(t, g=1.0):
    n = int(.45 * SR)
    tt = t_arr(n)
    f = 45 + 110 * np.exp(-tt * 28)
    ph = 2 * np.pi * np.cumsum(f) / SR
    s = np.sin(ph) * np.exp(-tt * 7.5)
    s += .3 * np.exp(-tt * 300) * rng.standard_normal(n) * .3
    put(s, t, .95 * g)
    i = int(t * SR)
    m = int(.28 * SR)
    seg = side[i:i + m]
    side[i:i + m] = np.minimum(seg, 1 - .6 * np.exp(-np.linspace(0, 1, len(seg)) * 4)[: len(seg)])


def clap(t, g=1.0):
    n = int(.3 * SR)
    tt = t_arr(n)
    no = rng.standard_normal(n)
    e = np.exp(-tt * 18)
    for k in (0.0, .012, .024):
        e += np.where(tt >= k, np.exp(-(tt - k) * 120), 0) * .6
    s = bp(no, 900, 4000) * e
    put(s, t, .35 * g, -.1)
    put(s, t + .01, .25 * g, .2)


def hat(t, g=1.0, open_=False):
    n = int((.25 if open_ else .06) * SR)
    tt = t_arr(n)
    s = hp(rng.standard_normal(n), 7000) * np.exp(-tt * (12 if open_ else 70))
    put(s, t, .16 * g, .35 if open_ else -.3)


def bass(t, f, dur, g=1.0):
    s = saw(f, dur) * .6 + saw(f, dur, .004) * .4
    s = lp(s, 380)
    s += np.sin(2 * np.pi * f * t_arr(len(s))) * .6
    s *= env_adsr(len(s), .005, .08, .8, .06)
    put(s, t, .42 * g)


def note(n):
    return 440 * 2 ** ((n - 69) / 12)


CH = {  # bar chords (midi)
    'Am': ([57, 60, 64, 69], 45), 'F': ([53, 57, 60, 65], 41), 'C': ([55, 60, 64, 67], 48), 'G': ([55, 59, 62, 67], 43),
}
PROG = ['Am', 'F', 'C', 'G']


def pad(t, chord, dur, g=1.0, cutoff=2200):
    notes, _ = CH[chord]
    s = np.zeros(int(dur * SR))
    for m in notes:
        for dt in (-.006, .0, .007):
            s += saw(note(m), dur, dt)
    s = lp(s / 12, cutoff)
    s *= env_adsr(len(s), .25, .3, .85, .5)
    put(s, t, .30 * g, -.25)
    put(s[::-1][::-1], t + .012, .30 * g, .25)


def pluck(t, f, g=1.0, pan=0.0):
    n = int(.35 * SR)
    s = saw(f, .35) * .6 + np.sin(2 * np.pi * f * 2 * t_arr(n)) * .3
    s = lp(s, 3500) * np.exp(-t_arr(n) * 11)
    put(s, t, .16 * g, pan)


def riser(t0, t1, g=1.0):
    n = int((t1 - t0) * SR)
    tt = np.linspace(0, 1, n)
    no = rng.standard_normal(n)
    out = np.zeros(n)
    blocks = 40
    for b in range(blocks):
        a, z = b * n // blocks, (b + 1) * n // blocks
        f = 400 + 7000 * (b / blocks) ** 2
        out[a:z] = bp(no[a:z], f, min(f * 1.6, 18000))
    out *= tt ** 2
    put(out, t0, .35 * g)


def impact(t, g=1.0):
    n = int(2.5 * SR)
    tt = t_arr(n)
    f = 38 + 80 * np.exp(-tt * 10)
    s = np.sin(2 * np.pi * np.cumsum(f) / SR) * np.exp(-tt * 2.2)
    s += lp(rng.standard_normal(n), 1500) * np.exp(-tt * 5) * .5
    put(s, t, .9 * g)
    kick(t, .6)


def whoosh(t, dur=.5, g=1.0, pan=0.0):
    n = int(dur * SR)
    tt = np.linspace(0, 1, n)
    s = bp(rng.standard_normal(n), 600, 5000) * np.sin(np.pi * tt) ** 2
    put(s, t - dur * .6, .22 * g, pan)


def tapfx(t, g=1.0, f=1800):
    n = int(.08 * SR)
    tt = t_arr(n)
    s = np.sin(2 * np.pi * f * tt) * np.exp(-tt * 70) + np.sin(2 * np.pi * f * 1.5 * tt) * np.exp(-tt * 90) * .4
    put(s, t, .22 * g, .1)


def ding(t, g=1.0):
    n = int(1.2 * SR)
    tt = t_arr(n)
    s = sum(np.sin(2 * np.pi * f * tt) * np.exp(-tt * d) * a for f, d, a in [(1318.5, 3, 1), (1975.5, 4, .5), (2637, 6, .25)])
    put(s, t, .2 * g)
    s2 = sum(np.sin(2 * np.pi * f * tt) * np.exp(-tt * d) * a for f, d, a in [(1760, 3, 1), (2637, 4, .4)])
    put(s2, t + .14, .18 * g)


def blip(t, f, g=1.0):
    n = int(.18 * SR)
    tt = t_arr(n)
    s = np.sin(2 * np.pi * f * tt) * np.exp(-tt * 18)
    put(s, t, .2 * g)


def sparkle(t, g=1.0):
    for k in range(14):
        blip(t + k * .045 + rng.random() * .02, 2000 + rng.random() * 3000, .35 * g)


