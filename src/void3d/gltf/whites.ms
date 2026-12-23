import { GltfError } from "../gltfJson";
import { MapRole, NO_MAP, holdsColour } from "../gltfPhysical";
import { FilterMode, Wrap } from "../../gpu/state";
import { TextureData } from "../texture";
import { TextureMipFilter } from "../textureMip";
import { NO_TEXTURE_INDEX, GltfPbrMaps, GltfMaterial, GltfData } from "./data";
import { MaterialRead } from "./materialRead";
import { Sampling } from "./textures";
import { heldPbrMaps } from "./materialMaps";

const WHITE_TEXEL: uint32 = 0xFFFFFFFF;

function sharedSampling(
	textures: Readonly<Span<TextureData>>,
	material: GltfMaterial,
): Result<Sampling, GltfError> {
	let shared: Sampling =
		{ filter: FilterMode.Linear, wrap: Wrap.Clamp, mipFilter: TextureMipFilter.None };
	let found: boolean = false;
	const maps = material.pbrMaps;
	const packed: int32 = maps === null ? NO_TEXTURE_INDEX : maps.metalRough;
	const occluding: int32 = maps === null ? NO_TEXTURE_INDEX : maps.occlusion;
	for (const index of [
		material.texture, material.emissiveTexture, material.normalTexture, packed, occluding,
	]) {
		if (index == NO_TEXTURE_INDEX) { continue; }
		const mipped: boolean = textures[index].mipFilter != TextureMipFilter.None;
		const sampling: Sampling = {
			filter: textures[index].filter,
			minFilter: textures[index].minFilter,
			wrap: textures[index].wrap,
			wrapV: textures[index].wrapV,
			mipFilter: mipped ? textures[index].mipFilter : shared.mipFilter,
		};
		if (found && (sampling.filter != shared.filter || sampling.minFilter != shared.minFilter ||
			sampling.wrap != shared.wrap || sampling.wrapV != shared.wrapV)) {
			return Result.err(GltfError.UnsupportedSampler);
		}
		shared = sampling;
		found = true;
	}
	return Result.ok(shared);
}

function whiteFor(ref data: GltfData, ref whites: Vec<int32>, sampling: Sampling): int32 {
	for (const index of whites) {
		if (data.textures[index].filter == sampling.filter
			&& data.textures[index].minFilter == sampling.minFilter
			&& data.textures[index].wrap == sampling.wrap
			&& data.textures[index].wrapV == sampling.wrapV
			&& data.textures[index].mipFilter == sampling.mipFilter) {
			return index;
		}
	}
	const index: int32 = data.textures.length as int32;
	data.textures.push({
		pixels: [WHITE_TEXEL], width: 1, height: 1,
		filter: sampling.filter, minFilter: sampling.minFilter,
		wrap: sampling.wrap, wrapV: sampling.wrapV,
		mipFilter: sampling.mipFilter,
	});
	whites.push(index);
	return index;
}

const PLAIN_SAMPLING: Sampling = {
	filter: FilterMode.Linear, minFilter: null, wrap: Wrap.Repeat, wrapV: null,
	mipFilter: TextureMipFilter.None,
};

// Gives a material the white texture for each role it needs and has no image for: the emissive
// map of an emitting one, and the base texture of an emitting or normal-mapped one.
export function substituteWhites(
	ref data: GltfData,
	ref reads: Vec<MaterialRead>,
): Result<void, GltfError> {
	let whites: Vec<int32> = [];
	for (let i = 0; i < (reads.length as int32); i++) {
		const material: GltfMaterial = data.materials[i];
		let physical = material.physical;
		if (physical !== null) {
			physical.white = whiteFor(data, whites, PLAIN_SAMPLING);
			data.materials[i].physical = physical;
			reads[i].material = data.materials[i];
			continue;
		}
		const sampling: Sampling = try sharedSampling(data.textures, material);
		const wantsEmissive: boolean =
			reads[i].emits && material.emissiveTexture == NO_TEXTURE_INDEX;
		const maps = material.pbrMaps;
		const wantsBase: boolean = (reads[i].emits || material.normalTexture != NO_TEXTURE_INDEX
			|| maps !== null || material.unlit) && material.texture == NO_TEXTURE_INDEX;
		const wantsPacked: boolean = maps !== null && maps.metalRough == NO_TEXTURE_INDEX;
		const wantsOcclusion: boolean = maps !== null && maps.occlusion == NO_TEXTURE_INDEX;
		if (wantsEmissive || wantsBase || wantsPacked || wantsOcclusion) {
			const white: int32 = whiteFor(data, whites, sampling);
			if (wantsEmissive) { data.materials[i].emissiveTexture = white; }
			if (wantsBase) { data.materials[i].texture = white; }
			if (wantsPacked || wantsOcclusion) {
				let filled: GltfPbrMaps = reads[i].heldPbrMaps();
				if (wantsPacked) { filled.metalRough = white; }
				if (wantsOcclusion) { filled.occlusion = white; }
				data.materials[i].pbrMaps = filled;
			}
		}
		reads[i].material = data.materials[i];
	}
	return Result.ok(null);
}

function markPhysical(
	ref data: GltfData, material: Readonly<GltfMaterial>, colours: boolean,
): void {
	const physical = material.physical;
	if (physical === null) { return; }
	for (let role = 0; role < physical.roles.length; role++) {
		const at: int32 = physical.roles[role];
		if (at == NO_MAP || holdsColour(role as MapRole) != colours) { continue; }
		data.textures[physical.maps[at].texture].dataTexels = !colours;
	}
}

// A texture that a colour role reads too is averaged as colour.
export function markDataTexels(ref data: GltfData): void {
	for (const material of data.materials) {
		const maps = material.pbrMaps;
		const packed: int32 = maps === null ? NO_TEXTURE_INDEX : maps.metalRough;
		const occluding: int32 = maps === null ? NO_TEXTURE_INDEX : maps.occlusion;
		for (const index of [material.normalTexture, packed, occluding]) {
			if (index != NO_TEXTURE_INDEX) { data.textures[index].dataTexels = true; }
		}
		markPhysical(data, material, false);
	}
	for (const material of data.materials) {
		markPhysical(data, material, true);
		for (const index of [material.texture, material.emissiveTexture]) {
			if (index != NO_TEXTURE_INDEX) { data.textures[index].dataTexels = false; }
		}
	}
}
