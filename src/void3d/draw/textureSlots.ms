import { FilterMode, Wrap } from "../../gpu/state";
import { Texture, TextureError, mipLevelCount } from "../../gpu/texture";
import { ImageEntry } from "../../assets/imageLoad";
import { TextureMipData, TextureMipFilter, TextureSampler2D } from "../textureMip";
import { TextureData, TextureId, TextureUploadError, TextureAlpha } from "../texture";
import { RenderTarget } from "../../gpu/target";
import { claim, vacate } from "../slots";
import { GpuTexture, DrawContext, requireOpen } from "./context";
import { HandleError, textureRefusal, hasTexture } from "./handles";
import { doomOwner } from "./doomed";
import { NO_SAMPLER } from "../../gpu/handles";

export function imageAt(context: DrawContext, index: int32): ImageEntry | null {
	return index < (context.textureImages.length as int32) ? context.textureImages[index] : null;
}

export const VACANT_TEXTURE: GpuTexture = {
	texture: null, sampler: NO_SAMPLER, samplerGeneration: 0,
};

export function uploadError(error: TextureError): TextureUploadError {
	return match (error) {
		TextureError.BadSize => TextureUploadError.BadSize,
		TextureError.ImageRefused => TextureUploadError.ImageRefused,
		TextureError.ViewRefused => TextureUploadError.ViewRefused,
		TextureError.FormatNotSupported => TextureUploadError.FormatNotSupported,
	};
}

export function freeTexture(context: DrawContext, index: int32): void {
	const image: ImageEntry | null = imageAt(context, index);
	const owner: Texture | null = context.textures[index].texture;
	if (owner !== null && image === null) { doomOwner(context, owner); }
	context.textures[index] = VACANT_TEXTURE;
	context.textureData[index] = TextureData.empty();
	if (index < (context.textureMips.length as int32)) {
		context.textureMips[index] = noMips();
	}
	context.textureHolders[index] = 0;
	context.texturePins[index] = 0;
	context.textureTargets[index] = null;
	context.textureAlphas[index] = TextureAlpha.Straight;
	if (image !== null) {
		context.textureImages[index] = null;
		context.doomedImages.push(image);
	}
	vacate(context.textureSlots, index);
}

export function drawsMips(this data: TextureData): boolean {
	return data.mipFilter != TextureMipFilter.None && mipLevelCount(data.width, data.height) != 1;
}

export function noMips(): TextureMipData {
	return {
		levels: [],
		pixels: [],
		sampler: TextureSampler2D.unmipped(FilterMode.Linear, Wrap.Clamp),
	};
}

export function claimTexture(
	context: DrawContext,
	data: TextureData,
	target: RenderTarget | null,
	alpha: TextureAlpha,
): int32 {
	const index: int32 = claim(context.textureSlots);
	if (index == (context.textures.length as int32)) {
		context.textures.push(VACANT_TEXTURE);
		context.textureData.push(data);
		context.textureHolders.push(1);
		context.texturePins.push(0);
		context.textureTargets.push(target);
		context.textureAlphas.push(alpha);
	} else {
		context.textures[index] = VACANT_TEXTURE;
		context.textureData[index] = data;
		context.textureHolders[index] = 1;
		context.texturePins[index] = 0;
		context.textureTargets[index] = target;
		context.textureAlphas[index] = alpha;
	}
	return index;
}

export function issuedTextureAt(this context: DrawContext, index: int32): TextureId {
	return {
		store: context.serial,
		index: index,
		generation: context.textureSlots.generations[index],
	};
}

export function texturePinned(this context: DrawContext, id: TextureId): int32 {
	return context.hasTexture(id) ? context.texturePins[id.index] : 0;
}

export function retainTexture(
	context: DrawContext,
	id: TextureId,
): Result<int32, HandleError> {
	context.requireOpen("retainTexture");
	if (!context.hasTexture(id)) { return Result.err(context.textureRefusal(id)); }
	context.textureHolders[id.index] = context.textureHolders[id.index] + 1;
	return Result.ok(context.textureHolders[id.index]);
}

export function pinTexture(context: DrawContext, index: int32): void {
	context.texturePins[index] = context.texturePins[index] + 1;
	context.textureHolders[index] = context.textureHolders[index] + 1;
}

export function unpinTexture(context: DrawContext, id: TextureId): void {
	if (!context.hasTexture(id)) { unreachable; }
	context.texturePins[id.index] = context.texturePins[id.index] - 1;
	const _left: int32 = letGoOfTexture(context, id.index);
}

function letGoOfTexture(context: DrawContext, index: int32): int32 {
	const left: int32 = context.textureHolders[index] - 1;
	if (left > 0) {
		context.textureHolders[index] = left;
		return left;
	}
	freeTexture(context, index);
	return 0;
}

export function releaseTexture(
	context: DrawContext,
	id: TextureId,
): Result<int32, HandleError> {
	context.requireOpen("releaseTexture");
	if (!context.hasTexture(id)) { return Result.err(context.textureRefusal(id)); }
	if (context.textureHolders[id.index] == context.texturePins[id.index]) {
		return Result.err(HandleError.OnlyPinned);
	}
	return Result.ok(letGoOfTexture(context, id.index));
}
