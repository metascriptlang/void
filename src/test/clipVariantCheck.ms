// T1 - a draw with no rounded clip records the program without the rounded clip, and one under a
// rounded clip records the full program, with no GPU. The run structure is the one a rounded mask
// already breaks, so order and draw count are checked across a plain, rounded, plain sequence.

import {
	begin2d, finishRecording, drawUiInstance, drawSpriteAffine, pushRoundedClip, popClip,
	roundClipOf,
} from "../void2d/draw";
import {
	commandField, commandProgram, currentContext, drawCommandCount,
	CMD_KIND, CMD_PIPELINE, CMD_INSTANCE_OFFSET, CMD_INSTANCE_COUNT,
	CommandKind, Program2D,
} from "../void2d/displayList";
import { COMMAND_FLOATS } from "../void2d/commandFields";
import { InstanceMode, uiInstance } from "../void2d/instance";
import { CornerRadii } from "../void2d/boxStyle";
import { Color, identity2d, vec2 } from "../void2d/types";
import { BlendMode } from "../gpu/state";
import { NO_VIEW } from "../gpu/handles";

const WHITE: Color = { r: 1.0, g: 1.0, b: 1.0, a: 1.0 };

function frame(): void {
	begin2d(200.0, 100.0, 1.0);
}

function sprite(x: float32): void {
	drawSpriteAffine(NO_VIEW, false, BlendMode.Alpha, identity2d(), x, 0.0, 8.0, 8.0,
		0.0, 0.0, 1.0, 1.0, WHITE);
}

function card(x: float32): void {
	drawUiInstance(NO_VIEW, BlendMode.Alpha,
		uiInstance(InstanceMode.Box, identity2d(), x, 0.0, 8.0, 8.0, WHITE));
}

function roundedClip(radius: float32): boolean {
	const tl = vec2(0.0, 0.0);
	const tr = vec2(100.0, 0.0);
	const bl = vec2(0.0, 50.0);
	return pushRoundedClip(tl, tr, vec2(100.0, 50.0), bl,
		roundClipOf(tl, tr, bl, 100.0, 50.0, CornerRadii.uniform(radius)));
}

// The program each recorded draw replays with, in painter's order.
function programs(): int32[] {
	const out: int32[] = [];
	const ctx = currentContext();
	for (let i: int32 = 0; i < ctx.commandTotal; i++) {
		if ((commandField(i, CMD_KIND) as int32) != (CommandKind.Draw as int32)) { continue; }
		out.push(commandProgram(commandField(i, CMD_PIPELINE) as int32, ctx.commands, i * COMMAND_FLOATS));
	}
	return out;
}

test "sprites with no rounded clip take the sprite program without it, and rounded ones the full program" {
	frame();
	sprite(0.0);
	assert roundedClip(6.0);
	sprite(10.0);
	popClip();
	sprite(20.0);
	finishRecording();
	assert drawCommandCount() == 3;
	const p = programs();
	assert p[0] == (Program2D.SpritePlain as int32);
	assert p[1] == (Program2D.Sprite as int32);
	assert p[2] == (Program2D.SpritePlain as int32);
	let seen: int32 = 0;
	const ctx = currentContext();
	for (let i: int32 = 0; i < ctx.commandTotal; i++) {
		if ((commandField(i, CMD_KIND) as int32) != (CommandKind.Draw as int32)) { continue; }
		assert (commandField(i, CMD_INSTANCE_OFFSET) as int32) == seen;
		assert (commandField(i, CMD_INSTANCE_COUNT) as int32) == 1;
		seen++;
	}
}

test "UI instances with no rounded clip take the UI program without it, and rounded ones the full program" {
	frame();
	card(0.0);
	assert roundedClip(6.0);
	card(10.0);
	popClip();
	card(20.0);
	finishRecording();
	assert drawCommandCount() == 3;
	const p = programs();
	assert p[0] == (Program2D.UiPlain as int32);
	assert p[1] == (Program2D.Ui as int32);
	assert p[2] == (Program2D.UiPlain as int32);
}

test "a clip whose radii are all zero stays on the program without the rounded clip" {
	frame();
	assert roundedClip(0.0);
	sprite(0.0);
	popClip();
	finishRecording();
	assert drawCommandCount() == 1;
	assert programs()[0] == (Program2D.SpritePlain as int32);
}
