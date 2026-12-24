import { fbWidth, fbHeight } from "../../host/gpu";
import { LIGHT_UNIFORM_LENGTH } from "../../void3d/gpu3d";
import { DrawItem } from "../../void3d/draw";
import { Renderer, setCameraView } from "../../void3d/renderer";
import {
	PixelArtError,
	renderFrame,
	prepareFrame,
	drawToScreen,
} from "../../void3d/pixelArtRenderer";
import {
	ForwardError,
	renderFrame as renderForwardFrame,
	prepareFrame as prepareForwardFrame,
	drawToScreen as drawForwardToScreen,
} from "../../void3d/forwardRenderer";
import { vertexCount } from "../../void3d/meshData";
import { collectLights, refresh } from "../../void3d/scene";
import { CameraView, CAMERA_BLOCK_LENGTH } from "../../void3d/camera";
import { CampfireError, reported, stepFailed, context, renderer, forward, tree } from "./stage";
import { flicker } from "./lights";
import { stepParticles } from "./particles";
import { poseAnimations, advanceAnimations } from "./animations";
import { applyLookSchedule } from "./look";
import { campfireCamera, keepShown } from "./camera";
import { rebuildWhenAsked } from "./rebuild";
import { sceneIsReady } from "./setup";

enum FrameShare {
	Alone,
	Shared,
}

let forwardWanted: boolean = false;

// The draw list the tree writes into, owned here and reused every frame.
let sceneItems: Vec<DrawItem> = [];

let lightParams: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
let cameraParams: Vec<float32> = new Array(CAMERA_BLOCK_LENGTH);
let frameIndex: int32 = 0;

// Draws through the forward preset instead of the pixel-art one.
export function configureCampfireForward(on: boolean): void {
	forwardWanted = on;
}

// Everything a frame moves in the scene before it is drawn, whichever preset draws it.
function stepScene(): Result<void, CampfireError> {
	flicker(frameIndex);
	try poseAnimations();
	// Sync the world matrices and rewrite the list in place. The structure only changes once,
	// at setup, so every later frame takes the rewrite path and allocates nothing.
	const drawn: int32 = refresh(tree, sceneItems);
	if (drawn == 0) { return Result.err(stepFailed("the scene has nothing to draw")); }
	// Lights are read out of the synced tree: a light's position and direction are its world
	// matrix, so collecting before `refresh` would read the previous frame's.
	const lit = collectLights(tree, lightParams);
	if (!lit.ok) {
		return Result.err(stepFailed(`the lights were refused, ${lit.error.toString()}`));
	}
	if (!stepParticles()) {
		return Result.err(stepFailed("a particle emitter failed to step or draw"));
	}
	return Result.ok(null);
}

function refused(error: CampfireError, what: string, why: string): CampfireError {
	return reported(error, `${what} was refused, ${why}`);
}

function lookThrough(core: Renderer, view: CameraView): void {
	view.writeCameraBlock(cameraParams);
	setCameraView(core, view);
}

function finishFrame(): void {
	if (!advanceAnimations()) { return; }
	frameIndex = frameIndex + 1;
	rebuildWhenAsked(frameIndex);
}

// The campfire through the forward preset, one texel per framebuffer pixel. The preset has no
// sub-pixel blit offset, so a snapped camera stays on the pixel grid.
function frameForward(share: FrameShare): Result<int32, CampfireError> {
	const width: int32 = fbWidth();
	const height: int32 = fbHeight();
	const resolved = campfireCamera(width, height, frameIndex).resolve(width, height);
	if (!resolved.ok) {
		const why = resolved.error.toString();
		return Result.err(refused(CampfireError.CameraRefused, "the camera", why));
	}
	lookThrough(forward.core, resolved.value);
	try stepScene();
	const rendered: Result<int32, ForwardError> = share == FrameShare.Alone ?
		renderForwardFrame(forward, sceneItems, cameraParams, lightParams, width, height) :
		prepareForwardFrame(forward, sceneItems, cameraParams, lightParams, width, height);
	if (!rendered.ok) {
		const why = rendered.error.toString();
		return Result.err(refused(CampfireError.ForwardFrameRefused, "the forward frame", why));
	}
	keepShown(
		resolved.value,
		{ width: width, height: height, scale: 1, offsetX: 0.0, offsetY: 0.0 },
		height,
	);
	finishFrame();
	return Result.ok(rendered.value);
}

