import { BlockFormat, BlockImage, Ktx2Error, describe, readKtx2 } from "../assets/ktx2";
import { isKtx2 } from "../assets/imageTypes";
import { readFileBytes } from "std/fs";

const FOLDER: string = "tests/fixtures/ktx2/";

function fixture(name: string): uint8[] {
	const read = readFileBytes(FOLDER + name);
	if (!read.ok) { unreachable; }
	return [...read.value];
}

// FNV-1a over the levels, whole image first, as node computed it from the file.
function digest(blocks: readonly uint8[]): uint32 {
	let sum: uint32 = 0;
	for (const byte of blocks) { sum = (sum ^ (byte as uint32)) * 16777619; }
	return sum;
}

function imageOf(file: uint8[]): BlockImage {
	const read = readKtx2(file);
	if (!read.ok) { console.log(read.error.describe()); unreachable; }
	return read.value;
}

function changed(name: string, at: int32, value: uint8): uint8[] {
	let file = fixture(name);
	file[at] = value;
	return file;
}

function refusal(file: uint8[]): Ktx2Error | null {
	const read = readKtx2(file);
	return read.ok ? null : read.error;
}

test "each format of a real encoder is read with its mips, the whole image first" {
	const cases: { name: string; format: BlockFormat; bytes: int32; sum: uint32 }[] = [
		{ name: "gradientBc1.ktx2", format: BlockFormat.Bc1, bytes: 104, sum: 830822117 },
		{ name: "gradientEtc2.ktx2", format: BlockFormat.Etc2Rgb8, bytes: 104, sum: 1010837732 },
		{ name: "gradientBc5.ktx2", format: BlockFormat.Bc5, bytes: 208, sum: 4210108375 },
	];
	for (const one of cases) {
		const image = imageOf(fixture(one.name));
		assert image.format == one.format && image.width == 16 && image.height == 8;
		assert image.levels == 5 && image.blocks.length == one.bytes;
		assert digest(image.blocks) == one.sum;
	}
}

test "ZLIB levels hold the same blocks as plain ones" {
	const plain = imageOf(fixture("gradientBc1.ktx2"));
	const packed = imageOf(fixture("gradientBc1Zlib.ktx2"));
	assert packed.levels == plain.levels && digest(packed.blocks) == digest(plain.blocks);
}

test "an sRGB file is read as its unorm twin, and a chain may stop early" {
	assert imageOf(changed("gradientBc1.ktx2", 12, 134)).format == BlockFormat.Bc1;
	const short = imageOf(changed("gradientBc1.ktx2", 40, 2));
	assert short.levels == 2 && short.blocks.length == 80;
	assert imageOf(changed("gradientBc1.ktx2", 40, 0)).levels == 1;
}

test "a file Void cannot draw is refused by its reason" {
	const whole = fixture("gradientBc1.ktx2");
	assert isKtx2(whole);
	assert refusal([1, 2, 3]) == Ktx2Error.NotKtx2;
	assert refusal(whole.slice(0, 40)) == Ktx2Error.NotKtx2;
	assert refusal(whole.slice(0, 490)) == Ktx2Error.BadLevel;
	assert refusal(whole.slice(0, 150)) == Ktx2Error.BadLevel;
	assert refusal(changed("gradientBc1.ktx2", 12, 0)) == Ktx2Error.BasisUniversal;
	assert refusal(changed("gradientBc1.ktx2", 12, 37)) == Ktx2Error.UnknownFormat;
	assert refusal(changed("gradientBc1.ktx2", 44, 2)) == Ktx2Error.Zstandard;
	assert refusal(changed("gradientBc1.ktx2", 44, 1)) == Ktx2Error.UnknownSupercompression;
	assert refusal(changed("gradientBc1.ktx2", 44, 4)) == Ktx2Error.UnknownSupercompression;
	assert refusal(changed("gradientBc1.ktx2", 36, 6)) == Ktx2Error.NotFlat;
	assert refusal(changed("gradientBc1.ktx2", 20, 15)) == Ktx2Error.BadSize;
	assert refusal(changed("gradientBc1.ktx2", 23, 1)) == Ktx2Error.BadSize;
	assert refusal(changed("gradientBc1.ktx2", 40, 6)) == Ktx2Error.BadLevel;
	assert refusal(changed("gradientBc1.ktx2", 43, 255)) == Ktx2Error.BadLevel;
	assert refusal(changed("gradientBc1.ktx2", 87, 255)) == Ktx2Error.BadLevel;
	assert refusal(changed("gradientBc1Zlib.ktx2", 470, 7)) == Ktx2Error.BadLevel;
}
