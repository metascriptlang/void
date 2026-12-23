import { Vec4, Quat, slerp } from "../math/math3d";

export struct GltfPoseTrack {
	sourceNode: int32;
	curve: Readonly<GltfCurve>;
}

export enum GltfCurvePath {
	Translation,
	Rotation,
	Scale,
}

export enum GltfCurveMode {
	Step,
	Linear,
	CubicSpline,
}

export enum GltfCurveError {
	Empty,
	Shape,
	TimeOrder,
	NonFinite,
	InvalidQuaternion,
	Mode,
}

export struct GltfCurve {
	path: GltfCurvePath;
	mode: GltfCurveMode;
	times: float32[];
	values: float32[];
}

function width(this path: GltfCurvePath): int32 {
	return match (path) {
		GltfCurvePath.Translation | GltfCurvePath.Scale => 3,
		GltfCurvePath.Rotation => 4,
		_ => 0,
	};
}

function copiesPerKey(this mode: GltfCurveMode): int32 {
	return mode == GltfCurveMode.CubicSpline ? 3 : 1;
}

function isKnown(this mode: GltfCurveMode): boolean {
	return mode == GltfCurveMode.Step || mode == GltfCurveMode.Linear ||
		mode == GltfCurveMode.CubicSpline;
}

function keyStride(this curve: Readonly<GltfCurve>): int32 {
	return curve.path.width() * curve.mode.copiesPerKey();
}

function checkedTimes(times: Readonly<Span<float32>>): Result<float32[], GltfCurveError> {
	let previous: float32 = -1.0;
	let checked: float32[] = [];
	for (const time of times) {
		if (!Number.isFinite(time)) { return Result.err(GltfCurveError.NonFinite); }
		if (time < 0.0 || time <= previous) { return Result.err(GltfCurveError.TimeOrder); }
		previous = time;
		checked.push(time);
	}
	return Result.ok(move checked);
}

function checkedValues(values: Readonly<Span<float32>>): Result<float32[], GltfCurveError> {
	let checked: float32[] = [];
	for (const value of values) {
		if (!Number.isFinite(value)) { return Result.err(GltfCurveError.NonFinite); }
		checked.push(value);
	}
	return Result.ok(move checked);
}

// What rounding leaves of a unit quaternion: each component stored as a signed byte is off by at most
// half of 1/127, and four of them together by twice that. The Khronos samples round to 3 decimals.
const QUATERNION_ROUNDING: float64 = 0.0079;

function bracketStart(times: Readonly<Span<float32>>, seconds: float64): int32 {
	let left: int32 = 0;
	let right: int32 = (times.length as int32) - 1;
	while (right - left > 1) {
		const middle: int32 = left + (right - left) / 2;
		if (seconds < times[middle]) { right = middle; }
		else { left = middle; }
	}
	return left;
}

@inline function linear(first: float32, second: float32, u: float64): float32 {
	return ((1.0 - u) * (first as float64) + u * (second as float64)) as float32;
}

function readValue(this curve: Readonly<GltfCurve>, at: int32): Vec4 {
	return {
		x: curve.values[at], y: curve.values[at + 1], z: curve.values[at + 2],
		w: curve.path == GltfCurvePath.Rotation ? curve.values[at + 3] : 0.0,
	};
}

@inline function quatAt(values: Readonly<Span<float32>>, at: int32): Quat {
	return { x: values[at], y: values[at + 1], z: values[at + 2], w: values[at + 3] };
}

function lengthSquared(this value: Vec4): float64 {
	const x: float64 = value.x as float64;
	const y: float64 = value.y as float64;
	const z: float64 = value.z as float64;
	const w: float64 = value.w as float64;
	return x * x + y * y + z * z + w * w;
}

function checked(this curve: Readonly<GltfCurve>, value: Vec4): Result<Vec4, GltfCurveError> {
	if (!Number.isFinite(value.x) || !Number.isFinite(value.y) ||
		!Number.isFinite(value.z) || !Number.isFinite(value.w)) {
		return Result.err(GltfCurveError.NonFinite);
	}
	if (curve.path != GltfCurvePath.Rotation || curve.mode != GltfCurveMode.CubicSpline) {
		return Result.ok(value);
	}
	const squared: float64 = value.lengthSquared();
	if (squared <= 0.0) { return Result.err(GltfCurveError.InvalidQuaternion); }
	const inverse: float64 = 1.0 / Math.sqrt(squared);
	return Result.ok({
		x: ((value.x as float64) * inverse) as float32,
		y: ((value.y as float64) * inverse) as float32,
		z: ((value.z as float64) * inverse) as float32,
		w: ((value.w as float64) * inverse) as float32,
	});
}

