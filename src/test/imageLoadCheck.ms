import { loadImage, prefetchImages, loadState, ImageLoadState } from "../assets/imageLoad";

const FIXTURE = "tests/fixtures/png/alpha2x2.png";

test "loadImage reads a file into a ready entry with its own size and pixels" {
	const entry = loadImage(FIXTURE);
	assert entry.loadState() == ImageLoadState.Ready;
	assert entry.width == 2 && entry.height == 2;
	assert entry.pixels[1] == (0x8000FF00 as uint32);
	assert entry.pixels[3] == (0x001E140A as uint32);
}

test "loadImage of the same URL returns the same entry" {
	assert loadImage(FIXTURE) === loadImage(FIXTURE);
}

test "a prefetched URL is the entry a later loadImage returns" {
	const url = "tests/fixtures/png/cardBack22.png";
	prefetchImages([url]);
	const entry = loadImage(url);
	assert entry.loadState() == ImageLoadState.Ready;
	assert loadImage(url) === entry;
}

test "loadImage of a missing file is a failed entry that names why" {
	const entry = loadImage("tests/fixtures/png/missing.png");
	assert entry.loadState() == ImageLoadState.Failed;
	assert entry.error.length > 0;
}
