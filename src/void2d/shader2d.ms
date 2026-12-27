// void2d's programs written as MetaScript shader functions. tools/irPrograms.ms prints them into
// shader2dModules.ms; src/test/shader2dCheck.ms runs them on the CPU.
//
// sprite, spriteMulti, batch and ui each have a plain twin without the rounded clip, for a draw
// whose clip radii are all zero: no clipRound or clipCorners varyings and no roundClipCoverage. A
// twin's vertex stage is its program's own with those two outputs dropped, its fragment stage its
// program's with them zero.

export {
	BlurAttributes,
	BlurVaryings,
	BlurInput,
	BlurParams,
	BlurBindings,
	blurVs,
	blurFs,
} from "./shader2d/blur";
export { PixelColor } from "./shader2d/pixelColor";
export {
	roundedRectDistance,
	selectionDistance,
	cornerRadius,
	coverageFromDistance,
	ellipseDistance,
} from "./shader2d/shapes";
export { clipEdgeDistance, roundClipPoint, roundClipCoverage } from "./shader2d/clip";
export {
	srgbToLinear,
	linearToSrgb,
	linearToOklab,
	oklabToLinear,
	mixColorSpace,
	bayer4,
	ditherColor,
	overCoverage,
} from "./shader2d/colour";
export { PATTERN_TIE_BIAS, floorMod } from "./shader2d/pattern";
export {
	SDF_EDGE,
	SDF_RADIUS,
	applyContrastAndGamma,
	sdfCoverage,
	sdfTexelsPerPixel,
} from "./shader2d/text";
export {
	SpriteParams,
	SpriteVertexBindings,
	SpriteAttributes,
	SpriteVaryings,
	SpriteInput,
	SpriteBindings,
	spriteVs,
	spriteFs,
	SpritePlainVaryings,
	SpritePlainInput,
	spritePlainVs,
	spritePlainFs,
} from "./shader2d/sprite";
export {
	SPRITE_MULTI_SLOTS,
	SPRITE_CORNERS,
	SpriteMultiAttributes,
	SpriteMultiVaryings,
	SpriteMultiInput,
	SpriteMultiBindings,
	spriteMultiVs,
	spriteMultiFs,
	SpriteMultiPlainVaryings,
	SpriteMultiPlainInput,
	spriteMultiPlainVs,
	spriteMultiPlainFs,
} from "./shader2d/spriteMulti";
export {
	BatchParams,
	BatchVertexBindings,
	BatchAttributes,
	BatchVaryings,
	vs,
} from "./shader2d/batchVertex";
export {
	BatchInput,
	BatchEffect,
	BatchBindings,
	gradientRampAt,
	focalRadialT,
	batchColor,
} from "./shader2d/batchColor";
export { fs, BatchPlainVaryings, BatchPlainInput, plainVs, plainFs } from "./shader2d/batch";
export {
	BatchProjectiveVaryings,
	BatchProjectiveInput,
	projectiveVs,
	projectiveFs,
} from "./shader2d/projective";
export { cornerDashVelocity, dashAlpha, dashedBorderAlpha } from "./shader2d/dashes";
export {
	erfApprox,
	gaussianPdf,
	scanlineHalf,
	blurredCoverage,
	shadowCoverage,
	cardBlur,
	cardBlurShare,
	cardBlurCoverage,
} from "./shader2d/shadow";
export { underlineDistance, dotDistance, dashDistance } from "./shader2d/underline";
export { UiParams, UiVertexBindings, UiAttributes, UiVaryings, uiVs } from "./shader2d/uiVertex";
export { UiInput, UiEffect, UiBindings, uiColor } from "./shader2d/uiColor";
export { uiFs, UiPlainVaryings, UiPlainInput, uiPlainVs, uiPlainFs } from "./shader2d/ui";
export {
	BoxInsideVaryings, BoxInsideInput, boxInsideVs, boxInsideFs,
} from "./shader2d/boxInside";
