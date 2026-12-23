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

const LINE_NONE: int32 = 0;
const LINE_LIGHT: int32 = 1;
const LINE_HEAVY: int32 = 2;
const LINE_DOUBLE: int32 = 3;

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

function drawLines(p: Painter, up: int32, right: int32, down: int32, left: int32): void {
	const lightPx: int32 = p.boxThickness;
	const heavyPx: int32 = p.boxThickness * 2;
	const hLightTop: int32 = subSat(p.cellHeight, lightPx) / 2;
	const hLightBottom: int32 = hLightTop + lightPx;
	const hHeavyTop: int32 = subSat(p.cellHeight, heavyPx) / 2;
	const hHeavyBottom: int32 = hHeavyTop + heavyPx;
	const hDoubleTop: int32 = subSat(hLightTop, lightPx);
	const hDoubleBottom: int32 = hLightBottom + lightPx;
	const vLightLeft: int32 = subSat(p.cellWidth, lightPx) / 2;
	const vLightRight: int32 = vLightLeft + lightPx;
	const vHeavyLeft: int32 = subSat(p.cellWidth, heavyPx) / 2;
	const vHeavyRight: int32 = vHeavyLeft + heavyPx;
	const vDoubleLeft: int32 = subSat(vLightLeft, lightPx);
	const vDoubleRight: int32 = vLightRight + lightPx;
	const cw: int32 = p.cellWidth;
	const ch: int32 = p.cellHeight;

	let upBottom: int32;
	if (left == LINE_HEAVY || right == LINE_HEAVY) {
		upBottom = hHeavyBottom;
	} else if (left != right || down == up) {
		upBottom = (left == LINE_DOUBLE || right == LINE_DOUBLE) ? hDoubleBottom : hLightBottom;
	} else if (left == LINE_NONE && right == LINE_NONE) {
		upBottom = hLightBottom;
	} else {
		upBottom = hLightTop;
	}

	let downTop: int32;
	if (left == LINE_HEAVY || right == LINE_HEAVY) {
		downTop = hHeavyTop;
	} else if (left != right || up == down) {
		downTop = (left == LINE_DOUBLE || right == LINE_DOUBLE) ? hDoubleTop : hLightTop;
	} else if (left == LINE_NONE && right == LINE_NONE) {
		downTop = hLightTop;
	} else {
		downTop = hLightBottom;
	}

	let leftRight: int32;
	if (up == LINE_HEAVY || down == LINE_HEAVY) {
		leftRight = vHeavyRight;
	} else if (up != down || left == right) {
		leftRight = (up == LINE_DOUBLE || down == LINE_DOUBLE) ? vDoubleRight : vLightRight;
	} else if (up == LINE_NONE && down == LINE_NONE) {
		leftRight = vLightRight;
	} else {
		leftRight = vLightLeft;
	}

	let rightLeft: int32;
	if (up == LINE_HEAVY || down == LINE_HEAVY) {
		rightLeft = vHeavyLeft;
	} else if (up != down || right == left) {
		rightLeft = (up == LINE_DOUBLE || down == LINE_DOUBLE) ? vDoubleLeft : vLightLeft;
	} else if (up == LINE_NONE && down == LINE_NONE) {
		rightLeft = vLightLeft;
	} else {
		rightLeft = vLightRight;
	}

	if (up == LINE_LIGHT) {
		fillBox(p, vLightLeft, 0, vLightRight, upBottom, 255);
	} else if (up == LINE_HEAVY) {
		fillBox(p, vHeavyLeft, 0, vHeavyRight, upBottom, 255);
	} else if (up == LINE_DOUBLE) {
		const leftBottom: int32 = left == LINE_DOUBLE ? hLightTop : upBottom;
		const rightBottom: int32 = right == LINE_DOUBLE ? hLightTop : upBottom;
		fillBox(p, vDoubleLeft, 0, vLightLeft, leftBottom, 255);
		fillBox(p, vLightRight, 0, vDoubleRight, rightBottom, 255);
	}

	if (right == LINE_LIGHT) {
		fillBox(p, rightLeft, hLightTop, cw, hLightBottom, 255);
	} else if (right == LINE_HEAVY) {
		fillBox(p, rightLeft, hHeavyTop, cw, hHeavyBottom, 255);
	} else if (right == LINE_DOUBLE) {
		const topLeft: int32 = up == LINE_DOUBLE ? vLightRight : rightLeft;
		const bottomLeft: int32 = down == LINE_DOUBLE ? vLightRight : rightLeft;
		fillBox(p, topLeft, hDoubleTop, cw, hLightTop, 255);
		fillBox(p, bottomLeft, hLightBottom, cw, hDoubleBottom, 255);
	}

	if (down == LINE_LIGHT) {
		fillBox(p, vLightLeft, downTop, vLightRight, ch, 255);
	} else if (down == LINE_HEAVY) {
		fillBox(p, vHeavyLeft, downTop, vHeavyRight, ch, 255);
	} else if (down == LINE_DOUBLE) {
		const leftTop: int32 = left == LINE_DOUBLE ? hLightBottom : downTop;
		const rightTop: int32 = right == LINE_DOUBLE ? hLightBottom : downTop;
		fillBox(p, vDoubleLeft, leftTop, vLightLeft, ch, 255);
		fillBox(p, vLightRight, rightTop, vDoubleRight, ch, 255);
	}

	if (left == LINE_LIGHT) {
		fillBox(p, 0, hLightTop, leftRight, hLightBottom, 255);
	} else if (left == LINE_HEAVY) {
		fillBox(p, 0, hHeavyTop, leftRight, hHeavyBottom, 255);
	} else if (left == LINE_DOUBLE) {
		const topRight: int32 = up == LINE_DOUBLE ? vLightLeft : leftRight;
		const bottomRight: int32 = down == LINE_DOUBLE ? vLightLeft : leftRight;
		fillBox(p, 0, hDoubleTop, topRight, hLightTop, 255);
		fillBox(p, 0, hLightBottom, bottomRight, hDoubleBottom, 255);
	}
}

