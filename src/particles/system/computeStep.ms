// One step of a system on the GPU: its emitter advanced and its inputs gathered on the CPU, then
// the work its kernels wait for.

import { Mat4, identity } from "../../math/math3d";
import { ModuleUse, SimulationSpace, TrailMode, TrailModule } from "../asset";
import { SimStep } from "../simBlocks";
import {
	colliderTable, cpuSimGap, depthRows, fieldTable, readsDistanceField, sdfRows, vectorFieldRows,
} from "../collision";
import { noDepth } from "../collisionBlock";
import { DepthCamera, seenFrom } from "../sceneDepth";
import { GpuSimState, GpuStepPlan, GpuUpdate, endPart, firstPart, planStep } from "../gpuExecutor";
import { GpuLink } from "../gpuEvents";
import { gather, inTable, placePatches, updateOf, waitingVolume } from "../gpuInteract";
import { contextGeneration } from "../../gpu/door";
import { emitterAt, enterStep, moduleTime } from "./clock";
import { eventsOf, renewTarget, targets } from "./computeTarget";
import { wait } from "./computeTurns";
import { advanceEmitter } from "./emission";
import { endOfStep, simStepOf } from "./gpuStep";
import { requireVolumes } from "./placed";
import { FrameSteps, ParticleSystem } from "./state";
import { trailsMoved } from "./trails";
import { NO_VIEW } from "../../gpu/handles";

// What one step asks of the GPU, made without it: the runs advanceEmitter left and the system's
// frame, so a caller holding its systems in an array takes no reference across the device.
export struct GpuStep {
	sim: int32;
	step: SimStep;
	modules: Vec<ModuleUse>;
	// moduleTime of the system.
	time: float32;
	// From the simulation's space to the one the step's trail points are kept in.
	trailPlace: Mat4;
}

// How many ribbons a system's particles join, 0 when its trails are not ribbons.
function ribbonsOf(sys: ParticleSystem): int32 {
	const trails: Borrow<TrailModule> = sys.asset.trails;
	if (!trails.enabled || trails.mode != TrailMode.Ribbon) { return 0; }
	return trails.ribbonCount > 1 ? trails.ribbonCount : 1;
}

function gpuStepOf(ref sys: ParticleSystem, h: float32): GpuStep {
	const at: int32 = sys.gpuSim;
	const step = simStepOf(sys, h, targets[at].curves, eventsOf(sys), ribbonsOf(sys));
	targets[at].quiet = endOfStep(sys, h, targets[at].quiet);
	if (targets[at].interaction.needed) { meetSurroundings(sys, at); }
	const trailPlace: Mat4 = trailsMoved(sys) ? emitterAt(sys, 0.0) : identity();
	return { sim: at, step, modules: sys.asset.modules, time: moduleTime(sys), trailPlace };
}

// Gathers what the particles of target `at` meet this step, and places the mesh and the textures
// the target lacks.
function meetSurroundings(sys: Borrow<ParticleSystem>, at: int32): void {
	requireVolumes(sys.asset, sys.vectorField, sys.distanceField);
	const local: boolean = sys.asset.main.simulationSpace == SimulationSpace.Local;
	const reads: boolean = readsDistanceField(sys.asset);
	const seen: boolean = cpuSimGap(sys.asset) != "" && sys.sceneDepth.view != NO_VIEW;
	const camera: DepthCamera = local
		? seenFrom(sys.sceneDepth.camera, sys.world) : sys.sceneDepth.camera;
	gather(
		targets[at].interaction, inTable(colliderTable(sys.asset, sys.colliders)),
		inTable(fieldTable(
			sys.asset, sys.forceFields, vectorFieldRows(sys.asset.vectorField, sys.vectorField),
			sdfRows(reads, sys.distanceField),
		)),
		seen ? depthRows(camera, sys.asset.collision.depthThickness) : noDepth(),
		seen ? sys.sceneDepth.view : NO_VIEW,
	);
	const lost: boolean = targets[at].madeIn != contextGeneration();
	if (lost || targets[at].interaction.patchesAt != sys.patchesAt) {
		let met = move targets[at].interaction;
		placePatches(met, sys.patches, sys.patchesAt, !lost);
		targets[at].interaction = met;
	}
	if (sys.asset.vectorField.enabled &&
		(lost || targets[at].interaction.vectorField.view == NO_VIEW)) {
		targets[at].interaction.vectorField = waitingVolume(sys.vectorField.texture);
	}
	if (reads && (lost || targets[at].interaction.distanceField.view == NO_VIEW)) {
		targets[at].interaction.distanceField = waitingVolume(sys.distanceField.texture);
	}
}

// Takes the step. A context loss takes the particles with it; the system then starts again empty.
export function runGpuStep(sink s: GpuStep): void {
	const { sim: at, step } = s;
	renewTarget(at, step.events);
	let update: GpuUpdate | null = null;
	if (targets[at].interaction.needed) {
		let met = move targets[at].interaction;
		update = updateOf(met);
		targets[at].interaction = met;
	}
	let state: GpuSimState = targets[at].sim;
	const plan: GpuStepPlan = planStep(state, step);
	targets[at].sim = state;
	const parts: int32 = plan.endPart() - plan.firstPart() + (s.modules.length as int32)
		+ (targets[at].trails >= 0 ? 1 : 0);
	wait({
		sim: at, state, plan, update, modules: s.modules, dt: step.dt, time: s.time,
		trailPlace: s.trailPlace, link: null, child: -1, stepIndex: 0,
	}, parts);
}

export function stepGpuTarget(ref sys: ParticleSystem, h: float32): void {
	if (sys.gpuSim < 0) { return; }
	runGpuStep(gpuStepOf(sys, h));
}

// The frame's step `k` of a GPU-target system, its emitter advanced on the CPU; runGpuStep records
// it.
export function advanceForGpu(ref sys: ParticleSystem, frame: FrameSteps, k: int32): GpuStep {
	const h: float64 = enterStep(sys, frame, k);
	advanceEmitter(sys, h);
	return gpuStepOf(sys, h as float32);
}

// Hands the events of the system `parent`'s last step, numbered `stepIndex`, to the sub-emitter
// `link`, before the system `child` steps; both are their gpuSim.
export function emitWithinGpu(
	parent: int32, child: int32, link: GpuLink, stepIndex: uint32,
): void {
	wait({
		sim: parent, state: targets[parent].sim, plan: null, update: null, modules: [], dt: 0.0,
		time: 0.0, trailPlace: identity(), link, child, stepIndex,
	}, 1);
}
