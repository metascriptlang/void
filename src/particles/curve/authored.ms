export enum WeightedMode {
	None,
	In,
	Out,
	Both,
}

// One AnimationCurve key; an infinite slope is Unity's Constant tangent, a step.
export struct CurveKey {
	time: float32;
	value: float32;
	inSlope: float32;
	outSlope: float32;
	weightedMode: WeightedMode;
	inWeight: float32;
	outWeight: float32;
}

export struct AnimationCurve {
	keys: Vec<CurveKey>;
}

// ParticleSystemCurveMode (PSE:93).
export enum CurveMode {
	Constant,
	Curve,
	TwoCurves,
	TwoConstants,
}

// MinMaxCurve's serialized shape: `scalar` is the max constant and the curve multiplier.
export struct MinMaxCurve {
	mode: CurveMode;
	scalar: float32;
	minScalar: float32;
	maxCurve: AnimationCurve;
	minCurve: AnimationCurve;
}

export enum CurveError {
	TooManyKeys,
	UnorderedKeys,
	NonFiniteKey,
}
export const ONE_THIRD: float32 = (1.0 / 3.0) as float32;

export function key(time: float32, value: float32): CurveKey {
	return {
		time: time, value: value, inSlope: 0.0, outSlope: 0.0,
		weightedMode: WeightedMode.None, inWeight: ONE_THIRD, outWeight: ONE_THIRD,
	};
}

// A straight line through the keys: each key's slopes point at its neighbours.
export function linearCurve(points: Span<CurveKey>): AnimationCurve {
	let keys: Vec<CurveKey> = [];
	for (const p of points) { keys.push(p); }
	const n: int32 = keys.length as int32;
	for (let i = 0; i < n; i++) {
		if (i > 0) {
			keys[i].inSlope = (keys[i].value - keys[i - 1].value)
				/ (keys[i].time - keys[i - 1].time);
		}
		if (i + 1 < n) {
			keys[i].outSlope = (keys[i + 1].value - keys[i].value)
				/ (keys[i + 1].time - keys[i].time);
		}
	}
	return { keys: keys };
}

export function constantCurve(value: float32): MinMaxCurve {
	return {
		mode: CurveMode.Constant, scalar: value, minScalar: value,
		maxCurve: { keys: [] }, minCurve: { keys: [] },
	};
}

export function twoConstants(min: float32, max: float32): MinMaxCurve {
	return {
		mode: CurveMode.TwoConstants, scalar: max, minScalar: min,
		maxCurve: { keys: [] }, minCurve: { keys: [] },
	};
}

export function curveOf(multiplier: float32, curve: AnimationCurve): MinMaxCurve {
	return {
		mode: CurveMode.Curve, scalar: multiplier, minScalar: 0.0,
		maxCurve: curve, minCurve: { keys: [] },
	};
}

export function twoCurves(
	multiplier: float32, min: AnimationCurve, max: AnimationCurve,
): MinMaxCurve {
	return {
		mode: CurveMode.TwoCurves, scalar: multiplier, minScalar: 0.0,
		maxCurve: max, minCurve: min,
	};
}
