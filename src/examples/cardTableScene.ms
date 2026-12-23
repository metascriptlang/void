// A card table: the end-to-end consumer of void3d's M33 to M43, built only from Void's public
// API with procedural placeholder assets (docs/VOID3D.md, "M44 as built").
//
//   a board         a normal-mapped textured quad that receives the sun's shadow (M35, M37)
//   a hand          five cards, each a void2d render target on a quad (M27), overlapping and
//                   reordered every few frames with a per-node render order (M43)
//   a discard       one more card that dissolves with an emissive-looking edge (M36)
//   a sun           a directional light with a shadow map (M35)
//   two torches     particle emitters with Godot's turbulence and initial speed (M38), a point
//                   light each, and an emissive bowl (M37)
//   a highlight     drawn by a second camera on layer 1 into a transparent target, composited
//                   premultiplied over the first view (M40)
//   a label         text in the world, turned to face the camera (M41)
//
// `setupCardTable` makes everything, `frameCardTable` draws one frame and allocates nothing; the
// context, the placeholder assets, the cards and the torches are the modules of cardTable/.
// The entry (mainCardTable.ms) and the readback test (tests/integration/cardTable.ms) share
// both. A featureless setup keeps every object and turns each feature off.

import { gfxSetup } from "../host/gpu";
import { Vec3, Vec4, Mat4, vec3, quatBetween } from "../math/math3d";
import { RenderState } from "../gpu/state";
import { endPass, commit } from "../gpu/door";
import { beginScreenPass } from "../gpu/target";
import { Scene2D, NodeRef } from "../void2d/node";
import "../void2d/scene";
import { setup2d } from "../void2d/draw";
import { rgba, targetTile, whiteTile } from "../void2d/types";
import {
	Program,
	ProgramKey,
	VERTEX_UNIFORM_LENGTH,
	LIGHT_UNIFORM_LENGTH,
} from "../void3d/gpu3d";
import { Material, Phase, ShadowCasting } from "../void3d/material";
import { DrawItem, MeshId, MaterialId } from "../void3d/draw";
import {
	Scene3D,
	Transform3D,
	NodeId3D,
	SceneError,
	LightKind,
	LightInstance,
	LightError,
	NO_NODE_ID,
	addLightNode,
	addCameraAt,
	setActiveCamera,
	setCameraLayers,
	cameraViewOf,
	setVisible,
	setRenderOrder,
	setAmbient,
	refresh,
	refreshFor,
	syncWorld,
	collectLights,
	collectLightsFor,
} from "../void3d/scene";
import { layerBit } from "../void3d/layers";
import { Camera3D, CameraView, CameraError, ProjectionKind } from "../void3d/camera";
import { ANCHOR_CENTER } from "../void3d/billboard";
import { attachShadow, setCameraView } from "../void3d/renderer";
import { DirShadowMap, ShadowError } from "../void3d/dirShadowMap";
import {
	ForwardRenderer,
	ForwardError,
	prepareFrame as prepareForward,
	endPrepared,
	drawToScreen as drawForwardToScreen,
} from "../void3d/forwardRenderer";
import {
	WorldLabel,
	WorldLabelStyle,
	WorldLabelError,
	faceCamera,
	refreshLabel,
} from "../void3d/worldLabel";
import { discardCard, handCard, highlight, writeDissolve } from "./cardTable/cards";
import { boardMesh, cardQuad, feltTile, stitchNormals } from "./cardTable/placeholders";
import { HAND_SIZE, context, litBlock, material, place, scene, stop } from "./cardTable/table";
import { flicker, lightTorches, plantTorches, stepTorches } from "./cardTable/torches";

export { HAND_SIZE } from "./cardTable/table";
export {
	HIGHLIGHTED,
	DISSOLVE_HOLD_START,
	DISSOLVE_HOLD_END,
	DISSOLVE_THRESHOLD,
	CARD_WIDTH,
	CARD_HEIGHT,
	HIGHLIGHT_SCALE,
	dissolveAt,
} from "./cardTable/cards";
export { TORCH_X, TORCH_Z, FLAME_BASE } from "./cardTable/torches";

export enum CardTableError {
	Camera,
	Lights,
	Forward,
	Overlay,
	Particles,
	Label,
}

// The hand's cards overlap, and these two swap their render orders every SWAP_PERIOD frames:
// one is on top for a period and the other for the next.
export const SWAP_LOW: int32 = 1;
export const SWAP_HIGH: int32 = 2;
export const SWAP_PERIOD: int32 = 12;
export const TO_LIGHT: Vec3 = { x: -0.6, y: 1.0, z: -1.0 };
export const LABEL_POSITION: Vec3 = { x: 0.0, y: 1.5, z: -2.4 };
export const LABEL_PIXELS_PER_UNIT: float32 = 100.0;

