import { EVENT_ROWS, NO_PARTICLE, PARTICLE_COLUMNS, PENDING, columnStride } from "../columns";
import {
	DOOR_BUFFER_INDIRECT, DOOR_BUFFER_STORAGE, doorDestroyBuffer, doorMakeBuffer, doorMakeBufferOf,
} from "../../gpu/doorGpu.ms";
import { BIRTH_ROWS, COUNTERS } from "./counters";
import { ARGS_WORDS } from "./dispatchArgs";
import { BufferId } from "../../gpu/handles";

// Storage slots, the same in every kernel that binds them.
const SLOT_COLUMNS: int32 = 0;
const SLOT_SEEDS: int32 = 1;
const SLOT_DEAD: int32 = 2;
const SLOT_COUNTERS: int32 = 3;
const SLOT_ALIVE: int32 = 5;
export const SLOT_ARGS: int32 = 6;
const SLOT_EVENTS: int32 = 7;
const SLOT_BIRTHS: int32 = 8;
const SLOT_BIRTH_SEEDS: int32 = 9;
export const SLOTS: int32 = 10;

export struct GpuSimState {
	buffers: uint32[SLOTS];
	capacity: int32;
	stride: int32;
	spawned: uint32;
	// Whether parents' events bear its particles (gpuEvents.ms).
	bears: boolean;
}

// `events` is SimStep.events, the kinds the steps record, each with room for every particle, and
// `bears` whether another system's events bear particles here.
export function create(
	this typeof GpuSimState, capacity: int32, events: int32 = 0, bears: boolean = false,
): GpuSimState {
	const stride = columnStride(capacity);
	let columns: Vec<float32> = [];
	columns.length = PARTICLE_COLUMNS * stride;
	let dead: Vec<uint32> = [];
	for (let i = 0; i < capacity; i++) {
		columns[PENDING * stride + i] = NO_PARTICLE;
		dead.push((capacity - 1 - i) as uint32);
	}
	let zeros: Vec<uint32> = [];
	zeros.length = capacity;
	const counters: uint32[COUNTERS] = [capacity as uint32, 0, 0, capacity as uint32, 0, 0, 0];
	const args: uint32[ARGS_WORDS] = [0, 1, 1, 1, 1, 1, 1, 1, 1, 0, 1, 1, 0, 1, 1];
	let kinds: int32 = 0;
	for (let bits = events; bits > 0; bits = bits / 2) { kinds = kinds + bits % 2; }
	const rows: int64 = 16;
	let buffers: uint32[SLOTS] = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0];
	// A kernel binds every buffer it names, so a system without events holds one row of them.
	buffers[SLOT_EVENTS] = doorMakeBuffer(
		DOOR_BUFFER_STORAGE, [], rows * (kinds > 0 ? (capacity as int64) * kinds * EVENT_ROWS : 1),
	);
	if (bears) {
		buffers[SLOT_BIRTHS] = doorMakeBuffer(
			DOOR_BUFFER_STORAGE, [], rows * capacity * BIRTH_ROWS,
		);
		buffers[SLOT_BIRTH_SEEDS] = doorMakeBuffer(
			DOOR_BUFFER_STORAGE, [], (capacity as int64) * 4,
		);
	}
	buffers[SLOT_COLUMNS] = doorMakeBufferOf(DOOR_BUFFER_STORAGE, columns[0..columns.length]);
	buffers[SLOT_SEEDS] = doorMakeBufferOf(DOOR_BUFFER_STORAGE, zeros[0..zeros.length]);
	buffers[SLOT_DEAD] = doorMakeBufferOf(DOOR_BUFFER_STORAGE, dead[0..dead.length]);
	buffers[SLOT_COUNTERS] = doorMakeBufferOf(DOOR_BUFFER_STORAGE, counters[0..COUNTERS]);
	buffers[SLOT_ARGS] = doorMakeBufferOf(
		DOOR_BUFFER_STORAGE | DOOR_BUFFER_INDIRECT, args[0..ARGS_WORDS],
	);
	buffers[SLOT_ALIVE] = doorMakeBufferOf(DOOR_BUFFER_STORAGE, zeros[0..zeros.length]);
	return { buffers, capacity, stride, spawned: 0, bears };
}

export function destroy(this sim: GpuSimState): void {
	for (let i = 0; i < SLOTS; i++) {
		if (sim.buffers[i] != 0) { doorDestroyBuffer(sim.buffers[i] as BufferId); }
	}
}

// The slots of the particles the last step left alive, COUNT_ALIVE of them.
export function aliveList(this sim: GpuSimState): BufferId {
	return sim.buffers[SLOT_ALIVE] as BufferId;
}
export function columnsBuffer(this sim: GpuSimState): BufferId {
	return sim.buffers[SLOT_COLUMNS] as BufferId;
}
export function seedsBuffer(this sim: GpuSimState): BufferId {
	return sim.buffers[SLOT_SEEDS] as BufferId;
}
export function countersBuffer(this sim: GpuSimState): BufferId {
	return sim.buffers[SLOT_COUNTERS] as BufferId;
}
export function eventsBuffer(this sim: GpuSimState): BufferId {
	return sim.buffers[SLOT_EVENTS] as BufferId;
}
export function birthsBuffer(this sim: GpuSimState): BufferId {
	return sim.buffers[SLOT_BIRTHS] as BufferId;
}
export function birthSeedsBuffer(this sim: GpuSimState): BufferId {
	return sim.buffers[SLOT_BIRTH_SEEDS] as BufferId;
}
export function deadBuffer(this sim: GpuSimState): BufferId {
	return sim.buffers[SLOT_DEAD] as BufferId;
}

// Dispatch indirectly from ALIVE_ARGS_OFFSET or SORT_ARGS_OFFSET of it, in a later compute pass.
export function aliveArgs(this sim: GpuSimState): BufferId {
	return sim.buffers[SLOT_ARGS] as BufferId;
}
