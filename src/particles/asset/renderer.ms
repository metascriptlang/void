import { Vec3, vec3 } from "../../math/math3d";

export enum RenderMode {
	Billboard,
	Stretch,
	HorizontalBillboard,
	VerticalBillboard,
	Mesh,
	None,
}

export enum RenderAlignment {
	View,
	World,
	Local,
	Facing,
	Velocity,
}

export enum ParticleSortMode {
	None,
	Distance,
	OldestInFront,
	YoungestInFront,
	Depth,
	DistanceReverse,
	DepthReverse,
}

export const MAX_MESHES: int32 = 4;

// How a Mesh-mode particle picks one of the renderer's meshes: any with equal odds, or by weight.
export enum MeshDistribution {
	UniformRandom,
	NonUniformRandom,
}

export struct RendererModule {
	renderMode: RenderMode;
	alignment: RenderAlignment;
	sortMode: ParticleSortMode;
	sortingFudge: float32;
	sortingOrder: int32;
	minParticleSize: float32;
	maxParticleSize: float32;
	lengthScale: float32;
	velocityScale: float32;
	cameraVelocityScale: float32;
	normalDirection: float32;
	pivot: Vec3;
	flip: Vec3;
	allowRoll: boolean;
	freeformStretching: boolean;
	rotateWithStretchDirection: boolean;
	softParticlesNear: float32;
	softParticlesFar: float32;
	cameraFadeNear: float32;
	cameraFadeFar: float32;
	meshCount: int32;
	meshWeights: float32[4];
	meshDistribution: MeshDistribution;
}

export function defaults(this typeof RendererModule): RendererModule {
	return {
		renderMode: RenderMode.Billboard, alignment: RenderAlignment.View,
		sortMode: ParticleSortMode.None, sortingFudge: 0.0, sortingOrder: 0,
		minParticleSize: 0.0, maxParticleSize: 0.5, lengthScale: 2.0, velocityScale: 0.0,
		cameraVelocityScale: 0.0, normalDirection: 1.0, pivot: vec3(0.0, 0.0, 0.0),
		flip: vec3(0.0, 0.0, 0.0), allowRoll: true, freeformStretching: false,
		rotateWithStretchDirection: true, softParticlesNear: 0.0, softParticlesFar: 1.0,
		cameraFadeNear: 1.0, cameraFadeFar: 2.0,
		meshCount: 1, meshWeights: [1.0, 0.0, 0.0, 0.0],
		meshDistribution: MeshDistribution.UniformRandom,
	};
}
