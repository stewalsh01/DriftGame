import { createHash } from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

// Run with --production to regenerate the game banks, or pass an audition output directory.
const sampleRate = 48000;
const rate = sampleRate * 2;
const tau = Math.PI * 2;
const layerNames = ['Engine', 'Exhaust', 'Turbo', 'Transmission'];
const duration = 24;
const rngSeed = 164937;

const profiles = {
  rx7: {
    folder: 'Mazda RX-7', idle: 960, top: 8500, cycle: 3,
    firing: [1.01, .94, 1.035, .96, 1.025, .95],
    runnerMs: [1.82, 2.26, 1.89, 2.2, 1.85, 2.32],
    // Each resonator is [centre frequency, decay time in seconds, gain].
    exhaustModes: [[71, .022, .45], [121, .011, .36], [232, .006, .31], [418, .004, .25], [727, .0028, .26], [1160, .002, .19], [1830, .0014, .14]],
    engineModes: [[139, .009, .20], [287, .006, .23], [516, .004, .18], [913, .0028, .18], [1530, .0015, .15]],
    pulseFastMs: .34, pulseSlowMs: 2.1, reflection: .23, idleWander: 13,
    body: .60, exhaust: 1.05, highBite: 1.3, highLoadGrowl: .08, idleWeight: .05, intake: .17,
    turboHz: 960, turboRange: 2280, turboLevel: .29, blowoffLevel: .46, blowoffTail: .21,
    reverseWhine: .040, shiftLevel: .105,
  },
  brz: {
    folder: 'Subaru BRZ', idle: 820, top: 7750, cycle: 2,
    firing: [1.13, .77, 1.04, .85],
    runnerMs: [1.16, 3.75, 1.62, 4.12],
    exhaustModes: [[52, .033, .63], [86, .021, .51], [146, .013, .43], [267, .008, .29], [473, .004, .20], [825, .0026, .18], [1390, .0018, .11]],
    engineModes: [[110, .012, .29], [236, .008, .22], [399, .005, .21], [754, .003, .13], [1260, .0022, .11]],
    pulseFastMs: .56, pulseSlowMs: 3.5, reflection: .35, idleWander: 22,
    body: .83, exhaust: 1.17, highBite: .92, highLoadGrowl: .95, idleWeight: .72, intake: .15,
    turboHz: 770, turboRange: 1910, turboLevel: .66, blowoffLevel: .71, blowoffTail: .24,
    reverseWhine: .126, shiftLevel: .11,
  },
};

// Seconds, fraction of idle-to-redline RPM, throttle, backward speed in m/s.
const driving = [
  [0,0,.03,0], [1.75,0,.05,0], [2.28,.05,.22,0], [2.85,.13,.66,0],
  [3.65,.43,.91,0], [4.68,.78,1,0], [4.77,.79,.07,0], [4.96,.53,.26,0],
  [5.08,.54,.88,0], [6.22,.84,.99,0], [6.32,.85,.08,0], [6.49,.62,.23,0],
  [6.64,.63,.94,0], [7.82,.91,1,0], [8.52,.99,.96,0], [8.73,.98,.03,0],
  [9.25,.84,.02,0], [10.25,.64,.03,0], [11.3,.49,.05,0], [11.63,.65,.38,0],
  [11.9,.56,.11,0], [12.73,.43,.45,0], [13.52,.65,.97,0], [14.85,.92,.99,0],
  [15.03,.91,.02,0], [15.67,.67,.02,0], [17.12,.23,.02,0], [18.06,0,.03,0],
  [18.59,0,.03,0], [19.10,.055,.16,.35], [19.65,.12,.34,1.3], [20.44,.22,.52,3.2],
  [21.37,.29,.43,4.7], [21.83,.24,.05,4.2], [22.43,.13,.02,2.4], [23.07,.03,.02,.4],
  [23.38,0,.03,0], [24,0,.03,0],
];
const shifts = [4.77, 6.32, 11.59, 18.59];
const clamp = (x, lo = 0, hi = 1) => Math.min(hi, Math.max(lo, x));
const mix = (a, b, x) => a + (b - a) * x;
const ease = x => x * x * (3 - 2 * x);
const gainDb = db => 10 ** (db / 20);
const dbfs = amplitude => 20 * Math.log10(Math.max(amplitude, 1e-12));
const decay = seconds => Math.exp(-1 / (rate * seconds));
const lowpass = hz => -Math.expm1(-tau * hz / rate);

