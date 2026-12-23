// How the GPU target's particles reach a draw stream (void3d/draw.ms): one compute pass after the
// step orders the alive list as the renderer's sortMode asks, then writes an instance per live
// particle, first drawn first, and the stream's indirect draw record, so the CPU never learns the
// count. Unsorted particles keep the alive list's order.
//
// The sort is Unity's (Shaders/Sort.compute @09e812d): blocks of SORT_BLOCK sorted in workgroup memory
// by the bitonic network whose first pass of each step mirrors its partner, then merges of runs twice
// as long each pass, every output found by a binary search along the merge path. Equal keys keep the
// lower slot first, so one input has one order.

import { Column, DRAW_FLIP_U, DRAW_FLIP_V, Word, wrapped } from "./simBlocks";
import {
	AGE, COLOR_A, COLOR_B, COLOR_G, COLOR_R, FRAME, MOVE_X, MOVE_Y, MOVE_Z, POS_X, POS_Y, POS_Z, ROT_X, ROT_Y, ROT_Z, SIZE_X,
	SIZE_Y, SIZE_Z,
} from "./columns";
import { Vec3 } from "../math/math3d";
import { ParticleSortMode } from "./asset";
import { AxisRows } from "./spawnRun";
import { VisualRows } from "./visual";
import { MeshPlace, MeshRows, meshOf, meshPlace } from "./meshBlock";
import { unitDraw } from "./curve";
import {
	ALIVE_ARGS_OFFSET, GpuSimState, QUAD_INDICES, SORT_ARGS_OFFSET, SORT_BLOCK, SimInput, aliveArgs, aliveCounter,
	aliveList, cell, columnsBuffer, countersBuffer, seedsBuffer,
} from "./gpuExecutor";
import { Counter } from "./stepBindings";
import { shaderCompute } from "../shader/program";
import {
	Vec3f, Vec3u, Vec4f, access, atomicLoad, binding, builtin, dot, length, max, min, vec2i, vec2u, vec3f, vec4f,
	workgroupBarrier,
} from "../shader/std";
import { DOOR_BUFFER_STORAGE, doorDestroyBuffer, doorMakeBuffer } from "../gpu/doorGpu.ms";
import {
	applyComputePipeline, applyComputeResources, applyComputeUniformsOf, beginComputePass, computeDispatchIndirect,
	computePipelineFor, endComputePass,
} from "../gpu/doorCompute.ms";

const LAST_KEY: float32 = 3.4028234e38;
const SORT_THREADS: int32 = 128;
const PAIRS_PER_THREAD: int32 = 4;

function asCount(v: float32): uint32 {
	return vec2u(vec2i(v as int32, 0)).x;
}

// ---- the order ----

export struct KeyParams {
	// x the columns' stride, y the alive list's counter, z ParticleSortMode's number.
	shape: Vec4f;
	toX: Vec4f;
	toY: Vec4f;
	toZ: Vec4f;
	eye: Vec4f;
	forward: Vec4f;
}

export struct KeyBindings {
	@binding(0) params: KeyParams;
	@binding(0) @access(read) columns: Column[];
	@binding(1) @access(read) alive: Word[];
	@binding(2) @access(read_write) counters: Counter[];
	@binding(3) @access(read_write) keys: Column[];
	@binding(4) @access(read_write) slots: Word[];
}

const BY_DISTANCE: float32 = 1.0;
const OLDEST_IN_FRONT: float32 = 2.0;
const YOUNGEST_IN_FRONT: float32 = 3.0;
const BY_DEPTH: float32 = 4.0;
const BY_DISTANCE_REVERSE: float32 = 5.0;

function placed(p: Vec3f, x: Vec4f, y: Vec4f, z: Vec4f): Vec3f {
	return vec3f(
		p.x * x.x + p.y * x.y + p.z * x.z + x.w, p.x * y.x + p.y * y.y + p.z * y.z + y.w,
		p.x * z.x + p.y * z.y + p.z * z.z + z.w,
	);
}

