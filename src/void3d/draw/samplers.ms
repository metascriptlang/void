import { contextGeneration, destroySampler, makeSampler, makeSamplerEx } from "../../gpu/door";
import { FilterMode, Wrap } from "../../gpu/state";
import {
	MAX_TEXTURE_MIP_LEVELS,
	TextureMipFilter,
	TextureSampler2D,
	SamplerCall,
} from "../textureMip";
import { TextureData } from "../texture";
import { DrawContext, SAMPLER_SETTINGS } from "./context";
import { NO_SAMPLER, SamplerId } from "../../gpu/handles";

export function samplerSlot(filter: FilterMode, wrap: Wrap): int32 {
	const row: int32 = match (filter) {
		FilterMode.Nearest => 0,
		FilterMode.Linear => 3,
	};
	const column: int32 = match (wrap) {
		Wrap.Clamp => 0,
		Wrap.Repeat => 1,
		Wrap.Mirror => 2,
	};
	return row + column;
}

// Heaps' DirectXDriver shares one sampler state per setting (`samplerStates`), as PipelineCache
// shares a pipeline per key, and like it the cache belongs to one GPU context.
function refreshSamplers(context: DrawContext): void {
	const generation: int32 = contextGeneration();
	if (context.samplerGeneration == generation) { return; }
	forgetSamplers(context);
	context.samplerGeneration = generation;
}

function forgetSamplers(context: DrawContext): void {
	for (let i = 0; i < SAMPLER_SETTINGS; i++) { context.samplers[i] = NO_SAMPLER; }
	context.mipSamplers.shrink(0);
}

export function closeSamplers(context: DrawContext): void {
	if (context.samplerGeneration == contextGeneration()) {
		for (const sampler of context.samplers) {
			if (sampler != NO_SAMPLER) { destroySampler(sampler); }
		}
		for (const entry of context.mipSamplers) { destroySampler(entry.id); }
	}
	forgetSamplers(context);
}

function samplerFor(context: DrawContext, filter: FilterMode, wrap: Wrap): SamplerId {
	refreshSamplers(context);
	const at: int32 = samplerSlot(filter, wrap);
	if (context.samplers[at] == NO_SAMPLER) { context.samplers[at] = makeSampler(filter, wrap); }
	return context.samplers[at];
}

export function linearClampSampler(this context: DrawContext): SamplerId {
	return samplerFor(context, FilterMode.Linear, Wrap.Clamp);
}

// Smooth within a level and never between two.
export function levelSampler(this context: DrawContext): SamplerId {
	return mipSamplerFor(context, {
		minFilter: FilterMode.Linear, magFilter: FilterMode.Linear, mipFilter: TextureMipFilter.Nearest,
		wrapU: Wrap.Clamp, wrapV: Wrap.Clamp, minLod: 0.0, maxLod: MAX_TEXTURE_MIP_LEVELS as float32,
		maxAnisotropy: 1,
	});
}

// One sampler per distinct sampling, shared as the six above are; 0 when the door refuses it.
function mipSamplerFor(context: DrawContext, sampling: TextureSampler2D): SamplerId {
	refreshSamplers(context);
	for (const entry of context.mipSamplers) {
		if (entry.sampling.sameSampling(sampling)) { return entry.id; }
	}
	const call: SamplerCall = sampling.doorCall();
	const id: SamplerId = makeSamplerEx(
		call.minFilter, call.magFilter, call.mipFilter, call.wrapU, call.wrapV,
		call.minLod, call.maxLod, call.maxAnisotropy,
	);
	if (id != NO_SAMPLER) { context.mipSamplers.push({ sampling: sampling, id: id }); }
	return id;
}

export function hasMips(this context: DrawContext, index: int32): boolean {
	return index < (context.textureMips.length as int32) &&
		(context.textureMips[index].levels.length as int32) > 0;
}

export function samplerAt(context: DrawContext, index: int32): SamplerId {
	if (context.hasMips(index)) {
		return mipSamplerFor(context, context.textureMips[index].sampler);
	}
	const data: TextureData = context.textureData[index];
	const minFilter: FilterMode = data.minFilter ?? data.filter;
	const wrapV: Wrap = data.wrapV ?? data.wrap;
	const unmipped: boolean = data.mipFilter == TextureMipFilter.None;
	if (unmipped && minFilter == data.filter && wrapV == data.wrap) {
		return samplerFor(context, data.filter, data.wrap);
	}
	if (unmipped) {
		return mipSamplerFor(context, {
			...TextureSampler2D.unmipped(data.filter, data.wrap),
			minFilter: minFilter,
			wrapV: wrapV,
		});
	}
	return mipSamplerFor(context, {
		...TextureSampler2D.unmipped(data.filter, data.wrap),
		minFilter: minFilter,
		wrapV: wrapV,
		mipFilter: data.mipFilter,
		maxLod: (MAX_TEXTURE_MIP_LEVELS - 1) as float32,
	});
}
