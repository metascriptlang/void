import { MATERIAL_UNIFORM_LENGTH, UNLIT_MATERIAL_UNIFORM_LENGTH } from "../materialBlock";
import { Program } from "../program";
import { ProgramKey, moves } from "../gpu3d";

// A material's cube (Heaps' CubeMap `texture`), a raw view and sampler of the material, past the
// slots the scene binds.
export const REFLECTION_VIEW_SLOT: int32 = 15;
export const REFLECTION_SAMPLER_SLOT: int32 = 8;
export const SPECULAR_VIEW_SLOT: int32 = REFLECTION_VIEW_SLOT;
export const SPECULAR_SAMPLER_SLOT: int32 = REFLECTION_SAMPLER_SLOT;

// A moving key's block (movingMaterialParams / movingUnlitMaterialParams in shader3d.ms):
// its program's block, then eleven vec4 at movingBase(key) plus these offsets, whichever of the
// features the key reads. UV transform: Bevy's Affine2, the 2x2 matrix by columns, then
// the translation and Heaps' UVScroll speed in UV units per second of the frame's time.
export const MOVING_UV_MATRIX: int32 = 0;
export const MOVING_UV_OFFSET: int32 = 4;
export const MOVING_UV_SCROLL: int32 = 6;
// The back face's own UV transform, unscrolled: matrix by columns, then translation.
export const MOVING_BACK_UV_MATRIX: int32 = 8;
export const MOVING_BACK_UV_OFFSET: int32 = 12;
// Dissolve: the threshold (0 dissolves nothing, past 1 everything) and the edge band's width in
// noise units, then the edge colour (gamma-encoded rgb; its alpha mixes it over the shaded colour).
export const MOVING_DISSOLVE_THRESHOLD: int32 = 16;
export const MOVING_DISSOLVE_EDGE_WIDTH: int32 = 17;
export const MOVING_DISSOLVE_EDGE_COLOR: int32 = 20;
// A UV-transform key's flipbook, Heaps' AnimatedTexture over the moved UV: the grid's columns and
// rows, the frame count (0 leaves the base texture unanimated) and frames per second, then the
// start time in the frame's seconds, the start frame, 1 to loop (else hold the last frame) and 1
// to mix the next frame in by the fraction elapsed.
export const MOVING_FLIPBOOK_COLUMNS: int32 = 24;
export const MOVING_FLIPBOOK_ROWS: int32 = 25;
export const MOVING_FLIPBOOK_FRAMES: int32 = 26;
export const MOVING_FLIPBOOK_SPEED: int32 = 27;
export const MOVING_FLIPBOOK_START_TIME: int32 = 28;
export const MOVING_FLIPBOOK_START_FRAME: int32 = 29;
export const MOVING_FLIPBOOK_LOOP: int32 = 30;
export const MOVING_FLIPBOOK_BLEND: int32 = 31;
// A UV-transform key's distance fade, Heaps' DistanceFade on the distance to the camera: alpha
// rises from 0 to 1 between the near start and end and falls back to 0 between the far start and
// end. A side whose end is not past its start is unfaded.
export const MOVING_FADE_NEAR_START: int32 = 32;
export const MOVING_FADE_NEAR_END: int32 = 33;
export const MOVING_FADE_FAR_START: int32 = 34;
export const MOVING_FADE_FAR_END: int32 = 35;
// A UV-transform key's colour key, Heaps' ColorKey: a texel within 1e-5 of this rgba (squared)
// is discarded. An alpha of 0 leaves the texture unkeyed.
export const MOVING_COLOR_KEY: int32 = 36;
// A UV-transform key's sine wave, Heaps' SinusDeform: u moves by the amplitude times the sine of
// v times the frequency plus the frame's time times the speed. An amplitude of 0 leaves u alone.
export const MOVING_SINUS_SPEED: int32 = 40;
export const MOVING_SINUS_FREQUENCY: int32 = 41;
export const MOVING_SINUS_AMPLITUDE: int32 = 42;
export const MOVING_LENGTH: int32 = 44;
export const MOVING_MATERIAL_UNIFORM_LENGTH: int32 = MATERIAL_UNIFORM_LENGTH + MOVING_LENGTH;
export const MOVING_UNLIT_MATERIAL_UNIFORM_LENGTH: int32 =
	UNLIT_MATERIAL_UNIFORM_LENGTH + MOVING_LENGTH;
// The back texture shares the base texture's sampler; the noise has a sampler of its own.
export const BACK_VIEW_SLOT: int32 = 1;
export const DISSOLVE_VIEW_SLOT: int32 = 2;
export const DISSOLVE_SAMPLER_SLOT: int32 = 1;
export const EMISSIVE_VIEW_SLOT: int32 = 3;
export const NORMAL_VIEW_SLOT: int32 = 5;
export const METAL_ROUGH_VIEW_SLOT: int32 = 1;
export const OCCLUSION_VIEW_SLOT: int32 = 2;
// An emissive key's block ends in one vec4: the emitted colour, gamma-encoded, and at
// EMISSIVE_STRENGTH the factor it is scaled by in linear light (KHR_materials_emissive_strength).
export const EMISSIVE_COLOR: int32 = 0;
export const EMISSIVE_STRENGTH: int32 = 3;
export const EMISSIVE_LENGTH: int32 = 4;