const SHADOW_SIZE: int32 = 1024;
const SHADOW_OPACITY: float32 = 0.8;
const CLEAR: Vec4 = { x: 0.04, y: 0.05, z: 0.10, w: 1.0 };
const TRANSPARENT: Vec4 = { x: 0.0, y: 0.0, z: 0.0, w: 0.0 };
const SCREEN_CLEAR: Vec4 = { x: 0.0, y: 0.0, z: 0.0, w: 1.0 };

let featureless: boolean = false;
const forward: ForwardRenderer = makeForward(CLEAR);
const overlay: ForwardRenderer = makeForward(TRANSPARENT);
const shadow: DirShadowMap = makeShadow();
let items: Vec<DrawItem> = [];
let overlayItems: Vec<DrawItem> = [];
let cameraValues: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
let overlayValues: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
let lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
let overlayLights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
let mainCamera: NodeId3D = NO_NODE_ID;
let overlayCamera: NodeId3D = NO_NODE_ID;
let handNodes: Vec<NodeId3D> = [];
let discardNode: NodeId3D = NO_NODE_ID;
let highlightNode: NodeId3D = NO_NODE_ID;
let label: WorldLabel | null = null;
const display: Scene2D = Scene2D.create(rgba(0.0, 0.0, 0.0, 0.0));
const displaySprite: NodeRef = display.sprite(whiteTile(1.0, 1.0));
let displayEpoch: int32 = 0;

function makeForward(background: Vec4): ForwardRenderer {
	const made: Result<ForwardRenderer, ForwardError> =
		ForwardRenderer.create(context, background);
	if (made.ok) { return made.value; }
	stop(`a forward preset was refused: ${made.error.toString()}`);
	unreachable;
}

function makeShadow(): DirShadowMap {
	const made: Result<DirShadowMap, ShadowError> = DirShadowMap.create(context, SHADOW_SIZE);
	if (made.ok) { return made.value; }
	stop(`the shadow map was refused: ${made.error.toString()}`);
	unreachable;
}

function board(): void {
	const base: Material = Material.keyed(
		ProgramKey.of(Program.LitTextured).withNormalMap(), RenderState.defaults(), Phase.Opaque,
	).withShadows(ShadowCasting.Off, true);
	const made: MaterialId = material({
		...base, texture: feltTile(), normalTexture: stitchNormals(), uniforms: litBlock(),
	});
	const _board: NodeId3D = place(scene.rootId(), Transform3D.identity(), boardMesh(), made);
}

function sun(): void {
	const light: LightInstance = {
		kind: LightKind.Directional, color: vec3(1.0, 0.95, 0.85), radius: 0.0, power: 1.0,
		priority: 0,
	};
	const front: Vec3 = vec3(0.0, 0.0, 0.0) - TO_LIGHT.normalized();
	const _sun: NodeId3D = addLightNode(scene, scene.rootId(), {
		...Transform3D.identity(), rotation: quatBetween(vec3(0.0, 0.0, 1.0), front),
	}, light);
	setAmbient(scene, vec3(0.3, 0.3, 0.3));
}

// ---- Cameras -------------------------------------------------------------------------------

function cameraRequest(): Camera3D {
	return {
		position: vec3(0.0, 5.0, 6.0), yaw: 0.0, pitch: 0.77, orientation: null,
		nearPlane: 0.1, farPlane: 30.0,
		projection: { kind: ProjectionKind.Perspective, fovY: 0.95 },
	};
}

// Both cameras stand at one pose, so the overlay lines up with the first view; they differ in
// the layers they draw.
function cameraNode(): NodeId3D {
	return addCameraAt(scene, scene.rootId(), cameraRequest());
}

// ---- Setup ---------------------------------------------------------------------------------

export function setupCardTable(withoutFeatures: boolean): void {
	featureless = withoutFeatures;
	gfxSetup();
	setup2d();
	mainCamera = cameraNode();
	overlayCamera = cameraNode();
	setActiveCamera(scene, mainCamera);
	setCameraLayers(scene, overlayCamera, layerBit(1));
	board();
	sun();
	const shown: MeshId = cardQuad();
	for (let i = 0; i < HAND_SIZE; i++) { handNodes.push(handCard(i, shown)); }
	discardNode = discardCard(shown);
	highlightNode = highlight(shown);
	plantTorches();
	const style: WorldLabelStyle = {
		...WorldLabelStyle.plainStyle(LABEL_PIXELS_PER_UNIT),
		fontSize: 64.0, color: rgba(1.0, 1.0, 1.0, 1.0), anchor: ANCHOR_CENTER,
	};
	const made: Result<WorldLabel, WorldLabelError> =
		WorldLabel.create(scene, scene.rootId(), "TURN 2", style);
	if (!made.ok) { stop(`the label was refused: ${made.error.toString()}`); unreachable; }
	label = made.value;
	display.add(displaySprite);
	const _synced: int32 = syncWorld(scene);
	if (featureless) {
		setVisible(scene, made.value.node, false);
		return;
	}
	attachShadow(forward.core, shadow);
	shadow.opacity = SHADOW_OPACITY;
	lightTorches();
}

