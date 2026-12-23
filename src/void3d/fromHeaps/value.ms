import { Converge, ParticleValue, ValueKind } from "./state";

const SLOPE_STEP: float64 = 1e-4;
const POW_FLOOR: float64 = 1e-6;

const ONE: float32 = 1.0;

export function drawsRandom(this v: ParticleValue): boolean {
	return v.kind == ValueKind.Random;
}

// State.eval; `random` is read only by a Random value and is its r.rand().
export function evaluate(this v: ParticleValue, time: float32, random: float32): float32 {
	return match (v.kind) {
		ValueKind.Const => v.value,
		ValueKind.Linear => v.start + v.length * time,
		ValueKind.Pow => v.start + (Math.pow(time, v.power) as float32) * v.length,
		ValueKind.Sin => (Math.sin(time * v.frequency) as float32) * v.amplitude + v.offset,
		ValueKind.Cos => (Math.cos(time * v.frequency) as float32) * v.amplitude + v.offset,
		ValueKind.Poly => polynomial(v.values, time),
		ValueKind.Random => v.start + randomSpan(v.length, v.converge, time) * random,
	};
}

function polynomial(values: Vec<float32>, time: float32): float32 {
	let y: float32 = 0.0;
	let j: int32 = (values.length as int32) - 1;
	while (j >= 0) {
		y = values[j] + time * y;
		j = j - 1;
	}
	return y;
}

function randomSpan(length: float32, converge: Converge, time: float32): float32 {
	return match (converge) {
		Converge.No => length,
		Converge.Start => length * time,
		Converge.End => length * (ONE - time),
	};
}

export function isZero(this v: ParticleValue): boolean {
	return match (v.kind) {
		ValueKind.Const => v.value == 0.0,
		_ => false,
	};
}

export function timeIndependent(this v: ParticleValue): boolean {
	return match (v.kind) {
		ValueKind.Const => true,
		ValueKind.Random => v.converge == Converge.No,
		_ => false,
	};
}

export function sampledKind(this v: ParticleValue): boolean {
	return match (v.kind) {
		ValueKind.Pow | ValueKind.Sin | ValueKind.Cos | ValueKind.Poly => true,
		_ => false,
	};
}

function polynomial(values: Readonly<Span<float32>>, t: float64): float64 {
	let y: float64 = 0.0;
	let j: int32 = (values.length as int32) - 1;
	while (j >= 0) {
		y = (values[j] as float64) + t * y;
		j = j - 1;
	}
	return y;
}

function polynomialSlope(values: Readonly<Span<float32>>, t: float64): float64 {
	let y: float64 = 0.0;
	let j: int32 = (values.length as int32) - 1;
	while (j >= 1) {
		y = (j as float64) * (values[j] as float64) + t * y;
		j = j - 1;
	}
	return y;
}

export function valueAt(v: ParticleValue, t: float64): float64 {
	return match (v.kind) {
		ValueKind.Const => v.value as float64,
		ValueKind.Linear => (v.start as float64) + (v.length as float64) * t,
		ValueKind.Pow => (v.start as float64) +
			Math.pow(t, v.power as float64) * (v.length as float64),
		ValueKind.Sin => Math.sin(t * (v.frequency as float64)) * (v.amplitude as float64) +
			(v.offset as float64),
		ValueKind.Cos => Math.cos(t * (v.frequency as float64)) * (v.amplitude as float64) +
			(v.offset as float64),
		ValueKind.Poly => polynomial(v.values, t),
		ValueKind.Random => v.start as float64,
	};
}

export function slopeAt(v: ParticleValue, t: float64): float64 {
	return match (v.kind) {
		ValueKind.Const => 0.0,
		ValueKind.Linear => v.length as float64,
		ValueKind.Pow => {
			const floor: float64 = t > POW_FLOOR ? t : POW_FLOOR;
			return (v.length as float64) * (v.power as float64) *
				Math.pow(floor, (v.power as float64) - 1.0);
		},
		ValueKind.Sin => (v.amplitude as float64) * (v.frequency as float64) *
			Math.cos(t * (v.frequency as float64)),
		ValueKind.Cos => -(v.amplitude as float64) * (v.frequency as float64) *
			Math.sin(t * (v.frequency as float64)),
		ValueKind.Poly => polynomialSlope(v.values, t),
		ValueKind.Random => 0.0,
	};
}

export function curvature(v: ParticleValue, t: float64): float64 {
	const low: float64 = t - SLOPE_STEP < 0.0 ? 0.0 : t - SLOPE_STEP;
	const high: float64 = t + SLOPE_STEP > 1.0 ? 1.0 : t + SLOPE_STEP;
	return (slopeAt(v, high) - slopeAt(v, low)) / (high - low);
}
