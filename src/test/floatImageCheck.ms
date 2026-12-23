import { useExr } from "../assets/exr";
import { exrDecoder } from "../assets/exrDecoder";
import { floatOf } from "../assets/hdrHalf";
import { ImageEntry, imageCache, loadImage, releaseImage } from "../assets/imageLoad";
import { ImageTextureError, imageTexture, panoramaTexture, release } from "../assets/imageTexture";
import { LoadEntry, LoadState, settleLoads } from "../loader/load";

const SKY: string = "tests/fixtures/hdr/runs.hdr";
const PLATE: string = "tests/fixtures/exr/zip.exr";
const PICTURE: string = "tests/fixtures/png/alpha2x2.png";

async function settled(entry: LoadEntry): Promise<void> {
	try { await entry.loaded; } catch (e) {}
}

function firstRow(entry: ImageEntry, x: int32): float32 {
	const floats = entry.floats;
	return floats === null ? -1.0 : floatOf(floats.halves[x * 4]);
}

test "an OpenEXR picture asks for useExr by name, and loads once the app called it" {
	assert exrDecoder() === null;
	const early = loadImage(PLATE);
	await settled(early);
	assert early.loadState() == LoadState.Failed && early.error.includes("useExr()");
	early.releaseImage();
	useExr();
	const entry = loadImage(PLATE);
	await settled(entry);
	assert entry.loadState() == LoadState.Ready && entry.width == 37 && entry.height == 35;
	assert entry.byteSize() == 37 * 35 * 8 && entry.pixels.length == 0;
	entry.releaseImage();
}

test "a Radiance picture loads as any image does, and is made smaller where it is asked for at a size" {
	const whole = loadImage(SKY);
	await settled(whole);
	assert whole.loadState() == LoadState.Ready && whole.width == 40 && whole.height == 20;
	assert whole.byteSize() == 40 * 20 * 8;
	assert firstRow(whole, 0) == 0.0 && firstRow(whole, 32) == 0.796875;
	whole.releaseImage();
	const small = loadImage("tests/fixtures/hdr/flat.hdr", { maxWidth: 3 });
	await settled(small);
	assert small.width == 3 && small.height == 2 && small.byteSize() == 3 * 2 * 8;
	small.releaseImage();
	const _evicted: boolean = imageCache().evict(SKY);
	assert imageCache().peek(SKY) === null;
	const over = loadImage(SKY, { maxWidth: 10, maxHeight: 10, fit: "cover" });
	await settled(over);
	assert over.width == 20 && over.height == 10;
	over.releaseImage();
	const broken = loadImage("tests/fixtures/hdr/makeHdr.py");
	await settled(broken);
	assert broken.loadState() == LoadState.Failed && broken.error.includes("Radiance");
	broken.releaseImage();
}

when (voidDummy || (macos && !voidVulkan && !voidGlCore) || (windows && !voidVulkan && !voidGlCore)) {
	import { openTestDevice, closeTestDevice } from "./drawHelpers";
	import { PixelFormat, contextGeneration } from "../gpu/door";
	import { asView, currentView } from "../gpu/texture";
	import { FilterMode, Wrap } from "../gpu/state";
	import { TextureMipFilter } from "../void3d/textureMip";
	import {
		DrawContext, addImageTexture, buryDoomed, closeContext, releaseTexture, textureReady,
	} from "../void3d/draw";
	import { Environment, fromPanorama, close } from "../void3d/environment";
	import { cacheLimits, cachedLimits } from "../webgpu/validate.ms";
	import { sleepAsync } from "std/core/promise";

	async function returned(entry: ImageEntry): Promise<void> {
		while (entry.returning) {
			await sleepAsync(1);
			const _left = settleLoads();
		}
	}

	// The cache keeps a released picture without its pixels, which would come back a frame later.
	function openAlone(): void {
		imageCache().limitIdle(0);
		openTestDevice();
	}

	test "a float picture is one half-float texture as a colour, and another in linear light for an environment" {
		openAlone();
		defer closeTestDevice();
		const entry = loadImage(SKY);
		await settled(entry);
		const colour = imageTexture(entry);
		assert colour.ok;
		if (!colour.ok) { return; }
		assert colour.value.texture.format == PixelFormat.Rgba16f && !colour.value.texture.linear;
		assert entry.floats !== null && !entry.hasContents() && entry.byteSize() == 40 * 20 * 8;
		const early = panoramaTexture(entry);
		assert early.ok && entry.returning;
		if (!early.ok) { return; }
		await returned(entry);
		assert early.value.texture.asView() != 0 && early.value.texture !== colour.value.texture;
		assert early.value.texture.linear && early.value.texture.width == 40 && early.value.texture.height == 20;
		const lit = Environment.fromPanorama(early.value.texture, 8, 8);
		assert lit.ok;
		if (lit.ok) { lit.value.close(); }
		early.value.release();
		colour.value.release();
		entry.releaseImage();
		assert entry.holders == 0;
	}

	test "an 8-bit panorama stays sRGB-encoded" {
		openAlone();
		defer closeTestDevice();
		const entry = loadImage(PICTURE);
		await settled(entry);
		const made = panoramaTexture(entry);
		assert made.ok;
		if (made.ok) {
			assert made.value.texture.format == PixelFormat.Rgba8 && !made.value.texture.linear;
			made.value.release();
		}
		entry.releaseImage();
	}

	test "a panorama longer than the device's textures takes a size it holds, still twice as wide as high" {
		openAlone();
		defer closeTestDevice();
		const limits = cachedLimits();
		cacheLimits({ ...limits, maxTextureDimension2D: 16 });
		defer cacheLimits(limits);
		const entry = loadImage(SKY);
		await settled(entry);
		const made = panoramaTexture(entry);
		assert made.ok;
		if (made.ok) {
			assert made.value.texture.width == 16 && made.value.texture.height == 8 && made.value.texture.linear;
			made.value.release();
		}
		entry.releaseImage();
	}

	test "a device lost after the upload brings a float picture back with its light" {
		openAlone();
		const entry = loadImage(SKY);
		await settled(entry);
		const made = panoramaTexture(entry);
		assert made.ok;
		if (!made.ok) { return; }
		closeTestDevice();
		openAlone();
		defer closeTestDevice();
		assert made.value.texture.asView() != 0 && made.value.texture.width == 1 && !made.value.texture.linear;
		await returned(entry);
		assert made.value.texture.currentView() == 0 && made.value.texture.asView() != 0;
		assert made.value.texture.width == 40 && made.value.texture.linear && made.value.texture.format == PixelFormat.Rgba16f;
		made.value.release();
		entry.releaseImage();
	}

	test "a void3d texture of a float picture has room for its mips" {
		openAlone();
		defer closeTestDevice();
		const context: DrawContext = DrawContext.withUniformCapacity(0);
		const entry = loadImage(SKY);
		await settled(entry);
		const made = addImageTexture(context, entry, FilterMode.Linear, Wrap.Repeat, TextureMipFilter.Linear);
		assert made.ok;
		if (!made.ok) { return; }
		assert context.textureReady(made.value.index) && context.undrawnMips.length == 1;
		const texture = context.textures[made.value.index].texture;
		assert texture !== null && texture.levelsUndrawn && texture.format == PixelFormat.Rgba16f;
		assert releaseTexture(context, made.value).ok;
		const _buried = buryDoomed(context, contextGeneration());
		closeContext(context);
		entry.releaseImage();
	}
}

