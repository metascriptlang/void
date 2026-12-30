import { ImageEntry, imageCache, loadImage, prefetchImages, releaseImage } from "../assets/imageLoad";
import { LoadState, settleLoads, whenSettled } from "../loader/load";
import { imageTexture, release, ImageTextureError } from "../assets/imageTexture";

import { Buffer } from "std/core/buffer";
import { sleepAsync } from "std/core/promise";
import { copyFile, remove, removeAll } from "std/fs";
import { claimScratch } from "../shader/cacheScratch";
import { createObjectURL, fileCache, loadFile, releaseFile, revokeObjectURL } from "../loader/file";
import { shrunk, within } from "../assets/shrink";
import { settled } from "./loadHelpers";
import { NO_IMAGE, NO_VIEW } from "../gpu/handles";

const FIXTURE = "tests/fixtures/png/alpha2x2.png";
// 16 by 4.
const WIDE = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAABAAAAAECAYAAACHtL/sAAAAE0lEQVR42mM4kWL0nxLMMPQNAADFmJdBRisMdwAAAABJRU5ErkJggg==";

test "loadImage reads a file into a ready entry with its own size and pixels" {
	const entry = loadImage(FIXTURE);
	await settled(entry);
	assert entry.loadState() == LoadState.Ready;
	assert entry.width == 2 && entry.height == 2;
	assert entry.pixels[1] == (0x8000FF00 as uint32);
	assert entry.pixels[3] == (0x001E140A as uint32);
	entry.releaseImage();
}

test "loadImage of the same URL returns the same entry while one holder keeps it" {
	const first = loadImage(FIXTURE);
	await settled(first);
	const second = loadImage(FIXTURE);
	await settled(second);
	assert first === second && first.holders == 2;
	second.releaseImage();
	assert loadImage(FIXTURE) === first;
	first.releaseImage();
	first.releaseImage();
}

test "an image nobody holds stays for a later load until the idle limit frees it" {
	const limit = imageCache().idleLimit;
	defer imageCache().limitIdle(limit);
	const idle = loadImage(FIXTURE);
	await settled(idle);
	idle.releaseImage();
	assert loadImage(FIXTURE) === idle && idle.pixels.length == 4;
	idle.releaseImage();
	imageCache().limitIdle(0);
	assert idle.pixels.length == 0;
}

test "with no idle limit the last release frees the pixels and a later load reads the file again" {
	const limit = imageCache().idleLimit;
	defer imageCache().limitIdle(limit);
	imageCache().limitIdle(0);
	const entry = loadImage(FIXTURE);
	await settled(entry);
	entry.releaseImage();
	assert entry.holders == 0 && entry.pixels.length == 0;
	const again = loadImage(FIXTURE);
	await settled(again);
	assert again !== entry && again.loadState() == LoadState.Ready && again.pixels.length == 4;
	again.releaseImage();
}

test "a prefetched URL is the entry a later loadImage returns until the prefetch lets go" {
	const url = "tests/fixtures/png/cardBack22.png";
	const prefetched = prefetchImages([url]);
	const entry = loadImage(url);
	await settled(entry);
	assert entry === prefetched[0] && entry.loadState() == LoadState.Ready;
	entry.releaseImage();
	assert loadImage(url) === entry;
	entry.releaseImage();
	prefetched[0].releaseImage();
	assert entry.holders == 0;
}

test "evicting an image still on its way makes the next load fetch it again" {
	const first = loadImage(FIXTURE);
	const file = fileCache().peek(FIXTURE);
	assert file !== null && imageCache().evict(FIXTURE);
	const second = loadImage(FIXTURE);
	const again = fileCache().peek(FIXTURE);
	assert second !== first && again !== null && again !== file;
	await settled(first);
	await settled(second);
	assert first.pixels.length == 4 && second.pixels.length == 4;
	first.releaseImage();
	second.releaseImage();
}

test "evicting an image sends the next load to the file and leaves its holders the one they have" {
	const held = loadImage(FIXTURE);
	await settled(held);
	assert imageCache().peek(FIXTURE)! === held && imageCache().evict(FIXTURE);
	const fresh = loadImage(FIXTURE);
	await settled(fresh);
	assert fresh !== held && held.pixels.length == 4 && fresh.loadState() == LoadState.Ready;
	held.releaseImage();
	assert held.pixels.length == 0 && imageCache().peek(FIXTURE)! === fresh;
	fresh.releaseImage();
}

