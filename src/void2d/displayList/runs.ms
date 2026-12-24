import {
	COMMAND_FLOATS, CMD_KIND, CMD_BREAK, CMD_VERTEX_OFFSET, CMD_VERTEX_COUNT, CMD_VIEW, CMD_BLEND,
	CMD_SAMPLER, CMD_SHADER, CMD_SHADER_BLOCK, CMD_RT_MODE, CMD_PIPELINE, CMD_INSTANCE_OFFSET,
	CMD_INSTANCE_COUNT, CMD_VIEW_HIGH, CMD_HOMOGRAPHY,
} from "../commandFields";
import { floatsMatch } from "../wordCopy";
import { CommandKind, BreakReason, Pipeline } from "./kinds";
import { SHADER_BLOCK_FLOATS } from "./rowFields";
import { activeContext } from "./context";
import { Program2D, wantedPipelines, commandPipelineSlot, wantPipelineSlot } from "./pipelineSlots";

let noJoinShaders: Vec<boolean> = [];

export function refuseSpriteJoin(shader: int32): void {
	while ((noJoinShaders.length as int32) <= shader) { noJoinShaders.push(false); }
	noJoinShaders[shader] = true;
}

@inline export function isDraw(cmds: Readonly<Span<float32>>, base: int32): boolean {
	return (cmds[base + CMD_KIND] as int32) == (CommandKind.Draw as int32);
}

@inline export function pipelineAt(cmds: Readonly<Span<float32>>, base: int32): Pipeline {
	return (cmds[base + CMD_PIPELINE] as int32) as Pipeline;
}

@inline export function offsetField(cmds: Readonly<Span<float32>>, base: int32): int32 {
	return pipelineAt(cmds, base) == Pipeline.Vertex ? CMD_VERTEX_OFFSET : CMD_INSTANCE_OFFSET;
}

@inline export function countField(cmds: Readonly<Span<float32>>, base: int32): int32 {
	return pipelineAt(cmds, base) == Pipeline.Vertex ? CMD_VERTEX_COUNT : CMD_INSTANCE_COUNT;
}

export function runOffset(cmds: Readonly<Span<float32>>, base: int32): int32 {
	return cmds[base + offsetField(cmds, base)] as int32;
}

export function runCount(cmds: Readonly<Span<float32>>, base: int32): int32 {
	return cmds[base + countField(cmds, base)] as int32;
}

// Two draws can be one when nothing but why they started, which records they draw and which row
// holds equal shader parameters tells them apart, so a field added to the command counts.
export function sameRun(
	a: Readonly<Span<float32>>, ab: int32, b: Readonly<Span<float32>>, bb: int32,
): boolean {
	return isDraw(a, ab) && isDraw(b, bb) &&
		fieldsMatch(a, ab, b, bb, CMD_VIEW, CMD_SHADER_BLOCK) &&
		fieldsMatch(a, ab, b, bb, CMD_SHADER_BLOCK + 1, CMD_INSTANCE_OFFSET) &&
		fieldsMatch(a, ab, b, bb, CMD_INSTANCE_COUNT + 1, COMMAND_FLOATS) &&
		sameBlockRow(a[ab + CMD_SHADER_BLOCK] as int32, b[bb + CMD_SHADER_BLOCK] as int32);
}

function fieldsMatch(
	a: Readonly<Span<float32>>, ab: int32, b: Readonly<Span<float32>>, bb: int32, from: int32,
	to: int32,
): boolean {
	return floatsMatch(a, ab + from, b, bb + from, to - from);
}

function sameBlockRow(a: int32, b: int32): boolean {
	return a == b || floatsMatch(activeContext.blocks, a * SHADER_BLOCK_FLOATS,
		activeContext.blocks, b * SHADER_BLOCK_FLOATS, SHADER_BLOCK_FLOATS);
}

