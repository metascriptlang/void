import { Painter, Pt, fillTriangle, insetTriangleRing } from "../spriteDraw";
import { Corner, pt, stopOnUndrawn } from "./shared";

function cornerPoints(p: Painter, corner: Corner): Pt[] {
	const w: float64 = p.cellWidth as float64;
	const h: float64 = p.cellHeight as float64;
	return match (corner) {
		Corner.TopLeft => [pt(0.0, 0.0), pt(0.0, h), pt(w, 0.0)],
		Corner.TopRight => [pt(0.0, 0.0), pt(w, h), pt(w, 0.0)],
		Corner.BottomLeft => [pt(0.0, 0.0), pt(0.0, h), pt(w, h)],
		Corner.BottomRight => [pt(0.0, h), pt(w, h), pt(w, 0.0)],
	};
}

function cornerTriangle(p: Painter, corner: Corner): void {
	const t: Pt[] = cornerPoints(p, corner);
	fillTriangle(p, t[0], t[1], t[2]);
}

function cornerTriangleOutline(p: Painter, corner: Corner): void {
	const t: Pt[] = cornerPoints(p, corner);
	insetTriangleRing(p, t[0], t[1], t[2], p.boxThickness as float64);
}

export function drawGeometric(codepoint: int32, p: Painter): void {
	match (codepoint) {
		0x25E2 => { cornerTriangle(p, Corner.BottomRight); },
		0x25E3 => { cornerTriangle(p, Corner.BottomLeft); },
		0x25E4 => { cornerTriangle(p, Corner.TopLeft); },
		0x25E5 => { cornerTriangle(p, Corner.TopRight); },
		0x25F8 => { cornerTriangleOutline(p, Corner.TopLeft); },
		0x25F9 => { cornerTriangleOutline(p, Corner.TopRight); },
		0x25FA => { cornerTriangleOutline(p, Corner.BottomLeft); },
		0x25FF => { cornerTriangleOutline(p, Corner.BottomRight); },
		_ => { stopOnUndrawn("geometric", codepoint); },
	}
}
