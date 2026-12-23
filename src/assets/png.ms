// Void Asset — the PNG decoder: stb_image.h's PNG path (chunk reader, filters, Adam7, palettes,
// 1/2/4/8/16-bit depths, tRNS, the req_comp conversion), alike on every target.

import { PngDecoder } from "./png/decoder";
import { checkPngHeader, parsePngFile } from "./png/chunks";
import { convertFormat, highBytes } from "./png/channels";
export { ZlibOutput, zlibDecode } from "./inflate";

export struct PngImage {
	width: int32;
	height: int32;
	channels: int32;
	pixels: Vec<uint8>;
}

// stbi_load_from_memory for a PNG: channels is the file's, pixels hold reqComp channels per
// texel (the file's when reqComp is 0), 16-bit samples reduced to their high byte. maxSide is
// STBI_MAX_DIMENSIONS and at most 16384.
export function decodePng(
	bytes: Readonly<Span<uint8>>, reqComp: int32, maxSide: int32,
): Result<PngImage, string> {
	if (maxSide < 1 || maxSide > 16384) { throw new Error("png: maxSide must be 1 to 16384"); }
	const d = new PngDecoder(bytes, maxSide);
	if (!d.checkPngHeader().ok) { return Result.err("unknown image type"); }
	d.pos = 0;
	if (reqComp < 0 || reqComp > 4) { return Result.err("bad req_comp"); }
	try d.parsePngFile(reqComp);
	const convert = reqComp != 0 && reqComp != d.imgOutN;
	const count = d.imgX * d.imgY;
	let pixels: Vec<uint8>;
	if (d.depth == 16) {
		pixels = convert
			? highBytes(convertFormat<uint16>(d.out16, d.imgOutN, reqComp, count, 0xffff))
			: highBytes(d.out16);
	} else if (convert) {
		pixels = convertFormat<uint8>(d.out, d.imgOutN, reqComp, count, 255);
	} else {
		pixels = move d.out;
	}
	return Result.ok({ width: d.imgX, height: d.imgY, channels: d.imgN, pixels: pixels });
}

export struct PngInfo {
	width: int32;
	height: int32;
	channels: int32;
}

// stbi_info_from_memory for a PNG: the header scan, which reads on to the first IDAT to learn
// whether a tRNS adds an alpha channel. maxSide is STBI_MAX_DIMENSIONS.
export function pngInfo(bytes: Readonly<Span<uint8>>, maxSide: int32): Result<PngInfo, string> {
	const d = new PngDecoder(bytes, maxSide);
	d.headerOnly = true;
	try d.parsePngFile(0);
	return Result.ok({ width: d.imgX, height: d.imgY, channels: d.imgN });
}
