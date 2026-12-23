import { Str, eq, isDigit, startsWith } from "../text";
import {
	SVG_REFUSED,
	NAME_SHOWN,
	Scan,
	refuse,
	emptyAt,
	inList,
	trim,
} from "./state";
import { notePaintReference } from "./paintReference";

export const OPACITY_ON_GROUP: int32 = 1;
export const OPACITY_IN_STYLE_RULE: int32 = 2;

const DENIED_PROPERTIES: string[] = [
	"clip-path",
	"clip",
	"mask",
	"filter",
	"marker",
	"marker-start",
	"marker-mid",
	"marker-end",
	"visibility",
	"vector-effect",
	"mix-blend-mode",
	"isolation",
	"shape-rendering",
	"transform-origin",
	"transform-box",
];

const CAPS: string[] = ["butt", "round", "square"];
const JOINS: string[] = ["miter", "round", "bevel"];
const FILL_RULES: string[] = ["nonzero", "evenodd"];
const OPACITIES: string[] = [
	"opacity",
	"fill-opacity",
	"stroke-opacity",
	"stop-opacity",
];
const COLOUR_NAMES: string[] = [
	"red",
	"green",
	"blue",
	"yellow",
	"cyan",
	"magenta",
	"black",
	"grey",
	"gray",
	"white",
];

function isHex(c: int32): boolean {
	return isDigit(c) ||
		(c >= "a".code && c <= "f".code) ||
		(c >= "A".code && c <= "F".code);
}

export function isLetter(c: int32): boolean {
	return (c >= "a".code && c <= "z".code) || (c >= "A".code && c <= "Z".code);
}

function colourRefused(value: Str): boolean {
	const v = trim(value);
	const length = v.e - v.s;
	if (v.eq("none") || v.eq("currentColor")) {
		return false;
	}
	if (v.startsWith("url(") || v.startsWith("rgb(")) {
		return false;
	}
	if (length > 0 && v.b[v.s] == "#".code) {
		if (length != 4 && length != 7) {
			return true;
		}
		for (let i: int32 = 1; i < length; i++) {
			if (!isHex(v.b[v.s + i] as int32)) {
				return true;
			}
		}
		return false;
	}
	if (length == 0) {
		return true;
	}
	for (let i: int32 = 0; i < length; i++) {
		if (!isLetter(v.b[v.s + i] as int32)) {
			return true;
		}
	}
	return !inList(v, COLOUR_NAMES);
}

function valueRefused(value: Str, allowed: string[]): boolean {
	return !inList(trim(value), allowed);
}

function hasPercent(x: Str): boolean {
	for (let i = x.s; i < x.e; i++) {
		if (x.b[i] == "%".code) {
			return true;
		}
	}
	return false;
}

export function checkProperty(
	sc: Scan,
	name: Str,
	value: Str,
	isStyleText: boolean,
): int32 {
	const trimmed = trim(value);
	if (inList(name, DENIED_PROPERTIES)) {
		return refuse(sc, SVG_REFUSED, "attribute ", name, "");
	}
	if (trimmed.eq("inherit")) {
		return refuse(sc, SVG_REFUSED, "attribute ", name, " value inherit");
	}
	if (name.eq("style") && !isStyleText) {
		return checkDeclarations(sc, value);
	}
	if (sc.opacityRefusedAs != 0 && name.eq("opacity")) {
		return refuse(
			sc,
			SVG_REFUSED,
			"attribute opacity ",
			emptyAt(sc),
			sc.opacityRefusedAs == OPACITY_ON_GROUP ? "on <g>" : "in a css rule",
		);
	}
	if (name.eq("fill") || name.eq("stroke") || name.eq("stop-color")) {
		if (colourRefused(value)) {
			return refuse(sc, SVG_REFUSED, "attribute ", name, " colour value");
		}
		if (!name.eq("stop-color")) {
			notePaintReference(sc, value);
		}
	} else if (inList(name, OPACITIES)) {
		if (hasPercent(value)) {
			return refuse(sc, SVG_REFUSED, "attribute ", name, " as a percentage");
		}
	} else if (name.eq("stroke-linecap")) {
		if (valueRefused(value, CAPS)) {
			return refuse(sc, SVG_REFUSED, "attribute ", name, " value");
		}
	} else if (name.eq("stroke-linejoin")) {
		if (valueRefused(value, JOINS)) {
			return refuse(sc, SVG_REFUSED, "attribute ", name, " value");
		}
	} else if (name.eq("fill-rule")) {
		if (valueRefused(value, FILL_RULES)) {
			return refuse(sc, SVG_REFUSED, "attribute ", name, " value");
		}
	}
	return 0;
}

export function checkDeclarations(sc: Scan, text: Str): int32 {
	let i = text.s;
	while (i < text.e) {
		let end = i;
		while (end < text.e && text.b[end] != ";".code) {
			end += 1;
		}
		let colon = i;
		while (colon < end && text.b[colon] != ":".code) {
			colon += 1;
		}
		if (colon < end) {
			const name = trim({ b: text.b, s: i, e: colon });
			const value = trim({ b: text.b, s: colon + 1, e: end });
			const folded: Str =
				name.e - name.s <= NAME_SHOWN
					? { b: sc.lowered, s: name.s, e: name.e }
					: name;
			const code = checkProperty(sc, folded, value, true);
			if (code != 0) {
				return code;
			}
		}
		i = end + 1;
	}
	return 0;
}