export function breakBetween(
	prev: Readonly<Span<float32>>, pb: int32, next: Readonly<Span<float32>>, nb: int32,
): float32 {
	if (prev[pb + CMD_PIPELINE] != next[nb + CMD_PIPELINE]) {
		return (BreakReason.Pipeline as int32) as float32;
	}
	if (prev[pb + CMD_VIEW] != next[nb + CMD_VIEW] ||
			prev[pb + CMD_VIEW_HIGH] != next[nb + CMD_VIEW_HIGH]) {
		return (BreakReason.View as int32) as float32;
	}
	if (prev[pb + CMD_BLEND] != next[nb + CMD_BLEND]) {
		return (BreakReason.Blend as int32) as float32;
	}
	if (prev[pb + CMD_SAMPLER] != next[nb + CMD_SAMPLER]) {
		return (BreakReason.Sampler as int32) as float32;
	}
	if (!fieldsMatch(prev, pb, next, nb, CMD_SHADER, CMD_SHADER_BLOCK) ||
			!sameBlockRow(
				prev[pb + CMD_SHADER_BLOCK] as int32, next[nb + CMD_SHADER_BLOCK] as int32)) {
		return (BreakReason.Shader as int32) as float32;
	}
	if (!fieldsMatch(prev, pb, next, nb, CMD_HOMOGRAPHY, COMMAND_FLOATS)) {
		return (BreakReason.Projection as int32) as float32;
	}
	return next[nb + CMD_BREAK];
}

// Two sprite runs in a row that differ only in their view and whose instances are adjacent draw
// as one spriteMulti draw, PixiJS's Batcher.break over runs instead of elements: every other
// field, clip and scope included, must match, so the joined draw keeps painter's order.
export function spriteRunsJoin(cmds: Readonly<Span<float32>>, a: int32, b: int32): boolean {
	if (!isDraw(cmds, a) || !isDraw(cmds, b) || pipelineAt(cmds, a) != Pipeline.Sprite ||
		pipelineAt(cmds, b) != Pipeline.Sprite) {
		return false;
	}
	const shader: int32 = cmds[a + CMD_SHADER] as int32;
	if (shader < (noJoinShaders.length as int32) && noJoinShaders[shader]) { return false; }
	if (cmds[a + CMD_INSTANCE_OFFSET] + cmds[a + CMD_INSTANCE_COUNT] !=
			cmds[b + CMD_INSTANCE_OFFSET]) {
		return false;
	}
	return fieldsMatch(cmds, a, cmds, b, CMD_KIND, CMD_BREAK) &&
		fieldsMatch(cmds, a, cmds, b, CMD_BREAK + 1, CMD_VIEW) &&
		fieldsMatch(cmds, a, cmds, b, CMD_VIEW + 1, CMD_INSTANCE_OFFSET) &&
		fieldsMatch(cmds, a, cmds, b, CMD_INSTANCE_COUNT + 1, CMD_VIEW_HIGH) &&
		fieldsMatch(cmds, a, cmds, b, CMD_VIEW_HIGH + 1, COMMAND_FLOATS);
}

// Wants the spriteMulti pipeline of every joined pair, on its recorded target or on `target`
// when it is 0 or 1.
export function wantJoinedSprites(
	cmds: Readonly<Span<float32>>, count: int32, target: int32,
): void {
	for (let i: int32 = 1; i < count; i++) {
		const base: int32 = i * COMMAND_FLOATS;
		if (!isDraw(cmds, base) || pipelineAt(cmds, base) != Pipeline.Sprite) { continue; }
		const on: int32 = target >= 0 ? target : (cmds[base + CMD_RT_MODE] != 0.0 ? 1 : 0);
		const slot: int32 = commandPipelineSlot(Program2D.SpriteMulti as int32, cmds, base, on);
		const wanted: boolean = slot < (wantedPipelines.length as int32) && wantedPipelines[slot];
		if (wanted || !spriteRunsJoin(cmds, base - COMMAND_FLOATS, base)) { continue; }
		wantPipelineSlot(slot);
	}
}

test "spriteRunsJoin's ranges skip exactly break, view, view high and the instance range" {
	assert CMD_KIND == 0 && CMD_KIND < CMD_BREAK && CMD_BREAK < CMD_VIEW;
	assert CMD_VIEW < CMD_INSTANCE_OFFSET && CMD_INSTANCE_COUNT == CMD_INSTANCE_OFFSET + 1;
	assert CMD_INSTANCE_COUNT < CMD_VIEW_HIGH && CMD_VIEW_HIGH < COMMAND_FLOATS;
}
