// The live particles a camera can show, listed before the draw's sort as Unity's output update lists them
// (VFXOutputUpdate.template:68-75, :164-174 @09e812d): a sphere around each against the six planes of the
// view. What is outside costs neither an instance nor a vertex. The list keeps no order of its own.

import { Column, Word } from "./simBlocks";
import { MOVE_X, MOVE_Y, MOVE_Z, POS_X, POS_Y, POS_Z, SIZE_X, SIZE_Y, SIZE_Z } from "./columns";
import { Vec4 } from "../math/math3d";
import { AxisRows } from "./spawnRun";
import { throughRows } from "./visual";
import {
	ALIVE_ARGS_OFFSET, GpuSimState, SimInput, aliveArgs, aliveCounter, aliveList, cell, columnsBuffer, countersBuffer,
} from "./gpuExecutor";
import { Counter } from "./stepBindings";
import { shaderCompute } from "../shader/program";
import {
	Vec4f, abs, access, atomicAdd, atomicLoad, atomicStore, binding, dot, length, vec2i, vec2u, vec3f, vec4f,
} from "../shader/std";
import { DOOR_BUFFER_STORAGE, doorDestroyBuffer, doorMakeBuffer } from "../gpu/doorGpu.ms";
import {
	applyComputePipeline, applyComputeResources, applyComputeUniformsOf, computeDispatch, computeDispatchIndirect,
	computePipelineFor,
} from "../gpu/doorCompute.ms";

export const PLANES: int32 = 6;

export struct CullParams {
	// x the columns' stride, y the alive list's counter.
	shape: Vec4f;
	toX: Vec4f;
	toY: Vec4f;
	toZ: Vec4f;
	// How far a particle reaches from its place: x halves of its diagonal, y of its heights, z of its
	// velocities, and w more.
	reach: Vec4f;
	// Inwards, a unit normal and its distance.
	planes: Vec4f[PLANES];
}

export struct CullBeginBindings {
	@binding(0) @access(read_write) seen: Counter[];
}

export struct CullBindings {
	@binding(0) params: CullParams;
	@binding(0) @access(read) columns: Column[];
	@binding(1) @access(read) alive: Word[];
	@binding(2) @access(read_write) counters: Counter[];
	@binding(3) @access(read_write) slots: Word[];
	@binding(4) @access(read_write) seen: Counter[];
}

export function simCullBeginCs(input: SimInput, b: CullBeginBindings): void {
	if (input.id.x == 0) { atomicStore(b.seen[0].v, 0); }
}

export function simCullCs(input: SimInput, b: CullBindings): void {
	const k = input.id.x;
	const living = atomicLoad(b.counters[b.params.shape.y as int32].v);
	if (k >= living) { return; }
	const slot = b.alive[k].v;
	const stride = vec2u(vec2i(b.params.shape.x as int32, 0)).x;
	const p = throughRows(vec3f(
		b.columns[cell(POS_X, stride, slot)].v, b.columns[cell(POS_Y, stride, slot)].v,
		b.columns[cell(POS_Z, stride, slot)].v,
	), 1.0, b.params.toX, b.params.toY, b.params.toZ);
	const high = b.columns[cell(SIZE_Y, stride, slot)].v;
	const size = vec3f(b.columns[cell(SIZE_X, stride, slot)].v, high, b.columns[cell(SIZE_Z, stride, slot)].v);
	const reach = b.params.reach;
	let radius: float32 = length(size) * 0.5 * reach.x + abs(high) * reach.y + reach.w;
	if (reach.z > 0.0) {
		radius = radius + reach.z * length(throughRows(vec3f(
			b.columns[cell(MOVE_X, stride, slot)].v, b.columns[cell(MOVE_Y, stride, slot)].v,
			b.columns[cell(MOVE_Z, stride, slot)].v,
		), 0.0, b.params.toX, b.params.toY, b.params.toZ));
	}
	for (let i = 0; i < PLANES; i++) {
		const plane = b.params.planes[i];
		if (dot(plane.xyz, p) + plane.w < -radius) { return; }
	}
	const at = atomicAdd(b.seen[0].v, 1);
	b.slots[at].v = slot;
}

