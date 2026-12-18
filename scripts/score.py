"""Render TeleOS's original 'Night Window' loop and six short UI sounds.
Optional authoring step: uv run --no-project --with numpy --python 3.12 scripts/score.py
"""
from pathlib import Path
from subprocess import run
import sys
import wave
import numpy as np

RATE = 44100
ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "Resources/Audio"
OUT.mkdir(parents=True, exist_ok=True)
rng = np.random.default_rng(231704)
tau = 2 * np.pi


def track(duration):
    return np.zeros((round(RATE * duration), 2), dtype=np.float32)


def add(mix, mono, at, pan):
    # Tails crossing the loop boundary continue under the opening chord.
    n = len(mix)
    start = round(at * RATE) % n
    stereo = mono[:, None] * np.sqrt([(1 - pan) / 2, (1 + pan) / 2])
    end = min(n, start + len(mono))
    mix[start:end] += stereo[:end - start]
    if start + len(mono) > n:
        mix[:start + len(mono) - n] += stereo[end - start:]


def cloud(mix, note, at, amp, duration, pan):
    t = np.arange(round(duration * RATE)) / RATE
    motion = np.sin(tau * (.11 * t + rng.random()))
    freq = 440 * 2 ** ((note - 69) / 12)
    phase = tau * freq * t + .17 * motion
    envelope = np.sin(np.pi * t / duration) ** 2
    v = np.sin(phase) + .14 * np.sin(2 * phase + motion) + .055 * np.sin(3 * phase + .4)
    add(mix, amp * envelope * v, at, pan)
    add(mix, amp * envelope * .55 * np.sin(phase * 1.0028 + .5), at + .18, -pan)


def glass(mix, note, at, amp, duration, pan, echo=False):
    t = np.arange(round(duration * RATE)) / RATE
    phase = tau * 440 * 2 ** ((note - 69) / 12) * t
    envelope = (1 - np.exp(-t * 130)) * np.exp(-5.6 * t / duration)
    envelope *= np.minimum(1, (duration - t) * 16)
    tone = (np.sin(phase + .04 * np.sin(phase * 2.001)) +
            .23 * np.sin(2.002 * phase) * np.exp(-4 * t) +
            .10 * np.sin(3.012 * phase) * np.exp(-7 * t) +
            .045 * np.sin(5.19 * phase) * np.exp(-15 * t))
    voice = tone * envelope * amp
    add(mix, voice, at, pan)
    if echo:
        for i, delay in enumerate([.41, .82, 1.64, 2.46]):
            add(mix, voice * .29 * .62 ** i, at + delay, (-1)**(i+1) * .67)


def export(name, mix, peak):
    scale = peak / np.max(np.abs(mix))
    target = OUT / (name + ".m4a")
    audio = (mix * scale * 32767).astype("<i2")
    filename = ROOT / ".build" / (name + ".wav")
    filename.parent.mkdir(exist_ok=True)
    with wave.open(str(filename), "wb") as f:
        f.setparams((2, 2, RATE, 0, "NONE", "NONE"))
        f.writeframes(audio.tobytes())
    run(["afconvert", "-f", "m4af", "-d", "aac", "-b", "160000",
         str(filename), str(target)], check=True)
    filename.unlink()
    print(name, "RMS", round(20 * np.log10(np.sqrt(np.mean((mix * scale)**2))), 2))


def capture():
    # Soft shutter mechanism with an upward glass answer, under 200 ms.
    sound = track(.18)
    t = np.arange(round(RATE * .028)) / RATE
    tick = np.random.default_rng(531).normal(size=len(t))
    tick = np.convolve(tick, np.hanning(11) / 5, mode="same") * np.exp(-t * 240)
    add(sound, tick * .43, .001, -.08)
    add(sound, tick * .22, .042, .08)
    glass(sound, 81, .005, .38, .088, -.15)
    glass(sound, 88, .044, .29, .134, .15)
    export("capture", sound, .38)


capture()
if sys.argv[1:] == ['--capture']:
    raise SystemExit(0)

