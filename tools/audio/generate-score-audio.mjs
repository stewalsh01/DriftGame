import { mkdirSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

const output = process.argv[2] ?? fileURLToPath(new URL('../../DriftGame/assets/audio/effects/score/', import.meta.url));
const sampleRate = 48000;
const tau = 2 * Math.PI;
const clamp = (x) => Math.max(0, Math.min(1, x));

function envelope(t, duration, attack, decay, release) {
  return clamp(t / attack) ** 2 * Math.exp(-t / decay) * clamp((duration - t) / release) ** 2;
}

function chime(t, frequency, duration) {
  if (t < 0 || t >= duration) return 0;
  const phase = tau * frequency * t;
  return envelope(t, duration, 0.006, 0.080, 0.06) * (Math.sin(phase) + 0.18 * Math.sin(2 * phase));
}

function writeCue(name, seconds, peak, synthesize) {
  const count = Math.round(seconds * sampleRate);
  const samples = Array.from({ length: count }, (_, i) => synthesize(i / sampleRate));
  const gain = peak / samples.reduce((max, value) => Math.max(max, Math.abs(value)), 0);
  const wav = Buffer.alloc(44 + count * 2);
  wav.write('RIFF', 0);
  wav.writeUInt32LE(wav.length - 8, 4);
  wav.write('WAVEfmt ', 8);
  wav.writeUInt32LE(16, 16);
  wav.writeUInt16LE(1, 20);
  wav.writeUInt16LE(1, 22);
  wav.writeUInt32LE(sampleRate, 24);
  wav.writeUInt32LE(sampleRate * 2, 28);
  wav.writeUInt16LE(2, 32);
  wav.writeUInt16LE(16, 34);
  wav.write('data', 36);
  wav.writeUInt32LE(count * 2, 40);
  for (let i = 0; i < count; i++) wav.writeInt16LE(Math.round(samples[i] * gain * 32767), 44 + i * 2);
  writeFileSync(join(output, `${name}.wav`), wav);
}

mkdirSync(output, { recursive: true });
writeCue('live_score', 0.036, 0.42, (t) => {
  const phase = tau * (1240 * t - 3800 * t * t);
  return envelope(t, 0.036, 0.0025, 0.007, 0.012) * (Math.sin(phase) + 0.23 * Math.sin(2 * phase));
});

writeCue('score_lost', 0.38, 0.54, (t) => {
  const phase = tau * (280 * t + 450 * (1 - Math.exp(-6 * t)) / 6);
  const sweep = Math.sin(phase) + 0.12 * Math.sin(1.5 * phase);
  const tail = chime(t - 0.11, 349.23, 0.27);
  return 0.80 * envelope(t, 0.32, 0.012, 0.075, 0.09) * sweep + 0.20 * tail;
});

writeCue('score_banked', 0.46, 0.60, (t) => {
  const impact = envelope(t, 0.10, 0.006, 0.028, 0.055) * Math.sin(tau * (160 * t - 260 * t * t));
  return 0.28 * impact + 0.68 * chime(t, 523.25, 0.20)
    + 0.59 * chime(t - 0.055, 659.25, 0.24) + 0.72 * chime(t - 0.115, 783.99, 0.345);
});
