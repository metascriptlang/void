import { doorDraw } from "../../gpu/doorGpu.ms";
import {
	CMD_EFFECT, CMD_INSTANCE_OFFSET, CMD_INSTANCE_COUNT, CMD_CLIP_U_X, CMD_CLIP_ROUND_U,
} from "../commandFields";
import { Program2D, EFFECT_FLOATS, commandProgram } from "../displayList";
import { deviceScaleOf, scopeAt } from "../coverage";
import { zeroFloats } from "../zeros";
import { Vec4f, mat4x4f, vec4f } from "../../shader/std";
import { uniformSize, writeUniform } from "../../shader/uniform";
import { UiEffect, UiParams } from "../shader2d";
import { frame } from "./frame";
import { field, sampledTarget } from "./command";
import { device, commandPipeline } from "./deviceResources";
import { ReplaySources, replay } from "./input";
import {
	applyShaderBlock, ensureScissor, startBindings, applyRunBindings, pipelineChanged, applyParams,
	applyEffect, drawsLikeLast, keepDrawn,
} from "./bound";
import { gammaRatios, textParams, flag, vec4At, scaledVec4At, matrixAt, shiftOf } from "./uniforms";

when (voidProfiler) {
	import { covered, coverUiRun } from "./covered";
}

const PROGRAM_UI: int32 = Program2D.Ui as int32;
const UI_PARAMS_FLOATS: int32 = uniformSize<UiParams>() / 4;
const UI_EFFECT_FLOATS: int32 = uniformSize<UiEffect>() / 4;
const uiParams: float32[] = zeroFloats(UI_PARAMS_FLOATS);
const uiFx: float32[] = zeroFloats(UI_EFFECT_FLOATS);
const lastUiParams: float32[] = zeroFloats(UI_PARAMS_FLOATS);
const lastUiFx: float32[] = zeroFloats(UI_EFFECT_FLOATS);

function applyUiState(
	cmd: Readonly<Span<float32>>, view: uint32, fbW: float32, fbH: float32,
	scopes: Readonly<Span<float32>>, scopeCount: int32, effects: Readonly<Span<float32>>,
	effectCount: int32,
): void {
	const scale: float32 = deviceScaleOf(cmd, frame.dpiScale);
	const params: UiParams = {
		viewport: vec4f(fbW, fbH, flag(sampledTarget(view) && !device.originTopLeft), scale),
		clipU: vec4At(cmd, CMD_CLIP_U_X),
		clipV: vec4At(cmd, CMD_CLIP_U_X + 4),
		clipRoundU: scaledVec4At(cmd, CMD_CLIP_ROUND_U, scale),
		clipRoundV: scaledVec4At(cmd, CMD_CLIP_ROUND_U + 4, scale),
		clipRadii: scaledVec4At(cmd, CMD_CLIP_ROUND_U + 8, scale),
		shift: shiftOf(scopes, scopeAt(cmd, scopeCount, scopes.length > 0)),
	};
	writeUniform<UiParams>(uiParams, 0, params);
	applyParams(uiParams, lastUiParams);
	const effectIndex: int32 = field(cmd, CMD_EFFECT);
	const hasFx: boolean = effectIndex >= 0 && effectIndex < effectCount;
	const at: int32 = effectIndex * EFFECT_FLOATS;
	const zero: Vec4f = vec4f(0.0);
	const fx: UiEffect = {
		gammaRatios: gammaRatios(),
		textParams: textParams(),
		colorMatrix: hasFx ? matrixAt(effects, at) : mat4x4f(zero, zero, zero, zero),
		colorAdd: hasFx ? vec4At(effects, at + 16) : zero,
		colorKey: hasFx ? vec4At(effects, at + 20) : zero,
		effectParams: vec4f(flag(hasFx), 0.0, 0.0, 0.0),
	};
	writeUniform<UiEffect>(uiFx, 0, fx);
	applyEffect(uiFx, lastUiFx);
	keepDrawn(cmd, view);
}

export function drawUiRun(
	cmd: Readonly<Span<float32>>, blend: int32, rt: boolean, view: uint32, fbW: float32,
	fbH: float32, scopes: Readonly<Span<float32>>, scopeCount: int32,
	effects: Readonly<Span<float32>>, effectCount: int32, cpuUi: Readonly<Span<uint32>>,
	blocks: Readonly<Span<float32>>,
): void {
	const count: int32 = field(cmd, CMD_INSTANCE_COUNT);
	if (count <= 0) { return; }
	const program: int32 = commandProgram(PROGRAM_UI, cmd, 0);
	pipelineChanged(commandPipeline(cmd, program, rt, blend));
	const from: ReplaySources = replay.sources;
	startBindings(device.unitQuad, 0, from.ui, from.uiBase, device.unitQuadIndices);
	applyRunBindings(cmd, program, view, blocks);
	ensureScissor(cmd, scopes, scopeCount, fbW, fbH);
	if (!drawsLikeLast(cmd, view, effects)) {
		applyUiState(cmd, view, fbW, fbH, scopes, scopeCount, effects, effectCount);
	}
	applyShaderBlock(cmd, program, blocks);
	doorDraw(0, 6, count, field(cmd, CMD_INSTANCE_OFFSET));
	frame.draws++;
	when (voidProfiler) {
		covered.uiInstances += count;
		coverUiRun(cmd, count, blend, fbW, fbH, scopes, scopeCount, cpuUi);
	}
}
