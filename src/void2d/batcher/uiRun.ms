import { doorDraw } from "../../gpu/doorGpu.ms";
import { CMD_INSTANCE_COUNT, CMD_INSTANCE_OFFSET } from "../commandFields";
import { Program2D, commandProgram } from "../displayList";
import { deviceScaleOf } from "../coverage";
import { zeroFloats } from "../zeros";
import { Vec4f, mat4x4f, vec4f } from "../../shader/std";
import { uniformSize, writeUniform } from "../../shader/uniform";
import { UiEffect, UiParams } from "../shader2d";
import { frame } from "./frame";
import { field } from "./command";
import { commandPipeline, device } from "./deviceResources";
import { RecordedFrame, ReplayPass, ReplaySources, replay } from "./input";
import {
	applyEffect, applyParams, applyRunBindings, applyShaderBlock, drawsLikeLast, ensureScissor,
	keepDrawn, pipelineChanged, startBindings,
} from "./bound";
import {
	clipLanes, flag, gammaRatios, matrixAt, runEffect, textParams, vec4At,
} from "./uniforms";
import { ImageViewId } from "../../gpu/handles";

when (voidProfiler) {
	import { coverUiRun } from "./covered";
}

const PROGRAM_UI: int32 = Program2D.Ui as int32;
const UI_PARAMS_FLOATS: int32 = uniformSize<UiParams>() / 4;
const UI_EFFECT_FLOATS: int32 = uniformSize<UiEffect>() / 4;
const uiParams: float32[] = zeroFloats(UI_PARAMS_FLOATS);
const uiFx: float32[] = zeroFloats(UI_EFFECT_FLOATS);
const lastUiParams: float32[] = zeroFloats(UI_PARAMS_FLOATS);
const lastUiFx: float32[] = zeroFloats(UI_EFFECT_FLOATS);

export function drawUiRun(
	cmd: Readonly<Span<float32>>, pass: ReplayPass, view: ImageViewId, data: RecordedFrame,
	left: int32,
): void {
	const count: int32 = field(cmd, CMD_INSTANCE_COUNT) - left;
	if (count <= 0) { return; }
	const program: int32 = commandProgram(PROGRAM_UI, cmd, 0);
	pipelineChanged(commandPipeline(cmd, program, pass));
	const from: ReplaySources = replay.sources;
	startBindings(device.unitQuad, 0, from.ui, from.uiBase, device.unitQuadIndices);
	applyRunBindings(cmd, program, view, data.blocks);
	ensureScissor(cmd, pass, data);
	if (!drawsLikeLast(cmd, view, data.effects)) {
		applyUiParams(cmd, pass, view, data);
		applyUiEffect(runEffect(cmd, data), data.effects);
		keepDrawn(cmd, view);
	}
	applyShaderBlock(cmd, program, data.blocks);
	doorDraw(0, 6, count, field(cmd, CMD_INSTANCE_OFFSET) + left);
	frame.draws++;
	when (voidProfiler) { coverUiRun(cmd, left, count, pass, data); }
}

function applyUiParams(
	cmd: Readonly<Span<float32>>, pass: ReplayPass, view: ImageViewId, data: RecordedFrame,
): void {
	const scale: float32 = deviceScaleOf(cmd, frame.dpiScale);
	const params: UiParams = {
		viewport: vec4f(pass.width, pass.height, 0.0, scale),
		...clipLanes(cmd, scale, data),
	};
	writeUniform<UiParams>(uiParams, 0, params);
	applyParams(uiParams, lastUiParams);
}

function applyUiEffect(at: int32 | null, effects: Readonly<Span<float32>>): void {
	const zero: Vec4f = vec4f(0.0);
	const effect: UiEffect = {
		gammaRatios: gammaRatios(),
		textParams: textParams(),
		colorMatrix: at !== null ? matrixAt(effects, at) : mat4x4f(zero, zero, zero, zero),
		colorAdd: at !== null ? vec4At(effects, at + 16) : zero,
		colorKey: at !== null ? vec4At(effects, at + 20) : zero,
		effectParams: vec4f(flag(at !== null), 0.0, 0.0, 0.0),
	};
	writeUniform<UiEffect>(uiFx, 0, effect);
	applyEffect(uiFx, lastUiFx);
}
