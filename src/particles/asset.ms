// The authored particle system: Unity's ParticleSystem modules with Unity's field names, enums,
// units and defaults (docs/PARTICLES.md; field tables in PARTICLES-AUTHORING.md §1). A default
// marked (mem) in that report is from Unity's manual, not its source, until a Unity capture pins
// it.

export { Range } from "./asset/values";
export {
	SimulationSpace, GravitySource, ScalingMode, EmitterVelocityMode, StopAction, CullingMode,
	RingBufferMode, MainModule,
} from "./asset/main";
export { Burst, EmissionModule } from "./asset/emission";
export {
	ShapeType, MeshShapeType, ShapeMultiModeValue, ConeEmitFrom, ShapeModule, SpreadModule,
} from "./asset/shape";
export {
	VelocityOverLifetimeModule, LimitVelocityOverLifetimeModule, InheritVelocityMode,
	InheritVelocityModule, LifetimeByEmitterSpeedModule, ForceOverLifetimeModule,
	AccelerationModule,
} from "./asset/velocity";
export {
	ForceFieldShape, ForceField, ExternalForcesModule, ParticleVolume, noVolume, VectorFieldModule,
	ConformToSphereModule, ConformToSdfModule,
} from "./asset/fields";
export {
	ColorOverLifetimeModule, ColorBySpeedModule, SizeOverLifetimeModule, SizeBySpeedModule,
	RotationOverLifetimeModule, RotationBySpeedModule,
} from "./asset/appearance";
export { NoiseQuality, NoiseModule, TurbulenceModule } from "./asset/noise";
export {
	CollisionType, CollisionMode, CollisionPlane, ColliderShape, ParticleCollider, SdfCollision,
	CollisionModule, TriggerAction, TriggerModule,
} from "./asset/collision";
export {
	SubEmitterType, SubEmitterProperty, SubEmitter, SubEmittersModule,
} from "./asset/subEmitters";
export {
	TextureSheetMode, TextureSheetAnimationType, TextureSheetRowMode, TextureSheetTimeMode,
	TextureSheetAnimationModule,
} from "./asset/textureSheet";
export { LightsModule } from "./asset/lights";
export { TrailMode, TrailTextureMode, TrailModule } from "./asset/trails";
export { CustomDataMode, CustomDataStream, CustomDataModule } from "./asset/customData";
export {
	RenderMode, RenderAlignment, ParticleSortMode, MAX_MESHES, MeshDistribution, RendererModule,
} from "./asset/renderer";
export {
	SimTarget, ModuleUse, ParticleSystemAsset, ParticleEffect, defaults,
} from "./asset/system";
