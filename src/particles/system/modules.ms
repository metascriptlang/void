import { ModuleUse } from "../asset";
import { SimParticle } from "../simBlocks";
import { vec3f } from "../../shader/std";
import { ModuleInput, runParticleModule } from "../particleModule";
import { POS_X, VEL_X, AGE, LIFETIME } from "../columns";
import { ParticleSystem, get, getAxes, put, putAxes } from "./state";
import { forBlock, ofBlock, saturate } from "./values";
import { recordTrail } from "./trails";
import { moduleTime } from "./clock";

// The app's modules over the particles the asset's own left alive. One they age past its lifetime leaves
// on the next step.
export function runModules(ref sys: ParticleSystem, h: float32): void {
	for (const use of sys.asset.modules) {
		for (let i = 0; i < sys.count; i++) {
			const p: SimParticle = moduleParticle(sys, i);
			keepModule(sys, i, runParticleModule(use.module, p, moduleInput(sys, use, i, p, h)));
		}
	}
	recordModuleTrails(sys);
}

export function moduleParticle(sys: ParticleSystem, i: int32): SimParticle {
	return {
		position: forBlock(getAxes(sys, POS_X, i)), velocity: forBlock(getAxes(sys, VEL_X, i)),
		move: vec3f(0.0, 0.0, 0.0), age: get(sys, AGE, i), lifetime: get(sys, LIFETIME, i),
		pending: -1.0,
	};
}

export function moduleInput(
	sys: ParticleSystem, use: ModuleUse, i: int32, p: SimParticle, h: float32,
): ModuleInput {
	return {
		dt: h, time: moduleTime(sys), tN: saturate(p.age / p.lifetime), seed: sys.seeds[i],
		a: use.values[0], b: use.values[1], c: use.values[2], d: use.values[3],
	};
}

export function keepModule(ref sys: ParticleSystem, i: int32, after: SimParticle): void {
	putAxes(sys, POS_X, i, ofBlock(after.position));
	putAxes(sys, VEL_X, i, ofBlock(after.velocity));
	put(sys, AGE, i, after.age);
}

// The trail points of a step whose modules had the last word on where a particle is.
export function recordModuleTrails(ref sys: ParticleSystem): void {
	if (sys.asset.modules.length == 0) { return; }
	for (let i = 0; i < sys.count; i++) {
		recordTrail(sys, i, getAxes(sys, POS_X, i), get(sys, AGE, i));
	}
}
