import { gfxSetup, fbWidth, fbHeight } from "../../src/host/gpu";
import { Vec3, Vec4, vec3, identity, quatBetween, scaled, cross } from "../../src/math/math3d";
import { Material, MaterialKind } from "../../src/void3d/material";
import { MeshData, MeshError, Rgba, addQuad, addSkinAttributes } from "../../src/void3d/meshData";
import { SkinPalette, create as createPalette } from "../../src/void3d/skinPalette";
import { SkinPose, bind as bindPose, syncSkinPose } from "../../src/void3d/skinPose";
import { SkinGeometry, bind as bindGeometry } from "../../src/void3d/skinGeometry";
import {
	Program, ProgramKey, withSkin, MATERIAL_UNIFORM_SLOT, MATERIAL_UNIFORM_LENGTH, VERTEX_UNIFORM_LENGTH,
	LIGHT_UNIFORM_LENGTH,
} from "../../src/void3d/gpu3d";
import {
	DrawContext, DrawItem, MeshId, MaterialId, MeshUploadError, MaterialError,
	addMeshData, addDynamicMeshData, addMaterial, reserveUniforms, writeUniforms,
} from "../../src/void3d/draw";
import { MorphData, MorphTarget, create as createMorph, rebased } from "../../src/void3d/morphGeometry";
import { UniformBlock } from "../../src/void3d/material";
import { UniformError } from "../../src/void3d/uniformPool";
import {
	Scene3D, Transform3D, NodeId3D, SceneError, LightKind, LightInstance, LightError,
	SceneMorph, addGroup, addMeshNode, addSkinMeshNode, addSkinMorphMeshNode, addLightNode, setAmbient, refresh,
	collectLights, setLocal, setVisible, bindSceneMorph, setMorphWeights,
} from "../../src/void3d/scene";
import { Camera3D, CameraView, CameraError, ProjectionKind } from "../../src/void3d/camera";
import {
	ForwardRenderer, ForwardError, FORWARD_UNIFORM_LENGTH, renderFrame,
} from "../../src/void3d/forwardRenderer";
import { setCameraPosition } from "../../src/void3d/renderer";
import { DOOR_STAT_DRAWS, doorFrameStat } from "../../src/gpu/doorGpu.ms";
import { Feature, hasFeature } from "../../src/gpu/feature";
import {
	voidCaptureBackend, voidCaptureGrab, voidCaptureEnvInt, voidCaptureExit, voidCaptureSlotsDiffer,
	voidCaptureUniform,
} from "../capture/capture.h";

@include("../../src/host/bridge.h");
extern function voidRunConfigured(
	w: int32, h: int32, sampleCount: int32, highDpi: int32,
	init: () => void, frame: () => void,
): void;

const WIDTH: int32 = 320;
const HEIGHT: int32 = 240;
const SIDE: int32 = 3;
const HALF: float32 = 0.5;
const EYE: Vec3 = { x: 0.0, y: 5.0, z: 5.0 };
const CUBES: int32 = SIDE * SIDE;
const MOVED_STAGE: int32 = 1;
const MORPH_STAGE: int32 = 3;
const GREY: Vec4 = { x: 0.2, y: 0.2, z: 0.2, w: 1.0 };
const WHITE: Rgba = { red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0 };
// 1 leaves the moved joint where frame 1 put it, 2 leaves the morphs half way.
const control: int32 = voidCaptureEnvInt("VOID_SKIN_JOINTS_CONTROL", 0);
const context: DrawContext = DrawContext.withUniformCapacity(
	FORWARD_UNIFORM_LENGTH + MATERIAL_UNIFORM_LENGTH * 2,
);
const scene: Scene3D = Scene3D.create(context);
const forward: ForwardRenderer = makeForward();
let rigid: Vec<NodeId3D> = [];
let skinned: Vec<NodeId3D> = [];
let morphed: Vec<NodeId3D> = [];
let morphs: Vec<SceneMorph> = [];
let joints: Vec<NodeId3D> = [];
let items: Vec<DrawItem> = [];
let cameraValues: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
let lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
let stage: int32 = 0;
let failures: int32 = 0;
let rigidDraws: int64 = 0;

