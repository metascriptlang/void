// The cards: five in the hand and a discarded one, each a void2d face drawn once into a target and
// shown on a quad, the dissolve that eats the discard, and the second camera's highlight.

import { Vec3, vec3, quatBetween } from "../../math/math3d";
import { RenderState, BlendMode, FilterMode, Wrap } from "../../gpu/state";
import { PixelFormat } from "../../gpu/door";
import { RenderTarget } from "../../gpu/target";
import { Scene2D } from "../../void2d/node";
import "../../void2d/scene";
import { Color, rgba } from "../../void2d/types";
import { BoxStyle, CornerRadii, BorderWidths } from "../../void2d/boxStyle";
import {
	Program,
	ProgramKey,
	UNLIT_MATERIAL_COLOR,
	MOVING_DISSOLVE_THRESHOLD,
	MOVING_DISSOLVE_EDGE_WIDTH,
	MOVING_DISSOLVE_EDGE_COLOR,
	movingBase,
} from "../../void3d/gpu3d";
import {
	Material, Phase, MaterialKind, ShadowCasting, ShadowCulling, UniformBlock, movingDefaults,
} from "../../void3d/material";
import { TextureId, TextureAlpha } from "../../void3d/texture";
import { MeshId, addTargetTexture, writeUniforms } from "../../void3d/draw";
import { Transform3D, NodeId3D, setLayers } from "../../void3d/scene";
import { layerBit } from "../../void3d/layers";
import { noiseRamp } from "./placeholders";
import {
	block, cardBlock, context, made, material, place, scene, solid, unlitBlock,
} from "./table";

// The hand card the second camera highlights.
export const HIGHLIGHTED: int32 = 3;
// The dissolve reaches its hold at this frame and keeps it for DISSOLVE_HOLD_END - this frames.
export const DISSOLVE_HOLD_START: int32 = 20;
export const DISSOLVE_HOLD_END: int32 = 100;
export const DISSOLVE_THRESHOLD: float32 = 0.5;
export const CARD_WIDTH: float32 = 1.0;
export const CARD_HEIGHT: float32 = 1.4;
// The highlight is this many times the card, so its margin lies over the board.
export const HIGHLIGHT_SCALE: float32 = 1.5;

const DISSOLVE_PERIOD: int32 = 160;
const CARD_TARGET_WIDTH: int32 = 160;
const CARD_TARGET_HEIGHT: int32 = 224;
const CARD_CORNER: float32 = 14.0;
const CARD_NORMAL: Vec3 = { x: 0.0, y: 0.6, z: 0.8 };
const HAND_CENTER_X: float32 = -0.6;
const HAND_SPACING: float32 = 0.66;
const HAND_Z: float32 = 1.8;
const DISCARD_X: float32 = 2.6;
const DISCARD_Z: float32 = 1.0;

struct CardFace {
	color: Color;
	letter: string;
}

const HAND_FACES: Vec<CardFace> = [
	{ color: rgba(0.90, 0.70, 0.20, 1.0), letter: "A" },
	{ color: rgba(0.85, 0.15, 0.12, 1.0), letter: "B" },
	{ color: rgba(0.15, 0.25, 0.85, 1.0), letter: "C" },
	{ color: rgba(0.60, 0.25, 0.75, 1.0), letter: "D" },
	{ color: rgba(0.95, 0.95, 0.88, 1.0), letter: "E" },
];
const DISCARD_FACE: CardFace = { color: rgba(0.80, 0.25, 0.70, 1.0), letter: "X" };

let cardScenes: Vec<Scene2D> = [];
const dissolveKey = ProgramKey.of(Program.UnlitTextured).withDissolve().withPremultiplied();
let dissolveBlock: UniformBlock = { store: 0, slot: 0, offset: 0, length: 0, generation: 0 };
let dissolveValues: Vec<float32> = movingDefaults(dissolveKey);

function premultipliedPass(): RenderState {
	const pass = RenderState.defaults();
	return pass.withDepth(false, pass.depthTest).withBlendMode(BlendMode.AlphaAdd);
}

// A card's face: a rectangle in its colour (rounded when it may be transparent at the corners)
// and its letter, drawn by void2d into a target once.
function drawnFace(face: CardFace, rounded: boolean): TextureId {
	const width = CARD_TARGET_WIDTH as float32;
	const height = CARD_TARGET_HEIGHT as float32;
	const ui = Scene2D.create(rgba(0.0, 0.0, 0.0, 0.0));
	const card = ui.rect(width, height, face.color);
	if (rounded) {
		card.setBoxStyle(BoxStyle.create(
			CornerRadii.uniform(CARD_CORNER), BorderWidths.uniform(0.0), rgba(0.0, 0.0, 0.0, 0.0),
		));
	}
	ui.add(card);
	ui.add(ui.label(face.letter, 72.0, rgba(1.0, 1.0, 1.0, 1.0)).at(14.0, 6.0));
	const target =
		RenderTarget.allocate(CARD_TARGET_WIDTH, CARD_TARGET_HEIGHT, PixelFormat.Rgba8, true);
	ui.prepare(width, height, 1.0);
	ui.drawTarget(target);
	cardScenes.push(ui);
	return made(
		addTargetTexture(
			context, target, FilterMode.Linear, Wrap.Clamp, TextureAlpha.Premultiplied,
		),
		"a card's target texture",
	);
}

