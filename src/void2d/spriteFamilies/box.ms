import {
	Painter,
	Pt,
	fillBox,
	minDouble,
	pathAdd,
	pathCubic,
	pathReset,
	strokePath,
	subSat,
} from "../spriteDraw";
import {
	Corner,
	pt,
	stopOnUndrawn,
	diagonalUpperRightToLowerLeft,
	diagonalUpperLeftToLowerRight,
} from "./shared";

enum Line { None, Light, Heavy, Double }

const BOX_LINES: uint8[] = [
	0, 1, 0, 1, 0, 2, 0, 2, 1, 0, 1, 0, 2, 0, 2, 0,
	0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
	0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
	0, 1, 1, 0, 0, 2, 1, 0, 0, 1, 2, 0, 0, 2, 2, 0,
	0, 0, 1, 1, 0, 0, 1, 2, 0, 0, 2, 1, 0, 0, 2, 2,
	1, 1, 0, 0, 1, 2, 0, 0, 2, 1, 0, 0, 2, 2, 0, 0,
	1, 0, 0, 1, 1, 0, 0, 2, 2, 0, 0, 1, 2, 0, 0, 2,
	1, 1, 1, 0, 1, 2, 1, 0, 2, 1, 1, 0, 1, 1, 2, 0,
	2, 1, 2, 0, 2, 2, 1, 0, 1, 2, 2, 0, 2, 2, 2, 0,
	1, 0, 1, 1, 1, 0, 1, 2, 2, 0, 1, 1, 1, 0, 2, 1,
	2, 0, 2, 1, 2, 0, 1, 2, 1, 0, 2, 2, 2, 0, 2, 2,
	0, 1, 1, 1, 0, 1, 1, 2, 0, 2, 1, 1, 0, 2, 1, 2,
	0, 1, 2, 1, 0, 1, 2, 2, 0, 2, 2, 1, 0, 2, 2, 2,
	1, 1, 0, 1, 1, 1, 0, 2, 1, 2, 0, 1, 1, 2, 0, 2,
	2, 1, 0, 1, 2, 1, 0, 2, 2, 2, 0, 1, 2, 2, 0, 2,
	1, 1, 1, 1, 1, 1, 1, 2, 1, 2, 1, 1, 1, 2, 1, 2,
	2, 1, 1, 1, 1, 1, 2, 1, 2, 1, 2, 1, 2, 1, 1, 2,
	2, 2, 1, 1, 1, 1, 2, 2, 1, 2, 2, 1, 2, 2, 1, 2,
	1, 2, 2, 2, 2, 1, 2, 2, 2, 2, 2, 1, 2, 2, 2, 2,
	0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
	0, 3, 0, 3, 3, 0, 3, 0, 0, 3, 1, 0, 0, 1, 3, 0,
	0, 3, 3, 0, 0, 0, 1, 3, 0, 0, 3, 1, 0, 0, 3, 3,
	1, 3, 0, 0, 3, 1, 0, 0, 3, 3, 0, 0, 1, 0, 0, 3,
	3, 0, 0, 1, 3, 0, 0, 3, 1, 3, 1, 0, 3, 1, 3, 0,
	3, 3, 3, 0, 1, 0, 1, 3, 3, 0, 3, 1, 3, 0, 3, 3,
	0, 3, 1, 3, 0, 1, 3, 1, 0, 3, 3, 3, 1, 3, 0, 3,
	3, 1, 0, 1, 3, 3, 0, 3, 1, 3, 1, 3, 3, 1, 3, 1,
	3, 3, 3, 3, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
	0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
	0, 0, 0, 1, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0,
	0, 0, 0, 2, 2, 0, 0, 0, 0, 2, 0, 0, 0, 0, 2, 0,
	0, 2, 0, 1, 1, 0, 2, 0, 0, 1, 0, 2, 2, 0, 1, 0,
];

