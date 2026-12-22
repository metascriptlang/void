import { decodeHdr } from "../assets/hdr";
import { encodedHalves, floatBitsOf, floatOf, halfOf, halfOfBits } from "../assets/hdrHalf";
import { FloatPixels, ImageError, ImageFormat, imageFormatOf, isHdr } from "../assets/imageTypes";
import { decodeImage } from "../assets/image";
import { shrunkHalves } from "../assets/shrink";
import { readFileBytes } from "std/fs";

const FOLDER: string = "tests/fixtures/hdr/";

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

function fileOf(header: string, texels: readonly int32[]): uint8[] {
	let file: uint8[] = [];
	for (let i: int32 = 0; i < header.length; i++) { file.push(header.charCodeAt(i) as uint8); }
	for (const byte of texels) { file.push(byte as uint8); }
	return file;
}

const HEAD = "#?RADIANCE\nFORMAT=32-bit_rle_rgbe\n\n";

function pictureOf(file: uint8[]): FloatPixels {
	const read = decodeHdr(file);
	if (!read.ok) { console.log(read.error); unreachable; }
	return read.value;
}

function refusal(file: uint8[]): string {
	const read = decodeHdr(file);
	return read.ok ? "" : read.error;
}

test "ffmpeg's runs and flat texels give the light ffmpeg reads back" {
	const cases: { name: string; width: int32; height: int32; sum: uint32 }[] = [
		{ name: "runs.hdr", width: 40, height: 20, sum: 2547736389 },
		{ name: "flat.hdr", width: 6, height: 5, sum: 3184654357 },
	];
	for (const one of cases) {
		const read = pictureOf(fixture(one.name));
		assert read.width == one.width && read.height == one.height;
		assert digest(read.halves) == one.sum;
	}
}

test "a mantissa counts 1/256 of its exponent, and an exponent of 0 is black" {
	const read = pictureOf(fileOf(HEAD + "-Y 1 +X 3\n", [128, 64, 32, 129, 255, 1, 0, 136, 9, 9, 9, 0]));
	assert floatOf(read.halves[0]) == 1.0 && floatOf(read.halves[1]) == 0.5 && floatOf(read.halves[2]) == 0.25;
	assert floatOf(read.halves[4]) == 255.0 && floatOf(read.halves[5]) == 1.0 && read.halves[6] == 0;
	assert read.halves[8] == 0 && read.halves[9] == 0 && read.halves[10] == 0;
	assert read.halves[3] == 0x3C00 && read.halves[11] == 0x3C00;
}

test "an old file repeats a texel by 1 1 1 n, and a second one counts 256 of them" {
	const short = pictureOf(fileOf(HEAD + "-Y 1 +X 4\n", [128, 64, 32, 129, 1, 1, 1, 3]));
	for (let x: int32 = 0; x < 4; x++) { assert floatOf(short.halves[x * 4]) == 1.0 && floatOf(short.halves[x * 4 + 2]) == 0.25; }
	const long = pictureOf(fileOf(HEAD + "-Y 1 +X 260\n", [128, 64, 32, 129, 1, 1, 1, 3, 1, 1, 1, 1]));
	assert floatOf(long.halves[259 * 4 + 1]) == 0.5;
	assert refusal(fileOf(HEAD + "-Y 1 +X 4\n", [1, 1, 1, 3, 128, 64, 32, 129])).includes("scanline 0");
	assert refusal(fileOf(HEAD + "-Y 1 +X 4\n", [128, 64, 32, 129, 1, 1, 1, 4])).includes("scanline 0");
}

test "what is not read is refused by name" {
	assert refusal(fileOf("#?RADIANCE\nFORMAT=32-bit_rle_xyze\n\n-Y 1 +X 1\n", [1, 2, 3, 4])).includes("32-bit_rle_xyze");
	assert refusal(fileOf("#?RADIANCE\n\n-Y 1 +X 1\n", [1, 2, 3, 4])).includes("only 32-bit_rle_rgbe");
	assert refusal(fileOf(HEAD + "+Y 1 +X 1\n", [1, 2, 3, 4])).includes("+Y +X");
	assert refusal(fileOf(HEAD + "-Y 1\n", [1, 2, 3, 4])).includes("no size");
	assert refusal(fileOf(HEAD + "-Y 0 +X 4\n", [1, 2, 3, 4])).includes("no pixels");
	assert refusal(fileOf(HEAD + "-Y 1 +X 20000\n", [1, 2, 3, 4])).includes("16384");
	assert refusal(fileOf(HEAD + "-Y 99999999999999999999 +X 4\n", [1, 2, 3, 4])).includes("16384");
	assert refusal(fileOf(HEAD + "-Y 16384 +X 16384\n", [1, 2, 3, 4])).includes("1 GB");
	assert refusal(fileOf(HEAD + "-Y 9000 +X 4\n", [1, 2, 3, 4])).includes("cut short");
	assert refusal(fileOf(HEAD, [])).includes("no size") || refusal(fileOf(HEAD, [])).includes("cut short");
	assert refusal(fileOf("#?RGBE\nFORMAT=32-bit_rle_rgbe", [])).includes("header");
	assert refusal([1, 2, 3]).includes("not a Radiance");
}

