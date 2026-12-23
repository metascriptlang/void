import { GPU_MSL_LENGTHS_SLOT } from "../types.ms";
import { NO_BUFFER } from "./buffer";
import { computeEncoder, encoder } from "./frame";
import { NO_TEXTURE } from "./texture";
import {
	MtlBufferImpl,
	MtlSamplerImpl,
	MtlTextureImpl,
	mtlComputeSetBuffer,
	mtlComputeSetBufferOffset,
	mtlComputeSetBytes,
	mtlComputeSetSampler,
	mtlComputeSetTexture,
	mtlSetFragmentBuffer,
	mtlSetFragmentBufferOffset,
	mtlSetFragmentBytes,
	mtlSetFragmentSampler,
	mtlSetFragmentTexture,
	mtlSetVertexBuffer,
	mtlSetVertexBufferOffset,
	mtlSetVertexBytes,
	mtlSetVertexSampler,
	mtlSetVertexTexture,
} from "./metal.h";

export const MAX_STAGE_TEXTURES = 32;
export const MAX_STAGE_SAMPLERS = 16;
const MAX_STAGE_BUFFERS = 31;
const STAGE_COUNT = 3;
const NO_SAMPLER = null as unknown as Ptr<MtlSamplerImpl>;

export enum Stage {
	Vertex,
	Fragment,
	Compute,
}

export struct BindStats {
	buffers: int64;
	offsets: int64;
	textures: int64;
	samplers: int64;
}

let boundBuffers: Vec<Ptr<MtlBufferImpl>> = [];
let boundOffsets: Vec<int64> = [];
let boundTextures: Vec<Ptr<MtlTextureImpl>> = [];
let boundSamplers: Vec<Ptr<MtlSamplerImpl>> = [];
// Per stage, the bytes of the storage binding at each buffer slot below GPU_MSL_LENGTHS_SLOT.
let bufferLengths: Vec<uint32> = [];
let stats: BindStats = { buffers: 0 };

export function bindStats(): BindStats { return stats; }

export function clearBinds(): void {
	boundBuffers.setLength(STAGE_COUNT * MAX_STAGE_BUFFERS);
	boundOffsets.setLength(STAGE_COUNT * MAX_STAGE_BUFFERS);
	boundTextures.setLength(STAGE_COUNT * MAX_STAGE_TEXTURES);
	boundSamplers.setLength(STAGE_COUNT * MAX_STAGE_SAMPLERS);
	bufferLengths.setLength(STAGE_COUNT * GPU_MSL_LENGTHS_SLOT);
	bufferLengths.fill(0);
	boundBuffers.fill(NO_BUFFER);
	boundOffsets.fill(0);
	boundTextures.fill(NO_TEXTURE);
	boundSamplers.fill(NO_SAMPLER);
}

@inline export function bindBuffer(
	stage: Stage,
	native: Ptr<MtlBufferImpl>,
	offset: int64,
	slot: int32,
): void {
	const i = (stage as int32) * MAX_STAGE_BUFFERS + slot;
	if (boundBuffers[i] == native) {
		if (boundOffsets[i] == offset) { return; }
		match (stage) {
			Stage.Vertex => { mtlSetVertexBufferOffset(encoder, offset, slot); },
			Stage.Fragment => { mtlSetFragmentBufferOffset(encoder, offset, slot); },
			Stage.Compute => { mtlComputeSetBufferOffset(computeEncoder, offset, slot); },
		}
		boundOffsets[i] = offset;
		stats.offsets += 1;
		return;
	}
	match (stage) {
		Stage.Vertex => { mtlSetVertexBuffer(encoder, native, offset, slot); },
		Stage.Fragment => { mtlSetFragmentBuffer(encoder, native, offset, slot); },
		Stage.Compute => { mtlComputeSetBuffer(computeEncoder, native, offset, slot); },
	}
	boundBuffers[i] = native;
	boundOffsets[i] = offset;
	stats.buffers += 1;
}

@inline export function bindTexture(stage: Stage, texture: Ptr<MtlTextureImpl>, slot: int32): void {
	const i = (stage as int32) * MAX_STAGE_TEXTURES + slot;
	if (boundTextures[i] == texture) { return; }
	match (stage) {
		Stage.Vertex => { mtlSetVertexTexture(encoder, texture, slot); },
		Stage.Fragment => { mtlSetFragmentTexture(encoder, texture, slot); },
		Stage.Compute => { mtlComputeSetTexture(computeEncoder, texture, slot); },
	}
	boundTextures[i] = texture;
	stats.textures += 1;
}

@inline export function bindSampler(stage: Stage, sampler: Ptr<MtlSamplerImpl>, slot: int32): void {
	const i = (stage as int32) * MAX_STAGE_SAMPLERS + slot;
	if (boundSamplers[i] == sampler) { return; }
	match (stage) {
		Stage.Vertex => { mtlSetVertexSampler(encoder, sampler, slot); },
		Stage.Fragment => { mtlSetFragmentSampler(encoder, sampler, slot); },
		Stage.Compute => { mtlComputeSetSampler(computeEncoder, sampler, slot); },
	}
	boundSamplers[i] = sampler;
	stats.samplers += 1;
}

@inline export function noteLength(stage: Stage, slot: int32, bytes: int64): void {
	bufferLengths[(stage as int32) * GPU_MSL_LENGTHS_SLOT + slot] = bytes as uint32;
}

// The storage lengths MSL reads at GPU_MSL_LENGTHS_SLOT (Dawn's StorageBufferLengthTracker, set
// with setBytes as Dawn's ImmediatesTracker uploads them).
@inline export function pushLengths(stage: Stage): void {
	const slot = GPU_MSL_LENGTHS_SLOT;
	const at = (stage as int32) * slot;
	const bytes = (slot * 4) as int64;
	match (stage) {
		Stage.Vertex => { mtlSetVertexBytes(encoder, bufferLengths[at], bytes, slot); },
		Stage.Fragment => { mtlSetFragmentBytes(encoder, bufferLengths[at], bytes, slot); },
		Stage.Compute => { mtlComputeSetBytes(computeEncoder, bufferLengths[at], bytes, slot); },
	}
}
