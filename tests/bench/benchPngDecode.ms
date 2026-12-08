// PNG decode cost on UnderRealm's card images (card void-png-decode): Void's decoder against
// stb_image compiled into the same binary. Each row is png.<file>.<stage>Ms, the median of
// BENCH_PNG_ROUNDS calls (default 60); run from the repo root on a quiet host, `--release`.
//   info         pngInfo, the header scan decodeImage runs first
//   inflate      zlibDecode of the file's IDAT bytes            (stb: its zlib entry)
//   decodePng    decodePng(bytes, 4): chunks, inflate, unfilter (stb: stbi_load_from_memory, 4)
//   unfilter     decodePng - inflate: chunk gather, filters, rows into the output
//   decodeImage  what an app calls: info, decodePng, packing to uint32 words
//   pack         decodeImage - decodePng - info
// The first round of each file also checks Void's pixels against stb_image's, byte for byte.

import { env, exit } from "std/process";
import { readFileBytes } from "../../src/assets/imageFile";
import { decodeImage } from "../../src/assets/image";
import { decodePng, pngInfo, zlibDecode } from "../../src/assets/png";
import { stbPngDecodeRgba, stbPngHeight, stbPngWidth, stbZlibDecodeLength } from "./pngStb.h";

const FILES: string[] = ["cardBack22", "heroFoil", "cardVisual99999"];
const CHUNK_IDAT: uint32 = 0x49444154;

function rounds(): int32 {
	const given = env.get("BENCH_PNG_ROUNDS");
	return given.length > 0 ? parseInt(given) as int32 : 60;
}

function median(samples: number[]): number {
	const sorted = samples.slice();
	sorted.sort((a: number, b: number): number => a - b);
	return sorted[(sorted.length / 2) as int32];
}

function row(file: string, stage: string, ms: number): void {
	console.log(`png.${file}.${stage}Ms ${ms.toFixed(3)}`);
}

function be32(bytes: Readonly<Span<uint8>>, at: int32): uint32 {
	return ((bytes[at] as uint32) << 24) | ((bytes[at + 1] as uint32) << 16)
		| ((bytes[at + 2] as uint32) << 8) | (bytes[at + 3] as uint32);
}

function idatBytes(bytes: Readonly<Span<uint8>>): uint8[] {
	const out: uint8[] = [];
	let at: int32 = 8;
	while (at + 8 <= bytes.length) {
		const length = be32(bytes, at) as int32;
		if (be32(bytes, at + 4) == CHUNK_IDAT) {
			for (let i: int32 = 0; i < length; i++) { out.push(bytes[at + 8 + i]); }
		}
		at += 12 + length;
	}
	return out;
}

let failures: int32 = 0;
const count = rounds();
for (const name of FILES) {
	const bytes: Vec<uint8> = readFileBytes(`tests/fixtures/png/${name}.png`);
	const idat = idatBytes(bytes);
	const width = stbPngWidth(bytes[0], bytes.length as int32);
	const height = stbPngHeight(bytes[0], bytes.length as int32);
	const rawSize = (width * 4 + 1) * height;
	let reference: Vec<uint8> = new Array<uint8>(width * height * 4);
	const info: number[] = [];
	const inflate: number[] = [];
	const png: number[] = [];
	const image: number[] = [];
	const stbInflate: number[] = [];
	const stb: number[] = [];
	for (let r: int32 = 0; r < count; r++) {
		const t0 = performance.now();
		const header = pngInfo(bytes, 1 << 24);
		const t1 = performance.now();
		const inflated = zlibDecode(idat, idat.length as int32, rawSize, true);
		const t2 = performance.now();
		const decoded = decodePng(bytes, 4, 16384);
		const t3 = performance.now();
		const packed = decodeImage(bytes);
		const t4 = performance.now();
		const stbRaw = stbZlibDecodeLength(idat[0], idat.length as int32, rawSize);
		const t5 = performance.now();
		const ok = stbPngDecodeRgba(bytes[0], bytes.length as int32,
			(reference as Span<uint8>) as Ptr<uint8>, reference.length as int32);
		const t6 = performance.now();
		if (!header.ok || !inflated.ok || !decoded.ok || !packed.ok || ok == 0) {
			console.log(`FAIL ${name} did not decode`);
			exit(1);
		}
		info.push(t1 - t0);
		inflate.push(t2 - t1);
		png.push(t3 - t2);
		image.push(t4 - t3);
		stbInflate.push(t5 - t4);
		stb.push(t6 - t5);
		if (r == 0) {
			const pixels = decoded.value.pixels;
			let same = pixels.length == reference.length && inflated.value.length == stbRaw;
			for (let i: int32 = 0; same && i < pixels.length; i++) { same = pixels[i] == reference[i]; }
			if (!same) {
				console.log(`FAIL ${name} differs from stb_image`);
				failures++;
			}
		}
	}
	const infoMs = median(info);
	const inflateMs = median(inflate);
	const pngMs = median(png);
	const imageMs = median(image);
	const stbInflateMs = median(stbInflate);
	const stbMs = median(stb);
	row(name, "info", infoMs);
	row(name, "inflate", inflateMs);
	row(name, "unfilter", pngMs - inflateMs);
	row(name, "decodePng", pngMs);
	row(name, "pack", imageMs - pngMs - infoMs);
	row(name, "decodeImage", imageMs);
	row(name, "stb.inflate", stbInflateMs);
	row(name, "stb.unfilter", stbMs - stbInflateMs);
	row(name, "stb.decode", stbMs);
	console.log(`png.${name}.ratio ${(imageMs / stbMs).toFixed(2)}`);
}
exit(failures == 0 ? 0 : 1);