function fail(message: string): void {
	console.log(`FAIL skin joints: frame ${stage}: ${message}`);
	failures = failures + 1;
}

function makeForward(): ForwardRenderer {
	const made: Result<ForwardRenderer, ForwardError> = ForwardRenderer.create(context, GREY);
	if (made.ok) { return made.value; }
	unreachable;
}

function litMaterial(key: ProgramKey): MaterialId {
	const reserved: Result<UniformBlock, UniformError> =
		reserveUniforms(context, MATERIAL_UNIFORM_SLOT, MATERIAL_UNIFORM_LENGTH);
	if (!reserved.ok) { unreachable; }
	if (!writeUniforms(context, reserved.value, [4.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0]).ok) {
		unreachable;
	}
	const added: Result<MaterialId, MaterialError> = addMaterial(context, {
		...Material.ofKind(Program.Lit, MaterialKind.Opaque), program: key, uniforms: reserved.value,
	});
	if (added.ok) { return added.value; }
	console.log(`FAIL skin joints: the material was refused: ${added.error.toString()}`);
	voidCaptureExit(1);
	unreachable;
}

function cube(): MeshData {
	let data: MeshData = MeshData.empty();
	const axes: Vec<Vec3> = [
		vec3(1.0, 0.0, 0.0), vec3(0.0, 1.0, 0.0), vec3(0.0, 0.0, 1.0),
		vec3(-1.0, 0.0, 0.0), vec3(0.0, -1.0, 0.0), vec3(0.0, 0.0, -1.0),
	];
	for (const n of axes) {
		const u: Vec3 = n.y != 0.0 ? vec3(1.0, 0.0, 0.0) : vec3(0.0, 1.0, 0.0);
		const v: Vec3 = n.cross(u);
		const c: Vec3 = n.scaled(HALF);
		const built: Result<int32, MeshError> = addQuad(
			data, c - (u + v).scaled(HALF), c + (u - v).scaled(HALF),
			c + (u + v).scaled(HALF), c - (u - v).scaled(HALF), n, WHITE,
		);
		if (!built.ok) { unreachable; }
	}
	return data;
}

function uploaded(data: MeshData): MeshId {
	const mesh: Result<MeshId, MeshUploadError> = addMeshData(context, data);
	if (mesh.ok) { return mesh.value; }
	unreachable;
}

function geometryAt(at: int32, data: MeshData, slots: Vec<int32>, weights: Vec<float32>): SkinGeometry {
	const unweightedAtOrigin: NodeId3D = addGroup(scene, scene.rootId(), Transform3D.identity());
	const joint: NodeId3D = addGroup(scene, scene.rootId(), placedAt(at, 0.0));
	const palette = SkinPalette.create([0, 1]);
	if (!palette.ok) { unreachable; }
	const pose = SkinPose.bindPose(
		scene, [0, 1], [unweightedAtOrigin, joint], [identity(), identity()], [palette.value]);
	if (!pose.ok || !pose.value.syncSkinPose().ok) { unreachable; }
	const geometry = SkinGeometry.bindGeometry(data, { joints: slots, weights: weights }, pose.value);
	if (!geometry.ok) { unreachable; }
	joints.push(joint);
	return geometry.value;
}

function addSkinnedCube(
	at: int32, mesh: MeshId, material: MaterialId, slots: Vec<int32>, weights: Vec<float32>,
): void {
	const geometry = geometryAt(at, context.meshData[mesh.index], slots, weights);
	const added: Result<NodeId3D, SceneError> = addSkinMeshNode(
		scene, scene.rootId(), Transform3D.identity(), mesh, material, geometry, 0, null);
	if (!added.ok) { unreachable; }
	skinned.push(added.value);
}

