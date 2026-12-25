import {
	PassState, doorApplyDepthRange, doorApplyPipeline, doorApplyUniformsOf, doorBeginColorPass, doorDraw, doorEndPass,
	doorPassState,
} from "../../gpu/doorGpu.ms";
import {
	CMD_ARG0, CMD_ARG1, CMD_BLEND, CMD_CLEAR_R, CMD_KIND, CMD_PIPELINE, CMD_SCOPE, COMMAND_FLOATS,
	NO_SCOPE, NO_SHADER, SCOPE_DEEP, SCOPE_DEPTH, commandViewOf,
} from "../commandFields";
import { CommandKind, Pipeline, Program2D, samplerIndex } from "../displayList";
import { zeroFloats } from "../zeros";
import { vec4f } from "../../shader/std";
import { uniformSize, writeUniform } from "../../shader/uniform";
import { BlurParams } from "../shader2d";
import { fail, field } from "./command";
import { device, pipelineAt } from "./deviceResources";
import { JoinPlan, RecordedFrame, ReplayPass, runScope } from "./input";
import { replayView } from "./joins";
import {
	PARAMS_SLOT, applyBindings, applyScissor, bindSource, forgetScissor, resetBound, startBindings,
} from "./bound";
import { drawSpriteGroup, drawSpriteRun } from "./spriteRun";
import { drawUiRun } from "./uiRun";
import { drawVertexRun } from "./vertexRun";
import { ImageViewId, NO_BUFFER } from "../../gpu/handles";

when (voidProfiler) {
	import { coverPass, covered } from "./covered";
}

const BLUR_SAMPLER: int32 = samplerIndex(true, false);
const MAX_TARGET_DEPTH: int32 = 8;
const BLUR_PARAMS_FLOATS: int32 = uniformSize<BlurParams>() / 4;
const blurParams: float32[] = zeroFloats(BLUR_PARAMS_FLOATS);

function void2dBlur(srcView: ImageViewId, dirX: float32, dirY: float32, blend: int32): void {
	doorApplyPipeline(pipelineAt(NO_SHADER, Program2D.Blur as int32, 1, blend));
	startBindings(device.fsQuad, 0, NO_BUFFER, 0, NO_BUFFER);
	bindSource(srcView, device.samplers[BLUR_SAMPLER]);
	applyBindings();
	const params: BlurParams = { dir: vec4f(dirX, dirY, 0.0, 0.0) };
	writeUniform<BlurParams>(blurParams, 0, params);
	doorApplyUniformsOf(PARAMS_SLOT, blurParams[0..BLUR_PARAMS_FLOATS]);
	doorDraw(0, 6, 1);
}

function beginTarget(cmd: Readonly<Span<float32>>): void {
	doorBeginColorPass(
		commandViewOf(cmd), cmd[CMD_CLEAR_R], cmd[CMD_CLEAR_R + 1], cmd[CMD_CLEAR_R + 2],
		cmd[CMD_CLEAR_R + 3],
	);
	resetBound();
}

function drawCommand(
	commands: Readonly<Span<float32>>, i: int32, commandCount: int32, plan: JoinPlan, first: int32,
	pass: ReplayPass, data: RecordedFrame, opening: int32,
): int32 {
	const cmd: Readonly<Span<float32>> = commands[i * COMMAND_FLOATS..(i + 1) * COMMAND_FLOATS];
	match (field(cmd, CMD_PIPELINE) as Pipeline) {
		Pipeline.Ui => { drawUiRun(cmd, pass, replayView(cmd), data, first + i == 0 ? opening : 0); },
		Pipeline.Vertex => { drawVertexRun(cmd, pass, replayView(cmd), data); },
		Pipeline.Sprite => {
			const at: int32 = first + i;
			const planned: int32 = plan.tableCount.length as int32;
			if (at >= planned) {
				fail(`void2d: replay reached command ${at}, past the ${planned} the frame planned`);
			}
			if (plan.tableCount[at] > 0) {
				const last: int32 = Math.min(plan.end[at] - first, commandCount - 1);
				const table: int32 = plan.tableAt[at];
				drawSpriteGroup(
					commands, i, last, plan.views[table..table + plan.tableCount[at]], pass, data,
				);
				return last;
			}
			drawSpriteRun(cmd, pass, replayView(cmd), data);
		},
	}
	return i;
}

function standAtDepth(
	cmd: Readonly<Span<float32>>, data: RecordedFrame, wasDeep: boolean,
): boolean {
	const at: int32 = runScope(cmd, data);
	if (at >= 0 && data.scopes[at + SCOPE_DEEP] != 0.0) {
		doorApplyDepthRange(data.scopes[at + SCOPE_DEPTH], data.scopes[at + SCOPE_DEPTH]);
		return true;
	}
	if (wasDeep) { doorApplyDepthRange(0.0, 1.0); }
	return false;
}

export function runCommands(
	commands: Readonly<Span<float32>>, commandCount: int32, plan: JoinPlan, first: int32,
	data: RecordedFrame, width: float32, height: float32, opening: int32,
): void {
	const target: boolean = doorPassState() == (PassState.Target as int32);
	let pass: ReplayPass = { width, height, target, deep: false };
	let sizeStack: float32[16] = [
		0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0,
	];
	let sizeDepth: int32 = 0;
	when (voidProfiler) { coverPass(pass); }
	resetBound();
	let lastScope: int32 = NO_SCOPE;
	let drawnScope: int32 = NO_SCOPE;
	for (let i: int32 = 0; i < commandCount; i++) {
		const cmd: Readonly<Span<float32>> = commands[i * COMMAND_FLOATS..(i + 1) * COMMAND_FLOATS];
		const scope: int32 = field(cmd, CMD_SCOPE);
		if (scope != lastScope) {
			lastScope = scope;
			forgetScissor();
		}
		match (field(cmd, CMD_KIND) as CommandKind) {
			CommandKind.Draw => {
				if (scope != drawnScope) {
					drawnScope = scope;
					pass.deep = standAtDepth(cmd, data, pass.deep);
				}
				i = drawCommand(commands, i, commandCount, plan, first, pass, data, opening);
			},
			CommandKind.Scissor => { applyScissor(cmd, pass, data); },
			CommandKind.Blur => {
				void2dBlur(commandViewOf(cmd), cmd[CMD_ARG0], cmd[CMD_ARG1], field(cmd, CMD_BLEND));
				resetBound();
			},
			CommandKind.TargetBegin => {
				if (sizeDepth >= MAX_TARGET_DEPTH) {
					fail(
						`void2d: a target list nested ${sizeDepth + 1} deep at replay, where its ` +
						"blocks are flat",
					);
				}
				sizeStack[sizeDepth * 2] = pass.width;
				sizeStack[sizeDepth * 2 + 1] = pass.height;
				sizeDepth++;
				pass.width = cmd[CMD_ARG0];
				pass.height = cmd[CMD_ARG1];
				when (voidProfiler) { covered.swapchainPass = false; }
				beginTarget(cmd);
			},
			CommandKind.TargetEnd => {
				doorEndPass();
				if (sizeDepth > 0) {
					sizeDepth--;
					pass.width = sizeStack[sizeDepth * 2];
					pass.height = sizeStack[sizeDepth * 2 + 1];
				}
				when (voidProfiler) { covered.swapchainPass = sizeDepth == 0 && !pass.target; }
				resetBound();
			},
		}
	}
	if (pass.deep) { doorApplyDepthRange(0.0, 1.0); }
}