// The card stands on the table with its lower edge just above it, leaning back.
function cardAt(x: float32, z: float32): Transform3D {
	const normal = CARD_NORMAL.normalized();
	return {
		position: vec3(x, 0.5 * CARD_HEIGHT * normal.z + 0.03, z),
		rotation: quatBetween(vec3(0.0, 0.0, 1.0), normal),
		scale: vec3(CARD_WIDTH, CARD_HEIGHT, 1.0),
	};
}

function handAt(index: int32): Transform3D {
	return cardAt(HAND_CENTER_X + ((index - 2) as float32) * HAND_SPACING, HAND_Z);
}

export function handCard(index: int32, shown: MeshId): NodeId3D {
	const texture = drawnFace(HAND_FACES[index], true);
	const base = Material.keyed(
		ProgramKey.of(Program.UnlitTextured).withPremultiplied().withCutout(), premultipliedPass(),
		Phase.Alpha,
	).withShadows(ShadowCasting.On, false).withShadowCulling(ShadowCulling.CullFront);
	return place(handAt(index), shown, material({ ...base, texture, uniforms: cardBlock() }));
}

// The discarded card is a premultiplied dissolve over the same kind of target as the hand.
export function discardCard(shown: MeshId): NodeId3D {
	const texture = drawnFace(DISCARD_FACE, false);
	const base = Material.keyed(dissolveKey, premultipliedPass(), Phase.Alpha)
		.withShadows(ShadowCasting.On, false).withShadowCulling(ShadowCulling.CullFront);
	const moving = movingBase(dissolveKey);
	const edge = moving + MOVING_DISSOLVE_EDGE_COLOR;
	for (let i = 0; i < 4; i++) { dissolveValues[UNLIT_MATERIAL_COLOR + i] = 1.0; }
	dissolveValues[moving + MOVING_DISSOLVE_EDGE_WIDTH] = 0.125;
	dissolveValues[edge] = 1.0;
	dissolveValues[edge + 1] = 0.45;
	dissolveValues[edge + 2] = 0.05;
	dissolveValues[edge + 3] = 1.0;
	dissolveBlock = block(dissolveValues);
	const dissolving = material({
		...base, texture, dissolveTexture: noiseRamp(), uniforms: dissolveBlock,
	});
	return place(cardAt(DISCARD_X, DISCARD_Z), shown, dissolving);
}

// The highlight lives on layer 1 only, so the first camera never draws it; it is a translucent
// yellow slab around one card, larger than the card.
export function highlight(shown: MeshId): void {
	const base = Material.ofKind(Program.UnlitTextured, MaterialKind.Alpha)
		.withShadows(ShadowCasting.Off, false);
	const yellow = material({ ...base, texture: solid(0x8026D9FF), uniforms: unlitBlock() });
	const card = handAt(HIGHLIGHTED);
	const slab: Transform3D = {
		...card,
		position: card.position + CARD_NORMAL.normalized().scaled(0.02),
		scale: vec3(CARD_WIDTH * HIGHLIGHT_SCALE, CARD_HEIGHT * HIGHLIGHT_SCALE, 1.0),
	};
	setLayers(scene, place(slab, shown, yellow), layerBit(1));
}

// Rises to the threshold, holds, and falls back.
export function dissolveAt(frame: int32): float32 {
	const t = frame % DISSOLVE_PERIOD;
	if (t < DISSOLVE_HOLD_START) {
		return DISSOLVE_THRESHOLD * (t as float32) / (DISSOLVE_HOLD_START as float32);
	}
	if (t < DISSOLVE_HOLD_END) { return DISSOLVE_THRESHOLD; }
	return DISSOLVE_THRESHOLD * ((DISSOLVE_PERIOD - t) as float32) /
		((DISSOLVE_PERIOD - DISSOLVE_HOLD_END) as float32);
}

export function writeDissolve(frame: int32): boolean {
	dissolveValues[movingBase(dissolveKey) + MOVING_DISSOLVE_THRESHOLD] = dissolveAt(frame);
	return writeUniforms(context, dissolveBlock, dissolveValues).ok;
}
