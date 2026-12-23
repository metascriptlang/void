// The work of a frame on the GPU, kept until the frame submits so that systems which share no buffer
// record side by side (gpuTurns.ms).

import { Mat4 } from "../../math/math3d";
import { ModuleUse } from "../asset";
import {
	GpuSimState, GpuStepPlan, GpuUpdate, endPart, firstPart, recordPart,
} from "../gpuExecutor";
import { GpuOrdered, GpuTurns, add, isEmpty, taken } from "../gpuTurns";
import { GpuLink, emitGpu } from "../gpuEvents";
import { recordTrailsGpu } from "../gpuTrails";
import { runModuleGpu } from "../particleModule";
import { contextGeneration } from "../../gpu/door";
import { beginComputePass, endComputePass } from "../../gpu/doorCompute";
import { doorBeforeSubmit } from "../../gpu/doorGpu";
import { gpuTrails, releaseTarget, targets } from "./computeTarget";

// Work of the frame not recorded yet: a step of system `sim` with its app modules and trail points, or,
// with a link, the events of `sim`'s last step handed to `child`. `state` is the system as the work
// left it, because a later step of the frame swaps its lists.
export struct GpuWork {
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

export function wait(sink work: GpuWork, parts: int32): void {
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
	for (const at of leaving) { releaseTarget(at); }
	leaving.length = 0;
}

function recordWork(w: Borrow<GpuWork>, part: int32): void {
	const link = w.link;
	if (link !== null) {
		emitGpu(w.state, targets[w.child].sim, link, w.stepIndex);
		return;
	}
	const plan = w.plan;
	if (plan === null) { return; }
	const at: int32 = plan.firstPart() + part;
	const module: int32 = at - plan.endPart();
	if (module < 0) {
		beginComputePass();
		recordPart(plan, at, targets[w.sim].curves, w.update);
		endComputePass();
	} else if (module < (w.modules.length as int32)) {
		const use: Borrow<ModuleUse> = w.modules[module];
		runModuleGpu(w.state, use.module, use.values, w.dt, w.time);
	} else {
		recordTrailsGpu(gpuTrails[targets[w.sim].trails], w.state, w.dt, w.trailPlace);
	}
}

export function freeGpuTarget(at: int32): void {
	if (at < 0) { return; }
	if (!waiting.isEmpty()) {
		leaving.push(at);
		return;
	}
	releaseTarget(at);
}
