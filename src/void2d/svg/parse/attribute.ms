import { Str, ch, eq, isSpace, same, startsWith, sub } from "../text";
import { xformPremultiply } from "../xform";
import {
	PRESENCE_NONE,
	PRESENCE_COLOR,
	PRESENCE_URL,
	Attr,
	Parser,
	curAttr,
} from "./state";
import { actualLength, parseCoordinate } from "./coordinate";
import { parseTransform } from "./transform";
import {
	parseOpacity,
	parseMiterLimit,
	parseUrl,
	parseLineCap,
	parseLineJoin,
	parseFillRule,
	parsePaintOrder,
	parseStrokeDashArray,
} from "./styleValue";

const MAX_STYLE_DEPTH: int32 = 64;
const NAME_VALUE_BYTES: int32 = 511;

function applyClassStyles(p: Parser, value: Str): void {
	let cur: int32 = 0;
	while (value.ch(cur) != 0) {
		while (value.ch(cur) != 0 && isSpace(value.ch(cur))) {
			cur += 1;
		}
		if (value.ch(cur) == 0) {
			break;
		}
		const classStart = cur;
		while (value.ch(cur) != 0 && !isSpace(value.ch(cur))) {
			cur += 1;
		}
		const token = value.sub(classStart, cur);
		for (let i = (p.styles.length as int32) - 1; i >= 0; i--) {
			if (p.styles[i].className.same(token)) {
				parseStyle(p, p.styles[i].properties);
			}
		}
	}
}

export function parseAttr(p: Parser, name: Str, value: Str): boolean {
	const attr = curAttr(p);
	if (name.eq("style")) {
		parseStyle(p, value);
	} else if (name.eq("display")) {
		if (value.eq("none")) {
			attr.visible = false;
		}
	} else if (name.eq("fill")) {
		if (value.eq("none")) {
			attr.hasFill = PRESENCE_NONE;
		} else if (value.startsWith("url(")) {
			attr.hasFill = PRESENCE_URL;
			attr.fillGradient = parseUrl(value);
		} else {
			attr.hasFill = PRESENCE_COLOR;
		}
	} else if (name.eq("opacity")) {
		attr.opacity = parseOpacity(value);
	} else if (name.eq("fill-opacity")) {
		attr.fillOpacity = parseOpacity(value);
	} else if (name.eq("stroke")) {
		if (value.eq("none")) {
			attr.hasStroke = PRESENCE_NONE;
		} else if (value.startsWith("url(")) {
			attr.hasStroke = PRESENCE_URL;
			attr.strokeGradient = parseUrl(value);
		} else {
			attr.hasStroke = PRESENCE_COLOR;
		}
	} else if (name.eq("stroke-width")) {
		attr.strokeWidth = parseCoordinate(p, value, 0.0, actualLength(p));
	} else if (name.eq("stroke-dasharray")) {
		attr.strokeDashCount = parseStrokeDashArray(p, value, attr.strokeDashArray);
	} else if (name.eq("stroke-dashoffset")) {
		attr.strokeDashOffset = parseCoordinate(p, value, 0.0, actualLength(p));
	} else if (name.eq("stroke-opacity")) {
		attr.strokeOpacity = parseOpacity(value);
	} else if (name.eq("stroke-linecap")) {
		attr.strokeLineCap = parseLineCap(value);
	} else if (name.eq("stroke-linejoin")) {
		attr.strokeLineJoin = parseLineJoin(value);
	} else if (name.eq("stroke-miterlimit")) {
		attr.miterLimit = parseMiterLimit(value);
	} else if (name.eq("fill-rule")) {
		attr.fillRule = parseFillRule(value);
	} else if (name.eq("font-size")) {
		attr.fontSize = parseCoordinate(p, value, 0.0, actualLength(p));
	} else if (name.eq("transform")) {
		const xform: float32[] = [0, 0, 0, 0, 0, 0];
		parseTransform(xform, value);
		xformPremultiply(attr.xform, xform);
	} else if (name.eq("stop-color")) {
		return true;
	} else if (name.eq("stop-opacity")) {
		attr.stopOpacity = parseOpacity(value);
	} else if (name.eq("offset")) {
		attr.stopOffset = parseCoordinate(p, value, 0.0, 1.0);
	} else if (name.eq("paint-order")) {
		attr.paintOrder = parsePaintOrder(value);
	} else if (name.eq("id")) {
		return true;
	} else if (name.eq("class")) {
		applyClassStyles(p, value);
	} else {
		return false;
	}
	return true;
}

function parseNameValue(
	p: Parser,
	str: Str,
	start: int32,
	end: int32,
): boolean {
	let at = start;
	while (at < end && str.ch(at) != ":".code) {
		at += 1;
	}
	let val = at;
	while (at > start && (str.ch(at) == ":".code || isSpace(str.ch(at)))) {
		at -= 1;
	}
	at += 1;
	const nameLength = Math.min(at - start, NAME_VALUE_BYTES);
	const name = str.sub(start, start + nameLength);
	while (val < end && (str.ch(val) == ":".code || isSpace(str.ch(val)))) {
		val += 1;
	}
	const valueLength = Math.min(end - val, NAME_VALUE_BYTES);
	const value = str.sub(val, val + valueLength);
	return parseAttr(p, name, value);
}

function parseStyle(p: Parser, str: Str): void {
	if (p.styleDepth >= MAX_STYLE_DEPTH) {
		p.refusal = "style rules nest deeper than 64 levels: a class names itself";
	}
	if (p.refusal != "") {
		return;
	}
	p.styleDepth += 1;
	let at: int32 = 0;
	while (str.ch(at) != 0) {
		while (str.ch(at) != 0 && isSpace(str.ch(at))) {
			at += 1;
		}
		const start = at;
		while (str.ch(at) != 0 && str.ch(at) != ";".code) {
			at += 1;
		}
		let end = at;
		while (end > start && (str.ch(end) == ";".code || isSpace(str.ch(end)))) {
			end -= 1;
		}
		end += 1;
		parseNameValue(p, str, start, end);
		if (str.ch(at) != 0) {
			at += 1;
		}
	}
	p.styleDepth -= 1;
}

export function parseAttribs(p: Parser, attrs: Attr[]): void {
	for (let i: int32 = 0; i < (attrs.length as int32); i++) {
		if (attrs[i].name.eq("style")) {
			parseStyle(p, attrs[i].value);
		} else {
			parseAttr(p, attrs[i].name, attrs[i].value);
		}
	}
}
