import { Homography2D, identityHomography } from "../homography";
import { BlendMode } from "../../gpu/state";
import {
	COMMAND_FLOATS, CMD_KIND, CMD_BREAK, CMD_VERTEX_OFFSET, CMD_VERTEX_COUNT, CMD_VIEW, CMD_BLEND,
	CMD_SAMPLER, SAMPLER_COUNT, CMD_EFFECT, CMD_CLIP_X, CMD_CLIP_Y, CMD_CLIP_W, CMD_CLIP_H,
	CMD_ARG0, CMD_ARG1, CMD_SHADER, CMD_SHADER_BLOCK, CMD_RT_MODE, CMD_PIPELINE,
	CMD_INSTANCE_OFFSET, CMD_INSTANCE_COUNT, CMD_CLIP_U_X, CMD_CLIP_U_Y, CMD_CLIP_U_MIN,
	CMD_CLIP_U_MAX, CMD_CLIP_V_X, CMD_CLIP_V_Y, CMD_CLIP_V_MIN, CMD_CLIP_V_MAX, CMD_VIEW_HIGH,
	CMD_SCOPE, CMD_CLIP_ROUND_U, CMD_CLIP_ROUND_V, CMD_CLIP_RADII, CMD_HOMOGRAPHY,
} from "../commandFields";
import { copyFloats } from "../wordCopy";
import { CommandKind, BreakReason, Pipeline } from "./kinds";
import { NO_EFFECT } from "./rowFields";
import { RoundClip, NO_ROUND_CLIP, Clip, NO_CLIP } from "./records";
import { resetContext, activeContext } from "./context";
import { growTo } from "./grow";
import { commandCount, commandField, commandView, drawCommandCount } from "./streamReads";
import { Program2D, pipelineSlot, wantPipelineSlot, wantPipeline } from "./pipelineSlots";
import { ImageViewId } from "../../gpu/handles";

function commandSlot(): int32 {
	if (!activeContext.limited || activeContext.commandTotal < activeContext.limit.commands) {
		return activeContext.commandTotal;
	}
	const at: int32 = activeContext.spill.commands;
	activeContext.spill = { ...activeContext.spill, commands: at + 1 };
	return at;
}

export function writeView(base: int32, view: ImageViewId): void {
	activeContext.commands[base + CMD_VIEW] = (view & 0xFFFF) as float32;
	activeContext.commands[base + CMD_VIEW_HIGH] = (view >> 16) as float32;
}

function writeShader(base: int32): void {
	activeContext.commands[base + CMD_SHADER] = activeContext.curShader as float32;
	activeContext.commands[base + CMD_SHADER_BLOCK] = activeContext.curBlock as float32;
}

export function startCommand(kind: CommandKind, reason: BreakReason): int32 {
	return startCommandUnder(kind, reason, activeContext.clip);
}

// A rect clip with no rotated edges and no rounded corners, which each UI instance's clip
// lane carries whole.
export function instanceClipped(c: Clip): boolean {
	const r: RoundClip = c.round;
	return c.uMax <= c.uMin
		&& r.topLeft <= 0.0 && r.topRight <= 0.0 && r.bottomRight <= 0.0 && r.bottomLeft <= 0.0;
}

// A UI run's instances cut themselves to an instance-clipped rect, so its scissor stays open
// and rect Masks inside one run share a command.
function scissorClipFor(pipeline: Pipeline): Clip {
	const c: Clip = activeContext.clip;
	return pipeline == Pipeline.Ui && instanceClipped(c) ? NO_CLIP : c;
}

const commandStart: float32[] = new Array(COMMAND_FLOATS);

