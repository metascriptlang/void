export enum PrefabErrorKind {
	Syntax,
	UnsupportedVersion,
	MissingField,
	BadNumber,
	BadEnum,
	BadReference,
	// A value the asset cannot hold.
	Unsupported,
	// A sub-emitter that is not after its parent in hierarchy order.
	SubEmitterOrder,
	NoParticleSystem,
}

// `path` is the first failing field, such as
// `ParticleSystem[1].InitialModule.startLifetime.minMaxState`.
export struct PrefabError {
	kind: PrefabErrorKind;
	path: string;
	detail: string;
}