// ---- Frame ---------------------------------------------------------------------------------

// One of two orders for the swapped pair, by period: low then high, high then low.
function swapped(frame: int32): boolean {
	return (frame / SWAP_PERIOD) % 2 == 1;
}

function writeOrders(frame: int32): void {
	for (let i = 0; i < HAND_SIZE; i++) { setRenderOrder(scene, handNodes[i], i); }
	if (swapped(frame)) {
		setRenderOrder(scene, handNodes[SWAP_LOW], SWAP_HIGH);
		setRenderOrder(scene, handNodes[SWAP_HIGH], SWAP_LOW);
	}
}

export function tableView(width: int32, height: int32): Result<CameraView, CameraError> {
	const request: Result<Camera3D, CameraError> = cameraViewOf(scene, mainCamera);
	if (!request.ok) { return Result.err(request.error); }
	return request.value.resolve(width, height);
}

function overlayView(width: int32, height: int32): Result<CameraView, CameraError> {
	const request: Result<Camera3D, CameraError> = cameraViewOf(scene, overlayCamera);
	if (!request.ok) { return Result.err(request.error); }
	return request.value.resolve(width, height);
}

// The overlay's target is made by the second preset's first prepare and made again when the
// window resizes; the sprite that composites it holds the target's view, so it is renewed
// whenever the preset has made its targets again since the sprite last saw them.
function showOverlay(width: int32, height: int32): void {
	if (overlay.targetEpoch != displayEpoch) {
		displaySprite.setTile(
			targetTile(overlay.colorTarget, width as float32, height as float32).premultiplied(),
		);
		displaySprite.setSize(width as float32, height as float32);
		displayEpoch = overlay.targetEpoch;
	}
	display.prepare(width as float32, height as float32, 1.0);
}

export function frameCardTable(
	frame: int32,
	width: int32,
	height: int32,
): Result<int32, CardTableError> {
	if (!featureless) {
		writeOrders(frame);
		if (!writeDissolve(frame)) { return Result.err(CardTableError.Camera); }
		flicker(frame);
		if (!stepTorches()) { return Result.err(CardTableError.Particles); }
	}
	const first: Result<CameraView, CameraError> = tableView(width, height);
	if (!first.ok) { return Result.err(CardTableError.Camera); }
	const own: WorldLabel | null = label;
	if (own === null) { return Result.err(CardTableError.Label); }
	faceCamera(own, LABEL_POSITION, first.value.basis);
	const _redrawn: boolean = refreshLabel(own);
	const drawn: int32 = refresh(scene, items);
	const lit: Result<int32, LightError> = collectLights(scene, lights);
	if (!lit.ok) { return Result.err(CardTableError.Lights); }
	first.value.writeCameraBlock(cameraValues);
	setCameraView(forward.core, first.value);
	const prepared: Result<int32, ForwardError> =
		prepareForward(forward, items, cameraValues, lights, width, height);
	if (!prepared.ok) { return Result.err(CardTableError.Forward); }
	if (!featureless) {
		const second: Result<CameraView, CameraError> = overlayView(width, height);
		if (!second.ok) { return Result.err(CardTableError.Camera); }
		const _overlaid: int32 = refreshFor(scene, overlayCamera, overlayItems);
		const overlit: Result<int32, LightError> =
			collectLightsFor(scene, layerBit(1), overlayLights);
		if (!overlit.ok) { return Result.err(CardTableError.Lights); }
		second.value.writeCameraBlock(overlayValues);
		setCameraView(overlay.core, second.value);
		const prepared2: Result<int32, ForwardError> =
			prepareForward(overlay, overlayItems, overlayValues, overlayLights, width, height);
		if (!prepared2.ok) { return Result.err(CardTableError.Overlay); }
		showOverlay(width, height);
		endPrepared(overlay);
	}
	beginScreenPass(SCREEN_CLEAR);
	drawForwardToScreen(forward);
	if (!featureless) {
		display.drawScreen();
	}
	endPass();
	commit();
	return Result.ok(drawn);
}

// ---- Probes for the readback test ----------------------------------------------------------

export function handNode(index: int32): NodeId3D { return handNodes[index]; }
export function discardCardNode(): NodeId3D { return discardNode; }
export function ownLabel(): WorldLabel | null { return label; }
export function mainScene(): Scene3D { return scene; }

// A point on a card, in the card's own unit coordinates: x across (-0.5 left, 0.5 right) and y up
// (-0.5 at the lower edge, 0.5 at the upper one), in the world the last frame drew.
export function cardPoint(node: NodeId3D, across: float32, up: float32): Vec3 {
	const world: Result<Mat4, SceneError> = scene.worldOf(node);
	if (!world.ok) { unreachable; }
	return vec3(across, up, 0.0) * world.value;
}

// The point on the table the sun's ray from `point` reaches.
export function shadowOf(point: Vec3): Vec3 {
	const toLight: Vec3 = TO_LIGHT.normalized();
	return point - toLight.scaled(point.y / toLight.y);
}
