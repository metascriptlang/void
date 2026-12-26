import { Color, Vec2, rgba, vec2 } from "../types";
import { Homography2D, identityHomography } from "../homography";
import { BlendMode } from "../../gpu/state";
import { NO_SHADER, SAMPLER_COUNT } from "../commandFields";
import { CommandKind, BreakReason, Pipeline } from "./kinds";
import { NO_EFFECT } from "./rowFields";
import { RoundClip, NO_ROUND_CLIP, Clip, NO_CLIP, DrawCommand } from "./records";
import { resetContext, activeContext } from "./context";
import { growCommands } from "./grow";
import { commandAt, commandCount, drawCommandCount } from "./streamReads";
import { Program2D, pipelineSlot, wantPipelineSlot, wantPipeline } from "./pipelineSlots";
import { ImageViewId, NO_VIEW } from "../../gpu/handles";

function commandSlot(): int32 {
	if (!activeContext.limited || activeContext.commandTotal < activeContext.limit.commands) {
		return activeContext.commandTotal;
	}
	const at: int32 = activeContext.spill.commands;
	activeContext.spill = { ...activeContext.spill, commands: at + 1 };
	return at;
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

const FLAT: Homography2D = identityHomography();
const NO_EXTENT: Vec2 = vec2(0.0, 0.0);
const NO_CLEAR: Color = rgba(0.0, 0.0, 0.0, 0.0);

function startCommandUnder(kind: CommandKind, reason: BreakReason, clip: Clip): int32 {
	const at: int32 = commandSlot();
	growCommands(activeContext.commands, at + 1);
	blankCommand(activeContext.commands[at], kind, reason, clip);
	activeContext.commandTotal = activeContext.commandTotal + 1;
	return at;
}

function blankCommand(
	ref c: DrawCommand, kind: CommandKind, reason: BreakReason, clip: Clip,
): void {
	c.kind = kind;
	c.reason = reason;
	c.pipeline = Pipeline.Vertex;
	c.view = NO_VIEW;
	c.blend = BlendMode.None;
	c.sampler = 0;
	c.effect = NO_EFFECT;
	c.shader = NO_SHADER;
	c.block = 0;
	c.first = 0;
	c.count = 0;
	c.scope = activeContext.scopeNow;
	c.targetScale = activeContext.renderTargetScale;
	c.clip = clip;
	c.homography = FLAT;
	c.extent = NO_EXTENT;
	c.clear = NO_CLEAR;
}

function fillDraw(
	ref c: DrawCommand,
	pipeline: Pipeline,
	first: int32,
	count: int32,
	view: ImageViewId,
	blend: BlendMode,
	sampler: int32,
	effect: int32,
): void {
	c.pipeline = pipeline;
	c.first = first;
	c.count = count;
	c.view = view;
	c.blend = blend;
	c.sampler = sampler;
	c.effect = effect;
	c.shader = activeContext.curShader;
	c.block = activeContext.curBlock;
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
	const at: int32 = startCommand(CommandKind.Draw, reason);
	fillDraw(
		activeContext.commands[at], Pipeline.Vertex, vertexOffset, count, view, blend, sampler,
		effectIndex,
	);
	if (m.g != 0.0 || m.h != 0.0) { activeContext.commands[at].homography = m; }
	wantPipeline(Program2D.Vertex, at);
}

export function recordUiDraw(
	reason: BreakReason,
	instanceOffset: int32,
	count: int32,
	view: ImageViewId,
	blend: BlendMode,
	sampler: int32,
	effect: int32,
): void {
	const at: int32 = startCommandUnder(CommandKind.Draw, reason, scissorClipFor(Pipeline.Ui));
	fillDraw(
		activeContext.commands[at], Pipeline.Ui, instanceOffset, count, view, blend, sampler, effect,
	);
	wantPipeline(Program2D.Ui, at);
}

export function recordSpriteDraw(
	reason: BreakReason,
	instanceOffset: int32,
	count: int32,
	view: ImageViewId,
	blend: BlendMode,
	sampler: int32,
): void {
	const at: int32 = startCommand(CommandKind.Draw, reason);
	fillDraw(
		activeContext.commands[at], Pipeline.Sprite, instanceOffset, count, view, blend, sampler,
		NO_EFFECT,
	);
	wantPipeline(Program2D.Sprite, at);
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
	const at: int32 = startCommand(CommandKind.Blur, BreakReason.Barrier);
	activeContext.commands[at].view = view;
	activeContext.commands[at].extent = vec2(dirX, dirY);
	wantPipelineSlot(pipelineSlot(Program2D.Blur as int32, 1, BlendMode.None as int32));
}

test "a draw command carries its range and its reason" {
	resetContext();
	recordDraw(
		BreakReason.View, 12, 6, 3 as ImageViewId, BlendMode.Add, samplerIndex(false, true),
		NO_EFFECT,
	);
	assert commandCount() == 1;
	assert commandAt(0).kind == CommandKind.Draw;
	assert commandAt(0).reason == BreakReason.View;
	assert commandAt(0).first == 12;
	assert commandAt(0).count == 6;
	assert commandAt(0).view == (3 as ImageViewId);
	assert commandAt(0).blend == BlendMode.Add;
	assert commandAt(0).sampler == 1;
	assert commandAt(0).effect == NO_EFFECT;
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
	assert commandAt(1).clip.x == 4.0;
	assert commandAt(1).clip.y == 5.0;
	assert commandAt(1).clip.w == 6.0;
	assert commandAt(1).clip.h == 7.0;
	assert commandAt(1).clip.ux == 1.0;
	assert commandAt(1).clip.uMin == 4.0;
	assert commandAt(1).clip.vy == 1.0;
	assert commandAt(1).clip.vMax == 12.0;
	assert commandAt(1).clip.round.uHalf == 3.0;
	assert commandAt(1).clip.round.vHalf == 3.5;
	assert commandAt(1).clip.round.bottomLeft == 2.0;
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
