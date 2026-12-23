import { doorDraw } from "../../gpu/doorGpu.ms";
import {
	CMD_VERTEX_OFFSET, CMD_VERTEX_COUNT, CMD_EFFECT, CMD_CLIP_U_X, CMD_CLIP_ROUND_U,
} from "../commandFields";
import {
	Program2D, EFFECT_FLOATS, EFFECT_GRADIENT_STOPS, EFFECT_GRADIENT_RAMP, commandProgram,
	commandHomography,
} from "../displayList";
import { Homography2D } from "../homography";
import { deviceScaleOf, scopeAt } from "../coverage";
import { floatBits } from "../floatBits";
import { zeroFloats } from "../zeros";
import { Vec4f, mat4x4f, vec4f } from "../../shader/std";
import { uniformSize, writeUniform } from "../../shader/uniform";
import { BatchEffect, BatchParams } from "../shader2d";
import { frame } from "./frame";
import { field, premultipliedSource, sampledTarget } from "./command";
import { device, commandPipeline } from "./deviceResources";
import { glyphPageViewMode } from "./glyphPages";
import { ReplaySources, replay } from "./input";
import {
	applyShaderBlock, ensureScissor, startBindings, applyRunBindings, pipelineChanged, applyParams,
	applyEffect, drawsLikeLast, keepDrawn,
} from "./bound";
import {
	gammaRatios, textParams, flag, vec4At, NO_RAMP_STOPS, NO_RAMP_COLORS, rampStopsAt, rampColorsAt,
	scaledVec4At, matrixAt, shiftOf,
} from "./uniforms";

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

function applyVertexState(
	cmd: Readonly<Span<float32>>, view: uint32, fbW: float32, fbH: float32,
	scopes: Readonly<Span<float32>>, scopeCount: int32, effects: Readonly<Span<float32>>,
	effectCount: int32,
): void {
	const effectIndex: int32 = field(cmd, CMD_EFFECT);
	const hasFx: boolean = effectIndex >= 0 && effectIndex < effectCount;
	const fx: int32 = effectIndex * EFFECT_FLOATS;
	const addR: float32 = hasFx ? effects[fx + 16] : 0.0;
	const addG: float32 = hasFx ? effects[fx + 17] : 0.0;
	const addB: float32 = hasFx ? effects[fx + 18] : 0.0;
	const addA: float32 = hasFx ? effects[fx + 19] : 0.0;

	const isRT: boolean = sampledTarget(view);
	const noEffect: boolean = (!hasFx || identityMatrix(effects, fx)) && addR == 0.0 && addG == 0.0 &&
		addB == 0.0 && addA == 0.0 && (!hasFx || effects[fx + 23] <= 0.5);
	const premultiplied: boolean = premultipliedSource(cmd);
	const scale: float32 = deviceScaleOf(cmd, frame.dpiScale);
	const m: Homography2D = commandHomography(cmd, 0);
	const params: BatchParams = {
		viewport: vec4f(
			fbW, fbH, flag(isRT && !device.originTopLeft), flag(premultiplied && noEffect),
		),
		model0: vec4f(m.a, m.b, m.c, m.d),
		model1: vec4f(m.tx, m.ty, glyphPageViewMode(view), scale),
		globalColor: vec4f(1.0),
		clipU: vec4At(cmd, CMD_CLIP_U_X),
		clipV: vec4At(cmd, CMD_CLIP_U_X + 4),
		clipRoundU: scaledVec4At(cmd, CMD_CLIP_ROUND_U, scale),
		clipRoundV: scaledVec4At(cmd, CMD_CLIP_ROUND_U + 4, scale),
		clipRadii: scaledVec4At(cmd, CMD_CLIP_ROUND_U + 8, scale),
		shift: shiftOf(scopes, scopeAt(cmd, scopeCount, scopes.length > 0)),
		projective: vec4f(m.g, m.h, m.i, 0.0),
	};
	writeUniform<BatchParams>(vertexParams, 0, params);
	applyParams(vertexParams, lastVertexParams);

	const zero: Vec4f = vec4f(0.0);
	const effect: BatchEffect = {
		colorMatrix: hasFx ? matrixAt(effects, fx) : mat4x4f(
			vec4f(1.0, 0.0, 0.0, 0.0), vec4f(0.0, 1.0, 0.0, 0.0), vec4f(0.0, 0.0, 1.0, 0.0),
			vec4f(0.0, 0.0, 0.0, 1.0),
		),
		colorAdd: vec4f(addR, addG, addB, addA),
		colorKey: hasFx ? vec4At(effects, fx + 20) : zero,
		gradientMeta: hasFx ? vec4At(effects, fx + 24) : zero,
		gradientParams: hasFx ? vec4At(effects, fx + 28) : zero,
		gradientColor0: hasFx ? vec4At(effects, fx + 32) : zero,
		gradientColor1: hasFx ? vec4At(effects, fx + 36) : zero,
		gradientColor2: hasFx ? vec4At(effects, fx + 40) : zero,
		gammaRatios: gammaRatios(),
		textParams: textParams(),
		sourceParams: vec4f(flag(premultiplied && !noEffect), 0.0, 0.0, 0.0),
		gradientStops: hasFx ? rampStopsAt(effects, fx + EFFECT_GRADIENT_STOPS) : NO_RAMP_STOPS,
		gradientRamp: hasFx ? rampColorsAt(effects, fx + EFFECT_GRADIENT_RAMP) : NO_RAMP_COLORS,
	};
	writeUniform<BatchEffect>(vertexFx, 0, effect);
	applyEffect(vertexFx, lastVertexFx);
	keepDrawn(cmd, view);
}

export function drawVertexRun(
	cmd: Readonly<Span<float32>>, blend: int32, rt: boolean, view: uint32, fbW: float32,
	fbH: float32, scopes: Readonly<Span<float32>>, scopeCount: int32,
	effects: Readonly<Span<float32>>, effectCount: int32, cpuVertices: Readonly<Span<float32>>,
	blocks: Readonly<Span<float32>>,
): void {
	const count: int32 = field(cmd, CMD_VERTEX_COUNT);
	if (count <= 0) { return; }
	const program: int32 = commandProgram(PROGRAM_VERTEX, cmd, 0);
	pipelineChanged(commandPipeline(cmd, program, rt, blend));
	const from: ReplaySources = replay.sources;
	startBindings(from.vertex, from.vertexBase, 0, 0, 0);
	applyRunBindings(cmd, program, view, blocks);
	ensureScissor(cmd, scopes, scopeCount, fbW, fbH);
	if (!drawsLikeLast(cmd, view, effects)) {
		applyVertexState(cmd, view, fbW, fbH, scopes, scopeCount, effects, effectCount);
	}
	applyShaderBlock(cmd, program, blocks);

	doorDraw(field(cmd, CMD_VERTEX_OFFSET), count, 1);
	frame.draws++;
	when (voidProfiler) {
		coverVertexRun(cmd, count, blend, view, fbW, fbH, scopes, scopeCount, cpuVertices);
	}
}
