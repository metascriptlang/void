import {
	doorApplyPipeline, doorApplyBindings, doorApplyUniformsOf, doorApplyScissor,
	DOOR_SAMPLER_BINDING_BASE,
} from "../../gpu/doorGpu.ms";
import {
	DOOR_BINDING_LENGTH, DOOR_BINDING_SAMPLER, DOOR_BINDING_VIEW, DOOR_BINDING_INDEX_BUFFER,
} from "../../gpu/doorWords.ms";
import {
	CMD_CLIP_U_X, CMD_EFFECT, CMD_RT_MODE, CMD_SAMPLER, CMD_SHADER, CMD_SHADER_BLOCK, COMMAND_FLOATS,
	NO_SHADER,
} from "../commandFields";
import {
	EFFECT_FLOATS, SHADER_BLOCK_FLOATS, readAppTexture, AppTexture,
} from "../displayList";
import {
	NO_BLOCK_SLOT, shaderBlockFloats, shaderBlockSlot, shaderTextureCount, shaderViewSlot,
	shaderSamplerSlot,
} from "../programs.ms";
import { ScissorRect, scopeAt, scissorRectOf } from "../coverage";
import { floatBits } from "../floatBits";
import { copyFloats, floatsMatch } from "../wordCopy";
import { zeroFloats, zeroWords } from "../zeros";
import { SPRITE_MULTI_SLOTS } from "../shader2d";
import { frame } from "./frame";
import { fail, field, samplerOf } from "./command";
import { device } from "./deviceResources";

let lastPipeline: uint32 = 0;
let paramsValid: boolean = false;
let fxValid: boolean = false;
let drawnView: uint32 = 0;
let shaderBlockValid: boolean = false;
let lastShaderBlock: int32 = 0;
let scissorApplied: boolean = false;
// The @binding slots shader2d.ms gives each program's blocks, views and samplers.
export const PARAMS_SLOT: int32 = 0;
const EFFECT_SLOT: int32 = 1;
const VIEW_SLOT: int32 = 0;
const SAMPLER_SLOT: int32 = 0;
const bindWords: uint32[] = zeroWords(DOOR_BINDING_LENGTH);
const bindOffsets: int32[] = [0, 0];
const drawnState: float32[] = zeroFloats(COMMAND_FLOATS);

export function writeAppTextures(
	words: uint32[], cmd: Readonly<Span<float32>>, program: int32, blocks: Readonly<Span<float32>>,
): void {
	const shader: int32 = field(cmd, CMD_SHADER);
	if (shader == NO_SHADER) { return; }
	const count: int32 = shaderTextureCount(shader);
	const row: int32 = field(cmd, CMD_SHADER_BLOCK);
	for (let t: int32 = 0; t < count; t++) {
		const viewSlot: int32 = shaderViewSlot(shader, program, t);
		if (viewSlot == NO_BLOCK_SLOT) { continue; }
		if (row < 0 || (row + 1) * SHADER_BLOCK_FLOATS > (blocks.length as int32)) {
			fail(`void2d: a draw names shader block ${row}, past the ${blocks.length} floats recorded`);
		}
		const bound: AppTexture = readAppTexture(blocks, row, count, t);
		words[DOOR_BINDING_VIEW + viewSlot] = bound.view == 0 ? device.whiteView : bound.view;
		words[DOOR_BINDING_SAMPLER + shaderSamplerSlot(shader, program, t) - DOOR_SAMPLER_BINDING_BASE] =
			device.samplers[bound.sampler];
	}
}

export function applyShaderBlock(
	cmd: Readonly<Span<float32>>, program: int32, blocks: Readonly<Span<float32>>,
): void {
	const shader: int32 = field(cmd, CMD_SHADER);
	if (shader == NO_SHADER) { return; }
	const slot: int32 = shaderBlockSlot(shader, program);
	if (slot == NO_BLOCK_SLOT) { return; }
	const row: int32 = field(cmd, CMD_SHADER_BLOCK);
	if (shaderBlockValid && row == lastShaderBlock) { return; }
	const from: int32 = row * SHADER_BLOCK_FLOATS;
	const to: int32 = from + shaderBlockFloats(shader);
	if (row < 0 || to > (blocks.length as int32)) {
		fail(`void2d: a draw names shader block ${row}, past the ${blocks.length} floats recorded`);
	}
	doorApplyUniformsOf(slot, blocks[from..to]);
	lastShaderBlock = row;
	shaderBlockValid = true;
}

export function applyScissor(
	cmd: Readonly<Span<float32>>, scopes: Readonly<Span<float32>>, scopeCount: int32,
	fbW: float32, fbH: float32,
): void {
	const rect: ScissorRect = scissorRectOf(
		cmd, scopes, scopeAt(cmd, scopeCount, scopes.length > 0), frame.dpiScale, fbW, fbH,
	);
	doorApplyScissor(rect.x0, rect.y0, rect.x1 - rect.x0, rect.y1 - rect.y0);
	scissorApplied = true;
}

