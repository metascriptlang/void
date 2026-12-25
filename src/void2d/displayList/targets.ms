import { BlendMode } from "../../gpu/state";
import {
	COMMAND_FLOATS, commandViewOf, CMD_KIND, CMD_EFFECT, CMD_ARG0, CMD_ARG1, CMD_RT_MODE,
	CMD_CLEAR_R, CMD_CLEAR_G, CMD_CLEAR_B, CMD_CLEAR_A, NO_SCOPE,
} from "../commandFields";
import { CommandKind, BreakReason } from "./kinds";
import { NO_EFFECT } from "./rowFields";
import { NO_CLIP } from "./records";
import { resetContext, activeContext } from "./context";
import { growTo } from "./grow";
import {
	commandCount, targetCommandCount, targetDepth, targetCommandField, commandField, commandView,
	targetCommandView,
} from "./streamReads";
import {
	writeView, startCommand, samplerIndex, recordDraw, recordClip, recordBlur,
} from "./commands";
import { ImageViewId } from "../../gpu/handles";

// Which pipeline set and device scale every command recorded from here will ask the replay
// to use. A zero scale is the swapchain, whose scale belongs to the frame.
export function setRenderTargetMode(on: boolean): void {
	activeContext.renderTargetScale = on ? 1.0 : 0.0;
}
export function renderTargetScaleNow(): float32 { return activeContext.renderTargetScale; }

// Open a render-target pass. Everything recorded until the matching `endTargetList` belongs
// to it. h2d saves and clears the clip per target (`h2d/Object.hx:896-956`): a Mask outside
// the filter must not scissor the target, whose coordinates are its own.
export function beginTargetList(
	rt: ImageViewId,
	w: float32,
	h: float32,
	scale: float32,
	clearR: float32,
	clearG: float32,
	clearB: float32,
	clearA: float32,
): void {
	if (activeContext.targetDepthNow == (activeContext.targetMarks.length as int32)) {
		activeContext.targetMarks.push(0);
		activeContext.targetScaleSaves.push(0.0 as float32);
		activeContext.targetScopeSaves.push(0);
		activeContext.targetClipSaves.push(NO_CLIP);
		activeContext.targetClipRecordedSaves.push(false);
	}
	activeContext.targetMarks[activeContext.targetDepthNow] = activeContext.commandTotal;
	activeContext.targetScaleSaves[activeContext.targetDepthNow] = activeContext.renderTargetScale;
	activeContext.targetScopeSaves[activeContext.targetDepthNow] = activeContext.scopeNow;
	activeContext.targetClipSaves[activeContext.targetDepthNow] = activeContext.clip;
	activeContext.targetClipRecordedSaves[activeContext.targetDepthNow] =
		activeContext.clipRecorded;
	activeContext.targetDepthNow = activeContext.targetDepthNow + 1;
	const base: int32 = startCommand(CommandKind.TargetBegin, BreakReason.Barrier);
	writeView(base, rt);
	activeContext.commands[base + CMD_ARG0] = w;
	activeContext.commands[base + CMD_ARG1] = h;
	activeContext.commands[base + CMD_CLEAR_R] = clearR;
	activeContext.commands[base + CMD_CLEAR_G] = clearG;
	activeContext.commands[base + CMD_CLEAR_B] = clearB;
	activeContext.commands[base + CMD_CLEAR_A] = clearA;
	// Inside a target the clip starts empty and the offscreen pipeline set applies.
	activeContext.clipRecorded = false;
	activeContext.clip = NO_CLIP;
	activeContext.renderTargetScale = scale;
	activeContext.scopeNow = NO_SCOPE;
}

