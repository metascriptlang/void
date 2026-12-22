// CPU side of a texture, in the role of h3d.mat.Texture: its pixels and the sampling Heaps keeps
// on the texture (`filter`, `wrap`; Bevy's `Image.sampler`). A lost context is rebuilt from it
// (draw.ms rebuildTextures), where Heaps calls the texture's `realloc`.

import { FilterMode, Wrap } from "../gpu/state";
import { TextureMipFilter } from "./textureMip";

// `pixels` are RGBA8, one 0xAABBGGRR word each (palette.ms packs them so), row by row from the
// top: uv (0, 0) is the first pixel on every backend.
export struct TextureData {
	pixels: uint32[];
	width: int32;
	height: int32;
	filter: FilterMode;
	// How a texture drawn smaller is read, when not as `filter` reads one drawn larger.
	minFilter: FilterMode | null;
	wrap: Wrap;
	// How it is read past its top and bottom, when not as `wrap` reads it past every side.
	wrapV: Wrap | null;
	// Other than None, the GPU draws the mips from the pixels (mipGeneration.ms). They average
	// decoded colour unless `dataTexels`: a normal map or a pbr map holds numbers, not colour.
	mipFilter: TextureMipFilter;
	dataTexels: boolean;
}

export struct TextureId {
	store: int32;
	index: int32;
	generation: int32;
}

export const NO_TEXTURE: TextureId = { store: 0, index: 0, generation: 0 };

export enum TextureUploadError {
	BadSize,
	ImageRefused,
	ViewRefused,
	SamplerRefused,
	AnisotropyUnavailable,
	TargetNotSampled,
	TargetNotAllocated,
	ImageFailed,
	FormatNotSupported,
}

export enum TextureAlpha {
	Straight,
	Premultiplied,
}

export function empty(this typeof TextureData): TextureData {
	return { pixels: [], width: 0, height: 0, filter: FilterMode.Linear, wrap: Wrap.Clamp };
}

export function isWellFormed(this data: TextureData): boolean {
	if (data.width <= 0 || data.height <= 0) { return false; }
	return (data.pixels.length as int64) == (data.width as int64) * (data.height as int64);
}

export function isTexture(this id: TextureId): boolean {
	return id.generation != 0;
}
