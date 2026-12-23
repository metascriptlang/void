import { Vec3, vec3 } from "../../math/math3d";
import { constantCurve, curveOf, key, linearCurve, MinMaxCurve } from "../curve";
import { one, zero } from "./values";

export enum NoiseQuality {
	Low,
	Medium,
	High,
}

export struct NoiseModule {
	enabled: boolean;
	separateAxes: boolean;
	strengthX: MinMaxCurve;
	strengthY: MinMaxCurve;
	strengthZ: MinMaxCurve;
	frequency: float32;
	scrollSpeed: MinMaxCurve;
	damping: boolean;
	octaveCount: int32;
	octaveMultiplier: float32;
	octaveScale: float32;
	quality: NoiseQuality;
	remapEnabled: boolean;
	remapX: MinMaxCurve;
	remapY: MinMaxCurve;
	remapZ: MinMaxCurve;
	positionAmount: MinMaxCurve;
	rotationAmount: MinMaxCurve;
	sizeAmount: MinMaxCurve;
}

export function defaults(this typeof NoiseModule): NoiseModule {
	return {
		enabled: false, separateAxes: false, strengthX: one(), strengthY: one(), strengthZ: one(),
		frequency: 0.5, scrollSpeed: zero(), damping: true, octaveCount: 1,
		octaveMultiplier: 0.5, octaveScale: 2.0, quality: NoiseQuality.High,
		remapEnabled: false, remapX: curveOf(1.0, linearCurve([key(0.0, -1.0), key(1.0, 1.0)])),
		remapY: curveOf(1.0, linearCurve([key(0.0, -1.0), key(1.0, 1.0)])),
		remapZ: curveOf(1.0, linearCurve([key(0.0, -1.0), key(1.0, 1.0)])),
		positionAmount: one(), rotationAmount: zero(), sizeAmount: zero(),
	};
}

// Godot ParticleProcessMaterial's turbulence (particle_process_material.cpp:1039-1062 at
// f62fdbde): every step it turns the velocity toward a curl-noise field, keeping its speed. Its
// properties keep Godot's names and units: `noiseScale` is the 0 to 10 property the author sets,
// `influence` the per-particle min/max pair times influence_over_life on the particle's time of
// life (one curve shape under both bounds). A `noiseStrength` of 0 is refused: Godot normalizes a
// zero direction there.
export struct TurbulenceModule {
	enabled: boolean;
	noiseStrength: float32;
	noiseScale: float32;
	noiseSpeed: Vec3;
	noiseSpeedRandom: float32;
	influence: MinMaxCurve;
}

export function defaults(this typeof TurbulenceModule): TurbulenceModule {
	return {
		enabled: false, noiseStrength: 1.0, noiseScale: 9.0, noiseSpeed: vec3(0.0, 0.0, 0.0),
		noiseSpeedRandom: 0.2, influence: constantCurve(0.1),
	};
}
