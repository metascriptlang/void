import { decodePng } from "../../../assets/png";
import { colourFaceReason, clearReason, fail, gText, fixed1 } from "./reason";
import {
	COLOUR_NO_MEMORY,
	COLOUR_ABSENT,
	COLOUR_PRESENT,
	COLOUR_REFUSED,
	MAX_SIDE,
	Bitmap,
	ColourFace,
	reportedBefore,
} from "./face";
import { pngReason } from "./png";
import { chooseStrike } from "./strikes";
import { areaAverage, enlarge } from "./resample";

export const COLOUR_MAX_TEXELS: int64 = 4096 * 4096;

const MAX_SIZE_PX: float32 = 16384.0;

export class ColourBox {
	width: int32 = 0;
	height: int32 = 0;
	bearingX: int32 = 0;
	bearingY: int32 = 0;
	ppem: int32 = 0;
}

function scaled(value: int32, sizePx: float32, ppem: int32): int32 {
	return Math.floor(
		((value as float64) * (sizePx as float64)) / (ppem as float64) + 0.5,
	) as int32;
}

function boxOf(b: Bitmap, sizePx: float32, box: ColourBox): void {
	const w = scaled(b.width, sizePx, b.ppem);
	const h = scaled(b.height, sizePx, b.ppem);
	box.width = w < 1 ? 1 : w;
	box.height = h < 1 ? 1 : h;
	box.bearingX = scaled(b.bearingX, sizePx, b.ppem);
	box.bearingY = scaled(b.bearingY, sizePx, b.ppem);
	box.ppem = b.ppem;
}

function reset(this box: ColourBox): void {
	box.width = 0;
	box.height = 0;
	box.bearingX = 0;
	box.bearingY = 0;
	box.ppem = 0;
}

function placeGlyph(
	face: ColourFace,
	bytes: uint8[],
	glyph: int32,
	sizePx: float32,
	box: ColourBox,
): int32 {
	clearReason();
	if (!(sizePx <= MAX_SIZE_PX)) {
		return fail(
			`a size of ${gText(sizePx as float64)} px is over ` +
				`the ${gText(MAX_SIZE_PX as float64)} px limit`,
		);
	}
	const choice = chooseStrike(face, bytes, glyph, sizePx);
	if (choice.status != COLOUR_PRESENT) {
		return choice.status;
	}
	boxOf(choice.bitmap, sizePx, box);
	if ((box.width as int64) * (box.height as int64) > COLOUR_MAX_TEXELS) {
		const status = fail(
			`colour glyph ${glyph} is ${box.width}x${box.height} at ${fixed1(sizePx)} px, ` +
				`over the ${COLOUR_MAX_TEXELS} texel limit`,
		);
		box.reset();
		return status;
	}
	return COLOUR_PRESENT;
}

export function colourGlyphBox(
	face: ColourFace,
	bytes: uint8[],
	glyph: int32,
	sizePx: float32,
	box: ColourBox,
): int32 {
	box.reset();
	if (glyph <= 0 || glyph >= 0x10000 || !(sizePx > 0.0)) {
		return COLOUR_ABSENT;
	}
	const status = placeGlyph(face, bytes, glyph, sizePx, box);
	if (status == COLOUR_PRESENT || status == COLOUR_ABSENT) {
		return status;
	}
	if (colourFaceReason() != "" && !reportedBefore(face, glyph)) {
		console.error(`void2d: colour glyph ${glyph} refused: ${colourFaceReason()}`);
	}
	return COLOUR_REFUSED;
}

struct Picture {
	texels: uint32[];
	width: int32;
	height: int32;
}

function premultiplied(c: uint32, a: uint32): uint32 {
	return (c * a + 127) / 255;
}

function premultipliedTexels(
	pixels: Readonly<Span<uint8>>,
	count: int32,
): uint32[] {
	const texels: uint32[] = new Array<uint32>(count);
	for (let i: int32 = 0; i < count; i++) {
		const a: uint32 = pixels[4 * i + 3] as uint32;
		texels[i] =
			premultiplied(pixels[4 * i] as uint32, a) |
			(premultiplied(pixels[4 * i + 1] as uint32, a) << 8) |
			(premultiplied(pixels[4 * i + 2] as uint32, a) << 16) |
			(a << 24);
	}
	return texels;
}

function decodeBitmap(
	bytes: uint8[],
	glyph: int32,
	bitmap: Bitmap,
): Result<Picture, int32> {
	const from = bitmap.pngAt as int32;
	const decoded = decodePng(
		bytes[from .. (from + (bitmap.pngLength as int32))],
		4,
		MAX_SIDE,
	);
	if (!decoded.ok) {
		console.error(
			`void2d: colour glyph ${glyph}: the PNG does not decode: ${pngReason(decoded.error)}`,
		);
		return Result.err(
			decoded.error == "outofmem" ? COLOUR_NO_MEMORY : COLOUR_REFUSED,
		);
	}
	const width = decoded.value.width;
	const height = decoded.value.height;
	if (width != bitmap.width || height != bitmap.height) {
		console.error(
			`void2d: colour glyph ${glyph}: the PNG does not decode: the decoded size changed`,
		);
		return Result.err(COLOUR_REFUSED);
	}
	return Result.ok({
		texels: premultipliedTexels(decoded.value.pixels, width * height),
		width,
		height,
	});
}

export function colourGlyphRender(
	face: ColourFace,
	bytes: uint8[],
	glyph: int32,
	sizePx: float32,
	dst: uint32[],
	strideTexels: int32,
	width: int32,
	height: int32,
): int32 {
	const box = new ColourBox();
	const status = colourGlyphBox(face, bytes, glyph, sizePx, box);
	if (status != COLOUR_PRESENT) {
		return status;
	}
	if (box.width != width || box.height != height || strideTexels < width) {
		console.error(
			`void2d: colour tile ${width}x${height} does not match ` +
				`the glyph's ${box.width}x${box.height} box`,
		);
		return COLOUR_REFUSED;
	}
	const choice = chooseStrike(face, bytes, glyph, sizePx);
	if (choice.status != COLOUR_PRESENT) {
		return COLOUR_REFUSED;
	}
	const decoded = decodeBitmap(bytes, glyph, choice.bitmap);
	if (!decoded.ok) {
		return decoded.error;
	}
	const source = decoded.value;
	const w = source.width;
	const h = source.height;
	if (width > w || height > h) {
		enlarge(source.texels, w, h, dst, strideTexels, width, height);
	} else {
		areaAverage(source.texels, w, h, dst, strideTexels, width, height);
	}
	return COLOUR_PRESENT;
}