function drawArc(p: Painter, corner: Corner): void {
	const w: float64 = p.cellWidth as float64;
	const h: float64 = p.cellHeight as float64;
	const t: float64 = p.boxThickness as float64;
	const centerX: float64 = (subSat(p.cellWidth, p.boxThickness) / 2) as float64 + t / 2.0;
	const centerY: float64 = (subSat(p.cellHeight, p.boxThickness) / 2) as float64 + t / 2.0;
	const r: float64 = minDouble(w, h) / 2.0;
	const s: float64 = 0.25;
	const signX: float64 = (corner == Corner.TopLeft || corner == Corner.BottomLeft) ? -1.0 : 1.0;
	const signY: float64 = (corner == Corner.TopLeft || corner == Corner.TopRight) ? -1.0 : 1.0;
	const startY: float64 = signY < 0.0 ? 0.0 : h;
	const endX: float64 = signX < 0.0 ? 0.0 : w;
	pathReset(p.flat);
	pathAdd(p.flat, centerX, startY);
	const p0: Pt = pt(centerX, centerY + signY * r);
	pathAdd(p.flat, p0.x, p0.y);
	const p1: Pt = pt(centerX, centerY + signY * s * r);
	const p2: Pt = pt(centerX + signX * s * r, centerY);
	const p3: Pt = pt(centerX + signX * r, centerY);
	pathCubic(p.flat, p0, p1, p2, p3);
	if ((endX - p3.x) * signX > 0.0) { pathAdd(p.flat, endX, centerY); }
	strokePath(p, p.flat, t, 255);
}

struct Rails {
	lightLow: int32;
	lightHigh: int32;
	heavyLow: int32;
	heavyHigh: int32;
	doubleLow: int32;
	doubleHigh: int32;
}

function railsAcross(size: int32, thickness: int32): Rails {
	const lightLow: int32 = subSat(size, thickness) / 2;
	const heavyLow: int32 = subSat(size, thickness * 2) / 2;
	return {
		lightLow,
		lightHigh: lightLow + thickness,
		heavyLow,
		heavyHigh: heavyLow + thickness * 2,
		doubleLow: subSat(lightLow, thickness),
		doubleHigh: lightLow + thickness * 2,
	};
}

function innerEnd(
	crossA: Line, crossB: Line, straight: boolean,
	heavy: int32, double: int32, light: int32, lightNear: int32,
): int32 {
	if (crossA == Line.Heavy || crossB == Line.Heavy) { return heavy; }
	if (crossA != crossB || straight) {
		return crossA == Line.Double || crossB == Line.Double ? double : light;
	}
	return crossA == Line.None ? light : lightNear;
}

function drawLines(p: Painter, up: Line, right: Line, down: Line, left: Line): void {
	const h: Rails = railsAcross(p.cellHeight, p.boxThickness);
	const v: Rails = railsAcross(p.cellWidth, p.boxThickness);
	const cw: int32 = p.cellWidth;
	const ch: int32 = p.cellHeight;
	const upright: boolean = up == down;
	const level: boolean = left == right;
	const upBottom: int32 =
		innerEnd(left, right, upright, h.heavyHigh, h.doubleHigh, h.lightHigh, h.lightLow);
	const downTop: int32 =
		innerEnd(left, right, upright, h.heavyLow, h.doubleLow, h.lightLow, h.lightHigh);
	const leftRight: int32 =
		innerEnd(up, down, level, v.heavyHigh, v.doubleHigh, v.lightHigh, v.lightLow);
	const rightLeft: int32 =
		innerEnd(up, down, level, v.heavyLow, v.doubleLow, v.lightLow, v.lightHigh);

	match (up) {
		Line.None => {},
		Line.Light => { fillBox(p, v.lightLow, 0, v.lightHigh, upBottom, 255); },
		Line.Heavy => { fillBox(p, v.heavyLow, 0, v.heavyHigh, upBottom, 255); },
		Line.Double => {
			const leftBottom: int32 = left == Line.Double ? h.lightLow : upBottom;
			const rightBottom: int32 = right == Line.Double ? h.lightLow : upBottom;
			fillBox(p, v.doubleLow, 0, v.lightLow, leftBottom, 255);
			fillBox(p, v.lightHigh, 0, v.doubleHigh, rightBottom, 255);
		},
	};
	match (right) {
		Line.None => {},
		Line.Light => { fillBox(p, rightLeft, h.lightLow, cw, h.lightHigh, 255); },
		Line.Heavy => { fillBox(p, rightLeft, h.heavyLow, cw, h.heavyHigh, 255); },
		Line.Double => {
			const topLeft: int32 = up == Line.Double ? v.lightHigh : rightLeft;
			const bottomLeft: int32 = down == Line.Double ? v.lightHigh : rightLeft;
			fillBox(p, topLeft, h.doubleLow, cw, h.lightLow, 255);
			fillBox(p, bottomLeft, h.lightHigh, cw, h.doubleHigh, 255);
		},
	};
	match (down) {
		Line.None => {},
		Line.Light => { fillBox(p, v.lightLow, downTop, v.lightHigh, ch, 255); },
		Line.Heavy => { fillBox(p, v.heavyLow, downTop, v.heavyHigh, ch, 255); },
		Line.Double => {
			const leftTop: int32 = left == Line.Double ? h.lightHigh : downTop;
			const rightTop: int32 = right == Line.Double ? h.lightHigh : downTop;
			fillBox(p, v.doubleLow, leftTop, v.lightLow, ch, 255);
			fillBox(p, v.lightHigh, rightTop, v.doubleHigh, ch, 255);
		},
	};
	match (left) {
		Line.None => {},
		Line.Light => { fillBox(p, 0, h.lightLow, leftRight, h.lightHigh, 255); },
		Line.Heavy => { fillBox(p, 0, h.heavyLow, leftRight, h.heavyHigh, 255); },
		Line.Double => {
			const topRight: int32 = up == Line.Double ? v.lightLow : leftRight;
			const bottomRight: int32 = down == Line.Double ? v.lightLow : leftRight;
			fillBox(p, 0, h.doubleLow, topRight, h.lightLow, 255);
			fillBox(p, 0, h.lightHigh, bottomRight, h.doubleHigh, 255);
		},
	};
}

