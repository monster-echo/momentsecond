#!/usr/bin/env python3
"""时光一秒 100% 原创内置配乐过程化合成脚本（零第三方依赖，确定性输出）。

生成 4 首温暖治愈、可无缝循环的立体声 44.1kHz AAC (.m4a) 纯音乐：
  1. bgm_morning.m4a  — 清晨微光（免费）：C 大调拇指琴分解和弦 + 晨雾温暖铺底
  2. bgm_warm.m4a     — 暖阳木吉（免费）：G 大调指弹原声吉他泛音 + 柔和低音
  3. bgm_musicbox.m4a — 八音盒记忆（Pro）：F 大调三拍子钢片八音盒旋律
  4. bgm_dusk.m4a     — 晚风钢琴（Pro）：Eb 大调毛毡钢琴七和弦与弦乐呼吸铺底

所有曲谱、和声进行与音色包络均由苏州终北科技有限公司自行编写合成，享有完整著作权。
"""
from __future__ import annotations

from array import array
import math
import os
import shutil
import struct
import subprocess
import sys
import tempfile
import wave

SAMPLE_RATE = 44100
TWO_PI = 2.0 * math.pi
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RAWFILE_DIR = os.path.join(ROOT, "entry", "src", "main", "resources", "rawfile")


def midi_freq(midi: int) -> float:
    return 440.0 * (2.0 ** ((midi - 69) / 12.0))


def add_voice(
    left: array[float],
    right: array[float],
    start_sec: float,
    dur_sec: float,
    midi: int,
    amp: float,
    partials: list[tuple[float, float, float]],
    attack_sec: float = 0.012,
    pan: float = 0.0,
    detune_cents: float = 1.5,
) -> None:
    """Render a multi-partial acoustic note into stereo buffers.

    partials: list of (harmonic_ratio, relative_gain, decay_rate_per_sec)
    pan: -1.0 (left) .. +1.0 (right)
    """
    n_total = len(left)
    i0 = max(0, int(start_sec * SAMPLE_RATE))
    i1 = min(n_total, int((start_sec + dur_sec) * SAMPLE_RATE))
    if i1 <= i0:
        return

    base_f = midi_freq(midi)
    detune_ratio = 2.0 ** (detune_cents / 1200.0)
    pan_angle = (max(-1.0, min(1.0, pan)) + 1.0) * (math.pi * 0.25)
    gain_l = math.cos(pan_angle) * amp
    gain_r = math.sin(pan_angle) * amp

    inv_sr = 1.0 / SAMPLE_RATE
    attack_n = max(1, int(attack_sec * SAMPLE_RATE))
    release_n = max(1, int(min(0.08, dur_sec * 0.2) * SAMPLE_RATE))
    length = i1 - i0

    # Pre-render mono voice then pan + micro-chorus offset for stereo warmth
    chorus_samples = max(1, int(0.006 * SAMPLE_RATE))
    for k in range(length):
        t = k * inv_sr
        if k < attack_n:
            env = 0.5 * (1.0 - math.cos(math.pi * k / attack_n))
        else:
            env = 1.0
        rem = length - k
        if rem < release_n:
            env *= rem / release_n

        sample_l = 0.0
        sample_r = 0.0
        for ratio, pgain, decay in partials:
            p_env = pgain * math.exp(-decay * t)
            if p_env < 1e-4:
                continue
            phase = TWO_PI * base_f * ratio * t
            sample_l += p_env * math.sin(phase)
            sample_r += p_env * math.sin(phase * detune_ratio + 0.35)

        idx = i0 + k
        left[idx] += sample_l * env * gain_l
        r_idx = min(n_total - 1, idx + chorus_samples)
        right[r_idx] += sample_r * env * gain_r


def add_pad(
    left: array[float],
    right: array[float],
    start_sec: float,
    dur_sec: float,
    chord_midis: list[int],
    amp: float,
) -> None:
    """Warm breathing harmonic pad."""
    partials = [(1.0, 1.0, 0.18), (2.0, 0.28, 0.35), (3.0, 0.08, 0.55)]
    for idx, m in enumerate(chord_midis):
        pan = -0.35 + 0.7 * (idx / max(1, len(chord_midis) - 1))
        add_voice(
            left,
            right,
            start_sec,
            dur_sec,
            m,
            amp / max(1, len(chord_midis)) * 1.4,
            partials,
            attack_sec=min(0.45, dur_sec * 0.28),
            pan=pan,
            detune_cents=3.2,
        )


