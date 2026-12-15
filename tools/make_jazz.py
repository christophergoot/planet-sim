#!/usr/bin/env python3
"""Render the calm background jazz loop (assets/audio/calm_jazz.ogg).

Pure numpy synthesis + ffmpeg for Ogg encoding. Deterministic (seeded).
Usage: python3 tools/make_jazz.py
"""
import subprocess, numpy as np

SR = 32000
BPM = 78
BEAT = 60.0 / BPM
SWING = 0.62          # long-short eighth ratio
rng = np.random.default_rng(7)

def hz(m): return 440.0 * 2 ** ((m - 69) / 12)

# 16-bar form (chord, bars). Roots as MIDI; voicings as semitone offsets from root.
M7, m7, D7 = [4, 7, 11, 14], [3, 7, 10, 14], [4, 7, 10, 14]
FORM = [("F", M7), ("D", m7), ("G", m7), ("C", D7),
        ("F", M7), ("D", m7), ("G", m7), ("C", D7),
        ("A", m7), ("D", D7), ("G", m7), ("C", D7),
        ("F", M7), ("D", D7), ("G", m7), ("C", D7)]
ROOT = {"F": 53, "G": 55, "C": 48, "D": 50, "A": 57}
CHORDS = FORM * 2     # 32 bars, ~98 s
BARS = len(CHORDS)
N = int((BARS * 4 * BEAT + 3.0) * SR)   # +3s tail wrapped around for a seamless loop
out_l = np.zeros(N); out_r = np.zeros(N)

def add(sig, t0, pan=0.0, gain=1.0):
    i = int(t0 * SR); n = min(len(sig), N - i)
    if n <= 0: return
    out_l[i:i+n] += sig[:n] * gain * (1 - pan) * 0.5 * 2 / 2 * (1 - max(pan, 0) * 0)
    out_r[i:i+n] += sig[:n] * gain * (1 + pan) * 0.5

def tvec(d): return np.arange(int(d * SR)) / SR

def rhodes(m, d, vel=1.0):
    t = tvec(d + 0.6); f = hz(m)
    env = np.exp(-t * 2.2) * (1 - np.exp(-t * 400))
    bell = np.exp(-t * 9) * 0.35 * np.sin(2 * np.pi * f * 7 * t)
    s = np.sin(2 * np.pi * f * t) + 0.25 * np.sin(2 * np.pi * f * 2 * t) * np.exp(-t * 3) + bell
    s *= 1 + 0.12 * np.sin(2 * np.pi * 4.5 * t)           # gentle tremolo
    rel = np.clip((d + 0.6 - t) / 0.3, 0, 1)
    return s * env * rel * vel

def bass(m, d):
    t = tvec(d); f = hz(m)
    env = np.exp(-t * 3.5) * (1 - np.exp(-t * 300)) * np.clip((d - t) / 0.05, 0, 1)
    s = np.sin(2 * np.pi * f * t) + 0.4 * np.sin(2 * np.pi * 2 * f * t) * np.exp(-t * 6)
    return s * env

def brush(d, bright=0.5):
    n = rng.standard_normal(int(d * SR)); t = tvec(d)
    n = np.diff(n, prepend=0) * bright + n * (1 - bright)   # tilt toward highs
    return n * np.exp(-t * 28)

def mel(m, d):
    t = tvec(d + 0.4); f = hz(m)
    env = np.exp(-t * 3.0) * (1 - np.exp(-t * 200))
    s = np.sin(2 * np.pi * f * t) + 0.3 * np.sin(2 * np.pi * 2 * f * t) * np.exp(-t * 5)
    s *= 1 + 0.06 * np.sin(2 * np.pi * 5.2 * t)
    return s * env * np.clip((d + 0.4 - t) / 0.2, 0, 1)

SCALE_PCS = {  # pleasant tones per chord quality (semitones from root)
    "maj": [0, 2, 4, 7, 9, 11], "min": [0, 2, 3, 5, 7, 10], "dom": [0, 2, 4, 7, 9, 10]}
def quality(v): return "maj" if v is M7 else "min" if v is m7 else "dom"

