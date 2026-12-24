import { identity } from "../math/math3d";
import { ParticleSystemAsset } from "../particles/asset";
import { ParticleSystem, playSystem, updateSystem } from "../particles/system";

export function started(asset: ParticleSystemAsset, step: float64): ParticleSystem {
	const made = ParticleSystem.create(asset, 7);
	if (!made.ok) { unreachable; }
	let sys = made.value;
	sys.clock.fixedStep = step;
	sys.clock.maxFrameTime = 1.0;
	playSystem(sys, identity());
	return sys;
}

export function run(ref sys: ParticleSystem, frame: float64, frames: int32): void {
	for (let k = 0; k < frames; k++) {
		const done = updateSystem(sys, frame, identity());
		if (!done.ok) { unreachable; }
	}
}
