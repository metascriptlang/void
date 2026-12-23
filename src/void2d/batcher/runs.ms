import {
	PassState, doorApplyPipeline, doorApplyUniformsOf, doorDraw, doorBeginColorPass, doorEndPass,
	doorPassState,
} from "../../gpu/doorGpu.ms";
import {
	CMD_KIND, CMD_BLEND, commandViewOf, CMD_ARG0, CMD_ARG1, CMD_RT_MODE, CMD_CLEAR_R, CMD_PIPELINE,
	CMD_SCOPE, COMMAND_FLOATS, NO_SCOPE, NO_SHADER,
} from "../commandFields";
import { CommandKind, Pipeline, Program2D, samplerIndex } from "../displayList";
import { zeroFloats } from "../zeros";
import { vec4f } from "../../shader/std";
import { uniformSize, writeUniform } from "../../shader/uniform";
import { BlurParams } from "../shader2d";
import { frame } from "./frame";
import { PIPELINE_SPRITE, KIND_DRAW, fail, field } from "./command";
import { device, pipelineAt } from "./deviceResources";
import { JoinPlan } from "./input";
import {
	PARAMS_SLOT, applyScissor, startBindings, bindSource, applyBindings, forgetScissor, resetBound,
} from "./bound";
import { drawSpriteRun, drawSpriteGroup } from "./spriteRun";
import { drawUiRun } from "./uiRun";
import { drawVertexRun } from "./vertexRun";

when (voidProfiler) {
	import { scissorMax } from "../coverage";
	import { covered } from "./covered";
}

const TARGET_PASS: int32 = PassState.Target as int32;
const KIND_SCISSOR: int32 = CommandKind.Scissor as int32;
const KIND_BLUR: int32 = CommandKind.Blur as int32;
const KIND_TARGET_BEGIN: int32 = CommandKind.TargetBegin as int32;
const KIND_TARGET_END: int32 = CommandKind.TargetEnd as int32;
const PIPELINE_UI: int32 = Pipeline.Ui as int32;
const PROGRAM_BLUR: int32 = Program2D.Blur as int32;
const BLUR_SAMPLER: int32 = samplerIndex(true, false);
const MAX_TARGET_DEPTH: int32 = 8;
const BLUR_PARAMS_FLOATS: int32 = uniformSize<BlurParams>() / 4;
const blurParams: float32[] = zeroFloats(BLUR_PARAMS_FLOATS);

function void2dBlur(srcView: uint32, dirX: float32, dirY: float32, blend: int32): void {
	doorApplyPipeline(pipelineAt(NO_SHADER, PROGRAM_BLUR, 1, blend));
	startBindings(device.fsQuad, 0, 0, 0, 0);
	bindSource(srcView, device.samplers[BLUR_SAMPLER]);
	applyBindings();
	const params: BlurParams = { dir: vec4f(dirX, dirY, 0.0, 0.0) };
	writeUniform<BlurParams>(blurParams, 0, params);
	doorApplyUniformsOf(PARAMS_SLOT, blurParams[0..BLUR_PARAMS_FLOATS]);
	doorDraw(0, 6, 1);
}