// A cube whose upper corners are pushed out, and the one morph target that puts them back.
function addMorphedCube(at: int32, material: MaterialId, slots: Vec<int32>, weights: Vec<float32>): void {
	let bent: MeshData = cube();
	const stride: int32 = bent.stride();
	let restored: MorphTarget = { positions: [], normals: [], tangents: [] };
	let sources: Vec<int32> = [];
	for (let vertex = 0; vertex < bent.vertexCount(); vertex++) {
		const push: float32 = bent.vertices[vertex * stride + 1] > 0.0 ? 0.25 : 0.0;
		bent.vertices[vertex * stride] += push;
		bent.vertices[vertex * stride + 1] += push;
		for (const offset of [-push, -push, 0.0 as float32]) { restored.positions.push(offset); }
		sources.push(vertex);
	}
	let packed: MeshData = bent.copy();
	if (!addSkinAttributes(packed, slots, weights).ok) { unreachable; }
	const data = MorphData.createMorph(
		[{ base: bent, sourceVertexCount: sources.length as int32, sourceVertices: sources, targets: [restored] }], 1);
	if (!data.ok) { unreachable; }
	const onSkin = data.value.rebased([packed]);
	if (!onSkin.ok) { unreachable; }
	const morph = bindSceneMorph(onSkin.value, [0.5]);
	const mesh: Result<MeshId, MeshUploadError> = addDynamicMeshData(context, packed);
	if (!morph.ok || !mesh.ok) { unreachable; }
	const added = addSkinMorphMeshNode(scene, scene.rootId(), Transform3D.identity(), mesh.value, material,
		geometryAt(at, packed, slots, weights), 0, null, morph.value, 0);
	if (!added.ok) { console.log(`FAIL skin joints: a morph was refused: ${added.error.toString()}`); unreachable; }
	morphed.push(added.value);
	morphs.push(morph.value);
}

function placedAt(i: int32, shift: float32): Transform3D {
	const x: float32 = ((i % SIDE) - 1) as float32 * 1.6 + shift;
	const z: float32 = ((i / SIDE) - 1) as float32 * 1.6;
	const turn: Vec3 = vec3(1.0, (i as float32) * 0.3, 0.5).normalized();
	const scale: float32 = 0.6 + (i as float32) * 0.05;
	return {
		position: vec3(x, 0.0, z), rotation: quatBetween(vec3(0.0, 1.0, 0.0), turn),
		scale: vec3(scale, scale, scale),
	};
}

function init(): void {
	gfxSetup();
	const mesh: MeshId = uploaded(cube());
	const material: MaterialId = litMaterial(ProgramKey.of(Program.Lit));
	let posed: MeshData = cube();
	let slots: Vec<int32> = [];
	let weights: Vec<float32> = [];
	for (let vertex = 0; vertex < posed.vertexCount(); vertex++) {
		for (const slot of [1, 0, 0, 0]) { slots.push(slot); }
		for (const weight of [1.0, 0.0, 0.0, 0.0]) { weights.push(weight as float32); }
	}
	if (!addSkinAttributes(posed, slots, weights).ok) { unreachable; }
	const posedMesh: MeshId = uploaded(posed);
	const skinMaterial: MaterialId = litMaterial(ProgramKey.of(Program.Lit).withSkin());
	for (let i = 0; i < CUBES; i++) {
		const added: Result<NodeId3D, SceneError> =
			addMeshNode(scene, scene.rootId(), placedAt(i, 0.0), mesh, material);
		if (!added.ok) { unreachable; }
		rigid.push(added.value);
		addSkinnedCube(i, posedMesh, skinMaterial, slots, weights);
	}
	for (let i = 0; i < CUBES; i++) { addMorphedCube(i, skinMaterial, slots, weights); }
	const sun: LightInstance = {
		kind: LightKind.Directional, color: vec3(1.0, 1.0, 1.0),
		radius: 0.0, power: 1.0, priority: 0,
	};
	const _sun: NodeId3D = addLightNode(scene, scene.rootId(), {
		...Transform3D.identity(),
		rotation: quatBetween(vec3(0.0, 0.0, 1.0), vec3(-0.4, -1.0, -0.6).normalized()),
	}, sun);
	setAmbient(scene, vec3(0.2, 0.2, 0.2));
}

