import { clearReason } from "./reason";
import { COLOUR_ABSENT, COLOUR_PRESENT, KIND_SBIX, Strike, Bitmap, ColourFace } from "./face";
import { findCbdt } from "./cbdt";
import { findSbix } from "./sbix";

function findBitmap(
	face: ColourFace,
	bytes: uint8[],
	strike: Strike,
	glyph: int32,
	out: Bitmap,
): int32 {
	clearReason();
	if (strike.kind == KIND_SBIX) {
		return findSbix(face, bytes, strike, glyph, 0, out);
	}
	return findCbdt(face, bytes, strike, glyph, out);
}

class Choice {
	status: int32 = COLOUR_ABSENT;
	bitmap: Bitmap = new Bitmap();
}

// The smallest strike whose ppem reaches sizePx, else the largest strike that has the glyph.
export function chooseStrike(
	face: ColourFace,
	bytes: uint8[],
	glyph: int32,
	sizePx: float32,
): Choice {
	const choice = new Choice();
	let hasBest = false;
	let bestPpem: int32 = 0;
	let refusal = COLOUR_ABSENT;
	for (let i: int32 = 0; i < face.strikes.length; i++) {
		const strike = face.strikes[i];
		const found = new Bitmap();
		const code = findBitmap(face, bytes, strike, glyph, found);
		if (code == COLOUR_PRESENT) {
			const bigger = (strike.ppemY as float32) >= sizePx;
			const bestBigger = hasBest && (bestPpem as float32) >= sizePx;
			const better =
				!hasBest ||
				(bigger && (!bestBigger || strike.ppemY < bestPpem)) ||
				(!bigger && !bestBigger && strike.ppemY > bestPpem);
			if (better) {
				hasBest = true;
				bestPpem = strike.ppemY;
				choice.bitmap = found;
			}
		} else if (code != COLOUR_ABSENT) {
			refusal = code;
		}
	}
	choice.status = hasBest ? COLOUR_PRESENT : refusal;
	return choice;
}
