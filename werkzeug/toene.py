# Synthesizes Threepoint's three sounds (soft mallet and bell tones) as WAV, then afconvert makes CAF.
# Usage: python3 werkzeug/toene.py OUTPUT_DIR
import math, struct, sys, wave, os, subprocess
R = 48000

def note(f, t0, dauer, laut, partials, abkling, anschlag=0.004):
    return (f, t0, dauer, laut, partials, abkling, anschlag)

def render(noten, laenge):
    n = int(R * laenge); buf = [0.0] * n
    for f, t0, dauer, laut, partials, abkling, anschlag in noten:
        s0 = int(t0 * R)
        for i in range(int(dauer * R)):
            t = i / R
            hull = min(1, t / anschlag) * math.exp(-t / abkling)
            v = sum(a * math.exp(-t / (abkling * d)) * math.sin(2 * math.pi * f * k * t) for k, a, d in partials)
            if s0 + i < n: buf[s0 + i] += laut * hull * v
    # short fade at the end, normalise to -14 dBFS peak
    peak = max(abs(x) for x in buf) or 1
    ziel = 10 ** (-14 / 20)
    out = []
    for i, x in enumerate(buf):
        rest = (n - i) / R
        out.append(x / peak * ziel * min(1, rest / 0.03))
    return out

def schreiben(pfad, daten):
    with wave.open(pfad, "wb") as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(R)
        w.writeframes(b"".join(struct.pack("<h", int(max(-1, min(1, x)) * 32767)) for x in daten))

holz = [(1, 1.0, 1), (3.9, 0.18, 0.35), (9.2, 0.05, 0.15)]      # marimba-like: soft, quickly fading overtones
glocke = [(1, 1.0, 1), (2.0, 0.22, 0.6), (2.76, 0.12, 0.4)]     # small, round bell
weich = [(1, 1.0, 1), (2.0, 0.12, 0.5)]                         # almost pure, warm

toene = {
    # error or limit: two soft knocks
    "fehler": render([note(880, 0.0, 0.4, 1.0, holz, 0.09), note(880, 0.14, 0.4, 0.8, holz, 0.09)], 0.6),
    # done: two rising bell notes, a fifth apart
    "fertig": render([note(784, 0.0, 0.9, 0.8, glocke, 0.28), note(1175, 0.11, 1.0, 1.0, glocke, 0.32)], 1.15),
    # needs you: two low falling notes, soft
    "wartet": render([note(392, 0.0, 0.7, 1.0, weich, 0.18, 0.01), note(311, 0.16, 0.8, 0.9, weich, 0.22, 0.01)], 1.0),
}
aus = sys.argv[1]; os.makedirs(aus, exist_ok=True)
for name, d in toene.items():
    wav = os.path.join(aus, name + ".wav"); schreiben(wav, d)
    subprocess.run(["afconvert", "-f", "caff", "-d", "aac", "-b", "96000", wav, os.path.join(aus, name + ".caf")], check=True)
    os.remove(wav)
