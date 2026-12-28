#!/usr/bin/env python3
"""Makes the sounds of the warnings in App/Resources/Sounds: two soft notes, and one with nothing to hear.

Needs only Python and macOS (afconvert). The files are in git, so this only runs to change them.
"""

import math
import struct
import subprocess
import tempfile
import wave
from pathlib import Path

RATE = 44100
OUT = Path(__file__).resolve().parent.parent / "App/Resources/Sounds"


def note(frequency, start, length, time):
    """One note that fades out, with a little of its octave."""
    t = time - start
    if not 0 <= t < length:
        return 0.0
    loudness = min(t / 0.008, 1) * math.exp(-5 * t / length) * min((length - t) / 0.02, 1)
    return loudness * (math.sin(2 * math.pi * frequency * t) + 0.25 * math.sin(4 * math.pi * frequency * t))


def write(name, seconds, sound):
    with tempfile.TemporaryDirectory() as folder:
        path = Path(folder) / "sound.wav"
        with wave.open(str(path), "wb") as file:
            file.setnchannels(1)
            file.setsampwidth(2)
            file.setframerate(RATE)
            samples = (sound(i / RATE) for i in range(int(seconds * RATE)))
            file.writeframes(b"".join(struct.pack("<h", int(max(-1, min(1, s)) * 32767)) for s in samples))
        subprocess.run(["afconvert", "-f", "caff", "-d", "ima4", str(path), str(OUT / name)], check=True)


OUT.mkdir(parents=True, exist_ok=True)
# High to low, as for something to look at. Both are easy to hear outside on a small speaker.
write("warning.caf", 1.1, lambda t: 0.6 * (note(1175, 0, 0.5, t) + note(880, 0.22, 0.85, t)))
write("silent.caf", 0.5, lambda t: 0.0)