test "an image loads from a data: URL as from a path" {
	const file = loadFile(FIXTURE);
	await settled(file);
	const bytes = file.bytes();
	const spelled = loadImage("data:image/png;base64," + bytes.toStringEncoded("base64", 0.0, bytes.length as float64));
	await settled(spelled);
	assert spelled.state == LoadState.Ready && spelled.width == 2 && spelled.pixels[1] == (0x8000FF00 as uint32);
	spelled.releaseImage();
	releaseFile(file);
}

test "a KTX2 file of Basis Universal fails with what to do about it" {
	const file = loadFile("tests/fixtures/ktx2/gradientBc1.ktx2");
	await settled(file);
	const bytes: uint8[] = [...file.bytes()];
	bytes[12] = 0;
	const entry = loadImage(createObjectURL(Buffer.from(bytes)));
	await settled(entry);
	assert entry.loadState() == LoadState.Failed && entry.error.includes("Basis Universal");
	revokeObjectURL(entry.url);
	entry.releaseImage();
	releaseFile(file);
}

test "loadImage of a missing file is a failed entry that names why" {
	const entry = loadImage("tests/fixtures/png/missing.png");
	await settled(entry);
	assert entry.loadState() == LoadState.Failed;
	assert entry.error.length > 0;
	const texture = imageTexture(entry);
	assert !texture.ok && texture.error == ImageTextureError.Failed;
	entry.releaseImage();
}

