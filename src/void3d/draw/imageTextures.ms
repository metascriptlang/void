import { contextGeneration } from "../../gpu/door";
import { FilterMode, Wrap } from "../../gpu/state";
import { hasDevice } from "../../gpu/feature";
import { Texture, TextureError, TextureSize, markSeen, sizeOnDevice } from "../../gpu/texture";
import { LoadState } from "../../loader/load";
import { ImageEntry, holdImage } from "../../assets/imageLoad";
import { ImageLevels, textureOf } from "../../assets/imageTexture";
import { TextureMipFilter } from "../textureMip";
import { TextureData, TextureId, TextureUploadError, TextureAlpha } from "../texture";
import { DrawContext, requireOpen } from "./context";
import { samplerAt } from "./samplers";
import {
	imageAt,
	VACANT_TEXTURE,
	drawsMips,
	uploadError,
	freeTexture,
	claimTexture,
	issuedTextureAt,
} from "./textureSlots";
import { NO_SAMPLER, SamplerId } from "../../gpu/handles";

// A texture of a ready image entry (assets/imageLoad.ms), holding the entry until the texture's
// last holder lets go, so a rebuild copies the same image again. While the entry is Pending, what
// samples the texture draws nothing (Bevy RetryNextUpdate, render_asset.rs:22; Babylon
// mesh.pure.ts:4023), and takeArrivedImages gives it its pixels; so it does for a Ready one added
// before there is a device. A Failed entry is refused by name.
// The same image with the same sampling is the same texture, held once more.
export function addImageTexture(
	context: DrawContext,
	entry: ImageEntry,
	filter: FilterMode,
	wrap: Wrap,
	mipFilter: TextureMipFilter = TextureMipFilter.None,
	dataTexels: boolean = false,
	failedDrawsNothing: boolean = false,
	minFilter: FilterMode | null = null,
	wrapV: Wrap | null = null,
): Result<TextureId, TextureUploadError> {
	context.requireOpen("addImageTexture");
	const state: LoadState = entry.loadState();
	if (state == LoadState.Failed && !failedDrawsNothing) {
		return Result.err(TextureUploadError.ImageFailed);
	}
	const settings: TextureData = {
		pixels: [], width: 0, height: 0, filter: filter, minFilter: minFilter, wrap: wrap,
		wrapV: wrapV, mipFilter: mipFilter, dataTexels: dataTexels,
	};
	const shared: int32 | null = sharedImageSlot(context, entry, settings);
	if (shared !== null) {
		context.textureHolders[shared] = context.textureHolders[shared] + 1;
		return Result.ok(context.issuedTextureAt(shared));
	}
	const index: int32 = claimTexture(context, settings, null, TextureAlpha.Straight);
	while ((context.textureImages.length as int32) <= index) { context.textureImages.push(null); }
	context.textureImages[index] = entry.holdImage();
	when (hcr || voidLiveAssets) {
		entry.whenReloaded((): void => { awaitImageAgain(context, index, entry); });
	}
	if (state != LoadState.Ready || !hasDevice()) {
		context.awaitedImages.push(index);
		return Result.ok(context.issuedTextureAt(index));
	}
	const taken: Result<boolean, TextureUploadError> = takeImage(context, index, entry);
	if (!taken.ok) {
		freeTexture(context, index);
		return Result.err(taken.error);
	}
	if (!taken.value) { context.awaitedImages.push(index); }
	return Result.ok(context.issuedTextureAt(index));
}

when (hcr || voidLiveAssets) {
	import { whenReloaded } from "../../loader/live";

	// Empties the slot, so takeArrivedImages gives it the entry's new image.
	function awaitImageAgain(context: DrawContext, index: int32, entry: ImageEntry): void {
		if (context.closed || imageAt(context, index) !== entry) { return; }
		context.textures[index] = VACANT_TEXTURE;
		if (!context.awaitedImages.includes(index)) { context.awaitedImages.push(index); }
	}
}

