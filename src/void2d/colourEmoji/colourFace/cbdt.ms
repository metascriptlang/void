import { fail } from "./reason";
import {
	COLOUR_OK,
	COLOUR_ABSENT,
	COLOUR_PRESENT,
	COLOUR_REFUSED,
	MAX_STRIKES,
	KIND_CBDT,
	Strike,
	Bitmap,
	ColourFace,
	refusedBefore,
} from "./face";
import { rd8, rd16, rdI8, rd32, tableSpan } from "./reader";
import { PngSize, pngInfo } from "./png";

export function openCblc(face: ColourFace, bytes: uint8[]): int32 {
	const s = tableSpan(bytes, face.cblc);
	const major = rd16(s, 0);
	const sizes = rd32(s, 4);
	if (s.bad || (major != 2 && major != 3)) {
		return fail(`CBLC version ${major} is not 2 or 3`);
	}
	if (sizes == 0 || sizes > MAX_STRIKES) {
		return fail(`CBLC holds ${sizes} strikes, expected 1 to ${MAX_STRIKES}`);
	}
	if (face.cbdt.length < 4) {
		return fail("CBDT is shorter than its header");
	}
	const d = tableSpan(bytes, face.cbdt);
	const dataMajor = rd16(d, 0);
	if (dataMajor != 2 && dataMajor != 3) {
		return fail(`CBDT version ${dataMajor} is not 2 or 3`);
	}
	for (let i: int64 = 0; i < sizes; i++) {
		const at = 8 + 48 * i;
		const strike = new Strike();
		strike.kind = KIND_CBDT;
		strike.arrayAt = rd32(s, at);
		strike.subtables = rd32(s, at + 8);
		strike.ppemX = rd8(s, at + 44);
		strike.ppemY = rd8(s, at + 45);
		const depth = rd8(s, at + 46);
		if (s.bad) {
			return fail(`CBLC is cut off inside strike record ${i}`);
		}
		if (strike.ppemY == 0 || strike.ppemX == 0) {
			return fail(`CBLC strike ${i} has ppem 0`);
		}
		if (depth != 32) {
			console.error(
				`void2d: CBLC strike ${i} (ppem ${strike.ppemY}) has bit depth ${depth}, only 32 (colour) is read; the strike is skipped`,
			);
			continue;
		}
		if (strike.arrayAt > s.n || strike.subtables > (s.n - strike.arrayAt) / 8) {
			return fail(
				`CBLC strike ${i} index subtable array lies outside the table`,
			);
		}
		if (face.strikes.length == MAX_STRIKES) {
			return fail(`more than ${MAX_STRIKES} strikes`);
		}
		face.strikes.push(strike);
	}
	if (face.strikes.length == 0) {
		return fail("CBLC holds no strike with a 32-bit colour depth");
	}
	return COLOUR_OK;
}

export function findCbdt(
	face: ColourFace,
	bytes: uint8[],
	strike: Strike,
	glyph: int32,
	out: Bitmap,
): int32 {
	const index = tableSpan(bytes, face.cblc);
	const data = tableSpan(bytes, face.cbdt);
	for (let i: int64 = 0; i < strike.subtables; i++) {
		const entry = strike.arrayAt + 8 * i;
		const first = rd16(index, entry);
		const last = rd16(index, entry + 2);
		const additional = rd32(index, entry + 4);
		if (index.bad) {
			return fail("CBLC is cut off inside an index subtable array");
		}
		if (glyph < first || glyph > last) {
			continue;
		}
		const sub = strike.arrayAt + additional;
		const indexFormat = rd16(index, sub);
		const imageFormat = rd16(index, sub + 2);
		const imageBase = rd32(index, sub + 4);
		if (index.bad) {
			return fail("CBLC is cut off inside an index subtable header");
		}
		const slot: int64 = (glyph as int64) - (first as int64);
		let start: int64 = 0;
		let size: int64 = 0;
		let hasMetrics = false;
		let bigWidth: int32 = 0;
		let bigHeight: int32 = 0;
		let bigBx: int32 = 0;
		let bigBy: int32 = 0;
		match (indexFormat) {
			1 | 3 => {
				const width: int64 = indexFormat == 1 ? 4 : 2;
				const cells: int64 = (last as int64) - (first as int64) + 2;
				if (sub + 8 > index.n || cells > (index.n - sub - 8) / width) {
					return fail(
						`CBLC index format ${indexFormat} offsets run past the table`,
					);
				}
				const at = sub + 8 + width * slot;
				const a =
					indexFormat == 1 ? rd32(index, at) : (rd16(index, at) as int64);
				const b =
					indexFormat == 1
						? rd32(index, at + width)
						: (rd16(index, at + width) as int64);
				if (b < a) {
					return fail(`CBLC glyph ${glyph} has a negative image length`);
				}
				start = imageBase + a;
				size = b - a;
			},
			2 => {
				const each = rd32(index, sub + 8);
				bigHeight = rd8(index, sub + 12);
				bigWidth = rd8(index, sub + 13);
				bigBx = rdI8(index, sub + 14);
				bigBy = rdI8(index, sub + 15);
				hasMetrics = true;
				if (index.bad) {
					return fail("CBLC index format 2 is cut off");
				}
				start = imageBase + each * slot;
				size = each;
			},
			_ => {
				if (!refusedBefore(face, indexFormat & 31)) {
					console.error(
						`void2d: CBLC index format ${indexFormat} is not read (1, 2 and 3 are)`,
					);
				}
				return COLOUR_REFUSED;
			},
		};
		if (size == 0) {
			return COLOUR_ABSENT;
		}
		if (imageFormat != 17 && imageFormat != 18 && imageFormat != 19) {
			if (!refusedBefore(face, 32 + (imageFormat & 31))) {
				console.error(
					`void2d: CBDT image format ${imageFormat} is not a PNG format (17, 18 and 19 are)`,
				);
			}
			return COLOUR_REFUSED;
		}
		if (start > data.n || size > data.n - start) {
			return fail(`CBDT glyph ${glyph} image lies outside the table`);
		}
		const header: int64 = match (imageFormat) {17 => 5,18 => 8,_ => 0,};
		let width = bigWidth;
		let height = bigHeight;
		let bx = bigBx;
		let by = bigBy;
		if (imageFormat == 17 || imageFormat == 18) {
			height = rd8(data, start);
			width = rd8(data, start + 1);
			bx = rdI8(data, start + 2);
			by = rdI8(data, start + 3);
		} else if (!hasMetrics) {
			return fail(
				"CBDT image format 19 needs the shared metrics of index format 2",
			);
		}
		const pngLength = rd32(data, start + header);
		if (data.bad || size < header + 4 || pngLength > size - header - 4) {
			return fail(`CBDT glyph ${glyph} image is cut off`);
		}
		const png = new PngSize();
		const pngAt = start + header + 4;
		if (!pngInfo(data, pngAt, pngLength, png)) {
			return fail(`CBDT glyph ${glyph} is not a PNG`);
		}
		if (
			png.width != width || png.height != height || width <= 0 || height <= 0
		) {
			return fail(
				`CBDT glyph ${glyph} metrics say ${width}x${height} but its PNG is ${png.width}x${png.height}`,
			);
		}
		out.pngAt = face.cbdt.offset + pngAt;
		out.pngLength = pngLength;
		out.width = width;
		out.height = height;
		out.bearingX = bx;
		out.bearingY = by;
		out.ppem = strike.ppemY;
		return COLOUR_PRESENT;
	}
	return COLOUR_ABSENT;
}
