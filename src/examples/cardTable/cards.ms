// The cards: five in the hand and a discarded one, each a void2d face drawn once into a target and
// shown on a quad, the dissolve that eats the discard, and the second camera's highlight.

import { Vec3, Quat, vec3, quatBetween } from "../../math/math3d";
import { RenderState, BlendMode, FilterMode, Wrap } from "../../gpu/state";
import { PixelFormat } from "../../gpu/door";
import { RenderTarget } from "../../gpu/target";
import { Scene2D, NodeRef } from "../../void2d/node";
import "../../void2d/scene";
import { rgba } from "../../void2d/types";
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
import { TextureId, TextureUploadError, TextureAlpha } from "../../void3d/texture";
import { MeshId, MaterialId, addTargetTexture, writeUniforms } from "../../void3d/draw";
import { Transform3D, NodeId3D, setLayers } from "../../void3d/scene";
import { layerBit } from "../../void3d/layers";
import { noiseRamp } from "./placeholders";
import { block, cardBlock, context, material, place, scene, solid, stop, unlitBlock } from "./table";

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

const CARD_TARGET_WIDTH: int32 = 160;
const CARD_TARGET_HEIGHT: int32 = 224;
const CARD_CORNER: float32 = 14.0;
const CARD_NORMAL: Vec3 = { x: 0.0, y: 0.6, z: 0.8 };
const HAND_CENTER_X: float32 = -0.6;
const HAND_SPACING: float32 = 0.66;
const HAND_Z: float32 = 1.8;
const DISCARD_X: float32 = 2.6;
const DISCARD_Z: float32 = 1.0;

// The cards' faces, 0xRRGGBB through rgba() below: amber, red, blue, purple, ivory, and the
// discarded card's magenta.
const CARD_RED: Vec<float32> = [0.90, 0.85, 0.15, 0.60, 0.95];
const CARD_GREEN: Vec<float32> = [0.70, 0.15, 0.25, 0.25, 0.95];
const CARD_BLUE: Vec<float32> = [0.20, 0.12, 0.85, 0.75, 0.88];
const CARD_LETTERS: Vec<string> = ["A", "B", "C", "D", "E"];

let cardScenes: Vec<Scene2D> = [];
const dissolveKey: ProgramKey =
	ProgramKey.of(Program.UnlitTextured).withDissolve().withPremultiplied();
let dissolveBlock: UniformBlock = { store: 0, slot: 0, offset: 0, length: 0, generation: 0 };
let dissolveValues: Vec<float32> = movingDefaults(dissolveKey);

function premultipliedPass(): RenderState {
	const pass: RenderState = RenderState.defaults();
	return pass.withDepth(false, pass.depthTest).withBlendMode(BlendMode.AlphaAdd);
}

// A card's face: a rectangle in its colour (rounded when it may be transparent at the corners)
// and its letter, drawn by void2d into a target once.
function cardTarget(
	red: float32,
	green: float32,
	blue: float32,
	letter: string,
	rounded: boolean,
): RenderTarget {
	const ui: Scene2D = Scene2D.create(rgba(0.0, 0.0, 0.0, 0.0));
	const face: NodeRef = ui.rect(
		CARD_TARGET_WIDTH as float32, CARD_TARGET_HEIGHT as float32, rgba(red, green, blue, 1.0),
	);
	if (rounded) {
		face.setBoxStyle(BoxStyle.create(
			CornerRadii.uniform(CARD_CORNER), BorderWidths.uniform(0.0), rgba(0.0, 0.0, 0.0, 0.0),
		));
	}
	ui.add(face);
	ui.add(ui.label(letter, 72.0, rgba(1.0, 1.0, 1.0, 1.0)).at(14.0, 6.0));
	const target: RenderTarget =
		RenderTarget.allocate(CARD_TARGET_WIDTH, CARD_TARGET_HEIGHT, PixelFormat.Rgba8, true);
	ui.prepare(CARD_TARGET_WIDTH as float32, CARD_TARGET_HEIGHT as float32, 1.0);
	ui.drawTarget(target);
	cardScenes.push(ui);
	return target;
}

function targetTexture(target: RenderTarget, alpha: TextureAlpha): TextureId {
	const added: Result<TextureId, TextureUploadError> =
		addTargetTexture(context, target, FilterMode.Linear, Wrap.Clamp, alpha);
	if (added.ok) { return added.value; }
	stop(`a card's target texture was refused: ${added.error.toString()}`);
	unreachable;
}

function cardRotation(): Quat {
	return quatBetween(vec3(0.0, 0.0, 1.0), CARD_NORMAL.normalized());
}