function startCommandUnder(kind: CommandKind, reason: BreakReason, clip: Clip): int32 {
	const base: int32 = commandSlot() * COMMAND_FLOATS;
	growTo(activeContext.commands, base + COMMAND_FLOATS);
	commandStart[CMD_KIND] = (kind as int32) as float32;
	commandStart[CMD_EFFECT] = NO_EFFECT as float32;
	commandStart[CMD_BREAK] = (reason as int32) as float32;
	commandStart[CMD_CLIP_X] = clip.x;
	commandStart[CMD_CLIP_Y] = clip.y;
	commandStart[CMD_CLIP_W] = clip.w;
	commandStart[CMD_CLIP_H] = clip.h;
	commandStart[CMD_CLIP_U_X] = clip.ux;
	commandStart[CMD_CLIP_U_Y] = clip.uy;
	commandStart[CMD_CLIP_U_MIN] = clip.uMin;
	commandStart[CMD_CLIP_U_MAX] = clip.uMax;
	commandStart[CMD_CLIP_V_X] = clip.vx;
	commandStart[CMD_CLIP_V_Y] = clip.vy;
	commandStart[CMD_CLIP_V_MIN] = clip.vMin;
	commandStart[CMD_CLIP_V_MAX] = clip.vMax;
	const round: RoundClip = clip.round;
	commandStart[CMD_CLIP_ROUND_U] = round.ux;
	commandStart[CMD_CLIP_ROUND_U + 1] = round.uy;
	commandStart[CMD_CLIP_ROUND_U + 2] = round.uOffset;
	commandStart[CMD_CLIP_ROUND_U + 3] = round.uHalf;
	commandStart[CMD_CLIP_ROUND_V] = round.vx;
	commandStart[CMD_CLIP_ROUND_V + 1] = round.vy;
	commandStart[CMD_CLIP_ROUND_V + 2] = round.vOffset;
	commandStart[CMD_CLIP_ROUND_V + 3] = round.vHalf;
	commandStart[CMD_CLIP_RADII] = round.topLeft;
	commandStart[CMD_CLIP_RADII + 1] = round.topRight;
	commandStart[CMD_CLIP_RADII + 2] = round.bottomRight;
	commandStart[CMD_CLIP_RADII + 3] = round.bottomLeft;
	commandStart[CMD_RT_MODE] = activeContext.renderTargetScale;
	commandStart[CMD_SCOPE] = activeContext.scopeNow as float32;
	copyFloats(activeContext.commands, base, commandStart, 0, COMMAND_FLOATS);
	activeContext.commandTotal = activeContext.commandTotal + 1;
	return base;
}

// smooth * 2 + tileWrap. One function, because a packing that is open-coded in the emitter
// and re-derived in a test is a packing with two definitions.
export function samplerIndex(smooth: boolean, tileWrap: boolean): int32 {
	return (smooth ? 2 : 0) + (tileWrap ? 1 : 0);
}

export function recordDraw(
	reason: BreakReason,
	vertexOffset: int32,
	count: int32,
	view: ImageViewId,
	blend: BlendMode,
	sampler: int32,
	effectIndex: int32,
): void {
	recordProjectiveDraw(
		reason, vertexOffset, count, view, blend, sampler, effectIndex, identityHomography());
}

// A vertex run whose vertices are points of a plane `m` maps to the pass. An affine `m` must be
// applied to the vertices instead, because the command keeps only a projective one.
export function recordProjectiveDraw(
	reason: BreakReason,
	vertexOffset: int32,
	count: int32,
	view: ImageViewId,
	blend: BlendMode,
	sampler: int32,
	effectIndex: int32,
	m: Homography2D,
): void {
	const base: int32 = startCommand(CommandKind.Draw, reason);
	if (m.g != 0.0 || m.h != 0.0) {
		const at: int32 = base + CMD_HOMOGRAPHY;
		activeContext.commands[at] = m.a;
		activeContext.commands[at + 1] = m.b;
		activeContext.commands[at + 2] = m.c;
		activeContext.commands[at + 3] = m.d;
		activeContext.commands[at + 4] = m.tx;
		activeContext.commands[at + 5] = m.ty;
		activeContext.commands[at + 6] = m.g;
		activeContext.commands[at + 7] = m.h;
		activeContext.commands[at + 8] = m.i;
	}
	activeContext.commands[base + CMD_VERTEX_OFFSET] = vertexOffset as float32;
	activeContext.commands[base + CMD_VERTEX_COUNT] = count as float32;
	writeView(base, view);
	activeContext.commands[base + CMD_BLEND] = (blend as int32) as float32;
	activeContext.commands[base + CMD_SAMPLER] = sampler as float32;
	activeContext.commands[base + CMD_EFFECT] = effectIndex as float32;
	writeShader(base);
	wantPipeline(Program2D.Vertex, base);
}

