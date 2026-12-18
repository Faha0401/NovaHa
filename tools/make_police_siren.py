#!/usr/bin/env python3
"""Synthesise the police car's audio (Cyt's special calls the car in).

Two 48 kHz / 16-bit / mono PCM WAVs, both peak-normalised to -3 dBFS so the
3D player's unit_size / distance attenuation do the mixing rather than the
files themselves (the old `P2/police.wav` was stereo, 44.1 kHz, 11.2 s and
peaked at only -12 dBFS, which is why the siren was quiet, un-panned and
stayed behind at the spawn point after the car had driven away):

  assets/audio/sfx/sfx_police_siren.wav
      2.40 s seamless two-tone "hi-lo" (wee-woo) loop that rides on the car
      as an AudioStreamPlayer3D. 990 Hz / 660 Hz alternating every 0.30 s
      (297 and 198 whole cycles per tone, so tone switches are phase exact),
      each tone an equal-RMS horn-like harmonic stack with a short
      raised-cosine attack/release so the loop point and the tone switches
      are click-free.

  assets/audio/sfx/sfx_police_car_launch.wav
      1.10 s one-shot "whoop" burst for the spawn point: rising siren sweep
      (480 -> 1320 -> 900 Hz) layered over a low engine rev, road-noise
      hiss and a thump. Played once via Sfx.play_at at the car's spawn
      position; the loop above takes over as the car drives.

Run:
  python tools/make_police_siren.py

Then (re)import in Godot so the .import files / sample cache are refreshed:
  godot --headless --path . --import
"""

from pathlib import Path
import wave

import numpy as np

RATE = 48000
PEAK_DB = -3.0
OUT_DIR = Path(__file__).resolve().parent.parent / "assets" / "audio" / "sfx"

# --- siren loop -----------------------------------------------------------------
SIREN_HI_HZ = 990.0
SIREN_LO_HZ = 660.0
SIREN_TONE_S = 0.30
SIREN_PAIRS = 4                      # 4 x (hi + lo) = 2.40 s loop
SIREN_EDGE_S = 0.008                 # raised-cosine ramp at every tone edge
# Horn-like harmonic stack: fundamental + 5 partials, 1/k^1.3 roll-off.
HARMONICS = tuple(1.0 / (k ** 1.30) for k in range(1, 7))


def _norm_peak(x: np.ndarray, peak_db: float = PEAK_DB) -> np.ndarray:
    peak = float(np.max(np.abs(x)))
    if peak <= 0.0:
        return x
    return x * ((10.0 ** (peak_db / 20.0)) / peak)


def _tone_stack(freq: float, dur: float, drive: float = 1.6) -> np.ndarray:
    """One siren tone: harmonic stack + soft tanh bite, equal-RMS normalised."""
    n = int(round(RATE * dur))
    t = np.arange(n, dtype=np.float64) / RATE
    x = np.zeros(n)
    for k, amp in enumerate(HARMONICS, start=1):
        x += amp * np.sin(2.0 * np.pi * k * freq * t)
    x = np.tanh(drive * x / np.max(np.abs(x)))     # horn-like bite
    x /= np.sqrt(np.mean(x * x))                    # equal loudness hi vs lo
    return x


def build_siren_loop() -> np.ndarray:
    edges = int(round(RATE * SIREN_EDGE_S))
    ramp = 0.5 - 0.5 * np.cos(np.linspace(0.0, np.pi, edges))
    parts = []
    for _ in range(SIREN_PAIRS):
        for freq in (SIREN_HI_HZ, SIREN_LO_HZ):
            tone = _tone_stack(freq, SIREN_TONE_S)
            n = len(tone)
            env = np.ones(n)
            env[:edges] = ramp
            env[-edges:] = ramp[::-1]
            tone *= env
            parts.append(tone)
    loop = np.concatenate(parts)
    # No master fade: the loop is seamless (every tone edge already ramps to
    # zero, and the boundary is tone-end -> tone-start like any other switch).
    return _norm_peak(loop)


# --- launch "whoop" burst -------------------------------------------------------
LAUNCH_DUR_S = 1.10


