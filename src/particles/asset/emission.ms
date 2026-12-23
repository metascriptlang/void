import { constantCurve, MinMaxCurve } from "../curve";
import { zero } from "./values";

export struct Burst {
	time: float32;
	count: MinMaxCurve;
	cycleCount: int32;
	repeatInterval: float32;
	probability: float32;
}

export struct EmissionModule {
	enabled: boolean;
	rateOverTime: MinMaxCurve;
	rateOverDistance: MinMaxCurve;
	bursts: Vec<Burst>;
	// Godot's GPUParticles `randomness` (particles.glsl:389-399 at f62fdbde), 0 to 1: each rate
	// spawn moves later by a random share of this fraction of the spacing between spawns.
	phaseRandomness: float32;
}

export function defaults(this typeof EmissionModule): EmissionModule {
	return {
		enabled: true, rateOverTime: constantCurve(10.0), rateOverDistance: zero(), bursts: [],
		phaseRandomness: 0.0,
	};
}
