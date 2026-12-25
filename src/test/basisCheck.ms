import { readFile, readFileBytes } from "std/fs";
import { basisCodecs, useBasis } from "../assets/basis";
import { loadImage, releaseImage } from "../assets/imageLoad";
import { imageTexture, release } from "../assets/imageTexture";
import {
	BasisTargets, BlockFormat, BlockImage, Ktx2Codecs, Ktx2Error, decodeKtx2With, describe, readKtx2,
} from "../assets/ktx2";
import { LoadState, settleLoads } from "../loader/load";
import { NO_VIEW } from "../gpu/handles";

// Pictures made for this by basis_universal 2.50 (Babylon.js' basis_encoder.wasm): ETC1S and UASTC, with
// and without alpha, normals as RRRG, mips, sides that are not whole blocks, Zstandard. uastcModes is
// random blocks, a row of 64 for each of the 19 modes. In expected.txt what the format's own transcoder
// makes of each, the same from the builds three.js 61de141 and Babylon.js dafb8b0 ship and from 2.50:
// file, format, sides, levels, and the hash of each level, or of each row of uastcModes.
const FOLDER: string = "tests/fixtures/ktx2/basis/";
const MODES: int32 = 19;

const NOTHING: BasisTargets = { bc7: false, astc4x4: false, etc2: false };
const DESKTOP: BasisTargets = { bc7: true, astc4x4: false, etc2: false };
const PHONE: BasisTargets = { bc7: false, astc4x4: true, etc2: true };

function fixture(name: string): uint8[] {
	const read = readFileBytes(FOLDER + name);
	if (!read.ok) { console.log(`no fixture ${name}`); unreachable; }
	return [...read.value];
}

function digest(bytes: readonly uint8[], from: int32, until: int32): uint32 {
	let sum: uint32 = 0;
	for (let i: int32 = from; i < until; i++) { sum = (sum ^ (bytes[i] as uint32)) * 16777619; }
	return sum;
}

function targetsFor(format: string): BasisTargets {
	return match (format) {
		"Bc7" => DESKTOP,
		"Rgba8" => NOTHING,
		_ => PHONE,
	};
}

function formatNamed(name: string): BlockFormat {
	return match (name) {
		"Bc7" => BlockFormat.Bc7,
		"Astc4x4" => BlockFormat.Astc4x4,
		"Etc2Rgb8" => BlockFormat.Etc2Rgb8,
		"Etc2Rgba8" => BlockFormat.Etc2Rgba8,
		_ => BlockFormat.Rgba8,
	};
}

function levelLength(image: BlockImage, level: int32): int32 {
	const width = Math.max(1, image.width >> level);
	const height = Math.max(1, image.height >> level);
	if (image.format == BlockFormat.Rgba8) { return width * height * 4; }
	return (width + 3) / 4 * ((height + 3) / 4) * (image.format == BlockFormat.Etc2Rgb8 ? 8 : 16);
}

function digests(image: BlockImage, rows: boolean): string {
	const said: string[] = [];
	let at: int32 = 0;
	for (let level: int32 = 0; level < image.levels; level++) {
		const parts: int32 = rows ? MODES : 1;
		const length = levelLength(image, level) / parts;
		for (let part: int32 = 0; part < parts; part++) {
			said.push(`${digest(image.blocks, at, at + length)}`);
			at += length;
		}
	}
	return at == image.blocks.length ? said.join(" ") : `${at} bytes, not ${image.blocks.length}`;
}

