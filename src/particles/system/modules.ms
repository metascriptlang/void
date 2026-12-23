import { vec3 } from "../../math/math3d";
import { ModuleUse } from "../asset";
import { SimParticle } from "../simBlocks";
import { vec3f } from "../../shader/std";
import { ModuleInput, runParticleModule } from "../particleModule";
import { POS_X, POS_Y, POS_Z, VEL_X, VEL_Y, VEL_Z, AGE, LIFETIME } from "../columns";
import { ParticleSystem, put, get } from "./state";
import { saturate } from "./values";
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
		position: vec3f(get(sys, POS_X, i), get(sys, POS_Y, i), get(sys, POS_Z, i)),
		velocity: vec3f(get(sys, VEL_X, i), get(sys, VEL_Y, i), get(sys, VEL_Z, i)),
		move: vec3f(0.0, 0.0, 0.0), age: get(sys, AGE, i), lifetime: get(sys, LIFETIME, i), pending: -1.0,
	};
}

export function moduleInput(sys: ParticleSystem, use: ModuleUse, i: int32, p: SimParticle, h: float32): ModuleInput {
	return {
		dt: h, time: moduleTime(sys), tN: saturate(p.age / p.lifetime), seed: sys.seeds[i],
		a: use.values[0], b: use.values[1], c: use.values[2], d: use.values[3],
	};
}

export function keepModule(ref sys: ParticleSystem, i: int32, after: SimParticle): void {
	put(sys, POS_X, i, after.position.x);
	put(sys, POS_Y, i, after.position.y);
	put(sys, POS_Z, i, after.position.z);
	put(sys, VEL_X, i, after.velocity.x);
	put(sys, VEL_Y, i, after.velocity.y);
	put(sys, VEL_Z, i, after.velocity.z);
	put(sys, AGE, i, after.age);
}

// The trail points of a step whose modules had the last word on where a particle is.
export function recordModuleTrails(ref sys: ParticleSystem): void {
	if (sys.asset.modules.length == 0) { return; }
	for (let i = 0; i < sys.count; i++) {
		recordTrail(sys, i, vec3(get(sys, POS_X, i), get(sys, POS_Y, i), get(sys, POS_Z, i)), get(sys, AGE, i));
	}
}