// The low-res target's size does not depend on the camera, so the view is made twice: once
// to learn the texel grid the camera snaps to, and once with the remainder that snap left.
function framePixelArt(share: FrameShare): Result<int32, CampfireError> {
	const width: int32 = fbWidth();
	const height: int32 = fbHeight();
	const noRemainder: float32 = 0.0;
	const grid = renderer.viewFor(width, height, noRemainder, noRemainder);
	if (!grid.ok) {
		const why = grid.error.toString();
		return Result.err(refused(CampfireError.ViewRefused, "the low-res view", why));
	}
	const texelWidth: int32 = grid.value.width;
	const texelHeight: int32 = grid.value.height;
	const resolved =
		campfireCamera(texelWidth, texelHeight, frameIndex).resolve(texelWidth, texelHeight);
	if (!resolved.ok) {
		const why = resolved.error.toString();
		return Result.err(refused(CampfireError.CameraRefused, "the camera", why));
	}
	const viewed = renderer.viewFor(
		width,
		height,
		resolved.value.remainderX,
		resolved.value.remainderY,
	);
	if (!viewed.ok) {
		const why = viewed.error.toString();
		return Result.err(refused(CampfireError.ViewRefused, "the remainder view", why));
	}
	lookThrough(renderer.core, resolved.value);
	try stepScene();
	applyLookSchedule(frameIndex);
	const rendered: Result<int32, PixelArtError> = share == FrameShare.Alone ?
		renderFrame(renderer, sceneItems, cameraParams, lightParams, viewed.value) :
		prepareFrame(renderer, sceneItems, cameraParams, lightParams, viewed.value);
	if (!rendered.ok) {
		const why = rendered.error.toString();
		return Result.err(refused(CampfireError.PixelArtFrameRefused, "the frame", why));
	}
	keepShown(resolved.value, viewed.value, height);
	finishFrame();
	return Result.ok(rendered.value);
}

function makeFrame(share: FrameShare): Result<int32, CampfireError> {
	if (!sceneIsReady()) { return Result.err(CampfireError.SetupRefused); }
	return forwardWanted ? frameForward(share) : framePixelArt(share);
}

export function frameCampfire(): void {
	const _drawn = makeFrame(FrameShare.Alone);
}

// Refused: nothing to draw to the screen, and the caller still owns the screen pass and commit.
export function prepareCampfire(): Result<int32, CampfireError> {
	return makeFrame(FrameShare.Shared);
}

export function drawCampfireToScreen(): void {
	if (forwardWanted) {
		drawForwardToScreen(forward);
	} else {
		drawToScreen(renderer);
	}
}

// What the bench stage reads. Every field is a length that a steady frame must not move: the
// draw list, the tree's node table and its descent stack, the uniform pool, the mesh table and
// the pipeline cache. "Frame state is preallocated... nothing in `frame` allocates"
// (docs/VOID3D.md, Data types) is a claim about exactly these, and a growth of zero across a
// long run is what makes it a measurement instead of an intention.
//
// The DRC ledger (`-DMS_DRC_LEDGER`) is deliberately not what this uses. It was tried: it
// counts typed ref objects and reports alloc=0 for a `Vec` and for a string, so on a renderer
// built from structs and `Vec` it would pass while measuring nothing. A gate that cannot fail
// is worse than no gate.
export struct CampfireStats {
	drawItems: int32;
	nodes: int32;
	meshes: int32;
	rebuildable: int32;
	pipelines: int32;
	uniforms: int32;
	stack: int32;
}

export function campfireStats(): CampfireStats {
	let rebuildable: int32 = 0;
	for (let i = 0; i < (context.meshData.length as int32); i++) {
		if (context.meshData[i].vertexCount() > 0) { rebuildable = rebuildable + 1; }
	}
	return {
		drawItems: sceneItems.length as int32,
		nodes: tree.nodeCount(),
		meshes: context.meshes.length as int32,
		rebuildable: rebuildable,
		pipelines: context.pipelines.entries.length as int32,
		uniforms: context.uniforms.used,
		stack: tree.stack.length as int32,
	};
}
