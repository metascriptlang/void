// A decal's block (decalParams in shader3d.ms): the tint (gamma-encoded rgba), then
// DecalOverlay's fadeStart, fadeEnd, fadePower and emissive, then its CENTERED, GAMMA_CORRECT
// and AUTO_ALPHA constants as 1 or 0 (h3d/shader/pbr/VolumeDecal.hx:68-128), then 1 where the
// decal draws before the tone map and goes through it as the lit colour does (the GammaCorrect
// shader PbrMaterial adds to a BeforeTonemappingDecal, PbrMaterial.hx:245-256), then
// BaseDecal's normalFadeStart and normalFadeEnd and its USE_NORMAL_FADE as 1 or 0.
export const DECAL_UNIFORM_LENGTH: int32 = 16;
export const DECAL_COLOR: int32 = 0;
export const DECAL_FADE_START: int32 = 4;
export const DECAL_FADE_END: int32 = 5;
export const DECAL_FADE_POWER: int32 = 6;
export const DECAL_EMISSIVE: int32 = 7;
export const DECAL_CENTERED: int32 = 8;
export const DECAL_GAMMA_CORRECT: int32 = 9;
export const DECAL_AUTO_ALPHA: int32 = 10;
export const DECAL_TONE_MAPPED: int32 = 11;
export const DECAL_NORMAL_FADE_START: int32 = 12;
export const DECAL_NORMAL_FADE_END: int32 = 13;
export const DECAL_NORMAL_FADE: int32 = 14;
// The line program's block (shader3d.ms LineParams), read by its vertex stage: LineShader's
// width and lengthScale and the target's pixelSize, then the camera's zNear and zFar, then the
// material colour.
export const LINE_UNIFORM_LENGTH: int32 = 12;
export const LINE_WIDTH: int32 = 0;
export const LINE_LENGTH_SCALE: int32 = 1;
export const LINE_PIXEL_SIZE: int32 = 2;
export const LINE_NEAR: int32 = 4;
export const LINE_FAR: int32 = 5;
export const LINE_COLOR: int32 = 8;
// The SAO program's block (post3d.ms SaoParams) at the screen slot, then its views: the depth and
// the normal target read through the point sampler, the noise through its own.
export const SAO_UNIFORM_SLOT: int32 = 0;
export const SAO_UNIFORM_LENGTH: int32 = 40;
export const SAO_INVERSE_VIEW_PROJ: int32 = 0;
export const SAO_VIEW_DEPTH: int32 = 16;
export const SAO_RADIUS: int32 = 20;
export const SAO_TAPS: int32 = 24;
export const SAO_NOISE: int32 = 28;
export const SAO_EYE: int32 = 32;
export const SAO_FADE: int32 = 36;
export const SAO_DEPTH_VIEW_SLOT: int32 = 0;
export const SAO_NORMAL_VIEW_SLOT: int32 = 1;
export const SAO_NOISE_VIEW_SLOT: int32 = 2;
export const SAO_POINT_SAMPLER_SLOT: int32 = 0;
export const SAO_NOISE_SAMPLER_SLOT: int32 = 1;

// Read by the outline's vertex stage: size in world units along the normal, distance as a
// fraction of clip w toward the camera, colour gamma-encoded rgba.
export const OUTLINE_UNIFORM_LENGTH: int32 = 8;
export const OUTLINE_SIZE: int32 = 0;
export const OUTLINE_DISTANCE: int32 = 1;
export const OUTLINE_COLOR: int32 = 4;
