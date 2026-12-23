import { atofFloat, ch, eq } from "../text";
import { NSVG_KAPPA90, absf } from "../xform";
import { Attr, Parser } from "./state";
import { actualLength, parseCoordinate } from "./coordinate";
import {
	resetPath,
	moveTo,
	lineTo,
	cubicBezTo,
	addShape,
	addPath,
} from "./outline";
import { parseAttr } from "./attribute";
import { Item, nextPathItem, itemStr } from "./token";

export function parseRect(p: Parser, attrs: Attr[]): void {
	let x: float32 = 0.0;
	let y: float32 = 0.0;
	let w: float32 = 0.0;
	let h: float32 = 0.0;
	let rx: float32 = -1.0;
	let ry: float32 = -1.0;
	for (let i: int32 = 0; i < (attrs.length as int32); i++) {
		const name = attrs[i].name;
		const value = attrs[i].value;
		if (!parseAttr(p, name, value)) {
			if (name.eq("x")) {
				x = parseCoordinate(p, value, p.viewMinx, p.viewWidth);
			}
			if (name.eq("y")) {
				y = parseCoordinate(p, value, p.viewMiny, p.viewHeight);
			}
			if (name.eq("width")) {
				w = parseCoordinate(p, value, 0.0, p.viewWidth);
			}
			if (name.eq("height")) {
				h = parseCoordinate(p, value, 0.0, p.viewHeight);
			}
			if (name.eq("rx")) {
				rx = absf(parseCoordinate(p, value, 0.0, p.viewWidth));
			}
			if (name.eq("ry")) {
				ry = absf(parseCoordinate(p, value, 0.0, p.viewHeight));
			}
		}
	}

	if (rx < 0.0 && ry > 0.0) {
		rx = ry;
	}
	if (ry < 0.0 && rx > 0.0) {
		ry = rx;
	}
	if (rx < 0.0) {
		rx = 0.0;
	}
	if (ry < 0.0) {
		ry = 0.0;
	}
	if (rx > w / 2.0) {
		rx = w / 2.0;
	}
	if (ry > h / 2.0) {
		ry = h / 2.0;
	}

	if (w != 0.0 && h != 0.0) {
		resetPath(p);
		if (rx < 0.00001 || ry < 0.0001) {
			moveTo(p, x, y);
			lineTo(p, x + w, y);
			lineTo(p, x + w, y + h);
			lineTo(p, x, y + h);
		} else {
			const kx: float32 = rx * (1 - NSVG_KAPPA90);
			const ky: float32 = ry * (1 - NSVG_KAPPA90);
			moveTo(p, x + rx, y);
			lineTo(p, x + w - rx, y);
			cubicBezTo(p, x + w - kx, y, x + w, y + ky, x + w, y + ry);
			lineTo(p, x + w, y + h - ry);
			cubicBezTo(p, x + w, y + h - ky, x + w - kx, y + h, x + w - rx, y + h);
			lineTo(p, x + rx, y + h);
			cubicBezTo(p, x + kx, y + h, x, y + h - ky, x, y + h - ry);
			lineTo(p, x, y + ry);
			cubicBezTo(p, x, y + ky, x + kx, y, x + rx, y);
		}
		addPath(p, true);
		addShape(p);
	}
}

function addEllipse(
	p: Parser,
	cx: float32,
	cy: float32,
	rx: float32,
	ry: float32,
): void {
	resetPath(p);
	moveTo(p, cx + rx, cy);
	cubicBezTo(
		p,
		cx + rx,
		cy + ry * NSVG_KAPPA90,
		cx + rx * NSVG_KAPPA90,
		cy + ry,
		cx,
		cy + ry,
	);
	cubicBezTo(
		p,
		cx - rx * NSVG_KAPPA90,
		cy + ry,
		cx - rx,
		cy + ry * NSVG_KAPPA90,
		cx - rx,
		cy,
	);
	cubicBezTo(
		p,
		cx - rx,
		cy - ry * NSVG_KAPPA90,
		cx - rx * NSVG_KAPPA90,
		cy - ry,
		cx,
		cy - ry,
	);
	cubicBezTo(
		p,
		cx + rx * NSVG_KAPPA90,
		cy - ry,
		cx + rx,
		cy - ry * NSVG_KAPPA90,
		cx + rx,
		cy,
	);
	addPath(p, true);
	addShape(p);
}