function makeNoise(seed) {
  let state = seed | 0;
  return () => {
    state ^= state << 13;
    state ^= state >>> 17;
    state ^= state << 5;
    return (state >>> 0) / 2147483648 - 1;
  };
}

function resonators(modes) {
  return modes.map(([hz, seconds, gain]) => {
    const radius = decay(seconds);
    return { a: 2 * radius * Math.cos(tau * hz / rate), b: -radius * radius,
      gain: gain * Math.sin(tau * hz / rate), previous: 0, older: 0 };
  });
}
function excite(bank, impulse) {
  let value = 0;
  for (const mode of bank) {
    const next = impulse * mode.gain + mode.a * mode.previous + mode.b * mode.older;
    mode.older = mode.previous;
    mode.previous = next;
    value += next;
  }
  return value;
}

function render(car, seconds, steady = null) {
  const count = Math.round(seconds * rate);
  const layers = layerNames.map(() => [new Float32Array(count), new Float32Array(count)]);
  const noise = makeNoise(rngSeed + car.idle);
  const pipe = resonators(car.exhaustModes);
  const block = resonators(car.engineModes);
  const gearbox = resonators([[119,.046,.73],[234,.022,.49],[421,.012,.29],[910,.004,.12]]);
  const delayLine = new Float32Array(4096);
  const stereoDelay = new Float32Array(512);
  const runnerFrames = car.runnerMs.map(delay => Math.round(delay * rate / 1000));
  const reflectionFrames = Math.round((car.cycle === 3 ? 5.2 : 6.7) * rate / 1000);

  const swift = decay(car.pulseFastMs / 1000);
  const lingering = decay(car.pulseSlowMs / 1000);
  const clickDecay = decay(.0013);
  const airSmoothing = lowpass(3100);
  const ventSmoothing = lowpass(7200);
  const airFloor = lowpass(490);
  const dcSmoothing = lowpass(19);
  const pressureUp = decay(.23);
  const pressureDown = decay(.42);
  const ventDecay = decay(car.blowoffTail);
  const ventAttack = lowpass(100);
  const loadSmooth = lowpass(11);
  const engineLowPass = lowpass(3600);
  const exhaustLowPass = lowpass(car.cycle === 3 ? 6300 : 5100);

  let cursor = 0, shift = 0, engineCycle = 0, firingIndex = 0, nextFiring = 0;
  let load = steady?.load ?? .03, pressure = steady?.boost ?? 0, vent = 0, turboPhase = 0, whinePhase = 0, ventPhase = 0;
  let ventAmplitude = 0;
  let fast = 0, slow = 0, click = 0, previousPedal = load, air = 0, hiss = 0, airLow = 0;
  let engineTone = 0, exhaustTone = 0, engineDc = 0, exhaustDc = 0, shiftLevel = 0;
  let noiseEnvelope = 0, slowJitter = 0;

  for (let i = 0; i < count; i++) {
    const time = i / rate;
    while (cursor + 1 < driving.length - 1 && time > driving[cursor + 1][0]) cursor++;
    const [start, rpm0, pedal0, reverse0] = driving[cursor];
    const [end, rpm1, pedal1, reverse1] = driving[cursor + 1];
    const progress = clamp((time - start) / (end - start));
    // Keep the acceleration ramps continuous without making the engine dwell at each waypoint.
    const rpmProgress = mix(progress, ease(progress), .27);
    const pedal = steady?.load ?? mix(pedal0, pedal1, ease(progress));
    const reverse = steady ? (steady.reverse ?? 0) : mix(reverse0, reverse1, progress);
    const rev = mix(rpm0, rpm1, rpmProgress);
    const white = noise();
    slowJitter += .00048 * (white - slowJitter);
    const wander = steady ? 0 : car.idleWander * (1 - .85 * rev) *
      (.66 * Math.sin(tau * 2.17 * time) + .32 * Math.sin(tau * .79 * time) + 2.3 * slowJitter);
    const rpm = steady?.rpm ?? mix(car.idle, car.top, rev) + wander;
    const rpmFraction = clamp((rpm - car.idle) / (car.top - car.idle));
    load += (pedal - load) * loadSmooth;

    if (i === steady?.ventFrame) vent = .8;
    const drain = pedal < .34 && previousPedal >= .34 && pressure > .29;
    if (drain) {
      vent = Math.max(vent, pressure ** .7);
      pressure *= .51;
    }
    previousPedal = pedal;
    const targetPressure = steady?.boost ?? (reverse > 0 ? 0 : clamp((rpmFraction - .19) * 1.6) * load ** 1.5);
    pressure = targetPressure + (pressure - targetPressure) * (targetPressure > pressure ? pressureUp : pressureDown);
    vent *= ventDecay;
    ventAmplitude += ventAttack * (vent - ventAmplitude);

    let ignition = 0;
    if (engineCycle >= nextFiring) {
      const index = firingIndex % car.firing.length;
      const variation = steady ? 1 : 1 + .052 * white;
      ignition = car.firing[index] * variation * (.54 + .67 * load);
      const runner = runnerFrames[index];
      delayLine[(i + runner) & 4095] += ignition;
      delayLine[(i + runner + reflectionFrames) & 4095] -= ignition * car.reflection;
      firingIndex++;
      nextFiring = firingIndex * .5;
    }
    engineCycle += rpm / (60 * rate);

    const pulse = delayLine[i & 4095];
    delayLine[i & 4095] = 0;
    fast = fast * swift + pulse;
    slow = slow * lingering + pulse;
    click = click * clickDecay + ignition;
    air += airSmoothing * (white - air);
    hiss += ventSmoothing * (white - hiss);
    airLow += airFloor * (air - airLow);
    noiseEnvelope = Math.min(1.0, noiseEnvelope * .9992 + Math.abs(ignition) * .46);
    const airBand = air - airLow;
    const bite = (.23 + .66 * load) * (.44 + .90 * rpmFraction) * car.highBite;

    const engineRaw = excite(block, ignition) * (.42 + bite * .21) +
      .025 * click + airBand * noiseEnvelope * car.intake * (.40 + bite);
    const exhaustRaw = excite(pipe, pulse) * (.67 + .25 * load) +
      (slow - fast) * (.10 + .09 * load) +
      airBand * noiseEnvelope * bite * .15;
    engineTone += engineLowPass * (engineRaw - engineTone);
    exhaustTone += exhaustLowPass * (exhaustRaw - exhaustTone);
    engineDc += dcSmoothing * (engineTone - engineDc);
    exhaustDc += dcSmoothing * (exhaustTone - exhaustDc);

    turboPhase = (turboPhase + (car.turboHz + car.turboRange * pressure) / rate) % 1;
    ventPhase = (ventPhase + (410 + 260 * vent) / rate) % 1;
    const spool = pressure ** 1.4 * (airBand * .97 +
      .17 * Math.sin(tau * turboPhase + 3.1 * airBand) + .042 * Math.sin(tau * turboPhase * 2));
    const release = Math.min(1, ventAmplitude * 1.25) * (hiss - airLow) *
      (.72 + .24 * Math.sin(tau * ventPhase)) * car.blowoffLevel;
    const turbo = spool * car.turboLevel + release;

    let gearImpulse = 0;
    if (!steady && time >= (shifts[shift] ?? Infinity)) {
      gearImpulse = shift === 3 ? .67 : 1;
      shiftLevel = 1;
      shift++;
    }
    if (i === steady?.shiftFrame) {
      gearImpulse = 1;
      shiftLevel = 1;
    }
    shiftLevel *= .9993;
    whinePhase = (whinePhase + (104 + 56 * reverse) / rate) % 1;
    const whine = clamp(reverse / 1.5) * (.57 + .43 * load) * car.reverseWhine *
      (.74 * Math.sin(tau * whinePhase + airBand * .8) +
       .20 * Math.sin(tau * whinePhase * 2) + .42 * airBand);
    const transmission = excite(gearbox, gearImpulse) * car.shiftLevel +
      shiftLevel * airBand * .034 + whine;

    const idleBody = car.idleWeight * (1 - ease(clamp(rpmFraction / .32)));
    const growl = 1 + idleBody + car.highLoadGrowl * ease(rpmFraction) * load;
    const exhaust = (exhaustTone - exhaustDc) * car.exhaust * growl;
    const engine = (engineTone - engineDc) * car.body;
    stereoDelay[i & 511] = exhaust;
    const side = (exhaust - stereoDelay[(i - 43) & 511]) * .075;
    const airSide = steady ? 0 : airBand * (pressure * .007 + ventAmplitude * .014);
    layers[0][0][i] = engine * 1.012;
    layers[0][1][i] = engine * .988;
    layers[1][0][i] = exhaust + side;
    layers[1][1][i] = exhaust - side;
    layers[2][0][i] = turbo + airSide;
    layers[2][1][i] = turbo - airSide;
    layers[3][0][i] = transmission * .94;
    layers[3][1][i] = transmission * 1.06;
  }
  return layers.map(layer => layer.map(downsample));
}

