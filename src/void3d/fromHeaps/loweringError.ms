import { ParticleValue, ValueKind } from "./state";

export enum HeapsLoweringError {
	NoCapacity,
	NonPositiveLife,
	NoFrames,
	GlobalSpeedNotConstant,
	NegativeGlobalSpeed,
	GlobalSizeNotConstant,
	ShapeValueNotConstant,
	NegativeShapeValue,
	ConeAngleOutOfRange,
	RingNotFlat,
	RingAxisNotAligned,
	RingInnerAboveOuter,
	BurstOutsideCycle,
	TooManyColorKeys,
	ColorKeysUnordered,
	RandomLightOrAlpha,
	SizeRatioNotRepresentable,
	SpeedAndInitialSpeedBothVary,
	RotationNotRepresentable,
}

export function constantOf(
	v: ParticleValue, error: HeapsLoweringError,
): Result<float32, HeapsLoweringError> {
	return match (v.kind) {
		ValueKind.Const => Result.ok(v.value),
		_ => Result.err(error),
	};
}
