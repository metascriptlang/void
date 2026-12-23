import { Str, eq } from "../text";
import {
	SVG_NOT_SVG,
	SVG_REFUSED,
	Scan,
	isBlank,
	refuse,
	notSvg,
	emptyAt,
	inList,
	findText,
} from "./state";
import { addSpan } from "./paintReference";
import { OPACITY_ON_GROUP, checkProperty } from "./property";
import { checkStyleElement } from "./styleSheet";

const ELEMENTS: string[] = [
	"svg",
	"g",
	"path",
	"rect",
	"circle",
	"ellipse",
	"line",
	"polyline",
	"polygon",
	"defs",
	"linearGradient",
	"radialGradient",
	"stop",
	"style",
	"title",
	"desc",
	"metadata",
];

function skipBlanks(sc: Scan, from: int32): int32 {
	let i = from;
	while (i < sc.length && isBlank(sc.bytes[i] as int32)) {
		i += 1;
	}
	return i;
}

// Checks the attribute that starts at sc.at and moves past it.
function scanAttribute(sc: Scan, inGradient: boolean): int32 {
	const s = sc.bytes;
	const length = sc.length;
	const attrStart = sc.at;
	let i = attrStart;
	while (
		i < length &&
		!isBlank(s[i] as int32) &&
		s[i] != "=".code &&
		s[i] != "/".code &&
		s[i] != ">".code
	) {
		i += 1;
	}
	const attr: Str = { b: s, s: attrStart, e: i };
	if (i == attrStart) {
		return notSvg(sc, "a malformed attribute");
	}
	i = skipBlanks(sc, i);
	let value = emptyAt(sc);
	if (i < length && s[i] == "=".code) {
		i = skipBlanks(sc, i + 1);
		if (i >= length || (s[i] != "\"".code && s[i] != "'".code)) {
			return refuse(
				sc,
				SVG_NOT_SVG,
				"attribute ",
				attr,
				" without a quoted value",
			);
		}
		const quote = s[i];
		i += 1;
		const valueStart = i;
		while (i < length && s[i] != quote) {
			i += 1;
		}
		if (i >= length) {
			return notSvg(sc, "an unterminated attribute value");
		}
		value = { b: s, s: valueStart, e: i };
		i += 1;
		if (findText(sc, value.e, value.s, ">") < value.e) {
			return refuse(
				sc,
				SVG_REFUSED,
				"attribute ",
				attr,
				" value holding '>'",
			);
		}
	}
	const code = checkProperty(sc, attr, value, false);
	if (code != 0) {
		return code;
	}
	if (inGradient && attr.eq("id")) {
		addSpan(sc.gradientIds, value);
	}
	sc.at = i;
	return 0;
}

// scanTag: sc.at sits on '<' and moves past the tag; the result is the status.
export function scanTag(sc: Scan): int32 {
	const s = sc.bytes;
	const length = sc.length;
	let i = sc.at + 1;
	const nameStart = i;
	while (
		i < length &&
		!isBlank(s[i] as int32) &&
		s[i] != "/".code &&
		s[i] != ">".code
	) {
		i += 1;
	}
	const name: Str = { b: s, s: nameStart, e: i };
	if (i == nameStart) {
		return notSvg(sc, "a tag without a name");
	}
	if (!inList(name, ELEMENTS)) {
		return refuse(sc, SVG_REFUSED, "element <", name, ">");
	}
	if (name.eq("svg")) {
		sc.svgCount += 1;
		if (sc.svgCount > 1) {
			return refuse(
				sc,
				SVG_REFUSED,
				"element <svg>",
				emptyAt(sc),
				" inside <svg>",
			);
		}
	} else if (sc.svgCount == 0) {
		return refuse(sc, SVG_NOT_SVG, "root element <", name, "> is not <svg>");
	}
	let selfClosing = false;
	const isGradient = name.eq("linearGradient") || name.eq("radialGradient");
	sc.opacityRefusedAs = name.eq("g") ? OPACITY_ON_GROUP : 0;
	while (true) {
		i = skipBlanks(sc, i);
		if (i >= length) {
			return notSvg(sc, "an unterminated tag");
		}
		if (s[i] == ">".code) {
			i += 1;
			break;
		}
		if (s[i] == "/".code && i + 1 < length && s[i + 1] == ">".code) {
			selfClosing = true;
			i += 2;
			break;
		}
		sc.at = i;
		const code = scanAttribute(sc, isGradient);
		if (code != 0) {
			sc.opacityRefusedAs = 0;
			return code;
		}
		i = sc.at;
	}
	sc.opacityRefusedAs = 0;
	if (name.eq("style") && !selfClosing) {
		const close = findText(sc, length, i, "</style");
		if (close == length) {
			return notSvg(sc, "a <style> element without its end tag");
		}
		const code = checkStyleElement(sc, i, close);
		if (code != 0) {
			return code;
		}
		i = close;
	}
	sc.at = i;
	return 0;
}
