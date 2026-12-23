export enum SubEmitterType {
	Birth,
	Collision,
	Death,
	Trigger,
	Manual,
}

export enum SubEmitterProperty {
	InheritColor,
	InheritSize,
	InheritRotation,
	InheritLifetime,
	InheritDuration,
}

// `system` is the child's index in its ParticleEffect.
export struct SubEmitter {
	system: int32;
	subEmitterType: SubEmitterType;
	properties: BitSet<SubEmitterProperty>;
	emitProbability: float32;
}

export struct SubEmittersModule {
	enabled: boolean;
	subEmitters: Vec<SubEmitter>;
}

export function defaults(this typeof SubEmittersModule): SubEmittersModule {
	return { enabled: false, subEmitters: [] };
}