test "each picture becomes the blocks and texels Basis Universal's own transcoder gives" {
	const found = readFile(FOLDER + "expected.txt");
	assert found.ok;
	if (!found.ok) { return; }
	const lines = found.value.trim().split("\n");
	assert lines.length == 18;
	let wrong: int32 = 0;
	for (const line of lines) {
		const words = line.split(" ");
		const read = readKtx2(fixture(words[0]), basisCodecs(targetsFor(words[1])));
		if (!read.ok) { console.log(`${words[0]} ${words[1]}: ${read.error.describe()}`); wrong++; continue; }
		const image = read.value;
		assert image.format == formatNamed(words[1]);
		assert `${image.width} ${image.height} ${image.levels}` == words.slice(2, 5).join(" ");
		const said = digests(image, words[0] == "uastcModes.ktx2").split(" ");
		const wanted = words.slice(5);
		assert said.length == wanted.length;
		for (let i: int32 = 0; i < (said.length as int32); i++) {
			if (said[i] == wanted[i]) { continue; }
			console.log(`${words[0]} ${words[1]} part ${i}: ${said[i]}, not ${wanted[i]}`);
			wrong++;
		}
	}
	assert wrong == 0;
}

test "a picture whose sides are not whole blocks comes as texels, whatever the device samples" {
	for (const name of ["etc1sOdd.ktx2", "uastcOdd.ktx2"]) {
		const read = readKtx2(fixture(name), basisCodecs(DESKTOP));
		assert read.ok && read.value.format == BlockFormat.Rgba8;
	}
}

test "UASTC is texels where a device has ETC2 alone, and ETC1S where it has ASTC alone" {
	const uastc = readKtx2(fixture("uastcZstd.ktx2"), basisCodecs({ bc7: false, astc4x4: false, etc2: true }));
	assert uastc.ok && uastc.value.format == BlockFormat.Rgba8;
	const etc1s = readKtx2(fixture("etc1sAlpha.ktx2"), basisCodecs({ bc7: false, astc4x4: true, etc2: false }));
	assert etc1s.ok && etc1s.value.format == BlockFormat.Rgba8;
}

function refusal(file: uint8[], codecs: Ktx2Codecs | null): Ktx2Error | null {
	const read = readKtx2(file, codecs);
	return read.ok ? null : read.error;
}

test "without useBasis a file that needs it is refused by an error that names the call" {
	assert refusal(fixture("etc1sAlpha.ktx2"), null) == Ktx2Error.BasisUniversal;
	assert refusal(fixture("uastcZstd.ktx2"), null) == Ktx2Error.BasisUniversal;
	assert refusal(fixture("bc7Zstd.ktx2"), null) == Ktx2Error.Zstandard;
	assert Ktx2Error.BasisUniversal.describe().includes("useBasis()");
	assert Ktx2Error.Zstandard.describe().includes("useBasis()");
}

function wordAt(file: uint8[], at: int32): int32 {
	return (file[at] as int32) | ((file[at + 1] as int32) << 8) | ((file[at + 2] as int32) << 16);
}

function changed(name: string, at: int32, value: uint8): uint8[] {
	const file = fixture(name);
	file[at] = value;
	return file;
}

test "a broken file is refused by its reason" {
	const codecs = basisCodecs(DESKTOP);
	const modes = fixture("uastcModes.ktx2");
	const firstBlock = wordAt(modes, 80);
	// 0x45 starts no mode, and a block of mode 2 has 30 patterns of the 32 its bits count.
	assert refusal(changed("uastcModes.ktx2", firstBlock, 0x45), codecs) == Ktx2Error.BadBasis;
	const twoSubsets = firstBlock + 2 * 64 * 16;
	assert (modes[twoSubsets] & 31) == 0x1D;
	modes[twoSubsets + 2] = modes[twoSubsets + 2] | 0xF0;
	modes[twoSubsets + 3] = modes[twoSubsets + 3] | 0x01;
	assert refusal(modes, codecs) == Ktx2Error.BadBasis;

	const etc1s = fixture("etc1sAlpha.ktx2");
	const books = wordAt(etc1s, 64);
	assert refusal(changed("etc1sAlpha.ktx2", 44, 0), codecs) == Ktx2Error.UnknownSupercompression;
	assert refusal(changed("etc1sAlpha.ktx2", 51, 1), codecs) == Ktx2Error.BadBasis;
	assert refusal(changed("etc1sAlpha.ktx2", 66, 1), codecs) == Ktx2Error.BadBasis;
	assert refusal(changed("etc1sAlpha.ktx2", books + 6, 1), codecs) == Ktx2Error.BadBasis;
	assert refusal(changed("etc1sAlpha.ktx2", books + 20, 2), codecs) == Ktx2Error.NotFlat;
	assert refusal(changed("etc1sAlpha.ktx2", books + 26, 1), codecs) == Ktx2Error.BadBasis;
	assert refusal(changed("uastcZstd.ktx2", 44, 3), codecs) == Ktx2Error.BadLevel;
	assert refusal(changed("uastcZstd.ktx2", wordAt(fixture("uastcZstd.ktx2"), 80), 0), codecs) == Ktx2Error.BadLevel;
	assert refusal(changed("uastcOdd.ktx2", wordAt(fixture("uastcOdd.ktx2"), 48) + 12, 167), codecs) == Ktx2Error.UnknownFormat;
}

