import { Str, isDigit } from "../text";
import {
	SVG_REFUSED,
	Scan,
	isBlank,
	refuse,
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

function checkSelectors(sc: Scan, from: int32, to: int32): int32 {
	let i = from;
	while (i <= to) {
		let end = i;
		while (end < to && sc.bytes[end] != ",".code) {
			end += 1;
		}
		const part = trim({ b: sc.bytes, s: i, e: end });
		if (!isClassSelector(part)) {
			return refuse(sc, SVG_REFUSED, "css selector ", part, "");
		}
		i = end + 1;
	}
	return 0;
}

function refuseComment(sc: Scan, at: int32, to: int32): int32 {
	const close = findText(sc, to, at + 2, "*/");
	if (close == to) {
		return notSvg(sc, "an unterminated css comment");
	}
	return refuse(
		sc,
		SVG_REFUSED,
		"css comment ",
		{ b: sc.bytes, s: at, e: close + 2 },
		"",
	);
}

export function checkStyleElement(sc: Scan, from: int32, to: int32): int32 {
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
			return refuse(sc, SVG_REFUSED, "css in a CDATA section", emptyAt(sc), "");
		}
		if (sc.bytes[i] == "@".code) {
			return refuse(
				sc,
				SVG_REFUSED,
				"css at-rule ",
				{ b: sc.bytes, s: i, e: to },
				"",
			);
		}
		let open = i;
		while (open < to && sc.bytes[open] != "{".code) {
			open += 1;
		}
		if (open == to) {
			return notSvg(sc, "a css rule without a block");
		}
		let code = checkSelectors(sc, i, open);
		if (code != 0) {
			return code;
		}
		let close = open + 1;
		while (close < to && sc.bytes[close] != "}".code) {
			close += 1;
		}
		if (close == to) {
			return notSvg(sc, "a css block without its closing brace");
		}
		const comment = findText(sc, close, open + 1, "/*");
		if (comment < close) {
			return refuseComment(sc, comment, to);
		}
		sc.opacityRefusedAs = OPACITY_IN_STYLE_RULE;
		code = checkDeclarations(sc, { b: sc.bytes, s: open + 1, e: close });
		sc.opacityRefusedAs = 0;
		if (code != 0) {
			return code;
		}
		i = close + 1;
	}
	return 0;
}
