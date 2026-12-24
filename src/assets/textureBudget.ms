// Void Asset — how much of the textures of KTX2 files the GPU holds: hxd.res.TextureStream (61ac399b),
// where a texture out of sight gives up its fine levels and one in sight has them all. Heaps copies
// the levels a texture keeps, which GL and WebGL2 cannot do with blocks, so here a texture goes down to
// the small levels its image keeps in memory (imageTexture.ms TAIL_SIDE), and its file is read once
// more when it is seen again. A texture void2d or the app itself draws keeps every level, since
// neither says each frame what it drew.

import { frameIndex } from "../gpu/door";
import { UNSEEN, isLost } from "../gpu/texture";
import { LoadState } from "../loader/load";
import { ImageEntry } from "./imageLoad";
import { DrawnImage, drawnOf, dropToTail, fillAgain } from "./imageTexture";

// TextureStream.HIDDEN_FRAMES and MAX_UNLOADS_PER_FRAME.
const HIDDEN_FRAMES: int32 = 60;
const DROPS_PER_FRAME: int32 = 4;
const LOADS_AT_ONCE: int32 = 4;

interface Streamed {
	entry: ImageEntry;
	drawn: DrawnImage;
}

function heldBytes(streamed: Streamed): int64 {
	const tail = streamed.drawn.tail;
	return streamed.drawn.coarse && tail !== null ? tail.blocks.length as int64 : streamed.entry.byteSize();
}

function loadLevels(entry: ImageEntry): void {
	entry.loadAgain((): void => {
		if (entry.state != LoadState.Ready) { return; }
		for (const drawn of drawnOf.get(entry) ?? []) {
			if (drawn.coarse && entry.hasContents()) { fillAgain(entry, drawn); }
		}
	});
}

// The frame of the last call: what was drawn since is in sight. A screenshot may end a frame of its own
// between two calls.
let lastCall: int32 = 0;

// Called once a frame, before its first pass. Asks for the levels of the textures the last frame drew
// without them, and while the others hold more than `budget` bytes takes theirs from the ones
// longest out of sight, 60 frames at least. What is in sight is never made coarse, so it may hold more
// than the budget. Answers the bytes they hold.
export function keepTexturesWithin(budget: int64): int64 {
	const frame = frameIndex() as int32;
	const hidden: Streamed[] = [];
	let held: int64 = 0;
	let loading: int32 = 0;
	drawnOf.forEach((images: DrawnImage[], entry: ImageEntry): void => {
		if (entry.returning) { loading++; }
		for (const drawn of images) {
			const texture = drawn.texture;
			if (drawn.tail === null || texture.seen == UNSEEN || texture.isLost()) { continue; }
			const streamed: Streamed = { entry, drawn };
			held += heldBytes(streamed);
			if (drawn.coarse) {
				if (texture.seen < lastCall || entry.returning || loading >= LOADS_AT_ONCE) { continue; }
				loadLevels(entry);
				loading++;
			} else if (texture.seen < frame - HIDDEN_FRAMES) {
				hidden.push(streamed);
			}
		}
	});
	lastCall = frame;
	hidden.sort((a: Streamed, b: Streamed): number => a.drawn.texture.seen - b.drawn.texture.seen);
	for (const streamed of hidden.slice(0, DROPS_PER_FRAME)) {
		if (held <= budget) { break; }
		held -= heldBytes(streamed);
		dropToTail(streamed.drawn);
		held += heldBytes(streamed);
	}
	return held;
}
