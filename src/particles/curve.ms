// Unity's animatable particle values (docs/PARTICLES.md, AUTHORING §2): AnimationCurve,
// MinMaxCurve, Gradient and MinMaxGradient, as authored, plus the compiled forms the simulation
// evaluates. Authored values keep Unity's serialized shape so an importer is a rename.

export {
	WeightedMode, CurveKey, AnimationCurve, CurveMode, MinMaxCurve, CurveError, key, linearCurve,
	constantCurve, twoConstants, curveOf, twoCurves,
} from "./curve/authored";
export {
	GradientMode, ParticleColorSpace, ParticleColor, ColorKey, AlphaKey, Gradient, GradientKind,
	MinMaxGradient, MAX_GRADIENT_KEYS, WHITE, rgbaColor, solidGradient, constantColor, gradientOf,
	validate, evaluate, times,
} from "./curve/gradient";
export {
	CurveSegment, CompiledCurve, CompiledMinMaxCurve, compile, evaluate, maxValue,
	isConstantOverTime,
} from "./curve/compiled";
export { BATCH, evaluateBatch, ColorBatch } from "./curve/batch";
export { pcgHash, mix, unitDraw } from "./curve/draws";