// The keys of particleWriter.ms drawOrder: whatever is drawn first gets the smallest.
export function simKeysCs(input: SimInput, b: KeyBindings): void {
	const k = input.id.x;
	const alive = atomicLoad(b.counters[b.params.shape.y as int32].v);
	if (k >= alive) { return; }
	const slot = b.alive[k].v;
	const stride = asCount(b.params.shape.x);
	const mode = b.params.shape.z;
	const age = b.columns[cell(AGE, stride, slot)].v;
	let key: float32 = mode == OLDEST_IN_FRONT ? age : -age;
	if (mode != OLDEST_IN_FRONT && mode != YOUNGEST_IN_FRONT) {
		const p = placed(vec3f(
			b.columns[cell(POS_X, stride, slot)].v, b.columns[cell(POS_Y, stride, slot)].v,
			b.columns[cell(POS_Z, stride, slot)].v,
		), b.params.toX, b.params.toY, b.params.toZ) - b.params.eye.xyz;
		const near: float32 = mode == BY_DISTANCE || mode == BY_DISTANCE_REVERSE ? length(p) : dot(p, b.params.forward.xyz);
		key = mode == BY_DISTANCE || mode == BY_DEPTH ? -near : near;
	}
	b.keys[k].v = key;
	b.slots[k].v = slot;
}

export struct SortParams {
	// x the alive list's counter, y the length of the runs a merge joins, zw unused.
	shape: Vec4f;
}

export struct SortInput {
	@builtin(localInvocationIndex) local: uint32;
	@builtin(workgroupId) group: Vec3u;
}

export struct SortBindings {
	@binding(0) params: SortParams;
	@binding(0) @access(read_write) counters: Counter[];
	@binding(1) @access(read_write) keys: Column[];
	@binding(2) @access(read_write) slots: Word[];
}

let blockKeys: float32[SORT_BLOCK];
let blockSlots: uint32[SORT_BLOCK];

function before(keyA: float32, slotA: uint32, keyB: float32, slotB: uint32): boolean {
	return keyA < keyB || (keyA == keyB && slotA < slotB);
}

export function simSortBlocksCs(input: SortInput, b: SortBindings): void {
	const count = atomicLoad(b.counters[b.params.shape.x as int32].v);
	const first = input.group.x * 1024;
	for (let i: uint32 = 0; i < 8; i++) {
		const at = input.local + i * 128;
		const inside = first + at < count;
		blockKeys[at] = LAST_KEY;
		blockSlots[at] = 0xFFFFFFFF;
		if (inside) {
			blockKeys[at] = b.keys[first + at].v;
			blockSlots[at] = b.slots[first + at].v;
		}
	}
	workgroupBarrier();
	for (let step: uint32 = 1; step < 1024; step = step * 2) {
		for (let half: uint32 = step; half > 0; half = half / 2) {
			for (let i: uint32 = 0; i < 4; i++) {
				const pair = input.local + i * 128;
				const low = pair % half;
				const a = 2 * pair - low;
				const c = half == step ? a + 2 * (step - low) - 1 : a + half;
				const keyA = blockKeys[a];
				const keyC = blockKeys[c];
				const slotA = blockSlots[a];
				const slotC = blockSlots[c];
				if (before(keyC, slotC, keyA, slotA)) {
					blockKeys[a] = keyC;
					blockKeys[c] = keyA;
					blockSlots[a] = slotC;
					blockSlots[c] = slotA;
				}
			}
			workgroupBarrier();
		}
	}
	for (let i: uint32 = 0; i < 8; i++) {
		const at = input.local + i * 128;
		if (first + at < count) {
			b.keys[first + at].v = blockKeys[at];
			b.slots[first + at].v = blockSlots[at];
		}
	}
}