// Low-pass the oversampled signal before reducing to 48 kHz.
const kernel = [];
for (let tap = -16; tap <= 16; tap++) {
  const sinc = tap === 0 ? .45 : Math.sin(Math.PI * .45 * tap) / (Math.PI * tap);
  const window = .42 + .5 * Math.cos(Math.PI * tap / 16) + .08 * Math.cos(tau * tap / 16);
  kernel.push(sinc * window);
}
const kernelSum = kernel.reduce((a, b) => a + b, 0);
function downsample(input) {
  const output = new Float32Array(Math.floor(input.length / 2));
  for (let i = 0; i < output.length; i++) {
    let value = 0;
    const base = i * 2 - 16;
    for (let j = 0; j < kernel.length; j++) value += (input[base + j] ?? 0) * kernel[j];
    output[i] = value / kernelSum;
  }
  return output;
}

function combine(layers) {
  return [0, 1].map(channel => {
    const sum = new Float32Array(layers[0][channel].length);
    for (const layer of layers) for (let i = 0; i < sum.length; i++) sum[i] += layer[channel][i];
    return sum;
  });
}

function peakOf(channels) {
  let peak = 0;
  for (const channel of channels) for (const value of channel) peak = Math.max(peak, Math.abs(value));
  return peak;
}
function fadeEnds(channels) {
  for (const channel of channels) {
    const rise = .075 * sampleRate;
    const fall = .19 * sampleRate;
    for (let i = 0; i < rise; i++) channel[i] *= ease(i / rise);
    for (let i = 0; i < fall; i++) channel[channel.length - 1 - i] *= ease(i / fall);
  }
}

