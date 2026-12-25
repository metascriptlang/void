import {
	makeCubeImage,
	makeImage,
	makeTextureView,
	makeSampler,
	contextGeneration,
	destroyImage,
	destroySampler,
	destroyView,
} from "../../gpu/door";
import { FilterMode, Wrap } from "../../gpu/state";
import { stop } from "../stop";
import { Renderer } from "./state";
import { NO_IMAGE, NO_SAMPLER, NO_VIEW } from "../../gpu/handles";

export function makeStandIns(renderer: Renderer): void {
	const black: uint32[] = [0, 0, 0, 0, 0, 0];
	renderer.blackCube = makeCubeImage(black, 1);
	renderer.blackCubeView = makeTextureView(renderer.blackCube);
	renderer.blackCubeSampler = makeSampler(FilterMode.Linear, Wrap.Clamp);
	if (renderer.blackCube == NO_IMAGE || renderer.blackCubeView == NO_VIEW ||
		renderer.blackCubeSampler == NO_SAMPLER) {
		stop("the GPU refused the 1x1 black cube a pbr key reads without an environment");
	}
	const clear: uint32[] = [0];
	renderer.clearTexel = makeImage(clear, 1, 1);
	renderer.clearTexelView = makeTextureView(renderer.clearTexel);
	if (renderer.clearTexel == NO_IMAGE || renderer.clearTexelView == NO_VIEW) {
		stop("the GPU refused the 1x1 clear texel a lit key reads without a cookie");
	}
}

export function closeStandIns(renderer: Renderer): void {
	const current: boolean = renderer.generation == contextGeneration();
	if (renderer.blackCube != NO_IMAGE && current) {
		destroyView(renderer.blackCubeView);
		destroyImage(renderer.blackCube);
		destroySampler(renderer.blackCubeSampler);
	}
	if (renderer.clearTexel != NO_IMAGE && current) {
		destroyView(renderer.clearTexelView);
		destroyImage(renderer.clearTexel);
	}
	renderer.blackCube = NO_IMAGE;
	renderer.blackCubeView = NO_VIEW;
	renderer.blackCubeSampler = NO_SAMPLER;
	renderer.clearTexel = NO_IMAGE;
	renderer.clearTexelView = NO_VIEW;
}
