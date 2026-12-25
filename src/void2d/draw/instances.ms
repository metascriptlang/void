import { void2dWhiteView, void2dGlyphPageView } from "../batcher";
import { GlyphPageHandle } from "../glyphAtlas";
import { UiInstance } from "../instance";
import {
	NO_EFFECT, DrawContext2D, currentContext, pushUiInstance, pushUiInstancePart, Pipeline,
	pushSpriteInstance, putSpriteInstance,
} from "../displayList";
import { Bounds2D, Color, Transform2D } from "../types";
import { BlendMode } from "../../gpu/state";
import { useRun } from "./run";
import { ImageViewId, NO_VIEW } from "../../gpu/handles";

// One instanced sprite: the node's world affine, the origin its local bounds map to, and
// its local size. The shader rebuilds the corners, so the walk stops writing six transformed
// vertices and writes 64 unchanged bytes instead.
//
// `curEffect` is the gate. The sprite program carries no colour pipeline - no colorMatrix, no
// colorAdd, no colorKey - so a node with one stays on the vertex path. That is a decision the
// caller makes, not a silent fallback: `spriteInstancingAvailable` is what render.ms asks.
export function drawSpriteAffine(
	view: ImageViewId,
	premultiplied: boolean,
	blend: BlendMode,
	world: Transform2D,
	originX: float32,
	originY: float32,
	sizeX: float32,
	sizeY: float32,
	u0: float32, v0: float32, u1: float32, v1: float32,
	color: Color,
): void {
	beginSprites(view, premultiplied, blend);
	appendSprite(world, originX, originY, sizeX, sizeY, u0, v0, u1, v1, color);
}

export function rewriteSprite(
	index: int32,
	world: Transform2D,
	originX: float32,
	originY: float32,
	sizeX: float32,
	sizeY: float32,
	u0: float32, v0: float32, u1: float32, v1: float32,
	color: Color,
): void {
	putSpriteInstance(
		index, world.a, world.b, world.c, world.d, originX, originY, sizeX, sizeY,
		u0, v0, u1, v1, color,
	);
}

export function beginSprites(view: ImageViewId, premultiplied: boolean, blend: BlendMode): void {
	useRun(Pipeline.Sprite, view == NO_VIEW ? void2dWhiteView() : view, premultiplied, blend);
}

export function appendSprite(
	world: Transform2D,
	originX: float32,
	originY: float32,
	sizeX: float32,
	sizeY: float32,
	u0: float32, v0: float32, u1: float32, v1: float32,
	color: Color,
): void {
	const ctx: DrawContext2D = currentContext();
	pushSpriteInstance(
		world.a, world.b, world.c, world.d,
		originX - ctx.originX, originY - ctx.originY, sizeX, sizeY,
		u0, v0, u1, v1,
		color,
	);
}

// One unified-UI instance: the node's world affine, the origin its local bounds map to, its
// local size, and the six lanes the modes share. The fragment stage re-derives the SDF in
// local space from these, so a rounded, bordered card at 37 degrees keeps its corner radius
// and its edge softness instead of having them baked in here.
//
// `mode` is a lane and not a pipeline - that is P2's whole thesis. A card, its label and its
// image differ by one float and stay in one run; the alternative is GPUI's per-kind pipelines,
// which is what forces its BoundsTree (guardrail 1).
//
// The modes that leave a lane unused pass zeros; `instance.ms` says which lane means what.
export function drawUiInstance(view: ImageViewId, blend: BlendMode, inst: UiInstance): void {
	useRun(Pipeline.Ui, view == NO_VIEW ? void2dWhiteView() : view, false, blend);
	pushUiInstance(inst, originXOffset(), originYOffset());
}

export function drawUiInstancePart(
	view: ImageViewId, blend: BlendMode, inst: UiInstance, part: Bounds2D,
): void {
	useRun(Pipeline.Ui, view == NO_VIEW ? void2dWhiteView() : view, false, blend);
	pushUiInstancePart(inst, part, originXOffset(), originYOffset());
}

// A clip on turned axes is the command's, and then an instance's own clip rect is not read.
export function instancePartsAvailable(): boolean {
	const ctx: DrawContext2D = currentContext();
	return ctx.clip.uMax <= ctx.clip.uMin;
}

export function useGlyphRun(view: ImageViewId, blend: BlendMode): void {
	useRun(Pipeline.Ui, view == NO_VIEW ? void2dWhiteView() : view, false, blend);
}

export function glyphPageView(handle: GlyphPageHandle): ImageViewId {
	return void2dGlyphPageView(handle as int32);
}

export function uiInstancingAvailable(): boolean {
	const ctx: DrawContext2D = currentContext();
	return ctx.curEffect == NO_EFFECT;
}

// A filter records its subtree into an object-local target by subtracting the target's
// origin as each vertex is written. An instance carries its origin once, so the same
// subtraction applies there - and it has to be the same two numbers, or a filtered sprite
// lands somewhere else than a filtered anything else.
export function originXOffset(): float32 {
	const ctx: DrawContext2D = currentContext();
	return ctx.originX;
}

export function originYOffset(): float32 {
	const ctx: DrawContext2D = currentContext();
	return ctx.originY;
}

// True when the instanced path is legal for the state the emitter is in. The only thing that
// disqualifies it is a colour pipeline, which the sprite program does not have.
export function spriteInstancingAvailable(): boolean {
	const ctx: DrawContext2D = currentContext();
	return ctx.curEffect == NO_EFFECT;
}