export struct MergeBindings {
	@binding(0) params: SortParams;
	@binding(0) @access(read_write) counters: Counter[];
	@binding(1) @access(read) keys: Column[];
	@binding(2) @access(read) slots: Word[];
	@binding(3) @access(read_write) mergedKeys: Column[];
	@binding(4) @access(read_write) mergedSlots: Word[];
}

export function simMergeCs(input: SimInput, b: MergeBindings): void {
	const k = input.id.x;
	const count = atomicLoad(b.counters[b.params.shape.x as int32].v);
	if (k >= count) { return; }
	const run = asCount(b.params.shape.y);
	const left = k / (run * 2) * (run * 2);
	const right = min(left + run, count);
	const end = min(right + run, count);
	const reach = k - left;
	const lefts = right - left;
	const rights = end - right;
	let low: uint32 = 0;
	if (reach > rights) { low = reach - rights; }
	let high = min(reach, lefts);
	for (let i = 0; i < 32; i++) {
		if (low >= high) { break; }
		const middle = (low + high) / 2;
		const l = left + middle;
		const r = right + (reach - 1 - middle);
		if (before(b.keys[r].v, b.slots[r].v, b.keys[l].v, b.slots[l].v)) { high = middle; } else { low = middle + 1; }
	}
	const l = left + low;
	const r = right + (reach - low);
	let from = r;
	if (l < right) {
		if (r >= end) { from = l; } else if (!before(b.keys[r].v, b.slots[r].v, b.keys[l].v, b.slots[l].v)) { from = l; }
	}
	b.mergedKeys[k].v = b.keys[from].v;
	b.mergedSlots[k].v = b.slots[from].v;
}

// ---- the instances ----

export struct Instance {
	v: Vec4f;
}

// Program.Particle: position, width, then rgba; particleWriter.ms writeParticlePoints writes the same.
export struct PointParams {
	// x the columns' stride, y the alive list's counter.
	shape: Vec4f;
	toX: Vec4f;
	toY: Vec4f;
	toZ: Vec4f;
}

export struct PointBindings {
	@binding(0) params: PointParams;
	@binding(0) @access(read) columns: Column[];
	@binding(1) @access(read) order: Word[];
	@binding(2) @access(read_write) counters: Counter[];
	@binding(3) @access(read_write) instances: Instance[];
	@binding(4) @access(read_write) record: Word[];
}

export function simPointsCs(input: SimInput, b: PointBindings): void {
	const k = input.id.x;
	const count = atomicLoad(b.counters[b.params.shape.y as int32].v);
	if (k == 0) {
		b.record[0].v = QUAD_INDICES;
		b.record[1].v = count;
	}
	if (k >= count) { return; }
	const slot = b.order[k].v;
	const stride = asCount(b.params.shape.x);
	const p = placed(vec3f(
		b.columns[cell(POS_X, stride, slot)].v, b.columns[cell(POS_Y, stride, slot)].v,
		b.columns[cell(POS_Z, stride, slot)].v,
	), b.params.toX, b.params.toY, b.params.toZ);
	b.instances[k * 2].v = vec4f(p.x, p.y, p.z, b.columns[cell(SIZE_X, stride, slot)].v);
	b.instances[k * 2 + 1].v = vec4f(
		b.columns[cell(COLOR_R, stride, slot)].v, b.columns[cell(COLOR_G, stride, slot)].v,
		b.columns[cell(COLOR_B, stride, slot)].v, b.columns[cell(COLOR_A, stride, slot)].v,
	);
}

// Program.ParticleVisual, float for float what particleWriter.ms writeParticles writes, in nine vec4.
export struct VisualBindings {
	@binding(0) params: VisualRows;
	@binding(0) @access(read) columns: Column[];
	@binding(1) @access(read) order: Word[];
	@binding(2) @access(read_write) counters: Counter[];
	@binding(3) @access(read_write) instances: Instance[];
	@binding(4) @access(read_write) record: Word[];
	@binding(5) @access(read) seeds: Word[];
}

