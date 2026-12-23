import { ParticleSystemAsset } from "../../particles/asset";
import {
	ColorKey, AlphaKey, ParticleColor, Gradient, GradientMode, ParticleColorSpace,
	MAX_GRADIENT_KEYS, gradientOf,
} from "../../particles/curve";
import { HeapsLoweringError } from "./loweringError";
import { EmitterState, ValueKind } from "./state";
import { drawsRandom, valueAt } from "./value";

const GRADIENT_FIT: float64 = 1e-5;

function channel(color: uint32, shift: uint32): float64 {
	return (((color >> shift) & 0xFF) as float64) / 255.0;
}

function heapsColor(state: EmitterState, t: float64): ParticleColor {
	const light: float64 = valueAt(state.light, t);
	const keys: int32 = state.colors.length as int32;
	if (keys == 0) {
		return { r: light as float32, g: light as float32, b: light as float32, a: 1.0 };
	}
	let from: int32 = 0;
	let to: int32 = 0;
	let weight: float64 = 0.0;
	if (state.colors[0].time < t) {
		to = 1;
		while (to < keys && state.colors[to].time < t) {
			from = to;
			to = to + 1;
		}
		if (to == keys) {
			to = from;
		} else {
			const start: float64 = state.colors[from].time;
			weight = (t - start) / (state.colors[to].time - start);
		}
	}
	const a: uint32 = state.colors[from].color;
	const b: uint32 = state.colors[to].color;
	return {
		r: ((channel(a, 16) * (1.0 - weight) + channel(b, 16) * weight) * light) as float32,
		g: ((channel(a, 8) * (1.0 - weight) + channel(b, 8) * weight) * light) as float32,
		b: ((channel(a, 0) * (1.0 - weight) + channel(b, 0) * weight) * light) as float32,
		a: 1.0,
	};
}

function trackAt(state: EmitterState, alpha: boolean, t: float64): ParticleColor {
	if (!alpha) { return heapsColor(state, t); }
	return { r: valueAt(state.alpha, t) as float32, g: 0.0, b: 0.0, a: 0.0 };
}

function midpointGap(state: EmitterState, alpha: boolean, t0: float64, t1: float64): float64 {
	const a: ParticleColor = trackAt(state, alpha, t0);
	const b: ParticleColor = trackAt(state, alpha, t1);
	const mid: ParticleColor = trackAt(state, alpha, (t0 + t1) * 0.5);
	const dr: float64 = Math.abs(((mid.r - (a.r + b.r) * 0.5)) as float64);
	const dg: float64 = Math.abs(((mid.g - (a.g + b.g) * 0.5)) as float64);
	const db: float64 = Math.abs(((mid.b - (a.b + b.b) * 0.5)) as float64);
	return Math.max(dr, Math.max(dg, db));
}

// Splits the segment whose midpoint is furthest from the chord until the keys are spent.
function refinedTimes(state: EmitterState, alpha: boolean, base: Vec<float64>): Vec<float64> {
	let times: Vec<float64> = base;
	while ((times.length as int32) < MAX_GRADIENT_KEYS) {
		let worst: float64 = GRADIENT_FIT;
		let at: int32 = -1;
		for (let i = 0; i + 1 < (times.length as int32); i++) {
			const gap: float64 = midpointGap(state, alpha, times[i], times[i + 1]);
			if (gap > worst) {
				worst = gap;
				at = i;
			}
		}
		if (at < 0) { return times; }
		let next: Vec<float64> = [];
		for (let i = 0; i < (times.length as int32); i++) {
			next.push(times[i]);
			if (i == at) { next.push((times[i] + times[i + 1]) * 0.5); }
		}
		times = next;
	}
	return times;
}

function colorTimes(state: EmitterState): Vec<float64> {
	let times: Vec<float64> = [];
	const flat: boolean = state.light.kind == ValueKind.Const;
	if (flat) {
		for (const k of state.colors) { times.push(k.time); }
		if (times.length == 0) { times.push(0.0); }
		return times;
	}
	times.push(0.0);
	for (const k of state.colors) {
		if (k.time > times[times.length - 1] && k.time < 1.0) { times.push(k.time); }
	}
	times.push(1.0);
	return times;
}

export function lowerColor(
	ref a: ParticleSystemAsset, state: EmitterState,
): Result<void, HeapsLoweringError> {
	if (state.light.drawsRandom() || state.alpha.drawsRandom()) {
		return Result.err(HeapsLoweringError.RandomLightOrAlpha);
	}
	for (let i = 1; i < (state.colors.length as int32); i++) {
		if (state.colors[i].time < state.colors[i - 1].time) {
			return Result.err(HeapsLoweringError.ColorKeysUnordered);
		}
	}
	const plain: boolean = state.colors.length == 0 && state.light.kind == ValueKind.Const
		&& state.alpha.kind == ValueKind.Const && valueAt(state.light, 0.0) == 1.0
		&& valueAt(state.alpha, 0.0) == 1.0;
	if (plain) { return Result.ok(null); }
	let times: Vec<float64> = colorTimes(state);
	if ((times.length as int32) > MAX_GRADIENT_KEYS) {
		return Result.err(HeapsLoweringError.TooManyColorKeys);
	}
	if (state.light.kind != ValueKind.Const) { times = refinedTimes(state, false, times); }
	let colorKeys: Vec<ColorKey> = [];
	for (const t of times) { colorKeys.push({ color: heapsColor(state, t), time: t as float32 }); }
	let alphaTimes: Vec<float64> = [0.0];
	if (state.alpha.kind != ValueKind.Const) { alphaTimes = refinedTimes(state, true, [0.0, 1.0]); }
	let alphaKeys: Vec<AlphaKey> = [];
	for (const t of alphaTimes) {
		alphaKeys.push({ alpha: valueAt(state.alpha, t) as float32, time: t as float32 });
	}
	const gradient: Gradient = {
		colorKeys: colorKeys, alphaKeys: alphaKeys, mode: GradientMode.Blend,
		colorSpace: ParticleColorSpace.Gamma,
	};
	a.colorOverLifetime = { enabled: true, color: gradientOf(gradient) };
	return Result.ok(null);
}
