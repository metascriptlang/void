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
export const STAGE_VERTEX = 0;
export const STAGE_FRAGMENT = 1;
export const STAGE_COMPUTE = 2;
const STAGE_COUNT = 3;
const NO_SAMPLER = null as unknown as Ptr<MtlSamplerImpl>;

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

export function bindBuffer(stage: int32, native: Ptr<MtlBufferImpl>, offset: int64, slot: int32): void {
	const i = stage * MAX_STAGE_BUFFERS + slot;
	if (boundBuffers[i] == native) {
		if (boundOffsets[i] == offset) { return; }
		if (stage == STAGE_VERTEX) {
			mtlSetVertexBufferOffset(encoder, offset, slot);
		} else if (stage == STAGE_FRAGMENT) {
			mtlSetFragmentBufferOffset(encoder, offset, slot);
		} else {
			mtlComputeSetBufferOffset(computeEncoder, offset, slot);
		}
		boundOffsets[i] = offset;
		stats.offsets += 1;
		return;
	}
	if (stage == STAGE_VERTEX) {
		mtlSetVertexBuffer(encoder, native, offset, slot);
	} else if (stage == STAGE_FRAGMENT) {
		mtlSetFragmentBuffer(encoder, native, offset, slot);
	} else {
		mtlComputeSetBuffer(computeEncoder, native, offset, slot);
	}
	boundBuffers[i] = native;
	boundOffsets[i] = offset;
	stats.buffers += 1;
}

export function bindTexture(stage: int32, texture: Ptr<MtlTextureImpl>, slot: int32): void {
	const i = stage * MAX_STAGE_TEXTURES + slot;
	if (boundTextures[i] == texture) { return; }
	if (stage == STAGE_VERTEX) {
		mtlSetVertexTexture(encoder, texture, slot);
	} else if (stage == STAGE_FRAGMENT) {
		mtlSetFragmentTexture(encoder, texture, slot);
	} else {
		mtlComputeSetTexture(computeEncoder, texture, slot);
	}
	boundTextures[i] = texture;
	stats.textures += 1;
}

export function bindSampler(stage: int32, sampler: Ptr<MtlSamplerImpl>, slot: int32): void {
	const i = stage * MAX_STAGE_SAMPLERS + slot;
	if (boundSamplers[i] == sampler) { return; }
	if (stage == STAGE_VERTEX) {
		mtlSetVertexSampler(encoder, sampler, slot);
	} else if (stage == STAGE_FRAGMENT) {
		mtlSetFragmentSampler(encoder, sampler, slot);
	} else {
		mtlComputeSetSampler(computeEncoder, sampler, slot);
	}
	boundSamplers[i] = sampler;
	stats.samplers += 1;
}

export function noteLength(stage: int32, slot: int32, bytes: int64): void {
	bufferLengths[stage * GPU_MSL_LENGTHS_SLOT + slot] = bytes as uint32;
}

// The storage lengths MSL reads at GPU_MSL_LENGTHS_SLOT (Dawn's StorageBufferLengthTracker, set
// with setBytes as Dawn's ImmediatesTracker uploads them).
export function pushLengths(stage: int32): void {
	const at = stage * GPU_MSL_LENGTHS_SLOT;
	const bytes = (GPU_MSL_LENGTHS_SLOT * 4) as int64;
	if (stage == STAGE_VERTEX) {
		mtlSetVertexBytes(encoder, bufferLengths[at], bytes, GPU_MSL_LENGTHS_SLOT);
	} else if (stage == STAGE_FRAGMENT) {
		mtlSetFragmentBytes(encoder, bufferLengths[at], bytes, GPU_MSL_LENGTHS_SLOT);
	} else {
		mtlComputeSetBytes(computeEncoder, bufferLengths[at], bytes, GPU_MSL_LENGTHS_SLOT);
	}
}
