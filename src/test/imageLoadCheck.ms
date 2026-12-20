import { limitIdleImages, loadImage, prefetchImages, releaseImage } from "../assets/imageLoad";
import { LoadState, settleLoads, whenSettled } from "../loader/load";
import { imageTexture, release, ImageTextureError } from "../assets/imageTexture";

const FIXTURE = "tests/fixtures/png/alpha2x2.png";

test "loadImage reads a file into a ready entry with its own size and pixels" {
	const entry = loadImage(FIXTURE);
	assert entry.loadState() == LoadState.Ready;
	assert entry.width == 2 && entry.height == 2;
	assert entry.pixels[1] == (0x8000FF00 as uint32);
	assert entry.pixels[3] == (0x001E140A as uint32);
	entry.releaseImage();
}

test "loadImage of the same URL returns the same entry while one holder keeps it" {
	const first = loadImage(FIXTURE);
	const second = loadImage(FIXTURE);
	assert first === second && first.holders == 2;
	second.releaseImage();
	assert loadImage(FIXTURE) === first;
	first.releaseImage();
	first.releaseImage();
}

test "an image nobody holds stays for a later load until the idle limit frees it" {
	const idle = loadImage(FIXTURE);
	idle.releaseImage();
	assert loadImage(FIXTURE) === idle && idle.pixels.length == 4;
	idle.releaseImage();
	limitIdleImages(0);
	assert idle.pixels.length == 0;
}

test "with no idle limit the last release frees the pixels and a later load reads the file again" {
	limitIdleImages(0);
	const entry = loadImage(FIXTURE);
	entry.releaseImage();
	assert entry.holders == 0 && entry.pixels.length == 0;
	const again = loadImage(FIXTURE);
	assert again !== entry && again.loadState() == LoadState.Ready && again.pixels.length == 4;
	again.releaseImage();
}

test "a prefetched URL is the entry a later loadImage returns until the prefetch lets go" {
	const url = "tests/fixtures/png/cardBack22.png";
	const prefetched = prefetchImages([url]);
	const entry = loadImage(url);
	assert entry === prefetched[0] && entry.loadState() == LoadState.Ready;
	entry.releaseImage();
	assert loadImage(url) === entry;
	entry.releaseImage();
	prefetched[0].releaseImage();
	assert entry.holders == 0;
}

test "loadImage of a missing file is a failed entry that names why" {
	const entry = loadImage("tests/fixtures/png/missing.png");
	assert entry.loadState() == LoadState.Failed;
	assert entry.error.length > 0;
	const texture = imageTexture(entry);
	assert !texture.ok && texture.error == ImageTextureError.Failed;
	entry.releaseImage();
}

when (voidDummy || (macos && !voidVulkan && !voidGlCore) || (windows && !voidVulkan && !voidGlCore)) {
	import { openTestDevice, closeTestDevice } from "./drawHelpers";
	import { DrawContext, addImageTexture, releaseTexture, closeContext } from "../void3d/draw";
	import { TextureUploadError } from "../void3d/texture";
	import { FilterMode, Wrap } from "../gpu/state";
	import { currentView } from "../gpu/texture";

	test "a void3d texture of an entry holds the entry until the texture's last holder lets go" {
		openTestDevice();
		defer closeTestDevice();
		const context: DrawContext = DrawContext.withUniformCapacity(0);
		const entry = loadImage(FIXTURE);
		const made = addImageTexture(context, entry, FilterMode.Nearest, Wrap.Clamp);
		assert made.ok && entry.holders == 2;
		entry.releaseImage();
		assert entry.holders == 1 && entry.pixels.length == 4;
		if (made.ok) { assert releaseTexture(context, made.value).ok; }
		assert entry.holders == 0 && entry.pixels.length == 0;
		const missing = loadImage("tests/fixtures/png/missing.png");
		const refused = addImageTexture(context, missing, FilterMode.Nearest, Wrap.Clamp);
		assert !refused.ok && refused.error == TextureUploadError.ImageFailed && missing.holders == 1;
		missing.releaseImage();
		closeContext(context);
	}

	test "an image texture of an entry draws its view and releases the entry with itself" {
		openTestDevice();
		defer closeTestDevice();
		const entry = loadImage(FIXTURE);
		const made = imageTexture(entry);
		assert made.ok;
		if (!made.ok) { return; }
		assert made.value.texture.currentView() != 0 && entry.holders == 2;
		entry.releaseImage();
		made.value.release();
		assert entry.holders == 0;
	}
}

test "whenSettled runs at once for an entry that is already settled, and nothing stays awaited" {
	const entry = loadImage(FIXTURE);
	let heard = 0;
	entry.whenSettled((): void => { heard++; });
	assert heard == 1;
	assert settleLoads() == 0 && heard == 1;
	entry.releaseImage();
}
