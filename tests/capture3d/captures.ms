// The void3d frames the gate compares: VOID_CAPTURE3D names one capture, which draws 17 frames
// and writes frames 1, 6, 11 and 16 to $CAPTURE_PREFIX_<frame>.ppm (tools/build/captures.ms).

import {
	CampfireError,
	configureCampfire,
	configureCampfireCamera,
	configureCampfireFlameAnchor,
	configureCampfireForward,
	configureCampfireGreyGround,
	configureCampfireLogSpin,
	configureCampfireLookSchedule,
	configureCampfireParticles,
	configureCampfireRebuildAt,
	drawCampfireToScreen,
	frameCampfire,
	initCampfire,
	prepareCampfire,
} from "../../src/examples/campfireScene";
import { commit, endPass } from "../../src/gpu/door";
import { BlendMode } from "../../src/gpu/state";
import { beginScreenPass } from "../../src/gpu/target";
import { fbHeight, fbWidth } from "../../src/host/gpu";
import { Vec4 } from "../../src/math/math3d";
import { begin2d, end2d, fillQuad, flushTargets, setup2d } from "../../src/void2d/draw";
import { Color, rgba, vec2 } from "../../src/void2d/types";
import { DepthSource, PixelArtSettings } from "../../src/void3d/pixelArtRenderer";
import { configureCameraRig, frameCameraRig, initCameraRig } from "../integration/cameraRigFrame";
import { configureGltf, frameGltf, initGltf } from "../integration/gltfFrame";
import { framePerspective, initPerspective } from "../integration/perspectiveFrame";
import { configureReparent, frameReparent, initReparent } from "../integration/reparentFrame";
import { configureTextured, frameTextured, initTextured } from "../integration/texturedFrame";
import { configureUnlit, frameUnlit, initUnlit } from "../integration/unlitFrame";
import { GREY_GROUND } from "./greyGround";
import { env, exit } from "std/process";

@include("../../src/host/bridge.h");
@include("capture3d.h");
@compile("./capture3d.c");
extern function voidRunConfigured(
	w: int32,
	h: int32,
	sampleCount: int32,
	highDpi: int32,
	init: () => void,
	frame: () => void,
): void;
extern function captureSwapchain(frame: int32): void;
extern function captureQuit(): void;

const LAST_FRAME: int32 = 16;
const HUD_CLEAR: Vec4 = { x: 0.0, y: 0.0, z: 0.0, w: 1.0 };

function captured(width: int32, height: int32, init: () => void, draw: (frame: int32) => void): void {
	let frames: int32 = 0;
	voidRunConfigured(width, height, 1, 0, init, (): void => {
		draw(frames);
		if (frames == 1 || frames == 6 || frames == 11 || frames == LAST_FRAME) {
			captureSwapchain(frames);
		}
		if (frames == LAST_FRAME) {
			captureQuit();
		}
		frames = frames + 1;
	});
}

function campfire(settings: PixelArtSettings, palette: boolean, configure: () => void): void {
	configureCampfire(settings, palette);
	// The first baselines were taken before the camera had a snap (docs/VOID3D.md, M4 as built).
	configureCampfireCamera(false, 0.0);
	configure();
	captured(1280, 720, initCampfire, (_frame: int32): void => {
		frameCampfire();
	});
}

function plain(): void {}

function particles(): void {
	configureCampfireParticles(true);
}

function forward(): void {
	configureCampfireForward(true);
	configureCampfireParticles(true);
}

function small(init: () => void, draw: (frame: int32) => void): void {
	captured(320, 240, init, draw);
}

function box(left: float32, top: float32, right: float32, bottom: float32, color: Color): void {
	fillQuad(
		vec2(left, top),
		vec2(right, top),
		vec2(right, bottom),
		vec2(left, bottom),
		color,
		BlendMode.Alpha,
	);
}