// A pbr key's block (pbrMaterialParams in shader3d.ms): the lit block, then one vec4 holding
// metalness, roughness and occlusion, all in 0..1, at PBR_VALUES = MATERIAL_UNIFORM_LENGTH for
// every pbr key, then the UV transform laid out as MOVING_UV_*, which every pbr key reads as
// Bevy's StandardMaterial reads its uv_transform, then a parallax key's step count at
// PBR_PARALLAX_STEPS, then the specular response at PBR_SPECULAR. It is part of the key's own block, so
// emissiveBase starts after it: an emitting key adds the emissive vec4 at emissiveBase
// (pbrEmissiveMaterialParams).
// Heaps' defaults (PbrMaterial props): 0, 1 and 1; a block is zero-filled,
// so material.ms pbrDefaults writes them, because roughness 0 has no valid BRDF.
export const PBR_VALUES: int32 = MATERIAL_UNIFORM_LENGTH;
export const PBR_METALNESS: int32 = PBR_VALUES;
export const PBR_ROUGHNESS: int32 = PBR_VALUES + 1;
export const PBR_OCCLUSION: int32 = PBR_VALUES + 2;
export const PBR_OCCLUSION_STRENGTH: int32 = PBR_VALUES + 3;
export const PBR_UV_MATRIX: int32 = PBR_VALUES + 4;
export const PBR_UV_OFFSET: int32 = PBR_VALUES + 8;
export const PBR_UV_SCROLL: int32 = PBR_VALUES + 10;
// PbrMaterial.parallaxSteps (PbrMaterial.hx:84,361): the layers at a grazing view, 0 for Heaps'
// 24, a whole number up to the 255 its editor offers (PbrMaterial.hx:570). Heaps compiles a
// program per count; a block float keeps one per key.
export const PBR_PARALLAX_STEPS: int32 = PBR_VALUES + 12;
// Bevy's StandardMaterial specular_tint (linear rgb) at PBR_SPECULAR and reflectance at
// PBR_REFLECTANCE: a dielectric reflects F0 = 0.16 * (tint * reflectance)^2 head-on
// (pbr_functions.wesl:278-285), so white and 0.5, which pbrBlock writes, are Heaps' 0.04.
export const PBR_SPECULAR: int32 = PBR_VALUES + 16;
export const PBR_REFLECTANCE: int32 = PBR_VALUES + 19;
export const PBR_MATERIAL_UNIFORM_LENGTH: int32 = MATERIAL_UNIFORM_LENGTH + 20;

// Where a moving key's own floats start in its material block.
export function movingBase(key: ProgramKey): int32 {
	if (key.pbr) { return PBR_MATERIAL_UNIFORM_LENGTH; }
	return key.program == Program.UnlitTextured ?
		UNLIT_MATERIAL_UNIFORM_LENGTH : MATERIAL_UNIFORM_LENGTH;
}
export function emissiveBase(key: ProgramKey): int32 {
	return movingBase(key) + (key.moves() ? MOVING_LENGTH : 0);
}

// A colour-transform key's floats at colorTransformBase(key) plus these: Heaps' ColorMatrix
// (ColorMatrix.hx:8-14) as Mat4.writeTo writes its rows, then ColorAdd's rgb (ColorAdd.hx:8-12).
export const COLOR_TRANSFORM_MATRIX: int32 = 0;
export const COLOR_TRANSFORM_ADD: int32 = 16;
export const COLOR_TRANSFORM_LENGTH: int32 = 20;

export function colorTransformBase(key: ProgramKey): int32 {
	return emissiveBase(key) + (key.emissive ? EMISSIVE_LENGTH : 0);
}

// A mip-bias key's one vec4 at lodBiasBase(key): the bias in levels in x, 0 sampling as
// `textureSample` does and +2 reading two levels coarser. A key with the bias has none of the
// features that append before it, so it follows the plain block.
export const LOD_BIAS_VALUE: int32 = 0;
export const LOD_BIAS_LENGTH: int32 = 4;

export function lodBiasBase(key: ProgramKey): int32 {
	return colorTransformBase(key) + (key.colorTransform ? COLOR_TRANSFORM_LENGTH : 0);
}

// A forward-specular key's one vec4 after its plain block: the specular colour times the amount
// in rgb, the power in w (Heaps' BaseMesh specColor and specPower).
export const FORWARD_SPECULAR_COLOR: int32 = 0;
export const FORWARD_SPECULAR_POWER: int32 = 3;
export const FORWARD_SPECULAR_LENGTH: int32 = 4;

export function forwardSpecularBase(key: ProgramKey): int32 {
	return lodBiasBase(key) + (key.lodBias ? LOD_BIAS_LENGTH : 0);
}
