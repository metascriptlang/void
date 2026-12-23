import { Vec3, vec3 } from "../../math/math3d";
import { constantColor, MinMaxCurve, MinMaxGradient, WHITE } from "../curve";
import { one } from "./values";

export enum TrailMode {
	PerParticle,
	Ribbon,
}

export enum TrailTextureMode {
	Stretch,
	Tile,
	DistributePerSegment,
	RepeatPerSegment,
	Static,
}

export struct TrailModule {
	enabled: boolean;
	mode: TrailMode;
	ratio: float32;
	lifetime: MinMaxCurve;
	minVertexDistance: float32;
	textureMode: TrailTextureMode;
	textureScale: Vec3;
	worldSpace: boolean;
	dieWithParticles: boolean;
	sizeAffectsWidth: boolean;
	sizeAffectsLifetime: boolean;
	inheritParticleColor: boolean;
	colorOverLifetime: MinMaxGradient;
	widthOverTrail: MinMaxCurve;
	colorOverTrail: MinMaxGradient;
	ribbonCount: int32;
	splitSubEmitterRibbons: boolean;
	attachRibbonsToTransform: boolean;
}

export function defaults(this typeof TrailModule): TrailModule {
	return {
		enabled: false, mode: TrailMode.PerParticle, ratio: 1.0, lifetime: one(),
		minVertexDistance: 0.2, textureMode: TrailTextureMode.Stretch,
		textureScale: vec3(1.0, 1.0, 0.0), worldSpace: false, dieWithParticles: true,
		sizeAffectsWidth: true, sizeAffectsLifetime: false, inheritParticleColor: true,
		colorOverLifetime: constantColor(WHITE), widthOverTrail: one(),
		colorOverTrail: constantColor(WHITE), ribbonCount: 1, splitSubEmitterRibbons: false,
		attachRibbonsToTransform: false,
	};
}
