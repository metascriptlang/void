// The keys of an FBX animation curve and what they make of a time between them, ported from ufbx.c
// ufbxi_read_animation_curve (14106-14535), ufbxi_find_cubic_bezier_t (25014) and
// ufbx_evaluate_curve_flags (30830) of Godot @e7cfa294. three.js joins every pair of keys by a
// line.

import { childOf, FbxNode } from "./fbxNodes";
import { realsIn, valueAt, wholesIn } from "./fbxScene";
import { floatBits, floatOfBits } from "../void2d/floatBits";

const CONSTANT: int64 = 2;
const CUBIC: int64 = 8;
const TCB: int64 = 512;
const USER: int64 = 1024;
const CONSTANT_NEXT: int64 = 256;
const CLAMP: int64 = 4096;
const TIME_INDEPENDENT: int64 = 8192;
const CLAMP_PROGRESSIVE: int64 = 16384;
const WEIGHTED_RIGHT: int64 = 16777216;
const WEIGHTED_NEXT_LEFT: int64 = 33554432;

const THIRD: float64 = 0.333333;
const WEIGHT_UNIT: float64 = 0.0001;
const CLAMP_THRESHOLD: float64 = 0.0;

export enum FbxJoin {
	Held,
	HeldNext,
	Line,
	Cubic,
}

// `join` leads to the next key; a tangent reaches `width` seconds and `height` in value.
export struct FbxKey {
	time: float64;
	value: float64;
	join: FbxJoin;
	leftWidth: float64;
	leftHeight: float64;
	rightWidth: float64;
	rightHeight: float64;
}

export interface FbxCurve {
	keys: Vec<FbxKey>;
}

struct Neighbours {
	timeBefore: float64;
	time: float64;
	timeAfter: float64;
	valueBefore: float64;
	value: float64;
	valueAfter: float64;
}

function has(flags: int64, bit: int64): boolean { return (flags & bit) != 0; }

// An auto bias past 500 bends the slope by its own amount.
function pastBias(bias: float64): float64 {
	const past = Math.abs(bias) / 100.0 - 5.0;
	return past > 0.0 ? past * past * 40.0 : 0.0;
}

function autoSlope(
	k: Neighbours,
	weightLeft: float64,
	weightRight: float64,
	bias: float64,
	flags: int64,
): float64 {
	const nearest = Math.min(Math.abs(k.valueBefore - k.value), Math.abs(k.valueAfter - k.value));
	if (has(flags, CLAMP) && nearest <= CLAMP_THRESHOLD) { return 0.0; }
	let slope = (k.valueAfter - k.valueBefore) / (k.timeAfter - k.timeBefore);
	if (!has(flags, TIME_INDEPENDENT)) {
		const left = (k.value - k.valueBefore) / (k.time - k.timeBefore);
		const right = (k.valueAfter - k.value) / (k.timeAfter - k.time);
		const share = (k.time - k.timeBefore) / (k.timeAfter - k.timeBefore);
		slope = slope * 0.5 + (left * (1.0 - share) + right * share) * 0.5;
		const pull = Math.abs(bias) / 100.0;
		if (pull > 0.0001) {
			const target = bias > 0.0 ? right : left;
			const away = target - slope;
			slope = slope * (1.0 - pull) + target * pull;
			slope += pastBias(bias) * ((Math.abs(away) > 0.00001 ? away : bias) > 0.0 ? 1.0 : -1.0);
		}
	}
	if (!has(flags, CLAMP_PROGRESSIVE)) { return slope; }
	// No steeper than what keeps either tangent between the keys.
	const sign: float64 = slope >= 0.0 ? 1.0 : -1.0;
	const reachLeft = weightLeft * (k.time - k.timeBefore);
	const reachRight = weightRight * (k.timeAfter - k.time);
	const mostLeft = reachLeft > 0.0 ? sign * (k.value - k.valueBefore) / reachLeft : 0.0;
	const mostRight = reachRight > 0.0 ? sign * (k.valueAfter - k.value) / reachRight : 0.0;
	return (
		sign *
		Math.min(
			sign * slope,
			Math.min(mostLeft > 0.0 ? mostLeft : 0.0, mostRight > 0.0 ? mostRight : 0.0),
		)
	);
}

// Of a first or a last key, which has one neighbour.
function endSlope(rise: float64, run: float64, bias: float64, flags: int64): float64 {
	if (has(flags, CLAMP_PROGRESSIVE) || (has(flags, CLAMP) && Math.abs(rise) <= CLAMP_THRESHOLD)) {
		return 0.0;
	}
	const slope = rise / run;
	return has(flags, TIME_INDEPENDENT)
		? slope
		: slope + (bias > 0.0 ? pastBias(bias) : -pastBias(bias));
}

