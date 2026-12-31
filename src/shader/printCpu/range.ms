// The arithmetic of a stage's `area` function (areaPrinter.ms): every value of the shader stands for
// what it can be over a rectangle of pixels. A bound is computed by the operation a pixel uses, whose
// rounding keeps order, so a pixel's own value is never outside.
import { GPUCpuStage } from "../../webgpu/types/cpuStage.ms";

// What a value depends on over the rectangle.
export const AXIS_X = 1;
export const AXIS_Y = 2;
export const BOTH_AXES = 3;
// A texel read at coordinates that move, so a smaller rectangle would not settle it either.
export const TEXELS = 4;
// The stage discards every pixel of the rectangle.
export const NOTHING = 8;

// A boolean is 0 or 1. `on` is 0 for a value every pixel shares, also when the bounds do not say which.
export struct Range {
	low: float32;
	high: float32;
	on: int32;
}

const MOST: float32 = 3.0e38;
// The largest integer below which a float32 holds every integer.
const WHOLE: float32 = 16777216.0;
// A colour that moves by less than a quarter of a level is one colour.
const QUARTER_LEVEL: float32 = 0.25 / 255.0;

function between(low: float32, high: float32, on: int32): Range {
	if (low == high) {
		return { low, high, on: 0 };
	}
	// Also where a bound is no number.
	return low < high ? { low, high, on } : { low: -MOST, high: MOST, on };
}

function anything(on: int32): Range {
	return { low: -MOST, high: MOST, on };
}

function isPoint(a: Range): boolean {
	return a.low == a.high;
}

export function rangeOf(value: float32): Range {
	return { low: value, high: value, on: 0 };
}

export function rangeVarying(stage: GPUCpuStage, k: int32): Range {
	return { low: stage.lows[k], high: stage.highs[k], on: stage.axes[k] };
}

export function rangePixelX(stage: GPUCpuStage): Range {
	return between(stage.pixelX, stage.pixelX + stage.areaWidth, AXIS_X);
}

export function rangePixelY(stage: GPUCpuStage): Range {
	return between(stage.pixelY, stage.pixelY + stage.areaHeight, AXIS_Y);
}

// An area is asked about only where nothing tests depth, so the depth of its pixels is not worked out.
export function rangeDepth(_stage: GPUCpuStage): Range {
	return anything(BOTH_AXES);
}

export function rangeFacing(stage: GPUCpuStage): Range {
	return rangeOf(stage.frontFacing ? 1.0 : 0.0);
}

export function rangeUniform(stage: GPUCpuStage, first: int32, moved: Range): Range {
	return isPoint(moved)
		? rangeOf(stage.uniforms[first + (moved.low as int32)])
		: anything(moved.on);
}

export function rangeAdd(a: Range, b: Range): Range {
	return between(a.low + b.low, a.high + b.high, a.on | b.on);
}

export function rangeSub(a: Range, b: Range): Range {
	return between(a.low - b.high, a.high - b.low, a.on | b.on);
}

function least(a: float32, b: float32): float32 {
	return a < b ? a : b;
}

function most(a: float32, b: float32): float32 {
	return a > b ? a : b;
}

export function rangeMul(a: Range, b: Range): Range {
	if (isPoint(a) || isPoint(b)) {
		const p = isPoint(a) ? a.low : b.low;
		const r = isPoint(a) ? b : a;
		return p >= 0.0
			? between(p * r.low, p * r.high, r.on)
			: between(p * r.high, p * r.low, r.on);
	}
	const one = a.low * b.low;
	const two = a.low * b.high;
	const three = a.high * b.low;
	const four = a.high * b.high;
	return between(
		least(least(one, two), least(three, four)),
		most(most(one, two), most(three, four)),
		a.on | b.on,
	);
}

export function rangeSquare(a: Range): Range {
	const v = rangeAbs(a);
	return between(v.low * v.low, v.high * v.high, v.on);
}

export function rangeDiv(a: Range, b: Range): Range {
	if (isPoint(a) && isPoint(b)) {
		return rangeOf(a.low / b.low);
	}
	if (!(b.low > 0.0 || b.high < 0.0)) {
		return anything(a.on | b.on);
	}
	const one = a.low / b.low;
	const two = a.low / b.high;
	const three = a.high / b.low;
	const four = a.high / b.high;
	return between(
		least(least(one, two), least(three, four)),
		most(most(one, two), most(three, four)),
		a.on | b.on,
	);
}

// An operation with no rule here: it still depends on no more than its operands do.
export function rangeUnknown(a: Range, b: Range): Range {
	return anything(a.on | b.on);
}

export function rangeNegative(a: Range): Range {
	return { low: -a.high, high: -a.low, on: a.on };
}

export function rangeAbs(a: Range): Range {
	return a.low >= 0.0
		? a
		: a.high <= 0.0
			? rangeNegative(a)
			: between(0.0, most(-a.low, a.high), a.on);
}

export function rangeMin(a: Range, b: Range): Range {
	const on = a.high <= b.low ? a.on : b.high <= a.low ? b.on : a.on | b.on;
	return between(least(a.low, b.low), least(a.high, b.high), on);
}

export function rangeMax(a: Range, b: Range): Range {
	const on = a.low >= b.high ? a.on : b.low >= a.high ? b.on : a.on | b.on;
	return between(most(a.low, b.low), most(a.high, b.high), on);
}

export function rangeClamp(x: Range, low: Range, high: Range): Range {
	return rangeMax(rangeMin(x, high), low);
}

export function rangeFloor(a: Range): Range {
	return between(Math.floor(a.low) as float32, Math.floor(a.high) as float32, a.on);
}

