import { SvgRefusal } from "../refusal";
import { Str, startsWith } from "../text";
import { Scan, unsupported, trim } from "./state";

const ID_BYTES: int32 = 63;

export function addSpan(spans: Str[], x: Str): void {
	const n = x.e - x.s;
	spans.push({ b: x.b, s: x.s, e: n > ID_BYTES ? x.s + ID_BYTES : x.e });
}

function sameBytes(a: Str, b: Str): boolean {
	if (a.e - a.s != b.e - b.s) {
		return false;
	}
	for (let i: int32 = 0; i < a.e - a.s; i++) {
		if (a.b[a.s + i] != b.b[b.s + i]) {
			return false;
		}
	}
	return true;
}

export function notePaintReference(sc: Scan, value: Str): void {
	const v = trim(value);
	if (!v.startsWith("url(")) {
		return;
	}
	let s = v.s + 4;
	if (s < v.e && v.b[s] == "#".code) {
		s += 1;
	}
	let end = s;
	while (end < v.e && v.b[end] != ")".code) {
		end += 1;
	}
	addSpan(sc.paintRefs, { b: v.b, s: s, e: end });
}

export function checkPaintReferences(sc: Scan): Result<void, SvgRefusal> {
	for (const ref of sc.paintRefs) {
		if (!sc.gradientIds.some((id) => sameBytes(id, ref))) {
			return unsupported(sc, "paint url(#", ref, ") names no gradient");
		}
	}
	return Result.ok(null);
}