test "a file cut anywhere is refused, and a broken byte never reads past it" {
	const whole = fixture("runs.hdr");
	for (let length: int32 = 0; length < whole.length; length += 7) { assert !decodeHdr(whole[0..length]).ok; }
	for (let at: int32 = 0; at < whole.length; at += 5) {
		let broken = whole.slice();
		broken[at] = (255 - (broken[at] as int32)) as uint8;
		const read = decodeHdr(broken);
		assert !read.ok || read.value.halves.length == read.value.width * read.value.height * 4;
	}
}

test "a float picture is told by its first bytes, and the 8-bit decoder names it" {
	const file = fixture("flat.hdr");
	const format = imageFormatOf(file);
	assert format.ok && format.value == ImageFormat.Hdr;
	assert isHdr(fileOf("#?RGBE\n", [])) && !isHdr(fileOf("#?RAD", []));
	const pixels = decodeImage(file);
	assert !pixels.ok && pixels.error == ImageError.FloatPixels;
}

test "every finite half is its own float and back" {
	for (let i: int32 = 0; i < 65536; i++) {
		if ((i & 0x7C00) == 0x7C00) { continue; }
		const half = i as uint16;
		assert halfOfBits(floatBitsOf(half)) == half;
		assert halfOf(floatOf(half)) == half || i == 0x8000;
	}
}

test "a float goes to the nearest half, ties to the even one, and none is past the largest" {
	assert halfOf(1.0) == 0x3C00 && halfOf(-2.0) == 0xC000 && halfOf(0.0) == 0;
	assert halfOf(1.00048828125) == 0x3C00 && halfOf(1.00146484375) == 0x3C02 && halfOf(1.0005) == 0x3C01;
	assert halfOf(5.9604644775390625e-8) == 1 && halfOf(2.98023223876953125e-8) == 0 && halfOf(0.00006103515625) == 0x0400;
	assert halfOf(65504.0) == 0x7BFF && halfOf(1000000000.0) == 0x7BFF && halfOf(-1000000000.0) == 0xFBFF;
	assert halfOfBits(0x3F800000) == 0x3C00 && halfOfBits(0x3F801000) == 0x3C00 && halfOfBits(0x3F803000) == 0x3C02;
	assert halfOfBits(0x33800000) == 1 && halfOfBits(0x33000000) == 0 && halfOfBits(0x33000001) == 1;
	assert halfOfBits(0x7F800000) == 0x7BFF && halfOfBits(0xFF800000) == 0xFBFF && halfOfBits(0x7FC00000) == 0;
}

test "a colour is encoded past white, and unmultiplied first where it is half clear" {
	const linear: uint16[] = [halfOf(1.0), halfOf(0.5), halfOf(8.0), halfOf(1.0), halfOf(0.25), 0, halfOf(0.5), halfOf(0.5)];
	const drawn = encodedHalves(linear);
	assert Math.abs(floatOf(drawn[0]) - 1.0) < 0.001 && Math.abs(floatOf(drawn[1]) - 0.7354) < 0.001;
	assert Math.abs(floatOf(drawn[2]) - 2.4543) < 0.002;
	assert drawn[4] == drawn[1] && drawn[5] == 0 && Math.abs(floatOf(drawn[6]) - 1.0) < 0.001;
	assert drawn[3] == linear[3] && drawn[7] == linear[7];
}

test "a shrunk float picture is the mean of what each texel covers" {
	const halves: uint16[] = [halfOf(4.0), 0, halfOf(1.0), 0x3C00, 0, halfOf(100.0), halfOf(3.0), 0];
	const one = shrunkHalves(halves, 2, 1, 1, 1);
	assert floatOf(one[0]) == 2.0 && floatOf(one[1]) == 50.0 && floatOf(one[2]) == 2.0 && floatOf(one[3]) == 0.5;
}
