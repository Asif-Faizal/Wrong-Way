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
    "reveal": tone(0.2, 420, 700, 4, 0.2),
}

OUT.mkdir(parents=True, exist_ok=True)
for name, samples in SOUNDS.items():
    with wave.open(str(OUT / f"{name}.wav"), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(b"".join(struct.pack("<h", int(max(-1, min(1, s)) * 32767)) for s in samples))
print("wrote", ", ".join(SOUNDS))
