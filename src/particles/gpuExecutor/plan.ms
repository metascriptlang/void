import { SimParams, SimStep, simParams } from "../simBlocks";
import { SPAWN_TABLE_RUNS, SpawnTable, spawnTable } from "../spawnRun";
import { GpuSimState, SLOTS } from "./state";

// A step apart from the system that takes it: what its dispatches bind and count, so the dispatches
// of several systems may be recorded in turns (gpuTurns.ms).
export struct GpuStepPlan {
	params: SimParams;
	resources: uint32[SLOTS];
	// The parameters and the runs of each init dispatch.
	inits: Vec<SimParams>;
	tables: Vec<SpawnTable>;
	// What the children of events are born by, one table for a system that bears them.
	births: Vec<SpawnTable>;
}

// The dispatches of a step by number, two for children born of events, one per table of spawns,
// then the arguments, the update and the finish.
export const PART_BIRTH: int32 = 1;
export const PART_INIT: int32 = 2;

export function firstPart(this plan: GpuStepPlan): int32 {
	return plan.births.length > 0 ? 0 : PART_INIT;
}

export function endPart(this plan: GpuStepPlan): int32 {
	return PART_INIT + (plan.tables.length as int32) + 3;
}

// Plans the next step of `sim`, which then stands as if the step had run.
export function planStep(ref sim: GpuSimState, step: SimStep): GpuStepPlan {
	let plan: GpuStepPlan = {
		params: simParams(step, sim.stride as uint32, sim.capacity as uint32, sim.spawned, 0),
		resources: sim.buffers, inits: [], tables: [], births: [],
	};
	if (sim.bears) { plan.births.push(spawnTable(step.spawns, 0, 0.0)); }
	let before: uint32 = 0;
	for (let first = 0; first < (step.spawns.runs.length as int32); first += SPAWN_TABLE_RUNS) {
		const table: SpawnTable = spawnTable(step.spawns, first, before as float32);
		const count: uint32 = table.batch.y as uint32;
		plan.tables.push(table);
		plan.inits.push(simParams(
			step, sim.stride as uint32, sim.capacity as uint32, sim.spawned + before, count,
		));
		before = before + count;
	}
	sim.spawned = sim.spawned + before;
	return plan;
}
