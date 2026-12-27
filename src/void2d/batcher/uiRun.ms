import { doorApplyDepthRange, doorApplyScissor, doorDraw } from "../../gpu/doorGpu.ms";
import { NO_SHADER } from "../commandFields";
import { DEEP_SCREEN, DrawCommand, Program2D, commandProgram } from "../displayList";
import { BlendMode } from "../../gpu/state";
import { CoveringBox, ScissorRect, deviceScaleOf } from "../coverage";
import { zeroFloats } from "../zeros";
import { Vec4f, mat4x4f, vec4f } from "../../shader/std";
import { uniformSize, writeUniform } from "../../shader/uniform";
import { UiEffect, UiParams } from "../shader2d";
import { frame } from "./frame";
import { commandPipeline, device, pipelineAt } from "./deviceResources";
import { RecordedFrame, ReplayPass, ReplaySources, replay } from "./input";
import {
	applyBindings, applyEffect, applyParams, applyRunBindings, applyShaderBlock, drawsLikeLast,
	ensureScissor, keepDrawn, pipelineChanged, resetBound, startBindings,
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

// A step nearer for each covering box and for what lies on it, from what lies under the lowest. The
// first is already nearer than the cleared depth, which nothing drawn may equal.
function standAt(step: int32, boxes: int32): void {
	const depth: float32 = 1.0 - ((step + 1) as float32) / ((2 * boxes + 2) as float32);
	doorApplyDepthRange(depth, depth);
}

// Draws the inside of each covering box in its fill, nearest first, before anything else.
export function drawCovers(
	commands: Readonly<Span<DrawCommand>>, pass: ReplayPass, data: RecordedFrame,
): void {
	const boxes: int32 = data.covers.length as int32;
	const from: ReplaySources = replay.sources;
	pipelineChanged(pipelineAt(
		NO_SHADER, Program2D.BoxInside as int32, DEEP_SCREEN, BlendMode.None as int32,
	));
	startBindings(device.unitQuad, 0, from.ui, from.uiBase, device.unitQuadIndices);
	applyBindings();
	for (let nth: int32 = 0; nth < boxes; nth++) {
		const box: CoveringBox = data.covers[nth];
		const r: ScissorRect = box.inside;
		applyUiParams(commands[box.command], pass, data);
		doorApplyScissor(r.x0, r.y0, r.x1 - r.x0, r.y1 - r.y0);
		standAt(2 * (boxes - 1 - nth) + 1, boxes);
		doorDraw(0, 6, 1, box.instance);
		frame.draws++;
	}
	resetBound();
	standAt(0, boxes);
}

// The run is cut after each covering box in it. The box is drawn again with what it covers, so only
// its edge shows.
function drawInstances(cmd: DrawCommand, left: int32, data: RecordedFrame): void {
	const end: int32 = cmd.first + cmd.count;
	const boxes: int32 = data.covers.length as int32;
	let at: int32 = cmd.first + left;
	for (let nth: int32 = boxes - 1; nth >= 0; nth--) {
		const box: int32 = data.covers[nth].instance;
		if (box < at || box >= end) { continue; }
		doorDraw(0, 6, box + 1 - at, at);
		frame.draws++;
		standAt(2 * (boxes - nth), boxes);
		at = box + 1;
	}
	if (at >= end) { return; }
	doorDraw(0, 6, end - at, at);
	frame.draws++;
}

export function drawUiRun(
	cmd: DrawCommand, pass: ReplayPass, view: ImageViewId, data: RecordedFrame,
	left: int32,
): void {
	const count: int32 = cmd.count - left;
	if (count <= 0) { return; }
	const program: int32 = commandProgram(PROGRAM_UI, cmd);
	pipelineChanged(commandPipeline(cmd, program, pass));
	const from: ReplaySources = replay.sources;
	startBindings(device.unitQuad, 0, from.ui, from.uiBase, device.unitQuadIndices);
	applyRunBindings(cmd, program, view, data.blocks);
	ensureScissor(cmd, pass, data);
	if (!drawsLikeLast(cmd, view, data.effects)) {
		applyUiParams(cmd, pass, data);
		applyUiEffect(runEffect(cmd, data), data.effects);
		keepDrawn(cmd, view);
	}
	applyShaderBlock(cmd, program, data.blocks);
	drawInstances(cmd, left, data);
	when (voidProfiler) { coverUiRun(cmd, left, count, pass, data); }
}

function applyUiParams(cmd: DrawCommand, pass: ReplayPass, data: RecordedFrame): void {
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
