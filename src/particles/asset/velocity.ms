import { MinMaxCurve } from "../curve";
import { one, Range, unitRange, zero } from "./values";
import { SimulationSpace } from "./main";

export struct VelocityOverLifetimeModule {
	enabled: boolean;
	x: MinMaxCurve;
	y: MinMaxCurve;
	z: MinMaxCurve;
	space: SimulationSpace;
	orbitalX: MinMaxCurve;
	orbitalY: MinMaxCurve;
	orbitalZ: MinMaxCurve;
	orbitalOffsetX: MinMaxCurve;
	orbitalOffsetY: MinMaxCurve;
	orbitalOffsetZ: MinMaxCurve;
	radial: MinMaxCurve;
	speedModifier: MinMaxCurve;
}

export function defaults(this typeof VelocityOverLifetimeModule): VelocityOverLifetimeModule {
	return {
		enabled: false, x: zero(), y: zero(), z: zero(), space: SimulationSpace.Local,
		orbitalX: zero(), orbitalY: zero(), orbitalZ: zero(),
		orbitalOffsetX: zero(), orbitalOffsetY: zero(), orbitalOffsetZ: zero(),
		radial: zero(), speedModifier: one(),
	};
}

export struct LimitVelocityOverLifetimeModule {
	enabled: boolean;
	separateAxes: boolean;
	limit: MinMaxCurve;
	limitX: MinMaxCurve;
	limitY: MinMaxCurve;
	limitZ: MinMaxCurve;
	space: SimulationSpace;
	dampen: float32;
	drag: MinMaxCurve;
	multiplyDragByParticleSize: boolean;
	multiplyDragByParticleVelocity: boolean;
}

export function defaults(
	this typeof LimitVelocityOverLifetimeModule,
): LimitVelocityOverLifetimeModule {
	return {
		enabled: false, separateAxes: false, limit: one(), limitX: one(), limitY: one(),
		limitZ: one(), space: SimulationSpace.Local, dampen: 0.0, drag: zero(),
		multiplyDragByParticleSize: true, multiplyDragByParticleVelocity: true,
	};
}

export enum InheritVelocityMode {
	Initial,
	Current,
}

export struct InheritVelocityModule {
	enabled: boolean;
	mode: InheritVelocityMode;
	curve: MinMaxCurve;
}

export function defaults(this typeof InheritVelocityModule): InheritVelocityModule {
	return { enabled: false, mode: InheritVelocityMode.Initial, curve: zero() };
}

export struct LifetimeByEmitterSpeedModule {
	enabled: boolean;
	curve: MinMaxCurve;
	range: Range;
}

export function defaults(this typeof LifetimeByEmitterSpeedModule): LifetimeByEmitterSpeedModule {
	return { enabled: false, curve: one(), range: unitRange() };
}

export struct ForceOverLifetimeModule {
	enabled: boolean;
	x: MinMaxCurve;
	y: MinMaxCurve;
	z: MinMaxCurve;
	space: SimulationSpace;
	randomized: boolean;
}

export function defaults(this typeof ForceOverLifetimeModule): ForceOverLifetimeModule {
	return {
		enabled: false, x: zero(), y: zero(), z: zero(), space: SimulationSpace.Local,
		randomized: false,
	};
}

// Godot ParticleProcessMaterial's accelerations (particle_process_material.cpp:965-989 at
// f62fdbde): along the velocity, away from the emitter's origin, and around it across gravity, each
// a per-particle min/max pair times its curve over the particle's life, in units per second
// squared. They join gravity in one force before damping and turbulence.
export struct AccelerationModule {
	enabled: boolean;
	linear: MinMaxCurve;
	radial: MinMaxCurve;
	tangential: MinMaxCurve;
}

export function defaults(this typeof AccelerationModule): AccelerationModule {
	return { enabled: false, linear: zero(), radial: zero(), tangential: zero() };
}
