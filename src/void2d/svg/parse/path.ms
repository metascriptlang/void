import { Str, atofFloat, ch, eq } from "../text";
import { Attr, Parser } from "./state";
import { isCoordinate } from "./coordinate";
import { resetPath, moveTo, addShape, addPath } from "./outline";
import { parseAttribs } from "./attribute";
import {
	Pen,
	argsPerElement,
	lowerCase,
	pathMoveTo,
	pathLineTo,
	pathHLineTo,
	pathVLineTo,
	pathCubicBezTo,
	pathCubicBezShortTo,
	pathQuadBezTo,
	pathQuadBezShortTo,
} from "./pathCommand";
import { pathArcTo } from "./pathArc";
import { Item, nextArcFlagItem, nextPathItem, itemStr } from "./token";

export function parsePath(p: Parser, attrs: Attr[]): void {
	let d: Str = { b: [], s: 0, e: 0 };
	let hasD = false;
	for (let i: int32 = 0; i < (attrs.length as int32); i++) {
		if (attrs[i].name.eq("d")) {
			d = attrs[i].value;
			hasD = true;
		} else {
			const one: Attr[] = [attrs[i]];
			parseAttribs(p, one);
		}
	}

	if (hasD) {
		resetPath(p);
		const pen = new Pen();
		let cmd: int32 = 0;
		const args: float32[] = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0];
		let nargs: int32 = 0;
		let rargs: int32 = 0;
		let initPoint = false;
		let closedFlag = false;
		const item = new Item();
		let s: int32 = 0;

		while (d.ch(s) != 0) {
			item.from = s;
			item.to = s;
			if (lowerCase(cmd) == "a".code && (nargs == 3 || nargs == 4)) {
				s = nextArcFlagItem(d, s, item);
			}
			if (item.to == item.from) {
				s = nextPathItem(d, s, item);
			}
			if (item.to == item.from) {
				break;
			}
			const text = itemStr(d, item);
			if (cmd != 0 && isCoordinate(text)) {
				if (nargs < 10) {
					args[nargs] = text.atofFloat();
					nargs += 1;
				}
				if (nargs >= rargs) {
					const rel = cmd >= "a".code;
					match (lowerCase(cmd)) {
						"m".code => {
							pathMoveTo(p, pen, args, rel);
							cmd = rel ? "l".code : "L".code;
							rargs = argsPerElement(cmd);
							pen.cpx2 = pen.cpx;
							pen.cpy2 = pen.cpy;
							initPoint = true;
						},
						"l".code => {
							pathLineTo(p, pen, args, rel);
							pen.cpx2 = pen.cpx;
							pen.cpy2 = pen.cpy;
						},
						"h".code => {
							pathHLineTo(p, pen, args, rel);
							pen.cpx2 = pen.cpx;
							pen.cpy2 = pen.cpy;
						},
						"v".code => {
							pathVLineTo(p, pen, args, rel);
							pen.cpx2 = pen.cpx;
							pen.cpy2 = pen.cpy;
						},
						"c".code => {
							pathCubicBezTo(p, pen, args, rel);
						},
						"s".code => {
							pathCubicBezShortTo(p, pen, args, rel);
						},
						"q".code => {
							pathQuadBezTo(p, pen, args, rel);
						},
						"t".code => {
							pathQuadBezShortTo(p, pen, args, rel);
						},
						"a".code => {
							pathArcTo(p, pen, args, rel);
							pen.cpx2 = pen.cpx;
							pen.cpy2 = pen.cpy;
						},
						_ => {
							if (nargs >= 2) {
								pen.cpx = args[nargs - 2];
								pen.cpy = args[nargs - 1];
								pen.cpx2 = pen.cpx;
								pen.cpy2 = pen.cpy;
							}
						},
					};
					nargs = 0;
				}
			} else {
				cmd = text.ch(0);
				if (lowerCase(cmd) == "m".code) {
					if (p.npts > 0) {
						addPath(p, closedFlag);
					}
					resetPath(p);
					closedFlag = false;
					nargs = 0;
				} else if (!initPoint) {
					cmd = 0;
				}
				if (lowerCase(cmd) == "z".code) {
					closedFlag = true;
					if (p.npts > 0) {
						pen.cpx = p.pts[0];
						pen.cpy = p.pts[1];
						pen.cpx2 = pen.cpx;
						pen.cpy2 = pen.cpy;
						addPath(p, closedFlag);
					}
					resetPath(p);
					moveTo(p, pen.cpx, pen.cpy);
					closedFlag = false;
					nargs = 0;
				}
				rargs = argsPerElement(cmd);
				if (rargs == -1) {
					cmd = 0;
					rargs = 0;
				}
			}
		}
		if (p.npts != 0) {
			addPath(p, closedFlag);
		}
	}
	addShape(p);
}
