import { SimParams, SimStep } from "../simBlocks";
import { SIM_TABLE_ROWS, SimCurves } from "../simTables";
import { ColliderTable, DepthRows } from "../collisionBlock";
import { FieldTable } from "../fieldBlock";
import { bindKernel } from "../gpuKernel";
import { shaderCompute } from "../../shader/program";
import {
	applyComputePipeline, applyComputeResources, applyComputeUniformsOf, beginComputePass,
	computeDispatch, computeDispatchIndirect, computePipelineFor, endComputePass,
} from "../../gpu/doorCompute.ms";
import { BIRTH_ARGS_OFFSET, simArgsCs, simBirthArgsCs, simFinishCs } from "./dispatchArgs";
import { simBirthCs, simInitCs } from "./init";
import { GpuStepPlan, PART_BIRTH, PART_INIT, endPart, firstPart, planStep } from "./plan";
import { GpuSimState, SLOTS, SLOT_ARGS } from "./state";
import { simUpdateCs } from "./update";
import { BufferId, ImageViewId, SamplerId } from "../../gpu/handles";

export const SIM_WORKGROUP: int32 = 64;

const SLOT_VECTOR_FIELD: int32 = 11;
const SLOT_PATCHES: int32 = 14;
const BOUND_SLOTS: int32 = 15;

shaderCompute(simInitProgram, simInitCs, [64, 1, 1]);
shaderCompute(simBirthProgram, simBirthCs, [64, 1, 1]);
shaderCompute(simBirthArgsProgram, simBirthArgsCs, [1, 1, 1]);
shaderCompute(simArgsProgram, simArgsCs, [1, 1, 1]);
shaderCompute(simUpdateProgram, simUpdateCs, [64, 1, 1]);
shaderCompute(simFinishProgram, simFinishCs, [1, 1, 1]);

function run(program: int32, params: SimParams, resources: Readonly<Span<uint32>>): void {
	const block: SimParams[1] = [params];
	bindKernel(program, resources);
	applyComputeUniformsOf(0, block[0..1]);
}

// The update another module gives a system in place of simUpdateProgram, and what it binds beside a
// step's buffers.
export struct GpuUpdate {
	// -1 keeps simUpdateProgram, or simInitProgram.
	program: int32;
	init: int32;
	patches: BufferId;
	colliders: ColliderTable;
	fields: FieldTable;
	view: DepthRows;
	vectorField: ImageViewId;
	distanceField: ImageViewId;
	sceneDepth: ImageViewId;
	repeats: SamplerId;
	held: SamplerId;
}

// `program` with a step's buffers and what the app placed around the system.
function bindPlaced(
	program: int32, params: SimParams, buffers: uint32[SLOTS], placed: GpuUpdate,
): void {
	let bound: uint32[BOUND_SLOTS] = [0];
	for (let i = 0; i < SLOTS; i++) { bound[i] = buffers[i]; }
	bound[SLOT_VECTOR_FIELD] = placed.vectorField;
	bound[SLOT_VECTOR_FIELD + 1] = placed.distanceField;
	bound[SLOT_VECTOR_FIELD + 2] = placed.sceneDepth;
	bound[SLOT_PATCHES] = placed.patches;
	const samplers: SamplerId[2] = [placed.repeats, placed.held];
	const block: SimParams[1] = [params];
	const fields: FieldTable[1] = [placed.fields];
	const view: DepthRows[1] = [placed.view];
	applyComputePipeline(computePipelineFor(program) as uint32);
	applyComputeResources(bound[0..BOUND_SLOTS], [], [], samplers[0..2]);
	applyComputeUniformsOf(0, block[0..1]);
	applyComputeUniformsOf(5, fields[0..1]);
	applyComputeUniformsOf(6, view[0..1]);
}

// Records dispatch `part` of `plan`; init reads the start values' curves from `curves.startTables`,
// the update the modules' from `curves.tables`.
export function recordPart(
	plan: GpuStepPlan, part: int32, curves: SimCurves, update: GpuUpdate | null = null,
): void {
	const init: int32 = part - PART_INIT;
	const after: int32 = init - (plan.tables.length as int32);
	const args: BufferId = plan.resources[SLOT_ARGS] as BufferId;
	if (init < 0) {
		run(
			part == PART_BIRTH ? simBirthProgram : simBirthArgsProgram, plan.params,
			plan.resources[0..SLOTS],
		);
		if (part != PART_BIRTH) { computeDispatch(1, 1, 1); return; }
		applyComputeUniformsOf(1, plan.births[0..1]);
		applyComputeUniformsOf(2, curves.startTables.rows[0..SIM_TABLE_ROWS]);
		computeDispatchIndirect(args, BIRTH_ARGS_OFFSET);
		return;
	}
	if (after < 0) {
		if (update !== null && update.init >= 0) {
			bindPlaced(update.init, plan.inits[init], plan.resources, update);
		} else {
			run(simInitProgram, plan.inits[init], plan.resources[0..SLOTS]);
		}
		applyComputeUniformsOf(1, plan.tables[init..init + 1]);
		applyComputeUniformsOf(2, curves.startTables.rows[0..SIM_TABLE_ROWS]);
		computeDispatch(
			((plan.tables[init].batch.y as int32) + SIM_WORKGROUP - 1) / SIM_WORKGROUP, 1, 1,
		);
		return;
	}
	if (after == 0) {
		run(simArgsProgram, plan.params, plan.resources[0..SLOTS]);
		computeDispatch(1, 1, 1);
		return;
	}
	if (after == 2) {
		bindKernel(simFinishProgram, plan.resources[0..SLOTS]);
		computeDispatch(1, 1, 1);
		return;
	}
	if (update !== null && update.program >= 0) {
		bindPlaced(update.program, plan.params, plan.resources, update);
		const colliders: ColliderTable[1] = [update.colliders];
		applyComputeUniformsOf(4, colliders[0..1]);
	} else {
		run(simUpdateProgram, plan.params, plan.resources[0..SLOTS]);
	}
	applyComputeUniformsOf(2, curves.tables.rows[0..SIM_TABLE_ROWS]);
	computeDispatchIndirect(args, 0);
}

// One step of `step`'s spawns and every live particle, recorded into the frame's encoder.
export function stepGpu(
	ref sim: GpuSimState, step: SimStep, curves: SimCurves, update: GpuUpdate | null = null,
): void {
	const plan: GpuStepPlan = planStep(sim, step);
	beginComputePass();
	for (let part = plan.firstPart(); part < plan.endPart(); part++) {
		recordPart(plan, part, curves, update);
	}
	endComputePass();
}