shaderCompute(simCullBeginProgram, simCullBeginCs, [1, 1, 1]);
shaderCompute(simCullProgram, simCullCs, [64, 1, 1]);

// The slots a draw reads and the counter that says how many.
export struct Listed {
	slots: uint32;
	counters: uint32;
	counter: int32;
}

export function everyLiving(sim: GpuSimState): Listed {
	return { slots: sim.aliveList(), counters: sim.countersBuffer(), counter: sim.aliveCounter() };
}

// What the camera sees by: no planes is everything.
export struct Seen {
	planes: Vec<Vec4>;
	reach: Vec4f;
}

export function everything(): Seen {
	return { planes: [], reach: vec4f(0.0, 0.0, 0.0, 0.0) };
}

export struct CullList {
	slots: uint32;
	seen: uint32;
	capacity: int32;
}

export function none(this typeof CullList): CullList { return { slots: 0, seen: 0, capacity: 0 }; }

export function destroy(this ref list: CullList): void {
	if (list.slots != 0) { doorDestroyBuffer(list.slots); }
	if (list.seen != 0) { doorDestroyBuffer(list.seen); }
	list = CullList.none();
}

// Records the cull of `sim`'s live particles inside an open compute pass.
export function culled(ref list: CullList, sim: GpuSimState, toWorld: AxisRows, seen: Seen): Listed {
	const alive = everyLiving(sim);
	if (seen.planes.length == 0) { return alive; }
	if ((seen.planes.length as int32) != PLANES) { throw new Error(`particles: a view of ${seen.planes.length} planes`); }
	if (list.capacity != sim.capacity) {
		list.destroy();
		list = {
			slots: doorMakeBuffer(DOOR_BUFFER_STORAGE, [], (sim.capacity as int64) * 4),
			seen: doorMakeBuffer(DOOR_BUFFER_STORAGE, [], 4),
			capacity: sim.capacity,
		};
	}
	applyComputePipeline(computePipelineFor(simCullBeginProgram) as uint32);
	applyComputeResources([list.seen][0..1], [], [], []);
	computeDispatch(1, 1, 1);
	let planes: Vec4f[PLANES] = [
		vec4f(0.0, 0.0, 0.0, 0.0), vec4f(0.0, 0.0, 0.0, 0.0), vec4f(0.0, 0.0, 0.0, 0.0),
		vec4f(0.0, 0.0, 0.0, 0.0), vec4f(0.0, 0.0, 0.0, 0.0), vec4f(0.0, 0.0, 0.0, 0.0),
	];
	for (let i = 0; i < PLANES; i++) {
		const p: Vec4 = seen.planes[i];
		const far = Math.sqrt((p.x * p.x + p.y * p.y + p.z * p.z) as float64) as float32;
		// A projection with no far plane gives one with no normal, which hides nothing.
		if (far > 0.0) { planes[i] = vec4f(p.x / far, p.y / far, p.z / far, p.w / far); }
	}
	const params: CullParams = {
		shape: vec4f(sim.stride as float32, alive.counter as float32, 0.0, 0.0),
		toX: toWorld.x, toY: toWorld.y, toZ: toWorld.z, reach: seen.reach, planes,
	};
	applyComputePipeline(computePipelineFor(simCullProgram) as uint32);
	applyComputeResources([sim.columnsBuffer(), alive.slots, alive.counters, list.slots, list.seen][0..5], [], [], []);
	applyComputeUniformsOf(0, [params][0..1]);
	computeDispatchIndirect(sim.aliveArgs(), ALIVE_ARGS_OFFSET);
	return { slots: list.slots, counters: list.seen, counter: 0 };
}
