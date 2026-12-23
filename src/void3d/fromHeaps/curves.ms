import {
	MinMaxCurve, AnimationCurve, CurveKey, constantCurve, twoConstants, twoCurves, curveOf,
	linearCurve, key,
} from "../../particles/curve";
import { Converge, ParticleValue, ValueKind } from "./state";
import { curvature, slopeAt, valueAt } from "./value";

const SAMPLES: int32 = 32;

function curveTrack(v: ParticleValue, derivative: boolean, t: float64): float64 {
	return derivative ? slopeAt(v, t) : valueAt(v, t);
}

// `m * v(t) + a` on 33 Hermite keys, or the same for the slope of `v` when `derivative`. A first
// key steeper than four chords (a power below one at 0) takes the chord instead of overshooting.
export function sampledCurve(
	v: ParticleValue, derivative: boolean, m: float64, a: float64,
): MinMaxCurve {
	let keys: Vec<CurveKey> = [];
	const chord: float64 = (curveTrack(v, derivative, 1.0 / (SAMPLES as float64)) -
		curveTrack(v, derivative, 0.0))
		* (SAMPLES as float64);
	for (let i = 0; i <= SAMPLES; i++) {
		const t: float64 = (i as float64) / (SAMPLES as float64);
		let slope: float64 = derivative ? curvature(v, t) : slopeAt(v, t);
		if (i == 0 && Math.abs(slope) > 4.0 * Math.abs(chord)) { slope = chord; }
		let point: CurveKey = key(t as float32, (m * curveTrack(v, derivative, t) + a) as float32);
		point.inSlope = (m * slope) as float32;
		point.outSlope = point.inSlope;
		keys.push(point);
	}
	return curveOf(1.0, { keys: keys });
}

function flatLine(value: float32): AnimationCurve {
	return linearCurve([key(0.0, value), key(1.0, value)]);
}

function randomCurve(low: float32, high: float32, converge: Converge): MinMaxCurve {
	return match (converge) {
		Converge.No => twoConstants(low, high),
		Converge.Start => twoCurves(
			1.0, flatLine(low), linearCurve([key(0.0, low), key(1.0, high)]),
		),
		Converge.End => twoCurves(1.0, flatLine(low), linearCurve([key(0.0, high), key(1.0, low)])),
	};
}

export function curveFor(v: ParticleValue, m: float32, a: float32): MinMaxCurve {
	return match (v.kind) {
		ValueKind.Const => constantCurve(m * v.value + a),
		ValueKind.Linear => curveOf(
			1.0, linearCurve([key(0.0, m * v.start + a), key(1.0, m * (v.start + v.length) + a)]),
		),
		ValueKind.Random => randomCurve(m * v.start + a, m * (v.start + v.length) + a, v.converge),
		_ => sampledCurve(v, false, m as float64, a as float64),
	};
}
