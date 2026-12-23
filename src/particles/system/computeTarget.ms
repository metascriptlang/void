import { Mat4, identity } from "../../math/math3d";
import { ParticleSystemAsset, SimulationSpace, ModuleUse, TrailMode, TrailModule } from "../asset";
import { SimStep } from "../simBlocks";
import { SimCurves, simCurves } from "../simTables";
import { CompiledCurves } from "../compiled";
import {
	cpuSimGap, readsDistanceField, sdfRows, vectorFieldRows, colliderTable, depthRows, fieldTable,
} from "../collision";
import { noDepth } from "../collisionBlock";
import { runModuleGpu } from "../particleModule";
import { DepthCamera, seenFrom } from "../sceneDepth";
import {
	GpuSimState, GpuStepPlan, GpuUpdate, WANTS_BIRTH, WANTS_COLLISION, WANTS_DEATH, endPart,
	firstPart, planStep, recordPart,
} from "../gpuExecutor";
import { GpuOrdered, GpuTurns, add, isEmpty, taken } from "../gpuTurns";
import { GpuLink, emitGpu } from "../gpuEvents";
import { GpuOrder } from "../gpuDraw";
import { GpuTrails, recordTrailsGpu } from "../gpuTrails";
import {
	GpuInteraction, freeInteraction, gather, inTable, placePatches, updateOf, waitingVolume,
} from "../gpuInteract";
import { trailGap } from "../trailTables";
import { contextGeneration } from "../../gpu/door";
import { beginComputePass, endComputePass } from "../../gpu/doorCompute";
import { doorBeforeSubmit } from "../../gpu/doorGpu";
import { enterStep, emitterAt, moduleTime, trailStep } from "./clock";
import { advanceEmitter } from "./emission";
import { requireVolumes } from "./placed";
import { FrameSteps, ParticleSystem } from "./state";
import { trailsMoved } from "./trails";
import { simStepOf, endOfStep } from "./gpuStep";

export let gpuSims: Vec<GpuSimState> = [];
let gpuSimGenerations: Vec<int32> = [];
let gpuSimFree: Vec<int32> = [];
export let gpuSimCurves: Vec<SimCurves> = [];
// Seconds since each system's last spawn.
let gpuSimQuiet: Vec<float32> = [];
export let gpuSimOrders: Vec<GpuOrder> = [];
let gpuSimInteractions: Vec<GpuInteraction> = [];
// Each system's trails in gpuTrails, -1 without any.
export let gpuSimTrails: Vec<int32> = [];
export let gpuTrails: Vec<GpuTrails> = [];
let gpuTrailsFree: Vec<int32> = [];

function openTrails(sys: ParticleSystem): int32 {
	const asset: Borrow<ParticleSystemAsset> = sys.asset;
	if (!asset.trails.enabled) { return -1; }
	const c: Borrow<CompiledCurves> = sys.curves;
	const gap = trailGap(asset, c, sys.capacity, trailStep(sys));
	if (gap != "") {
		console.log(`particles: the GPU target opened for ${gap}; its fixedStep changed after the target was chosen`);
		unreachable;
	}
	const made = GpuTrails.create(asset, c, sys.capacity, trailStep(sys));
	if (gpuTrailsFree.length > 0) {
		const at: int32 = gpuTrailsFree.pop() as int32;
		gpuTrails[at] = made;
		return at;
	}
	gpuTrails.push(made);
	return (gpuTrails.length as int32) - 1;
}

// The kinds of event the system's sub-emitters wait for.
function eventsOf(sys: ParticleSystem): int32 {
	return (sys.births.length > 0 ? WANTS_BIRTH : 0) + (sys.wantCollision ? WANTS_COLLISION : 0) +
		(sys.wantDeath ? WANTS_DEATH : 0);
}

// Makes the GPU target's buffers for a system that has none.
export function openGpuTarget(ref sys: ParticleSystem): void { sys.gpuSim = gpuTargetFor(sys); }

// openGpuTarget for a system held in an array: the caller keeps the number, and no reference to the
// system crosses the device.
export function gpuTargetFor(sys: ParticleSystem): int32 {
	const looks = simCurves(sys.asset, sys.curves);
	if (!looks.ok) {
		console.log(`particles: the GPU target opened for an asset whose looks do not fit: ${looks.error}`);
		unreachable;
	}
	let sim = GpuSimState.create(sys.capacity, eventsOf(sys), sys.bears);
	sim.spawned = sys.spawned;
	if (gpuSimFree.length > 0) {
		const at: int32 = gpuSimFree.pop() as int32;
		gpuSims[at] = sim;
		gpuSimGenerations[at] = contextGeneration();
		gpuSimCurves[at] = looks.value;
		gpuSimQuiet[at] = 0.0;
		gpuSimOrders[at] = GpuOrder.none();
		gpuSimInteractions[at] = GpuInteraction.create(sys.asset);
		gpuSimTrails[at] = openTrails(sys);
		return at;
	}
	gpuSims.push(sim);
	gpuSimGenerations.push(contextGeneration());
	gpuSimCurves.push(looks.value);
	gpuSimQuiet.push(0.0);
	gpuSimOrders.push(GpuOrder.none());
	gpuSimInteractions.push(GpuInteraction.create(sys.asset));
	gpuSimTrails.push(openTrails(sys));
	return (gpuSims.length as int32) - 1;
}

