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

// scanTag: the cursor sits on '<'; the result is the status, and the new cursor is left in cursor[0].
export function scanTag(sc: Scan, cursor: int32[]): int32 {
	const s = sc.bytes;
	const length = sc.length;
	let i = cursor[0] + 1;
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
		while (i < length && isBlank(s[i] as int32)) {
			i += 1;
		}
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
		const attrStart = i;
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
		while (i < length && isBlank(s[i] as int32)) {
			i += 1;
		}
		let value = emptyAt(sc);
		if (i < length && s[i] == "=".code) {
			i += 1;
			while (i < length && isBlank(s[i] as int32)) {
				i += 1;
			}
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
				sc.opacityRefusedAs = 0;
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
			sc.opacityRefusedAs = 0;
			return code;
		}
		if (isGradient && attr.eq("id")) {
			addSpan(sc.gradientIds, value);
		}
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
	cursor[0] = i;
	return 0;
}
