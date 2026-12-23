import { SvgRefusal, SvgStatus } from "../refusal";
import { Str, eq } from "../text";

export const NAME_SHOWN: int32 = 48;
const FORM_FEED: int32 = 12;
const LOWER_LETTERS: string = "abcdefghijklmnopqrstuvwxyz";

export class Scan {
	text: string = "";
	bytes: uint8[] = [];
	lowered: uint8[] = [];
	length: int32 = 0;
	at: int32 = 0;
	svgCount: int32 = 0;
	opacityRefusedAs: int32 = 0;
	gradientIds: Str[] = [];
	paintRefs: Str[] = [];
}

// isSpace of svgMask.c: the five characters, not \v and not the terminator.
export function isBlank(c: int32): boolean {
	return c == " ".code || c == "\t".code || c == "\n".code ||
		c == "\r".code || c == FORM_FEED;
}

function isContinuation(c: int32): boolean {
	return c >= 128 && c < 192;
}

// The reason shows at most NAME_SHOWN bytes of a name, backed up to a character boundary, and
// writes the ASCII upper case letters that a lowered copy changed as their lower case.
function shown(sc: Scan, name: Str): string {
	let n = name.e - name.s;
	if (n > NAME_SHOWN) {
		n = NAME_SHOWN;
	}
	while (
		n > 0 &&
		name.s + n < sc.length &&
		isContinuation(sc.bytes[name.s + n] as int32)
	) {
		n -= 1;
	}
	const end = name.s + n;
	let out = "";
	let run = name.s;
	for (let i = name.s; i < end; i++) {
		const c = name.b[i] as int32;
		if (c != (sc.bytes[i] as int32)) {
			out += sc.text.byteSlice(run, i);
			const letter = c - "a".code;
			out += LOWER_LETTERS.byteSlice(letter, letter + 1);
			run = i + 1;
		}
	}
	out += sc.text.byteSlice(run, end);
	return out;
}

export function refuse(
	sc: Scan,
	status: SvgStatus,
	kind: string,
	name: Str,
	tail: string,
): Result<void, SvgRefusal> {
	return Result.err({ status, reason: kind + shown(sc, name) + tail });
}

export function unsupported(
	sc: Scan,
	kind: string,
	name: Str,
	tail: string,
): Result<void, SvgRefusal> {
	return refuse(sc, SvgStatus.Unsupported, kind, name, tail);
}

export function notSvg(reason: string): Result<void, SvgRefusal> {
	return Result.err({ status: SvgStatus.NotSvg, reason });
}

export function emptyAt(sc: Scan): Str {
	return { b: sc.bytes, s: 0, e: 0 };
}

export function inList(name: Str, list: string[]): boolean {
	for (const entry of list) {
		if (name.eq(entry)) {
			return true;
		}
	}
	return false;
}

export function trim(x: Str): Str {
	let s = x.s;
	let e = x.e;
	while (e > s && isBlank(x.b[s] as int32)) {
		s += 1;
	}
	while (e > s && isBlank(x.b[e - 1] as int32)) {
		e -= 1;
	}
	return { b: x.b, s: s, e: e };
}

export function startsAt(
	sc: Scan,
	pos: int32,
	limit: int32,
	literal: string,
): boolean {
	const n = literal.byteLength();
	if (pos + n > limit) {
		return false;
	}
	for (let k: int32 = 0; k < n; k++) {
		if ((sc.bytes[pos + k] as int32) != literal.byteAt(k)) {
			return false;
		}
	}
	return true;
}

// The index of `needle` at or after `from`, or `limit` when it does not occur before it.
export function findText(sc: Scan, limit: int32, from: int32, needle: string): int32 {
	const n = needle.byteLength();
	for (let i = from; i + n <= limit; i++) {
		if (startsAt(sc, i, limit, needle)) {
			return i;
		}
	}
	return limit;
}
