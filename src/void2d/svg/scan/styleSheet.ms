import { SvgRefusal } from "../refusal";
import { Str, isDigit } from "../text";
import {
	Scan,
	isBlank,
	unsupported,
	notSvg,
	emptyAt,
	trim,
	startsAt,
	findText,
} from "./state";
import { OPACITY_IN_STYLE_RULE, isLetter, checkDeclarations } from "./property";

function isClassSelector(x: Str): boolean {
	const length = x.e - x.s;
	if (length < 2 || x.b[x.s] != ".".code) {
		return false;
	}
	for (let i: int32 = 1; i < length; i++) {
		const c = x.b[x.s + i] as int32;
		if (!isLetter(c) && !isDigit(c) && c != "_".code && c != "-".code) {
			return false;
		}
	}
	return true;
}

function checkSelectors(
	sc: Scan,
	from: int32,
	to: int32,
): Result<void, SvgRefusal> {
	let i = from;
	while (i <= to) {
		let end = i;
		while (end < to && sc.bytes[end] != ",".code) {
			end += 1;
		}
		const part = trim({ b: sc.bytes, s: i, e: end });
		if (!isClassSelector(part)) {
			return unsupported(sc, "css selector ", part, "");
		}
		i = end + 1;
	}
	return Result.ok(null);
}

function refuseComment(
	sc: Scan,
	at: int32,
	to: int32,
): Result<void, SvgRefusal> {
	const close = findText(sc, to, at + 2, "*/");
	if (close == to) {
		return notSvg("an unterminated css comment");
	}
	return unsupported(
		sc,
		"css comment ",
		{ b: sc.bytes, s: at, e: close + 2 },
		"",
	);
}

export function checkStyleElement(
	sc: Scan,
	from: int32,
	to: int32,
): Result<void, SvgRefusal> {
	let i = from;
	while (i < to) {
		if (isBlank(sc.bytes[i] as int32)) {
			i += 1;
			continue;
		}
		if (startsAt(sc, i, to, "/*")) {
			return refuseComment(sc, i, to);
		}
		if (startsAt(sc, i, to, "<![CDATA[")) {
			return unsupported(sc, "css in a CDATA section", emptyAt(sc), "");
		}
		if (sc.bytes[i] == "@".code) {
			return unsupported(sc, "css at-rule ", { b: sc.bytes, s: i, e: to }, "");
		}
		let open = i;
		while (open < to && sc.bytes[open] != "{".code) {
			open += 1;
		}
		if (open == to) {
			return notSvg("a css rule without a block");
		}
		try checkSelectors(sc, i, open);
		let close = open + 1;
		while (close < to && sc.bytes[close] != "}".code) {
			close += 1;
		}
		if (close == to) {
			return notSvg("a css block without its closing brace");
		}
		const comment = findText(sc, close, open + 1, "/*");
		if (comment < close) {
			return refuseComment(sc, comment, to);
		}
		sc.opacityRefusedAs = OPACITY_IN_STYLE_RULE;
		try checkDeclarations(sc, { b: sc.bytes, s: open + 1, e: close });
		sc.opacityRefusedAs = 0;
		i = close + 1;
	}
	return Result.ok(null);
}
