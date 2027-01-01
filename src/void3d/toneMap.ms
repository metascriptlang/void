// h3d.scene.pbr.Renderer's HDR target and its ToneMapping ScreenFx, for a preset that opts in:
// the scene draws into `target` (Rgba16f, linear, unclamped) and `draw` exposes it, puts it
// through the core's curve and encodes it into the preset's Rgba8 colour target.

import { registerStockRows } from "./stockRows";
import { Vec4, srgbToLinear, linearToSrgb } from "../math/math3d";
import { stop } from "./stop";
import { Program } from "./gpu3d";
import { PixelFormat } from "../gpu/door";
import { TypedBlock } from "./material";
import { ToneMapParams } from "./post3d";
import { uniformSize } from "../shader/uniform";
import { RenderTarget, ColorAttachment, TargetLayout, NO_DEPTH, beginPass } from "../gpu/target";
import { DrawContext, MaterialId, writeBlock } from "./draw";
import { UniformError, stopOnFailedWrite } from "./uniformPool";
import {
	BloomPass,
	BloomSettings,
	BLOOM_UNIFORM_LENGTH,
	BLOOM_PASS_UNIFORM_LENGTH,
} from "./bloom";
import {
	screenState,
	addScreenMaterial,
	releaseScreenMaterial,
	reserveScreenBlock,
} from "./screenFx";
import { finishScreenPass, screenRefusal } from "./screenPass";
import { Renderer, RendererError, ToneMode, exposureMultiplier } from "./renderer";
import { SamplerId } from "../gpu/handles";

export const TONE_MAP_UNIFORM_SLOT: int32 = 0;
export const TONE_MAP_UNIFORM_LENGTH: int32 = uniformSize<ToneMapParams>() / 4;

export function toneParamsOf(multiplier: float32, mode: ToneMode): ToneMapParams {
	return { toneMap: { x: multiplier, y: mode as float32, z: 0.0, w: 0.0 } };
}

// The blocks a ToneMapPass reserves, its own and its bloom's, and their floats.
export const TONE_MAP_PASS_BLOCKS: Vec<int32> = [
	TONE_MAP_UNIFORM_LENGTH, BLOOM_UNIFORM_LENGTH, BLOOM_UNIFORM_LENGTH, BLOOM_UNIFORM_LENGTH,
];
export const TONE_MAP_PASS_UNIFORM_LENGTH: int32 =
	TONE_MAP_UNIFORM_LENGTH + BLOOM_PASS_UNIFORM_LENGTH;

// The tone map pass: into an Rgba8 colour target, no depth.
export const TONE_MAP_LAYOUT: TargetLayout = {
	color0: PixelFormat.Rgba8,
	color1: PixelFormat.None,
	color2: PixelFormat.None,
	color3: PixelFormat.None,
	depth: PixelFormat.None,
	sampleCount: 1,
};

// A background is premultiplied by its alpha, as a blend over a transparent clear stores colour
// (M40). As the HDR target holds it: the straight colour decoded, premultiplied again.
export function linearBackground(background: Vec4): Vec4 {
	const alpha: float32 = unit(background.w);
	if (alpha <= 0.0) { return { x: 0.0, y: 0.0, z: 0.0, w: background.w }; }
	return {
		x: srgbToLinear(background.x / alpha) * alpha,
		y: srgbToLinear(background.y / alpha) * alpha,
		z: srgbToLinear(background.z / alpha) * alpha,
		w: background.w,
	};
}

// The background an LDR preset clears to: what toneMapFs makes of the same clear in an HDR
// preset, so both presets show one background. Exposure 0 and the linear curve leave it as it is.
export function toneMappedBackground(background: Vec4, multiplier: float32, mode: ToneMode): Vec4 {
	if (multiplier == 1.0 && mode == ToneMode.Linear) { return background; }
	const alpha: float32 = unit(background.w);
	if (alpha <= 0.0) { return { x: 0.0, y: 0.0, z: 0.0, w: background.w }; }
	const exposed: Vec4 = {
		x: srgbToLinear(background.x / alpha) * multiplier,
		y: srgbToLinear(background.y / alpha) * multiplier,
		z: srgbToLinear(background.z / alpha) * multiplier,
		w: alpha,
	};
	const curved: Vec4 = toneCurved(exposed, mode);
	return {
		x: linearToSrgb(curved.x) * alpha,
		y: linearToSrgb(curved.y) * alpha,
		z: linearToSrgb(curved.z) * alpha,
		w: background.w,
	};
}

export function shownBackground(core: Renderer, background: Vec4): Vec4 {
	return toneMappedBackground(background, exposureMultiplier(core.exposure), core.toneMode);
}

// shader3d.ms toneCurved on the CPU, line for line: an exposed linear colour through
// h3d.shader.pbr.ToneMapping's `mode`, the alpha untouched.
export function toneCurved(color: Vec4, mode: ToneMode): Vec4 {
	return match (mode) {
		ToneMode.Linear => saturated(color),
		ToneMode.Reinhard => reinhard(color),
		ToneMode.Filmic => filmicColor(color),
		ToneMode.Neutral => neutral(color),
	};
}

