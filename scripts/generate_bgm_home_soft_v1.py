"""Soft bright BGM for 拾星小宠 (v8).

Not sad-minor, not forced pop-major:
- C major pentatonic melody (C D E G A only)
- Open sus2 / add9 chords — no minor triads
- Sparse, mid-high, gentle; no long low drones
"""

from __future__ import annotations

import wave
from pathlib import Path

import numpy as np

SR = 44100
BPM = 98
BEAT = 60.0 / BPM
BARS = 16
BEATS_PER_BAR = 4
N = int(SR * BARS * BEATS_PER_BAR * BEAT)

# Open bright colors only (no Am/Em)
# voicings as interval sets from root: sus2 = 0,2,7 ; add9-ish = 0,4,7,14
ROOTS = {
    "C": 261.63,
    "G": 196.00,
    "F": 174.61,
    "D": 293.66,
}

# Prefer open, airy stacks (no minor thirds)
VOICINGS = {
    # Csus2 / Cadd9 open: C D G + high C/E
    "C": [0, 2, 7, 12, 16],
    # Gsus2: G A D
    "G": [0, 2, 7, 12, 14],
    # Fadd9: F G C A (soft)
    "F": [0, 2, 7, 11, 14],
    # Dsus2: D E A (bright lift, not minor)
    "D": [0, 2, 7, 12, 14],
}

# Soft bright loop — no vi/iii minor: C G F G | C F G C | C D F G | C G F C
PROGRESSION = [
    "C",
    "G",
    "F",
    "G",
    "C",
    "F",
    "G",
    "C",
    "C",
    "D",
    "F",
    "G",
    "C",
    "G",
    "F",
    "C",
]

C4 = 261.63


def midi_like(freq: float, semis: float) -> float:
    return freq * (2 ** (semis / 12.0))


def lift(freq: float, min_hz: float = 220.0) -> float:
    while freq < min_hz:
        freq *= 2.0
    return freq


def adsr(
    n: int,
    attack: float,
    decay: float,
    sustain_level: float,
    release: float,
    sr: int = SR,
) -> np.ndarray:
    env = np.zeros(n, dtype=np.float64)
    a = max(int(attack * sr), 1)
    d = max(int(decay * sr), 1)
    r = max(int(release * sr), 1)
    s = n - a - d - r
    if s < 0:
        total = a + d + r
        scale = n / max(total, 1)
        a = max(int(a * scale), 1)
        d = max(int(d * scale), 1)
        r = max(n - a - d, 1)
        s = 0
    env[:a] = np.linspace(0, 1, a, endpoint=False)
    env[a : a + d] = np.linspace(1, sustain_level, d, endpoint=False)
    if s > 0:
        env[a + d : a + d + s] = sustain_level
    env[a + d + s :] = np.linspace(sustain_level, 0, n - (a + d + s), endpoint=False)
    return env


def soft_tone(freq: float, n: int, bright: float = 0.42) -> np.ndarray:
    t = np.arange(n) / SR
    pitch = 1.0 + 0.0035 * np.exp(-t * 20.0)
    phase = 2 * np.pi * freq * pitch * t
    s = (
        1.00 * np.sin(phase)
        + bright * 0.30 * np.sin(2 * phase)
        + bright * 0.10 * np.sin(3 * phase)
        + bright * 0.04 * np.sin(4 * phase)
    )
    return s.astype(np.float64)


def soft_clip(x: np.ndarray, thr: float = 0.9) -> np.ndarray:
    return thr * np.tanh(x / thr)


def highpass(x: np.ndarray, alpha: float = 0.007) -> np.ndarray:
    y = np.zeros_like(x)
    prev_x = x[0]
    prev_y = 0.0
    c = 1.0 - alpha
    for i in range(len(x)):
        y[i] = c * (prev_y + x[i] - prev_x)
        prev_x = x[i]
        prev_y = y[i]
    return y