when (voidDummy || (macos && !voidVulkan && !voidGlCore) || (windows && !voidVulkan && !voidGlCore)) {
	import { openTestDevice, closeTestDevice } from "./drawHelpers";
	import { closeAlone, openAlone } from "./imageHelpers";
	import { PixelFormat } from "../gpu/door";
	import { blockFormatOn } from "../gpu/doorGpu.ms";
	import { textureVariant } from "../assets/textureVariant";
	import {
		DrawContext, addImageTexture, addTexture, buryDoomed, closeContext, imagesArrived, rebuildTextures, releaseTexture, takeArrivedImages,
		textureReady,
	} from "../void3d/draw";
	import { TextureUploadError } from "../void3d/texture";
	import { FilterMode, Wrap } from "../gpu/state";
	import { asView, currentView } from "../gpu/texture";
	import { cacheLimits, cachedLimits } from "../webgpu/validate.ms";
	import { hasDevice } from "../gpu/feature";
	import { TextureMipFilter } from "../void3d/textureMip";
	import { contextGeneration, liveImages } from "../gpu/door";
	import { Renderer, RENDERER_UNIFORM_LENGTH, create, needsFrame } from "../void3d/renderer";

	test "a void3d texture of an entry holds the entry until the texture's last holder lets go" {
		openAlone();
		defer closeAlone();
		const context: DrawContext = DrawContext.withUniformCapacity(0);
		const entry = loadImage(FIXTURE);
		await settled(entry);
		const made = addImageTexture(context, entry, FilterMode.Nearest, Wrap.Clamp);
		assert made.ok && entry.holders == 2;
		entry.releaseImage();
		assert entry.holders == 1 && entry.pixels.length == 0;
		if (made.ok) { assert releaseTexture(context, made.value).ok; }
		assert entry.holders == 1;
		const _buried = buryDoomed(context, contextGeneration());
		assert entry.holders == 0;
		const missing = loadImage("tests/fixtures/png/missing.png");
		await settled(missing);
		const refused = addImageTexture(context, missing, FilterMode.Nearest, Wrap.Clamp);
		assert !refused.ok && refused.error == TextureUploadError.ImageFailed && missing.holders == 1;
		missing.releaseImage();
		closeContext(context);
	}

	test "a renderer that skips unchanged frames draws one when an image arrives" {
		openAlone();
		defer closeAlone();
		const context: DrawContext = DrawContext.withUniformCapacity(RENDERER_UNIFORM_LENGTH);
		const created = Renderer.create(context);
		assert created.ok;
		if (!created.ok) { return; }
		const core = created.value;
		const slow = new SlowImage("slow frame");
		const made = addImageTexture(context, slow, FilterMode.Nearest, Wrap.Clamp);
		assert made.ok;
		core.changed = false;
		core.generation = contextGeneration();
		assert !core.needsFrame();
		slow.arrives = LoadState.Ready;
		assert core.needsFrame();
		takeArrivedImages(context);
		assert !core.needsFrame();
	}

	test "a texture read one way larger and another smaller has a sampler of both filters" {
		openAlone();
		defer closeAlone();
		const context: DrawContext = DrawContext.withUniformCapacity(0);
		const same = addTexture(context, {
			pixels: [0xFFFFFFFF as uint32], width: 1, height: 1, filter: FilterMode.Linear, wrap: Wrap.Repeat,
		});
		assert same.ok && context.mipSamplers.length == 0;
		const apart = addTexture(context, {
			pixels: [0xFFFFFFFF as uint32], width: 1, height: 1, filter: FilterMode.Linear,
			minFilter: FilterMode.Nearest, wrap: Wrap.Repeat,
		});
		assert apart.ok && context.mipSamplers.length == 1;
		const sampling = context.mipSamplers[0].sampling;
		assert sampling.magFilter == FilterMode.Linear && sampling.minFilter == FilterMode.Nearest;
		if (same.ok) { assert releaseTexture(context, same.value).ok; }
		if (apart.ok) { assert releaseTexture(context, apart.value).ok; }
		closeContext(context);
	}

	class SlowImage extends ImageEntry {
		arrives: LoadState = LoadState.Pending;

		constructor(url: string) {
			super(url);
			this.holders = 1;
		}

		settle(): void {
			if (this.arrives == LoadState.Pending) { return; }
			this.state = this.arrives;
			this.width = 2;
			this.height = 1;
			this.pixels = [0xFFFFFFFF as uint32, 0xFF0000FF as uint32];
		}
	}

	test "a void3d texture of a pending image is not drawable until the image arrives" {
		openAlone();
		defer closeAlone();
		const context: DrawContext = DrawContext.withUniformCapacity(0);
		const slow = new SlowImage("slow");
		const made = addImageTexture(context, slow, FilterMode.Nearest, Wrap.Clamp);
		assert made.ok;
		if (!made.ok) { return; }
		takeArrivedImages(context);
		assert !imagesArrived(context) && !context.textureReady(made.value.index);
		slow.arrives = LoadState.Ready;
		assert imagesArrived(context) && !context.textureReady(made.value.index);
		takeArrivedImages(context);
		assert !imagesArrived(context) && context.textureReady(made.value.index);
		assert releaseTexture(context, made.value).ok;
		const _buried = buryDoomed(context, contextGeneration());
		assert slow.holders == 1;
		slow.releaseImage();
		closeContext(context);
	}

	test "the same image with the same sampling is one void3d texture, held once per call" {
		openAlone();
		defer closeAlone();
		const context: DrawContext = DrawContext.withUniformCapacity(0);
		const entry = loadImage(FIXTURE);
		await settled(entry);
		const before = liveImages();
		const first = addImageTexture(context, entry, FilterMode.Nearest, Wrap.Clamp);
		const second = addImageTexture(context, entry, FilterMode.Nearest, Wrap.Clamp);
		const smooth = addImageTexture(context, entry, FilterMode.Linear, Wrap.Clamp);
		assert first.ok && second.ok && smooth.ok;
		if (!first.ok || !second.ok || !smooth.ok) { return; }
		assert first.value == second.value && first.value != smooth.value;
		assert liveImages() == before + 1 && entry.holders == 3;
		assert releaseTexture(context, first.value).ok && context.textureReady(second.value.index);
		assert releaseTexture(context, second.value).ok && context.textureReady(smooth.value.index);
		assert releaseTexture(context, smooth.value).ok;
		const _buried = buryDoomed(context, contextGeneration());
		assert entry.holders == 1;
		entry.releaseImage();
		closeContext(context);
	}

	test "void2d and void3d draw one GPU image of an entry, which stays while the entry is idle" {
		openAlone();
		defer closeAlone();
		imageCache().limitIdle(1048576);
		const before = liveImages();
		const context: DrawContext = DrawContext.withUniformCapacity(0);
		const entry = loadImage(FIXTURE);
		await settled(entry);
		const flat = imageTexture(entry);
		const deep = addImageTexture(context, entry, FilterMode.Nearest, Wrap.Clamp);
		assert flat.ok && deep.ok;
		if (!flat.ok || !deep.ok) { return; }
		const image = flat.value.texture.image;
		assert image != NO_IMAGE && liveImages() == before + 1 && !entry.hasContents();
		flat.value.release();
		assert releaseTexture(context, deep.value).ok;
		closeContext(context);
		entry.releaseImage();
		assert entry.holders == 0 && liveImages() == before + 1;
		const again = loadImage(FIXTURE);
		const mounted = imageTexture(again);
		assert again === entry && mounted.ok;
		if (!mounted.ok) { return; }
		assert mounted.value.texture.currentView() != NO_VIEW &&
			mounted.value.texture.image == image;
		mounted.value.release();
		again.releaseImage();
		imageCache().limitIdle(0);
		assert liveImages() == before;
	}

	test "a loaded image is mounted in 2D and 3D before there is a device, and drawn once there is one" {
		assert !hasDevice();
		const context: DrawContext = DrawContext.withUniformCapacity(0);
		const entry = loadImage("tests/fixtures/png/cardBack22.png");
		await settled(entry);
		const flat = imageTexture(entry);
		const deep = addImageTexture(context, entry, FilterMode.Nearest, Wrap.Clamp);
		assert flat.ok && deep.ok;
		if (!flat.ok || !deep.ok) { return; }
		assert flat.value.texture.width == entry.width && entry.hasContents() && imagesArrived(context);
		openAlone();
		defer closeAlone();
		assert flat.value.texture.asView() != NO_VIEW && flat.value.texture.width == entry.width;
		takeArrivedImages(context);
		assert context.textureReady(deep.value.index) && !entry.hasContents();
		flat.value.release();
		assert releaseTexture(context, deep.value).ok;
		closeContext(context);
		entry.releaseImage();
	}

	async function returned(entry: ImageEntry): Promise<void> {
		for (let i = 0; i < 2000 && entry.returning; i++) { await sleepAsync(1); }
	}

	test "a picture mounted while it loads is drawn once it arrives, though the app never settles loads" {
		openAlone();
		defer closeAlone();
		const entry = loadImage(FIXTURE);
		const flat = imageTexture(entry);
		assert flat.ok && entry.state == LoadState.Pending;
		if (!flat.ok) { return; }
		for (let i = 0; i < 2000 && flat.value.texture.width == 1; i++) { await sleepAsync(1); }
		assert flat.value.texture.width == 2 && flat.value.texture.asView() != NO_VIEW &&
			!entry.hasContents();
		flat.value.release();
		entry.releaseImage();
	}

	test "a picture asked for with mips after its pixels went loads again, and the one without stays drawn" {
		openAlone();
		defer closeAlone();
		const context: DrawContext = DrawContext.withUniformCapacity(0);
		const entry = loadImage(FIXTURE);
		await settled(entry);
		const plain = addImageTexture(context, entry, FilterMode.Linear, Wrap.Clamp);
		const mapped = addImageTexture(context, entry, FilterMode.Linear, Wrap.Clamp, TextureMipFilter.Linear);
		assert plain.ok && mapped.ok;
		if (!plain.ok || !mapped.ok) { return; }
		assert entry.returning && entry.loadState() == LoadState.Ready && !imagesArrived(context);
		assert context.textureReady(plain.value.index) && !context.textureReady(mapped.value.index);
		await returned(entry);
		assert imagesArrived(context) && context.textureReady(plain.value.index);
		takeArrivedImages(context);
		assert context.textureReady(mapped.value.index) && context.undrawnMips.length == 1 && context.awaitedImages.length == 0;
		assert releaseTexture(context, plain.value).ok && releaseTexture(context, mapped.value).ok;
		entry.releaseImage();
		closeContext(context);
	}

	test "a device lost after the upload loads the file again, and what is gone by then is named" {
		openAlone();
		defer closeAlone();
		const lasting = loadImage(FIXTURE);
		const scratch = claimScratch("out/imageLoadCheck", "device");
		assert scratch != "";
		const path = `${scratch}/lost.png`;
		assert copyFile(FIXTURE, path).ok;
		const leaving = loadImage(path);
		await settled(lasting);
		await settled(leaving);
		const context: DrawContext = DrawContext.withUniformCapacity(0);
		const flat = imageTexture(lasting);
		const deep = addImageTexture(context, lasting, FilterMode.Nearest, Wrap.Clamp);
		const gone = addImageTexture(context, leaving, FilterMode.Nearest, Wrap.Clamp);
		assert flat.ok && deep.ok && gone.ok;
		if (!flat.ok || !deep.ok || !gone.ok) { return; }
		assert remove(path).ok && removeAll(scratch).ok;
		closeTestDevice();
		openTestDevice();
		assert rebuildTextures(context) == 0 && !context.textureReady(deep.value.index);
		assert flat.value.texture.asView() != NO_VIEW && flat.value.texture.width == 1;
		await returned(lasting);
		await returned(leaving);
		takeArrivedImages(context);
		assert context.textureReady(deep.value.index) && flat.value.texture.asView() != NO_VIEW;
		assert flat.value.texture.width == lasting.width && lasting.loadState() == LoadState.Ready;
		assert leaving.loadState() == LoadState.Failed && leaving.error.includes("lost with the device");
		assert !context.textureReady(gone.value.index) && context.awaitedImages.length == 0;
		flat.value.release();
		assert releaseTexture(context, deep.value).ok && releaseTexture(context, gone.value).ok;
		closeContext(context);
		lasting.releaseImage();
		leaving.releaseImage();
	}

	test "a void2d texture of a pending image is one clear texel until the image arrives" {
		openAlone();
		defer closeAlone();
		const slow = new SlowImage("slow 2d");
		const broken = new SlowImage("broken 2d");
		const made = imageTexture(slow);
		const clear = imageTexture(broken);
		assert made.ok && clear.ok;
		if (!made.ok || !clear.ok) { return; }
		const texture = made.value.texture;
		const placeholder = texture.asView();
		assert placeholder != NO_VIEW && texture.width == 1 && slow.holders == 2;
		slow.arrives = LoadState.Ready;
		broken.arrives = LoadState.Failed;
		assert texture.asView() == placeholder;
		assert settleLoads() == 0;
		assert texture.currentView() == NO_VIEW && texture.width == 2 && texture.height == 1;
		assert texture.asView() != NO_VIEW;
		assert clear.value.texture.width == 1 && clear.value.texture.asView() != NO_VIEW;
		made.value.release();
		clear.value.release();
		assert slow.holders == 1 && broken.holders == 1;
		slow.releaseImage();
		broken.releaseImage();
	}

	test "a failed or released image leaves its slot waiting for nothing" {
		openAlone();
		defer closeAlone();
		const context: DrawContext = DrawContext.withUniformCapacity(0);
		const broken = new SlowImage("broken");
		const unseen = new SlowImage("unseen");
		const made = addImageTexture(context, broken, FilterMode.Nearest, Wrap.Clamp);
		const letGo = addImageTexture(context, unseen, FilterMode.Nearest, Wrap.Clamp);
		assert made.ok && letGo.ok;
		if (!made.ok || !letGo.ok) { return; }
		assert releaseTexture(context, letGo.value).ok;
		const _buried = buryDoomed(context, contextGeneration());
		assert unseen.holders == 1;
		const reused = loadImage(FIXTURE);
		await settled(reused);
		const again = addImageTexture(context, reused, FilterMode.Nearest, Wrap.Clamp);
		assert again.ok && again.value.index == letGo.value.index;
		broken.arrives = LoadState.Failed;
		unseen.arrives = LoadState.Ready;
		takeArrivedImages(context);
		assert context.awaitedImages.length == 0 && !context.textureReady(made.value.index);
		assert context.textureReady(letGo.value.index);
		assert releaseTexture(context, made.value).ok && releaseTexture(context, again.value).ok;
		unseen.releaseImage();
		reused.releaseImage();
		closeContext(context);
		broken.releaseImage();
	}

	test "a picture longer than the device's textures is drawn smaller and measured at its own size" {
		openAlone();
		defer closeAlone();
		cacheLimits({ ...cachedLimits(), maxTextureDimension2D: 16 });
		const url = "tests/fixtures/png/cardBack22.png";
		const entry = loadImage(url);
		const early = imageTexture(entry);
		await settled(entry);
		const _left = settleLoads();
		const late = imageTexture(entry);
		assert early.ok && late.ok && entry.width > 16;
		if (!early.ok || !late.ok) { return; }
		for (const made of [early.value, late.value]) {
			assert made.texture.asView() != NO_VIEW;
			assert made.texture.width == entry.width && made.texture.height == entry.height;
			made.release();
		}
		const context: DrawContext = DrawContext.withUniformCapacity(0);
		const mapped = addImageTexture(context, entry, FilterMode.Linear, Wrap.Clamp, TextureMipFilter.Linear);
		assert mapped.ok;
		if (!mapped.ok) { return; }
		await returned(entry);
		takeArrivedImages(context);
		const data = context.textureData[mapped.value.index];
		assert Math.max(data.width, data.height) == 16 && context.textureReady(mapped.value.index);
		assert releaseTexture(context, mapped.value).ok;
		closeContext(context);
		entry.releaseImage();
	}

	const BLOCKS = "tests/fixtures/ktx2/gradientBc1Zlib.ktx2";

	test "a KTX2 file is an image of its own blocks and mips, drawn by void2d and void3d" {
		openAlone();
		defer closeAlone();
		const entry = loadImage(BLOCKS);
		const early = imageTexture(entry);
		await settled(entry);
		const _left = settleLoads();
		assert entry.state == LoadState.Ready && entry.width == 16 && entry.height == 8 && entry.pixels.length == 0;
		assert entry.byteSize() == 104;
		const late = imageTexture(entry);
		assert early.ok && late.ok;
		if (!early.ok || !late.ok) { return; }
		for (const made of [early.value, late.value]) {
			assert made.texture.asView() != NO_VIEW && made.texture.width == 16;
			made.release();
		}
		const context: DrawContext = DrawContext.withUniformCapacity(0);
		const mapped = addImageTexture(context, entry, FilterMode.Linear, Wrap.Clamp, TextureMipFilter.Linear);
		assert mapped.ok;
		if (!mapped.ok) { return; }
		assert context.textureReady(mapped.value.index) && context.undrawnMips.length == 0;
		assert releaseTexture(context, mapped.value).ok;
		closeContext(context);
		entry.releaseImage();
		assert entry.holders == 0;
	}

	test "blocks longer than the device's textures are refused by name, and one that was pending stays clear" {
		openAlone();
		defer closeAlone();
		cacheLimits({ ...cachedLimits(), maxTextureDimension2D: 8 });
		const entry = loadImage(BLOCKS);
		const early = imageTexture(entry);
		await settled(entry);
		const _left = settleLoads();
		const late = imageTexture(entry);
		assert !late.ok && late.error == ImageTextureError.TooLarge;
		assert early.ok;
		if (!early.ok) { return; }
		assert early.value.texture.asView() != NO_VIEW && early.value.texture.width == 1;
		early.value.release();
		const context: DrawContext = DrawContext.withUniformCapacity(0);
		const mapped = addImageTexture(context, entry, FilterMode.Linear, Wrap.Clamp);
		assert !mapped.ok && mapped.error == TextureUploadError.BadSize;
		const _buried = buryDoomed(context, contextGeneration());
		assert entry.holders == 1;
		closeContext(context);
		entry.releaseImage();
	}

	test "a device without a family of blocks refuses it by name, and textureVariant picks one it has" {
		openAlone();
		defer closeAlone();
		const entry = loadImage("tests/fixtures/ktx2/gradientEtc2.ktx2");
		await settled(entry);
		const made = imageTexture(entry);
		if (blockFormatOn(PixelFormat.Etc2Rgb8)) {
			assert made.ok;
			if (made.ok) { made.value.release(); }
		} else {
			assert !made.ok && made.error == ImageTextureError.FormatNotSupported;
		}
		entry.releaseImage();
		assert textureVariant({ other: "wall.webp" }) == "wall.webp";
		assert textureVariant({ bc: "wall.bc", other: "wall.webp" }) == (blockFormatOn(PixelFormat.Bc1) ? "wall.bc" : "wall.webp");
		assert textureVariant({ etc2: "wall.etc2", other: "wall.webp" }) == (blockFormatOn(PixelFormat.Etc2Rgb8) ? "wall.etc2" : "wall.webp");
	}

	test "an image texture of an entry draws its view and releases the entry with itself" {
		openAlone();
		defer closeAlone();
		const entry = loadImage(FIXTURE);
		await settled(entry);
		const made = imageTexture(entry);
		assert made.ok;
		if (!made.ok) { return; }
		assert made.value.texture.currentView() != NO_VIEW && entry.holders == 2;
		entry.releaseImage();
		made.value.release();
		assert entry.holders == 0;
	}
}

