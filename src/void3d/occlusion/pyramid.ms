// Builds a depth pyramid from the depth a frame drew. Only a build with compute carries it
// (occlusion.ms).
import { contextGeneration } from "../../gpu/door";
import { DOOR_BUFFER_STORAGE, doorMakeBuffer } from "../../gpu/doorGpu.ms";
import {
	applyComputePipeline, applyComputeResources, applyComputeUniformsOf, computeDispatch,
	computePipelineFor,
} from "../../gpu/doorCompute.ms";
import { destroyBuffer } from "../../gpu/draw";
import { ImageViewId, NO_BUFFER } from "../../gpu/handles";
import { shaderCompute } from "../../shader/program";
import { Mat4x4f } from "../../shader/std";
import { stop } from "../stop";
import { PyramidParams, pyramidFirstCs, pyramidNextCs } from "./kernels";
import { DepthPyramid, cellsOf, firstParams, pyramidLevels, written } from "./levels";

const GROUP_SIDE: int32 = 8;

shaderCompute(pyramidFirstProgram, pyramidFirstCs, [8, 8, 1]);
shaderCompute(pyramidNextProgram, pyramidNextCs, [8, 8, 1]);

// Whether it holds what a frame of `sign` drew at this size, for the next one to test against.
export function holds(
	this pyramid: Readonly<DepthPyramid>, width: int32, height: int32, sign: float32,
): boolean {
	return pyramid.generation != 0 && pyramid.generation == contextGeneration() &&
		pyramid.width == width && pyramid.height == height && pyramid.sign == sign;
}

export function reserve(this pyramid: DepthPyramid, width: int32, height: int32): void {
	const live: boolean = pyramid.cells != NO_BUFFER && pyramid.generation == contextGeneration();
	if (live && pyramid.width == width && pyramid.height == height) { return; }
	pyramid.levels = pyramidLevels(width, height);
	pyramid.width = width;
	pyramid.height = height;
	const cells: int32 = cellsOf(pyramid.levels);
	if (live && cells <= pyramid.capacity) {
		pyramid.generation = 0;
		return;
	}
	pyramid.release();
	pyramid.cells = doorMakeBuffer(DOOR_BUFFER_STORAGE, [], (cells as int64) * 4);
	if (pyramid.cells == NO_BUFFER) { stop(`could not make a depth pyramid of ${cells} cells`); }
	pyramid.capacity = cells;
}

export function release(this pyramid: DepthPyramid): void {
	if (pyramid.cells != NO_BUFFER && pyramid.generation == contextGeneration()) {
		destroyBuffer(pyramid.cells);
	}
	pyramid.cells = NO_BUFFER;
	pyramid.capacity = 0;
	pyramid.generation = 0;
}

function reduce(
	program: int32, params: PyramidParams, resources: Readonly<Span<uint32>>,
): void {
	const block: PyramidParams[1] = [params];
	applyComputePipeline(computePipelineFor(program) as uint32);
	applyComputeResources(resources, [], [], []);
	applyComputeUniformsOf(0, block[0..1]);
	computeDispatch(
		((params.write.x as int32) + GROUP_SIDE - 1) / GROUP_SIDE,
		((params.write.y as int32) + GROUP_SIDE - 1) / GROUP_SIDE, 1,
	);
}

// Fills it from `depth` in the open compute pass, seen through `toClip`; `sign` is -1 for a depth
// that runs from 1 at the near plane.
export function build(
	this pyramid: DepthPyramid, depth: ImageViewId, toClip: Mat4x4f, sign: float32,
): void {
	reduce(pyramidFirstProgram,
		firstParams(pyramid.width, pyramid.height, pyramid.levels[0], sign),
		[depth, pyramid.cells]);
	for (let k: int32 = 1; k < (pyramid.levels.length as int32); k++) {
		reduce(pyramidNextProgram,
			{ read: pyramid.levels[k - 1], write: written(pyramid.levels[k], sign) },
			[pyramid.cells]);
	}
	pyramid.toClip = toClip;
	pyramid.sign = sign;
	pyramid.generation = contextGeneration();
}
