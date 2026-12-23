import { Painter, fillBox, fillFractions } from "../spriteDraw";
import { truncInt } from "../trueType/fontInfo";
import { Align, stopOnUndrawn, blockShade } from "./shared";

function quadrants(
	p: Painter, topLeft: boolean, topRight: boolean, bottomLeft: boolean, bottomRight: boolean,
): void {
	if (topLeft) { fillFractions(p, 0.0, 0.5, 0.0, 0.5); }
	if (topRight) { fillFractions(p, 0.5, 1.0, 0.0, 0.5); }
	if (bottomLeft) { fillFractions(p, 0.0, 0.5, 0.5, 1.0); }
	if (bottomRight) { fillFractions(p, 0.5, 1.0, 0.5, 1.0); }
}

export function drawBlock(codepoint: int32, p: Painter): void {
	const eighth: float64 = 0.125;
	const quarter: float64 = 0.25;
	const threeEighths: float64 = 0.375;
	const half: float64 = 0.5;
	const fiveEighths: float64 = 0.625;
	const threeQuarters: float64 = 0.75;
	const sevenEighths: float64 = 0.875;
	const cw: int32 = p.cellWidth;
	const ch: int32 = p.cellHeight;
	match (codepoint) {
		0x2580 => { blockShade(p, Align.Left, Align.Upper, 1.0, half, 255); },
		0x2581 => { blockShade(p, Align.Left, Align.Lower, 1.0, eighth, 255); },
		0x2582 => { blockShade(p, Align.Left, Align.Lower, 1.0, quarter, 255); },
		0x2583 => { blockShade(p, Align.Left, Align.Lower, 1.0, threeEighths, 255); },
		0x2584 => { blockShade(p, Align.Left, Align.Lower, 1.0, half, 255); },
		0x2585 => { blockShade(p, Align.Left, Align.Lower, 1.0, fiveEighths, 255); },
		0x2586 => { blockShade(p, Align.Left, Align.Lower, 1.0, threeQuarters, 255); },
		0x2587 => { blockShade(p, Align.Left, Align.Lower, 1.0, sevenEighths, 255); },
		0x2588 => { fillBox(p, 0, 0, cw, ch, 255); },
		0x2589 => { blockShade(p, Align.Left, Align.Upper, sevenEighths, 1.0, 255); },
		0x258A => { blockShade(p, Align.Left, Align.Upper, threeQuarters, 1.0, 255); },
		0x258B => { blockShade(p, Align.Left, Align.Upper, fiveEighths, 1.0, 255); },
		0x258C => { blockShade(p, Align.Left, Align.Upper, half, 1.0, 255); },
		0x258D => { blockShade(p, Align.Left, Align.Upper, threeEighths, 1.0, 255); },
		0x258E => { blockShade(p, Align.Left, Align.Upper, quarter, 1.0, 255); },
		0x258F => { blockShade(p, Align.Left, Align.Upper, eighth, 1.0, 255); },
		0x2590 => { blockShade(p, Align.Right, Align.Upper, half, 1.0, 255); },
		0x2591 => { fillBox(p, 0, 0, cw, ch, 0x40); },
		0x2592 => { fillBox(p, 0, 0, cw, ch, 0x80); },
		0x2593 => { fillBox(p, 0, 0, cw, ch, 0xC0); },
		0x2594 => { blockShade(p, Align.Left, Align.Upper, 1.0, eighth, 255); },
		0x2595 => { blockShade(p, Align.Right, Align.Upper, eighth, 1.0, 255); },
		0x2596 => { quadrants(p, false, false, true, false); },
		0x2597 => { quadrants(p, false, false, false, true); },
		0x2598 => { quadrants(p, true, false, false, false); },
		0x2599 => { quadrants(p, true, false, true, true); },
		0x259A => { quadrants(p, true, false, false, true); },
		0x259B => { quadrants(p, true, true, true, false); },
		0x259C => { quadrants(p, true, true, false, true); },
		0x259D => { quadrants(p, false, true, false, false); },
		0x259E => { quadrants(p, false, true, true, false); },
		0x259F => { quadrants(p, false, true, true, true); },
		_ => { stopOnUndrawn("block", codepoint); },
	}
}

function scaledBy(size: int32, numerator: int32, denominator: int32): int32 {
	return (((size as int64) * (numerator as int64)) / (denominator as int64)) as int32;
}

function checkerboard(p: Painter, parity: int32): void {
	const xSize: int32 = 4;
	const ySize: int32 = truncInt(
		Math.round(4.0 * ((p.cellHeight as float64) / (p.cellWidth as float64))),
	);
	for (let x: int32 = 0; x < xSize; x++) {
		const x0: int32 = scaledBy(p.cellWidth, x, xSize);
		const x1: int32 = scaledBy(p.cellWidth, x + 1, xSize);
		for (let y: int32 = 0; y < ySize; y++) {
			const y0: int32 = scaledBy(p.cellHeight, y, ySize);
			const y1: int32 = scaledBy(p.cellHeight, y + 1, ySize);
			if ((x + y) % 2 == parity) { fillBox(p, x0, y0, x1, y1, 255); }
		}
	}
}