# Suspended voicings, open fifths, a rising three-note answer with long rests.
# One 8-beat bar per harmony, 16 bars, ~58.5 bpm. No sampled audio.
beat = 1.025
score = [
    ([38, 45, 52, 57, 65], [(0, 69), (1.5, 76), (2, 77), (5.75, 64)]),
    ([34, 41, 50, 57, 60], [(1, 74), (3.5, 72), (4.25, 69)]),
    ([41, 48, 55, 57, 64], [(0.5, 65), (3, 67), (3.75, 72), (6.25, 81)]),
    ([36, 43, 50, 55, 64], [(1, 79), (4.5, 67)]),
    ([31, 43, 50, 58, 65], [(0, 74), (.75, 77), (2.5, 81), (4.5, 70), (6, 69)]),
    ([38, 45, 53, 60, 64], [(2, 65), (3, 69), (6.5, 76)]),
    ([39, 46, 53, 62, 67], [(0, 77), (2.5, 74), (4, 70)]),
    ([33, 45, 52, 59, 62], [(0, 64), (1.5, 71), (2.25, 74), (5.5, 76)]),
    ([38, 45, 53, 57, 64], [(0, 69), (1.5, 76), (2, 81), (5, 77), (6, 76)]),
    ([34, 46, 53, 60, 65], [(1.5, 74), (2.25, 77), (4, 72)]),
    ([36, 43, 52, 57, 62], [(0, 72), (2.75, 67), (3.25, 69), (5.25, 62)]),
    ([33, 40, 52, 55, 60], [(.5, 64), (2.5, 72), (5, 79)]),
    ([34, 41, 50, 57, 65], [(0, 77), (1.5, 74), (2.25, 69), (4.5, 65)]),
    ([31, 43, 50, 57, 62], [(0, 62), (1, 69), (2, 70), (5, 74)]),
    ([36, 43, 50, 52, 59], [(0, 67), (1.5, 74), (2.25, 76), (4.25, 71)]),
    ([33, 45, 52, 55, 62], [(.5, 69), (2, 67), (4, 64)]),
]
music = track(beat * 8 * len(score))
for bar, (chord, phrase) in enumerate(score):
    at = bar * beat * 8
    for i, note in enumerate(chord):
        cloud(music, note, at - 3 + i * .22, [.38, .2, .15, .125, .096][i],
              [14, 13, 12, 12, 11][i], [0, -.37, .41, -.52, .69][i])
    for i, (t, note) in enumerate(phrase):
        glass(music, note, at + t * beat, [.33, .23, .27, .155, .17][i],
              rng.uniform(3.6, 6.4), rng.uniform(-.44, .44), True)
    if bar % 4 in (0, 3):
        for i, note in enumerate(chord[1:]):
            glass(music, note + 12, at + beat * (6 + i*.25), .085, 3, -.6+i*.32, True)
# A diffuse, decorrelated return and two long, dark stereo reflections.
wet = np.zeros_like(music)
for channel in range(2):
    impulse = rng.normal(size=RATE*3)
    impulse *= np.exp(-np.arange(len(impulse)) * 2.3 / RATE)
    impulse *= np.minimum(1, np.arange(len(impulse)) / 1640)
    impulse /= np.linalg.norm(impulse)
    wet[:,channel] = np.fft.irfft(np.fft.rfft(music[:,1-channel]) *
                                  np.fft.rfft(impulse, len(music)), len(music))
music += wet * .27 + .11 * np.roll(wet, int(beat * RATE), axis=0)
export("NightWindow", music, .52)

for name, notes, length in [
    ("move", [74,81], .28), ("select", [69,76,81], .72),
    ("back", [76,69], .46), ("home", [62,69,76,81], 1.2),
    ("launch", [62,69,77,81,88], 1.5)
]:
    sound = track(length)
    for i, note in enumerate(notes):
        at = i * length * .28 / len(notes)
        glass(sound, note, at, .85 ** i, length - at, -.25 + i * .11)
    export(name, sound, .35)