export function runCommands(
	commands: Readonly<Span<float32>>, commandCount: int32, plan: JoinPlan, first: int32,
	effects: Readonly<Span<float32>>, effectCount: int32, blocks: Readonly<Span<float32>>,
	scopes: Readonly<Span<float32>>, scopeCount: int32,
	cpuVertices: Readonly<Span<float32>>,
	cpuSprites: Readonly<Span<float32>>,
	cpuUi: Readonly<Span<uint32>>,
	startW: float32, startH: float32,
): void {
	let fbW: float32 = startW;
	let fbH: float32 = startH;
	let sizeStack: float32[16] = [
		0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0,
	];
	let sizeDepth: int32 = 0;
	const baseTarget: boolean = doorPassState() == TARGET_PASS;
	when (voidProfiler) {
		covered.swapchainPass = !baseTarget;
		if (covered.swapchainPass && fbW > 0.0 && fbH > 0.0) {
			const scale: float32 = frame.dpiScale;
			covered.swapchainPixels = scissorMax(fbW, scale) * scissorMax(fbH, scale);
		}
	}
	resetBound();
	let lastScope: int32 = NO_SCOPE;
	for (let i: int32 = 0; i < commandCount; i++) {
		const cmd: Readonly<Span<float32>> = commands[i * COMMAND_FLOATS..(i + 1) * COMMAND_FLOATS];
		const kind: int32 = field(cmd, CMD_KIND);
		const scope: int32 = field(cmd, CMD_SCOPE);
		if (scope != lastScope) {
			lastScope = scope;
			forgetScissor();
		}
		if (kind == KIND_SCISSOR) {
			applyScissor(cmd, scopes, scopeCount, fbW, fbH);
			continue;
		}
		if (kind == KIND_BLUR) {
			void2dBlur(commandViewOf(cmd), cmd[CMD_ARG0], cmd[CMD_ARG1], field(cmd, CMD_BLEND));
			resetBound();
			continue;
		}
		if (kind == KIND_TARGET_BEGIN) {
			if (sizeDepth >= MAX_TARGET_DEPTH) {
				fail(
					`void2d: a target list nested ${sizeDepth + 1} deep at replay, where its blocks ` +
					"are flat",
				);
			}
			sizeStack[sizeDepth * 2] = fbW;
			sizeStack[sizeDepth * 2 + 1] = fbH;
			sizeDepth++;
			fbW = cmd[CMD_ARG0];
			fbH = cmd[CMD_ARG1];
			when (voidProfiler) { covered.swapchainPass = false; }
			doorBeginColorPass(
				commandViewOf(cmd), cmd[CMD_CLEAR_R], cmd[CMD_CLEAR_R + 1], cmd[CMD_CLEAR_R + 2],
				cmd[CMD_CLEAR_R + 3],
			);
			resetBound();
			continue;
		}
		if (kind == KIND_TARGET_END) {
			doorEndPass();
			if (sizeDepth > 0) {
				sizeDepth--;
				fbW = sizeStack[sizeDepth * 2];
				fbH = sizeStack[sizeDepth * 2 + 1];
			}
			when (voidProfiler) { covered.swapchainPass = sizeDepth == 0 && !baseTarget; }
			resetBound();
			continue;
		}
		if (kind != KIND_DRAW) { continue; }

		const blend: int32 = field(cmd, CMD_BLEND);
		let view: uint32 = commandViewOf(cmd);
		if (view == 0) { view = device.whiteView; }
		const rt: boolean = baseTarget || cmd[CMD_RT_MODE] != 0.0;
		const pipeline: int32 = field(cmd, CMD_PIPELINE);
		if (pipeline == PIPELINE_SPRITE) {
			const at: int32 = first + i;
			if (at >= (plan.tableCount.length as int32)) {
				fail(`void2d: replay reached command ${at}, past the ${plan.tableCount.length} the frame planned`);
			}
			if (plan.tableCount[at] > 0) {
				const last: int32 = Math.min(plan.end[at] - first, commandCount - 1);
				drawSpriteGroup(
					commands, i, last, plan, at, blend, rt, fbW, fbH, scopes, scopeCount, cpuSprites,
					blocks,
				);
				i = last;
				continue;
			}
			drawSpriteRun(cmd, blend, rt, view, fbW, fbH, scopes, scopeCount, cpuSprites, blocks);
			continue;
		}
		if (pipeline == PIPELINE_UI) {
			drawUiRun(
				cmd, blend, rt, view, fbW, fbH, scopes, scopeCount, effects, effectCount, cpuUi, blocks,
			);
			continue;
		}
		drawVertexRun(
			cmd, blend, rt, view, fbW, fbH, scopes, scopeCount, effects, effectCount, cpuVertices,
			blocks,
		);
	}
}