last = 72
for bar, (r, v) in enumerate(CHORDS):
    b0 = bar * 4 * BEAT; root = ROOT[r]
    # comping: Charleston-ish, soft; voicing in the 55-72 range
    notes = [root + 12 + x for x in v]
    notes = [n - 12 if n > 71 else n for n in notes]
    for k, (beat, dur) in enumerate([(0.0, 1.4), (1.5 + 0.0, 0.9), (2.5, 1.2)]):
        if k == 1 and bar % 2: continue
        t0 = b0 + beat * BEAT + (SWING - 0.5) * BEAT * 2 * (beat % 1 > 0)
        for j, n in enumerate(notes):
            add(rhodes(n, dur * BEAT, 0.5 if k else 0.62), t0 + j * 0.012, pan=-0.25 + 0.1 * j, gain=0.17)
    # walking bass, 4 quarter notes
    walk = [root, root + [7, 7, 4][bar % 3], root + 5 + (bar % 2) * 2, root + 11 if quality(v) == "maj" else root + 10]
    nxt = ROOT[CHORDS[(bar + 1) % BARS][0]]
    walk[3] = nxt + (1 if bar % 2 else -1) if nxt - root else walk[3]
    for q in range(4):
        m = walk[q]
        while m < 33: m += 12
        while m > 50: m -= 12
        add(bass(m, BEAT * 0.9), b0 + q * BEAT, pan=0.0, gain=0.5)
    # brushes: swung ride-ish pattern + soft backbeat on 2 and 4
    for q in range(4):
        add(brush(0.12, 0.8), b0 + q * BEAT, pan=0.2, gain=0.05)
        add(brush(0.10, 0.8), b0 + (q + SWING) * BEAT, pan=0.2, gain=0.03)
    for q in (1, 3):
        add(brush(0.18, 0.35), b0 + q * BEAT, pan=-0.1, gain=0.06)
    # sparse melody, every other bar after the first 4
    if bar >= 4 and bar % 2 == 0:
        pcs = SCALE_PCS[quality(v)]; t = b0 + 0.5 * BEAT
        for _ in range(rng.integers(3, 6)):
            cands = [root + 24 + p for p in pcs] + [root + 12 + p for p in pcs]
            cands = [c for c in cands if 64 <= c <= 79]
            c = min(cands, key=lambda x: abs(x - last) + rng.random() * 5)
            d = float(rng.choice([0.5, 1.0, 1.5]))
            if t - b0 > 3.6 * BEAT * 2: break
            add(mel(c, d * BEAT), t, pan=0.15, gain=0.13); last = c
            t += d * BEAT + (0.5 * BEAT if rng.random() < 0.4 else 0)

# Fold the tail back onto the start so the loop is seamless.
L = BARS * 4 * BEAT; n = int(L * SR)
for ch in (out_l, out_r):
    tail = ch[n:]; ch[:len(tail)] += tail
l, r = out_l[:n], out_r[:n]

# Cheap reverb: exponentially decaying stereo noise convolved via FFT (circular -> loops cleanly).
def reverb(x, seed):
    g = np.random.default_rng(seed); k = int(1.6 * SR)
    ir = g.standard_normal(k) * np.exp(-np.arange(k) / SR * 3.2)
    ir[: int(0.02 * SR)] *= np.linspace(0, 1, int(0.02 * SR))
    ir /= np.sqrt((ir ** 2).sum())
    return np.fft.irfft(np.fft.rfft(x) * np.fft.rfft(ir, len(x)), len(x))
l = l * 0.75 + reverb(l, 1) * 0.35
r = r * 0.75 + reverb(r, 2) * 0.35
# warm low-pass
def lp(x, a=0.35):
    y = np.empty_like(x); acc = 0.0
    for i, v in enumerate(x): acc += a * (v - acc); y[i] = acc
    return y
l, r = lp(l), lp(r)
peak = max(abs(l).max(), abs(r).max()); l, r = l / peak * 0.8, r / peak * 0.8
pcm = (np.stack([l, r], 1) * 32767).astype("<i2").tobytes()
subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-f", "s16le", "-ar", str(SR), "-ac", "2",
                "-i", "-", "-c:a", "libvorbis", "-q:a", "3", "assets/audio/calm_jazz.ogg"],
               input=pcm, check=True)
print("wrote assets/audio/calm_jazz.ogg", round(L, 1), "s")
