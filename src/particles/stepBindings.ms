// What a step's kernels bind (gpuExecutor.ms and the kernels beside it).

import { Column, SimParams, Word } from "./simBlocks";
import { SimTables } from "./simTables";
import { ColliderTable, DepthRows } from "./collisionBlock";
import { FieldTable } from "./fieldBlock";
import { SpawnTable } from "./spawnRun";
import {
	AtomicU32, Sampler, Texture2d, Texture3d, Vec4f, access, binding, sampleType, textureLoad, vec2i,
} from "../shader/std";

export struct Counter {
	v: AtomicU32;
}

// One sub-emitter of a parent, for the kernel of gpuEvents.ms.
export const LINK_BURSTS: int32 = 8;

export struct LinkParams {
	// x the parent's stride, y the child's capacity, z the EVENT_ kind it waits for, w its Birth link.
	shape: Vec4f;
	// x emitProbability, y the link's number in the effect, z the step's number, w the bursts.
	entry: Vec4f;
	// 1 when the child inherits the colour, size, rotation and what is left of the lifetime.
	inherit: Vec4f;
	// Each burst's count between x and y.
	bursts: Vec4f[LINK_BURSTS];
}

export struct Row {
	v: Vec4f;
}

when (webgl2) {
	// WebGL2 has no storage: the curve tables are a texture a texel a row, and a particle's state is its
	// vertex (gpuFeedback.ms).
	export struct StepBindings {
		@binding(0) params: SimParams;
		@binding(1) table: SpawnTable;
		@binding(0) @sampleType(unfilterable_float) tables: Texture2d;
	}

	export function tableRow(b: StepBindings, at: int32): Vec4f { return textureLoad(b.tables, vec2i(at, 0), 0); }
} else {
	// What init and update bind; a program declares only what its kernel reads.
	export struct StepBindings {
		@binding(0) params: SimParams;
		// Init's runs, and the step's curves: the start tables for init, the lifetime tables for update.
		@binding(1) table: SpawnTable;
		@binding(2) tables: SimTables;
		@binding(3) link: LinkParams;
		// What gpuInteract.ms's update reads beside them.
		@binding(4) colliders: ColliderTable;
		@binding(5) fields: FieldTable;
		@binding(6) view: DepthRows;
		@binding(0) @access(read_write) columns: Column[];
		@binding(1) @access(read_write) seeds: Word[];
		@binding(2) @access(read_write) dead: Word[];
		@binding(3) @access(read_write) counters: Counter[];
		@binding(4) @access(read_write) readList: Word[];
		@binding(5) @access(read_write) writeList: Word[];
		@binding(7) @access(read_write) events: Row[];
		@binding(8) @access(read_write) births: Row[];
		@binding(9) @access(read_write) birthSeeds: Word[];
		@binding(10) @access(read_write) childCounters: Counter[];
		@binding(11) vectorField: Texture3d;
		@binding(12) distanceField: Texture3d;
		@binding(13) @sampleType(unfilterable_float) sceneDepth: Texture2d;
		// The mesh a spawn stands on (gpuSpawnOn.ms).
		@binding(14) @access(read) patches: Row[];
		@binding(0) repeats: Sampler;
		@binding(1) held: Sampler;
	}

	// Row `at` of the step's curve tables.
	export function tableRow(b: StepBindings, at: int32): Vec4f { return b.tables.rows[at]; }
}
