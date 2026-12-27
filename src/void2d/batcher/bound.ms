import {
	doorApplyPipeline, doorApplyBindings, doorApplyUniformsOf, doorApplyScissor,
	DOOR_SAMPLER_BINDING_BASE,
} from "../../gpu/doorGpu.ms";
import {
	DOOR_BINDING_LENGTH, DOOR_BINDING_SAMPLER, DOOR_BINDING_VIEW, DOOR_BINDING_INDEX_BUFFER,
} from "../../gpu/doorWords.ms";
import { NO_SHADER } from "../commandFields";
import {
	Clip, DrawCommand, EFFECT_FLOATS, NO_COMMAND, SHADER_BLOCK_FLOATS, readAppTexture, AppTexture,
} from "../displayList";
import {
	NO_BLOCK_SLOT, shaderBlockFloats, shaderBlockSlot, shaderTextureCount, shaderViewSlot,
	shaderSamplerSlot,
} from "../programs.ms";
import { ScissorRect } from "../coverage";
import { copyFloats, floatsMatch } from "../wordCopy";
import { zeroWords } from "../zeros";
import { SPRITE_MULTI_SLOTS } from "../shader2d";
import { fail, samplerOf } from "./command";
import { device } from "./deviceResources";
import { RecordedFrame, ReplayPass, runScissor } from "./input";
import {
	BufferId, ImageViewId, NO_PIPELINE, NO_VIEW, PipelineId, SamplerId,
} from "../../gpu/handles";

let lastPipeline: PipelineId = NO_PIPELINE;
let paramsValid: boolean = false;
let fxValid: boolean = false;
let drawnView: ImageViewId = NO_VIEW;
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
let drawnCommand: DrawCommand = NO_COMMAND;

export function writeAppTextures(
	words: uint32[], cmd: DrawCommand, program: int32, blocks: Readonly<Span<float32>>,
): void {
	const shader: int32 = cmd.shader;
	if (shader == NO_SHADER) { return; }
	const count: int32 = shaderTextureCount(shader);
	const row: int32 = cmd.block;
	for (let t: int32 = 0; t < count; t++) {
		const viewSlot: int32 = shaderViewSlot(shader, program, t);
		if (viewSlot == NO_BLOCK_SLOT) { continue; }
		if (row < 0 || (row + 1) * SHADER_BLOCK_FLOATS > (blocks.length as int32)) {
			fail(
				`void2d: a draw names shader block ${row}, past the ${blocks.length} floats ` +
				"recorded",
			);
		}
		const bound: AppTexture = readAppTexture(blocks, row, count, t);
		const view: ImageViewId = bound.view == NO_VIEW ? device.whiteView : bound.view;
		words[DOOR_BINDING_VIEW + viewSlot] = view;
		words[
			DOOR_BINDING_SAMPLER + shaderSamplerSlot(shader, program, t) - DOOR_SAMPLER_BINDING_BASE
		] = device.samplers[bound.sampler];
	}
}

export function applyShaderBlock(
	cmd: DrawCommand, program: int32, blocks: Readonly<Span<float32>>,
): void {
	const shader: int32 = cmd.shader;
	if (shader == NO_SHADER) { return; }
	const slot: int32 = shaderBlockSlot(shader, program);
	if (slot == NO_BLOCK_SLOT) { return; }
	const row: int32 = cmd.block;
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
	cmd: DrawCommand, pass: ReplayPass, data: RecordedFrame,
): void {
	const rect: ScissorRect = runScissor(cmd, pass, data);
	doorApplyScissor(rect.x0, rect.y0, rect.x1 - rect.x0, rect.y1 - rect.y0);
	scissorApplied = true;
}

export function ensureScissor(
	cmd: DrawCommand, pass: ReplayPass, data: RecordedFrame,
): void {
	if (!scissorApplied) { applyScissor(cmd, pass, data); }
}

export function startBindings(
	vertex0: BufferId, offset0: int32, vertex1: BufferId, offset1: int32, indices: BufferId,
): void {
	for (let i: int32 = 0; i < DOOR_BINDING_LENGTH; i++) { bindWords[i] = 0; }
	bindOffsets[0] = offset0;
	bindOffsets[1] = offset1;
	bindWords[0] = vertex0;
	bindWords[1] = vertex1;
	bindWords[DOOR_BINDING_INDEX_BUFFER] = indices;
}

export function bindSource(view: ImageViewId, sampler: SamplerId): void {
	bindWords[DOOR_BINDING_VIEW + VIEW_SLOT] = view;
	bindWords[DOOR_BINDING_SAMPLER + SAMPLER_SLOT] = sampler;
}

// Unused slots repeat the first view, because every slot the program declares is bound.
export function bindTable(views: Readonly<Span<ImageViewId>>): void {
	const count: int32 = views.length as int32;
	for (let k: int32 = 0; k < SPRITE_MULTI_SLOTS; k++) {
		bindWords[DOOR_BINDING_VIEW + k] = views[k < count ? k : 0];
	}
}

export function applyBindings(): void {
	doorApplyBindings(bindWords[0..DOOR_BINDING_LENGTH], bindOffsets[0..2]);
}

export function applyRunBindings(
	cmd: DrawCommand, program: int32, view: ImageViewId,
	blocks: Readonly<Span<float32>>,
): void {
	bindSource(view, device.samplers[samplerOf(cmd)]);
	writeAppTextures(bindWords, cmd, program, blocks);
	applyBindings();
}

export function pipelineChanged(pip: PipelineId): void {
	if (pip != lastPipeline) {
		doorApplyPipeline(pip);
		lastPipeline = pip;
		scissorApplied = false;
		paramsValid = false;
		fxValid = false;
		shaderBlockValid = false;
	}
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
	cmd: DrawCommand, view: ImageViewId, effects: Readonly<Span<float32>> = [],
): boolean {
	return paramsValid && view == drawnView && cmd.sampler == drawnCommand.sampler &&
		cmd.targetScale == drawnCommand.targetScale && cmd.scope == drawnCommand.scope &&
		sameEdges(cmd.clip, drawnCommand.clip) && cmd.homography == drawnCommand.homography &&
		sameEffect(effects, cmd.effect, drawnCommand.effect);
}

// The clip a shader cuts by; its rect is the scissor's.
function sameEdges(a: Clip, b: Clip): boolean {
	return a.ux == b.ux && a.uy == b.uy && a.uMin == b.uMin && a.uMax == b.uMax &&
		a.vx == b.vx && a.vy == b.vy && a.vMin == b.vMin && a.vMax == b.vMax && a.round == b.round;
}

// Nodes that ask for one effect each record a row of it.
function sameEffect(effects: Readonly<Span<float32>>, a: int32, b: int32): boolean {
	if (a == b) { return true; }
	if (a < 0 || b < 0 || (Math.max(a, b) + 1) * EFFECT_FLOATS > (effects.length as int32)) {
		return false;
	}
	return floatsMatch(effects, a * EFFECT_FLOATS, effects, b * EFFECT_FLOATS, EFFECT_FLOATS);
}

export function keepDrawn(cmd: DrawCommand, view: ImageViewId): void {
	drawnView = view;
	drawnCommand = cmd;
}

export function forgetScissor(): void { scissorApplied = false; }

export function resetBound(): void {
	lastPipeline = NO_PIPELINE;
	paramsValid = false;
	fxValid = false;
	shaderBlockValid = false;
	scissorApplied = false;
}
