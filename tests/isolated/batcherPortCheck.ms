// Run in a process of its own (`msc build isolated`): runPin sets the door's device up twice, which
// would pull the device from under every test that ran after it in src/test/index.ms.

import { runPin, PinRun } from "./batcherPortScript";

// Digests recorded from batcher.c on a D3D11 WARP device before that file was deleted, over the
// scenes of batcherPortScript.ms: a mixed scene (rects, rounded borders, graphics, sprites, mask
// and rounded-mask scissors, blur, colour add, every blend mode), a rect added to a clean scene,
// text gamma and three DPI values, the immediate path with a render-target bracket, buffer growth
// past the 1 MiB start for UI instances, sprites and vertices with their retirement and a scene
// close, then a device re-setup with the same scenes drawn again. A frame's stats digest is an
// FNV-1a over the door's eleven frame stats and the ten counters void2d keeps (draws, uploads,
// bytes, buffers, atlas images, glyph pages), each as its low then high 32-bit word; a pixel
// digest is an FNV-1a over the RGBA bytes read back from the 128x96 target, 0 where the frame
// drew into the large target and was not read. The stats of frames 0-5, 18 and 19 were recorded again
// after sprite and UI runs began to skip a params block equal to the bound one: each of those
// frames makes two uniform applies (512 ring bytes) fewer than batcher.c did, and draws the same pixels.
// They were re-recorded again when the UI stride grew from 108 to 124 bytes; only upload and buffer
// bytes moved, 16 per UI instance.
// They were recorded again when a mesh began to be drawn by index: an index buffer beside each vertex
// buffer in use, one more upload in a frame that sends meshes, fewer bytes, every draw as before.
// The pixels of frames 0-5, 18 and 19 were recorded again when a gradient's colour dither went from
// 2/255 to GPUI's scale of 0.5/255: only the gradient rect moved, by at most 2 levels.
// The stats and pixels of the same frames were recorded again when a circle began to keep its
// chords a tenth of a pixel from the arc: the 4 px circle has 16 in place of 10, 600 more bytes in
// the same upload, and no pixel moved outside it.
const STATS_PINS: uint32[] = [
	2073781906, 2999642164, 1654693040, 1301248873, 1847987022, 2662049080, 1072263871,
	1072263871, 2903366350, 3713316303, 3778149179, 526725375, 314100470, 526725375,
	443577990, 634694152, 1109518001, 2509452984, 3807447829, 1310903239, 1072263871,
];
const PIXEL_PINS: uint32[] = [
	1661379100, 1661379100, 2203209868, 150134080, 1323328803, 2203209868, 1077462645, 414271032,
	0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2203209868, 2203209868, 1077462645,
];

let cached: PinRun | null = null;

function pinRun(): PinRun {
	if (cached == null) { cached = runPin(); }
	return cached as PinRun;
}

test "the batcher port reproduces the door stats and counters recorded from the C" {
	const run = pinRun();
	assert (run.stats.length as int32) == (STATS_PINS.length as int32);
	let bad: int32 = 0;
	for (let i: int32 = 0; i < (STATS_PINS.length as int32); i++) {
		if (run.stats[i] != STATS_PINS[i]) {
			bad++;
			console.log(`DIFFERS stats frame ${i} ${run.stats[i]} vs ${STATS_PINS[i]}`);
		}
	}
	assert bad == 0;
}

when (windows && !voidDummy && !voidVulkan && !voidGlCore) {
	test "the batcher port reproduces the pixels recorded from the C" {
		const run = pinRun();
		assert (run.pixels.length as int32) == (PIXEL_PINS.length as int32);
		let bad: int32 = 0;
		for (let i: int32 = 0; i < (PIXEL_PINS.length as int32); i++) {
			if (run.pixels[i] != PIXEL_PINS[i]) {
				bad++;
				console.log(`DIFFERS pixels frame ${i} ${run.pixels[i]} vs ${PIXEL_PINS[i]}`);
			}
		}
		assert bad == 0;
	}
}