export function rangeSqrt(a: Range): Range {
	return a.high < 0.0
		? anything(a.on)
		: between(Math.sqrt(most(a.low, 0.0)) as float32, Math.sqrt(a.high) as float32, a.on);
}

export function rangeExp(a: Range): Range {
	return between(Math.exp(a.low) as float32, Math.exp(a.high) as float32, a.on);
}

export function rangePow(a: Range, b: Range): Range {
	if (isPoint(a) && isPoint(b)) {
		return rangeOf(Math.pow(a.low, b.low) as float32);
	}
	return a.low >= 0.0 && isPoint(b) && b.low > 0.0
		? between(Math.pow(a.low, b.low) as float32, Math.pow(a.high, b.low) as float32, a.on)
		: anything(a.on | b.on);
}

export function rangeSin(a: Range): Range {
	return isPoint(a) ? rangeOf(Math.sin(a.low) as float32) : { low: -1.0, high: 1.0, on: a.on };
}

export function rangeCos(a: Range): Range {
	return isPoint(a) ? rangeOf(Math.cos(a.low) as float32) : { low: -1.0, high: 1.0, on: a.on };
}

export function rangeAtan2(a: Range, b: Range): Range {
	return isPoint(a) && isPoint(b)
		? rangeOf(Math.atan2(a.low, b.low) as float32)
		: anything(a.on | b.on);
}

function truncated(value: float32): float32 {
	return (value < 0.0 ? Math.ceil(value) : Math.floor(value)) as float32;
}

// An integer a float32 cannot count is anything, and so is one that wraps below zero.
export function rangeWhole(a: Range, signed: boolean): Range {
	const low = truncated(a.low);
	const high = truncated(a.high);
	return low >= (signed ? -WHOLE : 0.0) && high <= WHOLE
		? between(low, high, a.on)
		: anything(a.on);
}

export function rangeCount(value: int32): Range {
	return rangeOf(value as float32);
}

function truth(always: boolean, never: boolean, on: int32): Range {
	return always ? rangeOf(1.0) : never ? rangeOf(0.0) : { low: 0.0, high: 1.0, on };
}

export function rangeLess(a: Range, b: Range): Range {
	return truth(a.high < b.low, a.low >= b.high, a.on | b.on);
}

export function rangeLessEqual(a: Range, b: Range): Range {
	return truth(a.high <= b.low, a.low > b.high, a.on | b.on);
}

export function rangeEqual(a: Range, b: Range): Range {
	return truth(
		isPoint(a) && isPoint(b) && a.low == b.low,
		a.high < b.low || b.high < a.low,
		a.on | b.on,
	);
}

export function rangeNot(a: Range): Range {
	return { low: 1.0 - a.high, high: 1.0 - a.low, on: a.on };
}

export function rangeChosen(test: Range, yes: Range, no: Range): Range {
	if (test.low > 0.0) {
		return yes;
	}
	if (test.high < 1.0) {
		return no;
	}
	return between(least(yes.low, no.low), most(yes.high, no.high), test.on | yes.on | no.on);
}

export function rangeTexel(u: Range, v: Range): Range {
	const on = u.on | v.on;
	return { low: 0.0, high: 1.0, on: on == 0 ? 0 : on | TEXELS };
}

// A texel read at whole coordinates may hold any number: data textures are read this way.
export function rangeLoaded(place: Range, layer: Range): Range {
	const on = place.on | layer.on;
	return anything(on == 0 ? 0 : on | TEXELS);
}

export function rangeMayBeTrue(test: Range): boolean {
	return test.high > 0.0;
}

export function rangeMayBeFalse(test: Range): boolean {
	return test.low < 1.0;
}

// How many branches in a row an `area` function may leave open before both axes is the answer.
const OPEN_BRANCHES = 5;

// A branch the rectangle does not decide is taken one way on this run and the other way on a later
// one, as stage.way says bit by bit. What decides it is then part of what the colour depends on.
export function rangeTaken(stage: GPUCpuStage, test: Range): boolean {
	if (test.low == test.high) {
		return test.low > 0.0;
	}
	stage.forkedOn |= stage.forks < OPEN_BRANCHES ? test.on : test.on | BOTH_AXES;
	const yes = ((stage.way >> stage.forks) & 1) == 0;
	stage.forks += 1;
	return yes;
}

// What the colour depends on over the rectangle in the stage, or NOTHING where every way discards.
export function askArea(stage: GPUCpuStage, area: (stage: GPUCpuStage) => int32): int32 {
	let on = 0;
	let discards = true;
	stage.way = 0;
	stage.forkedOn = 0;
	while (true) {
		stage.forks = 0;
		const answer = area(stage);
		if (answer != NOTHING) {
			discards = false;
			on |= answer;
		}
		const told = on | stage.forkedOn;
		if ((told & BOTH_AXES) == BOTH_AXES) {
			return told;
		}
		// The next way: the last open branch not yet taken both ways turns, and those after it start over.
		let last = stage.forks - 1;
		while (last >= 0 && ((stage.way >> last) & 1) == 1) {
			last -= 1;
		}
		if (last < 0) {
			return discards ? NOTHING : told;
		}
		stage.way = (stage.way & ((1 << last) - 1)) | (1 << last);
	}
}

function moves(channel: Range): int32 {
	return channel.high - channel.low < QUARTER_LEVEL ? 0 : channel.on;
}

export function rangeColor(red: Range, green: Range, blue: Range, alpha: Range): int32 {
	return moves(red) | moves(green) | moves(blue) | moves(alpha);
}
