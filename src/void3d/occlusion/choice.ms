// The GPU's half of occlusion.ms: its buffers and the two passes over a frame's runs. Only a build
// with compute carries it.
import {
	DrawRun, OCCLUSION_GROUP, OcclusionParams, PHASE_EARLY, PHASE_LATE, PYRAMID_LEVELS, RunItem,
	chooseCs,
} from "./kernels";
import { DepthPyramid } from "./levels";
import { build, holds, release, reserve } from "./pyramid";
import { OcclusionRuns, PHASES, RECORD_BYTES, ROW_BYTES } from "./runs";
import {
	DOOR_BUFFER_INDIRECT, DOOR_BUFFER_STORAGE, DOOR_BUFFER_VERTEX, doorMakeBuffer,
	doorUpdateBufferRangeOf,
} from "../../gpu/doorGpu.ms";
import {
	applyComputePipeline, applyComputeResources, applyComputeUniformsOf, beginComputePass,
	computeDispatch, computePipelineFor, endComputePass,
} from "../../gpu/doorCompute.ms";
import { contextGeneration } from "../../gpu/door";
import { destroyBuffer } from "../../gpu/draw";
import { BufferId, ImageViewId, NO_BUFFER } from "../../gpu/handles";
import { Mat4x4f, Vec4f, vec4f } from "../../shader/std";
import { shaderCompute } from "../../shader/program";
import { stop } from "../stop";

const MIN_ITEMS: int32 = 1024;
const MIN_RUNS: int32 = 64;

shaderCompute(chooseProgram, chooseCs, [64, 1, 1]);

function makeStorage(bytes: int64, also: int32): BufferId {
	const made: BufferId = doorMakeBuffer(DOOR_BUFFER_STORAGE | also, [], bytes);
	if (made == NO_BUFFER) { stop(`could not make an occlusion buffer of ${bytes} bytes`); }
	return made;
}

function reserveRuns(set: OcclusionRuns): void {
	const generation: int32 = contextGeneration();
	const items: int32 = set.items.length as int32;
	const runs: int32 = set.runs.length as int32;
	if (set.generation == generation && items <= set.itemCapacity && runs <= set.runCapacity) {
		return;
	}
	releaseBuffers(set);
	set.itemCapacity = Math.max(MIN_ITEMS, items * 3 / 2);
	set.runCapacity = Math.max(MIN_RUNS, runs * 3 / 2);
	const room: int64 = set.itemCapacity as int64;
	set.itemBuffer = makeStorage(room * (sizeof(RunItem) as int64), 0);
	set.rejectedBuffer = makeStorage(room * (sizeof(RunItem) as int64), 0);
	set.rowBuffer = makeStorage(room * (ROW_BYTES * PHASES as int64), DOOR_BUFFER_VERTEX);
	set.runBuffer = makeStorage((set.runCapacity as int64) * (sizeof(DrawRun) as int64), 0);
	set.recordBuffer = makeStorage(
		(set.runCapacity * PHASES as int64) * RECORD_BYTES, DOOR_BUFFER_INDIRECT);
	set.tallyBuffer = makeStorage(4, 0);
	set.generation = generation;
}

function releaseBuffers(set: OcclusionRuns): void {
	const live: boolean = set.generation == contextGeneration();
	for (const buffer of [set.itemBuffer, set.rejectedBuffer, set.rowBuffer, set.runBuffer,
		set.recordBuffer, set.tallyBuffer]) {
		if (live && buffer != NO_BUFFER) { destroyBuffer(buffer); }
	}
	set.itemBuffer = NO_BUFFER;
	set.rejectedBuffer = NO_BUFFER;
	set.rowBuffer = NO_BUFFER;
	set.runBuffer = NO_BUFFER;
	set.recordBuffer = NO_BUFFER;
	set.tallyBuffer = NO_BUFFER;
	set.itemCapacity = 0;
	set.runCapacity = 0;
}

export function releaseRuns(set: OcclusionRuns): void {
	releaseBuffers(set);
	set.pyramid.release();
}

function paramsOf(set: OcclusionRuns, phase: float32, tested: boolean): OcclusionParams {
	const pyramid: DepthPyramid = set.pyramid;
	const count: int32 = tested ? pyramid.levels.length as int32 : 0;
	let levels: Vec4f[PYRAMID_LEVELS] = [vec4f(1.0, 1.0, 0.0, 0.0)];
	for (let k = 0; k < count; k++) { levels[k] = pyramid.levels[k]; }
	return {
		counts: vec4f(set.items.length as float32, set.runs.length as float32, phase, 0.0),
		depth: vec4f(pyramid.sign, count as float32, 0.0, 0.0),
		toClip: pyramid.toClip,
		levels: levels,
	};
}

// The late pass reads what the early one rejected, and is given the first list where that one was
// written, which it never writes.
function choose(set: OcclusionRuns, kept: BufferId, phase: float32, tested: boolean): void {
	const early: boolean = phase == PHASE_EARLY;
	const block: OcclusionParams[1] = [paramsOf(set, phase, tested)];
	const buffers: uint32[8] = [
		early ? set.itemBuffer : set.rejectedBuffer, kept, set.runBuffer, set.rowBuffer,
		set.pyramid.cells, early ? set.rejectedBuffer : set.itemBuffer, set.tallyBuffer,
		set.recordBuffer,
	];
	applyComputePipeline(computePipelineFor(chooseProgram) as uint32);
	applyComputeResources(buffers[0..8], [], [], []);
	applyComputeUniformsOf(0, block[0..1]);
	computeDispatch(((set.items.length as int32) + OCCLUSION_GROUP - 1) / OCCLUSION_GROUP, 1, 1);
}

// Uploads the cut and lets the GPU choose, from the rows of `kept`, what the last frame's depth
// does not hide; everything when it holds none of this size.
export function chooseEarly(
	this set: OcclusionRuns, kept: BufferId, width: int32, height: int32, sign: float32,
): void {
	if (set.runs.length == 0) { return; }
	reserveRuns(set);
	const tested: boolean = set.pyramid.holds(width, height, sign);
	set.pyramid.reserve(width, height);
	const none: uint32[1] = [0];
	if (doorUpdateBufferRangeOf(set.itemBuffer, 0, set.items[0..set.items.length]) != 1 ||
		doorUpdateBufferRangeOf(set.runBuffer, 0, set.runs[0..set.runs.length]) != 1 ||
		doorUpdateBufferRangeOf(set.recordBuffer, 0, set.records[0..set.records.length]) != 1 ||
		doorUpdateBufferRangeOf(set.tallyBuffer, 0, none[0..1]) != 1) {
		stop("the occlusion buffers refused the frame's items");
	}
	beginComputePass();
	choose(set, kept, PHASE_EARLY, tested);
	endComputePass();
}

// Builds the pyramid from `depth`, which holds what the early choice drew, and lets the GPU choose
// what it does not hide of the rest.
export function chooseLate(
	this set: OcclusionRuns, kept: BufferId, depth: ImageViewId, toClip: Mat4x4f, sign: float32,
): void {
	if (set.runs.length == 0) { return; }
	beginComputePass();
	set.pyramid.build(depth, toClip, sign);
	choose(set, kept, PHASE_LATE, true);
	endComputePass();
}
