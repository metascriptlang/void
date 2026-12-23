import { at } from "std/serialize/json/accessors";
import { JsonKind, JsonValue } from "std/serialize/json/types";
import {
	GltfError,
	INVALID_INT,
	arrayOf,
	countOf,
	fieldOf,
	hasField,
	intField,
	intValue,
	isNull,
} from "../gltfJson";
import { FilterMode, Wrap } from "../../gpu/state";
import { TextureMipFilter } from "../textureMip";
import { AccessorTable } from "./accessors";
import { GltfData } from "./data";
import { GltfDiagnostic, gltfFailure, sourceName } from "./diagnostic";
import { ImageRead, loadImageView, readImage } from "./images";
import { GltfImages, GltfImageSource, GltfInputs } from "./inputs";

const FILTER_NEAREST: int32 = 9728;
const FILTER_LINEAR: int32 = 9729;
const FILTER_NEAREST_MIPMAP_NEAREST: int32 = 9984;
const FILTER_LINEAR_MIPMAP_NEAREST: int32 = 9985;
const FILTER_NEAREST_MIPMAP_LINEAR: int32 = 9986;
const FILTER_LINEAR_MIPMAP_LINEAR: int32 = 9987;
const WRAP_CLAMP_TO_EDGE: int32 = 33071;
const WRAP_MIRRORED_REPEAT: int32 = 33648;
const WRAP_REPEAT: int32 = 10497;

struct TextureRead {
	image: int32;
	sampling: Sampling;
}

export struct Sampling {
	filter: FilterMode;
	minFilter: FilterMode | null;
	wrap: Wrap;
	wrapV: Wrap | null;
	mipFilter: TextureMipFilter;
}

function filterBase(code: int32): int32 | null {
	return match (code) {
		FILTER_NEAREST | FILTER_NEAREST_MIPMAP_NEAREST
			| FILTER_NEAREST_MIPMAP_LINEAR => FILTER_NEAREST,
		FILTER_LINEAR | FILTER_LINEAR_MIPMAP_NEAREST
			| FILTER_LINEAR_MIPMAP_LINEAR => FILTER_LINEAR,
		_ => null,
	};
}

function wrapOf(code: int32): Wrap | null {
	return match (code) {
		WRAP_CLAMP_TO_EDGE => Wrap.Clamp,
		WRAP_REPEAT => Wrap.Repeat,
		WRAP_MIRRORED_REPEAT => Wrap.Mirror,
		_ => null,
	};
}

// three 61de141 GLTFLoader.js:3380: a sampler that names no minFilter reads trilinear mips.
function mipFilterOf(code: int32): TextureMipFilter {
	return match (code) {
		FILTER_NEAREST | FILTER_LINEAR => TextureMipFilter.None,
		FILTER_NEAREST_MIPMAP_NEAREST | FILTER_LINEAR_MIPMAP_NEAREST => TextureMipFilter.Nearest,
		_ => TextureMipFilter.Linear,
	};
}

function filterMode(code: int32): FilterMode {
	return code == FILTER_NEAREST ? FilterMode.Nearest : FilterMode.Linear;
}

function loadSampler(sampler: JsonValue): Result<Sampling, GltfError> {
	if (sampler === null || sampler.kind != JsonKind.Object) {
		return Result.err(GltfError.UnsupportedSampler);
	}
	const magField: JsonValue = fieldOf(sampler, "magFilter");
	const minField: JsonValue = fieldOf(sampler, "minFilter");
	const mag: int32 = isNull(magField) ? FILTER_LINEAR : intValue(magField);
	const min: int32 | null = isNull(minField) ? mag : filterBase(intValue(minField));
	if (mag != FILTER_NEAREST && mag != FILTER_LINEAR) {
		return Result.err(GltfError.UnsupportedSampler);
	}
	if (min === null) { return Result.err(GltfError.UnsupportedSampler); }
	const wrapS: Wrap | null = wrapOf(intField(sampler, "wrapS", WRAP_REPEAT));
	const wrapT: Wrap | null = wrapOf(intField(sampler, "wrapT", WRAP_REPEAT));
	if (wrapS === null || wrapT === null) {
		return Result.err(GltfError.UnsupportedSampler);
	}
	const out: Sampling = {
		filter: filterMode(isNull(magField) ? min : mag),
		minFilter: isNull(magField) || min == mag ? null : filterMode(min),
		wrap: wrapS,
		wrapV: wrapT == wrapS ? null : wrapT,
		mipFilter: isNull(minField) ? TextureMipFilter.Linear : mipFilterOf(intValue(minField)),
	};
	return Result.ok(out);
}

export const BASIS_TEXTURES = "KHR_texture_basisu";
export const BASIS_CAUSE = "Basis Universal textures are drawn by loadGltfFile alone; " +
	"give the texture a PNG, JPEG or WebP source to read it here";
const BLOCKS_CAUSE = "a KTX2 image is drawn from a file of its own or from inside the .glb, " +
	"opened by loadGltfFile";