function strokeAlong(
	p: Painter, vertical: boolean, thickness: int32, from: int32, to: int32,
): void {
	const low: int32 = subSat(vertical ? p.cellWidth : p.cellHeight, thickness) / 2;
	if (vertical) {
		fillBox(p, low, from, low + thickness, to, 255);
	} else {
		fillBox(p, from, low, to, low + thickness, 255);
	}
}

function drawDashes(
	p: Painter, vertical: boolean, count: int32, thickness: int32, desiredGap: int32,
): void {
	const length: int32 = vertical ? p.cellHeight : p.cellWidth;
	if (length < count * 2) {
		strokeAlong(p, vertical, p.boxThickness, 0, length);
		return;
	}
	const gap: int32 = Math.min(desiredGap, length / (2 * count));
	const dashed: int32 = length - count * gap;
	let extra: int32 = dashed % count;
	let from: int32 = vertical ? 0 : gap / 2;
	for (let i: int32 = 0; i < count; i++) {
		let to: int32 = from + dashed / count;
		if (extra > 0) {
			extra--;
			to++;
		}
		strokeAlong(p, vertical, thickness, from, to);
		from = to + gap;
	}
}

function drawDash(codepoint: int32, p: Painter): boolean {
	const light: int32 = p.boxThickness;
	const heavy: int32 = p.boxThickness * 2;
	const wide: int32 = light > 4 ? light : 4;
	match (codepoint) {
		0x2504 => { drawDashes(p, false, 3, light, wide); },
		0x2505 => { drawDashes(p, false, 3, heavy, wide); },
		0x2506 => { drawDashes(p, true, 3, light, wide); },
		0x2507 => { drawDashes(p, true, 3, heavy, wide); },
		0x2508 => { drawDashes(p, false, 4, light, wide); },
		0x2509 => { drawDashes(p, false, 4, heavy, wide); },
		0x250A => { drawDashes(p, true, 4, light, wide); },
		0x250B => { drawDashes(p, true, 4, heavy, wide); },
		0x254C => { drawDashes(p, false, 2, light, light); },
		0x254D => { drawDashes(p, false, 2, heavy, heavy); },
		0x254E => { drawDashes(p, true, 2, light, heavy); },
		0x254F => { drawDashes(p, true, 2, heavy, heavy); },
		_ => { return false; },
	}
	return true;
}

function drawCurved(codepoint: int32, p: Painter): boolean {
	match (codepoint) {
		0x256D => { drawArc(p, Corner.BottomRight); },
		0x256E => { drawArc(p, Corner.BottomLeft); },
		0x256F => { drawArc(p, Corner.TopLeft); },
		0x2570 => { drawArc(p, Corner.TopRight); },
		0x2571 => { diagonalUpperRightToLowerLeft(p); },
		0x2572 => { diagonalUpperLeftToLowerRight(p); },
		0x2573 => {
			diagonalUpperRightToLowerLeft(p);
			diagonalUpperLeftToLowerRight(p);
		},
		_ => { return false; },
	}
	return true;
}

export function drawBox(codepoint: int32, p: Painter): void {
	if (drawDash(codepoint, p) || drawCurved(codepoint, p)) { return; }
	const at: int32 = (codepoint - 0x2500) * 4;
	const up = BOX_LINES[at] as Line;
	const right = BOX_LINES[at + 1] as Line;
	const down = BOX_LINES[at + 2] as Line;
	const left = BOX_LINES[at + 3] as Line;
	if (up == Line.None && right == Line.None && down == Line.None && left == Line.None) {
		stopOnUndrawn("box", codepoint);
	}
	drawLines(p, up, right, down, left);
}