export function simVisualsCs(input: SimInput, b: VisualBindings): void {
	const k = input.id.x;
	const count = atomicLoad(b.counters[b.params.shape.y as int32].v);
	if (k == 0) {
		b.record[0].v = QUAD_INDICES;
		b.record[1].v = count;
	}
	if (k >= count) { return; }
	const slot = b.order[k].v;
	const stride = asCount(b.params.shape.x);
	const at = k * 9;
	const toX = b.params.toX;
	const toY = b.params.toY;
	const toZ = b.params.toZ;
	const p = placed(vec3f(
		b.columns[cell(POS_X, stride, slot)].v, b.columns[cell(POS_Y, stride, slot)].v,
		b.columns[cell(POS_Z, stride, slot)].v,
	), toX, toY, toZ);
	let move = vec3f(0.0, 0.0, 0.0);
	if (b.params.sheet.w == 1.0) {
		move = vec3f(
			b.columns[cell(MOVE_X, stride, slot)].v, b.columns[cell(MOVE_Y, stride, slot)].v,
			b.columns[cell(MOVE_Z, stride, slot)].v,
		);
	}
	const sheet = b.params.sheet;
	let frame: float32 = 0.0;
	if (sheet.z == 1.0) { frame = min(b.columns[cell(FRAME, stride, slot)].v, sheet.x * sheet.y - 1.0); }
	const column = wrapped(frame, sheet.x);
	const row = (frame - column) / sheet.x;
	const tile = b.params.tile;
	const du: float32 = (tile.z - tile.x) / sheet.x;
	const dv: float32 = (tile.w - tile.y) / sheet.y;
	let uv = vec4f(
		tile.x + du * column, tile.y + dv * row, tile.x + du * (column + 1.0), tile.y + dv * (row + 1.0),
	);
	const seed = b.seeds[slot].v;
	if (unitDraw(seed, DRAW_FLIP_U) < b.params.shape.z) { uv = vec4f(uv.z, uv.y, uv.x, uv.w); }
	if (unitDraw(seed, DRAW_FLIP_V) < b.params.shape.w) { uv = vec4f(uv.x, uv.w, uv.z, uv.y); }
	const look = b.params.look;
	const scale = b.params.scale;
	const pull = b.params.pull;
	const right = b.params.right;
	const up = b.params.up;
	b.instances[at].v = vec4f(p.x, p.y, p.z, b.columns[cell(SIZE_X, stride, slot)].v);
	b.instances[at + 1].v = vec4f(
		b.columns[cell(SIZE_Y, stride, slot)].v, b.params.anchor.x, b.params.anchor.y,
		b.columns[cell(ROT_Z, stride, slot)].v,
	);
	b.instances[at + 2].v = uv;
	b.instances[at + 3].v = vec4f(
		b.columns[cell(COLOR_R, stride, slot)].v, b.columns[cell(COLOR_G, stride, slot)].v,
		b.columns[cell(COLOR_B, stride, slot)].v, b.columns[cell(COLOR_A, stride, slot)].v,
	);
	b.instances[at + 4].v = vec4f(
		move.x * toX.x + move.y * toX.y + move.z * toX.z, move.x * toY.x + move.y * toY.y + move.z * toY.z,
		move.x * toZ.x + move.y * toZ.y + move.z * toZ.z, look.x,
	);
	b.instances[at + 5].v = vec4f(look.y, look.z, look.w, scale.x);
	b.instances[at + 6].v = vec4f(scale.y, scale.z, scale.w, pull.x);
	b.instances[at + 7].v = vec4f(pull.y, pull.z, right.x, right.y);
	b.instances[at + 8].v = vec4f(right.z, up.x, up.y, up.z);
}

