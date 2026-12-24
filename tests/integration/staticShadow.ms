import { gfxSetup, fbWidth, fbHeight } from "../../src/host/gpu";
import { Vec3, Vec4, vec3, quatBetween } from "../../src/math/math3d";
import { Material, MaterialKind, ShadowCasting, UniformBlock } from "../../src/void3d/material";
import { MeshData, MeshError, Rgba, addQuad } from "../../src/void3d/meshData";
import {
	Program, MATERIAL_UNIFORM_SLOT, MATERIAL_UNIFORM_LENGTH, VERTEX_UNIFORM_LENGTH,
	LIGHT_UNIFORM_LENGTH,
} from "../../src/void3d/gpu3d";
import {
	DrawContext, DrawItem, MeshId, MaterialId, MeshUploadError, MaterialError,
	addMeshData, addMaterial, reserveUniforms, writeUniforms,
} from "../../src/void3d/draw";
import { UniformError } from "../../src/void3d/uniformPool";
import {
	Scene3D, Transform3D, NodeId3D, SceneError, LightKind, LightInstance, LightError,
	addMeshNode, addLightNode, setAmbient, setLocal, refresh, collectLights,
} from "../../src/void3d/scene";
import { Camera3D, CameraView, CameraError, ProjectionKind } from "../../src/void3d/camera";
import { LowResView } from "../../src/void3d/blit";
import {
	attachCubeShadow, attachShadow, attachSpotShadow, setCameraView,
} from "../../src/void3d/renderer";
import {
	DirShadowMap, ShadowError, ShadowMode, DIR_SHADOW_UNIFORM_LENGTH,
} from "../../src/void3d/dirShadowMap";
import {
	ForwardRenderer, ForwardError, FORWARD_UNIFORM_LENGTH, renderFrame as renderForward,
} from "../../src/void3d/forwardRenderer";
import {
	voidCaptureBackend, voidCaptureGrab, voidCapturePixel, voidCaptureEnvInt, voidCaptureExit,
} from "../capture/capture.h";

@include("../../src/host/bridge.h");
extern function voidRunConfigured(
	w: int32, h: int32, sampleCount: int32, highDpi: int32,
	init: () => void, frame: () => void,
): void;

const WIDTH: int32 = 320;
const HEIGHT: int32 = 240;
const WORLD_PER_TEXEL: float32 = 0.02;
const GREY: Vec4 = { x: 0.2, y: 0.2, z: 0.2, w: 1.0 };
const WHITE: Rgba = { red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0 };
const RED: Rgba = { red: 1.0, green: 0.0, blue: 0.0, alpha: 1.0 };
const SCREEN: LowResView = { width: 320, height: 240, scale: 1, offsetX: 0.0, offsetY: 0.0 };
// The cached map fits the static casters alone, so the ground is static and wide enough that D
// stays inside its box.
const GROUND_HALF: float32 = 5.0;
const CASTER_HALF: float32 = 0.4;
const CASTER_HEIGHT: float32 = 1.0;
const TO_LIGHT: Vec3 = { x: 1.0, y: 2.0, z: 0.0 };
const SHIFT: float32 = 0.5;
// Where a spot or a point light stands, toward TO_LIGHT from the ground's middle.
const LAMP: Vec3 = { x: 4.0, y: 8.0, z: 0.0 };
const STATIC_FIRST: float32 = -1.5;
const STATIC_MOVED: float32 = -0.5;
const DYNAMIC_FIRST: float32 = 1.0;
const DYNAMIC_MOVED: float32 = 1.8;
const SHADOW_SIZE: int32 = 512;
const FRAMES: int32 = 3;
const mixed: boolean = voidCaptureEnvInt("VOID_STATIC_SHADOW_MIXED", 0) != 0;
const lamp: LightKind = lampKind(voidCaptureEnvInt("VOID_STATIC_SHADOW_LAMP", 0));
const control: boolean = voidCaptureEnvInt("VOID_STATIC_SHADOW_CONTROL", 0) != 0;
const context: DrawContext = DrawContext.withUniformCapacity(
	FORWARD_UNIFORM_LENGTH + DIR_SHADOW_UNIFORM_LENGTH + 3 * MATERIAL_UNIFORM_LENGTH,
);
const scene: Scene3D = Scene3D.create(context);
const forward: ForwardRenderer = makeForward();
const shadow: DirShadowMap = makeShadow();
let items: Vec<DrawItem> = [];
let cameraValues: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
let lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
let staticCaster: NodeId3D = scene.rootId();
let dynamicCaster: NodeId3D = scene.rootId();
let stage: int32 = 0;
let failures: int32 = 0;

// 0 the sun, 1 a spot, 2 a point light.
function lampKind(which: int32): LightKind {
	return which == 1 ? LightKind.Spot : which == 2 ? LightKind.Point : LightKind.Directional;
}

