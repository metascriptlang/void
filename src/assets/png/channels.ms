import { computeY, mad2Valid } from "../stbCommon";
import { PngDecoder } from "./decoder";

// The one colour tRNS names is clear, and every other of a grey picture is opaque.
export function computeTransparency<T>(
	out: Span<T>, clear: Readonly<Span<T>>, outN: int32, opaque: T,
): void {
	if (outN == 2) {
		for (let p: int32 = 0; p + 1 < out.length; p += 2) {
			out[p + 1] = out[p] == clear[0] ? (0 as T) : opaque;
		}
	} else {
		for (let p: int32 = 0; p + 3 < out.length; p += 4) {
			if (out[p] == clear[0] && out[p + 1] == clear[1] && out[p + 2] == clear[2]) {
				out[p + 3] = 0 as T;
			}
		}
	}
}

export function expandPngPalette(this d: PngDecoder, palImgN: int32): Result<void, string> {
	const pixelCount = d.imgX * d.imgY;
	if (!mad2Valid(pixelCount, palImgN, 0)) { return Result.err("outofmem"); }
	let expanded: Vec<uint8> = new Array<uint8>(pixelCount * palImgN);
	let p: int32 = 0;
	for (let i: int32 = 0; i < pixelCount; i++) {
		const n = (d.out[i] as int32) * 4;
		expanded[p] = d.palette[n];
		expanded[p + 1] = d.palette[n + 1];
		expanded[p + 2] = d.palette[n + 2];
		if (palImgN == 4) { expanded[p + 3] = d.palette[n + 3]; }
		p += palImgN;
	}
	d.out = move expanded;
	return Result.ok(null);
}

// Texels of imgN channels as texels of reqComp: grey is repeated or weighed out of the colour, and
// alpha is the file's own or opaque.
export function convertFormat<T>(
	data: Readonly<Span<T>>, imgN: int32, reqComp: int32, count: int32, opaque: T,
): Vec<T> {
	let good: Vec<T> = new Array<T>(reqComp * count);
	const grey = imgN < 3;
	const green: int32 = grey ? 0 : 1;
	const blue: int32 = grey ? 0 : 2;
	const hasAlpha = (imgN & 1) == 0;
	let src: int32 = 0;
	let dest: int32 = 0;
	for (let i: int32 = 0; i < count; i++) {
		if (reqComp >= 3) {
			good[dest] = data[src];
			good[dest + 1] = data[src + green];
			good[dest + 2] = data[src + blue];
		} else {
			good[dest] = grey
				? data[src]
				: computeY(data[src] as int32, data[src + green] as int32, data[src + blue] as int32) as T;
		}
		if ((reqComp & 1) == 0) {
			good[dest + reqComp - 1] = hasAlpha ? data[src + imgN - 1] : opaque;
		}
		src += imgN;
		dest += reqComp;
	}
	return move good;
}

export function highBytes(samples: Readonly<Span<uint16>>): Vec<uint8> {
	let reduced: Vec<uint8> = new Array<uint8>(samples.length);
	for (let i: int32 = 0; i < reduced.length; i++) {
		reduced[i] = ((samples[i] as int32) >> 8) as uint8;
	}
	return move reduced;
}
