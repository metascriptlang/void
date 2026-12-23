import { Vec3 } from "../../math/math3d";
import { SimulationSpace, TrailModule } from "../asset";
import { unitDraw } from "../curve";
import { DRAW_TRAIL, DRAW_TRAIL_LIFETIME, pointSeconds } from "../trailBlock";
import { clearSlot, orphan, record } from "../trailRing";
import { LIFETIME, SIZE_X, COLOR_R, COLOR_G, COLOR_B, COLOR_A } from "../columns";
import { ParticleSystem, get } from "./state";
import { emitterAt } from "./clock";

export function recordTrail(ref sys: ParticleSystem, i: int32, at: Vec3, age: float32): void {
	if (sys.trails.perSlot > 0 && hasTrail(sys, i)) {
		const kept: Vec3 = trailsMoved(sys) ? at * emitterAt(sys, 0.0) : at;
		sys.trails.record(i, kept, age, trailSeconds(sys, i), sys.asset.trails.minVertexDistance);
	}
}

// Whether a particle's points are kept in another space than the particle: a local system whose
// trails stay in the world, where trail.ms reads them back as they are.
export function trailsMoved(sys: ParticleSystem): boolean {
	return sys.asset.trails.worldSpace && sys.asset.main.simulationSpace != SimulationSpace.World;
}

// Whether the Trails module's ratio gave particle `i` a trail.
export function hasTrail(sys: ParticleSystem, i: int32): boolean {
	return unitDraw(sys.seeds[i], DRAW_TRAIL) < sys.asset.trails.ratio;
}

// How long particle `i`'s trail points live: a share of its lifetime, scaled by its size when
// the module asks.
export function trailSeconds(sys: ParticleSystem, i: int32): float32 {
	const t: Borrow<TrailModule> = sys.asset.trails;
	return pointSeconds(
		sys.curves.trailLifetime.evaluate(0.0, unitDraw(sys.seeds[i], DRAW_TRAIL_LIFETIME)), get(sys, LIFETIME, i),
		get(sys, SIZE_X, i), t.sizeAffectsLifetime ? 1.0 : 0.0,
	);
}

// A dying particle's trail drains on its own when it outlives the particle, else goes with it.
export function endTrail(ref sys: ParticleSystem, i: int32, age: float32): void {
	if (sys.trails.perSlot == 0) { return; }
	if (!sys.asset.trails.dieWithParticles && hasTrail(sys, i)) {
		sys.trails.orphan(i, age, trailSeconds(sys, i),
			{ r: get(sys, COLOR_R, i), g: get(sys, COLOR_G, i), b: get(sys, COLOR_B, i), a: get(sys, COLOR_A, i) },
			get(sys, SIZE_X, i), get(sys, LIFETIME, i), sys.seeds[i]);
	} else {
		sys.trails.clearSlot(i);
	}
}