function modeName(): string {
	return `${lamp.toString()} ${mixed ? "mixed" : "static"}`;
}

function fail(message: string): void {
	console.log(`FAIL static shadow: ${modeName()} frame ${stage}: ${message}`);
	failures = failures + 1;
}

function makeForward(): ForwardRenderer {
	const made: Result<ForwardRenderer, ForwardError> = ForwardRenderer.create(context, GREY);
	if (made.ok) { return made.value; }
	unreachable;
}

function makeShadow(): DirShadowMap {
	const made: Result<DirShadowMap, ShadowError> = lamp == LightKind.Spot
		? DirShadowMap.createSpot(context, SHADOW_SIZE)
		: lamp == LightKind.Point ? DirShadowMap.createCube(context, SHADOW_SIZE)
		: DirShadowMap.create(context, SHADOW_SIZE);
	if (made.ok) { return made.value; }
	unreachable;
}

function material(isStatic: boolean): MaterialId {
	const reserved: Result<UniformBlock, UniformError> =
		reserveUniforms(context, MATERIAL_UNIFORM_SLOT, MATERIAL_UNIFORM_LENGTH);
	if (!reserved.ok) { unreachable; }
	const values: Vec<float32> = [4.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0];
	if (!writeUniforms(context, reserved.value, values).ok) { unreachable; }
	const added: Result<MaterialId, MaterialError> = addMaterial(context, {
		...Material.ofKind(Program.Lit, MaterialKind.Opaque).withShadows(ShadowCasting.On, true)
			.withStaticShadows(isStatic),
		uniforms: reserved.value,
	});
	if (added.ok) { return added.value; }
	console.log(`FAIL static shadow: a material was refused: ${added.error.toString()}`);
	voidCaptureExit(1);
	unreachable;
}

function horizontal(at: Vec3, y: float32, half: float32, color: Rgba, made: MaterialId): NodeId3D {
	let mesh: MeshData = MeshData.empty();
	const built: Result<int32, MeshError> = addQuad(
		mesh, vec3(-half, y, half), vec3(half, y, half), vec3(half, y, -half),
		vec3(-half, y, -half), vec3(0.0, 1.0, 0.0), color,
	);
	if (!built.ok) { unreachable; }
	const uploaded: Result<MeshId, MeshUploadError> = addMeshData(context, mesh);
	if (!uploaded.ok) { unreachable; }
	const placed: Result<NodeId3D, SceneError> =
		addMeshNode(scene, scene.rootId(), Transform3D.fromTranslation(at), uploaded.value, made);
	if (placed.ok) { return placed.value; }
	unreachable;
}

function init(): void {
	gfxSetup();
	const cached: MaterialId = material(true);
	const _ground: NodeId3D = horizontal(vec3(0.0, 0.0, 0.0), 0.0, GROUND_HALF, WHITE, cached);
	staticCaster =
		horizontal(vec3(STATIC_FIRST, 0.0, 0.0), CASTER_HEIGHT, CASTER_HALF, RED, cached);
	dynamicCaster =
		horizontal(vec3(DYNAMIC_FIRST, 0.0, 0.0), CASTER_HEIGHT, CASTER_HALF, RED, material(false));
	const sun: boolean = lamp == LightKind.Directional;
	const light: LightInstance = {
		kind: lamp, color: vec3(1.0, 1.0, 1.0), radius: sun ? 0.0 : 30.0, power: sun ? 1.0 : 400.0, priority: 0,
		shadows: !sun,
		shape: {
			angle: 1.4, verticalAngle: 1.4, falloff: 0.0, width: 0.0, height: 0.0, length: 0.0, capsuleRadius: 0.0,
		},
	};
	const front: Vec3 = vec3(0.0, 0.0, 0.0) - TO_LIGHT.normalized();
	const _light: NodeId3D = addLightNode(scene, scene.rootId(), {
		...Transform3D.fromTranslation(LAMP), rotation: quatBetween(vec3(0.0, 0.0, 1.0), front),
	}, light);
	setAmbient(scene, vec3(0.3, 0.3, 0.3));
	const mode: ShadowMode =
		control ? ShadowMode.Dynamic : mixed ? ShadowMode.Mixed : ShadowMode.Static;
	shadow.setShadowMode(mode);
	if (lamp == LightKind.Spot) {
		attachSpotShadow(forward.core, shadow);
	} else if (lamp == LightKind.Point) {
		attachCubeShadow(forward.core, shadow);
	} else {
		attachShadow(forward.core, shadow);
	}
}

function viewOf(): CameraView {
	const camera: Camera3D = {
		position: vec3(0.0, 4.0, 4.0), yaw: 0.0, pitch: 0.785398,
		nearPlane: 0.1, farPlane: 20.0,
		projection: {
			kind: ProjectionKind.Orthographic, worldPerTexel: WORLD_PER_TEXEL, snap: false,
		},
	};
	const view: Result<CameraView, CameraError> = camera.resolve(WIDTH, HEIGHT);
	if (view.ok) { return view.value; }
	unreachable;
}