// Gives the slot the texture of a ready entry; false while the entry loads its file again, after
// which takeArrivedImages asks once more.
export function takeImage(
	context: DrawContext,
	index: int32,
	image: ImageEntry,
): Result<boolean, TextureUploadError> {
	const size: TextureSize = sizeOnDevice(image.width, image.height);
	context.textureData[index].width = size.width;
	context.textureData[index].height = size.height;
	const data: TextureData = context.textureData[index];
	const sampler: SamplerId = samplerAt(context, index);
	if (sampler == NO_SAMPLER) { return Result.err(TextureUploadError.SamplerRefused); }
	const levels: ImageLevels = data.drawsMips()
		? (data.dataTexels ? ImageLevels.Data : ImageLevels.Colours)
		: (data.dataTexels ? ImageLevels.Linear : ImageLevels.One);
	const drawn: Result<Texture | null, TextureError> = textureOf(image, levels);
	if (!drawn.ok) { return Result.err(uploadError(drawn.error)); }
	const texture: Texture | null = drawn.value;
	if (texture === null) { return Result.ok(false); }
	context.textures[index] = {
		texture: texture,
		sampler: sampler,
		samplerGeneration: contextGeneration(),
	};
	texture.markSeen();
	if (texture.levelsUndrawn) { context.undrawnMips.push(index); }
	return Result.ok(true);
}

// The slot already drawing `entry` with this sampling: one GPU image per image and sampling
// (Babylon baseTexture.pure.ts:654-690), counted by its holders.
function sharedImageSlot(
	context: DrawContext,
	entry: ImageEntry,
	settings: TextureData,
): int32 | null {
	for (let i = 0; i < (context.textureImages.length as int32); i++) {
		const image: ImageEntry | null = context.textureImages[i];
		if (image === null || image !== entry) { continue; }
		if (context.textureData[i].sampledAs(settings)) { return i; }
	}
	return null;
}

function sampledAs(this data: TextureData, other: TextureData): boolean {
	return data.filter == other.filter && data.minFilter == other.minFilter &&
		data.wrap == other.wrap && data.wrapV == other.wrapV &&
		data.mipFilter == other.mipFilter && data.dataTexels == other.dataTexels;
}

// The image slot `index` still waits for. A slot freed since, or claimed again, waits for none.
function awaitedImage(context: DrawContext, index: int32): ImageEntry | null {
	return context.textures[index].texture === null ? imageAt(context, index) : null;
}

// Whether takeArrivedImages has something to do, so a host that skips unchanged frames draws one.
export function imagesArrived(context: DrawContext): boolean {
	return context.awaitedImages.some((index: int32): boolean => {
		const image: ImageEntry | null = awaitedImage(context, index);
		return image !== null && image.loadState() != LoadState.Pending && !image.returning;
	});
}

// Uploads the images that arrived since the last call. One that failed is reported once, and what
// samples it keeps drawing nothing.
export function takeArrivedImages(context: DrawContext): void {
	if (context.awaitedImages.length == 0) { return; }
	const waiting: int32[] = [];
	for (const index of context.awaitedImages) {
		const image: ImageEntry | null = awaitedImage(context, index);
		if (image === null) { continue; }
		const state: LoadState = image.loadState();
		if (state == LoadState.Pending || image.returning) { waiting.push(index); continue; }
		if (state == LoadState.Failed) {
			console.error(`void3d: ${image.url} did not load (${image.error}); ` +
				"what samples it draws nothing");
			continue;
		}
		const taken: Result<boolean, TextureUploadError> = takeImage(context, index, image);
		if (!taken.ok) {
			console.error(`void3d: ${image.url} did not upload (${taken.error.toString()}); ` +
				"what samples it draws nothing");
		} else if (!taken.value) {
			waiting.push(index);
		}
	}
	context.awaitedImages = waiting;
}
