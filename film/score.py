"""The film's score: soft mallets, a warm pad, a little pulse. 96 BPM, D major, written to the cut."""
import numpy as np, subprocess
from scipy.signal import fftconvolve, butter, sosfilt
SR, DUR, B = 48000, 49.0, 0.625
N = int(SR * DUR); rng = np.random.default_rng(7)
dry, wet, sfx = (np.zeros((2, N + SR * 8)) for _ in range(3))
hz = lambda m: 440 * 2 ** ((m - 69) / 12)
def filt(x, kind, f, o=2): return sosfilt(butter(o, f, kind, fs=SR, output='sos'), x)
def add(bus, x, t, g=1., pan=0.):
    i = int(t * SR); a = (pan + 1) * np.pi / 4
    if x.ndim == 1: x = np.stack([x * np.cos(a), x * np.sin(a)]) * 1.2
    if i < 0: x = x[:, -i:]; i = 0
    n = min(x.shape[1], bus.shape[1] - i); bus[:, i:i + n] += x[:, :n] * g
def mallet(m, v=1., dur=2.2):           # a felt-headed marimba bar
    f, t = hz(m), np.arange(int(dur * SR)) / SR; k = (60 / m) ** 1.5
    x = np.sin(2 * np.pi * f * t) * np.exp(-t * 2.9 / k) + .22 * v * np.sin(2 * np.pi * f * 3.98 * t + .3) * np.exp(-t * 13) + .06 * v * np.sin(2 * np.pi * f * 9.3 * t) * np.exp(-t * 34)
    x += .30 * np.sin(2 * np.pi * f * 1.003 * t) * np.exp(-t * 2.1 / k)
    x += filt(rng.standard_normal(len(t)), 'bandpass', [300, 1800]) * np.exp(-t * 120) * .16 * v
    return x * np.minimum(1, t / .0022) * np.minimum(1, (dur - t) / .1) * v
def note(m, beat, v=.6, pan=None, send=.34):
    x = mallet(m, v); p = ((m - 66) / 30) if pan is None else pan
    t = beat * B + rng.uniform(-.004, .004); add(dry, x, t, .20, p); add(wet, x, t, .20 * send, p)
def pad(ms, t0, t1, g=1., bright=900, att=.7, rel=1.2):
    n = int((t1 - t0 + rel) * SR); t = np.arange(n) / SR; env = np.minimum(1, t / att) * np.clip((t1 - t0 + rel - t) / rel, 0, 1) ** 1.5
    for j, m in enumerate(ms):
        for side in (-1, 1):
            f = hz(m) * 2 ** (side * 5 / 1200); ph = 2 * np.pi * f * t + rng.uniform(0, 6) + .25 * np.sin(2 * np.pi * .21 * t + j)
            x = sum(np.sin(k * ph) / k ** 1.5 for k in range(1, 9)); x = filt(x, 'lowpass', bright) * env
            add(dry, x, t0, .0115 * g, side * .8); add(wet, x, t0, .012 * g, -side * .8)
def bass(m, beat, beats, v=1.):
    n = int((beats * B + .12) * SR); t = np.arange(n) / SR; f = hz(m)
    x = np.tanh(1.3 * (np.sin(2 * np.pi * f * t) + .28 * np.sin(4 * np.pi * f * t))) * np.minimum(1, t / .012) * np.exp(-t * .9) * np.clip((n / SR - t) / .1, 0, 1)
    add(dry, x, beat * B, .16 * v)
def kick(beat, v=1.):
    t = np.arange(int(.32 * SR)) / SR; x = np.sin(2 * np.pi * (46 * t + 5.2 * (1 - np.exp(-t * 34)))) * np.exp(-t * 12) * np.minimum(1, t / .001)
    add(dry, x, beat * B, .34 * v)
def shake(beat, v=1., pan=.3):
    t = np.arange(int(.09 * SR)) / SR; x = filt(rng.standard_normal(len(t)), 'highpass', 6200) * np.minimum(1, t / .012) * np.exp(-t * 48)
    add(dry, x, beat * B, .045 * v, pan); add(wet, x, beat * B, .008 * v, pan)
def snap(beat, v=1.):
    t = np.arange(int(.16 * SR)) / SR; x = filt(rng.standard_normal(len(t)), 'bandpass', [1100, 3200]) * np.exp(-t * 42) * np.minimum(1, t / .0012)
    add(dry, x, beat * B, .075 * v, -.12); add(wet, x, beat * B, .05 * v, -.12)

