import { Mat4 } from "../../math/math3d";
import { readColorMatrix } from "../effect";
import { COMMAND_FLOATS, CMD_KIND, CMD_VIEW, CMD_VIEW_HIGH } from "../commandFields";
import { UI_PARAM_MODE } from "../instance";
import { floatOfBits } from "../floatBits";
import {
	UI_STRIDE, SPRITE_STRIDE, WORD_UI_PARAMS0, WORD_UI_COLOR_FILL, UI_WORDS, REC_SPRITE_FLOATS,
} from "../instanceLayout";
import { CommandKind } from "./kinds";
import { EFFECT_FLOATS, SHADER_BLOCK_FLOATS, VERTEX_FLOATS } from "./rowFields";
import { resetContext, activeContext } from "./context";
import { stop } from "../stop";
import { ImageViewId } from "../../gpu/handles";

export function commandCount(): int32 { return activeContext.commandTotal; }
export function targetCommandCount(): int32 { return activeContext.targetCommandTotal; }
export function targetDepth(): int32 { return activeContext.targetDepthNow; }

export function targetCommandField(index: int32, field: int32): float32 {
	return activeContext.targetCommands[index * COMMAND_FLOATS + field];
}
export function effectCount(): int32 { return activeContext.effectTotal; }
export function shaderBlockCount(): int32 { return activeContext.blockTotal; }

export function shaderBlockField(row: int32, field: int32): float32 {
	return activeContext.blocks[row * SHADER_BLOCK_FLOATS + field];
}
// Vertices drawn, three a triangle; pointCount is how many different ones are stored for them.
export function vertexCount(): int32 { return activeContext.vertexTotal; }
export function pointCount(): int32 { return activeContext.pointTotal; }

export function commandField(index: int32, field: int32): float32 {
	return activeContext.commands[index * COMMAND_FLOATS + field];
}

export function commandView(index: int32): ImageViewId {
	return joinView(commandField(index, CMD_VIEW), commandField(index, CMD_VIEW_HIGH));
}

export function targetCommandView(index: int32): ImageViewId {
	return joinView(targetCommandField(index, CMD_VIEW), targetCommandField(index, CMD_VIEW_HIGH));
}

function joinView(low: float32, high: float32): ImageViewId {
	return (((high as uint32) << 16) | (low as uint32)) as ImageViewId;
}

export function effectField(index: int32, field: int32): float32 {
	return activeContext.effects[index * EFFECT_FLOATS + field];
}

export function effectMatrix(index: int32): Mat4 {
	return readColorMatrix(activeContext.effects, index * EFFECT_FLOATS);
}

export function vertexField(index: int32, field: int32): float32 {
	return activeContext.points[(activeContext.indices[index] as int32) * VERTEX_FLOATS + field];
}

export function uiInstanceCount(): int32 { return activeContext.uiInstanceTotal; }
export function spriteInstanceCount(): int32 { return activeContext.spriteInstanceTotal; }

export function uiInstanceWord(index: int32, word: int32): uint32 {
	return activeContext.uiInstances[index * UI_WORDS + word];
}

export function uiInstanceField(index: int32, word: int32): float32 {
	if (word >= WORD_UI_COLOR_FILL) {
		stop(`UI word ${word} is a packed colour, not a float lane`);
	}
	return floatOfBits(uiInstanceWord(index, word));
}

export function uiInstanceChannel(index: int32, word: int32, channel: int32): int32 {
	return ((uiInstanceWord(index, word) >> ((channel * 8) as uint32)) & 0xFF) as int32;
}

export function spriteInstanceField(index: int32, field: int32): float32 {
	return activeContext.spriteInstances[index * REC_SPRITE_FLOATS + field];
}

// What the frame will upload for its instances, in GPU bytes.
export function instanceUploadBytes(): int32 {
	return activeContext.uiInstanceTotal * UI_STRIDE +
		activeContext.spriteInstanceTotal * SPRITE_STRIDE;
}

// How many instances carry each mode. The counter A4 asks for a negative control on: it
// moves when an emitter changes mode, and a sprite-only frame reads zero across the board.
export function uiModeCount(mode: int32): int32 {
	let n: int32 = 0;
	for (let i: int32 = 0; i < activeContext.uiInstanceTotal; i++) {
		if ((uiInstanceField(i, WORD_UI_PARAMS0 + UI_PARAM_MODE) as int32) == mode) { n = n + 1; }
	}
	return n;
}

// How many Draw commands are in the stream — the draw-call count, known before a single
// sg_* call is made, which is what lets T4 gate it with no GPU.
export function drawCommandCount(): int32 {
	let count: int32 = 0;
	for (let i: int32 = 0; i < activeContext.commandTotal; i++) {
		if ((commandField(i, CMD_KIND) as int32) == (CommandKind.Draw as int32)) {
			count = count + 1;
		}
	}
	return count;
}

test "a fresh activeContext is empty" {
	resetContext();
	assert commandCount() == 0;
	assert vertexCount() == 0;
	assert effectCount() == 0;
}
