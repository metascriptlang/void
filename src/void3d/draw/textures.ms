import { contextGeneration, anisotropyPortable } from "../../gpu/door";
import { FilterMode, Wrap } from "../../gpu/state";
import { Texture, TextureError, mipLevelCount } from "../../gpu/texture";
import { ImageEntry } from "../../assets/imageLoad";
import { TextureMipData, TextureMipFilter, TextureSamplerError } from "../textureMip";
import { TextureData, TextureId, TextureUploadError, TextureAlpha } from "../texture";
import { RenderTarget } from "../../gpu/target";
import { DrawContext, stopOnClosedContext } from "./context";
import { hasMips, samplerAt } from "./samplers";
import {
	imageAt,
	VACANT_TEXTURE,
	uploadError,
	freeTexture,
	noMips,
	claimTexture,
	issuedTextureAt,
} from "./textureSlots";
import { takeImage } from "./imageTextures";

function uploadPixels(
	context: DrawContext,
	index: int32,
	owner: Texture,
): Result<int32, TextureError> {
	if (context.hasMips(index)) {
		return owner.uploadMips(
			context.textureMips[index].pixels,
			context.textureMips[index].levels.length as int32,
		);
	}
	const data: TextureData = context.textureData[index];
	if (data.mipFilter == TextureMipFilter.None || mipLevelCount(data.width, data.height) == 1) {
		return owner.upload(data.pixels);
	}
	const uploaded = owner.uploadBase(data.pixels);
	if (uploaded.ok) { context.undrawnMips.push(index); }
	return uploaded;
}

function uploadTexture(context: DrawContext, index: int32): Result<int32, TextureUploadError> {
	const sampler: uint32 = samplerAt(context, index);
	if (sampler == 0) { return Result.err(TextureUploadError.SamplerRefused); }
	const owner: Texture = Texture.create(
		context.textureData[index].width,
		context.textureData[index].height,
		null,
	);
	const uploaded: Result<int32, TextureError> = uploadPixels(context, index, owner);
	if (!uploaded.ok) {
		owner.close();
		return Result.err(uploadError(uploaded.error));
	}
	context.textures[index] = {
		texture: owner,
		sampler: sampler,
		samplerGeneration: contextGeneration(),
	};
	return Result.ok(index);
}

// Holds `data`'s pixels by reference (a shared `uint32[]`, CODE-STYLE §5) while the texture lives,
// so a rebuild uploads them again; the caller does not write them afterwards. The caller holds the
// texture once. A refused upload frees the slot, as addMeshData does.
export function addTexture(
	context: DrawContext,
	data: TextureData,
): Result<TextureId, TextureUploadError> {
	if (context.closed) { stopOnClosedContext("addTexture"); }
	if (!data.isWellFormed()) { return Result.err(TextureUploadError.BadSize); }
	let index: int32 = claimTexture(context, data, null, TextureAlpha.Straight);
	let uploaded: Result<int32, TextureUploadError> = uploadTexture(context, index);
	if (!uploaded.ok) {
		freeTexture(context, index);
		return Result.err(uploaded.error);
	}
	return Result.ok(context.issuedTextureAt(index));
}

// A texture with an explicit mip chain and its own sampler (Heaps' `mipMap`, `filter`, `wrap`,
// `anisotropicMaxLevel`). Takes a copy of `mips`; the same upload and rebuild as `addTexture`,
// from the chain. An anisotropic sampler is refused on a backend that cannot promise it.
export function addTextureMip(
	context: DrawContext,
	mips: TextureMipData,
): Result<TextureId, TextureUploadError> {
	if (context.closed) { stopOnClosedContext("addTextureMip"); }
	const levels: int32 = mips.levels.length as int32;
	if (levels < 1) { return Result.err(TextureUploadError.BadSize); }
	const admitted: Result<void, TextureSamplerError> =
		mips.sampler.admitFor(levels, anisotropyPortable());
	if (!admitted.ok) {
		return Result.err(admitted.error == TextureSamplerError.AnisotropyNeedsCapability
			? TextureUploadError.AnisotropyUnavailable
			: TextureUploadError.SamplerRefused);
	}
	const base: TextureData = {
		pixels: [],
		width: mips.levels[0].width,
		height: mips.levels[0].height,
		filter: mips.sampler.minFilter,
		wrap: mips.sampler.wrapU,
	};
	const index: int32 = claimTexture(context, base, null, TextureAlpha.Straight);
	while ((context.textureMips.length as int32) <= index) { context.textureMips.push(noMips()); }
	context.textureMips[index] = mips;
	const uploaded: Result<int32, TextureUploadError> = uploadTexture(context, index);
	if (!uploaded.ok) {
		freeTexture(context, index);
		return Result.err(uploaded.error);
	}
	return Result.ok(context.issuedTextureAt(index));
}