def finalize_and_write_wav(left: array[float], right: array[float], wav_path: str) -> None:
    """Apply gentle stereo feedback reverb, fade-in/out, soft limiter, and write 16-bit WAV."""
    n = len(left)
    # Two-tap gentle stereo cross-delay reverb for natural room air
    d1 = int(0.113 * SAMPLE_RATE)
    d2 = int(0.179 * SAMPLE_RATE)
    for i in range(n):
        if i >= d1:
            left[i] += right[i - d1] * 0.16
            right[i] += left[i - d1] * 0.16
        if i >= d2:
            left[i] += left[i - d2] * 0.09
            right[i] += right[i - d2] * 0.09

    fade_in = int(0.45 * SAMPLE_RATE)
    fade_out = int(1.2 * SAMPLE_RATE)
    peak = 1e-6
    for i in range(n):
        a = abs(left[i])
        b = abs(right[i])
        if a > peak:
            peak = a
        if b > peak:
            peak = b

    target_scale = 0.82 / peak
    pcm = bytearray(n * 4)
    for i in range(n):
        env = 1.0
        if i < fade_in:
            env = i / fade_in
        elif n - i < fade_out:
            env = (n - i) / fade_out
        lv = math.tanh(left[i] * target_scale * env * 1.08) * 0.92
        rv = math.tanh(right[i] * target_scale * env * 1.08) * 0.92
        li = max(-32767, min(32767, int(lv * 32767.0)))
        ri = max(-32767, min(32767, int(rv * 32767.0)))
        struct.pack_into("<hh", pcm, i * 4, li, ri)

    with wave.open(wav_path, "wb") as wf:
        wf.setnchannels(2)
        wf.setsampwidth(2)
        wf.setframerate(SAMPLE_RATE)
        wf.writeframes(pcm)


def encode_m4a(wav_path: str, m4a_path: str) -> None:
    os.makedirs(os.path.dirname(m4a_path), exist_ok=True)
    afconvert = "/usr/bin/afconvert"
    if os.path.exists(afconvert):
        subprocess.run(
            [afconvert, "-f", "m4af", "-d", "aac", "-b", "128000", wav_path, m4a_path],
            check=True,
        )
        return
    ffmpeg = shutil.which("ffmpeg")
    if ffmpeg:
        subprocess.run(
            [
                ffmpeg,
                "-v",
                "error",
                "-y",
                "-i",
                wav_path,
                "-ac",
                "2",
                "-ar",
                str(SAMPLE_RATE),
                "-c:a",
                "aac",
                "-b:a",
                "128k",
                "-movflags",
                "+faststart",
                m4a_path,
            ],
            check=True,
        )
        return
    raise RuntimeError("Neither /usr/bin/afconvert nor ffmpeg available to encode .m4a")


def build_morning() -> tuple[array[float], array[float]]:
    """清晨微光：96 BPM, 12 bars = 30.0s, C - G/B - Am7 - Fmaj7 kalimba + warm pad."""
    bpm = 96.0
    beat = 60.0 / bpm
    bars = 12
    dur = bars * 4 * beat
    n = int(dur * SAMPLE_RATE)
    left = array("d", [0.0]) * n
    right = array("d", [0.0]) * n

    kalimba = [(1.0, 1.0, 2.2), (2.0, 0.32, 4.5), (3.0, 0.12, 7.0), (5.95, 0.06, 16.0)]
    bell = [(1.0, 1.0, 1.6), (2.0, 0.42, 3.2), (4.0, 0.14, 6.5)]

    progression = [
        ([48, 55, 60, 64], [60, 64, 67, 72, 67, 64, 72, 71], [76, 74]),
        ([47, 55, 59, 62], [59, 62, 67, 71, 67, 62, 74, 71], [74, 71]),
        ([45, 52, 57, 60], [57, 60, 64, 69, 64, 60, 72, 69], [72, 69]),
        ([41, 48, 53, 57], [53, 57, 60, 65, 60, 57, 69, 67], [69, 72]),
    ]

    for bar in range(bars):
        t0 = bar * 4 * beat
        pad_notes, arp, top = progression[bar % len(progression)]
        add_pad(left, right, t0, 4 * beat, pad_notes, 0.20)
        for step, m in enumerate(arp):
            pan = -0.3 + 0.6 * ((step % 4) / 3.0)
            add_voice(left, right, t0 + step * 0.5 * beat, 1.2 * beat, m, 0.24, kalimba, 0.008, pan, 1.8)
        if bar >= 2:
            add_voice(left, right, t0 + 0.0 * beat, 1.8 * beat, top[0], 0.16, bell, 0.015, 0.18, 2.0)
            add_voice(left, right, t0 + 2.0 * beat, 1.8 * beat, top[1], 0.15, bell, 0.015, -0.18, 2.0)

    return left, right