// A mesh stream's instance (draw.ms MeshInstances): the affine's three rows, then rgba. Each of a
// system's meshes is a stream of its own that keeps every particle's place in the order, one of
// another mesh as an affine of zeros, so blended meshes stay sorted; Unity draws each mesh from its
// own indirect buffer too (VFXOutputUpdate.template:219-237 @09e812d).
export struct MeshParams {
	// x the columns' stride, y the alive list's counter, z the mesh this stream draws, w its indices.
	shape: Vec4f;
	toX: Vec4f;
	toY: Vec4f;
	toZ: Vec4f;
	bounds: Vec4f;
	// MeshRows, field for field: a uniform block holds no struct.
	choice: Vec4f;
	weights: Vec4f;
	eye: Vec4f;
	cameraX: Vec4f;
	cameraY: Vec4f;
	cameraZ: Vec4f;
	emitterX: Vec4f;
	emitterY: Vec4f;
	emitterZ: Vec4f;
	flip: Vec4f;
	pivot: Vec4f;
}

export struct MeshBindings {
	@binding(0) params: MeshParams;
	@binding(0) @access(read) columns: Column[];
	@binding(1) @access(read) order: Word[];
	@binding(2) @access(read_write) counters: Counter[];
	@binding(3) @access(read_write) instances: Instance[];
	@binding(4) @access(read_write) record: Word[];
	@binding(5) @access(read) seeds: Word[];
}

export function simMeshesCs(input: SimInput, b: MeshBindings): void {
	const k = input.id.x;
	const count = atomicLoad(b.counters[b.params.shape.y as int32].v);
	if (k == 0) {
		b.record[0].v = asCount(b.params.shape.w);
		b.record[1].v = count;
	}
	if (k >= count) { return; }
	const slot = b.order[k].v;
	const stride = asCount(b.params.shape.x);
	const seed = b.seeds[slot].v;
	const rows: MeshRows = {
		choice: b.params.choice, weights: b.params.weights, eye: b.params.eye,
		cameraX: b.params.cameraX, cameraY: b.params.cameraY, cameraZ: b.params.cameraZ,
		emitterX: b.params.emitterX, emitterY: b.params.emitterY, emitterZ: b.params.emitterZ,
		flip: b.params.flip, pivot: b.params.pivot,
	};
	const none = vec4f(0.0, 0.0, 0.0, 0.0);
	let place: MeshPlace = { x: none, y: none, z: none };
	if (meshOf(rows, seed) == (b.params.shape.z as int32)) {
		const toX = b.params.toX;
		const toY = b.params.toY;
		const toZ = b.params.toZ;
		const p = placed(vec3f(
			b.columns[cell(POS_X, stride, slot)].v, b.columns[cell(POS_Y, stride, slot)].v,
			b.columns[cell(POS_Z, stride, slot)].v,
		), toX, toY, toZ);
		const move = vec3f(
			b.columns[cell(MOVE_X, stride, slot)].v, b.columns[cell(MOVE_Y, stride, slot)].v,
			b.columns[cell(MOVE_Z, stride, slot)].v,
		);
		place = meshPlace(
			rows, p, vec3f(dot(move, toX.xyz), dot(move, toY.xyz), dot(move, toZ.xyz)),
			vec3f(
				b.columns[cell(ROT_X, stride, slot)].v, b.columns[cell(ROT_Y, stride, slot)].v,
				b.columns[cell(ROT_Z, stride, slot)].v,
			),
			vec3f(
				b.columns[cell(SIZE_X, stride, slot)].v, b.columns[cell(SIZE_Y, stride, slot)].v,
				b.columns[cell(SIZE_Z, stride, slot)].v,
			),
			b.params.bounds.xyz, seed,
		);
	}
	b.instances[k * 4].v = place.x;
	b.instances[k * 4 + 1].v = place.y;
	b.instances[k * 4 + 2].v = place.z;
	b.instances[k * 4 + 3].v = vec4f(
		b.columns[cell(COLOR_R, stride, slot)].v, b.columns[cell(COLOR_G, stride, slot)].v,
		b.columns[cell(COLOR_B, stride, slot)].v, b.columns[cell(COLOR_A, stride, slot)].v,
	);
}