export function forValues(
	this typeof GltfCurve,
	path: GltfCurvePath,
	mode: GltfCurveMode,
	times: Readonly<Span<float32>>,
	values: Readonly<Span<float32>>,
): Result<GltfCurve, GltfCurveError> {
	if (times.length < 1) { return Result.err(GltfCurveError.Empty); }
	if (!mode.isKnown()) { return Result.err(GltfCurveError.Mode); }
	const components: int32 = path.width();
	const stride: int32 = components * mode.copiesPerKey();
	if (components == 0 || times.length > 0x7fffffff / stride ||
		values.length != times.length * stride ||
		(mode == GltfCurveMode.CubicSpline && times.length < 2)) {
		return Result.err(GltfCurveError.Shape);
	}
	const keyTimes = try checkedTimes(times);
	const keyValues = try checkedValues(values);
	let curve: GltfCurve = { path: path, mode: mode, times: keyTimes, values: keyValues };
	if (path == GltfCurvePath.Rotation) {
		const offset: int32 = mode == GltfCurveMode.CubicSpline ? components : 0;
		for (let key = 0; key < times.length; key++) {
			const at: int32 = key * stride + offset;
			const length: float64 = Math.sqrt(curve.readValue(at).lengthSquared());
			if (Math.abs(length - 1.0) > QUATERNION_ROUNDING) {
				return Result.err(GltfCurveError.InvalidQuaternion);
			}
			for (let i = at; i < at + components; i++) {
				curve.values[i] = ((curve.values[i] as float64) / length) as float32;
			}
		}
	}
	return Result.ok(move curve);
}

function hermite(
	first: float32,
	outgoing: float32,
	incoming: float32,
	second: float32,
	u: float64,
	seconds: float64,
): float32 {
	const square: float64 = u * u;
	const cube: float64 = square * u;
	return ((2.0 * cube - 3.0 * square + 1.0) * (first as float64) +
		seconds * (cube - 2.0 * square + u) * (outgoing as float64) +
		(-2.0 * cube + 3.0 * square) * (second as float64) +
		seconds * (cube - square) * (incoming as float64)) as float32;
}

// Where a time falls among a track's keys: `u` of the `duration` from key `left` to the next, or
// `onKey` when it is key `left`, or outside the keys with `left` the nearest. Tracks whose times
// are equal share one.
export struct KeySpan {
	left: int32;
	onKey: boolean;
	u: float64;
	duration: float64;
}

export function spanAt(
	times: Readonly<Span<float32>>,
	seconds: float64,
): Result<KeySpan, GltfCurveError> {
	if (!Number.isFinite(seconds)) { return Result.err(GltfCurveError.NonFinite); }
	if (times.length < 1) { return Result.err(GltfCurveError.Shape); }
	const last: int32 = (times.length as int32) - 1;
	if (seconds <= times[0]) { return Result.ok({ left: 0, onKey: true, u: 0.0, duration: 0.0 }); }
	if (seconds >= times[last]) {
		return Result.ok({ left: last, onKey: true, u: 0.0, duration: 0.0 });
	}
	const left: int32 = bracketStart(times, seconds);
	const from: float64 = times[left] as float64;
	const duration: float64 = (times[left + 1] as float64) - from;
	if (duration <= 0.0) { return Result.err(GltfCurveError.TimeOrder); }
	return Result.ok({
		left: left, onKey: seconds == from, u: (seconds - from) / duration, duration: duration,
	});
}

export function sample(
	this curve: Readonly<GltfCurve>,
	seconds: float64,
): Result<Vec4, GltfCurveError> {
	const span: KeySpan = try spanAt(curve.times, seconds);
	return curve.sampleIn(span);
}

// The value of a Step or Linear curve that `sample` has taken once: its shape is not checked again,
// nor whether the value is finite.
@inline export function valueIn(this curve: Readonly<GltfCurve>, span: KeySpan): Vec4 {
	const held: boolean = span.onKey || curve.mode == GltfCurveMode.Step;
	if (curve.path == GltfCurvePath.Rotation) {
		const at: int32 = span.left * 4;
		const from: Quat = quatAt(curve.values, at);
		if (held) { return { x: from.x, y: from.y, z: from.z, w: from.w }; }
		const value: Quat = from.slerp(quatAt(curve.values, at + 4), span.u as float32);
		return { x: value.x, y: value.y, z: value.z, w: value.w };
	}
	const at: int32 = span.left * 3;
	if (held) {
		return { x: curve.values[at], y: curve.values[at + 1], z: curve.values[at + 2], w: 0.0 };
	}
	return {
		x: linear(curve.values[at], curve.values[at + 3], span.u),
		y: linear(curve.values[at + 1], curve.values[at + 4], span.u),
		z: linear(curve.values[at + 2], curve.values[at + 5], span.u),
		w: 0.0,
	};
}

