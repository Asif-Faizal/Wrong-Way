#!/usr/bin/env python3
"""Generates the prototype sound effects. Short, dry and quiet on purpose."""
import math, random, struct, wave, pathlib

RATE = 44100
OUT = pathlib.Path(__file__).resolve().parent.parent / "game/assets/sfx"


def tone(secs, freq, end=None, decay=8.0, vol=0.5, noise=0.0, shape="sine"):
    rnd, phase, out = random.Random(1), 0.0, []
    n = int(secs * RATE)
    for i in range(n):
        t = i / n
        f = freq + ((end if end is not None else freq) - freq) * t
        phase += 2 * math.pi * f / RATE
        s = math.sin(phase)
        if shape == "tri":
            s = 2 / math.pi * math.asin(s)
        s = s * (1 - noise) + rnd.uniform(-1, 1) * noise
        edge = min(1.0, i / 60, (n - i) / 200)
        out.append(s * vol * math.exp(-decay * t) * edge)
    return out


def rest(secs):
    return [0.0] * int(secs * RATE)


SOUNDS = {
    "step": tone(0.05, 520, 380, 6, 0.22, shape="tri"),
    "bonk": tone(0.11, 170, 110, 6, 0.55, 0.12),
    "thud": tone(0.22, 95, 50, 7, 0.85, 0.18),
    "click": tone(0.03, 1500, 1100, 6, 0.3),
    "beat": tone(0.035, 240, 200, 6, 0.28, shape="tri"),
    "spawn": tone(0.09, 260, 420, 5, 0.22, shape="tri"),
    "fall": rest(0.38) + tone(0.4, 620, 90, 2.5, 0.35, shape="tri"),
    "win": tone(0.09, 523, None, 3, 0.35, shape="tri") + tone(0.24, 784, None, 5, 0.35, shape="tri"),
    "turn": tone(0.32, 130, 260, 2.5, 0.3, 0.1, shape="tri"),
    "gate": tone(0.07, 330, 210, 5, 0.26, 0.06, shape="tri"),
    "unlock": tone(0.05, 900, 900, 5, 0.3) + rest(0.03) + tone(0.12, 1200, 1350, 5, 0.3),
    "crack": tone(0.05, 900, 200, 5, 0.3, 0.6) + tone(0.09, 240, 90, 5, 0.3, 0.5),
    "scurry": [s for f in (620, 700, 780, 880, 990) for s in tone(0.035, f, f * 1.15, 4, 0.24, shape="tri") + rest(0.02)],
    "zap": tone(0.09, 1400, 180, 6, 0.16, 0.35),
    "slide": tone(0.16, 900, 1500, 3, 0.1, 0.5),
    "door": tone(0.06, 300, 520, 4, 0.26, shape="tri") + tone(0.08, 520, 260, 5, 0.26, shape="tri"),
    "spike": tone(0.03, 2200, 900, 4, 0.3, 0.2) + tone(0.12, 160, 80, 6, 0.6, 0.15),
    "reveal": tone(0.2, 420, 700, 4, 0.2),
}


def mix(length, *layers):
    """Adds (start, samples) layers together."""
    out = rest(length)
    for start, samples in layers:
        at = int(start * RATE)
        for i, s in enumerate(samples[:len(out) - at]):
            out[at + i] += s
    return out


def bell(secs, freq, vol):
    """A struck note: a few partials, the high ones dying first."""
    parts = [tone(secs, freq * k, None, d, vol * v) for k, v, d in [(1, 0.6, 5), (2, 0.25, 8), (3.01, 0.15, 14)]]
    return [sum(x) for x in zip(*parts)]


# The studio splash: two solid blocks land, a tidy rising chime begins, and its
# last note is the wrong one, a half step flat and sagging.
SPLASH = mix(1.7,
    (0.00, tone(0.5, 110, 42, 6, 0.6, 0.04)), (0.00, tone(0.03, 900, 300, 5, 0.2, 0.5)),
    (0.24, tone(0.55, 82, 36, 6, 0.6, 0.04)), (0.24, tone(0.03, 700, 250, 5, 0.2, 0.5)),
    (0.50, bell(0.7, 392.0, 0.3)), (0.64, bell(0.7, 493.9, 0.3)), (0.78, bell(0.7, 587.3, 0.3)),
    (1.00, tone(0.68, 740, 690, 3.5, 0.3, shape="tri")), (1.00, tone(0.68, 370, 345, 3.5, 0.18)),
)

OUT.mkdir(parents=True, exist_ok=True)
files = {OUT / f"{name}.wav": s for name, s in SOUNDS.items()}
files[OUT.parents[2] / "app/assets/splash.wav"] = SPLASH
for path, samples in files.items():
    with wave.open(str(path), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(b"".join(struct.pack("<h", int(max(-1, min(1, s)) * 32767)) for s in samples))
print("wrote", ", ".join(p.name for p in files))
