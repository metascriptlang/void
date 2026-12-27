import {
	PassState, doorApplyDepthRange, doorApplyPipeline, doorApplyUniformsOf, doorBeginColorPass, doorDraw, doorEndPass,
	doorPassState, doorScreenPass,
} from "../../gpu/doorGpu.ms";
import { NO_SCOPE, NO_SHADER, SCOPE_DEEP, SCOPE_DEPTH } from "../commandFields";
import { CommandKind, DrawCommand, Pipeline, Program2D, samplerIndex } from "../displayList";
import { zeroFloats } from "../zeros";
import { vec4f } from "../../shader/std";
import { uniformSize, writeUniform } from "../../shader/uniform";
import { BlurParams } from "../shader2d";
import { fail } from "./command";
import { frame } from "./frame";
import { device, pipelineAt } from "./deviceResources";
import { JoinPlan, RecordedFrame, ReplayPass, runScope } from "./input";
import { replayView } from "./joins";
import {
	PARAMS_SLOT, applyBindings, applyScissor, bindSource, forgetScissor, resetBound, startBindings,
} from "./bound";
import { drawSpriteGroup, drawSpriteRun } from "./spriteRun";
import { drawCover, drawUiRun, standUnderBoxes } from "./uiRun";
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

function beginTarget(cmd: DrawCommand): void {
	doorBeginColorPass(
		cmd.view, cmd.clear.r, cmd.clear.g, cmd.clear.b, cmd.clear.a,
	);
	resetBound();
}

function drawCommand(
	commands: Readonly<Span<DrawCommand>>, i: int32, commandCount: int32, plan: JoinPlan, first: int32,
	pass: ReplayPass, data: RecordedFrame, opening: int32,
): int32 {
	const cmd: DrawCommand = commands[i];
	match (cmd.pipeline) {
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
	cmd: DrawCommand, data: RecordedFrame, wasDeep: boolean,
): boolean {
	const at: int32 = runScope(cmd, data);
	if (at >= 0 && data.scopes[at + SCOPE_DEEP] != 0.0) {
		if (coveredFrame == frame.serial && coveredPass == doorScreenPass()) {
			fail("void2d: setDepth in a screen pass whose first scene skips what its boxes hide, " +
				"so the depth buffer is that scene's; leave setSkipsHidden off there");
		}
		doorApplyDepthRange(data.scopes[at + SCOPE_DEPTH], data.scopes[at + SCOPE_DEPTH]);
		return true;
	}
	if (wasDeep) { doorApplyDepthRange(0.0, 1.0); }
	return false;
}

// The screen pass whose depth buffer the covering boxes of its first scene fill.
let coveredPass: int64 = 0;
let coveredFrame: int32 = -1;

function drawCovers(
	commands: Readonly<Span<DrawCommand>>, pass: ReplayPass, data: RecordedFrame,
): void {
	coveredPass = doorScreenPass();
	coveredFrame = frame.serial;
	for (let nth: int32 = 0; nth < (data.covers.length as int32); nth++) {
		const cmd: DrawCommand = commands[data.covers[nth].command];
		drawCover(cmd, nth, pass, replayView(cmd), data);
	}
	standUnderBoxes(data.covers.length as int32);
}

export function runCommands(
	commands: Readonly<Span<DrawCommand>>, commandCount: int32, plan: JoinPlan, first: int32,
	data: RecordedFrame, width: float32, height: float32, opening: int32,
): void {
	const target: boolean = doorPassState() == (PassState.Target as int32);
	let pass: ReplayPass = {
		width, height, target, deep: false, covered: data.covers.length > 0,
	};
	let sizeStack: float32[16] = [
		0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0,
	];
	let sizeDepth: int32 = 0;
	when (voidProfiler) { coverPass(pass); }
	resetBound();
	if (pass.covered) { drawCovers(commands, pass, data); }
	let lastScope: int32 = NO_SCOPE;
	let drawnScope: int32 = NO_SCOPE;
	for (let i: int32 = 0; i < commandCount; i++) {
		const cmd: DrawCommand = commands[i];
		const scope: int32 = cmd.scope;
		if (scope != lastScope) {
			lastScope = scope;
			forgetScissor();
		}
		match (cmd.kind) {
			CommandKind.Draw => {
				if (scope != drawnScope) {
					drawnScope = scope;
					pass.deep = standAtDepth(cmd, data, pass.deep);
				}
				i = drawCommand(commands, i, commandCount, plan, first, pass, data, opening);
			},
			CommandKind.Scissor => { applyScissor(cmd, pass, data); },
			CommandKind.Blur => {
				void2dBlur(cmd.view, cmd.extent.x, cmd.extent.y, cmd.blend as int32);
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
				pass.width = cmd.extent.x;
				pass.height = cmd.extent.y;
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
	if (pass.deep || pass.covered) { doorApplyDepthRange(0.0, 1.0); }
}
