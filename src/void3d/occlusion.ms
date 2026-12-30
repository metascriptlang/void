// The opaque list's batches whose instances the GPU chooses (occlusion/kernels.ms): one run a
// batch, drawn from the rows a compute pass copied for it, first for the depth ahead of the scene
// and then by the scene. The order is Bevy's (occlusion_culling/mod.rs:51-61 @451aa55b1): what the
// last frame's depth does not hide is drawn, the pyramid is built from that, and what it does not
// hide either is drawn after. The first test only sorts the work: nothing is left out on its word.

import { OcclusionRuns } from "./occlusion/runs";

export { OcclusionRuns, create, cut, recorded } from "./occlusion/runs";

when (!(webgl2 || (android && !voidVulkan) || (linux && voidGles3) || voidDummy || voidCpu || raiser)) {
	import { Feature, hasFeature } from "../gpu/feature";

	export { chooseEarly, chooseLate, releaseRuns } from "./occlusion/choice";

	export function drawsRuns(): boolean {
		return hasFeature(Feature.Compute) && hasFeature(Feature.VertexStorage);
	}
} else {
	import { Mat4x4f } from "../shader/std";
	import { BufferId, ImageViewId } from "../gpu/handles";
	import { stop } from "./stop";

	export function drawsRuns(): boolean { return false; }
	export function releaseRuns(set: OcclusionRuns): void {}
	export function chooseEarly(
		this set: OcclusionRuns, kept: BufferId, width: int32, height: int32, sign: float32,
	): void {
		stop("the occlusion test in a build with no compute backend");
	}
	export function chooseLate(
		this set: OcclusionRuns, kept: BufferId, depth: ImageViewId, toClip: Mat4x4f, sign: float32,
	): void {
		stop("the occlusion test in a build with no compute backend");
	}
}