export function drawLegacyBlock(codepoint: int32, p: Painter): void {
	const eighth: float64 = 0.125;
	const quarter: float64 = 0.25;
	const threeEighths: float64 = 0.375;
	const half: float64 = 0.5;
	const fiveEighths: float64 = 0.625;
	const threeQuarters: float64 = 0.75;
	const sevenEighths: float64 = 0.875;
	const cw: int32 = p.cellWidth;
	const ch: int32 = p.cellHeight;
	if (codepoint >= 0x1FB70 && codepoint <= 0x1FB75) {
		const n: float64 = (codepoint + 1 - 0x1FB70) as float64;
		fillFractions(p, n / 8.0, (n + 1.0) / 8.0, 0.0, 1.0);
		return;
	}
	if (codepoint >= 0x1FB76 && codepoint <= 0x1FB7B) {
		const n: float64 = (codepoint + 1 - 0x1FB76) as float64;
		fillFractions(p, 0.0, 1.0, n / 8.0, (n + 1.0) / 8.0);
		return;
	}
	match (codepoint) {
		0x1FB7C => {
			blockShade(p, Align.Left, Align.Upper, eighth, 1.0, 255);
			blockShade(p, Align.Left, Align.Lower, 1.0, eighth, 255);
		},
		0x1FB7D => {
			blockShade(p, Align.Left, Align.Upper, eighth, 1.0, 255);
			blockShade(p, Align.Left, Align.Upper, 1.0, eighth, 255);
		},
		0x1FB7E => {
			blockShade(p, Align.Right, Align.Upper, eighth, 1.0, 255);
			blockShade(p, Align.Left, Align.Upper, 1.0, eighth, 255);
		},
		0x1FB7F => {
			blockShade(p, Align.Right, Align.Upper, eighth, 1.0, 255);
			blockShade(p, Align.Left, Align.Lower, 1.0, eighth, 255);
		},
		0x1FB80 => {
			blockShade(p, Align.Left, Align.Upper, 1.0, eighth, 255);
			blockShade(p, Align.Left, Align.Lower, 1.0, eighth, 255);
		},
		0x1FB81 => {
			fillFractions(p, 0.0, 1.0, 0.0, eighth);
			fillFractions(p, 0.0, 1.0, 2.0 / 8.0, 3.0 / 8.0);
			fillFractions(p, 0.0, 1.0, 4.0 / 8.0, 5.0 / 8.0);
			fillFractions(p, 0.0, 1.0, 7.0 / 8.0, 1.0);
		},
		0x1FB82 => { blockShade(p, Align.Left, Align.Upper, 1.0, quarter, 255); },
		0x1FB83 => { blockShade(p, Align.Left, Align.Upper, 1.0, threeEighths, 255); },
		0x1FB84 => { blockShade(p, Align.Left, Align.Upper, 1.0, fiveEighths, 255); },
		0x1FB85 => { blockShade(p, Align.Left, Align.Upper, 1.0, threeQuarters, 255); },
		0x1FB86 => { blockShade(p, Align.Left, Align.Upper, 1.0, sevenEighths, 255); },
		0x1FB87 => { blockShade(p, Align.Right, Align.Upper, quarter, 1.0, 255); },
		0x1FB88 => { blockShade(p, Align.Right, Align.Upper, threeEighths, 1.0, 255); },
		0x1FB89 => { blockShade(p, Align.Right, Align.Upper, fiveEighths, 1.0, 255); },
		0x1FB8A => { blockShade(p, Align.Right, Align.Upper, threeQuarters, 1.0, 255); },
		0x1FB8B => { blockShade(p, Align.Right, Align.Upper, sevenEighths, 1.0, 255); },
		0x1FB8C => { blockShade(p, Align.Left, Align.Upper, half, 1.0, 0x80); },
		0x1FB8D => { blockShade(p, Align.Right, Align.Upper, half, 1.0, 0x80); },
		0x1FB8E => { blockShade(p, Align.Left, Align.Upper, 1.0, half, 0x80); },
		0x1FB8F => { blockShade(p, Align.Left, Align.Lower, 1.0, half, 0x80); },
		0x1FB90 => { fillBox(p, 0, 0, cw, ch, 0x80); },
		0x1FB91 => {
			fillBox(p, 0, 0, cw, ch, 0x80);
			blockShade(p, Align.Left, Align.Upper, 1.0, half, 255);
		},
		0x1FB92 => {
			fillBox(p, 0, 0, cw, ch, 0x80);
			blockShade(p, Align.Left, Align.Lower, 1.0, half, 255);
		},
		0x1FB94 => {
			fillBox(p, 0, 0, cw, ch, 0x80);
			blockShade(p, Align.Right, Align.Upper, half, 1.0, 255);
		},
		0x1FB95 => { checkerboard(p, 0); },
		0x1FB96 => { checkerboard(p, 1); },
		0x1FB97 => {
			fillBox(p, 0, ch / 4, cw, 2 * ch / 4, 255);
			fillBox(p, 0, 3 * ch / 4, cw, ch, 255);
		},
		_ => { stopOnUndrawn("legacy block", codepoint); },
	}
}
