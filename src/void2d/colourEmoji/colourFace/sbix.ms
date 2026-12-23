import { fail, printable } from "./reason";
import {
	COLOUR_OK,
	COLOUR_ABSENT,
	COLOUR_PRESENT,
	COLOUR_REFUSED,
	MAX_STRIKES,
	MAX_SIDE,
	KIND_SBIX,
	Strike,
	Bitmap,
	ColourFace,
	tagRefusedBefore,
} from "./face";
import { rd16, rd32, tableSpan } from "./reader";
import { PngSize, pngInfo } from "./png";

const MAX_SBIX_DUPE: int32 = 8;

export function openSbix(face: ColourFace, bytes: uint8[]): int32 {
	const s = tableSpan(bytes, face.sbix);
	const version = rd16(s, 0);
	const count = rd32(s, 4);
	if (s.bad || version != 1) {
		return fail(`sbix version ${version} is not 1`);
	}
	if (count == 0 || count > MAX_STRIKES) {
		return fail(`sbix holds ${count} strikes, expected 1 to ${MAX_STRIKES}`);
	}
	const offsets: int64 = 4 * ((face.numGlyphs as int64) + 1);
	for (let i: int64 = 0; i < count; i++) {
		const strike = new Strike();
		strike.kind = KIND_SBIX;
		strike.arrayAt = rd32(s, 8 + 4 * i);
		strike.subtables = 0;
		strike.ppemX = rd16(s, strike.arrayAt);
		strike.ppemY = strike.ppemX;
		if (s.bad) {
			return fail(`sbix is cut off inside strike ${i}`);
		}
		if (strike.ppemY == 0) {
			return fail(`sbix strike ${i} has ppem 0`);
		}
		if (strike.arrayAt + 4 + offsets > s.n) {
			return fail(`sbix strike ${i} glyph offsets run past the table`);
		}
		if (face.strikes.length == MAX_STRIKES) {
			return fail(`more than ${MAX_STRIKES} strikes`);
		}
		face.strikes.push(strike);
	}
	return COLOUR_OK;
}

function tagName(tag: int64): string {
	let name = "";
	for (let i: int32 = 0; i < 4; i++) {
		name += printable(((tag >> ((24 - 8 * i) as int64)) & 255) as int32);
	}
	return name;
}

export function findSbix(
	face: ColourFace,
	bytes: uint8[],
	strike: Strike,
	glyph: int32,
	depth: int32,
	out: Bitmap,
): int32 {
	const s = tableSpan(bytes, face.sbix);
	if (glyph < 0 || glyph >= face.numGlyphs) {
		return COLOUR_ABSENT;
	}
	const base = strike.arrayAt;
	const from = rd32(s, base + 4 + 4 * (glyph as int64));
	const to = rd32(s, base + 4 + 4 * ((glyph as int64) + 1));
	if (s.bad) {
		return fail("sbix is cut off inside the glyph offsets");
	}
	if (to < from) {
		return fail(`sbix glyph ${glyph} has a negative data length`);
	}
	if (to == from || to - from == 8) {
		return COLOUR_ABSENT;
	}
	if (to - from < 8 || base + to > s.n) {
		return fail(`sbix glyph ${glyph} data lies outside the table`);
	}
	const at = base + from;
	const rawX = rd16(s, at);
	const rawY = rd16(s, at + 2);
	const originX = rawX >= 32768 ? rawX - 65536 : rawX;
	const originY = rawY >= 32768 ? rawY - 65536 : rawY;
	const tag = rd32(s, at + 4);
	if (tag == 0x64757065) {
		if (to - from < 10) {
			return fail(`sbix glyph ${glyph} is a dupe without a target`);
		}
		if (depth >= MAX_SBIX_DUPE) {
			return fail(
				`sbix glyph ${glyph} starts a dupe chain deeper than ${MAX_SBIX_DUPE}`,
			);
		}
		return findSbix(face, bytes, strike, rd16(s, at + 8), depth + 1, out);
	}
	if (tag != 0x706E6720) {
		if (!tagRefusedBefore(face, tag)) {
			console.error(
				`void2d: sbix graphic type '${tagName(tag)}' is not read ('png ' and 'dupe' are)`,
			);
		}
		return COLOUR_REFUSED;
	}
	const png = new PngSize();
	if (!pngInfo(s, at + 8, to - from - 8, png)) {
		return fail(`sbix glyph ${glyph} is not a PNG`);
	}
	if (
		png.width <= 0 ||
		png.height <= 0 ||
		png.width > MAX_SIDE ||
		png.height > MAX_SIDE
	) {
		return fail(
			`sbix glyph ${glyph} is ${png.width}x${png.height}, expected 1 to ${MAX_SIDE} a side`,
		);
	}
	out.pngAt = face.sbix.offset + at + 8;
	out.pngLength = to - from - 8;
	out.width = png.width;
	out.height = png.height;
	out.bearingX = originX;
	out.bearingY = originY + png.height;
	out.ppem = strike.ppemY;
	return COLOUR_PRESENT;
}
