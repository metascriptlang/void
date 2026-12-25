import { doorDraw } from "../../gpu/doorGpu.ms";
import { CMD_VERTEX_COUNT, CMD_VERTEX_OFFSET } from "../commandFields";
import {
	EFFECT_GRADIENT_RAMP, EFFECT_GRADIENT_STOPS, Program2D, commandHomography, commandProgram,
} from "../displayList";
import { Homography2D } from "../homography";
import { deviceScaleOf } from "../coverage";
import { floatBits } from "../floatBits";
import { zeroFloats } from "../zeros";
import { Vec4f, mat4x4f, vec4f } from "../../shader/std";
import { uniformSize, writeUniform } from "../../shader/uniform";
import { BatchEffect, BatchParams } from "../shader2d";
import { frame } from "./frame";
import { field, premultipliedSource } from "./command";
import { commandPipeline } from "./deviceResources";
import { glyphPageViewMode } from "./glyphPages";
import { RecordedFrame, ReplayPass, ReplaySources, replay } from "./input";
import {
	applyEffect, applyParams, applyRunBindings, applyShaderBlock, drawsLikeLast, ensureScissor,
	keepDrawn, pipelineChanged, startBindings,
} from "./bound";
import {
	NO_RAMP_COLORS, NO_RAMP_STOPS, clipLanes, flag, gammaRatios, matrixAt, rampColorsAt,
	rampStopsAt, runEffect, textParams, vec4At,
} from "./uniforms";
import { ImageViewId, NO_BUFFER } from "../../gpu/handles";

when (voidProfiler) {
	import { coverVertexRun } from "./covered";
}

const PROGRAM_VERTEX: int32 = Program2D.Vertex as int32;
const ONE_BITS: uint32 = 0x3F800000;
const BATCH_PARAMS_FLOATS: int32 = uniformSize<BatchParams>() / 4;
const BATCH_EFFECT_FLOATS: int32 = uniformSize<BatchEffect>() / 4;
const vertexParams: float32[] = zeroFloats(BATCH_PARAMS_FLOATS);
const lastVertexParams: float32[] = zeroFloats(BATCH_PARAMS_FLOATS);
const vertexFx: float32[] = zeroFloats(BATCH_EFFECT_FLOATS);
const lastVertexFx: float32[] = zeroFloats(BATCH_EFFECT_FLOATS);

function identityMatrix(effects: Readonly<Span<float32>>, at: int32): boolean {
	for (let i: int32 = 0; i < 16; i++) {
		const expected: uint32 = i % 5 == 0 ? ONE_BITS : 0;
		if (floatBits(effects[at + i]) != expected) { return false; }
	}
	return true;
}

function plainEffect(effects: Readonly<Span<float32>>, at: int32): boolean {
	return identityMatrix(effects, at) && effects[at + 16] == 0.0 && effects[at + 17] == 0.0 &&
		effects[at + 18] == 0.0 && effects[at + 19] == 0.0 && effects[at + 23] <= 0.5;
}

export function drawVertexRun(
	cmd: Readonly<Span<float32>>, pass: ReplayPass, view: ImageViewId, data: RecordedFrame,
): void {
	const count: int32 = field(cmd, CMD_VERTEX_COUNT);
	if (count <= 0) { return; }
	const program: int32 = commandProgram(PROGRAM_VERTEX, cmd, 0);
	pipelineChanged(commandPipeline(cmd, program, pass));
	const from: ReplaySources = replay.sources;
	startBindings(from.vertex, from.vertexBase, NO_BUFFER, 0, from.index);
	applyRunBindings(cmd, program, view, data.blocks);
	ensureScissor(cmd, pass, data);
	if (!drawsLikeLast(cmd, view, data.effects)) {
		const effect = runEffect(cmd, data);
		const plain: boolean = effect === null || plainEffect(data.effects, effect);
		const premultiplied: boolean = premultipliedSource(cmd);
		applyVertexParams(cmd, pass, view, premultiplied && plain, data);
		applyVertexEffect(effect, premultiplied && !plain, data.effects);
		keepDrawn(cmd, view);
	}
	applyShaderBlock(cmd, program, data.blocks);
	doorDraw(from.indexBase / 4 + field(cmd, CMD_VERTEX_OFFSET), count, 1);
	frame.draws++;
	when (voidProfiler) { coverVertexRun(cmd, count, view, pass, data); }
}

function applyVertexParams(
	cmd: Readonly<Span<float32>>, pass: ReplayPass, view: ImageViewId, premultiplied: boolean,
	data: RecordedFrame,
): void {
	const scale: float32 = deviceScaleOf(cmd, frame.dpiScale);
	const m: Homography2D = commandHomography(cmd, 0);
	const params: BatchParams = {
		viewport: vec4f(pass.width, pass.height, 0.0, flag(premultiplied)),
		model0: vec4f(m.a, m.b, m.c, m.d),
		model1: vec4f(m.tx, m.ty, glyphPageViewMode(view), scale),
		globalColor: vec4f(1.0),
		...clipLanes(cmd, scale, data),
		projective: vec4f(m.g, m.h, m.i, 0.0),
	};
	writeUniform<BatchParams>(vertexParams, 0, params);
	applyParams(vertexParams, lastVertexParams);
}

function applyVertexEffect(
	at: int32 | null, unpremultiply: boolean, effects: Readonly<Span<float32>>,
): void {
	const zero: Vec4f = vec4f(0.0);
	const effect: BatchEffect = {
		colorMatrix: at !== null ? matrixAt(effects, at) : mat4x4f(
			vec4f(1.0, 0.0, 0.0, 0.0), vec4f(0.0, 1.0, 0.0, 0.0), vec4f(0.0, 0.0, 1.0, 0.0),
			vec4f(0.0, 0.0, 0.0, 1.0),
		),
		colorAdd: at !== null ? vec4At(effects, at + 16) : zero,
		colorKey: at !== null ? vec4At(effects, at + 20) : zero,
		gradientMeta: at !== null ? vec4At(effects, at + 24) : zero,
		gradientParams: at !== null ? vec4At(effects, at + 28) : zero,
		gradientColor0: at !== null ? vec4At(effects, at + 32) : zero,
		gradientColor1: at !== null ? vec4At(effects, at + 36) : zero,
		gradientColor2: at !== null ? vec4At(effects, at + 40) : zero,
		gammaRatios: gammaRatios(),
		textParams: textParams(),
		sourceParams: vec4f(flag(unpremultiply), 0.0, 0.0, 0.0),
		gradientStops: at !== null
			? rampStopsAt(effects, at + EFFECT_GRADIENT_STOPS)
			: NO_RAMP_STOPS,
		gradientRamp: at !== null
			? rampColorsAt(effects, at + EFFECT_GRADIENT_RAMP)
			: NO_RAMP_COLORS,
	};
	writeUniform<BatchEffect>(vertexFx, 0, effect);
	applyEffect(vertexFx, lastVertexFx);
}
