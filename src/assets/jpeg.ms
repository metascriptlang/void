// Void Asset — the JPEG decoder: stb_image.h's JPEG path (baseline and progressive, Huffman
// decoding, the integer IDCT, the resamplers, YCbCr, CMYK and YCCK conversion), alike on every
// target.

import { mad3Valid, zeros8 } from "./stbCommon";
import { JpegDecoder } from "./jpeg/decoder";
import { Scan, decodeJpegHeader, decodeJpegImage } from "./jpeg/markers";
import { Plane, Resample, resampleRow, resamplerOf } from "./jpeg/resample";
import { Colours, colourRow, coloursOf, lumaRow } from "./jpeg/colour";

export struct JpegImage {
	width: int32;
	height: int32;
	channels: int32;
	pixels: uint8[];
}

export struct JpegInfo {
	width: int32;
	height: int32;
	channels: int32;
}

function loadJpegImage(this j: JpegDecoder, reqComp: int32): Result<JpegImage, string> {
	j.imgN = 0;
	if (reqComp < 0 || reqComp > 4) { return Result.err("bad req_comp"); }
	try j.decodeJpegImage();

	const n = reqComp != 0 ? reqComp : j.imgN >= 3 ? 3 : 1;
	const colours = j.coloursOf();
	const decodeN = j.imgN == 3 && n < 3 && colours == Colours.Ycc ? 1 : j.imgN;
	const resamplers: Resample[] = [];
	const rows: Plane[] = [];
	for (let k: int32 = 0; k < decodeN; k++) {
		j.comps[k].linebuf = zeros8(j.imgX + 3);
		resamplers.push(j.resamplerOf(j.comps[k]));
		rows.push(new Plane());
	}

	if (!mad3Valid(n, j.imgX, j.imgY, 1)) { return Result.err("outofmem"); }
	const rowBytes = n * j.imgX;
	let output: uint8[] = zeros8(rowBytes * j.imgY);
	for (let y: int32 = 0; y < j.imgY; y++) {
		for (let k: int32 = 0; k < decodeN; k++) { j.resampleRow(k, resamplers[k], rows[k]); }
		const out: Span<uint8> = output[y * rowBytes..(y + 1) * rowBytes];
		if (n >= 3) {
			colourRow(out, colours, rows, j.imgX, n);
		} else {
			lumaRow(out, colours, rows, j.imgX, n);
		}
	}
	return Result.ok({
		width: j.imgX, height: j.imgY, channels: j.imgN >= 3 ? 3 : 1, pixels: move output,
	});
}

// stbi_load_from_memory for a JPEG: channels is the file's, pixels hold reqComp channels per
// texel (3 or 1 when reqComp is 0). maxSide is STBI_MAX_DIMENSIONS.
export function decodeJpeg(
	bytes: Readonly<Span<uint8>>, reqComp: int32, maxSide: int32,
): Result<JpegImage, string> {
	const j = new JpegDecoder(bytes, maxSide);
	return j.loadJpegImage(reqComp);
}

// stbi_info_from_memory for a JPEG: the header up to the frame header.
export function jpegInfo(bytes: Readonly<Span<uint8>>, maxSide: int32): Result<JpegInfo, string> {
	const j = new JpegDecoder(bytes, maxSide);
	try j.decodeJpegHeader(Scan.Header);
	return Result.ok({ width: j.imgX, height: j.imgY, channels: j.imgN >= 3 ? 3 : 1 });
}
