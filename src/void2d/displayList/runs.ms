import { BlendMode } from "../../gpu/state";
import { ImageViewId } from "../../gpu/handles";
import { floatsMatch } from "../wordCopy";
import { CommandKind, BreakReason, Pipeline } from "./kinds";
import { SHADER_BLOCK_FLOATS } from "./rowFields";
import { Clip, DrawCommand, NO_COMMAND } from "./records";
import { activeContext } from "./context";
import {
	Program2D, wantedPipelines, commandPipelineSlot, commandTarget, wantPipelineSlot,
} from "./pipelineSlots";

let noJoinShaders: Vec<boolean> = [];

export function refuseSpriteJoin(shader: int32): void {
	while ((noJoinShaders.length as int32) <= shader) { noJoinShaders.push(false); }
	noJoinShaders[shader] = true;
}

// Whether two draws ask for the same pipeline, bindings and uniforms, leaving out the view, the
// shader parameters' row and the range drawn.
function sameState(a: DrawCommand, b: DrawCommand): boolean {
	return a.kind == CommandKind.Draw && b.kind == CommandKind.Draw && a.pipeline == b.pipeline &&
		a.blend == b.blend && a.sampler == b.sampler && a.effect == b.effect &&
		a.shader == b.shader && a.scope == b.scope && a.targetScale == b.targetScale &&
		a.clip == b.clip && a.homography == b.homography;
}

// Two draws can be one when nothing but why they started, which records they draw and which row
// holds equal shader parameters tells them apart.
export function sameRun(a: DrawCommand, b: DrawCommand): boolean {
	return a.view == b.view && sameState(a, b) && sameBlockRow(a.block, b.block);
}

function sameBlockRow(a: int32, b: int32): boolean {
	return a == b || floatsMatch(activeContext.blocks, a * SHADER_BLOCK_FLOATS,
		activeContext.blocks, b * SHADER_BLOCK_FLOATS, SHADER_BLOCK_FLOATS);
}

export function breakBetween(prev: DrawCommand, next: DrawCommand): BreakReason {
	if (prev.pipeline != next.pipeline) { return BreakReason.Pipeline; }
	if (prev.view != next.view) { return BreakReason.View; }
	if (prev.blend != next.blend) { return BreakReason.Blend; }
	if (prev.sampler != next.sampler) { return BreakReason.Sampler; }
	if (prev.shader != next.shader || !sameBlockRow(prev.block, next.block)) {
		return BreakReason.Shader;
	}
	if (prev.homography != next.homography) { return BreakReason.Projection; }
	return next.reason;
}

// Two sprite runs in a row that differ only in their view and whose instances are adjacent draw
// as one spriteMulti draw, PixiJS's Batcher.break over runs instead of elements: every other
// field, clip and scope included, must match, so the joined draw keeps painter's order.
export function spriteRunsJoin(a: DrawCommand, b: DrawCommand): boolean {
	if (a.pipeline != Pipeline.Sprite || a.first + a.count != b.first || a.block != b.block) {
		return false;
	}
	if (a.shader < (noJoinShaders.length as int32) && noJoinShaders[a.shader]) { return false; }
	return sameState(a, b);
}

// Wants the spriteMulti pipeline of every joined pair, on its recorded target or on `target`
// when it is 0 or 1.
export function wantJoinedSprites(
	cmds: Readonly<Span<DrawCommand>>, count: int32, target: int32,
): void {
	for (let i: int32 = 1; i < count; i++) {
		const cmd: DrawCommand = cmds[i];
		if (cmd.kind != CommandKind.Draw || cmd.pipeline != Pipeline.Sprite) { continue; }
		const on: int32 = target >= 0 ? target : commandTarget(cmd);
		const slot: int32 = commandPipelineSlot(Program2D.SpriteMulti as int32, cmd, on);
		const wanted: boolean = slot < (wantedPipelines.length as int32) && wantedPipelines[slot];
		if (wanted || !spriteRunsJoin(cmds[i - 1], cmd)) { continue; }
		wantPipelineSlot(slot);
	}
}

test "two draws make one run only when every field but the reason, the range and the view agrees" {
	const drawn: DrawCommand = { ...NO_COMMAND, pipeline: Pipeline.Sprite, count: 1 };
	const next: DrawCommand = { ...drawn, reason: BreakReason.View, first: 1 };
	assert sameRun(drawn, next) && spriteRunsJoin(drawn, next);
	const clip: Clip = drawn.clip;
	const apart: DrawCommand[] = [
		{ ...next, kind: CommandKind.Scissor }, { ...next, pipeline: Pipeline.Ui },
		{ ...next, blend: BlendMode.Add }, { ...next, sampler: 1 }, { ...next, effect: 0 },
		{ ...next, shader: 1 }, { ...next, scope: 0 }, { ...next, targetScale: 1.0 },
		{ ...next, clip: { ...clip, x: 1.0 } }, { ...next, clip: { ...clip, vMax: 1.0 } },
		{ ...next, clip: { ...clip, round: { ...clip.round, bottomLeft: 1.0 } } },
		{ ...next, homography: { ...drawn.homography, h: 0.5 } },
	];
	for (const other of apart) {
		assert !sameRun(drawn, other);
		assert !spriteRunsJoin(drawn, other);
	}
	const otherView: DrawCommand = { ...next, view: 7 as ImageViewId };
	assert !sameRun(drawn, otherView) && spriteRunsJoin(drawn, otherView);
	assert !spriteRunsJoin(drawn, { ...next, first: 2 });
}