// The image a texture draws: the KTX2 one it names when Basis Universal is read, then the WebP one,
// as three.js and PlayCanvas prefer them (GLTFLoader.js:1503-1592 @61de141, texture-source.js:5-7
// @e8346e7), else its core source. Without useBasis a KTX2 one is the last, since most hold Basis.
// Only a caller that opens images can draw its blocks.
function imageSourceOf(texture: JsonValue, opensImages: boolean, basis: boolean): JsonValue {
	const extensions = fieldOf(texture, "extensions");
	const blocks = fieldOf(fieldOf(extensions, BASIS_TEXTURES), "source");
	if (opensImages && basis && !isNull(blocks)) { return blocks; }
	const webp = fieldOf(fieldOf(extensions, "EXT_texture_webp"), "source");
	const core = isNull(webp) ? fieldOf(texture, "source") : webp;
	return isNull(core) && opensImages ? blocks : core;
}

function loadTexture(
	texture: JsonValue,
	imageCount: int32,
	samplers: Readonly<Span<Sampling>>,
	opensImages: boolean,
	basis: boolean,
): Result<TextureRead, GltfError> {
	if (texture === null || texture.kind != JsonKind.Object) {
		return Result.err(GltfError.Unsupported);
	}
	const named: JsonValue = imageSourceOf(texture, opensImages, basis);
	if (isNull(named)) { return Result.err(GltfError.Unsupported); }
	const source: int32 = intValue(named);
	if (source < 0 || source >= imageCount) { return Result.err(GltfError.BadReference); }
	let sampling: Sampling =
		{ filter: FilterMode.Linear, wrap: Wrap.Repeat, mipFilter: TextureMipFilter.Linear };
	if (!isNull(fieldOf(texture, "sampler"))) {
		const index: int32 = intField(texture, "sampler", INVALID_INT);
		if (index < 0 || index >= (samplers.length as int32)) {
			return Result.err(GltfError.BadReference);
		}
		sampling = samplers[index];
	}
	return Result.ok({ image: source, sampling: sampling });
}

function loadSamplers(root: JsonValue, source: string): Result<Vec<Sampling>, GltfDiagnostic> {
	const list: JsonValue = arrayOf(root, "samplers");
	let samplers: Vec<Sampling> = [];
	for (let i = 0; i < countOf(list); i++) {
		const sampler = loadSampler(list.at(i));
		if (!sampler.ok) {
			return Result.err(gltfFailure(sampler.error, source, `$.samplers[${i}]`,
				sourceName(list.at(i))));
		}
		samplers.push(sampler.value);
	}
	return Result.ok(move samplers);
}

// The document's textures, read into `data.textures` in its order, and by texture the image left to
// the caller.
export function loadTextures(
	ref data: GltfData, root: JsonValue, table: AccessorTable, fromGlb: boolean, source: string,
	inputs: Readonly<GltfInputs>,
): Result<Vec<GltfImageSource | null>, GltfDiagnostic> {
	const samplers: Vec<Sampling> = try loadSamplers(root, source);
	const opensImages: boolean = inputs.images != GltfImages.Decoded;
	const images: JsonValue = arrayOf(root, "images");
	const imageCount: int32 = countOf(images);
	let reads: Vec<ImageRead | null> = [];
	for (let i = 0; i < imageCount; i++) { reads.push(null); }
	const textures: JsonValue = arrayOf(root, "textures");
	let left: Vec<GltfImageSource | null> = [];
	for (let i = 0; i < countOf(textures); i++) {
		const texture =
			loadTexture(textures.at(i), imageCount, samplers, opensImages, inputs.basis);
		if (!texture.ok) {
			const basisOnly = texture.error == GltfError.Unsupported &&
				hasField(fieldOf(textures.at(i), "extensions"), BASIS_TEXTURES);
			return Result.err(gltfFailure(texture.error, source, `$.textures[${i}]`,
				sourceName(textures.at(i)), basisOnly ? BASIS_CAUSE : ""));
		}
		// An image no texture draws is not read: it may be the Basis copy of one that is.
		const named: int32 = texture.value.image;
		if (reads[named] === null) {
			const view = loadImageView(images.at(named), table.accessorViews, inputs);
			if (!view.ok) {
				return Result.err(gltfFailure(view.error, source, `$.images[${named}]`,
					sourceName(images.at(named))));
			}
			const read = readImage(images.at(named), named, view.value, table.buffers,
				inputs.images, fromGlb);
			if (!read.ok) {
				return Result.err(gltfFailure(read.error, source, `$.textures[${i}]`,
					sourceName(textures.at(i)),
					read.error == GltfError.Unsupported ? BLOCKS_CAUSE : ""));
			}
			reads[named] = read.value;
		}
		const image = reads[named];
		if (image === null) { unreachable; }
		left.push(image.left);
		const sampling: Sampling = texture.value.sampling;
		data.textures.push({
			pixels: image.pixels.pixels, width: image.pixels.width, height: image.pixels.height,
			filter: sampling.filter, minFilter: sampling.minFilter,
			wrap: sampling.wrap, wrapV: sampling.wrapV, mipFilter: sampling.mipFilter,
		});
	}
	return Result.ok(move left);
}