// Frees the GPU target's buffers; a later playSystem makes them again.
export function closeGpuTarget(ref sys: ParticleSystem): void {
	freeGpuTarget(leaveGpuTarget(sys));
}

// closeGpuTarget in two, for a system held in an array.
export function leaveGpuTarget(ref sys: ParticleSystem): int32 {
	const at: int32 = sys.gpuSim;
	sys.gpuSim = -1;
	return at;
}

export function freeGpuTarget(at: int32): void {
	if (at < 0) { return; }
	if (!waiting.isEmpty()) {
		leaving.push(at);
		return;
	}
	const trails: int32 = gpuSimTrails[at];
	if (gpuSimGenerations[at] == contextGeneration()) {
		gpuSims[at].destroy();
		let order = gpuSimOrders[at];
		order.destroy();
		let met = gpuSimInteractions[at];
		freeInteraction(met);
		if (trails >= 0) { gpuTrails[trails].destroy(); }
	}
	if (trails >= 0) { gpuTrailsFree.push(trails); }
	gpuSimFree.push(at);
}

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
	const local: boolean = sys.asset.main.simulationSpace == SimulationSpace.Local;
	const at: int32 = sys.gpuSim;
	const step = simStepOf(sys, h, gpuSimCurves[at], eventsOf(sys), ribbonsOf(sys));
	gpuSimQuiet[at] = endOfStep(sys, h, gpuSimQuiet[at]);
	if (gpuSimInteractions[sys.gpuSim].needed) { meetSurroundings(sys, local); }
	const trailPlace: Mat4 = trailsMoved(sys) ? emitterAt(sys, 0.0) : identity();
	return { sim: sys.gpuSim, step, modules: sys.asset.modules, time: moduleTime(sys), trailPlace };
}

function meetSurroundings(ref sys: ParticleSystem, local: boolean): void {
	requireVolumes(sys.asset, sys.vectorField, sys.distanceField);
	const reads: boolean = readsDistanceField(sys.asset);
	const seen: boolean = cpuSimGap(sys.asset) != "" && sys.sceneDepth.view != 0;
	const camera: DepthCamera = local ? seenFrom(sys.sceneDepth.camera, sys.world) : sys.sceneDepth.camera;
	gather(
		gpuSimInteractions[sys.gpuSim], inTable(colliderTable(sys.asset, sys.colliders)),
		inTable(fieldTable(
			sys.asset, sys.forceFields, vectorFieldRows(sys.asset.vectorField, sys.vectorField),
			sdfRows(reads, sys.distanceField),
		)),
		seen ? depthRows(camera, sys.asset.collision.depthThickness) : noDepth(), seen ? sys.sceneDepth.view : 0,
	);
	if (gpuSimInteractions[sys.gpuSim].patchesAt != sys.patchesAt || gpuSimGenerations[sys.gpuSim] != contextGeneration()) {
		let met = gpuSimInteractions[sys.gpuSim];
		placePatches(met, sys.patches, sys.patchesAt, gpuSimGenerations[sys.gpuSim] == contextGeneration());
		gpuSimInteractions[sys.gpuSim] = met;
	}
	const lost: boolean = gpuSimGenerations[sys.gpuSim] != contextGeneration();
	if (sys.asset.vectorField.enabled && (lost || gpuSimInteractions[sys.gpuSim].vectorField.view == 0)) {
		gpuSimInteractions[sys.gpuSim].vectorField = waitingVolume(sys.vectorField.texture);
	}
	if (reads && (lost || gpuSimInteractions[sys.gpuSim].distanceField.view == 0)) {
		gpuSimInteractions[sys.gpuSim].distanceField = waitingVolume(sys.distanceField.texture);
	}
}

// Work of the frame not recorded yet: a step of system `sim` with its app modules and trail points, or,
// with a link, the events of `sim`'s last step handed to `child`. `state` is the system as the work
// left it, because a later step of the frame swaps its lists.
struct GpuWork {
	sim: int32;
	state: GpuSimState;
	plan: GpuStepPlan | null;
	update: GpuUpdate | null;
	modules: Vec<ModuleUse>;
	dt: float32;
	time: float32;
	trailPlace: Mat4;
	link: GpuLink | null;
	child: int32;
	stepIndex: uint32;
}