when (!voidDummy && !voidVulkan && ((macos && !voidGlCore) || (windows && !voidGlCore))) {
	import { commit } from "../gpu/door";
	import { doorDevice } from "../gpu/doorGpu.ms";
	import { Texture, create, uploadHalves } from "../gpu/texture";
	import { halfOf } from "../assets/hdrHalf";
	import "../webgpu/device.ms";
	import { compute } from "../void3d/environment";
	import { drawPendingMips } from "../void3d/mipGeneration";
	import { readBack, readbackBuffer } from "./webgpuFixtures";

	// The red of the first texel of `level`, or of a cube's first face.
	function firstRed(image: uint32, level: int32): float32 {
		const device = doorDevice();
		const read = readbackBuffer(device, 256);
		const encoder = device.createCommandEncoder();
		encoder.copyTextureToBuffer(
			{ texture: { id: image }, mipLevel: level },
			{ buffer: read, offset: 0, bytesPerRow: 256, rowsPerImage: 1 },
			{ width: 1, height: 1, depthOrArrayLayers: 1 },
		);
		device.queue.submit(encoder.finish());
		const bytes = readBack(read);
		return floatOf(((bytes[0] as int32) | ((bytes[1] as int32) << 8)) as uint16);
	}

	test "an even linear sky of 4 lights every direction with 4, not with 4 decoded as a colour" {
		openAlone();
		defer closeTestDevice();
		const halves: uint16[] = [];
		for (let i: int32 = 0; i < 32 * 16; i++) { for (const value of [4.0, 2.0, 1.0, 1.0]) { halves.push(halfOf(value as float32)); } }
		const sky: Texture = Texture.create(32, 16, null);
		assert sky.uploadHalves(halves, { width: 32, height: 16 }, 1, true).ok;
		const lit = Environment.fromPanorama(sky, 8, 8);
		assert lit.ok;
		if (!lit.ok) { return; }
		lit.value.compute();
		commit();
		assert Math.abs(firstRed(lit.value.env.image, 0) - 4.0) < 0.05;
		assert Math.abs(firstRed(lit.value.diffuse.image, 0) - 4.0) < 0.1;
		lit.value.close();
	}

	test "the mips of a float picture keep light brighter than white" {
		openAlone();
		defer closeTestDevice();
		const context: DrawContext = DrawContext.withUniformCapacity(0);
		const entry = loadImage("tests/fixtures/hdr/flat.hdr");
		await settled(entry);
		const made = addImageTexture(context, entry, FilterMode.Linear, Wrap.Clamp, TextureMipFilter.Linear);
		assert made.ok;
		if (!made.ok) { return; }
		const texture = context.textures[made.value.index].texture;
		if (texture === null) { unreachable; }
		drawPendingMips(context);
		commit();
		assert firstRed(texture.image, 2) > 2.0;
		assert releaseTexture(context, made.value).ok;
		const _buried = buryDoomed(context, contextGeneration());
		closeContext(context);
		entry.releaseImage();
	}
}
