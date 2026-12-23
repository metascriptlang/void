import { MinMaxCurve, ParticleColor, WHITE } from "../curve";
import { one } from "./values";

export struct LightsModule {
	enabled: boolean;
	ratio: float32;
	useRandomDistribution: boolean;
	useParticleColor: boolean;
	sizeAffectsRange: boolean;
	alphaAffectsIntensity: boolean;
	range: MinMaxCurve;
	rangeMultiplier: float32;
	intensity: MinMaxCurve;
	intensityMultiplier: float32;
	color: ParticleColor;
	maxLights: int32;
}

export function defaults(this typeof LightsModule): LightsModule {
	return {
		enabled: false, ratio: 0.0, useRandomDistribution: true, useParticleColor: true,
		sizeAffectsRange: true, alphaAffectsIntensity: true, range: one(), rangeMultiplier: 1.0,
		intensity: one(), intensityMultiplier: 1.0, color: WHITE, maxLights: 20,
	};
}