function greenUnder(view: CameraView, casterX: float32): int64 {
	const under: float32 = lamp == LightKind.Directional ? casterX - SHIFT * CASTER_HEIGHT
		: LAMP.x + (casterX - LAMP.x) * LAMP.y / (LAMP.y - CASTER_HEIGHT);
	const at: Vec3 = view.project(vec3(under, 0.0, 0.0), SCREEN);
	return (voidCapturePixel(0, at.x as int32, at.y as int32) >> 16) & 0xFF;
}

function lit(value: int64): boolean {
	return value >= 240;
}

function dark(value: int64): boolean {
	return value <= 100;
}

function check(view: CameraView): void {
	const staticOld: int64 = greenUnder(view, STATIC_FIRST);
	const staticNew: int64 = greenUnder(view, STATIC_MOVED);
	const dynamicOld: int64 = greenUnder(view, DYNAMIC_FIRST);
	const dynamicNew: int64 = greenUnder(view, DYNAMIC_MOVED);
	const open: int64 = greenUnder(view, 2.8);
	console.log(`static shadow: ${modeName()} frame ${stage} ground green under S first ` +
		`${staticOld}, S moved ${staticNew}, D first ${dynamicOld}, D moved ${dynamicNew}, ` +
		`open ${open}; cached redraws ${shadow.staticRedraws}`);
	if (!lit(open)) { fail(`the open ground drew green ${open}, darker than full light`); }
	if (stage == 0 && !dark(staticOld)) {
		fail(`no shadow under the static caster from the cached map (green ${staticOld})`);
	}
	if (stage == 1 && !dark(staticOld)) {
		fail(`the cached static shadow did not stay at the caster's old place ` +
			`(green ${staticOld}); in Mixed that shadow is the depth copy's`);
	}
	if (stage == 1 && !lit(staticNew)) {
		fail(`the moved static caster shadowed its new place before invalidateStatic ` +
			`(green ${staticNew})`);
	}
	if (stage == 2 && (!dark(staticNew) || !lit(staticOld))) {
		fail(`invalidateStatic did not redraw the cached map: old place ${staticOld}, ` +
			`new place ${staticNew}`);
	}
	const redraws: int32 = stage < 2 ? 1 : 2;
	if (shadow.staticRedraws != redraws) {
		fail(`the cached part was drawn ${shadow.staticRedraws} times, not ${redraws}`);
	}
	const dynamicAt: int64 = stage == 0 ? dynamicOld : dynamicNew;
	if (!mixed && !lit(dynamicAt)) {
		fail(`a dynamic caster shadowed a Static map (green ${dynamicAt})`);
	}
	if (mixed && !dark(dynamicAt)) {
		fail(`the dynamic caster cast no shadow over the copied map (green ${dynamicAt})`);
	}
	if (mixed && stage > 0 && !lit(dynamicOld)) {
		fail(`the dynamic caster's shadow stayed at its old place (green ${dynamicOld})`);
	}
}

function frame(): void {
	if (fbWidth() != WIDTH || fbHeight() != HEIGHT) { fail("the framebuffer size changed"); }
	if (stage == 1) {
		setLocal(scene, staticCaster, Transform3D.fromTranslation(vec3(STATIC_MOVED, 0.0, 0.0)));
		setLocal(scene, dynamicCaster, Transform3D.fromTranslation(vec3(DYNAMIC_MOVED, 0.0, 0.0)));
	}
	if (stage == 2) { shadow.invalidateStatic(); }
	if (refresh(scene, items) != 3) { fail("the scene does not draw its three quads"); }
	const collected: Result<int32, LightError> = collectLights(scene, lights);
	if (!collected.ok) { unreachable; }
	const view: CameraView = viewOf();
	view.writeCameraBlock(cameraValues);
	setCameraView(forward.core, view);
	const drawn: Result<int32, ForwardError> =
		renderForward(forward, items, cameraValues, lights, WIDTH, HEIGHT);
	if (!drawn.ok) { fail(`forward refused: ${drawn.error.toString()}`); }
	const readable: boolean = voidCaptureBackend() != 0;
	if (readable) {
		if (voidCaptureGrab(0) == 0) { fail("readback failed"); }
		check(view);
	}
	stage = stage + 1;
	if (stage < FRAMES) { return; }
	if (failures > 0) { voidCaptureExit(1); }
	if (!readable) {
		console.log(`static shadow: ${FRAMES} frames rendered, no readback backend to read them`);
		voidCaptureExit(3);
	}
	console.log(`PASS static shadow: ${modeName()} keeps the cached caster's shadow until ` +
		"invalidateStatic" + (mixed ? ", through the depth copy, under a moving dynamic shadow" : ""));
	voidCaptureExit(0);
}

voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