// Close the open target and move its block out of the swapchain list. Because targets close
// in LIFO order the block is the tail of `commands`, so this is a copy of a few records and
// a count, and an inner target has already moved ahead of its consumer.
export function endTargetList(): boolean {
	if (activeContext.targetDepthNow <= 0) { return false; }
	startCommand(CommandKind.TargetEnd, BreakReason.Barrier);
	activeContext.targetDepthNow = activeContext.targetDepthNow - 1;
	const mark: int32 = activeContext.targetMarks[activeContext.targetDepthNow];
	const from: int32 = mark * COMMAND_FLOATS;
	const upto: int32 = activeContext.commandTotal * COMMAND_FLOATS;
	let write: int32 = activeContext.targetCommandTotal * COMMAND_FLOATS;
	growTo(activeContext.targetCommands, write + (upto - from));
	for (let i: int32 = from; i < upto; i++) {
		activeContext.targetCommands[write] = activeContext.commands[i];
		write = write + 1;
	}
	activeContext.targetCommandTotal = activeContext.targetCommandTotal +
		(activeContext.commandTotal - mark);
	activeContext.commandTotal = mark;
	activeContext.clip = activeContext.targetClipSaves[activeContext.targetDepthNow];
	activeContext.clipRecorded =
		activeContext.targetClipRecordedSaves[activeContext.targetDepthNow];
	activeContext.renderTargetScale = activeContext.targetScaleSaves[activeContext.targetDepthNow];
	activeContext.scopeNow = activeContext.targetScopeSaves[activeContext.targetDepthNow];
	return true;
}

test "a view id past 2^24 reaches the replay whole, in the stream and in a target" {
	const view: ImageViewId = ((291 << 16) | 5) as ImageViewId;
	const word: uint32 = view;
	const oneFloat: float32 = word as float32;
	assert word > 16777216;
	assert (oneFloat as uint32) != word;
	resetContext();
	recordDraw(BreakReason.View, 0, 6, view, BlendMode.Alpha, samplerIndex(true, false), NO_EFFECT);
	recordBlur(view, 1.0, 0.0);
	assert commandView(0) == view;
	assert commandView(1) == view;
	assert commandViewOf(activeContext.commands[0..COMMAND_FLOATS]) == view;
	assert commandViewOf(activeContext.commands[COMMAND_FLOATS..COMMAND_FLOATS * 2]) == view;
	resetContext();
	beginTargetList(view, 64.0, 32.0, 1.0, 0.0, 0.0, 0.0, 0.0);
	recordDraw(
		BreakReason.First, 0, 6, view, BlendMode.Alpha, samplerIndex(true, false), NO_EFFECT,
	);
	endTargetList();
	assert targetCommandView(0) == view;
	assert targetCommandView(1) == view;
}

test "a closed target block leaves the swapchain activeContext for the target activeContext" {
	resetContext();
	recordDraw(
		BreakReason.First, 0, 6, 1 as ImageViewId, BlendMode.Alpha, samplerIndex(true, false),
		NO_EFFECT,
	);
	beginTargetList(7 as ImageViewId, 64.0, 32.0, 1.0, 0.0, 0.0, 0.0, 0.0);
	recordDraw(
		BreakReason.First, 6, 6, 2 as ImageViewId, BlendMode.Alpha, samplerIndex(true, false),
		NO_EFFECT,
	);
	endTargetList();
	recordDraw(
		BreakReason.View, 12, 6, 3 as ImageViewId, BlendMode.Alpha, samplerIndex(true, false),
		NO_EFFECT,
	);
	assert commandCount() == 2;
	assert commandView(0) == (1 as ImageViewId);
	assert commandView(1) == (3 as ImageViewId);
	assert targetCommandCount() == 3;
	assert (targetCommandField(0, CMD_KIND) as int32) == (CommandKind.TargetBegin as int32);
	assert targetCommandView(0) == (7 as ImageViewId);
	assert targetCommandField(0, CMD_ARG0) == 64.0;
	assert targetCommandField(0, CMD_ARG1) == 32.0;
	assert targetCommandView(1) == (2 as ImageViewId);
	assert (targetCommandField(2, CMD_KIND) as int32) == (CommandKind.TargetEnd as int32);
	assert targetDepth() == 0;
}

