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

function dropControl(pen: Pen): void {
	pen.cpx2 = pen.cpx;
	pen.cpy2 = pen.cpy;
}

function pathCommand(
	p: Parser,
	pen: Pen,
	cmd: int32,
	args: float32[],
	nargs: int32,
): void {
	const rel = cmd >= "a".code;
	match (lowerCase(cmd)) {
		"m".code => {
			pathMoveTo(p, pen, args, rel);
			dropControl(pen);
		},
		"l".code => {
			pathLineTo(p, pen, args, rel);
			dropControl(pen);
		},
		"h".code => {
			pathHLineTo(p, pen, args, rel);
			dropControl(pen);
		},
		"v".code => {
			pathVLineTo(p, pen, args, rel);
			dropControl(pen);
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
			dropControl(pen);
		},
		_ => {
			if (nargs >= 2) {
				pen.cpx = args[nargs - 2];
				pen.cpy = args[nargs - 1];
				dropControl(pen);
			}
		},
	};
}

function closePath(p: Parser, pen: Pen): void {
	if (p.npts > 0) {
		pen.cpx = p.pts[0];
		pen.cpy = p.pts[1];
		dropControl(pen);
		addPath(p, true);
	}
	resetPath(p);
	moveTo(p, pen.cpx, pen.cpy);
}

export function parsePath(p: Parser, attrs: Attr[]): void {
	let d: Str = { b: [], s: 0, e: 0 };
	let hasD = false;
	for (const attr of attrs) {
		if (attr.name.eq("d")) {
			d = attr.value;
			hasD = true;
		} else {
			parseAttribs(p, [attr]);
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
					pathCommand(p, pen, cmd, args, nargs);
					if (lowerCase(cmd) == "m".code) {
						cmd = cmd == "m".code ? "l".code : "L".code;
						rargs = argsPerElement(cmd);
						initPoint = true;
					}
					nargs = 0;
				}
			} else {
				cmd = text.ch(0);
				if (lowerCase(cmd) == "m".code) {
					if (p.npts > 0) {
						addPath(p, false);
					}
					resetPath(p);
					nargs = 0;
				} else if (!initPoint) {
					cmd = 0;
				}
				if (lowerCase(cmd) == "z".code) {
					closePath(p, pen);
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
			addPath(p, false);
		}
	}
	addShape(p);
}
