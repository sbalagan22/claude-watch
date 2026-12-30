#!/usr/bin/env python3
"""Makes limit-reset.wav and waiting.wav in the voice of the other alert sounds.

That voice: a sine with its octave at 12%, a 4 ms attack and an exponential
decay, 48 kHz mono, peaking at 0.5 or less.
"""
import math, struct, wave
from pathlib import Path

RATE = 48000
OUT = Path(__file__).resolve().parent.parent / "design/claude-watch-sounds"
G4, G5, A5, D6 = 392.0, 783.99, 880.0, 1174.66


def note(out, start, length, pitch, level, decay, glide_from=None, glide=0.0, attack=0.004):
    """Adds one note. With `glide_from` it slides up to `pitch` first."""
    phase, first = 0.0, int(start * RATE)
    for i in range(int(length * RATE)):
        t = i / RATE
        hz = pitch if not glide_from or t >= glide else glide_from * (pitch / glide_from) ** (t / glide)
        phase += 2 * math.pi * hz / RATE
        # A slide holds its level and fades once it has arrived.
        envelope = min(t / attack, 1) * math.exp(-max(t - glide, 0) / decay) * min((length - t) / 0.01, 1)
        if first + i < len(out):
            out[first + i] += level * envelope * (math.sin(phase) + 0.12 * math.sin(2 * phase))


def save(name, seconds, peak, notes):
    out = [0.0] * int(seconds * RATE)
    for each in notes:
        note(out, **each)
    scale = peak / max(map(abs, out))
    with wave.open(str(OUT / f"{name}.wav"), "wb") as file:
        file.setnchannels(1)
        file.setsampwidth(2)
        file.setframerate(RATE)
        file.writeframes(b"".join(struct.pack("<h", round(x * scale * 32767)) for x in out))


# "Limit reached" slides down. This slides back up and ends on the last note of "done".
save("limit-reset", 0.62, 0.48, [
    dict(start=0, length=0.24, pitch=G5, level=0.7, decay=0.03, glide_from=G4, glide=0.15, attack=0.02),
    dict(start=0.19, length=0.43, pitch=D6, level=1, decay=0.075),
])
# Starts like "done" but takes only a small step up, so it doesn't sound finished. Quieter, as nothing is asked of you.
save("waiting", 0.46, 0.34, [
    dict(start=0, length=0.2, pitch=G5, level=0.85, decay=0.045, attack=0.008),
    dict(start=0.13, length=0.33, pitch=A5, level=1, decay=0.07, attack=0.008),
])
