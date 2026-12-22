when ((macos && !voidDummy && !voidVulkan && !voidGlCore) || (windows && !voidDummy && !voidVulkan && !voidGlCore)) {
	import { commit } from "../gpu/door";
	import { doorDevice } from "../gpu/doorGpu.ms";
	import { FilterMode, Wrap } from "../gpu/state";
	import { GPUTexture } from "../webgpu/types.ms";
	import "../webgpu/device.ms";
	import { DrawContext, addTexture, releaseTexture } from "../void3d/draw";
	import { drawPendingMips } from "../void3d/mipGeneration";
	import { TextureId, TextureUploadError } from "../void3d/texture";
	import { TextureMipFilter } from "../void3d/textureMip";
	import { closeTestDevice, openTestDevice } from "./drawHelpers";
	import { readBack, readbackBuffer, texelAt } from "./webgpuFixtures";

	const BLACK: uint32 = 0xFF000000;
	const WHITE: uint32 = 0xFFFFFFFF;
	const BLUE: uint32 = 0xFFFF0000;

	// Black and white checks over the top half, blue over the bottom one.
	function halves(width: int32, height: int32): uint32[] {
		const pixels: uint32[] = [];
		for (let y = 0; y < height; y++) {
			for (let x = 0; x < width; x++) {
				pixels.push(y >= height / 2 ? BLUE : (x + y) % 2 == 0 ? BLACK : WHITE);
			}
		}
		return pixels;
	}

	function mipped(context: DrawContext, dataTexels: boolean, width: int32, height: int32): TextureId {
		const added: Result<TextureId, TextureUploadError> = addTexture(context, {
			pixels: halves(width, height), width: width, height: height, filter: FilterMode.Linear,
			wrap: Wrap.Repeat, mipFilter: TextureMipFilter.Linear, dataTexels: dataTexels,
		});
		if (!added.ok) { unreachable; }
		return added.value;
	}

	function levelTexels(context: DrawContext, id: TextureId, level: int32, width: int32, height: int32): Vec<uint8> {
		const owner = context.textures[id.index].texture;
		if (owner === null) { unreachable; }
		const texture: GPUTexture = { id: owner.image };
		const device = doorDevice();
		const read = readbackBuffer(device, 256 * (height as int64));
		const encoder = device.createCommandEncoder();
		encoder.copyTextureToBuffer(
			{ texture: texture, mipLevel: level },
			{ buffer: read, offset: 0, bytesPerRow: 256, rowsPerImage: height },
			{ width: width, height: height, depthOrArrayLayers: 1 },
		);
		device.queue.submit(encoder.finish());
		return readBack(read);
	}

	function red(texel: uint32): int32 { return (texel >> 24) as int32; }

	test "a colour texture's mips average decoded light, a data texture's the stored numbers" {
		openTestDevice();
		defer closeTestDevice();
		const context: DrawContext = DrawContext.withUniformCapacity(0);
		for (const dataTexels of [false, true]) {
			const id: TextureId = mipped(context, dataTexels, 8, 8);
			drawPendingMips(context);
			commit();
			assert context.undrawnMips.length == 0;
			const mean: int32 = dataTexels ? 128 : 188;
			for (let level = 1; level < 3; level++) {
				const side: int32 = 8 >> level;
				const texels: Vec<uint8> = levelTexels(context, id, level, side, side);
				assert Math.abs(red(texelAt(texels, 256, 0, 0)) - mean) <= 1;
				assert Math.abs(red(texelAt(texels, 256, side - 1, side / 2 - 1)) - mean) <= 1;
				assert texelAt(texels, 256, 0, side / 2) == 0x0000FFFF;
			}
		}
	}

	test "the mips of an odd, oblong texture reach one texel and stay opaque" {
		openTestDevice();
		defer closeTestDevice();
		const context: DrawContext = DrawContext.withUniformCapacity(0);
		const id: TextureId = mipped(context, false, 7, 2);
		drawPendingMips(context);
		commit();
		const last: uint32 = texelAt(levelTexels(context, id, 2, 1, 1), 256, 0, 0);
		assert (last & 0xFF) == 0xFF && red(last) > 0;
	}

	test "a texture released before its mips are drawn, its slot taken by one without, draws none" {
		openTestDevice();
		defer closeTestDevice();
		const context: DrawContext = DrawContext.withUniformCapacity(0);
		const gone: TextureId = mipped(context, false, 4, 4);
		assert releaseTexture(context, gone).ok;
		const plain: Result<TextureId, TextureUploadError> = addTexture(context, {
			pixels: halves(4, 4), width: 4, height: 4, filter: FilterMode.Linear, wrap: Wrap.Repeat,
		});
		assert plain.ok && plain.value.index == gone.index;
		drawPendingMips(context);
		commit();
		assert context.undrawnMips.length == 0;
	}
}
