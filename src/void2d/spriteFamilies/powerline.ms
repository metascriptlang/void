import {
	Painter,
	Pt,
	fillPolygon,
	fillTriangle,
	flipHorizontal,
	minDouble,
	offsetSide,
	pathAdd,
	pathCubic,
	pathReset,
	strokePath,
} from "../spriteDraw";
import {
	pt,
	stopOnUndrawn,
	diagonalUpperRightToLowerLeft,
	diagonalUpperLeftToLowerRight,
} from "./shared";

function powerlineRound(p: Painter, stroked: boolean): void {
	const w: float64 = p.cellWidth as float64;
	const h: float64 = p.cellHeight as float64;
	const k: float64 = (1.4142135623730951 - 1.0) * 4.0 / 3.0;
	const r: float64 = minDouble(w, h / 2.0);
	pathReset(p.flat);
	pathAdd(p.flat, 0.0, 0.0);
	if (stroked) { pathAdd(p.flat, 1.0, 0.0); }
	const a0: Pt = pt(stroked ? 1.0 : 0.0, 0.0);
	pathCubic(p.flat, a0, pt(r * k, 0.0), pt(r, r - r * k), pt(r, r));
	pathAdd(p.flat, r, h - r);
	const b0: Pt = pt(r, h - r);
	const b3: Pt = pt(stroked ? 1.0 : 0.0, h);
	pathCubic(p.flat, b0, pt(r, h - r + r * k), pt(r * k, h), b3);
	if (stroked) { pathAdd(p.flat, 0.0, h); }
	if (!stroked) {
		fillPolygon(p, p.flat.xy, p.flat.n, 255);
		return;
	}
	const t: float64 = p.boxThickness as float64;
	offsetSide(p.flat, t / 2.0, p.inset);
	strokePath(p, p.inset, t, 255);
}

function powerlineChevron(p: Painter): void {
	const w: float64 = p.cellWidth as float64;
	const h: float64 = p.cellHeight as float64;
	pathReset(p.flat);
	pathAdd(p.flat, 0.0, 0.0);
	pathAdd(p.flat, w, h / 2.0);
	pathAdd(p.flat, 0.0, h);
	strokePath(p, p.flat, p.boxThickness as float64, 255);
}

function powerlineDouble(p: Painter): void {
	const w: float64 = p.cellWidth as float64;
	const h: float64 = p.cellHeight as float64;
	const t: float64 = p.boxThickness as float64;
	const top: float64[] = [
		0.0, 0.0, w, 0.0, w / 2.0, h / 2.0 - t / 2.0, 0.0, h / 2.0 - t / 2.0,
	];
	const bottom: float64[] = [
		0.0, h, w, h, w / 2.0, h / 2.0 + t / 2.0, 0.0, h / 2.0 + t / 2.0,
	];
	fillPolygon(p, top, 4, 255);
	fillPolygon(p, bottom, 4, 255);
}

export function drawPowerline(codepoint: int32, p: Painter): void {
	const w: float64 = p.cellWidth as float64;
	const h: float64 = p.cellHeight as float64;
	match (codepoint) {
		0xE0B0 => { fillTriangle(p, pt(0.0, 0.0), pt(w, h / 2.0), pt(0.0, h)); },
		0xE0B1 => { powerlineChevron(p); },
		0xE0B2 => { fillTriangle(p, pt(w, 0.0), pt(0.0, h / 2.0), pt(w, h)); },
		0xE0B3 => {
			powerlineChevron(p);
			flipHorizontal(p);
		},
		0xE0B4 => { powerlineRound(p, false); },
		0xE0B5 => { powerlineRound(p, true); },
		0xE0B6 => {
			powerlineRound(p, false);
			flipHorizontal(p);
		},
		0xE0B7 => {
			powerlineRound(p, true);
			flipHorizontal(p);
		},
		0xE0B8 => { fillTriangle(p, pt(0.0, 0.0), pt(w, h), pt(0.0, h)); },
		0xE0B9 => { diagonalUpperLeftToLowerRight(p); },
		0xE0BA => { fillTriangle(p, pt(w, 0.0), pt(w, h), pt(0.0, h)); },
		0xE0BB => { diagonalUpperRightToLowerLeft(p); },
		0xE0BC => { fillTriangle(p, pt(0.0, 0.0), pt(w, 0.0), pt(0.0, h)); },
		0xE0BD => { diagonalUpperRightToLowerLeft(p); },
		0xE0BE => { fillTriangle(p, pt(0.0, 0.0), pt(w, 0.0), pt(w, h)); },
		0xE0BF => { diagonalUpperLeftToLowerRight(p); },
		0xE0D2 => { powerlineDouble(p); },
		0xE0D4 => {
			powerlineDouble(p);
			flipHorizontal(p);
		},
		_ => { stopOnUndrawn("powerline", codepoint); },
	}
}
