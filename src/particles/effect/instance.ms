import { SimTarget, SubEmitter } from "../asset";
import { ParticleSystem, ParticleSystemError, StepClock } from "../system";

export enum EffectErrorKind {
	// A system failed to build; `cause` says why.
	System,
	// A sub-emitter names no system after its parent: children step after their parents.
	ChildOrder,
	// Parent and child simulate in different spaces.
	SpaceMismatch,
	// An event child emits over time or distance, or has a burst after time 0; only a Birth child's
	// rate has a meaning (per parent particle).
	ChildEmission,
	TooManyBirthLinks,
	// A system is the child of a Manual sub-emitter but triggerSubEmitter names another entry.
	NotASubEmitter,
	// triggerSubEmitter names a slot past the parent's live particles.
	NoParticle,
}

export struct EffectError {
	kind: EffectErrorKind;
	system: int32;
	cause: ParticleSystemError;
}

export function effectError(kind: EffectErrorKind, system: int32): EffectError {
	return { kind: kind, system: system, cause: ParticleSystemError.EmptyRange };
}

// One sub-emitter entry of a parent system.
export struct EffectLink {
	parent: int32;
	entry: SubEmitter;
	// The parent's Birth link this entry owns, else -1.
	birth: int32;
}

export struct EffectInstance {
	systems: Vec<ParticleSystem>;
	clock: StepClock;
	links: Vec<EffectLink>;
	// Per system: whether it plays on its own, and the first event not yet handed to children.
	roots: Vec<boolean>;
	cursors: Vec<int32>;
	// The target every system runs on: events pass between systems of one target only.
	simTarget: SimTarget;
	// Its links' kernels while the GPU target plays it (openEffectLinks), else -1.
	gpuLinks: int32;
	// On the GPU target: seconds since the last root stopped, and how long its children can outlive
	// it.
	quiet: float64;
	outlives: float64;
}
