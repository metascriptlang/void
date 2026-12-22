// Unity's animatable particle values (docs/PARTICLES.md, AUTHORING §2): AnimationCurve,
// MinMaxCurve, Gradient and MinMaxGradient, as authored, plus the compiled forms the simulation
// evaluates. Authored values keep Unity's serialized shape so an importer is a rename.

import {
	SEGMENT_BEZIER, SEGMENT_CUBIC, SEGMENT_STEP, cubicValue, keyColorMix, segmentValue,
} from "./curveRows";
import { Vec4f, vec3f, vec4f } from "../shader/std";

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

export enum GradientMode {
	Blend,
	Fixed,
	PerceptualBlend,
}

// The colour space a gradient blends in; keys are always stored sRGB-encoded, as Unity stores them.
export enum ParticleColorSpace {
	Gamma,
	Linear,
}

export struct ParticleColor {
	r: float32;
	g: float32;
	b: float32;
	a: float32;
}

export struct ColorKey {
	color: ParticleColor;
	time: float32;
}

export struct AlphaKey {
	alpha: float32;
	time: float32;
}

export struct Gradient {
	colorKeys: Vec<ColorKey>;
	alphaKeys: Vec<AlphaKey>;
	mode: GradientMode;
	colorSpace: ParticleColorSpace;
}

// ParticleSystemGradientMode (PSE:112).
export enum GradientKind {
	Color,
	Gradient,
	TwoColors,
	TwoGradients,
	RandomColor,
}

export struct MinMaxGradient {
	mode: GradientKind;
	minColor: ParticleColor;
	maxColor: ParticleColor;
	maxGradient: Gradient;
	minGradient: Gradient;
}

export enum CurveError {
	TooManyKeys,
	UnorderedKeys,
	NonFiniteKey,
}

export const MAX_GRADIENT_KEYS: int32 = 8;
const ONE_THIRD: float32 = (1.0 / 3.0) as float32;

export const WHITE: ParticleColor = { r: 1.0, g: 1.0, b: 1.0, a: 1.0 };