test "a phone's picture loads standing, as a browser shows it" {
	const phone = loadImage("tests/fixtures/jpeg/phoneOnSide.jpg");
	await settled(phone);
	assert phone.width == 16 && phone.height == 24;
	const corner = phone.pixels[4 * 16 + 4];
	assert (corner & 255) > 200 && ((corner >> 8) & 255) > 200 && ((corner >> 16) & 255) < 60;
	phone.releaseImage();
}

test "a shrunk picture is the mean of what each texel covers, and a clear texel's colour stays hidden" {
	const red: uint32 = 0xFF0000FF;
	const blue: uint32 = 0xFFFF0000;
	const clearGreen: uint32 = 0x0000FF00;
	assert shrunk([red, blue, blue, red], 4, 1, 2, 1)[0] == (0xFF800080 as uint32);
	assert shrunk([red, clearGreen], 2, 1, 1, 1)[0] == (0x800000FF as uint32);
	const thirds = shrunk([red, red, blue], 3, 1, 2, 1);
	assert thirds[0] == red && thirds[1] == (0xFFAA0055 as uint32);
	assert shrunk([clearGreen, clearGreen], 1, 2, 1, 1)[0] == (0 as uint32);
}

test "whenSettled runs at once for an entry that is already settled, and nothing stays awaited" {
	const entry = loadImage(FIXTURE);
	await settled(entry);
	let heard = 0;
	entry.whenSettled((): void => { heard++; });
	assert heard == 1;
	assert settleLoads() == 0 && heard == 1;
	entry.releaseImage();
}

