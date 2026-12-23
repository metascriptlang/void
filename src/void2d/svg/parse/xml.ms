import { PAINT_LINEAR_GRADIENT, PAINT_RADIAL_GRADIENT } from "../image";
import { Str, ch, eq, isSpace, sub } from "../text";
import { Attr, StyleDecl, Parser, pushAttr, popAttr } from "./state";
import { parseAttribs } from "./attribute";
import { parsePath } from "./path";
import {
	parseRect,
	parseCircle,
	parseEllipse,
	parseLine,
	parsePoly,
} from "./shape";
import { newGradient, parseGradientStop } from "./gradient";
import { parseSvg } from "./viewBox";

const XML_MAX_ATTRIBS: int32 = 256;
const MAX_CLASSES: int32 = 32;

function startElement(p: Parser, el: Str, attrs: Attr[]): void {
	if (p.defsFlag) {
		if (el.eq("linearGradient")) {
			newGradient(p, attrs, PAINT_LINEAR_GRADIENT);
		} else if (el.eq("radialGradient")) {
			newGradient(p, attrs, PAINT_RADIAL_GRADIENT);
		} else if (el.eq("stop")) {
			parseGradientStop(p, attrs);
		} else if (el.eq("style")) {
			p.styleFlag = true;
		}
		return;
	}

	if (el.eq("g")) {
		pushAttr(p);
		parseAttribs(p, attrs);
	} else if (el.eq("path")) {
		if (p.pathFlag) {
			return;
		}
		pushAttr(p);
		parsePath(p, attrs);
		popAttr(p);
	} else if (el.eq("rect")) {
		pushAttr(p);
		parseRect(p, attrs);
		popAttr(p);
	} else if (el.eq("circle")) {
		pushAttr(p);
		parseCircle(p, attrs);
		popAttr(p);
	} else if (el.eq("ellipse")) {
		pushAttr(p);
		parseEllipse(p, attrs);
		popAttr(p);
	} else if (el.eq("line")) {
		pushAttr(p);
		parseLine(p, attrs);
		popAttr(p);
	} else if (el.eq("polyline")) {
		pushAttr(p);
		parsePoly(p, attrs, false);
		popAttr(p);
	} else if (el.eq("polygon")) {
		pushAttr(p);
		parsePoly(p, attrs, true);
		popAttr(p);
	} else if (el.eq("linearGradient")) {
		newGradient(p, attrs, PAINT_LINEAR_GRADIENT);
	} else if (el.eq("radialGradient")) {
		newGradient(p, attrs, PAINT_RADIAL_GRADIENT);
	} else if (el.eq("stop")) {
		parseGradientStop(p, attrs);
	} else if (el.eq("defs")) {
		p.defsFlag = true;
	} else if (el.eq("svg")) {
		parseSvg(p, attrs);
	} else if (el.eq("style")) {
		p.styleFlag = true;
	}
}

function endElement(p: Parser, el: Str): void {
	if (el.eq("g")) {
		popAttr(p);
	} else if (el.eq("path")) {
		p.pathFlag = false;
	} else if (el.eq("defs")) {
		p.defsFlag = false;
	} else if (el.eq("style")) {
		p.styleFlag = false;
	}
}

// nsvg__content: the selector lists and property blocks of a style element.
function content(p: Parser, s: Str): void {
	if (!p.styleFlag) {
		return;
	}
	let at: int32 = 0;
	while (s.ch(at) != 0) {
		const staged: StyleDecl[] = [];
		const selectors: Str[] = [];
		while (s.ch(at) != 0 && s.ch(at) != "{".code) {
			while (s.ch(at) != 0 && (isSpace(s.ch(at)) || s.ch(at) == ",".code)) {
				at += 1;
			}
			if (s.ch(at) == 0 || s.ch(at) == "{".code) {
				break;
			}
			const selStart = at;
			while (
				s.ch(at) != 0 &&
				!isSpace(s.ch(at)) &&
				s.ch(at) != ",".code &&
				s.ch(at) != "{".code
			) {
				at += 1;
			}
			const selEnd = at;
			const full = (selectors.length as int32) >= MAX_CLASSES;
			if (s.ch(selStart) != ".".code || full) {
				continue;
			}
			selectors.push(s.sub(selStart + 1, selEnd));
		}
		if (s.ch(at) == 0) {
			break;
		}
		at += 1;
		const propsStart = at;
		while (s.ch(at) != 0 && s.ch(at) != "}".code) {
			at += 1;
		}
		const properties = s.sub(propsStart, at);
		for (let i: int32 = 0; i < (selectors.length as int32); i++) {
			p.styles.push({ className: selectors[i], properties: properties });
		}
		if (s.ch(at) != 0) {
			at += 1;
		}
	}
}

function parseElement(p: Parser, text: Str): void {
	let at: int32 = 0;
	let start = false;
	let end = false;
	while (text.ch(at) != 0 && isSpace(text.ch(at))) {
		at += 1;
	}
	if (text.ch(at) == "/".code) {
		at += 1;
		end = true;
	} else {
		start = true;
	}
	if (text.ch(at) == 0 || text.ch(at) == "?".code || text.ch(at) == "!".code) {
		return;
	}
	const nameStart = at;
	while (text.ch(at) != 0 && !isSpace(text.ch(at))) {
		at += 1;
	}
	const name = text.sub(nameStart, at);
	if (text.ch(at) != 0) {
		at += 1;
	}

	const attrs: Attr[] = [];
	let nattr: int32 = 0;
	while (!end && text.ch(at) != 0 && nattr < XML_MAX_ATTRIBS - 3) {
		while (text.ch(at) != 0 && isSpace(text.ch(at))) {
			at += 1;
		}
		if (text.ch(at) == 0) {
			break;
		}
		if (text.ch(at) == "/".code) {
			end = true;
			break;
		}
		const attrStart = at;
		while (
			text.ch(at) != 0 && !isSpace(text.ch(at)) && text.ch(at) != "=".code
		) {
			at += 1;
		}
		const attrName = text.sub(attrStart, at);
		if (text.ch(at) != 0) {
			at += 1;
		}
		while (
			text.ch(at) != 0 && text.ch(at) != "\"".code && text.ch(at) != "'".code
		) {
			at += 1;
		}
		if (text.ch(at) == 0) {
			break;
		}
		const quote = text.ch(at);
		at += 1;
		const valueStart = at;
		while (text.ch(at) != 0 && text.ch(at) != quote) {
			at += 1;
		}
		const value = text.sub(valueStart, at);
		if (text.ch(at) != 0) {
			at += 1;
		}
		attrs.push({ name: attrName, value: value });
		nattr += 2;
	}
	if (start) {
		startElement(p, name, attrs);
	}
	if (end) {
		endElement(p, name);
	}
}

export function parseXml(p: Parser, length: int32): void {
	const input = p.source;
	let s: int32 = 0;
	let mark: int32 = 0;
	let inTag = false;
	while (s < length) {
		const c = input[s] as int32;
		if (c == "<".code && !inTag) {
			let from = mark;
			while (from < s && isSpace(input[from] as int32)) {
				from += 1;
			}
			if (from < s) {
				content(p, { b: input, s: from, e: s });
			}
			s += 1;
			mark = s;
			inTag = true;
		} else if (c == ">".code && inTag) {
			parseElement(p, { b: input, s: mark, e: s });
			s += 1;
			mark = s;
			inTag = false;
		} else {
			s += 1;
		}
	}
}