// Smooth a few exceptional peaks so the whole audition is not held down by one exhaust resonance.
function softenMixPeaks(layers) {
  const full = combine(layers);
  const frames = full[0].length;
  const stride = 480;
  const blocks = new Float32Array(Math.ceil(frames / stride) + 1);
  const softCeiling = peakOf(full) * .68;
  for (let i = 0; i < frames; i++) {
    const block = Math.floor(i / stride);
    blocks[block] = Math.max(blocks[block], Math.abs(full[0][i]), Math.abs(full[1][i]));
  }
  let smoothGain = 1;
  for (let i = 0; i < frames; i++) {
    const block = Math.floor(i / stride);
    const cap = Math.max(blocks[block], blocks[block + 1]);
    const target = cap > softCeiling ? (softCeiling / cap) ** .68 : 1;
    smoothGain += (target - smoothGain) * (target < smoothGain ? .012 : .00017);
    for (const layer of layers) for (const channel of layer) channel[i] *= smoothGain;
  }
}

function wav24(file, channels, gain) {
  const frames = channels[0].length;
  const bytes = frames * 6;
  const out = Buffer.alloc(44 + bytes);
  out.write('RIFF', 0); out.writeUInt32LE(36 + bytes, 4); out.write('WAVEfmt ', 8);
  out.writeUInt32LE(16, 16); out.writeUInt16LE(1, 20); out.writeUInt16LE(2, 22);
  out.writeUInt32LE(sampleRate, 24); out.writeUInt32LE(sampleRate * 6, 28);
  out.writeUInt16LE(6, 32); out.writeUInt16LE(24, 34);
  out.write('data', 36); out.writeUInt32LE(bytes, 40);
  const dither = makeNoise(rngSeed);
  let byte = 44;
  for (let i = 0; i < frames; i++) {
    for (const channel of channels) {
      const value = channel[i] * gain;
      if (!Number.isFinite(value) || Math.abs(value) >= 1) throw Error('Invalid sample in ' + file);
      const integer = Math.round(value * 8388607 + .45 * (dither() - dither()));
      out.writeIntLE(integer, byte, 3);
      byte += 3;
    }
  }
  fs.writeFileSync(file, out);
  console.log(path.basename(file) + ' · ' + (frames / sampleRate).toFixed(3) + ' s · peak ' +
    dbfs(peakOf(channels) * gain).toFixed(2) + ' dBFS');
}

