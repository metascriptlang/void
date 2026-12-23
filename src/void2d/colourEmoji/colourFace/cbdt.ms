import { fail } from "./reason";
import {
	COLOUR_OK,
	COLOUR_ABSENT,
	COLOUR_PRESENT,
	COLOUR_REFUSED,
	MAX_STRIKES,
	Strike,
	Bitmap,
	ColourFace,
	refusedBefore,
} from "./face";
import { Rd, rd8, rd16, rdI8, rd32, tableSpan } from "./reader";
import { pngInfo } from "./png";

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
				`void2d: CBLC strike ${i} (ppem ${strike.ppemY}) has bit depth ${depth}, ` +
					`only 32 (colour) is read; the strike is skipped`,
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

// One index subtable: the glyphs it covers, and the header every index format starts with.
struct IndexSubtable {
	first: int32;
	last: int32;
	at: int64;
	indexFormat: int32;
	imageFormat: int32;
	imageBase: int64;
}

struct Metrics {
	width: int32;
	height: int32;
	bearingX: int32;
	bearingY: int32;
}

struct Image {
	start: int64;
	size: int64;
	shared: Metrics | null;
}

function subtableAt(
	index: Rd,
	at: int64,
	first: int32,
	last: int32,
): IndexSubtable {
	return {
		first,
		last,
		at,
		indexFormat: rd16(index, at),
		imageFormat: rd16(index, at + 2),
		imageBase: rd32(index, at + 4),
	};
}

function metricsAt(s: Rd, at: int64): Metrics {
	return {
		height: rd8(s, at),
		width: rd8(s, at + 1),
		bearingX: rdI8(s, at + 2),
		bearingY: rdI8(s, at + 3),
	};
}

// Index formats 1 and 3: an offset a glyph, of 4 bytes or of 2.
function imageByOffsets(
	index: Rd,
	sub: IndexSubtable,
	glyph: int32,
): Result<Image, int32> {
	const wide = sub.indexFormat == 1;
	const width: int64 = wide ? 4 : 2;
	const cells: int64 = (sub.last as int64) - (sub.first as int64) + 2;
	if (sub.at + 8 > index.n || cells > (index.n - sub.at - 8) / width) {
		return Result.err(fail(
			`CBLC index format ${sub.indexFormat} offsets run past the table`,
		));
	}
	const slot: int64 = (glyph as int64) - (sub.first as int64);
	const at = sub.at + 8 + width * slot;
	const from: int64 = wide ? rd32(index, at) : (rd16(index, at) as int64);
	const to: int64 =
		wide ? rd32(index, at + width) : (rd16(index, at + width) as int64);
	if (to < from) {
		return Result.err(fail(`CBLC glyph ${glyph} has a negative image length`));
	}
	return Result.ok({
		start: sub.imageBase + from,
		size: to - from,
		shared: null,
	});
}

// Index format 2: images of one size, which share their metrics.
function imageByIndex(
	index: Rd,
	sub: IndexSubtable,
	glyph: int32,
): Result<Image, int32> {
	const size = rd32(index, sub.at + 8);
	const shared = metricsAt(index, sub.at + 12);
	if (index.bad) {
		return Result.err(fail("CBLC index format 2 is cut off"));
	}
	const slot: int64 = (glyph as int64) - (sub.first as int64);
	return Result.ok({ start: sub.imageBase + size * slot, size, shared });
}

function refuseIndexFormat(face: ColourFace, format: int32): int32 {
	if (!refusedBefore(face, format & 31)) {
		console.error(
			`void2d: CBLC index format ${format} is not read (1, 2 and 3 are)`,
		);
	}
	return COLOUR_REFUSED;
}

function findImage(
	face: ColourFace,
	index: Rd,
	sub: IndexSubtable,
	glyph: int32,
): Result<Image, int32> {
	if (index.bad) {
		return Result.err(
			fail("CBLC is cut off inside an index subtable header"),
		);
	}
	return match (sub.indexFormat) {
		1 | 3 => imageByOffsets(index, sub, glyph),
		2 => imageByIndex(index, sub, glyph),
		_ => Result.err(refuseIndexFormat(face, sub.indexFormat)),
	};
}

function readImage(
	face: ColourFace,
	data: Rd,
	image: Image,
	format: int32,
	glyph: int32,
	out: Bitmap,
): int32 {
	if (format != 17 && format != 18 && format != 19) {
		if (!refusedBefore(face, 32 + (format & 31))) {
			console.error(
				`void2d: CBDT image format ${format} is not a PNG format ` +
					`(17, 18 and 19 are)`,
			);
		}
		return COLOUR_REFUSED;
	}
	if (image.start > data.n || image.size > data.n - image.start) {
		return fail(`CBDT glyph ${glyph} image lies outside the table`);
	}
	const header: int64 = match (format) {
		17 => 5,
		18 => 8,
		_ => 0,
	};
	const metrics = format == 19 ? image.shared : metricsAt(data, image.start);
	if (metrics == null) {
		return fail(
			"CBDT image format 19 needs the shared metrics of index format 2",
		);
	}
	const pngLength = rd32(data, image.start + header);
	if (
		data.bad ||
		image.size < header + 4 ||
		pngLength > image.size - header - 4
	) {
		return fail(`CBDT glyph ${glyph} image is cut off`);
	}
	const pngAt = image.start + header + 4;
	const png = pngInfo(data, pngAt, pngLength);
	if (png == null) {
		return fail(`CBDT glyph ${glyph} is not a PNG`);
	}
	const width = metrics.width;
	const height = metrics.height;
	if (
		png.width != width || png.height != height || width <= 0 || height <= 0
	) {
		return fail(
			`CBDT glyph ${glyph} metrics say ${width}x${height} ` +
				`but its PNG is ${png.width}x${png.height}`,
		);
	}
	out.pngAt = face.cbdt.offset + pngAt;
	out.pngLength = pngLength;
	out.width = width;
	out.height = height;
	out.bearingX = metrics.bearingX;
	out.bearingY = metrics.bearingY;
	return COLOUR_PRESENT;
}

export function findCbdt(
	face: ColourFace,
	bytes: uint8[],
	strike: Strike,
	glyph: int32,
	out: Bitmap,
): int32 {
	const index = tableSpan(bytes, face.cblc);
	for (let i: int64 = 0; i < strike.subtables; i++) {
		const entry = strike.arrayAt + 8 * i;
		const first = rd16(index, entry);
		const last = rd16(index, entry + 2);
		const at = strike.arrayAt + rd32(index, entry + 4);
		if (index.bad) {
			return fail("CBLC is cut off inside an index subtable array");
		}
		if (glyph < first || glyph > last) {
			continue;
		}
		const sub = subtableAt(index, at, first, last);
		const image = findImage(face, index, sub, glyph);
		if (!image.ok) {
			return image.error;
		}
		if (image.value.size == 0) {
			return COLOUR_ABSENT;
		}
		const data = tableSpan(bytes, face.cbdt);
		const status = readImage(
			face,
			data,
			image.value,
			sub.imageFormat,
			glyph,
			out,
		);
		if (status == COLOUR_PRESENT) {
			out.ppem = strike.ppemY;
		}
		return status;
	}
	return COLOUR_ABSENT;
}