function saturated(color: Vec4): Vec4 {
	return { x: unit(color.x), y: unit(color.y), z: unit(color.z), w: color.w };
}

function reinhard(color: Vec4): Vec4 {
	return {
		x: color.x / (color.x + 1.0),
		y: color.y / (color.y + 1.0),
		z: color.z / (color.z + 1.0),
		w: color.w,
	};
}

function filmicColor(color: Vec4): Vec4 {
	return { x: filmic(color.x), y: filmic(color.y), z: filmic(color.z), w: color.w };
}

function unit(value: float32): float32 {
	if (value < 0.0) { return 0.0; }
	if (value > 1.0) { return 1.0; }
	return value;
}

function filmic(c: float32): float32 {
	return unit((c * (2.51 * c + 0.03)) / (c * (2.43 * c + 0.59) + 0.14));
}

function neutral(color: Vec4): Vec4 {
	const startCompression: float32 = 0.8 - 0.04;
	const desaturation: float32 = 0.15;
	const x: float32 = Math.min(color.x, Math.min(color.y, color.z)) as float32;
	const offset: float32 = x < 0.08 ? x - 6.25 * x * x : 0.04;
	let r: float32 = color.x - offset;
	let g: float32 = color.y - offset;
	let b: float32 = color.z - offset;
	const peak: float32 = Math.max(r, Math.max(g, b)) as float32;
	if (peak >= startCompression) {
		const d: float32 = 1.0 - startCompression;
		const newPeak: float32 = 1.0 - d * d / (peak + d - startCompression);
		const scale: float32 = newPeak / peak;
		r = r * scale;
		g = g * scale;
		b = b * scale;
		const mixed: float32 = 1.0 - 1.0 / (desaturation * (peak - newPeak) + 1.0);
		r = r + (newPeak - r) * mixed;
		g = g + (newPeak - g) * mixed;
		b = b + (newPeak - b) * mixed;
	}
	return { x: r, y: g, z: b, w: color.w };
}

export interface ToneMapPass {
	target: RenderTarget;
	block: TypedBlock<ToneMapParams>;
	material: MaterialId;
	// Off until the preset's setBloom; runs on `target` before the tone map.
	bloom: BloomPass;
}

// Reserves the blocks and adds the materials to `context`, whose pool the caller checked fits
// TONE_MAP_PASS_BLOCKS. No GPU object is made here: `target` is allocated by its owner's resize.
export function reserve(this typeof ToneMapPass, context: DrawContext): ToneMapPass {
	registerStockRows(["toneMap"]);
	const block: TypedBlock<ToneMapParams> =
		reserveScreenBlock<ToneMapParams>(context, TONE_MAP_UNIFORM_SLOT, "ToneMapPass.reserve");
	const material: MaterialId =
		addScreenMaterial(context, Program.Post, screenState(), block.block, "ToneMapPass.reserve");
	return {
		target: RenderTarget.unallocated(PixelFormat.Rgba16f, true),
		bloom: BloomPass.reserve(context),
		block: block,
		material: material,
	};
}

export function refusal(this pass: ToneMapPass, context: DrawContext): RendererError | null {
	return context.screenRefusal(pass.material) ?? pass.bloom.refusal(context);
}

export function setPresetBloom(
	core: Renderer,
	toneMap: ToneMapPass | null,
	settings: BloomSettings | null,
	preset: string,
): void {
	if (toneMap === null) {
		stop(`setBloom on a ${preset} preset made by create; bloom needs createHdr`);
	}
	toneMap.bloom.setSettings(core.context, settings);
	core.changed = true;
}

// Binds `target` and `sampler` to the material and writes the core's exposure and curve; the
// caller checked the material still holds its texture and block.
export function prepare(this pass: ToneMapPass, core: Renderer, sampler: SamplerId): void {
	const context: DrawContext = core.context;
	context.materials[pass.material.index].texture0 = pass.target.asTexture();
	context.materials[pass.material.index].sampler0 = sampler;
	const params: ToneMapParams = toneParamsOf(exposureMultiplier(core.exposure), core.toneMode);
	const written: Result<int32, UniformError> = writeBlock(context, pass.block, params);
	if (!written.ok) { stopOnFailedWrite("ToneMapPass.prepare", written.error); }
	pass.bloom.resize(pass.target.width, pass.target.height);
}

// The bloom chain on `lit`, `target` or one of its size and format, when it is on.
export function drawBloom(this pass: ToneMapPass, core: Renderer, lit: RenderTarget): void {
	pass.bloom.draw(core, lit);
}

// One pass from `lit`, as drawBloom's, over `colors`, an Rgba8 target.
export function draw(
	this pass: ToneMapPass,
	core: Renderer,
	lit: RenderTarget,
	colors: Readonly<Span<ColorAttachment>>,
): void {
	core.context.materials[pass.material.index].texture0 = lit.asTexture();
	beginPass(colors, NO_DEPTH, "tone map");
	finishScreenPass(core, pass.material, TONE_MAP_LAYOUT);
}

export function close(this pass: ToneMapPass, context: DrawContext, call: string): void {
	pass.bloom.close(context, call);
	pass.target.close();
	releaseScreenMaterial(context, pass.material, call, "its tone map material");
}
