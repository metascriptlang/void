// A sampler with the settings that make it again after a context loss.

import {
	makeSampler,
	makeComparisonSampler,
	destroySampler,
	samplerAlive,
	contextGeneration,
} from "../door";
import { FilterMode, Wrap } from "../state";
import { stop } from "../stop";
import { stopOnOtherContext, stopOnReleased } from "./owner";
import { NO_SAMPLER, SamplerId } from "../handles";

// A sampler keeps its settings for the same reason a target does.
export struct Sampler {
	filter: FilterMode;
	wrap: Wrap;
	handle: SamplerId;
	generation: int32;
	comparison: boolean;
}

export function create(this typeof Sampler, filter: FilterMode, wrap: Wrap): Sampler {
	return {
		filter: filter,
		wrap: wrap,
		handle: makeSampler(filter, wrap),
		generation: contextGeneration(),
	};
}

// Passes where the reference is at most the stored depth, the comparison mapLit
// (void3d/shadowLookup.ms) makes in the shader.
export function comparing(this typeof Sampler, filter: FilterMode, wrap: Wrap): Sampler {
	return {
		filter: filter,
		wrap: wrap,
		handle: makeComparisonSampler(filter, wrap),
		generation: contextGeneration(),
		comparison: true,
	};
}

function holdsLive(this sampler: Sampler, call: string): boolean {
	if (sampler.handle == NO_SAMPLER || sampler.generation != contextGeneration()) { return false; }
	if (!samplerAlive(sampler.handle)) { stopOnReleased(call, "sampler"); }
	return true;
}

export function released(this sampler: Sampler): Sampler {
	if (sampler.holdsLive("released")) { destroySampler(sampler.handle); }
	return { ...sampler, handle: NO_SAMPLER, generation: 0 };
}

export function asHandle(this sampler: Sampler): SamplerId {
	if (sampler.handle == NO_SAMPLER) {
		stop("asHandle on a sampler with no handle; Sampler.create makes one");
	}
	if (sampler.generation != contextGeneration()) {
		stopOnOtherContext("asHandle", "sampler", sampler.generation,
			"Sampler.create makes it again");
	}
	if (!samplerAlive(sampler.handle)) { stopOnReleased("asHandle", "sampler"); }
	return sampler.handle;
}