function viewOf(): CameraView {
	const camera: Camera3D = {
		position: EYE, yaw: 0.0, pitch: 0.785398, orientation: null,
		nearPlane: 0.1, farPlane: 30.0,
		projection: { kind: ProjectionKind.Perspective, fovY: 0.9 },
	};
	const view: Result<CameraView, CameraError> = camera.resolve(WIDTH, HEIGHT);
	if (view.ok) { return view.value; }
	unreachable;
}

function frame(): void {
	if (fbWidth() != WIDTH || fbHeight() != HEIGHT) { fail("the framebuffer size changed"); }
	const skins: boolean = stage == 1 || stage == 2;
	const morphing: boolean = stage == MORPH_STAGE;
	if (stage == MOVED_STAGE) { setLocal(scene, joints[4], placedAt(4, 0.7)); }
	if (stage == MOVED_STAGE + 1 && control != 1) { setLocal(scene, joints[4], placedAt(4, 0.0)); }
	if (morphing && control != 2) {
		for (const morph of morphs) { if (!setMorphWeights(morph, [1.0]).ok) { fail("a morph refused its weight"); } }
	}
	for (let i = 0; i < CUBES; i++) {
		setVisible(scene, rigid[i], stage == 0);
		setVisible(scene, skinned[i], skins);
		setVisible(scene, morphed[i], morphing);
	}
	if (refresh(scene, items) != CUBES) { fail(`the scene does not draw its ${CUBES} cubes`); }
	const collected: Result<int32, LightError> = collectLights(scene, lights);
	if (!collected.ok) { unreachable; }
	viewOf().writeCameraBlock(cameraValues);
	setCameraPosition(forward.core, EYE);
	const drawn: Result<int32, ForwardError> = renderFrame(
		forward, items, cameraValues, lights, WIDTH, HEIGHT, null,
	);
	if (!drawn.ok) { fail(`forward refused: ${drawn.error.toString()}`); }
	const draws: int64 = doorFrameStat(DOOR_STAT_DRAWS) as int64;
	console.log(`skin joints: frame ${stage} ${skins ? "skinned" : morphing ? "skinned and morphed" : "rigid"} draws ${draws}`);
	const readable: boolean = voidCaptureBackend() != 0;
	if (readable) {
		if (voidCaptureGrab(stage == 0 ? 0 : 1) == 0) { fail("readback failed"); }
		if (stage == 0 && voidCaptureUniform(0) != 0) { fail("the rigid frame drew nothing"); }
		if (stage > 0) {
			const differ: int32 = voidCaptureSlotsDiffer();
			if (stage == MOVED_STAGE) {
				if (differ == 0) { fail("one moved joint left the picture as it was"); }
			} else if (differ != 0) {
				fail(`${differ} pixels differ from the rigid frame 0`);
			}
		}
	}
	if (stage == 0) { rigidDraws = draws; }
	if (skins && hasFeature(Feature.VertexStorage) && draws != rigidDraws) {
		fail(`the skins took ${draws} draws, not the rigid batch's ${rigidDraws}`);
	}
	stage = stage + 1;
	if (stage <= MORPH_STAGE) { return; }
	if (failures > 0) { voidCaptureExit(1); }
	if (!readable) {
		console.log(`skin joints: ${stage} frames rendered, no readback backend to read them`);
		voidCaptureExit(3);
	}
	console.log("PASS skin joints: skinned cubes, and skinned cubes a morph restores, match the rigid cubes pixel for pixel");
	voidCaptureExit(0);
}

voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