test "a file cut short, or with any byte changed, is read or refused without leaving its bytes" {
	const codecs = basisCodecs(DESKTOP);
	for (const name of ["etc1sNormal.ktx2", "etc1sOdd.ktx2"]) {
		const whole = fixture(name);
		for (let kept: int32 = 0; kept < (whole.length as int32); kept += 13) {
			assert refusal(whole.slice(0, kept), codecs) !== null;
		}
		for (let at: int32 = 80; at < (whole.length as int32); at++) {
			const _read = readKtx2(changed(name, at, whole[at] ^ ((1 << (at % 8)) as uint8)), codecs);
		}
	}
}

test "after useBasis loadImage opens such files, before there is a device as texels" {
	const refused = loadImage(FOLDER + "etc1sOpaque.ktx2");
	try { await refused.loaded; } catch (e) {}
	assert refused.loadState() == LoadState.Failed && refused.error.includes("useBasis()");
	refused.releaseImage();

	useBasis();
	defer decodeKtx2With(null, null);
	const entry = loadImage(FOLDER + "etc1sAlpha.ktx2");
	try { await entry.loaded; } catch (e) {}
	assert entry.loadState() == LoadState.Ready && entry.width == 48 && entry.height == 32;
	const blocks = entry.blocks;
	assert blocks !== null && blocks.format == BlockFormat.Rgba8 && blocks.levels == 6;
	entry.releaseImage();
}

when (voidDummy || (macos && !voidVulkan && !voidGlCore) || (windows && !voidVulkan && !voidGlCore)) {
	import { PixelFormat } from "../gpu/door";
	import { blockFormatOn } from "../gpu/doorGpu.ms";
	import { asView } from "../gpu/texture";
	import { closeTestDevice, openTestDevice } from "./drawHelpers";

	test "a picture is drawn in blocks the device has, or in texels with the mips of its file" {
		openTestDevice();
		defer closeTestDevice();
		useBasis();
		defer decodeKtx2With(null, null);
		for (const name of ["uastcZstd.ktx2", "etc1sOdd.ktx2", "bc7Zstd.ktx2"]) {
			if (name == "bc7Zstd.ktx2" && !blockFormatOn(PixelFormat.Bc7)) { continue; }
			const entry = loadImage(FOLDER + name);
			try { await entry.loaded; } catch (e) {}
			const _left = settleLoads();
			const blocks = entry.blocks;
			assert blocks !== null;
			if (name == "etc1sOdd.ktx2") { assert blocks.format == BlockFormat.Rgba8; }
			if (name == "uastcZstd.ktx2" && blockFormatOn(PixelFormat.Bc7)) { assert blocks.format == BlockFormat.Bc7; }
			const made = imageTexture(entry);
			assert made.ok;
			if (!made.ok) { return; }
			assert made.value.texture.asView() != NO_VIEW &&
				made.value.texture.width == entry.width;
			made.value.release();
			entry.releaseImage();
		}
	}
}
