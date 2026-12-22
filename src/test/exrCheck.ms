import { decodeExr } from "../assets/exr";
import { floatOf } from "../assets/hdrHalf";
import { FloatPixels, ImageError, ImageFormat, imageFormatOf } from "../assets/imageTypes";
import { decodeImage } from "../assets/image";
import { readFileBytes } from "std/fs";

const FOLDER: string = "tests/fixtures/exr/";

function fixture(name: string): uint8[] {
	const read = readFileBytes(FOLDER + name);
	if (!read.ok) { unreachable; }
	return [...read.value];
}

function digest(halves: readonly uint16[]): uint32 {
	let sum: uint32 = 2166136261;
	for (const half of halves) { sum = (sum ^ (half as uint32)) * 16777619; }
	return sum;
}

function pictureOf(name: string): FloatPixels {
	const read = decodeExr(fixture(name));
	if (!read.ok) { console.log(`${name}: ${read.error}`); unreachable; }
	return read.value;
}

function refusal(name: string): string {
	const read = decodeExr(fixture(name));
	return read.ok ? "" : read.error;
}

// The digests tests/fixtures/exr/makeExr.py prints of what OpenEXR's own library reads.
test "every exact compression gives the texels OpenEXR reads, in scanlines, tiles and parts" {
	const cases: { name: string; width: int32; height: int32; sum: uint32 }[] = [
		{ name: "none.exr", width: 37, height: 35, sum: 887002532 },
		{ name: "rle.exr", width: 37, height: 35, sum: 887002532 },
		{ name: "zips.exr", width: 37, height: 35, sum: 887002532 },
		{ name: "zip.exr", width: 37, height: 35, sum: 887002532 },
		{ name: "piz.exr", width: 37, height: 35, sum: 887002532 },
		{ name: "pxr24.exr", width: 37, height: 35, sum: 887002532 },
		{ name: "b44.exr", width: 37, height: 35, sum: 3075604517 },
		{ name: "b44a.exr", width: 37, height: 35, sum: 3075604517 },
		{ name: "pizManyValues.exr", width: 190, height: 33, sum: 4280948858 },
		{ name: "longCodes.exr", width: 4096, height: 1, sum: 4028187333 },
		{ name: "zipFloat.exr", width: 37, height: 35, sum: 52374526 },
		{ name: "pizFloat.exr", width: 37, height: 35, sum: 52374526 },
		{ name: "pxr24Float.exr", width: 37, height: 35, sum: 52374526 },
		{ name: "b44Float.exr", width: 37, height: 35, sum: 3075604517 },
		{ name: "grey.exr", width: 37, height: 35, sum: 2907023895 },
		{ name: "shifted.exr", width: 37, height: 35, sum: 887002532 },
		{ name: "tiles.exr", width: 37, height: 35, sum: 887002532 },
		{ name: "tilesMips.exr", width: 37, height: 35, sum: 887002532 },
		{ name: "tilesRips.exr", width: 37, height: 35, sum: 887002532 },
		{ name: "parts.exr", width: 37, height: 35, sum: 887002532 },
	];
	for (const one of cases) {
		const read = pictureOf(one.name);
		assert read.width == one.width && read.height == one.height;
		if (digest(read.halves) != one.sum) { console.log(one.name); }
		assert digest(read.halves) == one.sum;
	}
}

// How far the farthest texel of `name` is from OpenEXR's reading of it, against its size.
function farthest(name: string): float64 {
	const mine = pictureOf(`${name}.exr`);
	const theirs = pictureOf(`${name}Read.exr`);
	if (mine.width != theirs.width || mine.height != theirs.height) { return 1.0; }
	let most: float64 = 0.0;
	for (let i: int32 = 0; i < mine.halves.length; i++) {
		const expected = floatOf(theirs.halves[i]) as float64;
		const apart = Math.abs((floatOf(mine.halves[i]) as float64) - expected);
		most = Math.max(most, apart / Math.max(Math.abs(expected), 0.01));
	}
	return most;
}

// One step of DWA's own curve is 0.9 % of the light at 900 and past it.
test "DWA, chroma and logarithmic samples come within a step of what OpenEXR reads" {
	for (const name of ["dwaa", "dwab", "dwaaFloat", "dwaaGrey", "chroma", "chromaPiz", "chromaDwaa", "curved"]) {
		const apart = farthest(name);
		if (apart > 0.01) { console.log(`${name} ${apart}`); }
		assert apart <= 0.01;
	}
}

test "what is not read is refused by name" {
	assert refusal("refusedDeep.exr").includes("deep");
	assert refusal("refusedHtj2k.exr").includes("HTJ2K");
	assert refusal("refusedWhole.exr").includes("whole numbers");
	assert refusal("refusedLayers.exr").includes("side.R");
	const other = decodeExr([0x76, 0x2F, 0x31, 0x01, 1, 0, 0, 0, 0]);
	assert !other.ok && other.error.includes("version 1");
}

test "a file cut anywhere is refused" {
	for (const name of ["none.exr", "piz.exr", "dwaa.exr", "tiles.exr", "parts.exr"]) {
		const whole = fixture(name);
		const needed: int32 = name == "parts.exr" ? whole.length / 3 : whole.length;
		for (let length: int32 = 0; length < needed; length += needed / 40 + 1) { assert !decodeExr(whole[0..length]).ok; }
	}
}

test "a broken byte is refused or read, never past the file" {
	const names = [
		"rle.exr", "zip.exr", "piz.exr", "longCodes.exr", "pxr24.exr", "b44a.exr", "dwaa.exr", "tilesMips.exr", "parts.exr", "chroma.exr",
	];
	for (const name of names) {
		const whole = fixture(name);
		const header: int32 = 700;
		for (let i: int32 = 0; i < 60; i++) {
			let broken = whole.slice();
			const at: int32 = i < 30 ? i * header / 30 + 8 : header + (i - 30) * (whole.length - header) / 30;
			broken[at] = (255 - (broken[at] as int32)) as uint8;
			const read = decodeExr(broken);
			assert !read.ok || read.value.halves.length == read.value.width * read.value.height * 4;
		}
	}
}

test "a channel that keeps one sample in two thousand million is refused" {
	let file = fixture("chroma.exr");
	const across: int32 = 39;
	assert file[across] == 2;
	for (let i: int32 = 0; i < 3; i++) { file[across + i] = 0xFF; }
	file[across + 3] = 0x7F;
	const read = decodeExr(file);
	assert !read.ok && read.error.includes("list of channels");
}

test "two entries of the table that name one block are refused" {
	let file = fixture("none.exr");
	let at: int32 = 8;
	while (file[at] != 0) {
		while (file[at] != 0) { at++; }
		at++;
		while (file[at] != 0) { at++; }
		at += 5 + (file[at + 1] as int32) + (file[at + 2] as int32) * 256;
	}
	at++;
	for (let i: int32 = 0; i < 8; i++) { file[at + 8 + i] = file[at + i]; }
	const read = decodeExr(file);
	assert !read.ok && read.error.includes("block 1");
}

test "an OpenEXR picture is told by its first bytes, and the 8-bit decoder names it" {
	const file = fixture("zip.exr");
	const format = imageFormatOf(file);
	assert format.ok && format.value == ImageFormat.Exr;
	const pixels = decodeImage(file);
	assert !pixels.ok && pixels.error == ImageError.FloatPixels;
}