// The card stands on the table with its lower edge just above it, leaning back.
function cardCenter(x: float32, z: float32): Vec3 {
	return vec3(x, 0.5 * CARD_HEIGHT * CARD_NORMAL.normalized().z + 0.03, z);
}

function cardAt(x: float32, z: float32): Transform3D {
	return {
		position: cardCenter(x, z), rotation: cardRotation(),
		scale: vec3(CARD_WIDTH, CARD_HEIGHT, 1.0),
	};
}

export function handCard(index: int32, shown: MeshId): NodeId3D {
	const target: RenderTarget = cardTarget(
		CARD_RED[index], CARD_GREEN[index], CARD_BLUE[index], CARD_LETTERS[index], true,
	);
	const faceTexture: TextureId = targetTexture(target, TextureAlpha.Premultiplied);
	const base: Material = Material.keyed(
		ProgramKey.of(Program.UnlitTextured).withPremultiplied().withCutout(), premultipliedPass(),
		Phase.Alpha,
	).withShadows(ShadowCasting.On, false).withShadowCulling(ShadowCulling.CullFront);
	const made: MaterialId = material({ ...base, texture: faceTexture, uniforms: cardBlock() });
	const x: float32 = HAND_CENTER_X + ((index - 2) as float32) * HAND_SPACING;
	return place(scene.rootId(), cardAt(x, HAND_Z), shown, made);
}

// The discarded card is a premultiplied dissolve over the same kind of target as the hand.
export function discardCard(shown: MeshId): NodeId3D {
	const target: RenderTarget = cardTarget(0.80, 0.25, 0.70, "X", false);
	const faceTexture: TextureId = targetTexture(target, TextureAlpha.Premultiplied);
	const base: Material = Material.keyed(dissolveKey, premultipliedPass(), Phase.Alpha)
		.withShadows(ShadowCasting.On, false).withShadowCulling(ShadowCulling.CullFront);
	const edge: int32 = movingBase(dissolveKey) + MOVING_DISSOLVE_EDGE_COLOR;
	for (let i = 0; i < 4; i++) { dissolveValues[UNLIT_MATERIAL_COLOR + i] = 1.0; }
	dissolveValues[movingBase(dissolveKey) + MOVING_DISSOLVE_EDGE_WIDTH] = 0.125;
	dissolveValues[edge] = 1.0;
	dissolveValues[edge + 1] = 0.45;
	dissolveValues[edge + 2] = 0.05;
	dissolveValues[edge + 3] = 1.0;
	dissolveBlock = block(dissolveValues);
	const made: MaterialId = material({
		...base, texture: faceTexture, dissolveTexture: noiseRamp(), uniforms: dissolveBlock,
	});
	return place(scene.rootId(), cardAt(DISCARD_X, DISCARD_Z), shown, made);
}

// The highlight lives on layer 1 only, so the first camera never draws it; it is a translucent
// yellow slab around one card, larger than the card.
export function highlight(shown: MeshId): NodeId3D {
	const base: Material = Material.ofKind(Program.UnlitTextured, MaterialKind.Alpha)
		.withShadows(ShadowCasting.Off, false);
	const made: MaterialId = material({
		...base, texture: solid(0x8026D9FF), uniforms: unlitBlock(),
	});
	const x: float32 = HAND_CENTER_X + ((HIGHLIGHTED - 2) as float32) * HAND_SPACING;
	const at: Transform3D = cardAt(x, HAND_Z);
	const node: NodeId3D = place(scene.rootId(), {
		...at,
		position: at.position + CARD_NORMAL.normalized().scaled(0.02),
		scale: vec3(CARD_WIDTH * HIGHLIGHT_SCALE, CARD_HEIGHT * HIGHLIGHT_SCALE, 1.0),
	}, shown, made);
	setLayers(scene, node, layerBit(1));
	return node;
}

// Rises to the threshold, holds, and falls back; the period is 160 frames.
export function dissolveAt(frame: int32): float32 {
	const t: int32 = frame % 160;
	if (t < DISSOLVE_HOLD_START) {
		return DISSOLVE_THRESHOLD * (t as float32) / (DISSOLVE_HOLD_START as float32);
	}
	if (t < DISSOLVE_HOLD_END) { return DISSOLVE_THRESHOLD; }
	return DISSOLVE_THRESHOLD * ((160 - t) as float32) / ((160 - DISSOLVE_HOLD_END) as float32);
}

export function writeDissolve(frame: int32): boolean {
	dissolveValues[movingBase(dissolveKey) + MOVING_DISSOLVE_THRESHOLD] = dissolveAt(frame);
	return writeUniforms(context, dissolveBlock, dissolveValues).ok;
}