# --- bars 1-2: one thing. A four-note idea, with room round it.
motif = [(0, 74), (1, 78), (1.5, 81), (2.5, 76)]
for bar, sh in ((0, 0), (1, 0)):
    for b, m in motif: note(m + sh, bar * 4 + b, .62)
note(69, 7, .4); note(62, 0, .5); note(57, 4, .45)
pad([50, 57, 62, 66], 0, 5, .9, 700, .25)
# --- bars 3-4: tabs. The idea gets interrupted, then buried: each tab is its own pluck.
src = open('film.js').read()
pops = [5.35 + i * .72 if i < 4 else 8 + (1 - (1 - (i - 4) / 15) ** 1.7) * 1.55 for i in range(19)]
scale = [71, 74, 78, 73, 80, 76, 83, 75, 81, 77, 86, 79, 84, 82, 88, 85, 90, 87, 92]
for i, p in enumerate(pops): note(scale[i], p / B, .55 + .02 * i, ((i * 7) % 5 - 2) / 3)
pad([47, 54, 62, 66], 5, 7.5, .8, 700, .4, .5); pad([45, 52, 61, 67, 70], 7.5, 9.95, 1.3, 1500, 1.9, .06)
for b in np.arange(12, 15.8, .5): shake(b, .5 + (b - 12) * .2)
bass(35, 8, 3.6, .7); bass(33, 12, 3.6, .8)
# --- bar 5: what were you doing? Almost nothing.
note(74, 17, .42, 0, .9); note(78, 18.5, .34, 0, .9); pad([38, 50], 10.2, 12.4, .6, 320, .6, .8)
# --- bar 6: it comes back. The idea climbs home.
for k, m in enumerate([62, 64, 66, 69, 71, 74, 76, 78, 81, 83, 86, 88, 90, 93]): note(m, 20 + k * .25, .34 + k * .025, (k - 7) / 12)
pad([43, 50, 59, 62, 66], 12.5, 14.82, 1.1, 1300, 1.6, .06); bass(31, 20, 2, .7); bass(33, 22, 1.5, .8)
# --- bars 7-17: the groove. Chord per bar.
prog = {6: (38, [62, 66, 69, 76]), 7: (43, [59, 62, 66, 71]), 8: (38, [62, 66, 69, 73]), 9: (35, [59, 62, 66, 69]), 10: (43, [59, 62, 67, 71]), 11: (33, [57, 61, 64, 69]),
        12: (35, [59, 62, 66, 73]), 13: (43, [59, 62, 66, 71]), 14: (40, [59, 62, 67, 71]), 15: (33, [57, 62, 64, 69]), 16: (33, [57, 61, 64, 67])}
hook = {0: [(0, 81), (1, 78), (1.5, 76), (2.5, 74)], 1: [(.5, 78), (1.5, 81), (2, 83), (3, 78)], 2: [(0, 76), (1.5, 74), (2.5, 73), (3, 74)]}
for bar, (root, ch) in prog.items():
    b0 = bar * 4; quiet = bar in (13, 14); tense = bar >= 15
    pad([c - 12 if c > 70 else c for c in ch] + [ch[0] - 12], b0 * B, (b0 + 4) * B, .85 if not quiet else 1.1, 1000, .12, .5)
    bass(root, b0, 1.4, 1.); bass(root, b0 + 2.5, .5, .7); bass(root + 7 if bar % 2 else root + 12, b0 + 3, .9, .6)
    for j, c in enumerate([0, 1.5, 3]): note(ch[(j + bar) % 4], b0 + c, .42, -.4); note(ch[(j + bar + 2) % 4], b0 + c, .36, -.4)
    if not quiet:
        kick(b0, 1); kick(b0 + 2.5, .8)
        for s in (1, 3): snap(b0 + s, .8)
    else: kick(b0, .7)
    for s in np.arange(.5, 4, 1 if quiet else .5): shake(b0 + s, .9 if s % 1 else .5)
    if not tense: 
        for b, m in hook[(bar - 6) % 3]: note(m, b0 + b, .56 if not quiet else .4)