// A run of unified-UI instances. Same shape as a sprite run - an instance range and a zero
// vertex count - because a third pipeline needs no new machinery, only its own record
// function and its own branch in the replay. What differs is the stream the offset indexes
// and the program the replay binds, and CMD_PIPELINE is what says which.
export function recordUiDraw(
	reason: BreakReason,
	instanceOffset: int32,
	count: int32,
	view: ImageViewId,
	blend: BlendMode,
	sampler: int32,
	effect: int32,
): void {
	const base: int32 = startCommandUnder(CommandKind.Draw, reason, scissorClipFor(Pipeline.Ui));
	activeContext.commands[base + CMD_PIPELINE] = (Pipeline.Ui as int32) as float32;
	activeContext.commands[base + CMD_INSTANCE_OFFSET] = instanceOffset as float32;
	activeContext.commands[base + CMD_INSTANCE_COUNT] = count as float32;
	activeContext.commands[base + CMD_VERTEX_COUNT] = 0.0;
	writeView(base, view);
	activeContext.commands[base + CMD_BLEND] = (blend as int32) as float32;
	activeContext.commands[base + CMD_SAMPLER] = sampler as float32;
	activeContext.commands[base + CMD_EFFECT] = effect as float32;
	writeShader(base);
	wantPipeline(Program2D.Ui, base);
}

// A run of instanced sprites. It carries an instance range and a vertex count of zero; the
// replay branches on CMD_PIPELINE before it looks at the vertex count, which is what stops
// a zero there from silently dropping the run.
export function recordSpriteDraw(
	reason: BreakReason,
	instanceOffset: int32,
	count: int32,
	view: ImageViewId,
	blend: BlendMode,
	sampler: int32,
): void {
	const base: int32 = startCommand(CommandKind.Draw, reason);
	activeContext.commands[base + CMD_PIPELINE] = (Pipeline.Sprite as int32) as float32;
	activeContext.commands[base + CMD_INSTANCE_OFFSET] = instanceOffset as float32;
	activeContext.commands[base + CMD_INSTANCE_COUNT] = count as float32;
	activeContext.commands[base + CMD_VERTEX_COUNT] = 0.0;
	writeView(base, view);
	activeContext.commands[base + CMD_BLEND] = (blend as int32) as float32;
	activeContext.commands[base + CMD_SAMPLER] = sampler as float32;
	activeContext.commands[base + CMD_EFFECT] = NO_EFFECT as float32;
	writeShader(base);
	wantPipeline(Program2D.Sprite, base);
}

// The clip the replay should be under from here on. The rect is a coarse hardware scissor;
// the two projection intervals are the exact four edges of a rotated Mask, and the round
// shape the corners of a rounded one.
export function recordClip(next: Clip): void {
	if (activeContext.clipRecorded && next == activeContext.clip) { return; }
	activeContext.clip = next;
	restateClip();
}

// The scissor command for the run about to open, in the form that run's own draw will carry.
export function restateClip(): void {
	activeContext.clipRecorded = true;
	startCommandUnder(
		CommandKind.Scissor, BreakReason.Clip, scissorClipFor(activeContext.curPipeline),
	);
}

// Whether a pipeline change moves the scissor a recorded draw would leave behind.
export function scissorFormsDiffer(from: Pipeline, to: Pipeline): boolean {
	return scissorClipFor(from) != scissorClipFor(to);
}

export function recordBlur(view: ImageViewId, dirX: float32, dirY: float32): void {
	const base: int32 = startCommand(CommandKind.Blur, BreakReason.Barrier);
	writeView(base, view);
	activeContext.commands[base + CMD_ARG0] = dirX;
	activeContext.commands[base + CMD_ARG1] = dirY;
	activeContext.commands[base + CMD_BLEND] = (BlendMode.None as int32) as float32;
	wantPipelineSlot(pipelineSlot(Program2D.Blur as int32, 1, BlendMode.None as int32));
}