shaderCompute(simKeysProgram, simKeysCs, [64, 1, 1]);
shaderCompute(simSortBlocksProgram, simSortBlocksCs, [128, 1, 1]);
shaderCompute(simMergeProgram, simMergeCs, [64, 1, 1]);
shaderCompute(simPointsProgram, simPointsCs, [64, 1, 1]);
shaderCompute(simVisualsProgram, simVisualsCs, [64, 1, 1]);
shaderCompute(simMeshesProgram, simMeshesCs, [64, 1, 1]);

// ---- recording ----

// A sorted system's scratch: the keys and slots, and the other half a merge writes; 0 until a sort
// first needs them, so an unsorted system holds none.
export struct GpuOrder {
	keys: uint32[2];
	slots: uint32[2];
	capacity: int32;
}

export function none(this typeof GpuOrder): GpuOrder {
	return { keys: [0, 0], slots: [0, 0], capacity: 0 };
}

export function destroy(this ref order: GpuOrder): void {
	for (let i = 0; i < 2; i++) {
		if (order.keys[i] != 0) { doorDestroyBuffer(order.keys[i]); }
		if (order.slots[i] != 0) { doorDestroyBuffer(order.slots[i]); }
		order.keys[i] = 0;
		order.slots[i] = 0;
	}
	order.capacity = 0;
}

// Where the draw is seen from and how its particles are ordered; positions reach the world by `toWorld`.
export struct DrawView {
	sort: ParticleSortMode;
	eye: Vec3;
	forward: Vec3;
	toWorld: AxisRows;
}

function apply(program: int32, resources: Readonly<Span<uint32>>): void {
	applyComputePipeline(computePipelineFor(program) as uint32);
	applyComputeResources(resources, [], [], []);
}

// Records the sort of `sim`'s alive list; answers the buffer that lists its slots in draw order.
function ordered(ref order: GpuOrder, sim: GpuSimState, view: DrawView): uint32 {
	if (view.sort == ParticleSortMode.None) { return sim.aliveList(); }
	if (order.capacity != sim.capacity) {
		order.destroy();
		for (let i = 0; i < 2; i++) {
			order.keys[i] = doorMakeBuffer(DOOR_BUFFER_STORAGE, [], (sim.capacity as int64) * 4);
			order.slots[i] = doorMakeBuffer(DOOR_BUFFER_STORAGE, [], (sim.capacity as int64) * 4);
		}
		order.capacity = sim.capacity;
	}
	const counter = sim.aliveCounter() as float32;
	const keyParams: KeyParams = {
		shape: vec4f(sim.stride as float32, counter, (view.sort as int32) as float32, 0.0),
		toX: view.toWorld.x, toY: view.toWorld.y, toZ: view.toWorld.z,
		eye: vec4f(view.eye.x, view.eye.y, view.eye.z, 0.0),
		forward: vec4f(view.forward.x, view.forward.y, view.forward.z, 0.0),
	};
	apply(simKeysProgram, [sim.columnsBuffer(), sim.aliveList(), sim.countersBuffer(), order.keys[0], order.slots[0]][0..5]);
	applyComputeUniformsOf(0, [keyParams][0..1]);
	computeDispatchIndirect(sim.aliveArgs(), ALIVE_ARGS_OFFSET);
	const blocks: SortParams = { shape: vec4f(counter, SORT_BLOCK as float32, 0.0, 0.0) };
	apply(simSortBlocksProgram, [sim.countersBuffer(), order.keys[0], order.slots[0]][0..3]);
	applyComputeUniformsOf(0, [blocks][0..1]);
	computeDispatchIndirect(sim.aliveArgs(), SORT_ARGS_OFFSET);
	let from: int32 = 0;
	for (let run: int32 = SORT_BLOCK; run < sim.capacity; run = run * 2) {
		const merge: SortParams = { shape: vec4f(counter, run as float32, 0.0, 0.0) };
		const to: int32 = 1 - from;
		apply(simMergeProgram, [
			sim.countersBuffer(), order.keys[from], order.slots[from], order.keys[to], order.slots[to],
		][0..5]);
		applyComputeUniformsOf(0, [merge][0..1]);
		computeDispatchIndirect(sim.aliveArgs(), ALIVE_ARGS_OFFSET);
		from = to;
	}
	return order.slots[from];
}

