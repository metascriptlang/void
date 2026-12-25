import { Buffer } from "std/core/buffer";
import { sleepAsync } from "std/core/promise";
import { readKtx2 } from "../assets/ktx2";
import { levelKtx2 } from "../../tests/harness/levelKtx2";
import { NO_VIEW } from "../gpu/handles";

const RED: uint16 = 0xF800;
const GREEN: uint16 = 0x07E0;
const BLUE: uint16 = 0x001F;
const LEVELS: uint16[] = [RED, GREEN, BLUE, BLUE, BLUE];
// 256 by 256 in BC1 down to 16, and what is left of it from 64 down.
const WHOLE: int64 = 43648;
const TAIL: int64 = 2688;

test "the file the budget's tests are made of holds its levels whole image first" {
	const read = readKtx2(levelKtx2(256, LEVELS));
	assert read.ok && read.value.levels == 5 && (read.value.blocks.length as int64) == WHOLE;
	assert read.value.blocks[1] == 0xF8 && read.value.blocks[32768] == 0xE0;
}

when (voidDummy) {
	import { commit } from "../gpu/door";
	import { KEPT_WHOLE, asView } from "../gpu/texture";
	import { FilterMode, Wrap } from "../gpu/state";
	import { ImageEntry, loadImage, releaseImage } from "../assets/imageLoad";
	import { imageTexture, release } from "../assets/imageTexture";
	import { keepTexturesWithin } from "../assets/textureBudget";
	import { settleLoads } from "../loader/load";
	import { createObjectURL } from "../loader/file";
	import { DrawContext, addImageTexture, closeContext, releaseTexture, viewOf } from "../void3d/draw";
	import { TextureId } from "../void3d/texture";
	import { closeAlone, openAlone } from "./imageHelpers";
	import { settled } from "./loadHelpers";

	async function loaded(): Promise<ImageEntry> {
		const entry = loadImage(createObjectURL(Buffer.from(levelKtx2(256, LEVELS))));
		await settled(entry);
		return entry;
	}

	function drawnBy(context: DrawContext, entry: ImageEntry): TextureId {
		const made = addImageTexture(context, entry, FilterMode.Linear, Wrap.Clamp);
		if (!made.ok) { unreachable; }
		return made.value;
	}

	// `frames` frames that draw `seen`, each asking for no more than `budget`.
	function draw(context: DrawContext, seen: TextureId, frames: int32, budget: int64): int64 {
		let held: int64 = 0;
		for (let i = 0; i < frames; i++) {
			held = keepTexturesWithin(budget);
			if (context.viewOf(seen) == NO_VIEW) { unreachable; }
			commit();
		}
		return held;
	}

	test "a texture out of sight for sixty frames gives its fine levels up, and has them again once seen" {
		openAlone();
		defer closeAlone();
		const context: DrawContext = DrawContext.withUniformCapacity(0);
		const near = await loaded();
		const far = await loaded();
		const nearId = drawnBy(context, near);
		const farId = drawnBy(context, far);
		assert draw(context, nearId, 60, WHOLE) == WHOLE * 2;
		assert draw(context, nearId, 3, WHOLE) == WHOLE + TAIL;
		assert context.textureReady(farId.index);
		const _asked = draw(context, farId, 2, WHOLE * 2);
		assert far.returning && !near.returning;
		while (far.returning) { await sleepAsync(1); const _left = settleLoads(); }
		assert draw(context, farId, 1, WHOLE * 2) == WHOLE * 2;
		assert releaseTexture(context, nearId).ok && releaseTexture(context, farId).ok;
		closeContext(context);
		near.releaseImage();
		far.releaseImage();
	}

	test "what is in sight, or drawn by void2d, keeps every level however small the budget" {
		openAlone();
		defer closeAlone();
		const context: DrawContext = DrawContext.withUniformCapacity(0);
		const seen = await loaded();
		const flat = await loaded();
		const seenId = drawnBy(context, seen);
		const picture = imageTexture(flat);
		assert picture.ok;
		if (!picture.ok) { return; }
		assert picture.value.texture.asView() != NO_VIEW &&
			picture.value.texture.seen == KEPT_WHOLE;
		assert draw(context, seenId, 70, 0) == WHOLE * 2;
		picture.value.release();
		assert releaseTexture(context, seenId).ok;
		closeContext(context);
		seen.releaseImage();
		flat.releaseImage();
	}
}
