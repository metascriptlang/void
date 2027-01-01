import { Program } from "../program";
import { Feature, hasDevice, hasFeature, vertexStorageBuffers } from "../../gpu/feature";
import { Preset, ProgramKey, withPreset } from "../gpu3d";
import { declares, linksWhileRunning } from "./programs";

// The key of a skinned `key` whose joints sit in the one joint buffer, when the build declares it.
export function jointsStoredOf(this key: ProgramKey): ProgramKey | null {
	if (!key.skinned || key.jointStorage) { return null; }
	const stored: ProgramKey = { ...key, jointStorage: true };
	return declares(stored) ? stored : null;
}

// `key` as a frame draws it whose lights name a spot map, cube map or cookie only when
// `recordMaps`, and hold a spot, capsule or rectangle only when `shapedLights`.
export function forFrameLights(
	key: ProgramKey, recordMaps: boolean, shapedLights: boolean,
): ProgramKey {
	const lit: boolean = key.program == Program.Lit || key.program == Program.LitTextured;
	if (!lit || key.preset != Preset.Core || !linksWhileRunning()) { return key; }
	return { ...key, noRecordMaps: !recordMaps, pointLightsOnly: !shapedLights };
}

export enum ProgramError {
	NotDrawn,
	BlockShort,
	// The material's appMaterial family names no program for the row it would be drawn with.
	AppMaterialRow,
}

export function residentOf(this key: ProgramKey): ProgramKey | null {
	if (key.program != Program.Lit || key.skinned) { return null; }
	const resident: ProgramKey = { ...key, program: Program.LitResident };
	return declares(resident) ? resident : null;
}

// Drawn only by drawScreen, through its own material, over a whole target.
export function isScreenProgram(program: Program): boolean {
	return match (program) {
		Program.Lit | Program.Particle | Program.Billboard | Program.ParticleVisual => false,
		Program.LitTextured | Program.UnlitTextured | Program.Decal | Program.Line => false,
		Program.Outline | Program.LitResident | Program.SoftParticle => false,
		Program.Copy | Program.Post | Program.Blit => true,
		Program.BloomDownsampleFirst | Program.BloomDownsample | Program.BloomUpsample => true,
		Program.OutlineMask | Program.OutlineMix | Program.OutlineWidth => true,
		Program.Sao | Program.Blur | Program.Fxaa | Program.ColorMatrix => true,
	};
}

// Whether skins are drawn from the one joint buffer. A scene kept with no device draws nothing, and
// GLES 3.0 has no storage in the vertex stage.
export function storesJoints(): boolean {
	return hasDevice() && hasFeature(Feature.VertexStorage);
}

// The weights, offsets and descriptors of a morph, beside the joints of a skin (shader3d.ms
// VertexBindings).
const MORPHED_STAGE_BUFFERS: int32 = 4;

// Whether the vertex stage adds the morph targets; the CPU deforms the mesh where it does not.
export function storesMorphs(): boolean {
	return hasDevice() && vertexStorageBuffers() >= MORPHED_STAGE_BUFFERS;
}

// `key` as a frame draws it: a skinned one reads the joint buffer where the device stores joints.
// An app family builds no VERTEX_STORAGE row (rowStages), so its skins keep a palette block a draw.
export function withStoredJoints(this key: ProgramKey, appFamily: int32): ProgramKey {
	if (!key.skinned || appFamily != 0 || !storesJoints()) { return key; }
	const stored: ProgramKey | null = key.jointsStoredOf();
	return stored === null ? key : stored;
}

// What a renderer of `preset` draws for a material's key: the same key in its preset, when the
// build declares it. A material names the core's scene programs; a screen program is drawn only
// by drawScreen, through its own material. With no shadow map in the frame a receiver draws
// unshadowed, as DirShadow's `enable` constant compiles the sampling away; `sunPcf5` is whether
// the frame's sun map samples with ShadowSamplingKind.Pcf5.
export function drawnIn(
	key: ProgramKey,
	preset: Preset,
	shadowMap: boolean,
	normalMrt: boolean = false,
	sunPcf5: boolean = false,
): Result<ProgramKey, ProgramError> {
	const screen: boolean = isScreenProgram(key.program);
	if (screen || key.preset != Preset.Core || preset == Preset.Shadow) {
		return Result.err(ProgramError.NotDrawn);
	}
	const drawn: ProgramKey = {
		...key.withPreset(preset), shadowed: key.shadowed && shadowMap,
		shadowPcf5: key.shadowed && shadowMap && sunPcf5, normalMrt: normalMrt,
	};
	if (!declares(drawn)) { return Result.err(ProgramError.NotDrawn); }
	return Result.ok(drawn);
}

// The key `key`'s shadow is drawn with, declared or not.
export function casterKey(key: ProgramKey): ProgramKey {
	return {
		...key.withPreset(Preset.Shadow), premultiplied: false, shadowed: false, shadowPcf5: false,
		uvTransform: key.uvTransform && key.cutout, backTexture: key.backTexture && key.cutout,
		emissive: false, normalMrt: false, pbrMaps: false,
		pbr: key.pbr && key.cutout && key.program == Program.LitTextured,
		parallax: key.parallax && key.cutout, colorTransform: false, cubeMap: false,
		cubeReflection: false, lodBias: false, specularTexture: false, forwardSpecular: false,
	};
}

// Depth output has no colour, so premultiplied input and shadow receiving do not reach it; a
// dissolve cuts depth as it cuts colour. A cut reads its texel at the UV the colour program
// reads it at, so a cutout keeps its UV features, a pbr one's being in the pbr block; one that no
// caster is declared for is refused as not cast rather than cut at the wrong texel.
export function castIn(key: ProgramKey): Result<ProgramKey, ProgramError> {
	if (key.preset != Preset.Core) { return Result.err(ProgramError.NotDrawn); }
	const cast: ProgramKey = casterKey(key);
	if (!declares(cast)) { return Result.err(ProgramError.NotDrawn); }
	return Result.ok(cast);
}
