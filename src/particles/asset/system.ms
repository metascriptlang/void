import { Vec4f } from "../../shader/std";
import { MainModule } from "./main";
import { EmissionModule } from "./emission";
import { ShapeModule, SpreadModule } from "./shape";
import {
	AccelerationModule, ForceOverLifetimeModule, InheritVelocityModule,
	LifetimeByEmitterSpeedModule, LimitVelocityOverLifetimeModule, VelocityOverLifetimeModule,
} from "./velocity";
import {
	ConformToSdfModule, ConformToSphereModule, ExternalForcesModule, VectorFieldModule,
} from "./fields";
import {
	ColorBySpeedModule, ColorOverLifetimeModule, RotationBySpeedModule, RotationOverLifetimeModule,
	SizeBySpeedModule, SizeOverLifetimeModule,
} from "./appearance";
import { NoiseModule, TurbulenceModule } from "./noise";
import { CollisionModule, TriggerModule } from "./collision";
import { SubEmittersModule } from "./subEmitters";
import { TextureSheetAnimationModule } from "./textureSheet";
import { LightsModule } from "./lights";
import { TrailModule } from "./trails";
import { CustomDataModule } from "./customData";
import { RendererModule } from "./renderer";

// Niagara's Sim Target per emitter (ENiagaraSimTarget); Auto lets simTarget.ms pick.
export enum SimTarget {
	Auto,
	Cpu,
	Gpu,
}

// One use of an app's own module (particleModule.ms), its values read by the module as `a` to `d`.
export struct ModuleUse {
	module: int32;
	values: Vec4f[4];
}

export struct ParticleSystemAsset {
	simTarget: SimTarget;
	main: MainModule;
	emission: EmissionModule;
	shape: ShapeModule;
	velocityOverLifetime: VelocityOverLifetimeModule;
	limitVelocityOverLifetime: LimitVelocityOverLifetimeModule;
	inheritVelocity: InheritVelocityModule;
	lifetimeByEmitterSpeed: LifetimeByEmitterSpeedModule;
	forceOverLifetime: ForceOverLifetimeModule;
	externalForces: ExternalForcesModule;
	vectorField: VectorFieldModule;
	conformToSphere: ConformToSphereModule;
	conformToSdf: ConformToSdfModule;
	colorOverLifetime: ColorOverLifetimeModule;
	colorBySpeed: ColorBySpeedModule;
	sizeOverLifetime: SizeOverLifetimeModule;
	sizeBySpeed: SizeBySpeedModule;
	rotationOverLifetime: RotationOverLifetimeModule;
	rotationBySpeed: RotationBySpeedModule;
	noise: NoiseModule;
	turbulence: TurbulenceModule;
	accelerations: AccelerationModule;
	spread: SpreadModule;
	collision: CollisionModule;
	trigger: TriggerModule;
	subEmitters: SubEmittersModule;
	textureSheetAnimation: TextureSheetAnimationModule;
	lights: LightsModule;
	trails: TrailModule;
	customData: CustomDataModule;
	// Run in this order, after every module above.
	modules: Vec<ModuleUse>;
	renderer: RendererModule;
	// Godot's PARTICLE_FLAG_DISABLE_Z: the integrator keeps z at zero, for void2d.
	space2D: boolean;
}

// A new ParticleSystem component as Unity creates it.
export function defaults(this typeof ParticleSystemAsset): ParticleSystemAsset {
	return {
		simTarget: SimTarget.Auto,
		main: MainModule.defaults(),
		emission: EmissionModule.defaults(),
		shape: ShapeModule.defaults(),
		velocityOverLifetime: VelocityOverLifetimeModule.defaults(),
		limitVelocityOverLifetime: LimitVelocityOverLifetimeModule.defaults(),
		inheritVelocity: InheritVelocityModule.defaults(),
		lifetimeByEmitterSpeed: LifetimeByEmitterSpeedModule.defaults(),
		forceOverLifetime: ForceOverLifetimeModule.defaults(),
		externalForces: ExternalForcesModule.defaults(),
		vectorField: VectorFieldModule.defaults(),
		conformToSphere: ConformToSphereModule.defaults(),
		conformToSdf: ConformToSdfModule.defaults(),
		colorOverLifetime: ColorOverLifetimeModule.defaults(),
		colorBySpeed: ColorBySpeedModule.defaults(),
		sizeOverLifetime: SizeOverLifetimeModule.defaults(),
		sizeBySpeed: SizeBySpeedModule.defaults(),
		rotationOverLifetime: RotationOverLifetimeModule.defaults(),
		rotationBySpeed: RotationBySpeedModule.defaults(),
		noise: NoiseModule.defaults(),
		turbulence: TurbulenceModule.defaults(),
		accelerations: AccelerationModule.defaults(),
		spread: SpreadModule.defaults(),
		collision: CollisionModule.defaults(),
		trigger: TriggerModule.defaults(),
		subEmitters: SubEmittersModule.defaults(),
		textureSheetAnimation: TextureSheetAnimationModule.defaults(),
		lights: LightsModule.defaults(),
		trails: TrailModule.defaults(),
		customData: CustomDataModule.defaults(),
		modules: [],
		renderer: RendererModule.defaults(),
		space2D: false,
	};
}

// A root system and the systems its sub-emitters name, by index; the root is index 0.
export struct ParticleEffect {
	systems: Vec<ParticleSystemAsset>;
}
