import { SEGMENT_BEZIER, SEGMENT_CUBIC, SEGMENT_STEP, segmentValue } from "../curveRows";
import { Vec4f, vec4f } from "../../shader/std";
import {
	WeightedMode, CurveKey, AnimationCurve, CurveMode, MinMaxCurve, CurveError, ONE_THIRD,
} from "./authored";

// One curve segment from t0 to t0 + 1/invSpan, as the rows curveRows.ms segmentValue reads: A
// (t0, invSpan, kind, x1), B the cubic in the local s (a, b, c, d), C a weighted Bezier's
// (x2, y1, y2, y3).
export struct CurveSegment {
	a: Vec4f;
	b: Vec4f;
	c: Vec4f;
}

export struct CompiledCurve {
	segments: Vec<CurveSegment>;
	first: float32;
	firstValue: float32;
	last: float32;
	lastValue: float32;
	empty: boolean;
}

export struct CompiledMinMaxCurve {
	mode: CurveMode;
	scalar: float32;
	minScalar: float32;
	maxCurve: CompiledCurve;
	minCurve: CompiledCurve;
}

function clamp01(v: float32): float32 {
	if (v < 0.0) { return 0.0; }
	if (v > 1.0) { return 1.0; }
	return v;
}

function finiteOrStep(slope: float32): boolean {
	return Number.isFinite(slope);
}

export function compile(this curve: AnimationCurve): Result<CompiledCurve, CurveError> {
	const n: int32 = curve.keys.length as int32;
	let segments: Vec<CurveSegment> = [];
	if (n == 0) {
		return Result.ok({
			segments: segments, first: 0.0, firstValue: 0.0, last: 0.0, lastValue: 0.0, empty: true,
		});
	}
	for (let i = 0; i < n; i++) {
		const k: CurveKey = curve.keys[i];
		if (!Number.isFinite(k.time) || !Number.isFinite(k.value)) {
			return Result.err(CurveError.NonFiniteKey);
		}
		if (i > 0 && !(k.time > curve.keys[i - 1].time)) {
			return Result.err(CurveError.UnorderedKeys);
		}
	}
	for (let i = 0; i + 1 < n; i++) {
		const k0: CurveKey = curve.keys[i];
		const k1: CurveKey = curve.keys[i + 1];
		const span: float32 = k1.time - k0.time;
		const step: boolean = !finiteOrStep(k0.outSlope) || !finiteOrStep(k1.inSlope);
		const outWeighted: boolean =
			k0.weightedMode == WeightedMode.Out || k0.weightedMode == WeightedMode.Both;
		const inWeighted: boolean =
			k1.weightedMode == WeightedMode.In || k1.weightedMode == WeightedMode.Both;
		const bezier: boolean = !step && (outWeighted || inWeighted);
		const w0: float32 = outWeighted ? clamp01(k0.outWeight) : ONE_THIRD;
		const w1: float32 = inWeighted ? clamp01(k1.inWeight) : ONE_THIRD;
		const m0: float32 = step ? 0.0 : k0.outSlope * span;
		const m1: float32 = step ? 0.0 : k1.inSlope * span;
		segments.push({
			a: vec4f(
				k0.time, 1.0 / span,
				step ? SEGMENT_STEP : bezier ? SEGMENT_BEZIER : SEGMENT_CUBIC, w0,
			),
			b: vec4f(
				2.0 * k0.value + m0 - 2.0 * k1.value + m1,
				-3.0 * k0.value - 2.0 * m0 + 3.0 * k1.value - m1, m0, k0.value,
			),
			c: vec4f(1.0 - w1, k0.value + w0 * m0, k1.value - w1 * m1, k1.value),
		});
	}
	return Result.ok({
		segments: segments,
		first: curve.keys[0].time,
		firstValue: curve.keys[0].value,
		last: curve.keys[n - 1].time,
		lastValue: curve.keys[n - 1].value,
		empty: false,
	});
}

// Clamped at both ends, as particle curves always are.
export function evaluate(this curve: CompiledCurve, t: float32): float32 {
	if (curve.empty) { return 0.0; }
	if (!(t > curve.first)) { return curve.firstValue; }
	if (!(t < curve.last)) { return curve.lastValue; }
	const n: int32 = curve.segments.length as int32;
	let i: int32 = 0;
	while (i + 1 < n && curve.segments[i + 1].a.x <= t) { i = i + 1; }
	const seg: CurveSegment = curve.segments[i];
	return segmentValue(seg.a, seg.b, seg.c, t);
}

export function compile(this value: MinMaxCurve): Result<CompiledMinMaxCurve, CurveError> {
	const usesMax: boolean = value.mode == CurveMode.Curve || value.mode == CurveMode.TwoCurves;
	const usesMin: boolean = value.mode == CurveMode.TwoCurves;
	const empty: AnimationCurve = { keys: [] };
	const maxCurve: CompiledCurve = try (usesMax ? value.maxCurve : empty).compile();
	const minCurve: CompiledCurve = try (usesMin ? value.minCurve : empty).compile();
	return Result.ok({
		mode: value.mode, scalar: value.scalar, minScalar: value.minScalar,
		maxCurve: maxCurve, minCurve: minCurve,
	});
}

// MinMaxCurve.Evaluate (PSS:520-533): `t` on the field's axis, `r` the particle's stable draw.
export function evaluate(this value: CompiledMinMaxCurve, t: float32, r: float32): float32 {
	return match (value.mode) {
		CurveMode.Constant => value.scalar,
		CurveMode.TwoConstants => value.minScalar + (value.scalar - value.minScalar) * r,
		CurveMode.Curve => value.maxCurve.evaluate(t) * value.scalar,
		CurveMode.TwoCurves => {
			const low: float32 = value.minCurve.evaluate(t);
			const high: float32 = value.maxCurve.evaluate(t);
			return (low + (high - low) * r) * value.scalar;
		},
	};
}

// A bound no value over t and r passes: the constants, or each segment's Bezier control values,
// whose hull holds the segment.
export function maxValue(this value: CompiledMinMaxCurve): float32 {
	let most: float32 = Math.max(value.evaluate(0.0, 0.0), value.evaluate(0.0, 1.0));
	for (const curve of [value.maxCurve, value.minCurve]) {
		for (const s of curve.segments) {
			for (const control of [s.b.w, s.c.y, s.c.z, s.c.w]) {
				most = Math.max(most, control * value.scalar);
			}
		}
	}
	return most;
}

// True when the value cannot change with `t`.
export function isConstantOverTime(this value: CompiledMinMaxCurve): boolean {
	return value.mode == CurveMode.Constant || value.mode == CurveMode.TwoConstants;
}