test "an image asked for at a size is an entry of its own, no longer than it and never enlarged" {
	imageCache().clearIdle();
	const small = loadImage(FIXTURE, { maxWidth: 1 });
	const large = loadImage(FIXTURE, { maxWidth: 64, maxHeight: 64 });
	const whole = loadImage(FIXTURE);
	await settled(small);
	await settled(large);
	await settled(whole);
	assert small.width == 1 && small.height == 1 && small.pixels.length == 1 && small.byteSize() == 4;
	assert large !== whole && large.width == 2 && large.height == 2;
	assert loadImage(FIXTURE, { maxWidth: 1 }) === small && small.holders == 2;
	small.releaseImage();
	assert loadImage(FIXTURE, { maxHeight: 1 }) === whole && whole.holders == 2;
	whole.releaseImage();
	assert imageCache().evict(FIXTURE);
	const again = loadImage(FIXTURE, { maxWidth: 1 });
	assert again !== small;
	await settled(again);
	assert again.width == 1;
	for (const entry of [small, large, whole, again]) { entry.releaseImage(); }
}

test "a picture is fitted within either side, keeps its shape and never vanishes" {
	const cases: int32[][] = [
		[4000, 3000, 400, 0, 400, 300], [4000, 3000, 0, 300, 400, 300], [4000, 3000, 400, 100, 133, 100],
		[3000, 4000, 400, 400, 300, 400], [100, 50, 400, 400, 100, 50], [20000, 1, 100, 0, 100, 1], [7, 7, 0, 0, 7, 7],
	];
	for (const [width, height, maxWidth, maxHeight, wide, high] of cases) {
		const size = within(width, height, maxWidth, maxHeight, false);
		assert size.width == wide && size.height == high;
	}
}