export function ensureScissor(
	cmd: Readonly<Span<float32>>, scopes: Readonly<Span<float32>>, scopeCount: int32,
	fbW: float32, fbH: float32,
): void {
	if (!scissorApplied) { applyScissor(cmd, scopes, scopeCount, fbW, fbH); }
}

export function startBindings(
	vertex0: uint32, offset0: int32, vertex1: uint32, offset1: int32, indices: uint32,
): void {
	for (let i: int32 = 0; i < DOOR_BINDING_LENGTH; i++) { bindWords[i] = 0; }
	bindOffsets[0] = offset0;
	bindOffsets[1] = offset1;
	bindWords[0] = vertex0;
	bindWords[1] = vertex1;
	bindWords[DOOR_BINDING_INDEX_BUFFER] = indices;
}

export function bindSource(view: uint32, sampler: uint32): void {
	bindWords[DOOR_BINDING_VIEW + VIEW_SLOT] = view;
	bindWords[DOOR_BINDING_SAMPLER + SAMPLER_SLOT] = sampler;
}

// The views spriteMulti reads by slot, the first one again past the last.
export function bindTable(views: Readonly<Span<uint32>>): void {
	const count: int32 = views.length as int32;
	for (let k: int32 = 0; k < SPRITE_MULTI_SLOTS; k++) {
		bindWords[DOOR_BINDING_VIEW + k] = views[k < count ? k : 0];
	}
}

export function applyBindings(): void {
	doorApplyBindings(bindWords[0..DOOR_BINDING_LENGTH], bindOffsets[0..2]);
}

// The bindings of one run: its source, then the views and samplers its app shader reads.
export function applyRunBindings(
	cmd: Readonly<Span<float32>>, program: int32, view: uint32, blocks: Readonly<Span<float32>>,
): void {
	bindSource(view, device.samplers[samplerOf(cmd)]);
	writeAppTextures(bindWords, cmd, program, blocks);
	applyBindings();
}

export function pipelineChanged(pip: uint32): void {
	if (pip != lastPipeline) {
		doorApplyPipeline(pip);
		lastPipeline = pip;
		scissorApplied = false;
		paramsValid = false;
		fxValid = false;
		shaderBlockValid = false;
	}
}

function sameBits(a: float32, b: float32): boolean {
	return floatBits(a) == floatBits(b);
}

function sameFloats(a: float32[], b: float32[]): boolean {
	return floatsMatch(a, 0, b, 0, a.length as int32);
}

function applyBlock(slot: int32, words: float32[], last: float32[]): void {
	doorApplyUniformsOf(slot, words[0..words.length as int32]);
	copyFloats(last, 0, words, 0, words.length as int32);
}

export function applyParams(words: float32[], last: float32[]): void {
	if (paramsValid && sameFloats(words, last)) { return; }
	applyBlock(PARAMS_SLOT, words, last);
	paramsValid = true;
}

export function applyEffect(words: float32[], last: float32[]): void {
	if (fxValid && sameFloats(words, last)) { return; }
	applyBlock(EFFECT_SLOT, words, last);
	fxValid = true;
}

export function drawsLikeLast(
	cmd: Readonly<Span<float32>>, view: uint32, effects: Readonly<Span<float32>> = [],
): boolean {
	if (!paramsValid || view != drawnView || !sameBits(cmd[CMD_SAMPLER], drawnState[CMD_SAMPLER]) ||
		!sameBits(cmd[CMD_RT_MODE], drawnState[CMD_RT_MODE])) {
		return false;
	}
	const rest: int32 = COMMAND_FLOATS - CMD_CLIP_U_X;
	if (!floatsMatch(cmd, CMD_CLIP_U_X, drawnState, CMD_CLIP_U_X, rest)) { return false; }
	return sameEffect(effects, field(cmd, CMD_EFFECT), field(drawnState, CMD_EFFECT));
}

// Nodes that ask for one effect each record a row of it.
function sameEffect(effects: Readonly<Span<float32>>, a: int32, b: int32): boolean {
	if (a == b) { return true; }
	if (a < 0 || b < 0 || (Math.max(a, b) + 1) * EFFECT_FLOATS > (effects.length as int32)) {
		return false;
	}
	return floatsMatch(effects, a * EFFECT_FLOATS, effects, b * EFFECT_FLOATS, EFFECT_FLOATS);
}

export function keepDrawn(cmd: Readonly<Span<float32>>, view: uint32): void {
	drawnView = view;
	copyFloats(drawnState, 0, cmd, 0, cmd.length as int32);
}

export function forgetScissor(): void { scissorApplied = false; }

export function resetBound(): void {
	lastPipeline = 0;
	paramsValid = false;
	fxValid = false;
	shaderBlockValid = false;
	scissorApplied = false;
}
