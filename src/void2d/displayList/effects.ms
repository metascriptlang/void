import { Color } from "../types";
import { Mat4 } from "../../math/math3d";
import { NO_COLOR_MATRIX, writeColorMatrix } from "../effect";
import {
	EFFECT_FLOATS, EFFECT_GRADIENT_META, EFFECT_GRADIENT_PARAMS, EFFECT_GRADIENT_COLOR0,
	EFFECT_GRADIENT_COLOR1, EFFECT_GRADIENT_COLOR2, EFFECT_GRADIENT_STOPS,
} from "./rowFields";
import { resetContext, activeContext } from "./context";
import { growTo } from "./grow";
import { effectField } from "./streamReads";
import { openRow, settleRow } from "./patch";

function effectSlot(): int32 {
	if (!activeContext.limited || activeContext.effectTotal < activeContext.limit.effects) {
		return activeContext.effectTotal;
	}
	const at: int32 = activeContext.spill.effects;
	activeContext.spill = { ...activeContext.spill, effects: at + 1 };
	return at;
}

// The colour pipeline as a row of its own. Returns the index a command should carry.

export function pushEffect(matrix: Mat4, add: Color, key: Color): int32 {
	const row: int32 = writeEffect(matrix, add, key);
	settleRow(activeContext.effects, EFFECT_FLOATS);
	return row;
}

function writeEffect(matrix: Mat4, add: Color, key: Color): int32 {
	const row: int32 = effectSlot();
	const base: int32 = row * EFFECT_FLOATS;
	activeContext.effectBase = base;
	growTo(activeContext.effects, base + EFFECT_FLOATS);
	openRow(activeContext.effects, activeContext.sharedEffects, row, activeContext.limit.effects,
		EFFECT_FLOATS);
	for (let i: int32 = 0; i < EFFECT_FLOATS; i++) { activeContext.effects[base + i] = 0.0; }
	writeColorMatrix(matrix, activeContext.effects, base);
	activeContext.effects[base + 16] = add.r;
	activeContext.effects[base + 17] = add.g;
	activeContext.effects[base + 18] = add.b;
	activeContext.effects[base + 19] = add.a;
	activeContext.effects[base + 20] = key.r;
	activeContext.effects[base + 21] = key.g;
	activeContext.effects[base + 22] = key.b;
	activeContext.effects[base + 23] = key.a;
	activeContext.effectTotal = activeContext.effectTotal + 1;
	return row;
}

export function pushGradientEffect(
	matrix: Mat4,
	add: Color,
	key: Color,
	kind: int32,
	space: int32,
	dither: boolean,
	middle: float32,
	p0: float32,
	p1: float32,
	p2: float32,
	p3: float32,
	c0: Color,
	c1: Color,
	c2: Color,
	ramp: Readonly<Span<float32>>,
): int32 {
	const index: int32 = writeEffect(matrix, add, key);
	const base: int32 = activeContext.effectBase;
	activeContext.effects[base + EFFECT_GRADIENT_META] = kind as float32;
	activeContext.effects[base + EFFECT_GRADIENT_META + 1] = space as float32;
	activeContext.effects[base + EFFECT_GRADIENT_META + 2] = dither ? 1.0 : 0.0;
	activeContext.effects[base + EFFECT_GRADIENT_META + 3] = middle;
	activeContext.effects[base + EFFECT_GRADIENT_PARAMS] = p0;
	activeContext.effects[base + EFFECT_GRADIENT_PARAMS + 1] = p1;
	activeContext.effects[base + EFFECT_GRADIENT_PARAMS + 2] = p2;
	activeContext.effects[base + EFFECT_GRADIENT_PARAMS + 3] = p3;
	activeContext.effects[base + EFFECT_GRADIENT_COLOR0] = c0.r;
	activeContext.effects[base + EFFECT_GRADIENT_COLOR0 + 1] = c0.g;
	activeContext.effects[base + EFFECT_GRADIENT_COLOR0 + 2] = c0.b;
	activeContext.effects[base + EFFECT_GRADIENT_COLOR0 + 3] = c0.a;
	activeContext.effects[base + EFFECT_GRADIENT_COLOR1] = c1.r;
	activeContext.effects[base + EFFECT_GRADIENT_COLOR1 + 1] = c1.g;
	activeContext.effects[base + EFFECT_GRADIENT_COLOR1 + 2] = c1.b;
	activeContext.effects[base + EFFECT_GRADIENT_COLOR1 + 3] = c1.a;
	activeContext.effects[base + EFFECT_GRADIENT_COLOR2] = c2.r;
	activeContext.effects[base + EFFECT_GRADIENT_COLOR2 + 1] = c2.g;
	activeContext.effects[base + EFFECT_GRADIENT_COLOR2 + 2] = c2.b;
	activeContext.effects[base + EFFECT_GRADIENT_COLOR2 + 3] = c2.a;
	for (let i: int32 = 0; i < (ramp.length as int32); i++) {
		activeContext.effects[base + EFFECT_GRADIENT_STOPS + i] = ramp[i];
	}
	settleRow(activeContext.effects, EFFECT_FLOATS);
	return index;
}

test "no color matrix records the identity" {
	resetContext();
	const none: Color = { r: 0.0, g: 0.0, b: 0.0, a: 0.0 };
	const index: int32 = pushEffect(NO_COLOR_MATRIX, none, none);
	assert index == 0;
	assert effectField(0, 0) == 1.0;
	assert effectField(0, 5) == 1.0;
	assert effectField(0, 10) == 1.0;
	assert effectField(0, 15) == 1.0;
	assert effectField(0, 1) == 0.0;
	assert effectField(0, 4) == 0.0;
}
