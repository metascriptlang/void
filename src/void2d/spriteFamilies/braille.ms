import { Painter, fillBox } from "../spriteDraw";

// False when the cell cannot hold the eight dots with their margins.
export function drawBraille(codepoint: int32, p: Painter): boolean {
	const width: int32 = p.cellWidth;
	const height: int32 = p.cellHeight;
	const quarterWidth: int32 = width / 4;
	const eighthHeight: int32 = height / 8;
	let w: int32 = quarterWidth < eighthHeight ? quarterWidth : eighthHeight;
	let xSpacing: int32 = quarterWidth;
	let ySpacing: int32 = eighthHeight;
	let xMargin: int32 = xSpacing / 2;
	let yMargin: int32 = ySpacing / 2;
	let xLeft: int32 = width - 2 * xMargin - xSpacing - 2 * w;
	let yLeft: int32 = height - 2 * yMargin - 3 * ySpacing - 4 * w;
	if (xLeft >= 2 && yLeft >= 4 && w == 0) {
		w += 1;
		xLeft -= 2;
		yLeft -= 4;
	}
	if (xLeft >= 2 && xMargin == 0) {
		xMargin = 1;
		xLeft -= 2;
	}
	if (yLeft >= 2 && yMargin == 0) {
		yMargin = 1;
		yLeft -= 2;
	}
	if (xLeft >= 1) {
		xSpacing += 1;
		xLeft -= 1;
	}
	if (yLeft >= 3) {
		ySpacing += 1;
		yLeft -= 3;
	}
	if (xLeft >= 2) {
		xMargin += 1;
		xLeft -= 2;
	}
	if (yLeft >= 2) {
		yMargin += 1;
		yLeft -= 2;
	}
	if (xLeft >= 2 && yLeft >= 4) {
		w += 1;
		xLeft -= 2;
		yLeft -= 4;
	}
	if (!(xLeft <= 1 || yLeft <= 1) || 2 * xMargin + 2 * w + xSpacing > width ||
		2 * yMargin + 4 * w + 3 * ySpacing > height) {
		return false;
	}
	const x: int32[] = [xMargin, xMargin + w + xSpacing];
	const y0: int32 = yMargin;
	const y1: int32 = y0 + w + ySpacing;
	const y2: int32 = y1 + w + ySpacing;
	const y3: int32 = y2 + w + ySpacing;
	const y: int32[] = [y0, y1, y2, y3];
	const pattern: int32 = codepoint & 0xFF;
	const column: int32[] = [0, 0, 0, 1, 1, 1, 0, 1];
	const row: int32[] = [0, 1, 2, 0, 1, 2, 3, 3];
	for (let bit: int32 = 0; bit < 8; bit++) {
		if (((pattern >> bit) & 1) != 0) {
			const cx: int32 = x[column[bit]];
			const cy: int32 = y[row[bit]];
			fillBox(p, cx, cy, cx + w, cy + w, 255);
		}
	}
	return true;
}
