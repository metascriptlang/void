import { Vec3 } from "../../math/math3d";
import { ParticleSortMode } from "../asset";
import { AxisRows } from "../spawnRun";
import {
	ALIVE_ARGS_OFFSET, GpuSimState, SORT_ARGS_OFFSET, SORT_BLOCK, aliveArgs, columnsBuffer,
} from "../gpuExecutor";
import { bindKernel } from "../gpuKernel";
import { CullList, Listed, Seen, culled, destroy } from "../gpuCull";
import { shaderCompute } from "../../shader/program";
import { vec4f } from "../../shader/std";
import { DOOR_BUFFER_STORAGE, doorDestroyBuffer, doorMakeBuffer } from "../../gpu/doorGpu.ms";
import {
	applyComputeUniformsOf, beginComputePass, computeDispatchIndirect, endComputePass,
} from "../../gpu/doorCompute.ms";
import { KeyParams, simKeysCs } from "./keys";
import { SortParams, simMergeCs, simSortBlocksCs } from "./sort";
import { BufferId, NO_BUFFER } from "../../gpu/handles";

shaderCompute(simKeysProgram, simKeysCs, [64, 1, 1]);
shaderCompute(simSortBlocksProgram, simSortBlocksCs, [128, 1, 1]);
shaderCompute(simMergeProgram, simMergeCs, [64, 1, 1]);

// A drawn system's scratch: the keys and slots, and the other half a merge writes; 0 until a sort
// first needs them, so an unsorted system holds none; and the list of what a camera sees.
export struct GpuOrder {
	keys: BufferId[2];
	slots: BufferId[2];
	capacity: int32;
	seen: CullList;
}

export function none(this typeof GpuOrder): GpuOrder {
	return {
		keys: [NO_BUFFER, NO_BUFFER], slots: [NO_BUFFER, NO_BUFFER],
		capacity: 0, seen: CullList.none(),
	};
}

export function destroy(this ref order: GpuOrder): void {
	freeSort(order);
	let seen = order.seen;
	seen.destroy();
	order.seen = seen;
}

function freeSort(ref order: GpuOrder): void {
	for (let i = 0; i < 2; i++) {
		if (order.keys[i] != NO_BUFFER) { doorDestroyBuffer(order.keys[i]); }
		if (order.slots[i] != NO_BUFFER) { doorDestroyBuffer(order.slots[i]); }
		order.keys[i] = NO_BUFFER;
		order.slots[i] = NO_BUFFER;
	}
	order.capacity = 0;
}

// Where the draw is seen from and how its particles are ordered; positions reach the world by
// `toWorld`.
export struct DrawView {
	sort: ParticleSortMode;
	eye: Vec3;
	forward: Vec3;
	toWorld: AxisRows;
	seen: Seen;
}

function reserveSort(ref order: GpuOrder, capacity: int32): void {
	if (order.capacity == capacity) { return; }
	freeSort(order);
	for (let i = 0; i < 2; i++) {
		order.keys[i] = doorMakeBuffer(DOOR_BUFFER_STORAGE, [], (capacity as int64) * 4);
		order.slots[i] = doorMakeBuffer(DOOR_BUFFER_STORAGE, [], (capacity as int64) * 4);
	}
	order.capacity = capacity;
}

function recordKeys(order: GpuOrder, sim: GpuSimState, view: DrawView, shown: Listed): void {
	const params: KeyParams[1] = [{
		shape: vec4f(
			sim.stride as float32, shown.counter as float32, (view.sort as int32) as float32, 0.0,
		),
		toX: view.toWorld.x, toY: view.toWorld.y, toZ: view.toWorld.z,
		eye: vec4f(view.eye.x, view.eye.y, view.eye.z, 0.0),
		forward: vec4f(view.forward.x, view.forward.y, view.forward.z, 0.0),
	}];
	const storage: uint32[5] = [
		sim.columnsBuffer(), shown.slots, shown.counters, order.keys[0], order.slots[0],
	];
	bindKernel(simKeysProgram, storage[0..5]);
	applyComputeUniformsOf(0, params[0..1]);
	computeDispatchIndirect(sim.aliveArgs(), ALIVE_ARGS_OFFSET);
}

// Answers which half of the scratch holds the slots in order.
function recordSort(order: GpuOrder, sim: GpuSimState, shown: Listed): int32 {
	const counter = shown.counter as float32;
	const blocks: SortParams[1] = [{ shape: vec4f(counter, SORT_BLOCK as float32, 0.0, 0.0) }];
	const sorted: uint32[3] = [shown.counters, order.keys[0], order.slots[0]];
	bindKernel(simSortBlocksProgram, sorted[0..3]);
	applyComputeUniformsOf(0, blocks[0..1]);
	computeDispatchIndirect(sim.aliveArgs(), SORT_ARGS_OFFSET);
	let from: int32 = 0;
	for (let run: int32 = SORT_BLOCK; run < sim.capacity; run = run * 2) {
		const merge: SortParams[1] = [{ shape: vec4f(counter, run as float32, 0.0, 0.0) }];
		const to: int32 = 1 - from;
		const merged: uint32[5] = [
			shown.counters, order.keys[from], order.slots[from], order.keys[to], order.slots[to],
		];
		bindKernel(simMergeProgram, merged[0..5]);
		applyComputeUniformsOf(0, merge[0..1]);
		computeDispatchIndirect(sim.aliveArgs(), ALIVE_ARGS_OFFSET);
		from = to;
	}
	return from;
}

// Records the cull and the sort of `sim`'s alive list; answers the slots to draw, in draw order.
export function ordered(ref order: GpuOrder, sim: GpuSimState, view: DrawView): Listed {
	let list = order.seen;
	const shown = culled(list, sim, view.toWorld, view.seen);
	order.seen = list;
	if (view.sort == ParticleSortMode.None) { return shown; }
	reserveSort(order, sim.capacity);
	recordKeys(order, sim, view, shown);
	const half = recordSort(order, sim, shown);
	return { ...shown, slots: order.slots[half] };
}

// The slots of `sim`'s alive list in `view`'s order, in a pass of its own.
export function orderGpu(ref order: GpuOrder, sim: GpuSimState, view: DrawView): BufferId {
	beginComputePass();
	const listed = ordered(order, sim, view);
	endComputePass();
	return listed.slots;
}
