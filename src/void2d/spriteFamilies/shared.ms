import { Painter, Pt, fillBox, minDouble, strokeLine } from "../spriteDraw";
import { truncInt } from "../trueType/fontInfo";

export enum Align {
	Left,
	Right,
	Upper,
	Lower,
}

export enum Corner {
	TopLeft,
	TopRight,
	BottomLeft,
	BottomRight,
}

export function pt(x: float64, y: float64): Pt {
	return { x: x, y: y };
}

export function stopOnUndrawn(range: string, codepoint: int32): never {
	console.error(
		`void2d sprite: code point ${codepoint} is in the ${range} range but has no drawing`,
	);
	unreachable;
}

export function blockShade(
	p: Painter, horizontal: Align, vertical: Align,
	widthFraction: float64, heightFraction: float64, shade: uint8,
): void {
	const w: int32 = truncInt(Math.round((p.cellWidth as float64) * widthFraction));
	const h: int32 = truncInt(Math.round((p.cellHeight as float64) * heightFraction));
	const x: int32 = horizontal == Align.Right ? p.cellWidth - w : 0;
	const y: int32 = vertical == Align.Lower ? p.cellHeight - h : 0;
	fillBox(p, x, y, x + w, y + h, shade);
}

export function diagonalUpperRightToLowerLeft(p: Painter): void {
	const w: float64 = p.cellWidth as float64;
	const h: float64 = p.cellHeight as float64;
	const slopeX: float64 = minDouble(1.0, w / h);
	const slopeY: float64 = minDouble(1.0, h / w);
	const a: Pt = pt(w + 0.5 * slopeX, -0.5 * slopeY);
	const b: Pt = pt(-0.5 * slopeX, h + 0.5 * slopeY);
	strokeLine(p, a, b, p.boxThickness as float64);
}

export function diagonalUpperLeftToLowerRight(p: Painter): void {
	const w: float64 = p.cellWidth as float64;
	const h: float64 = p.cellHeight as float64;
	const slopeX: float64 = minDouble(1.0, w / h);
	const slopeY: float64 = minDouble(1.0, h / w);
	const a: Pt = pt(-0.5 * slopeX, -0.5 * slopeY);
	const b: Pt = pt(w + 0.5 * slopeX, h + 0.5 * slopeY);
	strokeLine(p, a, b, p.boxThickness as float64);
}