function drawDashHorizontal(p: Painter, count: int32, thickPx: int32, desiredGap: int32): void {
	const gapCount: int32 = count;
	if (p.cellWidth < count + gapCount) {
		const y: int32 = subSat(p.cellHeight, p.boxThickness) / 2;
		fillBox(p, 0, y, p.cellWidth, y + p.boxThickness, 255);
		return;
	}
	const cap: int32 = p.cellWidth / (2 * count);
	const gapWidth: int32 = desiredGap < cap ? desiredGap : cap;
	const totalDash: int32 = p.cellWidth - gapCount * gapWidth;
	const dashWidth: int32 = totalDash / count;
	let extra: int32 = totalDash % count;
	const y: int32 = subSat(p.cellHeight, thickPx) / 2;
	let x: int32 = gapWidth / 2;
	for (let i: int32 = 0; i < count; i++) {
		let x1: int32 = x + dashWidth;
		if (extra > 0) {
			extra--;
			x1++;
		}
		fillBox(p, x, y, x1, y + thickPx, 255);
		x = x1 + gapWidth;
	}
}

function drawDashVertical(p: Painter, count: int32, thickPx: int32, desiredGap: int32): void {
	const gapCount: int32 = count;
	if (p.cellHeight < count + gapCount) {
		const x: int32 = subSat(p.cellWidth, p.boxThickness) / 2;
		fillBox(p, x, 0, x + p.boxThickness, p.cellHeight, 255);
		return;
	}
	const cap: int32 = p.cellHeight / (2 * count);
	const gapHeight: int32 = desiredGap < cap ? desiredGap : cap;
	const totalDash: int32 = p.cellHeight - gapCount * gapHeight;
	const dashHeight: int32 = totalDash / count;
	let extra: int32 = totalDash % count;
	const x: int32 = subSat(p.cellWidth, thickPx) / 2;
	let y: int32 = 0;
	for (let i: int32 = 0; i < count; i++) {
		let y1: int32 = y + dashHeight;
		if (extra > 0) {
			extra--;
			y1++;
		}
		fillBox(p, x, y, x + thickPx, y1, 255);
		y = y1 + gapHeight;
	}
}

function drawDash(codepoint: int32, p: Painter): boolean {
	const light: int32 = p.boxThickness;
	const heavy: int32 = p.boxThickness * 2;
	const wide: int32 = light > 4 ? light : 4;
	match (codepoint) {
		0x2504 => { drawDashHorizontal(p, 3, light, wide); },
		0x2505 => { drawDashHorizontal(p, 3, heavy, wide); },
		0x2506 => { drawDashVertical(p, 3, light, wide); },
		0x2507 => { drawDashVertical(p, 3, heavy, wide); },
		0x2508 => { drawDashHorizontal(p, 4, light, wide); },
		0x2509 => { drawDashHorizontal(p, 4, heavy, wide); },
		0x250A => { drawDashVertical(p, 4, light, wide); },
		0x250B => { drawDashVertical(p, 4, heavy, wide); },
		0x254C => { drawDashHorizontal(p, 2, light, light); },
		0x254D => { drawDashHorizontal(p, 2, heavy, heavy); },
		0x254E => { drawDashVertical(p, 2, light, heavy); },
		0x254F => { drawDashVertical(p, 2, heavy, heavy); },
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
	const up: int32 = BOX_LINES[at] as int32;
	const right: int32 = BOX_LINES[at + 1] as int32;
	const down: int32 = BOX_LINES[at + 2] as int32;
	const left: int32 = BOX_LINES[at + 3] as int32;
	if (up == 0 && right == 0 && down == 0 && left == 0) { stopOnUndrawn("box", codepoint); }
	drawLines(p, up, right, down, left);
}