export function parseCircle(p: Parser, attrs: Attr[]): void {
	let cx: float32 = 0.0;
	let cy: float32 = 0.0;
	let r: float32 = 0.0;
	for (let i: int32 = 0; i < (attrs.length as int32); i++) {
		const name = attrs[i].name;
		const value = attrs[i].value;
		if (!parseAttr(p, name, value)) {
			if (name.eq("cx")) {
				cx = parseCoordinate(p, value, p.viewMinx, p.viewWidth);
			}
			if (name.eq("cy")) {
				cy = parseCoordinate(p, value, p.viewMiny, p.viewHeight);
			}
			if (name.eq("r")) {
				r = absf(parseCoordinate(p, value, 0.0, actualLength(p)));
			}
		}
	}
	if (r > 0.0) {
		addEllipse(p, cx, cy, r, r);
	}
}

export function parseEllipse(p: Parser, attrs: Attr[]): void {
	let cx: float32 = 0.0;
	let cy: float32 = 0.0;
	let rx: float32 = 0.0;
	let ry: float32 = 0.0;
	for (let i: int32 = 0; i < (attrs.length as int32); i++) {
		const name = attrs[i].name;
		const value = attrs[i].value;
		if (!parseAttr(p, name, value)) {
			if (name.eq("cx")) {
				cx = parseCoordinate(p, value, p.viewMinx, p.viewWidth);
			}
			if (name.eq("cy")) {
				cy = parseCoordinate(p, value, p.viewMiny, p.viewHeight);
			}
			if (name.eq("rx")) {
				rx = absf(parseCoordinate(p, value, 0.0, p.viewWidth));
			}
			if (name.eq("ry")) {
				ry = absf(parseCoordinate(p, value, 0.0, p.viewHeight));
			}
		}
	}
	if (rx > 0.0 && ry > 0.0) {
		addEllipse(p, cx, cy, rx, ry);
	}
}

export function parseLine(p: Parser, attrs: Attr[]): void {
	let x1: float32 = 0.0;
	let y1: float32 = 0.0;
	let x2: float32 = 0.0;
	let y2: float32 = 0.0;
	for (let i: int32 = 0; i < (attrs.length as int32); i++) {
		const name = attrs[i].name;
		const value = attrs[i].value;
		if (!parseAttr(p, name, value)) {
			if (name.eq("x1")) {
				x1 = parseCoordinate(p, value, p.viewMinx, p.viewWidth);
			}
			if (name.eq("y1")) {
				y1 = parseCoordinate(p, value, p.viewMiny, p.viewHeight);
			}
			if (name.eq("x2")) {
				x2 = parseCoordinate(p, value, p.viewMinx, p.viewWidth);
			}
			if (name.eq("y2")) {
				y2 = parseCoordinate(p, value, p.viewMiny, p.viewHeight);
			}
		}
	}
	resetPath(p);
	moveTo(p, x1, y1);
	lineTo(p, x2, y2);
	addPath(p, false);
	addShape(p);
}

export function parsePoly(p: Parser, attrs: Attr[], closeFlag: boolean): void {
	const args: float32[] = [0, 0];
	let npts: int32 = 0;
	const item = new Item();
	resetPath(p);
	for (let i: int32 = 0; i < (attrs.length as int32); i++) {
		const name = attrs[i].name;
		const value = attrs[i].value;
		if (!parseAttr(p, name, value)) {
			if (name.eq("points")) {
				let s: int32 = 0;
				let nargs: int32 = 0;
				while (value.ch(s) != 0) {
					s = nextPathItem(value, s, item);
					args[nargs] = itemStr(value, item).atofFloat();
					nargs += 1;
					if (nargs >= 2) {
						if (npts == 0) {
							moveTo(p, args[0], args[1]);
						} else {
							lineTo(p, args[0], args[1]);
						}
						nargs = 0;
						npts += 1;
					}
				}
			}
		}
	}
	addPath(p, closeFlag);
	addShape(p);
}