test "a draw command carries its range and its reason" {
	resetContext();
	recordDraw(
		BreakReason.View, 12, 6, 3 as ImageViewId, BlendMode.Add, samplerIndex(false, true),
		NO_EFFECT,
	);
	assert commandCount() == 1;
	assert (commandField(0, CMD_KIND) as int32) == (CommandKind.Draw as int32);
	assert (commandField(0, CMD_BREAK) as int32) == (BreakReason.View as int32);
	assert (commandField(0, CMD_VERTEX_OFFSET) as int32) == 12;
	assert (commandField(0, CMD_VERTEX_COUNT) as int32) == 6;
	assert commandView(0) == (3 as ImageViewId);
	assert (commandField(0, CMD_BLEND) as int32) == (BlendMode.Add as int32);
	assert (commandField(0, CMD_SAMPLER) as int32) == 1;
	assert (commandField(0, CMD_EFFECT) as int32) == NO_EFFECT;
}

test "the sampler index packs smooth and tileWrap into the four combinations" {
	assert samplerIndex(false, false) == 0;
	assert samplerIndex(false, true) == 1;
	assert samplerIndex(true, false) == 2;
	assert samplerIndex(true, true) == 3;
	// Every combination is a distinct slot, and there are exactly as many as batcher.c makes.
	assert samplerIndex(true, true) + 1 == SAMPLER_COUNT;
}

test "recording the same clip twice records one scissor" {
	resetContext();
	recordClip({ ...NO_CLIP, w: 10.0, h: 10.0 });
	recordClip({ ...NO_CLIP, w: 10.0, h: 10.0 });
	assert commandCount() == 1;
	recordClip({ ...NO_CLIP, x: 1.0, w: 10.0, h: 10.0 });
	assert commandCount() == 2;
}

test "a draw inherits the clip that was recorded before it" {
	resetContext();
	recordClip({
		x: 4.0, y: 5.0, w: 6.0, h: 7.0,
		ux: 1.0, uy: 0.0, uMin: 4.0, uMax: 10.0,
		vx: 0.0, vy: 1.0, vMin: 5.0, vMax: 12.0,
		round: { ...NO_ROUND_CLIP, uHalf: 3.0, vHalf: 3.5, bottomLeft: 2.0 },
	});
	recordDraw(
		BreakReason.First, 0, 6, 1 as ImageViewId, BlendMode.Alpha, samplerIndex(true, false),
		NO_EFFECT,
	);
	assert commandField(1, CMD_CLIP_X) == 4.0;
	assert commandField(1, CMD_CLIP_Y) == 5.0;
	assert commandField(1, CMD_CLIP_W) == 6.0;
	assert commandField(1, CMD_CLIP_H) == 7.0;
	assert commandField(1, CMD_CLIP_U_X) == 1.0;
	assert commandField(1, CMD_CLIP_U_MIN) == 4.0;
	assert commandField(1, CMD_CLIP_V_Y) == 1.0;
	assert commandField(1, CMD_CLIP_V_MAX) == 12.0;
	assert commandField(1, CMD_CLIP_ROUND_U + 3) == 3.0;
	assert commandField(1, CMD_CLIP_ROUND_V + 3) == 3.5;
	assert commandField(1, CMD_CLIP_RADII + 3) == 2.0;
}

test "drawCommandCount counts draws and not scissors" {
	resetContext();
	recordClip({ ...NO_CLIP, w: 8.0, h: 8.0 });
	recordDraw(
		BreakReason.First, 0, 6, 1 as ImageViewId, BlendMode.Alpha, samplerIndex(true, false),
		NO_EFFECT,
	);
	recordDraw(
		BreakReason.View, 6, 6, 2 as ImageViewId, BlendMode.Alpha, samplerIndex(true, false),
		NO_EFFECT,
	);
	assert commandCount() == 3;
	assert drawCommandCount() == 2;
}
