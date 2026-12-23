import { Vec3 } from "../../math/math3d";
import { SimCurves, simCurves } from "../simTables";
import { Vec4f } from "../../shader/std";
import { FeedbackSim, destroy, slots, stepped, writeInstances } from "../feedbackSim";
import { visualRows } from "../visual";
import { contextGeneration } from "../../gpu/door";
import { ParticleSystem } from "./state";
import { simStepOf, endOfStep } from "./gpuStep";

struct Held {
	sim: FeedbackSim;
	curves: SimCurves;
	madeIn: int32;
	// Seconds since the system's last spawn.
	quiet: float32;
}

let held: Vec<Held> = [];
let heldFree: Vec<int32> = [];

export function openGpuTarget(ref sys: ParticleSystem): void { sys.gpuSim = gpuTargetFor(sys); }

export function gpuTargetFor(sys: ParticleSystem): int32 {
	const curves = simCurves(sys.asset, sys.curves);
	if (!curves.ok) {
		console.log(`particles: the GPU target opened for an asset whose looks do not fit: ${curves.error}`);
		unreachable;
	}
	const one: Held = {
		sim: FeedbackSim.create(sys.capacity, curves.value, sys.spawned), curves: curves.value, madeIn: contextGeneration(),
		quiet: 0.0,
	};
	if (heldFree.length > 0) {
		const at: int32 = heldFree.pop() as int32;
		held[at] = one;
		return at;
	}
	held.push(one);
	return (held.length as int32) - 1;
}

export function closeGpuTarget(ref sys: ParticleSystem): void { freeGpuTarget(leaveGpuTarget(sys)); }

export function leaveGpuTarget(ref sys: ParticleSystem): int32 {
	const at: int32 = sys.gpuSim;
	sys.gpuSim = -1;
	return at;
}

export function freeGpuTarget(at: int32): void {
	if (at < 0) { return; }
	if (held[at].madeIn == contextGeneration()) { held[at].sim.destroy(); }
	heldFree.push(at);
}

// A context loss takes the particles: the system goes on from none, as on compute.
export function stepGpuTarget(ref sys: ParticleSystem, h: float32): void {
	if (sys.gpuSim < 0) { return; }
	let one = held[sys.gpuSim];
	if (one.madeIn != contextGeneration()) {
		one.sim = FeedbackSim.create(sys.capacity, one.curves, sys.spawned);
		one.madeIn = contextGeneration();
	}
	const step = simStepOf(sys, h, one.curves, 0, 0);
	one.quiet = endOfStep(sys, h, one.quiet);
	let sim = one.sim;
	sim.stepped(step);
	one.sim = sim;
	held[sys.gpuSim] = one;
}

export function capturedSlots(sys: ParticleSystem): Vec<float32> { return held[sys.gpuSim].sim.slots(); }

// Fills the instances of a stream of ParticleVisual, the sheet's frames laid over `tile`, or of Particle.
export function writeCaptured(
	sys: ParticleSystem, visual: boolean, tile: Vec4f, cameraVelocity: Vec3, instances: uint32,
): void {
	if (sys.gpuSim < 0) { return; }
	const one = held[sys.gpuSim];
	if (one.madeIn != contextGeneration()) { return; }
	const rows = visualRows(sys.asset, sys.world, one.curves.speedLooks.z == 1.0, tile, cameraVelocity);
	one.sim.writeInstances(rows, visual, instances);
}
