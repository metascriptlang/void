import { Vec3 } from "../../math/math3d";
import { stop } from "../stop";
import { SimCurves, simCurves } from "../simTables";
import { Vec4f } from "../../shader/std";
import { FeedbackSim, destroy, slots, stepped, writeInstances } from "../feedbackSim";
import { visualRows } from "../visual";
import { contextGeneration } from "../../gpu/door";
import { ParticleSystem } from "./state";
import { simStepOf, endOfStep } from "./gpuStep";
import { BufferId } from "../../gpu/handles";

struct Held {
	sim: FeedbackSim;
	curves: SimCurves;
	madeIn: int32;
	// Seconds since the system's last spawn.
	quiet: float32;
}

let held: Vec<Held> = [];
let heldFree: Vec<int32> = [];

export function gpuTargetFor(sys: ParticleSystem): int32 {
	const curves = simCurves(sys.asset, sys.curves);
	if (!curves.ok) {
		stop(`the GPU target opened for an asset whose looks do not fit: ${curves.error}`);
	}
	const one: Held = {
		sim: FeedbackSim.create(sys.capacity, curves.value, sys.spawned), curves: curves.value,
		madeIn: contextGeneration(), quiet: 0.0,
	};
	if (heldFree.length > 0) {
		const at: int32 = heldFree.pop() as int32;
		held[at] = one;
		return at;
	}
	held.push(one);
	return (held.length as int32) - 1;
}

export function freeGpuTarget(at: int32): void {
	if (at < 0) { return; }
	if (held[at].madeIn == contextGeneration()) { held[at].sim.destroy(); }
	heldFree.push(at);
}

// A context loss takes the particles: the system goes on from none, as on compute.
export function stepGpuTarget(ref sys: ParticleSystem, h: float32): void {
	const at: int32 = sys.gpuSim;
	if (at < 0) { return; }
	if (held[at].madeIn != contextGeneration()) {
		held[at].sim = FeedbackSim.create(sys.capacity, held[at].curves, sys.spawned);
		held[at].madeIn = contextGeneration();
	}
	const step = simStepOf(sys, h, held[at].curves, 0, 0);
	held[at].quiet = endOfStep(sys, h, held[at].quiet);
	held[at].sim.stepped(step);
}

export function capturedSlots(sys: ParticleSystem): Vec<float32> {
	return held[sys.gpuSim].sim.slots();
}

// Fills the instances of a stream of ParticleVisual, the sheet's frames laid over `tile`, or of
// Particle.
export function writeCaptured(
	sys: ParticleSystem, visual: boolean, tile: Vec4f, cameraVelocity: Vec3, instances: BufferId,
): void {
	const at: int32 = sys.gpuSim;
	if (at < 0 || held[at].madeIn != contextGeneration()) { return; }
	const readsMove: boolean = held[at].curves.speedLooks.z == 1.0;
	const rows = visualRows(sys.asset, sys.world, readsMove, tile, cameraVelocity);
	held[at].sim.writeInstances(rows, visual, instances);
}