function drawHud(campfireOnTop: boolean): void {
	const prepared: Result<int32, CampfireError> = prepareCampfire();
	if (!prepared.ok) {
		console.log(`hud: the campfire was refused, ${prepared.error.toString()}`);
		exit(1);
	}
	begin2d(fbWidth() as float32, fbHeight() as float32, 1.0);
	box(40.0, 40.0, 360.0, 72.0, rgba(1.0, 1.0, 0.0, 1.0));
	box(40.0, 600.0, 1240.0, 690.0, rgba(0.0, 0.0, 0.0, 0.5));
	flushTargets();
	beginScreenPass(HUD_CLEAR);
	if (!campfireOnTop) {
		drawCampfireToScreen();
	}
	end2d();
	if (campfireOnTop) {
		drawCampfireToScreen();
	}
	endPass();
	commit();
}

function hud(campfireOnTop: boolean): void {
	configureCampfire(PixelArtSettings.full(), false);
	configureCampfireCamera(false, 0.0);
	captured(
		1280,
		720,
		(): void => {
			initCampfire();
			setup2d();
		},
		(_frame: int32): void => {
			drawHud(campfireOnTop);
		},
	);
}

function textured(throughPixelArt: boolean, outlined: boolean, rebuildFrame: int32): void {
	configureTextured(throughPixelArt, outlined, rebuildFrame);
	small(initTextured, frameTextured);
}

function gltf(throughPixelArt: boolean, rebuildFrame: int32): void {
	configureGltf(throughPixelArt, rebuildFrame);
	small(initGltf, frameGltf);
}

function unlit(throughPixelArt: boolean): void {
	configureUnlit(throughPixelArt);
	small(initUnlit, frameUnlit);
}

function cameraRig(throughPixelArt: boolean): void {
	configureCameraRig(throughPixelArt);
	small(initCameraRig, frameCameraRig);
}

function reparent(throughPixelArt: boolean): void {
	configureReparent(throughPixelArt);
	small(initReparent, frameReparent);
}

function run(name: string): void {
	const full: PixelArtSettings = PixelArtSettings.full();
	const direct: PixelArtSettings = { ...full, postPass: false };
	match (name) {
		"campfire" => campfire(full, false, plain),
		"palette" => campfire(full, true, plain),
		"preview" => campfire(PixelArtSettings.preview(), true, plain),
		"direct" => campfire(direct, false, plain),
		"depth" => campfire({ ...full, depthSource: DepthSource.DepthTexture }, false, plain),
		// Off Android the GPU context never changes, so only a rebuild asked for uploads twice.
		"rebuild" => campfire(full, false, (): void => configureCampfireRebuildAt(3)),
		"spin" => campfire(full, false, (): void => configureCampfireLogSpin(0.11)),
		"particles" => campfire(full, false, particles),
		"particlesRebuild" => campfire(full, false, (): void => {
			particles();
			configureCampfireRebuildAt(3);
		}),
		"look" => campfire(full, true, (): void => configureCampfireLookSchedule(true)),
		"greyDirect" =>
			campfire(direct, false, (): void => configureCampfireGreyGround(GREY_GROUND, false)),
		"greyCpu" =>
			campfire(direct, false, (): void => configureCampfireGreyGround(GREY_GROUND, true)),
		"greyPalette" =>
			campfire(full, true, (): void => configureCampfireGreyGround(GREY_GROUND, false)),
		"forward" => campfire(full, false, forward),
		"anchor" => campfire(full, false, (): void => {
			forward();
			configureCampfireFlameAnchor({ x: -0.5, y: -0.5 });
		}),
		"hud" => hud(false),
		"hudUnder" => hud(true),
		"perspective" => small(initPerspective, framePerspective),
		"textured" => textured(false, false, -1),
		"texturedPixelArt" => textured(true, false, -1),
		"texturedOutline" => textured(true, true, -1),
		"texturedRebuild" => textured(false, false, 3),
		"gltf" => gltf(false, -1),
		"gltfPixelArt" => gltf(true, -1),
		"gltfRebuild" => gltf(false, 3),
		"unlit" => unlit(false),
		"unlitPixelArt" => unlit(true),
		"cameraRig" => cameraRig(false),
		"cameraRigPixelArt" => cameraRig(true),
		"reparent" => reparent(false),
		"reparentPixelArt" => reparent(true),
		_ => {
			console.log(`FAIL captures: no capture named '${name}'`);
			exit(1);
		},
	};
}

run(env.get("VOID_CAPTURE3D"));