test "a nested target is replayed before the target that consumes it" {
	resetContext();
	beginTargetList(10 as ImageViewId, 8.0, 8.0, 1.0, 0.0, 0.0, 0.0, 0.0);
	recordDraw(
		BreakReason.First, 0, 6, 100 as ImageViewId, BlendMode.Alpha, samplerIndex(true, false),
		NO_EFFECT,
	);
	beginTargetList(11 as ImageViewId, 4.0, 4.0, 1.0, 0.0, 0.0, 0.0, 0.0);
	recordDraw(
		BreakReason.First, 6, 6, 200 as ImageViewId, BlendMode.Alpha, samplerIndex(true, false),
		NO_EFFECT,
	);
	endTargetList();
	recordDraw(
		BreakReason.View, 12, 6, 300 as ImageViewId, BlendMode.Alpha, samplerIndex(true, false),
		NO_EFFECT,
	);
	endTargetList();
	assert commandCount() == 0;
	// inner: begin(11), draw 200, end — then outer: begin(10), draw 100, draw 300, end.
	assert (targetCommandField(0, CMD_KIND) as int32) == (CommandKind.TargetBegin as int32);
	assert targetCommandView(0) == (11 as ImageViewId);
	assert targetCommandView(1) == (200 as ImageViewId);
	assert (targetCommandField(2, CMD_KIND) as int32) == (CommandKind.TargetEnd as int32);
	assert (targetCommandField(3, CMD_KIND) as int32) == (CommandKind.TargetBegin as int32);
	assert targetCommandView(3) == (10 as ImageViewId);
	assert targetCommandView(4) == (100 as ImageViewId);
	assert targetCommandView(5) == (300 as ImageViewId);
	assert (targetCommandField(6, CMD_KIND) as int32) == (CommandKind.TargetEnd as int32);
	assert targetCommandCount() == 7;
}

test "a target starts with no clip and gives the outer clip back when it closes" {
	resetContext();
	recordClip({ ...NO_CLIP, x: 5.0, y: 6.0, w: 7.0, h: 8.0 });
	beginTargetList(3 as ImageViewId, 16.0, 16.0, 1.0, 0.0, 0.0, 0.0, 0.0);
	// The outer Mask must not scissor the target: its coordinates are the target's own.
	recordClip({ ...NO_CLIP, x: 5.0, y: 6.0, w: 7.0, h: 8.0 });
	endTargetList();
	// And back outside, the outer clip is current again, so re-recording it is a no-op.
	recordClip({ ...NO_CLIP, x: 5.0, y: 6.0, w: 7.0, h: 8.0 });
	assert commandCount() == 1;
	assert targetCommandCount() == 3;
	assert (targetCommandField(1, CMD_KIND) as int32) == (CommandKind.Scissor as int32);
	assert (targetCommandField(1, CMD_EFFECT) as int32) == NO_EFFECT;
}

test "the target stack grows past the depth it reserved" {
	resetContext();
	for (let i: int32 = 0; i < 9; i++) {
		beginTargetList(1 as ImageViewId, 4.0, 4.0, 1.0, 0.0, 0.0, 0.0, 0.0);
	}
	assert targetDepth() == 9;
	for (let i: int32 = 0; i < 9; i++) { assert endTargetList(); }
	assert targetDepth() == 0;
	assert !endTargetList();
}

test "a command carries the pipeline set the replay must bind" {
	resetContext();
	recordDraw(
		BreakReason.First, 0, 6, 1 as ImageViewId, BlendMode.Alpha, samplerIndex(true, false),
		NO_EFFECT,
	);
	assert commandField(0, CMD_RT_MODE) == 0.0;
	setRenderTargetMode(true);
	recordDraw(
		BreakReason.Barrier, 6, 6, 1 as ImageViewId, BlendMode.Alpha, samplerIndex(true, false),
		NO_EFFECT,
	);
	assert commandField(1, CMD_RT_MODE) == 1.0;
	setRenderTargetMode(false);
}
