import { TextureData, isWellFormed } from "../void3d/texture";
import {
	TextureGenError,
	MAX_GENERATED_SIZE,
	fromColor,
	genChecker,
	genNoise,
	genDisc,
	defaultCubeFaces,
} from "../void3d/textureGen";
import {
	Channel,
	TextureChannelsError,
	forChannels,
	setChannel,
} from "../void3d/textureChannels";

const WHITE: uint32 = 0xFFFFFFFF;
const BLACK: uint32 = 0xFF000000;

function made(result: Result<TextureData, TextureGenError>): TextureData {
	if (!result.ok) { unreachable; }
	return result.value;
}

function genError(result: Result<TextureData, TextureGenError>): TextureGenError {
	if (result.ok) { unreachable; }
	return result.error;
}

function samePixels(data: TextureData, expected: Readonly<Span<uint32>>): boolean {
	if (!data.isWellFormed() || data.pixels.length != expected.length) { return false; }
	for (let i = 0; i < expected.length; i++) {
		if (data.pixels[i] != expected[i]) { return false; }
	}
	return true;
}

function row(pixels: Readonly<Span<uint32>>, width: int32): TextureData {
	let copy: Vec<uint32> = [];
	for (const pixel of pixels) { copy.push(pixel); }
	const base = made(TextureData.fromColor(0, 1.0));
	return { ...base, pixels: move copy, width: width, height: 1 };
}

test "fromColor packs 0xRRGGBB and a truncated, clamped alpha into one RGBA8 word" {
	assert samePixels(made(TextureData.fromColor(0x112233, 1.0)), [0xFF332211]);
	assert samePixels(made(TextureData.fromColor(0xAA112233, 0.5)), [0x7F332211]);
	assert samePixels(made(TextureData.fromColor(0x112233, 2.0)), [0xFF332211]);
	assert samePixels(made(TextureData.fromColor(0x112233, -1.0)), [0x00332211]);
	assert genError(TextureData.fromColor(0x112233, NaN)) == TextureGenError.BadAlpha;
}

test "genChecker blacks the top-left and bottom-right quarters of a white square" {
	assert samePixels(made(TextureData.genChecker(4)), [
		BLACK, BLACK, WHITE, WHITE,
		BLACK, BLACK, WHITE, WHITE,
		WHITE, WHITE, BLACK, BLACK,
		WHITE, WHITE, BLACK, BLACK,
	]);
	assert samePixels(made(TextureData.genChecker(3)), [
		BLACK, WHITE, WHITE,
		WHITE, BLACK, WHITE,
		WHITE, WHITE, WHITE,
	]);
	assert samePixels(made(TextureData.genChecker(1)), [WHITE]);
}

test "genNoise draws one opaque grey per pixel, column by column, from the seed" {
	assert samePixels(made(TextureData.genNoise(2, 0)), [
		0xFF070707, 0xFF7A7A7A,
		0xFFA8A8A8, 0xFF7F7F7F,
	]);
	const again = made(TextureData.genNoise(8, 99));
	assert samePixels(made(TextureData.genNoise(8, 99)), again.pixels);
	assert !samePixels(made(TextureData.genNoise(8, 100)), again.pixels);
}

test "genDisc keeps the colour where the pixel centre lies inside the unit circle" {
	const c: uint32 = 0x7F332211;
	assert samePixels(made(TextureData.genDisc(4, 0x112233, 0.5)), [
		0, c, c, 0,
		c, c, c, c,
		c, c, c, c,
		0, c, c, 0,
	]);
	assert samePixels(made(TextureData.genDisc(2, 0x112233, 0.5)), [c, c, c, c]);
	const wide = made(TextureData.genDisc(8, 0xFFFFFF, 1.0));
	assert wide.pixels[0] == 0 && wide.pixels[1] == 0 && wide.pixels[2] == WHITE;
	assert wide.pixels[8] == 0 && wide.pixels[9] == WHITE;
}

test "generators refuse a size outside 1 to MAX_GENERATED_SIZE" {
	for (const size of [0, -1, MAX_GENERATED_SIZE + 1]) {
		assert genError(TextureData.genChecker(size)) == TextureGenError.BadSize;
		assert genError(TextureData.genNoise(size, 1)) == TextureGenError.BadSize;
		assert genError(TextureData.genDisc(size, 0, 1.0)) == TextureGenError.BadSize;
	}
	assert genError(TextureData.genDisc(2, 0, NaN)) == TextureGenError.BadAlpha;
}

test "defaultCubeFaces gives six opaque 0x202020 texels for makeCubeImage" {
	assert samePixels(row(defaultCubeFaces(), 6), [
		0xFF202020, 0xFF202020, 0xFF202020,
		0xFF202020, 0xFF202020, 0xFF202020,
	]);
}

test "setChannel copies one source byte per pixel and leaves unset channels zero" {
	const made2 = TextureData.forChannels(2, 1);
	if (!made2.ok) { unreachable; }
	let packed = made2.value;
	const first = row([0x44332211, 0x88776655], 2);
	const second = row([0x0000AA00, 0x0000BB00], 2);
	assert packed.setChannel(Channel.Red, first, Channel.Blue).ok;
	assert packed.setChannel(Channel.Alpha, second, Channel.Green).ok;
	assert samePixels(packed, [0xAA000033, 0xBB000077]);
	assert packed.setChannel(Channel.Red, first, Channel.Red).ok;
	assert samePixels(packed, [0xAA000011, 0xBB000055]);
}

test "channels refuse a bad size and a source of another size" {
	const zero = TextureData.forChannels(0, 4);
	assert !zero.ok && zero.error == TextureChannelsError.BadSize;
	const made3 = TextureData.forChannels(3, 1);
	if (!made3.ok) { unreachable; }
	let packed = made3.value;
	const narrow = row([1, 2], 2);
	const refused = packed.setChannel(Channel.Green, narrow, Channel.Green);
	assert !refused.ok && refused.error == TextureChannelsError.SizeMismatch;
	assert samePixels(packed, [0, 0, 0]);
}