// Match whole firing cycles and crossfade the periodic boundary after filter warmup.
function renderLoops(car, controls, periodSeconds) {
  const cycleFrames = periodSeconds * sampleRate;
  const frames = Math.round(cycleFrames * Math.round(1.5 * sampleRate / cycleFrames));
  const overlap = Math.round(cycleFrames * Math.max(1, Math.round(.15 * sampleRate / cycleFrames)));
  const start = Math.round(cycleFrames * Math.ceil(2 * sampleRate / cycleFrames));
  const layers = render(car, (start + frames + overlap + 8) / sampleRate, controls);
  return layers.map(layer => layer.map(channel => {
    const result = channel.slice(start, start + frames);
    for (let i = 0; i < overlap; i++) result[i] = mix(channel[start + frames + i], result[i], ease(i / overlap));
    return result;
  }));
}

function makeLoop(car, rpm, load) {
  return combine(renderLoops(car, { rpm, load }, 60 * car.cycle / rpm));
}

const banks = {
  rx7: { folder: 'mazda_rx7', rpms: [900, 1400, 2100, 3100, 4300, 5600, 6900, 8400] },
  brz: { folder: 'subaru_brz', rpms: [850, 1350, 2050, 3000, 4150, 5400, 6600, 7800] },
};

function writeProductionWav(project, folder, name, channels, gain, loop) {
  const resource = 'res://DriftGame/assets/audio/engine/' + folder + '/' + name + '.wav';
  const file = path.join(project, resource.slice(6));
  const imported = 'res://.godot/imported/' + name + '.wav-' +
    createHash('md5').update(resource).digest('hex') + '.sample';
  // Godot mixes 16-bit PCM natively. Apply dither only when quantizing the rendered samples.
  const frames = channels[0].length;
  const bytes = frames * 4;
  const wav = Buffer.alloc(44 + bytes);
  wav.write('RIFF', 0); wav.writeUInt32LE(36 + bytes, 4); wav.write('WAVEfmt ', 8);
  wav.writeUInt32LE(16, 16); wav.writeUInt16LE(1, 20); wav.writeUInt16LE(2, 22);
  wav.writeUInt32LE(sampleRate, 24); wav.writeUInt32LE(sampleRate * 4, 28);
  wav.writeUInt16LE(4, 32); wav.writeUInt16LE(16, 34);
  wav.write('data', 36); wav.writeUInt32LE(bytes, 40);
  const dither = makeNoise(rngSeed);
  for (let frame = 0; frame < frames; frame++) {
    for (let channel = 0; channel < 2; channel++) {
      const sample = channels[channel][frame] * gain;
      if (!Number.isFinite(sample) || Math.abs(sample) >= 1) throw Error('Invalid sample in ' + name);
      wav.writeInt16LE(Math.round(sample * 32767 + .45 * (dither() - dither())), 44 + frame * 4 + channel * 2);
    }
  }
  const sidecar = file + '.import';
  const existing = fs.existsSync(sidecar) ? fs.readFileSync(sidecar, 'utf8') : '';
  const uid = existing.match(/^uid="[^"]+"$/m)?.[0];
  fs.writeFileSync(file, wav);
  fs.writeFileSync(sidecar, [
    '[remap]', '', 'importer="wav"', 'type="AudioStreamWAV"', ...(uid ? [uid] : []),
    'path="' + imported + '"', '', '[deps]', '', 'source_file="' + resource + '"',
    'dest_files=["' + imported + '"]', '', '[params]', '',
    'force/8_bit=false', 'force/mono=false', 'force/max_rate=false', 'force/max_rate_hz=44100',
    'edit/trim=false', 'edit/normalize=false', 'edit/loop_mode=' + (loop ? '2' : '1'),
    'edit/loop_begin=0', 'edit/loop_end=-1', 'compress/mode=0', '',
  ].join('\n'));
  return resource;
}