# --- bars 18-19 and out: home.
for b, m in [(0, 74), (1, 78), (1.5, 81), (2.5, 86)]: note(m, 68 + b, .66, None, .6)
for b, m in [(0, 81), (1, 78), (1.5, 76), (2.5, 74)]: note(m, 72 + b, .5, None, .7)
note(62, 68, .6); note(69, 72, .45); note(62, 75.2, .5, 0, .9); note(50, 75.2, .55, 0, .9)
pad([38, 50, 57, 62, 66, 69], 42.5, 47.0, 1.15, 900, .1, 1.9); bass(38, 68, 3.8, .9); bass(38, 72, 3.2, .6); kick(68, .9)

# --- effects: only where something happens on screen
def load(p, g=1., hp=0):
    raw = subprocess.run(['ffmpeg', '-v', 'error', '-i', p, '-f', 'f32le', '-ac', '2', '-ar', str(SR), '-'], capture_output=True, check=True).stdout
    x = np.frombuffer(raw, '<f4').reshape(-1, 2).T.astype(float); x = filt(x, 'highpass', hp) if hp else x
    on = np.argmax(np.abs(x).max(0) > .03 * np.abs(x).max()); x = x[:, on:]; return x / (np.abs(x).max() or 1) * g
drop, bub = load('sfx/drop.wav'), load('sfx/bubbles.wav'); spl = load('sfx/splash.wav')
who = load('sfx/whoosh.wav', 1, 180)
apex = np.argmax(filt(np.abs(who).max(0), 'lowpass', 12)) / SR
clk = load('sfx/click.ogg'); typ = load('sfx/type.wav')
whoosh = lambda t, g, p=0: add(sfx, who, t - apex, g)
add(sfx, drop, 1.5, .16); add(sfx, bub, .3, .07); add(sfx, drop, 4.95, .12)
add(sfx, spl, 15.0, .22); add(sfx, drop, 15.0, .2); whoosh(14.75, .22); whoosh(17.5, .16)
n = int(1.5 * SR); add(sfx, typ[:, :n] * np.clip((1.5 - np.arange(typ[:, :n].shape[1]) / SR) / .05, 0, 1), 18.35, .085)
add(sfx, clk, 20.74, .2); whoosh(23.05, .15)
for t in (28.05, 29.6): add(sfx, drop, t, .1); whoosh(t + .85, .12)
add(sfx, clk, 30.85, .08); add(sfx, clk, 31.38, .1); whoosh(32.6, .13)
add(sfx, clk, 33.3, .12); add(sfx, clk, 35.15, .09)
for k in range(5): add(sfx, mallet(76 + [0, 2, 5, 7, 10][k], .5), 35.98 + k * .11, .07)
for k in range(3):                       # the alarm: two warm bell strokes, on the pulse
    for d, m in ((0, 86), (.16, 93)): x = mallet(m, 1., 1.4); add(sfx, x, 38.45 + k * 1.25 + d, .17); add(wet, x, 38.45 + k * 1.25 + d, .07)
add(sfx, clk, 41.07, .2); add(sfx, bub, 42.3, .08); add(sfx, drop, 44.45, .14)

# a small wooden room
n = int(2.4 * SR); t = np.arange(n) / SR; ir = np.stack([filt(filt(rng.standard_normal(n), 'lowpass', 4200), 'highpass', 220) * np.exp(-t * 3.1) * np.minimum(1, t / .012) for _ in range(2)]); ir /= np.sqrt((ir ** 2).sum(1, keepdims=True))
rev = np.stack([fftconvolve(wet[c], ir[c])[:wet.shape[1]] for c in range(2)])
def finish(x, name):
    x = x[:, :N].copy(); x = np.stack([filt(c, 'highpass', 28) for c in x])
    x[:, -int(.5 * SR):] *= np.linspace(1, 0, int(.5 * SR)) ** 1.3
    return x
music, fx = finish(dry + rev * .9, 'm'), finish(sfx, 's')
mix = np.tanh((music + fx) * 1.5) / 1.5; g = .7 / np.abs(mix).max()
import wave
def save(x, p):
    with wave.open(p, 'wb') as w: w.setnchannels(2); w.setsampwidth(2); w.setframerate(SR); w.writeframes((np.clip(x, -1, 1).T * 32767).astype('<i2').tobytes())
save(mix * g, 'raw.wav'); save(fx * g, 'effects.wav')