// The stream a pass fills: its instances and the indirect record whose instance count the pass sets.
export struct GpuStream {
	instances: uint32;
	record: uint32;
}

// The slots of `sim`'s alive list in `view`'s order, in a pass of its own.
export function orderGpu(ref order: GpuOrder, sim: GpuSimState, view: DrawView): uint32 {
	beginComputePass();
	const slots = ordered(order, sim, view);
	endComputePass();
	return slots;
}

export function writePointsGpu(ref order: GpuOrder, sim: GpuSimState, view: DrawView, stream: GpuStream): void {
	beginComputePass();
	const slots = ordered(order, sim, view);
	const params: PointParams = {
		shape: vec4f(sim.stride as float32, sim.aliveCounter() as float32, 0.0, 0.0),
		toX: view.toWorld.x, toY: view.toWorld.y, toZ: view.toWorld.z,
	};
	apply(simPointsProgram, [sim.columnsBuffer(), slots, sim.countersBuffer(), stream.instances, stream.record][0..5]);
	applyComputeUniformsOf(0, [params][0..1]);
	computeDispatchIndirect(sim.aliveArgs(), ALIVE_ARGS_OFFSET);
	endComputePass();
}

// `rows` is the renderer's part of the instances.
export function writeVisualsGpu(
	ref order: GpuOrder, sim: GpuSimState, view: DrawView, rows: VisualRows, stream: GpuStream,
): void {
	beginComputePass();
	const slots = ordered(order, sim, view);
	const params: VisualRows = {
		...rows, shape: vec4f(sim.stride as float32, sim.aliveCounter() as float32, rows.shape.z, rows.shape.w),
	};
	apply(simVisualsProgram, [
		sim.columnsBuffer(), slots, sim.countersBuffer(), stream.instances, stream.record, sim.seedsBuffer(),
	][0..6]);
	applyComputeUniformsOf(0, [params][0..1]);
	computeDispatchIndirect(sim.aliveArgs(), ALIVE_ARGS_OFFSET);
	endComputePass();
}

// A mesh of a Mesh-mode renderer as the kernel needs it: the extent of its vertices, its indices, and
// the stream its instances fill.
export struct MeshStream {
	bounds: Vec3;
	indices: int32;
	stream: GpuStream;
}

// One stream per mesh, all in the one order.
export function writeMeshesGpu(
	ref order: GpuOrder, sim: GpuSimState, view: DrawView, rows: MeshRows,
	streams: Readonly<Span<MeshStream>>,
): void {
	beginComputePass();
	const slots = ordered(order, sim, view);
	for (let m = 0; m < (streams.length as int32); m++) {
		const params: MeshParams = {
			shape: vec4f(sim.stride as float32, sim.aliveCounter() as float32, m as float32, streams[m].indices as float32),
			toX: view.toWorld.x, toY: view.toWorld.y, toZ: view.toWorld.z,
			bounds: vec4f(streams[m].bounds.x, streams[m].bounds.y, streams[m].bounds.z, 0.0),
			...rows,
		};
		apply(simMeshesProgram, [
			sim.columnsBuffer(), slots, sim.countersBuffer(), streams[m].stream.instances, streams[m].stream.record, sim.seedsBuffer(),
		][0..6]);
		applyComputeUniformsOf(0, [params][0..1]);
		computeDispatchIndirect(sim.aliveArgs(), ALIVE_ARGS_OFFSET);
	}
	endComputePass();
}
