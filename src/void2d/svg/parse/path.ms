import { Str, atofFloat, ch, eq } from "../text";
import { Attr, Parser } from "./state";
import { isCoordinate } from "./coordinate";
import { resetPath, moveTo, addShape, addPath } from "./outline";
import { parseAttribs } from "./attribute";
import {
	Pen,
	argsPerElement,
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
			if ((cmd == 65 || cmd == 97) && (nargs == 3 || nargs == 4)) {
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
					match (cmd) {
						109 | 77 => {
							pathMoveTo(p, pen, args, cmd == 109);
							cmd = cmd == 109 ? 108 : 76;
							rargs = argsPerElement(cmd);
							pen.cpx2 = pen.cpx;
							pen.cpy2 = pen.cpy;
							initPoint = true;
						},
						108 | 76 => {
							pathLineTo(p, pen, args, cmd == 108);
							pen.cpx2 = pen.cpx;
							pen.cpy2 = pen.cpy;
						},
						72 | 104 => {
							pathHLineTo(p, pen, args, cmd == 104);
							pen.cpx2 = pen.cpx;
							pen.cpy2 = pen.cpy;
						},
						86 | 118 => {
							pathVLineTo(p, pen, args, cmd == 118);
							pen.cpx2 = pen.cpx;
							pen.cpy2 = pen.cpy;
						},
						67 | 99 => {
							pathCubicBezTo(p, pen, args, cmd == 99);
						},
						83 | 115 => {
							pathCubicBezShortTo(p, pen, args, cmd == 115);
						},
						81 | 113 => {
							pathQuadBezTo(p, pen, args, cmd == 113);
						},
						84 | 116 => {
							pathQuadBezShortTo(p, pen, args, cmd == 116);
						},
						65 | 97 => {
							pathArcTo(p, pen, args, cmd == 97);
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
				if (cmd == 77 || cmd == 109) {
					if (p.npts > 0) {
						addPath(p, closedFlag);
					}
					resetPath(p);
					closedFlag = false;
					nargs = 0;
				} else if (!initPoint) {
					cmd = 0;
				}
				if (cmd == 90 || cmd == 122) {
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
