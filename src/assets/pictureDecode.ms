// The files a browser does not decode, and a thread beside the frame decodes for every target: a thread of
// the pool natively and a Worker of the page (pictureWorker.ms), or the page's frame (imageLoad.ms).

import { FloatPixels, Pixels, isHdr, isKtx2 } from "./imageTypes";
import { BlockImage, Ktx2Codecs, describe, readKtx2 } from "./ktx2";
import { decodeHdr } from "./hdr";
import { ExrDecoder } from "./exrDecoder";
import { shrunkHalves, within } from "./shrink";

export struct DecodedImage {
	pixels: Pixels;
	blocks: BlockImage | null;
	floats: FloatPixels | null;
}

function blocksOf(file: Readonly<Span<uint8>>, codecs: Readonly<Ktx2Codecs> | null): Result<DecodedImage, string> {
	const read = readKtx2(file, codecs);
	if (!read.ok) { return Result.err(read.error.describe()); }
	return Result.ok({ pixels: { pixels: [], width: 0, height: 0 }, blocks: read.value, floats: null });
}

// What a decode needs besides the file, read before it leaves the frame.
export struct DecodeAsked {
	maxWidth: int32;
	maxHeight: int32;
	cover: boolean;
	exr: ExrDecoder | null;
	ktx2: Ktx2Codecs | null;
}

const EXR_CAUSE = "call useExr() from src/assets/exr before loading an OpenEXR picture";

function floatsOf(file: Readonly<Span<uint8>>, exr: ExrDecoder | null): Result<FloatPixels, string> {
	if (isHdr(file)) { return decodeHdr(file); }
	return exr !== null ? exr(file) : Result.err(EXR_CAUSE);
}

export function keptOf(file: Readonly<Span<uint8>>, asked: Readonly<DecodeAsked>): Result<DecodedImage, string> {
	if (isKtx2(file)) { return blocksOf(file, asked.ktx2); }
	const whole = floatsOf(file, asked.exr);
	if (!whole.ok) { return Result.err(whole.error); }
	const size = within(whole.value.width, whole.value.height, asked.maxWidth, asked.maxHeight, asked.cover);
	const same = size.width == whole.value.width && size.height == whole.value.height;
	const halves = same ? whole.value.halves
		: shrunkHalves(whole.value.halves, whole.value.width, whole.value.height, size.width, size.height);
	return Result.ok({
		pixels: { pixels: [], width: 0, height: 0 }, blocks: null,
		floats: { halves: halves, width: size.width, height: size.height },
	});
}

// Why the picture cannot be read, else the picture: a DecodedImage as a Worker answers it.
export struct PictureAnswer {
	why: string;
	image: DecodedImage | null;
}

// Sends a file the page holds to a Worker and answers its job; null until useBasis() or useExr() turns it on,
// so a page that calls neither ships no Worker for pictures.
export type PictureOpener = (image: int32, asked: Readonly<DecodeAsked>) => int32;

let opener: PictureOpener | null = null;

export function decodePicturesWith(open: PictureOpener): void { opener = open; }

export function pictureOpener(): PictureOpener | null { return opener; }