// Heaps' Target-flagged texture (h3d/mat/Texture.hx:257), sampled like any other.
export function addTargetTexture(
	context: DrawContext,
	target: RenderTarget,
	filter: FilterMode,
	wrap: Wrap,
	alpha: TextureAlpha,
	mipFilter: TextureMipFilter = TextureMipFilter.None,
): Result<TextureId, TextureUploadError> {
	if (context.closed) { stopOnClosedContext("addTargetTexture"); }
	if (target.isClosed()) {
		console.log("void3d: addTargetTexture on a render target that was closed");
		unreachable;
	}
	if (!target.sampled) { return Result.err(TextureUploadError.TargetNotSampled); }
	if (target.image == 0 || target.generation != contextGeneration()) {
		return Result.err(TextureUploadError.TargetNotAllocated);
	}
	const settings: TextureData = {
		...TextureData.empty(), filter: filter, wrap: wrap, mipFilter: mipFilter,
	};
	const index: int32 = claimTexture(context, settings, target, alpha);
	const sampler: uint32 = samplerAt(context, index);
	if (sampler == 0) {
		freeTexture(context, index);
		return Result.err(TextureUploadError.SamplerRefused);
	}
	context.textures[index] = {
		texture: null,
		sampler: sampler,
		samplerGeneration: contextGeneration(),
	};
	return Result.ok(context.issuedTextureAt(index));
}

// Remakes every texture whose image or sampler is from an older GPU context, and answers how
// many came back. The image goes back through the owner's own upload, which Heaps' `realloc`
// does (h3d/mat/Texture.hx:166-168), but here where a refusal is tolerated: asView would stop on
// it. A refused one is left without a view, so it is retried on the next rebuild and its
// materials draw nothing meanwhile (drawItem).
export function rebuildTextures(context: DrawContext): int32 {
	if (context.closed) { stopOnClosedContext("rebuildTextures"); }
	let generation: int32 = contextGeneration();
	let count: int32 = 0;
	for (let i = 0; i < (context.textures.length as int32); i++) {
		if (context.textureHolders[i] == 0) { continue; }
		const owner: Texture | null = context.textures[i].texture;
		if (owner === null && context.textureTargets[i] === null) { continue; }
		const imageStale: boolean = owner !== null && owner.generation != generation;
		if (context.textures[i].samplerGeneration == generation && !imageStale) { continue; }
		const image: ImageEntry | null = imageAt(context, i);
		if (image !== null) {
			context.textures[i] = VACANT_TEXTURE;
			const taken: Result<boolean, TextureUploadError> = takeImage(context, i, image);
			if (taken.ok && taken.value) { count = count + 1; } else { context.awaitedImages.push(i); }
			continue;
		}
		if (context.textures[i].samplerGeneration != generation) {
			const sampler: uint32 = samplerAt(context, i);
			if (sampler == 0) {
				if (owner !== null) { context.textures[i].sampler = 0; }
				continue;
			}
			context.textures[i].sampler = sampler;
			context.textures[i].samplerGeneration = generation;
		}
		if (owner !== null && imageStale) {
			if (!uploadPixels(context, i, owner).ok) { continue; }
		}
		count = count + 1;
	}
	return count;
}
