import {
	Str,
	atofFloat,
	ch,
	isDigit,
	numberEnd,
	numberItem,
	startsWith,
	sub,
} from "../text";
import {
	NSVG_PI,
	xformIdentity,
	xformMultiply,
	xformPremultiply,
	xformSetRotation,
	xformSetScale,
	xformSetSkewX,
	xformSetSkewY,
	xformSetTranslation,
} from "../xform";

// What nsvg__parseTransformArgs read: its arguments' count, and the length it returns in C.
struct TransformArgs {
	count: int32;
	length: int32;
}

function parseTransformArgs(
	x: Str,
	args: float32[],
	maxNa: int32,
): TransformArgs {
	let count: int32 = 0;
	let ptr: int32 = 0;
	while (x.ch(ptr) != 0 && x.ch(ptr) != "(".code) {
		ptr += 1;
	}
	if (x.ch(ptr) == 0) {
		return { count, length: 1 };
	}
	let end = ptr;
	while (x.ch(end) != 0 && x.ch(end) != ")".code) {
		end += 1;
	}
	if (x.ch(end) == 0) {
		return { count, length: 1 };
	}
	while (ptr < end) {
		const c = x.ch(ptr);
		if (c == "-".code || c == "+".code || c == ".".code || isDigit(c)) {
			if (count >= maxNa) {
				return { count, length: 0 };
			}
			const stop = x.numberEnd(ptr);
			args[count] = x.numberItem(ptr, stop).atofFloat();
			count += 1;
			ptr = stop;
		} else {
			ptr += 1;
		}
	}
	return { count, length: end };
}

export function copySix(target: float32[], source: float32[]): void {
	for (let i: int32 = 0; i < 6; i++) {
		target[i] = source[i];
	}
}

function parseMatrix(xform: float32[], x: Str): int32 {
	const t: float32[] = [0, 0, 0, 0, 0, 0];
	const read = parseTransformArgs(x, t, 6);
	if (read.count != 6) {
		return read.length;
	}
	copySix(xform, t);
	return read.length;
}

function parseTranslate(xform: float32[], x: Str): int32 {
	const args: float32[] = [0, 0];
	const t: float32[] = [0, 0, 0, 0, 0, 0];
	const read = parseTransformArgs(x, args, 2);
	if (read.count == 1) {
		args[1] = 0.0;
	}
	xformSetTranslation(t, args[0], args[1]);
	copySix(xform, t);
	return read.length;
}

function parseScale(xform: float32[], x: Str): int32 {
	const args: float32[] = [0, 0];
	const t: float32[] = [0, 0, 0, 0, 0, 0];
	const read = parseTransformArgs(x, args, 2);
	if (read.count == 1) {
		args[1] = args[0];
	}
	xformSetScale(t, args[0], args[1]);
	copySix(xform, t);
	return read.length;
}

function parseSkewX(xform: float32[], x: Str): int32 {
	const args: float32[] = [0];
	const t: float32[] = [0, 0, 0, 0, 0, 0];
	const read = parseTransformArgs(x, args, 1);
	const angle: float32 = (args[0] / 180.0) * NSVG_PI;
	xformSetSkewX(t, angle);
	copySix(xform, t);
	return read.length;
}

function parseSkewY(xform: float32[], x: Str): int32 {
	const args: float32[] = [0];
	const t: float32[] = [0, 0, 0, 0, 0, 0];
	const read = parseTransformArgs(x, args, 1);
	const angle: float32 = (args[0] / 180.0) * NSVG_PI;
	xformSetSkewY(t, angle);
	copySix(xform, t);
	return read.length;
}

function parseRotate(xform: float32[], x: Str): int32 {
	const args: float32[] = [0, 0, 0];
	const m: float32[] = [0, 0, 0, 0, 0, 0];
	const t: float32[] = [0, 0, 0, 0, 0, 0];
	const read = parseTransformArgs(x, args, 3);
	if (read.count == 1) {
		args[1] = 0.0;
		args[2] = 0.0;
	}
	xformIdentity(m);
	if (read.count > 1) {
		xformSetTranslation(t, -args[1], -args[2]);
		xformMultiply(m, t);
	}
	const angle: float32 = (args[0] / 180.0) * NSVG_PI;
	xformSetRotation(t, angle);
	xformMultiply(m, t);
	if (read.count > 1) {
		xformSetTranslation(t, args[1], args[2]);
		xformMultiply(m, t);
	}
	copySix(xform, m);
	return read.length;
}

// The C leaves `t` unset when matrix() has other than six numbers and reads whatever the last
// transform left there; t starts as the identity here and persists the same way.
export function parseTransform(xform: float32[], x: Str): void {
	const t: float32[] = [1, 0, 0, 1, 0, 0];
	xformIdentity(xform);
	let at: int32 = 0;
	while (x.ch(at) != 0) {
		const rest = x.sub(at, x.e - x.s);
		let len: int32 = 0;
		if (rest.startsWith("matrix")) {
			len = parseMatrix(t, rest);
		} else if (rest.startsWith("translate")) {
			len = parseTranslate(t, rest);
		} else if (rest.startsWith("scale")) {
			len = parseScale(t, rest);
		} else if (rest.startsWith("rotate")) {
			len = parseRotate(t, rest);
		} else if (rest.startsWith("skewX")) {
			len = parseSkewX(t, rest);
		} else if (rest.startsWith("skewY")) {
			len = parseSkewY(t, rest);
		} else {
			at += 1;
			continue;
		}
		if (len != 0) {
			at += len;
		} else {
			at += 1;
			continue;
		}
		xformPremultiply(xform, t);
	}
}