let waiting: GpuTurns<GpuWork> = { works: [], entries: [], last: [], turns: 0 };
// The context the work was made in.
let waitingFor: int32 = -1;
let recordsBeforeSubmit: boolean = false;
// Systems freed while their work waits.
let leaving: Vec<int32> = [];

function wait(work: GpuWork, parts: int32): void {
	if (waitingFor != contextGeneration()) {
		waitingFor = contextGeneration();
		waiting = { works: [], entries: [], last: [], turns: 0 };
	}
	if (!recordsBeforeSubmit) {
		recordsBeforeSubmit = true;
		doorBeforeSubmit(recordWaiting);
	}
	waiting.add(work, parts, work.sim, work.child);
}

// Records the work that waits, the systems side by side. Whatever reads a system's particles on the GPU
// asks for it first, and the frame's submit does last.
export function recordWaiting(): void {
	if (waiting.isEmpty()) { return; }
	const now: GpuOrdered<GpuWork> = waiting.taken();
	if (waitingFor == contextGeneration()) {
		for (const turn of now.order) { recordWork(now.works[turn.work], turn.part); }
	}
	for (const at of leaving) { freeGpuTarget(at); }
	leaving.length = 0;
}

function recordWork(w: Borrow<GpuWork>, part: int32): void {
	const link = w.link;
	if (link !== null) {
		emitGpu(w.state, gpuSims[w.child], link, w.stepIndex);
		return;
	}
	const plan = w.plan;
	if (plan === null) { return; }
	const at: int32 = plan.firstPart() + part;
	const module: int32 = at - plan.endPart();
	if (module < 0) {
		beginComputePass();
		recordPart(plan, at, gpuSimCurves[w.sim], w.update);
		endComputePass();
	} else if (module < (w.modules.length as int32)) {
		runModuleGpu(w.state, w.modules[module].module, w.modules[module].values, w.dt, w.time);
	} else {
		recordTrailsGpu(gpuTrails[gpuSimTrails[w.sim]], w.state, w.dt, w.trailPlace);
	}
}

// Takes the step. A context loss takes the particles with it; the system then starts again empty.
export function runGpuStep(s: GpuStep): void {
	let sim = gpuSims[s.sim];
	if (gpuSimGenerations[s.sim] != contextGeneration()) {
		sim = GpuSimState.create(sim.capacity, s.step.events, sim.bears);
		sim.spawned = gpuSims[s.sim].spawned;
		gpuSimGenerations[s.sim] = contextGeneration();
		gpuSimOrders[s.sim] = GpuOrder.none();
		if (gpuSimTrails[s.sim] >= 0) { gpuTrails[gpuSimTrails[s.sim]] = gpuTrails[gpuSimTrails[s.sim]].remade(); }
	}
	let update: GpuUpdate | null = null;
	if (gpuSimInteractions[s.sim].needed) {
		let met = gpuSimInteractions[s.sim];
		update = updateOf(met);
		gpuSimInteractions[s.sim] = met;
	}
	const plan: GpuStepPlan = planStep(sim, s.step);
	gpuSims[s.sim] = sim;
	const parts: int32 = plan.endPart() - plan.firstPart() + (s.modules.length as int32) + (gpuSimTrails[s.sim] >= 0 ? 1 : 0);
	wait({
		sim: s.sim, state: sim, plan, update, modules: s.modules, dt: s.step.dt, time: s.time, trailPlace: s.trailPlace,
		link: null, child: -1, stepIndex: 0,
	}, parts);
}

export function stepGpuTarget(ref sys: ParticleSystem, h: float32): void {
	if (sys.gpuSim < 0) { return; }
	const step: GpuStep = gpuStepOf(sys, h);
	runGpuStep(step);
}

// The frame's step `k` of a GPU-target system, its emitter advanced on the CPU; runGpuStep records it.
export function advanceForGpu(ref sys: ParticleSystem, frame: FrameSteps, k: int32): GpuStep {
	const h: float64 = enterStep(sys, frame, k);
	advanceEmitter(sys, h);
	return gpuStepOf(sys, h as float32);
}

// Hands the events of the system `parent`'s last step, numbered `stepIndex`, to the sub-emitter
// `link`, before the system `child` steps; both are their gpuSim.
export function emitWithinGpu(parent: int32, child: int32, link: GpuLink, stepIndex: uint32): void {
	wait({
		sim: parent, state: gpuSims[parent], plan: null, update: null, modules: [], dt: 0.0, time: 0.0, trailPlace: identity(),
		link, child, stepIndex,
	}, 1);
}