struct Slopes {
	left: float64;
	right: float64;
}

function tcbSlopes(
	tension: float64,
	continuity: float64,
	bias: float64,
	left: float64,
	right: float64,
	edge: boolean,
): Slopes {
	const share = (edge ? 1.0 : 0.5) * (1.0 - tension);
	return {
		left:
			share *
			((1.0 + bias) * (1.0 - continuity) * left + (1.0 - bias) * (1.0 + continuity) * right),
		right:
			share *
			((1.0 + bias) * (1.0 + continuity) * left + (1.0 - bias) * (1.0 - continuity) * right),
	};
}

function autoSlopes(
	k: Neighbours,
	first: boolean,
	last: boolean,
	slopes: Slopes,
	weightLeft: float64,
	weightRight: float64,
	flags: int64,
): Slopes {
	if (!first && !last) {
		const right = autoSlope(k, weightLeft, weightRight, slopes.right, flags);
		if (Math.abs(slopes.left + slopes.right) <= 0.0001) {
			return { left: right, right: right };
		}
		return { left: autoSlope(k, weightLeft, weightRight, -slopes.left, flags), right: right };
	}
	let slope: float64 = 0.0;
	if (!first) {
		slope = endSlope(k.value - k.valueBefore, k.time - k.timeBefore, -slopes.left, flags);
	} else if (!last) {
		slope = endSlope(k.valueAfter - k.value, k.timeAfter - k.time, slopes.right, flags);
	}
	return { left: slope, right: slope };
}

// The tangent parameters of a run of keys, four per run: floats, which ASCII files from 7.2 on
// write by their bits.
struct Attributes {
	flags: Vec<int64>;
	data: Vec<float64>;
	bits: Vec<uint32>;
	counts: Vec<int64>;
}

function attributesOf(
	bytes: Readonly<Span<uint8>>,
	node: FbxNode,
	version: int32,
	ascii: boolean,
): Result<Attributes, string> {
	let out: Attributes = {
		flags: try wholesIn(bytes, node, "KeyAttrFlags"),
		data: [],
		bits: [],
		counts: try wholesIn(bytes, node, "KeyAttrRefCount"),
	};
	if (ascii && version >= 7200) {
		for (const written of try wholesIn(bytes, node, "KeyAttrDataFloat")) {
			const bits = written as uint32;
			out.bits.push(bits);
			out.data.push(floatOfBits(bits) as float64);
		}
	} else {
		for (const value of try realsIn(bytes, node, "KeyAttrDataFloat")) {
			out.bits.push(floatBits(value as float32));
			out.data.push(value);
		}
	}
	if (out.counts.length != out.flags.length || out.data.length != out.counts.length * 4) {
		return Result.err("an animation curve's tangents do not match its keys");
	}
	return Result.ok(move out);
}

