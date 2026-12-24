import {
	BreakReason, NO_EFFECT, EFFECT_GRADIENT_META, EFFECT_GRADIENT_PARAMS, EFFECT_GRADIENT_COLOR0,
	EFFECT_GRADIENT_COLOR1, EFFECT_GRADIENT_COLOR2, EFFECT_GRADIENT_STOPS, GRADIENT_RAMP_FLOATS,
	DrawContext2D, currentContext, effectField, effectMatrix, pushEffect, pushGradientEffect,
	shareEffectRow,
} from "../displayList";
import { Color, rgba } from "../types";
import { Mat4 } from "../../math/math3d";
import { NO_COLOR_MATRIX } from "../effect";
import { closeRun, openRun } from "./run";

export function clearEffect(): void {
	const ctx: DrawContext2D = currentContext();
	ctx.curEffect = NO_EFFECT;
	ctx.curMat = NO_COLOR_MATRIX;
	ctx.curAdd = rgba(0.0, 0.0, 0.0, 0.0);
	ctx.curKey = rgba(0.0, 0.0, 0.0, 0.0);
}

export function restoreEffect(effect: int32): void {
	if (effect == NO_EFFECT) {
		clearEffect();
		return;
	}
	const ctx: DrawContext2D = currentContext();
	ctx.curEffect = effect;
	ctx.curMat = effectMatrix(effect);
	ctx.curAdd = rgba(
		effectField(effect, 16), effectField(effect, 17),
		effectField(effect, 18), effectField(effect, 19),
	);
	ctx.curKey = rgba(
		effectField(effect, 20), effectField(effect, 21),
		effectField(effect, 22), effectField(effect, 23),
	);
}

function currentGradientKind(): int32 {
	const ctx: DrawContext2D = currentContext();
	if (ctx.curEffect == NO_EFFECT) { return 0; }
	return effectField(ctx.curEffect, EFFECT_GRADIENT_META) as int32;
}
export function setEffect(mat: Mat4, add: Color, key: Color): void {
	const ctx: DrawContext2D = currentContext();
	const hasMat: boolean = mat != NO_COLOR_MATRIX;
	const wantsEffect: boolean = hasMat || add.r != 0.0 || add.g != 0.0 || add.b != 0.0 ||
		add.a != 0.0 || key.a > 0.0;
	if (!wantsEffect && ctx.curEffect == NO_EFFECT) { return; }
	if (wantsEffect && ctx.curEffect != NO_EFFECT && currentGradientKind() == 0
		&& add == ctx.curAdd && key == ctx.curKey
		&& mat == ctx.curMat) {
		shareEffectRow(ctx.curEffect);
		return;
	}
	closeRun();
	ctx.curMat = mat;
	ctx.curAdd = add;
	ctx.curKey = key;
	ctx.curEffect = wantsEffect ? pushEffect(mat, add, key) : NO_EFFECT;
	openRun(BreakReason.Effect);
}
function sameRamp(effect: int32, ramp: Readonly<Span<float32>>): boolean {
	for (let i: int32 = 0; i < GRADIENT_RAMP_FLOATS; i++) {
		const want: float32 = i < (ramp.length as int32) ? ramp[i] : 0.0;
		if (effectField(effect, EFFECT_GRADIENT_STOPS + i) != want) { return false; }
	}
	return true;
}

export function setGradientEffect(
	mat: Mat4,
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
): void {
	const ctx: DrawContext2D = currentContext();
	if (ctx.curEffect != NO_EFFECT
		&& (effectField(ctx.curEffect, EFFECT_GRADIENT_META) as int32) == kind
		&& (effectField(ctx.curEffect, EFFECT_GRADIENT_META + 1) as int32) == space
		&& effectField(ctx.curEffect, EFFECT_GRADIENT_META + 2) == (dither ? 1.0 : 0.0)
		&& effectField(ctx.curEffect, EFFECT_GRADIENT_META + 3) == middle
		&& effectField(ctx.curEffect, EFFECT_GRADIENT_PARAMS) == p0
		&& effectField(ctx.curEffect, EFFECT_GRADIENT_PARAMS + 1) == p1
		&& effectField(ctx.curEffect, EFFECT_GRADIENT_PARAMS + 2) == p2
		&& effectField(ctx.curEffect, EFFECT_GRADIENT_PARAMS + 3) == p3
		&& effectField(ctx.curEffect, EFFECT_GRADIENT_COLOR0) == c0.r
		&& effectField(ctx.curEffect, EFFECT_GRADIENT_COLOR0 + 1) == c0.g
		&& effectField(ctx.curEffect, EFFECT_GRADIENT_COLOR0 + 2) == c0.b
		&& effectField(ctx.curEffect, EFFECT_GRADIENT_COLOR0 + 3) == c0.a
		&& effectField(ctx.curEffect, EFFECT_GRADIENT_COLOR1) == c1.r
		&& effectField(ctx.curEffect, EFFECT_GRADIENT_COLOR1 + 1) == c1.g
		&& effectField(ctx.curEffect, EFFECT_GRADIENT_COLOR1 + 2) == c1.b
		&& effectField(ctx.curEffect, EFFECT_GRADIENT_COLOR1 + 3) == c1.a
		&& effectField(ctx.curEffect, EFFECT_GRADIENT_COLOR2) == c2.r
		&& effectField(ctx.curEffect, EFFECT_GRADIENT_COLOR2 + 1) == c2.g
		&& effectField(ctx.curEffect, EFFECT_GRADIENT_COLOR2 + 2) == c2.b
		&& effectField(ctx.curEffect, EFFECT_GRADIENT_COLOR2 + 3) == c2.a
		&& add == ctx.curAdd && key == ctx.curKey
		&& mat == ctx.curMat && sameRamp(ctx.curEffect, ramp)) {
		shareEffectRow(ctx.curEffect);
		return;
	}
	closeRun();
	ctx.curMat = mat;
	ctx.curAdd = add;
	ctx.curKey = key;
	ctx.curEffect = pushGradientEffect(mat, add, key, kind, space, dither, middle,
		p0, p1, p2, p3, c0, c1, c2, ramp);
	openRun(BreakReason.Effect);
}