export function sampleIn(
	this curve: Readonly<GltfCurve>,
	span: KeySpan,
): Result<Vec4, GltfCurveError> {
	const stride: int32 = curve.keyStride();
	if (span.left < 0 || span.left + (span.onKey ? 0 : 1) >= curve.times.length || stride < 1 ||
		(curve.values.length as int64) != (curve.times.length as int64) * stride) {
		return Result.err(GltfCurveError.Shape);
	}
	if (!curve.mode.isKnown()) { return Result.err(GltfCurveError.Mode); }
	if (curve.mode != GltfCurveMode.CubicSpline) { return curve.checked(curve.valueIn(span)); }
	const firstAt: int32 = span.left * stride + curve.path.width();
	const secondAt: int32 = firstAt + stride;
	const first: Vec4 = curve.readValue(firstAt);
	if (span.onKey) { return curve.checked(first); }
	const u: float64 = span.u;
	const duration: float64 = span.duration;
	const second: Vec4 = curve.readValue(secondAt);
	const outgoing: Vec4 = curve.readValue(firstAt + curve.path.width());
	const incoming: Vec4 = curve.readValue(secondAt - curve.path.width());
	return curve.checked({
		x: hermite(first.x, outgoing.x, incoming.x, second.x, u, duration),
		y: hermite(first.y, outgoing.y, incoming.y, second.y, u, duration),
		z: hermite(first.z, outgoing.z, incoming.z, second.z, u, duration),
		w: hermite(first.w, outgoing.w, incoming.w, second.w, u, duration),
	});
}

export struct GltfWeightTrack {
	sourceNode: int32;
	curve: Readonly<GltfWeightCurve>;
}

export struct GltfWeightCurve {
	mode: GltfCurveMode;
	targetCount: int32;
	times: float32[];
	values: float32[];
}

export function forWeightValues(
	this typeof GltfWeightCurve,
	mode: GltfCurveMode,
	targetCount: int32,
	times: Readonly<Span<float32>>,
	values: Readonly<Span<float32>>,
): Result<GltfWeightCurve, GltfCurveError> {
	if (times.length < 1) { return Result.err(GltfCurveError.Empty); }
	if (!mode.isKnown()) { return Result.err(GltfCurveError.Mode); }
	const stride: int32 = targetCount * mode.copiesPerKey();
	if (targetCount < 1 || times.length > 0x7fffffff / stride ||
		values.length != times.length * stride ||
		(mode == GltfCurveMode.CubicSpline && times.length < 2)) {
		return Result.err(GltfCurveError.Shape);
	}
	const keyTimes = try checkedTimes(times);
	const keyValues = try checkedValues(values);
	return Result.ok({
		mode: mode,
		targetCount: targetCount,
		times: keyTimes,
		values: keyValues,
	});
}

export function sampleWeightsInto(
	this curve: Readonly<GltfWeightCurve>,
	seconds: float64,
	out: Span<float32>,
): Result<void, GltfCurveError> {
	if (!Number.isFinite(seconds)) { return Result.err(GltfCurveError.NonFinite); }
	const width: int32 = curve.targetCount;
	const stride: int32 = width * curve.mode.copiesPerKey();
	if (curve.times.length < 1 || width < 1 || curve.times.length > 0x7fffffff / stride ||
		curve.values.length != curve.times.length * stride || out.length != width) {
		return Result.err(GltfCurveError.Shape);
	}
	if (!curve.mode.isKnown()) { return Result.err(GltfCurveError.Mode); }
	const span: KeySpan = try spanAt(curve.times, seconds);
	const offset: int32 = curve.mode == GltfCurveMode.CubicSpline ? width : 0;
	const firstAt: int32 = span.left * stride + offset;
	const secondAt: int32 = firstAt + stride;
	if (span.onKey || curve.mode == GltfCurveMode.Step) {
		for (let target = 0; target < width; target++) {
			out[target] = curve.values[firstAt + target];
		}
		return Result.ok(null);
	}
	for (let target = 0; target < width; target++) {
		const first: float32 = curve.values[firstAt + target];
		const second: float32 = curve.values[secondAt + target];
		const value: float32 = curve.mode == GltfCurveMode.CubicSpline
			? hermite(
				first,
				curve.values[firstAt + width + target],
				curve.values[secondAt - width + target],
				second,
				span.u,
				span.duration,
			)
			: linear(first, second, span.u);
		if (!Number.isFinite(value)) { return Result.err(GltfCurveError.NonFinite); }
		out[target] = value;
	}
	return Result.ok(null);
}

export function sampleWeights(
	this curve: Readonly<GltfWeightCurve>,
	seconds: float64,
): Result<Vec<float32>, GltfCurveError> {
	if (curve.targetCount < 1 || curve.targetCount > curve.values.length) {
		return Result.err(
			Number.isFinite(seconds) ? GltfCurveError.Shape : GltfCurveError.NonFinite,
		);
	}
	let weights: Vec<float32> = [];
	for (let target = 0; target < curve.targetCount; target++) { weights.push(0.0); }
	const filled = try curve.sampleWeightsInto(seconds, weights);
	return Result.ok(move weights);
}
