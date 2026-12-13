"""Hover SFX: a short coffee gurgle (rising bubble pops plus a breath of steam). Writes art/gurgle.wav."""
import wave, numpy as np
SR = 44100
out = np.zeros(int(SR * 0.42))
rng = np.random.default_rng(7)
for start, f0, amp in [(0.00, 380, .9), (0.07, 520, .7), (0.13, 450, .8), (0.19, 640, .6), (0.24, 560, .45)]:
    t = np.arange(int(SR * 0.09)) / SR
    pop = np.sin(2 * np.pi * f0 * (t + 9 * t * t)) * np.exp(-t / 0.022) * (1 - np.exp(-t / 0.002))
    i = int(start * SR); out[i:i + len(pop)] += amp * pop
noise = np.convolve(rng.standard_normal(len(out)), np.ones(40) / 40, "same")  # crude lowpass
t = np.arange(len(out)) / SR
out += 0.5 * noise * np.exp(-((t - 0.16) / 0.11) ** 2)
fade = np.minimum(1, (len(out) - np.arange(len(out))) / (SR * 0.03))
out = out * fade / np.abs(out).max() * 0.5  # ponytail: fixed level, quiet UI sound
with wave.open("art/gurgle.wav", "wb") as w:
    w.setnchannels(1); w.setsampwidth(2); w.setframerate(SR)
    w.writeframes((out * 32767).astype("<i2").tobytes())