export function rgbaColor(r: float32, g: float32, b: float32, a: float32): ParticleColor {
	return { r: r, g: g, b: b, a: a };
}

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
			keys[i].inSlope = (keys[i].value - keys[i - 1].value) / (keys[i].time - keys[i - 1].time);
		}
		if (i + 1 < n) {
			keys[i].outSlope = (keys[i + 1].value - keys[i].value) / (keys[i + 1].time - keys[i].time);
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

export function twoCurves(multiplier: float32, min: AnimationCurve, max: AnimationCurve): MinMaxCurve {
	return {
		mode: CurveMode.TwoCurves, scalar: multiplier, minScalar: 0.0,
		maxCurve: max, minCurve: min,
	};
}

export function solidGradient(color: ParticleColor): Gradient {
	return {
		colorKeys: [{ color: color, time: 0.0 }],
		alphaKeys: [{ alpha: color.a, time: 0.0 }],
		mode: GradientMode.Blend,
		colorSpace: ParticleColorSpace.Gamma,
	};
}

export function constantColor(color: ParticleColor): MinMaxGradient {
	return {
		mode: GradientKind.Color, minColor: color, maxColor: color,
		maxGradient: solidGradient(color), minGradient: solidGradient(color),
	};
}

export function gradientOf(gradient: Gradient): MinMaxGradient {
	return {
		mode: GradientKind.Gradient, minColor: WHITE, maxColor: WHITE,
		maxGradient: gradient, minGradient: solidGradient(WHITE),
	};
}

// ---- compiled forms ----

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
		if (i > 0 && !(k.time > curve.keys[i - 1].time)) { return Result.err(CurveError.UnorderedKeys); }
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
			a: vec4f(k0.time, 1.0 / span, step ? SEGMENT_STEP : bezier ? SEGMENT_BEZIER : SEGMENT_CUBIC, w0),
			b: vec4f(2.0 * k0.value + m0 - 2.0 * k1.value + m1, -3.0 * k0.value - 2.0 * m0 + 3.0 * k1.value - m1, m0, k0.value),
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

// How many particles the batched evaluations below take at once: a loop over them vectorizes, where
// evaluate() is a call a particle. They give evaluate()'s values to the bit.
export const BATCH: int32 = 128;

function curveBatch(curve: CompiledCurve, t: float32[BATCH], m: int32, ref out: float32[BATCH]): void {
	for (let k = 0; k < m; k++) { out[k] = 0.0; }
	if (curve.empty) { return; }
	for (let i = 0; i < (curve.segments.length as int32); i++) {
		const seg: CurveSegment = curve.segments[i];
		const from: float32 = i == 0 ? Number.NEGATIVE_INFINITY as float32 : seg.a.x;
		if (seg.a.z != SEGMENT_CUBIC) {
			for (let k = 0; k < m; k++) { out[k] = from <= t[k] ? segmentValue(seg.a, seg.b, seg.c, t[k]) : out[k]; }
			continue;
		}
		for (let k = 0; k < m; k++) {
			const at: float32 = t[k];
			const was: float32 = out[k];
			const value: float32 = cubicValue(seg.b, (at - seg.a.x) * seg.a.y);
			out[k] = from <= at ? value : was;
		}
	}
	const first: float32 = curve.first;
	const last: float32 = curve.last;
	const opening: float32 = curve.firstValue;
	const closing: float32 = curve.lastValue;
	for (let k = 0; k < m; k++) {
		const at: float32 = t[k];
		const was: float32 = out[k];
		const ended: float32 = !(at < last) ? closing : was;
		out[k] = !(at > first) ? opening : ended;
	}
}

export function evaluateBatch(
	value: CompiledMinMaxCurve, t: float32[BATCH], r: float32[BATCH], m: int32, ref out: float32[BATCH],
): void {
	const scalar: float32 = value.scalar;
	if (value.mode == CurveMode.Constant) {
		for (let k = 0; k < m; k++) { out[k] = scalar; }
		return;
	}
	if (value.mode == CurveMode.TwoConstants) {
		for (let k = 0; k < m; k++) { out[k] = value.minScalar + (scalar - value.minScalar) * r[k]; }
		return;
	}
	curveBatch(value.maxCurve, t, m, out);
	if (value.mode == CurveMode.TwoCurves) {
		let low: float32[BATCH] = [0.0];
		curveBatch(value.minCurve, t, m, low);
		for (let k = 0; k < m; k++) { out[k] = low[k] + (out[k] - low[k]) * r[k]; }
	}
	for (let k = 0; k < m; k++) { out[k] = out[k] * scalar; }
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

// ---- gradients ----

export function validate(this gradient: Gradient): Result<int32, CurveError> {
	const colors: int32 = gradient.colorKeys.length as int32;
	const alphas: int32 = gradient.alphaKeys.length as int32;
	if (colors > MAX_GRADIENT_KEYS || alphas > MAX_GRADIENT_KEYS) {
		return Result.err(CurveError.TooManyKeys);
	}
	for (let i = 1; i < colors; i++) {
		if (gradient.colorKeys[i].time < gradient.colorKeys[i - 1].time) {
			return Result.err(CurveError.UnorderedKeys);
		}
	}
	for (let i = 1; i < alphas; i++) {
		if (gradient.alphaKeys[i].time < gradient.alphaKeys[i - 1].time) {
			return Result.err(CurveError.UnorderedKeys);
		}
	}
	return Result.ok(colors);
}

function mixRgb(a: ParticleColor, b: ParticleColor, u: float32, g: Gradient): ParticleColor {
	const c = keyColorMix(
		vec3f(a.r, a.g, a.b), vec3f(b.r, b.g, b.b), u, (g.mode as int32) as float32, (g.colorSpace as int32) as float32,
	);
	return { r: c.x, g: c.y, b: c.z, a: 1.0 };
}

function colorAt(g: Gradient, t: float32): ParticleColor {
	const n: int32 = g.colorKeys.length as int32;
	if (n == 0) { return WHITE; }
	if (t <= g.colorKeys[0].time) { return g.colorKeys[0].color; }
	for (let i = 1; i < n; i++) {
		const right: ColorKey = g.colorKeys[i];
		if (t <= right.time) {
			const left: ColorKey = g.colorKeys[i - 1];
			if (g.mode == GradientMode.Fixed) { return right.color; }
			const span: float32 = right.time - left.time;
			const u: float32 = span > 0.0 ? (t - left.time) / span : 1.0;
			return mixRgb(left.color, right.color, u, g);
		}
	}
	return g.colorKeys[n - 1].color;
}

function alphaAt(g: Gradient, t: float32): float32 {
	const n: int32 = g.alphaKeys.length as int32;
	if (n == 0) { return 1.0; }
	if (t <= g.alphaKeys[0].time) { return g.alphaKeys[0].alpha; }
	for (let i = 1; i < n; i++) {
		const right: AlphaKey = g.alphaKeys[i];
		if (t <= right.time) {
			const left: AlphaKey = g.alphaKeys[i - 1];
			if (g.mode == GradientMode.Fixed) { return right.alpha; }
			const span: float32 = right.time - left.time;
			const u: float32 = span > 0.0 ? (t - left.time) / span : 1.0;
			return left.alpha + (right.alpha - left.alpha) * u;
		}
	}
	return g.alphaKeys[n - 1].alpha;
}

// Gradient.Evaluate: colour and alpha on their own key tracks.
export function evaluate(this g: Gradient, t: float32): ParticleColor {
	const rgb: ParticleColor = colorAt(g, t);
	return { r: rgb.r, g: rgb.g, b: rgb.b, a: alphaAt(g, t) };
}

function lerpColor(a: ParticleColor, b: ParticleColor, u: float32): ParticleColor {
	return {
		r: a.r + (b.r - a.r) * u, g: a.g + (b.g - a.g) * u,
		b: a.b + (b.b - a.b) * u, a: a.a + (b.a - a.a) * u,
	};
}

// MinMaxGradient.Evaluate (PSS:845-860).
export function evaluate(this value: MinMaxGradient, t: float32, r: float32): ParticleColor {
	return match (value.mode) {
		GradientKind.Color => value.maxColor,
		GradientKind.Gradient => value.maxGradient.evaluate(t),
		GradientKind.TwoColors => lerpColor(value.minColor, value.maxColor, r),
		GradientKind.TwoGradients =>
			lerpColor(value.minGradient.evaluate(t), value.maxGradient.evaluate(t), r),
		GradientKind.RandomColor => value.maxGradient.evaluate(r),
	};
}

// The four channels of a batch of colours.
export struct ColorBatch {
	r: float32[BATCH];
	g: float32[BATCH];
	b: float32[BATCH];
	a: float32[BATCH];
}

function mixChannel(ref out: float32[BATCH], from: float32, to: float32, held: int32[BATCH], us: float32[BATCH], m: int32): void {
	for (let k = 0; k < m; k++) {
		const was: float32 = out[k];
		const mixed: float32 = from + (to - from) * us[k];
		out[k] = held[k] != 0 ? mixed : was;
	}
}

function gradientBatch(g: Gradient, t: float32[BATCH], m: int32, ref out: ColorBatch): void {
	let held: int32[BATCH] = [0];
	let us: float32[BATCH] = [0.0];
	const colors: int32 = g.colorKeys.length as int32;
	const first: ColorKey = colors > 0 ? g.colorKeys[0] : { color: WHITE, time: 0.0 };
	const start: float32 = first.time;
	const end: ParticleColor = colors > 0 ? g.colorKeys[colors - 1].color : WHITE;
	for (let k = 0; k < m; k++) {
		const before: boolean = t[k] <= start;
		out.r[k] = before ? first.color.r : end.r;
		out.g[k] = before ? first.color.g : end.g;
		out.b[k] = before ? first.color.b : end.b;
	}
	const steady: boolean = g.mode == GradientMode.Fixed || g.mode == GradientMode.Blend && g.colorSpace != ParticleColorSpace.Linear;
	for (let i = 1; i < colors; i++) {
		const left: ColorKey = g.colorKeys[i - 1];
		const right: ColorKey = g.colorKeys[i];
		const span: float32 = right.time - left.time;
		const from: ParticleColor = g.mode == GradientMode.Fixed ? right.color : left.color;
		if (steady) {
			for (let k = 0; k < m; k++) {
				held[k] = (t[k] > left.time ? 1 : 0) & (t[k] <= right.time ? 1 : 0);
				us[k] = (t[k] - left.time) / span;
			}
			mixChannel(out.r, from.r, right.color.r, held, us, m);
			mixChannel(out.g, from.g, right.color.g, held, us, m);
			mixChannel(out.b, from.b, right.color.b, held, us, m);
		}
		for (let k = 0; !steady && k < m; k++) {
			if (!(t[k] > left.time && t[k] <= right.time)) { continue; }
			const mixed: ParticleColor = mixRgb(left.color, right.color, (t[k] - left.time) / span, g);
			out.r[k] = mixed.r;
			out.g[k] = mixed.g;
			out.b[k] = mixed.b;
		}
	}
	const alphas: int32 = g.alphaKeys.length as int32;
	const opening: AlphaKey = alphas > 0 ? g.alphaKeys[0] : { alpha: 1.0, time: 0.0 };
	const closing: float32 = alphas > 0 ? g.alphaKeys[alphas - 1].alpha : 1.0;
	for (let k = 0; k < m; k++) { out.a[k] = t[k] <= opening.time ? opening.alpha : closing; }
	for (let i = 1; i < alphas; i++) {
		const left: AlphaKey = g.alphaKeys[i - 1];
		const right: AlphaKey = g.alphaKeys[i];
		const span: float32 = right.time - left.time;
		const from: float32 = g.mode == GradientMode.Fixed ? right.alpha : left.alpha;
		for (let k = 0; k < m; k++) {
			held[k] = (t[k] > left.time ? 1 : 0) & (t[k] <= right.time ? 1 : 0);
			us[k] = (t[k] - left.time) / span;
		}
		mixChannel(out.a, from, right.alpha, held, us, m);
	}
}

export function evaluateBatch(
	value: MinMaxGradient, t: float32[BATCH], r: float32[BATCH], m: int32, ref out: ColorBatch,
): void {
	if (value.mode == GradientKind.Color || value.mode == GradientKind.TwoColors) {
		const low: ParticleColor = value.mode == GradientKind.Color ? value.maxColor : value.minColor;
		const high: ParticleColor = value.maxColor;
		for (let k = 0; k < m; k++) {
			const u: float32 = value.mode == GradientKind.Color ? 0.0 : r[k];
			out.r[k] = low.r + (high.r - low.r) * u;
			out.g[k] = low.g + (high.g - low.g) * u;
			out.b[k] = low.b + (high.b - low.b) * u;
			out.a[k] = low.a + (high.a - low.a) * u;
		}
		return;
	}
	gradientBatch(value.maxGradient, value.mode == GradientKind.RandomColor ? r : t, m, out);
	if (value.mode != GradientKind.TwoGradients) { return; }
	let low: ColorBatch = { r: [0.0], g: [0.0], b: [0.0], a: [0.0] };
	gradientBatch(value.minGradient, t, m, low);
	for (let k = 0; k < m; k++) {
		out.r[k] = low.r[k] + (out.r[k] - low.r[k]) * r[k];
		out.g[k] = low.g[k] + (out.g[k] - low.g[k]) * r[k];
		out.b[k] = low.b[k] + (out.b[k] - low.b[k]) * r[k];
		out.a[k] = low.a[k] + (out.a[k] - low.a[k]) * r[k];
	}
}

export function validate(this value: MinMaxGradient): Result<int32, CurveError> {
	const _max = try value.maxGradient.validate();
	return value.minGradient.validate();
}

export function times(this a: ParticleColor, b: ParticleColor): ParticleColor {
	return { r: a.r * b.r, g: a.g * b.g, b: a.b * b.b, a: a.a * b.a };
}

// ---- stable randoms ----

// PCG's output hash (O'Neill; hanabi's `pcg_hash`, Godot's `idhash` serves the same role).
export function pcgHash(input: uint32): uint32 {
	const state: uint32 = input * 747796405 + 2891336453;
	const word: uint32 = ((state >> ((state >> 28) + 4)) ^ state) * 277803737;
	return (word >> 22) ^ word;
}

// The seed of draw `b` of the stream seeded `a`.
export function mix(a: uint32, b: uint32): uint32 {
	return pcgHash(a ^ (b * 0x9E3779B9 + 0x7F4A7C15));
}

// 2^-24, exact in float32.
const UNIT_24: float32 = 0.000000059604644775390625;

// The particle's k-th stable draw in [0, 1), read as 24 bits so it is exact in float32.
export function unitDraw(seed: uint32, stream: uint32): float32 {
	const h: uint32 = pcgHash(seed ^ (stream * 0x9E3779B9));
	return ((h >> 8) as float32) * UNIT_24;
}