def add_stereo(
    left: np.ndarray,
    right: np.ndarray,
    s0: int,
    signal: np.ndarray,
    pan: float = 0.5,
) -> None:
    n = len(signal)
    if s0 >= len(left) or n <= 0:
        return
    n = min(n, len(left) - s0)
    sig = signal[:n]
    left[s0 : s0 + n] += sig * (1.0 - pan)
    right[s0 : s0 + n] += sig * pan


def main() -> None:
    left = np.zeros(N, dtype=np.float64)
    right = np.zeros(N, dtype=np.float64)

    bar_len = int(BEATS_PER_BAR * BEAT * SR)
    beat_len = int(BEAT * SR)

    # --- 1) Airy open chords (mid-high) ---
    for bi, name in enumerate(PROGRESSION):
        root = ROOTS[name]
        semis_list = VOICINGS[name]
        s0 = bi * bar_len
        n = min(int(bar_len * 0.93), N - s0)
        if n <= 0:
            continue
        chord = np.zeros(n, dtype=np.float64)
        for j, semis in enumerate(semis_list):
            f = lift(midi_like(root, semis))
            # keep body ~C4–A5
            if f < 260:
                f *= 2.0
            if f > 900:
                f *= 0.5
            amp = 0.38 if j < 2 else 0.24
            chord += soft_tone(f, n, bright=0.34) * amp
        env = adsr(n, attack=0.20, decay=0.35, sustain_level=0.48, release=0.42)
        t = np.linspace(0, 1, n, endpoint=False)
        env *= 0.94 + 0.06 * np.sin(np.pi * t)
        chord *= env * 0.10
        add_stereo(left, right, s0, chord, pan=0.48)

    # --- 2) Sparse bright arpeggio (quarter notes) ---
    # pick open tones from voicing: 0, 2, 3, 1 indices
    arp_pick = [0, 2, 3, 1]
    for bi, name in enumerate(PROGRESSION):
        root = ROOTS[name]
        semis_list = VOICINGS[name]
        for ei, pi in enumerate(arp_pick):
            s0 = bi * bar_len + ei * beat_len
            n = int(beat_len * 1.8)
            n = min(n, N - s0)
            if n <= 0:
                continue
            semis = semis_list[pi % len(semis_list)]
            f = lift(midi_like(root, semis) * 2.0)
            if f < 390:
                f *= 2.0
            if f > 1200:
                f *= 0.5
            note = soft_tone(f, n, bright=0.48)
            env = adsr(n, attack=0.025, decay=0.18, sustain_level=0.28, release=0.48)
            vel = 0.085 if ei in (0, 2) else 0.065
            note *= env * vel
            pan = 0.34 + 0.32 * (ei / 3.0)
            add_stereo(left, right, s0, note, pan=pan)

    # --- 3) Major-pentatonic melody (semis from C4): C D E G A only ---
    # 0=C, 2=D, 4=E, 7=G, 9=A, 12=C, 14=D, 16=E, 19=G, 21=A
    melody = [
        # phrase A — warm lift
        (0, 0, 12, 2),  # C5
        (0, 2, 16, 1),  # E5
        (0, 3, 19, 1),  # G5
        (1, 0, 16, 2),  # E5
        (1, 2, 12, 2),  # C5
        (2, 0, 9, 1),  # A4
        (2, 1, 12, 1),  # C5
        (2, 2, 14, 2),  # D5
        (3, 0, 16, 2),  # E5
        (3, 2, 12, 2),  # C5
        # phrase A'
        (4, 0, 12, 1),
        (4, 1, 14, 1),
        (4, 2, 16, 1),
        (4, 3, 19, 1),
        (5, 0, 21, 2),  # A5
        (5, 2, 19, 2),  # G5
        (6, 0, 16, 1),
        (6, 1, 14, 1),
        (6, 2, 12, 1),
        (6, 3, 9, 1),
        (7, 0, 12, 2),
        (7, 2, 16, 2),
        # phrase B — brighter ceiling, still soft
        (8, 0, 19, 2),  # G5
        (8, 2, 21, 1),  # A5
        (8, 3, 24, 1),  # C6 brief
        (9, 0, 21, 2),
        (9, 2, 19, 2),
        (10, 0, 16, 1),
        (10, 1, 19, 1),
        (10, 2, 16, 1),
        (10, 3, 14, 1),
        (11, 0, 12, 3),
        (11, 3, 16, 1),
        # resolve open and light
        (12, 0, 14, 2),  # D5
        (12, 2, 16, 2),  # E5
        (13, 0, 19, 2),  # G5
        (13, 2, 16, 2),  # E5
        (14, 0, 14, 1),
        (14, 1, 12, 1),
        (14, 2, 9, 1),
        (14, 3, 12, 1),
        (15, 0, 12, 3),  # land on C
        (15, 3, 16, 1),  # soft E into loop
    ]

    for bar, beat, semis, dur_beats in melody:
        s0 = int((bar * BEATS_PER_BAR + beat) * BEAT * SR)
        n = int(dur_beats * BEAT * SR * 0.93)
        if s0 >= N or n <= 0:
            continue
        n = min(n, N - s0)
        f = midi_like(C4, semis)
        if f < 300 and dur_beats >= 1.5:
            f *= 2.0
        lead = soft_tone(f, n, bright=0.55)
        env = adsr(n, attack=0.03, decay=0.16, sustain_level=0.42, release=0.38)
        lead *= env * 0.135
        add_stereo(left, right, s0, lead, pan=0.52)

    # --- 4) Very soft bar tick (high) ---
    for bi in range(BARS):
        s0 = bi * bar_len
        n = min(int(0.09 * SR), N - s0)
        if n <= 0:
            continue
        t = np.arange(n) / SR
        tick = (
            np.sin(2 * np.pi * 920 * t) + 0.28 * np.sin(2 * np.pi * 1380 * t)
        ) * np.exp(-t * 36.0)
        tick *= 0.013
        add_stereo(left, right, s0, tick, pan=0.5)

    # --- 5) Soft sparkle every 4 bars ---
    for bi in range(0, BARS, 4):
        s0 = bi * bar_len + int(1.0 * beat_len)
        n = min(int(0.5 * SR), N - s0)
        if n <= 0:
            continue
        t = np.arange(n) / SR
        f = 1568.0  # G6
        spark = (np.sin(2 * np.pi * f * t) + 0.22 * np.sin(2 * np.pi * f * 2 * t)) * np.exp(
            -t * 5.2
        )
        spark *= 0.026
        add_stereo(left, right, s0, spark, pan=0.58)

    left = highpass(left, alpha=0.007)
    right = highpass(right, alpha=0.007)

    peak = max(np.max(np.abs(left)), np.max(np.abs(right)), 1e-9)
    scale = 0.57 / peak
    left *= scale
    right *= scale
    left = soft_clip(left)
    right = soft_clip(right)

    cf = int(0.065 * SR)
    if cf < N:
        w = np.linspace(0, 1, cf)
        left[-cf:] = left[-cf:] * (1 - w) + left[:cf] * w
        right[-cf:] = right[-cf:] * (1 - w) + right[:cf] * w

    stereo = np.stack([left, right], axis=1)
    pcm = np.clip(stereo * 32767.0, -32768, 32767).astype(np.int16)

    out_dir = Path(__file__).resolve().parents[1] / "app" / "assets" / "audio" / "bgm"
    out_dir.mkdir(parents=True, exist_ok=True)
    out_path = out_dir / "bgm_home_gentle_loop_v8.wav"

    with wave.open(str(out_path), "wb") as wf:
        wf.setnchannels(2)
        wf.setsampwidth(2)
        wf.setframerate(SR)
        wf.writeframes(pcm.tobytes())

    print(f"Wrote: {out_path}")
    print(f"Duration: {N / SR:.1f}s  BPM: {BPM}  Bars: {BARS}")
    print(f"Peak: {max(np.max(np.abs(left)), np.max(np.abs(right))):.3f}")
    print(f"Size: {out_path.stat().st_size / 1024:.0f} KB")


if __name__ == "__main__":
    main()
