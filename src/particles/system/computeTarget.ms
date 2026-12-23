// The GPU target of a build with compute (simTarget.ms chose it; gpuExecutor.ms runs it): what each
// system it runs holds on the GPU.

import { ParticleSystemAsset } from "../asset";
import { SimCurves, simCurves } from "../simTables";
import { CompiledCurves } from "../compiled";
import { GpuSimState, WANTS_BIRTH, WANTS_COLLISION, WANTS_DEATH } from "../gpuExecutor";
import { GpuOrder } from "../gpuDraw";
import { GpuTrails } from "../gpuTrails";
import { GpuInteraction, freeInteraction } from "../gpuInteract";
import { trailGap } from "../trailTables";
import { contextGeneration } from "../../gpu/door";
import { trailStep } from "./clock";
import { ParticleSystem } from "./state";

export struct ComputeTarget {
	sim: GpuSimState;
	// The context its buffers were made in.
	madeIn: int32;
	curves: SimCurves;
	// Seconds since the system's last spawn.
	quiet: float32;
	order: GpuOrder;
	interaction: GpuInteraction;
	// Its trails in gpuTrails, -1 without any.
	trails: int32;
}

// By ParticleSystem.gpuSim.
export let targets: Vec<ComputeTarget> = [];
let freeTargets: Vec<int32> = [];
export let gpuTrails: Vec<GpuTrails> = [];
let freeTrails: Vec<int32> = [];

// The kinds of event the system's sub-emitters wait for.
export function eventsOf(sys: ParticleSystem): int32 {
	return (sys.births.length > 0 ? WANTS_BIRTH : 0) + (sys.wantCollision ? WANTS_COLLISION : 0) +
		(sys.wantDeath ? WANTS_DEATH : 0);
}

// Makes the GPU target's buffers for a system that has none. The caller keeps the number, so a
// system held in an array gives no reference to itself across the device.
export function gpuTargetFor(sys: ParticleSystem): int32 {
	const looks = simCurves(sys.asset, sys.curves);
	if (!looks.ok) {
		console.log(
			`particles: the GPU target opened for an asset whose looks do not fit: ${looks.error}`,
		);
		unreachable;
	}
	let sim = GpuSimState.create(sys.capacity, eventsOf(sys), sys.bears);
	sim.spawned = sys.spawned;
	const target: ComputeTarget = {
		sim, madeIn: contextGeneration(), curves: looks.value, quiet: 0.0, order: GpuOrder.none(),
		interaction: GpuInteraction.create(sys.asset), trails: openTrails(sys),
	};
	if (freeTargets.length > 0) {
		const at: int32 = freeTargets.pop() as int32;
		targets[at] = target;
		return at;
	}
	targets.push(target);
	return (targets.length as int32) - 1;
}

function openTrails(sys: ParticleSystem): int32 {
	const asset: Borrow<ParticleSystemAsset> = sys.asset;
	if (!asset.trails.enabled) { return -1; }
	const c: Borrow<CompiledCurves> = sys.curves;
	const gap = trailGap(asset, c, sys.capacity, trailStep(sys));
	if (gap != "") {
		console.log(
			`particles: the GPU target opened for ${gap}; `
				+ "its fixedStep changed after the target was chosen",
		);
		unreachable;
	}
	const made = GpuTrails.create(asset, c, sys.capacity, trailStep(sys));
	if (freeTrails.length > 0) {
		const at: int32 = freeTrails.pop() as int32;
		gpuTrails[at] = made;
		return at;
	}
	gpuTrails.push(made);
	return (gpuTrails.length as int32) - 1;
}

// Frees the buffers of target `at`; none of its work may still wait.
export function releaseTarget(at: int32): void {
	const trails: int32 = targets[at].trails;
	if (targets[at].madeIn == contextGeneration()) {
		targets[at].sim.destroy();
		targets[at].order.destroy();
		let met = move targets[at].interaction;
		freeInteraction(met);
		if (trails >= 0) { gpuTrails[trails].destroy(); }
	}
	if (trails >= 0) { freeTrails.push(trails); }
	freeTargets.push(at);
}

// Gives target `at` buffers of the live context when a loss took its own, and its particles with
// them; the system then starts again empty.
export function renewTarget(at: int32, events: int32): void {
	if (targets[at].madeIn == contextGeneration()) { return; }
	const lost: GpuSimState = targets[at].sim;
	let sim = GpuSimState.create(lost.capacity, events, lost.bears);
	sim.spawned = lost.spawned;
	targets[at].sim = sim;
	targets[at].madeIn = contextGeneration();
	targets[at].order = GpuOrder.none();
	const trails: int32 = targets[at].trails;
	if (trails >= 0) { gpuTrails[trails] = gpuTrails[trails].remade(); }
}