def build_launch() -> np.ndarray:
    n = int(round(RATE * LAUNCH_DUR_S))
    t = np.arange(n, dtype=np.float64) / RATE
    out = np.zeros(n)

    # 1) Siren whoop: 480 -> 1320 Hz over 0.50 s, then a short fall to 900 Hz
    #    so it reads as the opening of a wail and hands over to the loop.
    freq = np.empty(n)
    rise = t < 0.50
    freq[rise] = 480.0 * (1320.0 / 480.0) ** (t[rise] / 0.50)
    fall_t = np.clip((t[~rise] - 0.50) / 0.60, 0.0, 1.0)
    freq[~rise] = 1320.0 * (900.0 / 1320.0) ** fall_t
    phase = 2.0 * np.pi * np.cumsum(freq) / RATE
    whoop = np.zeros(n)
    for k, amp in enumerate(HARMONICS, start=1):
        whoop += amp * np.sin(k * phase)
    whoop = np.tanh(1.7 * whoop / np.max(np.abs(whoop)))
    wenv = np.minimum(1.0, t / 0.012) * (0.55 + 0.45 * np.clip(t / 0.42, 0.0, 1.0))
    f0 = int(round(0.96 * RATE))
    wenv[f0:] *= 0.5 + 0.5 * np.cos(np.linspace(0.0, np.pi, n - f0))
    whoop *= wenv
    out += 0.82 * whoop / np.max(np.abs(whoop))

    # 2) Engine rev: 48 -> 98 -> 68 Hz growl with harmonics.
    fe = np.where(
        t < 0.18,
        48.0 + (98.0 - 48.0) * (t / 0.18) ** 0.6,
        98.0 + (68.0 - 98.0) * np.clip((t - 0.18) / 0.75, 0.0, 1.0) ** 0.8,
    )
    eph = 2.0 * np.pi * np.cumsum(fe) / RATE
    eng = np.zeros(n)
    for k in range(1, 7):
        eng += (1.0 / k ** 1.1) * np.sin(k * eph + 0.11 * k)
    eng = np.tanh(1.4 * eng / np.max(np.abs(eng)))
    egenv = np.minimum(1.0, t / 0.03) * np.exp(-np.clip(t - 0.18, 0.0, None) * 2.6)
    eng *= egenv
    out += 0.55 * eng / np.max(np.abs(eng))

    # 3) Road / tire noise burst (band-limited 220-3800 Hz, decaying).
    rng = np.random.default_rng(20261218)
    spec = np.fft.rfft(rng.normal(0.0, 1.0, n))
    f = np.fft.rfftfreq(n, 1.0 / RATE)
    band = ((f > 220.0) & (f < 3800.0)).astype(np.float64)
    # Soft band edges so the burst has no ringing from the brick-wall mask.
    band = np.convolve(band, np.ones(129) / 129.0, mode="same")
    noise = np.fft.irfft(spec * band, n)
    noise /= np.max(np.abs(noise))
    nenv = np.minimum(1.0, t / 0.05) * np.exp(-np.clip(t - 0.10, 0.0, None) * 3.2)
    out += 0.16 * noise * nenv

    # 4) Low thump at spawn (engine kick under the whoop).
    thump = np.sin(2.0 * np.pi * 70.0 * t) * np.minimum(1.0, t / 0.002) * np.exp(-t * 18.0)
    out += 0.32 * thump

    # Final safety fades so the one-shot starts and ends at digital silence.
    fi = int(round(0.003 * RATE))
    fo = int(round(0.030 * RATE))
    out[:fi] *= np.linspace(0.0, 1.0, fi)
    out[-fo:] *= 0.5 + 0.5 * np.cos(np.linspace(0.0, np.pi, fo))
    return _norm_peak(out)


def write_wav(path: Path, samples: np.ndarray) -> None:
    pcm = np.rint(np.clip(samples, -1.0, 1.0) * 32767.0).astype("<i2")
    with wave.open(str(path), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(pcm.tobytes())
    peak = float(np.max(np.abs(samples)))
    rms = float(np.sqrt(np.mean(samples * samples)))
    print(
        "wrote %s: %.3f s, %d frames, peak %.2f dBFS, rms %.2f dBFS, %d bytes"
        % (
            path.name,
            len(samples) / float(RATE),
            len(samples),
            20.0 * np.log10(max(peak, 1e-12)),
            20.0 * np.log10(max(rms, 1e-12)),
            len(pcm) * 2,
        )
    )


def _report_loop(loop: np.ndarray) -> None:
    """Sanity check the loop: seam continuity + alternating hi/lo tones."""
    seam = abs(float(loop[0] - loop[-1]))
    print("siren seam |y[0]-y[-1]| = %.6f (digital silence expected)" % seam)
    seg = int(round(RATE * SIREN_TONE_S))
    for i in range(SIREN_PAIRS * 2):
        chunk = loop[i * seg:(i + 1) * seg]
        spec = np.abs(np.fft.rfft(chunk * np.hanning(len(chunk))))
        freqs = np.fft.rfftfreq(len(chunk), 1.0 / RATE)
        top = float(freqs[int(np.argmax(spec))])
        want = SIREN_HI_HZ if i % 2 == 0 else SIREN_LO_HZ
        print(
            "  tone %d: %6.1f Hz (want %6.1f), rms %.2f dBFS %s"
            % (i, top, want, 20.0 * np.log10(np.sqrt(np.mean(chunk * chunk))), "OK" if abs(top - want) < 5.0 else "MISMATCH")
        )


def main() -> None:
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    siren = build_siren_loop()
    write_wav(OUT_DIR / "sfx_police_siren.wav", siren)
    _report_loop(siren)
    write_wav(OUT_DIR / "sfx_police_car_launch.wav", build_launch())


if __name__ == "__main__":
    main()