def build_warm() -> tuple[array[float], array[float]]:
    """暖阳木吉：88 BPM, 12 bars = 32.7s, G - D/F# - Em7 - Cadd9 fingerstyle acoustic guitar."""
    bpm = 88.0
    beat = 60.0 / bpm
    bars = 12
    dur = bars * 4 * beat
    n = int(dur * SAMPLE_RATE)
    left = array("d", [0.0]) * n
    right = array("d", [0.0]) * n

    guitar = [
        (1.0, 1.0, 1.8),
        (2.0, 0.58, 2.9),
        (3.0, 0.30, 4.3),
        (4.0, 0.16, 6.2),
        (5.0, 0.08, 8.8),
    ]
    bass_tone = [(1.0, 1.0, 1.3), (2.0, 0.35, 2.6), (3.0, 0.10, 4.5)]

    # Travis-style fingerpicking pattern (8 eighth-notes per bar)
    chords = [
        (43, [55, 59, 62, 67, 59, 62, 71, 62]),  # G
        (42, [54, 57, 62, 66, 57, 62, 69, 62]),  # D/F#
        (40, [52, 55, 59, 64, 55, 59, 67, 59]),  # Em7
        (48, [55, 60, 62, 67, 60, 62, 69, 62]),  # Cadd9
    ]
    melody = [74, 71, 69, 67, 71, 69, 67, 64, 67, 69, 71, 74]

    for bar in range(bars):
        t0 = bar * 4 * beat
        bass_m, pick = chords[bar % len(chords)]
        add_voice(left, right, t0, 2.0 * beat, bass_m, 0.28, bass_tone, 0.009, -0.08, 1.0)
        add_voice(left, right, t0 + 2.0 * beat, 2.0 * beat, bass_m + 12, 0.20, bass_tone, 0.009, 0.05, 1.0)
        for step, m in enumerate(pick):
            swing = 0.015 * beat if (step % 2 == 1) else 0.0
            pan = -0.25 if step % 2 == 0 else 0.25
            add_voice(left, right, t0 + step * 0.5 * beat + swing, 1.15 * beat, m, 0.23, guitar, 0.006, pan, 2.0)
        if bar % 2 == 1:
            mel = melody[bar % len(melody)]
            add_voice(left, right, t0 + 1.5 * beat, 1.8 * beat, mel, 0.18, guitar, 0.010, 0.12, 1.5)

    return left, right