// The curve `node` holds, its times in seconds.
export function curveOf(
	bytes: Readonly<Span<uint8>>,
	node: FbxNode,
	version: int32,
	ascii: boolean,
	ticksPerSecond: float64,
): Result<FbxCurve, string> {
	const ticks = try wholesIn(bytes, node, "KeyTime");
	const values = try realsIn(bytes, node, "KeyValueFloat");
	const count = ticks.length as int32;
	if ((values.length as int32) != count) {
		return Result.err("an animation curve has more keys than values, or fewer");
	}
	const attributes = try attributesOf(bytes, node, version, ascii);
	const curve: FbxCurve = { keys: [] };
	let run: int32 = 0;
	let left: int64 = attributes.counts.length > 0 ? attributes.counts[0] : 0;
	let slopes: Slopes = { left: 0.0, right: 0.0 };
	let weightLeft = THIRD;
	for (let i = 0; i < count; i++) {
		if (left <= 0) { return Result.err("an animation curve has keys without tangents"); }
		if (!Number.isFinite(values[i])) {
			return Result.err("an animation curve holds a value that is no finite number");
		}
		const time = (ticks[i] as float64) / ticksPerSecond;
		const k: Neighbours = {
			timeBefore: i > 0 ? (ticks[i - 1] as float64) / ticksPerSecond : time,
			time: time,
			timeAfter: i + 1 < count ? (ticks[i + 1] as float64) / ticksPerSecond : time,
			valueBefore: i > 0 ? values[i - 1] : values[i],
			value: values[i],
			valueAfter: i + 1 < count ? values[i + 1] : values[i],
		};
		const first = !(k.time > k.timeBefore);
		const last = !(k.timeAfter > k.time);
		const flags = attributes.flags[run];
		const at = run * 4;
		slopes.right = attributes.data[at];
		let nextSlope = attributes.data[at + 1];
		let weightRight = THIRD;
		let nextWeight = THIRD;
		let join = FbxJoin.Line;
		if (has(flags, CONSTANT)) {
			join = has(flags, CONSTANT_NEXT) ? FbxJoin.HeldNext : FbxJoin.Held;
			slopes.right = 0.0;
			nextSlope = 0.0;
		} else if (has(flags, CUBIC)) {
			join = FbxJoin.Cubic;
			// Two weights in ten-thousandths share the third float's bits.
			const packed = attributes.bits[at + 2];
			if (has(flags, WEIGHTED_RIGHT)) {
				weightRight = ((packed & 65535) as float64) * WEIGHT_UNIT;
			}
			if (has(flags, WEIGHTED_NEXT_LEFT)) {
				nextWeight = ((packed >> 16) as float64) * WEIGHT_UNIT;
			}
			if (has(flags, TCB)) {
				slopes = tcbSlopes(
					attributes.data[at], attributes.data[at + 1], attributes.data[at + 2],
					first ? 0.0 : (k.value - k.valueBefore) / (k.time - k.timeBefore),
					last ? 0.0 : (k.valueAfter - k.value) / (k.timeAfter - k.time), first || last,
				);
				nextSlope = 0.0;
				nextWeight = THIRD;
			} else if (!has(flags, USER)) {
				slopes = autoSlopes(k, first, last, slopes, weightLeft, weightRight, flags);
			}
		} else {
			slopes.right = last ? 0.0 : (k.valueAfter - k.value) / (k.timeAfter - k.time);
			nextSlope = slopes.right;
		}
		const leftWidth = weightLeft * Math.max(k.time - k.timeBefore, 0.0);
		const rightWidth = weightRight * Math.max(k.timeAfter - k.time, 0.0);
		curve.keys.push({
			time: k.time,
			value: k.value,
			join: join,
			leftWidth: leftWidth,
			leftHeight: finite(leftWidth * slopes.left),
			rightWidth: rightWidth,
			rightHeight: finite(rightWidth * slopes.right),
		});
		slopes.left = nextSlope;
		weightLeft = nextWeight;
		left--;
		if (left == 0) {
			run++;
			if (run < (attributes.counts.length as int32)) { left = attributes.counts[run]; }
		}
	}
	return Result.ok(curve);
}

function finite(value: float64): float64 { return Number.isFinite(value) ? value : 0.0; }

// Where x is `at` on the bezier (0, p1, p2, 1), by Newton's method.
function bezierShare(p1: float64, p2: float64, at: float64): float64 {
	const a = p1 * 3.0 - p2 * 3.0 + 1.0;
	const b = p2 * 3.0 - p1 * 6.0;
	const c = p1 * 3.0;
	let t = at;
	for (let i = 0; i < 7; i++) {
		const miss = ((a * t + b) * t + c) * t - at;
		if (i > 2 && Math.abs(miss) <= 0.000000000000001) { break; }
		const slope = (3.0 * a * t + 2.0 * b) * t + c;
		if (slope == 0.0) { break; }
		t -= miss / slope;
	}
	return Math.min(Math.max(t, 0.0), 1.0);
}

// The first and the last value hold before and after the keys.
export function valueOfCurve(curve: FbxCurve, time: float64, missing: float64): float64 {
	const count = curve.keys.length as int32;
	if (count == 0) { return missing; }
	let low: int32 = 0;
	let high = count;
	while (low < high) {
		const middle = (low + high) / 2;
		if (curve.keys[middle].time <= time) { low = middle + 1; } else { high = middle; }
	}
	if (low == 0) { return curve.keys[0].value; }
	if (low == count) { return curve.keys[count - 1].value; }
	const from = curve.keys[low - 1];
	const to = curve.keys[low];
	if (from.time == time || from.join == FbxJoin.Held) { return from.value; }
	if (from.join == FbxJoin.HeldNext) { return to.value; }
	const run = to.time - from.time;
	const share = (time - from.time) / run;
	if (from.join == FbxJoin.Line) { return from.value * (1.0 - share) + to.value * share; }
	const t = bezierShare(from.rightWidth / run, 1.0 - to.leftWidth / run, share);
	const u = 1.0 - t;
	return (
		u * u * u * from.value +
		3.0 * u * t * (u * (from.value + from.rightHeight) + t * (to.value - to.leftHeight)) +
		t * t * t * to.value
	);
}

// Whether the curve goes on past its first or last key other than by holding it.
export function runsOn(node: FbxNode): boolean {
	for (const name of ["Pre-Extrapolation", "Post-Extrapolation"]) {
		const past = childOf(node, name);
		if (past === null) { continue; }
		const mode = childOf(past, "Type");
		const value = mode === null ? null : valueAt(mode, 0);
		if (value !== null && value.text != "C" && value.whole != "C".code) { return true; }
	}
	return false;
}
