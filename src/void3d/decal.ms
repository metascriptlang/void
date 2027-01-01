// Heaps' DecalOverlay (h3d/shader/pbr/VolumeDecal.hx:68-128) as a material of Program.Decal: its
// params and constants, written into the decal's block, and the pass a decal phase draws it with.

import { registerStockRows } from "./stockRows";
import { RenderState, BlendMode, Compare, Face } from "../gpu/state";
import { Program, ProgramKey, DECAL_UNIFORM_LENGTH } from "./gpu3d";
import { DecalParams } from "./shader3d";
import { writeUniform } from "../shader/uniform";
import { Material, Phase } from "./material";
import { Rgba } from "./meshData";

export struct DecalOverlay {
	color: Rgba;
	fadeStart: float32;
	fadeEnd: float32;
	fadePower: float32;
	emissive: float32;
	centered: boolean;
	gammaCorrect: boolean;
	autoAlpha: boolean;
	normalFade: boolean;
	normalFadeStart: float32;
	normalFadeEnd: float32;
}

// PbrMaterial's BeforeTonemappingDecal and AfterTonemappingDecal modes (PbrMaterial.hx:245-256):
// over the lit colour and through the tone map with it, or over the tone-mapped colour as is.
// The material's phase and the block's tone-map flag both follow it.
export enum DecalPass {
	BeforeToneMap,
	AfterToneMap,
}

export enum DecalError {
	// The fade divides by fadeEnd - fadeStart.
	FadeRange,
	// The normal fade divides by normalFadeEnd - normalFadeStart.
	NormalFadeRange,
	// The fade raises a weight that is 0 at the box's centre plane, which pow leaves undefined
	// at a power of 0 or below.
	FadePower,
	// A colour, emissive or fade number that is NaN or infinite.
	NonFinite,
}

export function defaults(this typeof DecalOverlay): DecalOverlay {
	return {
		color: { red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0 },
		fadeStart: 0.0, fadeEnd: 1.0, fadePower: 1.0, emissive: 0.0,
		centered: true, gammaCorrect: false, autoAlpha: true,
		normalFade: false, normalFadeStart: 0.0, normalFadeEnd: 1.0,
	};
}

function flag(on: boolean): float32 {
	return on ? 1.0 : 0.0;
}

function finiteOverlay(overlay: DecalOverlay): boolean {
	const color: Rgba = overlay.color;
	const normalFade: boolean = !overlay.normalFade ||
		(Number.isFinite(overlay.normalFadeStart) && Number.isFinite(overlay.normalFadeEnd));
	return Number.isFinite(color.red) && Number.isFinite(color.green) &&
		Number.isFinite(color.blue) && Number.isFinite(color.alpha) &&
		Number.isFinite(overlay.emissive) && Number.isFinite(overlay.fadeStart) &&
		Number.isFinite(overlay.fadeEnd) && Number.isFinite(overlay.fadePower) && normalFade;
}

export function decalParams(
	overlay: DecalOverlay,
	pass: DecalPass,
): Result<DecalParams, DecalError> {
	if (!finiteOverlay(overlay)) { return Result.err(DecalError.NonFinite); }
	if (!(overlay.fadePower > 0.0)) { return Result.err(DecalError.FadePower); }
	if (!(overlay.fadeEnd > overlay.fadeStart)) { return Result.err(DecalError.FadeRange); }
	if (overlay.normalFade && !(overlay.normalFadeEnd > overlay.normalFadeStart)) {
		return Result.err(DecalError.NormalFadeRange);
	}
	const color: Rgba = overlay.color;
	return Result.ok({
		decalColor: { x: color.red, y: color.green, z: color.blue, w: color.alpha },
		decalFade: {
			x: overlay.fadeStart, y: overlay.fadeEnd, z: overlay.fadePower, w: overlay.emissive,
		},
		decalMode: {
			x: flag(overlay.centered), y: flag(overlay.gammaCorrect), z: flag(overlay.autoAlpha),
			w: flag(pass == DecalPass.BeforeToneMap),
		},
		decalNormalFade: {
			x: overlay.normalFadeStart, y: overlay.normalFadeEnd, z: flag(overlay.normalFade), w: 0.0,
		},
	});
}

export function decalBlock(
	overlay: DecalOverlay,
	pass: DecalPass,
): Result<Vec<float32>, DecalError> {
	const params: DecalParams = try decalParams(overlay, pass);
	let block: Vec<float32> = new Array(DECAL_UNIFORM_LENGTH);
	writeUniform<DecalParams>(block, 0, params);
	return Result.ok(block);
}

// Blended over the colour of `pass` with no depth, its box's back faces drawn so a camera inside
// the box still sees the decal.
export function decal(this typeof Material, pass: DecalPass): Material {
	registerStockRows(["decal"]);
	const state: RenderState = RenderState.defaults()
		.withDepth(false, Compare.Always)
		.withBlendMode(BlendMode.Alpha)
		.withCulling(Face.Front);
	const phase: Phase = pass == DecalPass.BeforeToneMap ? Phase.Decal : Phase.DecalAfterToneMap;
	return Material.keyed(ProgramKey.of(Program.Decal), state, phase);
}