function writeBank(project, car, bank) {
  const output = path.join(project, 'DriftGame/assets/audio/engine', bank.folder);
  fs.mkdirSync(output, { recursive: true });

  const reference = render(car, duration);
  for (const layer of reference) fadeEnds(layer);
  softenMixPeaks(reference);
  // The loudest stock camera applies 1.8x. Keep its mix below the audition level with room for tyres.
  const referenceGain = gainDb(-3) / Math.max(peakOf(combine(reference)), ...reference.map(peakOf)) * .48;
  const groups = { engine_on: [], engine_off: [], exhaust_on: [], exhaust_off: [] };
  for (const rpm of bank.rpms) {
    for (const [suffix, load] of [['on', .93], ['off', .045]]) {
      const [engine, exhaust] = renderLoops(car, { rpm, load }, 60 * car.cycle / rpm);
      groups['engine_' + suffix].push({ rpm, channels: engine });
      groups['exhaust_' + suffix].push({ rpm, channels: exhaust });
    }
  }
  const resources = new Map();
  const profile = ['rpms = PackedFloat32Array(' + bank.rpms.join(', ') + ')'];
  const add = (name, channels, gain, loop) => {
    resources.set(name, writeProductionWav(project, bank.folder, name, channels, gain, loop));
    return 'ExtResource("' + name + '")';
  };
  // Use one gain per layer across all RPM and load anchors. Linear blends stay within these peaks.
  const enginePeak = Math.max(...[...groups.engine_on, ...groups.engine_off].map(loop => peakOf(loop.channels)));
  const exhaustPeak = Math.max(...[...groups.exhaust_on, ...groups.exhaust_off].map(loop => peakOf(loop.channels)));
  for (const [group, loops] of Object.entries(groups)) {
    const gain = group.startsWith('engine') ? Math.min(referenceGain, .078 / enginePeak) :
      Math.min(referenceGain, .177 / exhaustPeak);
    const clips = loops.map(({ rpm, channels }) => add(group + '_' + rpm, channels, gain, true));
    profile.push(group + ' = Array[AudioStreamWAV]([' + clips.join(', ') + '])');
  }
  const auxiliaries = [
    ['turbo', renderLoops(car, { rpm: 6000, load: .82, boost: .72 }, 1 / (car.turboHz + car.turboRange * .72))[2], .036, true],
    ['blow_off', render(car, .85, { rpm: 6100, load: .03, ventFrame: Math.round(rate * .013) })[2], .061, false],
    ['reverse_whine', renderLoops(car, { rpm: 2600, load: .44, reverse: 3.2 }, 1 / (104 + 56 * 3.2))[3], .012, true],
    ['shift', render(car, .26, { rpm: 4200, load: .16, shiftFrame: Math.round(rate * .012) })[3], .018, false],
  ];
  for (const [name, channels, maxPeak, loop] of auxiliaries) {
    if (!loop) {
      for (const channel of channels) {
        for (let i = 0; i < channel.length; i++) {
          channel[i] *= ease(clamp((channel.length - 1 - i) / (.075 * sampleRate)));
        }
      }
    }
    const gain = Math.min(referenceGain, maxPeak / peakOf(channels));
    profile.push(name + ' = ' + add(name, channels, gain, loop));
  }
  const external = [...resources].map(([id, resource]) =>
    '[ext_resource type="AudioStreamWAV" path="' + resource + '" id="' + id + '"]');
  fs.writeFileSync(path.join(output, 'engine_profile.tres'), [
    '[gd_resource type="Resource" load_steps=' + (resources.size + 2) + ' format=3]', '',
    '[ext_resource type="Script" path="res://DriftGame/scripts/car/engine_sound_profile.gd" id="1_profile"]',
    ...external, '', '[resource]', 'script = ExtResource("1_profile")', ...profile, '',
  ].join('\n'));
  console.log('Rendered ' + resources.size + ' sound layers for ' + car.folder);
}