def build_musicbox() -> tuple[array[float], array[float]]:
    """八音盒记忆：108 BPM (3/4 waltz), 18 bars = 30.0s, F major celesta / music-box."""
    bpm = 108.0
    beat = 60.0 / bpm
    bars = 18
    dur = bars * 3 * beat
    n = int(dur * SAMPLE_RATE)
    left = array("d", [0.0]) * n
    right = array("d", [0.0]) * n

    # Music box metallic tine: fundamental + bright slightly inharmonic chime partial
    tine = [(1.0, 1.0, 1.9), (2.0, 0.25, 3.8), (4.02, 0.22, 6.8), (6.15, 0.07, 13.0)]
    warm_sub = [(1.0, 1.0, 1.4), (2.0, 0.22, 2.8)]

    waltz = [
        (53, 60, 65, [77, 76, 72]),  # F
        (52, 60, 67, [76, 72, 67]),  # C/E
        (50, 57, 65, [74, 72, 69]),  # Dm
        (48, 57, 65, [72, 69, 65]),  # F/C
        (46, 58, 62, [70, 72, 74]),  # Bb
        (48, 55, 60, [72, 76, 79]),  # C
    ]

    for bar in range(bars):
        t0 = bar * 3 * beat
        b0, b1, b2, mel = waltz[bar % len(waltz)]
        add_voice(left, right, t0, 2.6 * beat, b0, 0.22, warm_sub, 0.010, -0.22, 1.2)
        add_voice(left, right, t0 + 1.0 * beat, 1.6 * beat, b1, 0.19, tine, 0.005, -0.10, 1.8)
        add_voice(left, right, t0 + 2.0 * beat, 1.4 * beat, b2, 0.19, tine, 0.005, 0.10, 1.8)

        # Music-box melody in upper octave
        add_voice(left, right, t0 + 0.0 * beat, 1.8 * beat, mel[0], 0.26, tine, 0.004, 0.20, 2.2)
        if bar % 2 == 0:
            add_voice(left, right, t0 + 1.5 * beat, 1.2 * beat, mel[1], 0.20, tine, 0.004, 0.08, 2.2)
            add_voice(left, right, t0 + 2.25 * beat, 1.0 * beat, mel[2], 0.18, tine, 0.004, -0.08, 2.2)
        else:
            add_voice(left, right, t0 + 2.0 * beat, 1.4 * beat, mel[2], 0.22, tine, 0.004, -0.12, 2.2)

    return left, right


def build_dusk() -> tuple[array[float], array[float]]:
    """晚风钢琴：76 BPM, 10 bars = 31.6s, Eb major felt piano + warm strings pad."""
    bpm = 76.0
    beat = 60.0 / bpm
    bars = 10
    dur = bars * 4 * beat
    n = int(dur * SAMPLE_RATE)
    left = array("d", [0.0]) * n
    right = array("d", [0.0]) * n

    # Felt piano: soft attack, warm low harmonics, fast decay on bright partials
    felt_piano = [
        (1.0, 1.0, 1.15),
        (2.0, 0.42, 2.1),
        (3.0, 0.15, 3.4),
        (4.0, 0.05, 5.5),
    ]

    voicings = [
        ([39, 46, 55, 58, 62], [70, 67, 63, 62]),  # Ebmaj7
        ([38, 46, 53, 58, 62], [67, 65, 62, 58]),  # Bb/D
        ([36, 43, 51, 55, 58], [63, 67, 70, 67]),  # Cm7
        ([44, 51, 56, 60, 63], [68, 67, 63, 60]),  # Abmaj7
        ([41, 48, 53, 56, 60], [65, 67, 68, 70]),  # Fm7
    ]

    for bar in range(bars):
        t0 = bar * 4 * beat
        chord, phrase = voicings[bar % len(voicings)]
        add_pad(left, right, t0, 4 * beat, chord[1:4], 0.18)
        # Rolled felt piano chord
        for idx, m in enumerate(chord):
            pan = -0.3 + 0.15 * idx
            add_voice(left, right, t0 + idx * 0.045, 3.4 * beat, m, 0.21, felt_piano, 0.018, pan, 1.6)
        # Gentle right-hand evening motif
        for step, m in enumerate(phrase):
            add_voice(
                left,
                right,
                t0 + (step + 0.5) * 0.85 * beat,
                1.6 * beat,
                m,
                0.22,
                felt_piano,
                0.016,
                0.15 - 0.08 * step,
                1.8,
            )

    return left, right


TRACKS = [
    ("bgm_morning.m4a", "清晨微光", build_morning),
    ("bgm_warm.m4a", "暖阳木吉", build_warm),
    ("bgm_musicbox.m4a", "八音盒记忆", build_musicbox),
    ("bgm_dusk.m4a", "晚风钢琴", build_dusk),
]


def main() -> int:
    os.makedirs(RAWFILE_DIR, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="moment_bgm_") as tmpdir:
        for filename, title, builder in TRACKS:
            wav_path = os.path.join(tmpdir, filename.replace(".m4a", ".wav"))
            out_path = os.path.join(RAWFILE_DIR, filename)
            left, right = builder()
            finalize_and_write_wav(left, right, wav_path)
            encode_m4a(wav_path, out_path)
            secs = len(left) / SAMPLE_RATE
            kb = os.path.getsize(out_path) / 1024.0
            print(f"✅ {filename} ({title}): {secs:.1f}s, {kb:.0f} KB")
    return 0


if __name__ == "__main__":
    sys.exit(main())