test "a picture that covers a box is the smallest of its shape that fills it, and is never enlarged" {
	const cases: int32[][] = [
		[4000, 1000, 400, 400, 1600, 400], [1000, 4000, 400, 400, 400, 1600], [4000, 3000, 400, 300, 400, 300],
		[200, 100, 400, 400, 200, 100], [4000, 100, 400, 400, 4000, 100], [4000, 3000, 400, 0, 400, 300],
		[4000, 3000, 0, 300, 400, 300], [7, 7, 0, 0, 7, 7],
	];
	for (const [width, height, maxWidth, maxHeight, wide, high] of cases) {
		const size = within(width, height, maxWidth, maxHeight, true);
		assert size.width == wide && size.height == high;
	}
}

test "an image that covers a box and one that fits inside it are two entries" {
	const inside = loadImage(WIDE, { maxWidth: 4, maxHeight: 2 });
	const over = loadImage(WIDE, { maxWidth: 4, maxHeight: 2, fit: "cover" });
	const across = loadImage(WIDE, { maxWidth: 4, fit: "cover" });
	for (const entry of [inside, over, across]) { await settled(entry); }
	assert inside.width == 4 && inside.height == 1 && over.width == 8 && over.height == 2;
	assert across !== inside && across.width == 4 && across.height == 1;
	assert loadImage(WIDE, { maxWidth: 4, maxHeight: 2, fit: "contain" }) === inside;
	inside.releaseImage();
	for (const entry of [inside, over, across]) { entry.releaseImage(); }
}