const here = path.dirname(fileURLToPath(import.meta.url));
if (process.argv[2] === '--production') {
  const project = path.resolve(here, '..', '..');
  for (const [key, car] of Object.entries(profiles)) writeBank(project, car, banks[key]);
  process.exit(0);
}
const root = path.resolve(process.argv[2] ?? path.join(here, 'WAV Previews'));
for (const car of Object.values(profiles)) {
  const folder = path.join(root, car.folder);
  const layerFolder = path.join(folder, 'Isolated Layers');
  const loopFolder = path.join(folder, 'Steady Loops');
  fs.mkdirSync(layerFolder, { recursive: true });
  fs.mkdirSync(loopFolder, { recursive: true });
  console.log('\n' + car.folder);

  const layers = render(car, duration);
  for (const layer of layers) fadeEnds(layer);
  softenMixPeaks(layers);
  const full = combine(layers);
  const loudestStem = Math.max(...layers.map(peakOf));
  const driveGain = gainDb(-3) / Math.max(peakOf(full), loudestStem);
  wav24(path.join(folder, 'Drive Preview.wav'), full, driveGain);
  for (let i = 0; i < layers.length; i++) wav24(path.join(layerFolder, layerNames[i] + '.wav'), layers[i], driveGain);

  for (const [label, rpm, load] of [['Idle', car.idle, .04], ['Midrange under load', 3600, .84], ['High RPM under load', car.cycle === 3 ? 8400 : 7500, .97]]) {
    const loop = makeLoop(car, rpm, load);
    wav24(path.join(loopFolder, label + ' - ' + rpm + ' RPM.wav'), loop, Math.min(driveGain, gainDb(-3) / peakOf(loop)));
  }
}

