import "../../src/test/everyRow";
import { gfxSetup, fbWidth, fbHeight } from "../../src/host/gpu";
import { Vec3, Vec4, vec3, vec4, identity } from "../../src/math/math3d";
import { Material, MaterialKind } from "../../src/void3d/material";
import { MeshData, Rgba, addSkinAttributes } from "../../src/void3d/meshData";
import { SkinPalette, create as createPalette } from "../../src/void3d/skinPalette";
import { SkinPose, bind as bindPose, syncSkinPose } from "../../src/void3d/skinPose";
import { SkinGeometry, bind as bindGeometry } from "../../src/void3d/skinGeometry";
import {
	Program, ProgramKey, withSkin, MATERIAL_UNIFORM_LENGTH, VERTEX_UNIFORM_LENGTH,
	LIGHT_UNIFORM_LENGTH, storesMorphs,
} from "../../src/void3d/gpu3d";
import {
	DrawContext, DrawItem, MeshId, MaterialId, MaterialError, addMeshData, addMaterial,
} from "../../src/void3d/draw";
import { MorphData, MorphTarget, create as createMorph, rebased } from "../../src/void3d/morphGeometry";
import {
	Scene3D, Transform3D, NodeId3D, SceneError, LightError, SceneMorph, addGroup, addMeshNode,
	addSkinMeshNode, addMorphMeshNode, addSkinMorphMeshNode, setAmbient, refresh, collectLights,
	setLocal, setMaterialOf, setMeshColor, setVisible, bindSceneMorph, setMorphWeights,
} from "../../src/void3d/scene";
import { Camera3D, CameraView, ProjectionKind } from "../../src/void3d/camera";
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
import { accepted } from "../harness/accepted";
import { materialBlock } from "../harness/materialBlock";
import { addSunToward } from "../harness/sun";
import { cubeMesh, gridPlace } from "../harness/cubes";
import { voidRunConfigured } from "../harness/window";

const WIDTH: int32 = 320;
const HEIGHT: int32 = 240;
const EYE: Vec3 = { x: 0.0, y: 5.0, z: 5.0 };
const CUBES: int32 = 9;
const MOVED_STAGE: int32 = 1;
const SKIN_MORPH_STAGE: int32 = 3;
const MORPH_STAGE: int32 = 4;
// From here the cubes are coloured: each by a material of its own, then each kind of cube by its node.
const PAINTED_STAGE: int32 = 5;
const LAST_STAGE: int32 = 9;
const SHOWN: Vec<string> = [
	"rigid", "skinned", "skinned", "skinned and morphed", "morphed", "painted", "coloured rigid",
	"coloured skinned", "coloured skinned and morphed", "coloured morphed",
];
const GREY: Vec4 = { x: 0.2, y: 0.2, z: 0.2, w: 1.0 };
const WHITE: Rgba = { red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0 };
// 1 leaves the moved joint where frame 1 put it, 2 leaves the morphs half way, 3 the nodes white.
const control: int32 = voidCaptureEnvInt("VOID_SKIN_JOINTS_CONTROL", 0);
const context: DrawContext = DrawContext.withUniformCapacity(
	FORWARD_UNIFORM_LENGTH + MATERIAL_UNIFORM_LENGTH * (2 + CUBES),
);
const scene: Scene3D = Scene3D.create(context);
const forward = accepted(ForwardRenderer.create(context, GREY), "the forward preset");
let rigid: Vec<NodeId3D> = [];
let skinned: Vec<NodeId3D> = [];
let skinMorphed: Vec<NodeId3D> = [];
let morphed: Vec<NodeId3D> = [];
let morphs: Vec<SceneMorph> = [];
let joints: Vec<NodeId3D> = [];
let items: Vec<DrawItem> = [];
let cameraValues: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
let lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
let stage: int32 = 0;
let failures: int32 = 0;
let rigidDraws: int64 = 0;
let shared: MaterialId = { store: 0, index: 0, generation: 0 };
let painted: Vec<MaterialId> = [];

function fail(message: string): void {
	console.log(`FAIL skin joints: frame ${stage}: ${message}`);
	failures = failures + 1;
}

function litMaterial(key: ProgramKey, tint: Vec4 = vec4(1.0, 1.0, 1.0, 1.0)): MaterialId {
	const block = materialBlock(context, [4.0, 0.0, 0.0, 0.0, tint.x, tint.y, tint.z, tint.w]);
	const added: Result<MaterialId, MaterialError> = addMaterial(context, {
		...Material.ofKind(Program.Lit, MaterialKind.Opaque), program: key, uniforms: block,
	});
	if (added.ok) { return added.value; }
	console.log(`FAIL skin joints: the material was refused: ${added.error.toString()}`);
	voidCaptureExit(1);
	unreachable;
}

function uploaded(data: MeshData): MeshId {
	return accepted(addMeshData(context, data), "a mesh");
}

function geometryAt(at: int32, data: MeshData, slots: Vec<int32>, weights: Vec<float32>): SkinGeometry {
	const unweightedAtOrigin: NodeId3D = addGroup(scene, scene.rootId(), Transform3D.identity());
	const joint: NodeId3D = addGroup(scene, scene.rootId(), gridPlace(at, 0.0));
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

interface BentCube {
	base: MeshData;
	sources: Vec<int32>;
	restored: MorphTarget;
}

// A cube whose upper corners are pushed out, and the one morph target that puts them back.
function bentCube(): BentCube {
	let bent: BentCube = {
		base: cubeMesh(0.5, WHITE), sources: [],
		restored: { positions: [], normals: [], tangents: [] },
	};
	const stride: int32 = bent.base.stride();
	for (let vertex = 0; vertex < bent.base.vertexCount(); vertex++) {
		const push: float32 = bent.base.vertices[vertex * stride + 1] > 0.0 ? 0.25 : 0.0;
		bent.base.vertices[vertex * stride] += push;
		bent.base.vertices[vertex * stride + 1] += push;
		for (const offset of [-push, -push, 0.0 as float32]) { bent.restored.positions.push(offset); }
		bent.sources.push(vertex);
	}
	return bent;
}

function morphDataOf(bent: BentCube): MorphData {
	const data = MorphData.createMorph([{
		base: bent.base, sourceVertexCount: bent.sources.length as int32, sourceVertices: bent.sources,
		targets: [bent.restored],
	}], 1);
	if (!data.ok) { unreachable; }
	return data.value;
}

function morphOf(data: MorphData): SceneMorph {
	const morph = bindSceneMorph(data, [0.5]);
	if (!morph.ok) { unreachable; }
	morphs.push(morph.value);
	return morph.value;
}

function addSkinMorphedCube(at: int32, material: MaterialId, slots: Vec<int32>, weights: Vec<float32>): void {
	const bent = bentCube();
	let packed: MeshData = bent.base.copy();
	if (!addSkinAttributes(packed, slots, weights).ok) { unreachable; }
	const onSkin = morphDataOf(bent).rebased([packed]);
	if (!onSkin.ok) { unreachable; }
	const added = addSkinMorphMeshNode(scene, scene.rootId(), Transform3D.identity(), uploaded(packed), material,
		geometryAt(at, packed, slots, weights), 0, null, morphOf(onSkin.value), 0);
	if (!added.ok) { console.log(`FAIL skin joints: a morph was refused: ${added.error.toString()}`); unreachable; }
	skinMorphed.push(added.value);
}

// Cubes of one mesh, each bent and lit by its corner normals until its own weight restores it.
function addMorphedCubes(material: MaterialId): void {
	let bent = bentCube();
	const stride: int32 = bent.base.stride();
	for (let vertex = 0; vertex < bent.base.vertexCount(); vertex++) {
		bent.base.vertices[vertex * stride + 3] += 0.5;
		for (const offset of [-0.5 as float32, 0.0 as float32, 0.0 as float32]) {
			bent.restored.normals.push(offset);
		}
	}
	const mesh: MeshId = uploaded(bent.base.copy());
	const data: MorphData = morphDataOf(bent);
	for (let i = 0; i < CUBES; i++) {
		const added = addMorphMeshNode(
			scene, scene.rootId(), gridPlace(i, 0.0), mesh, material, morphOf(data), 0);
		if (!added.ok) { console.log(`FAIL skin joints: a morph was refused: ${added.error.toString()}`); unreachable; }
		morphed.push(added.value);
	}
}

function colourOf(i: int32): Vec4 {
	return vec4((i % 3) as float32 * 0.4 + 0.1, (i / 3) as float32 * 0.4 + 0.1, 0.35, 1.0);
}

// What stage `at` draws: 0 rigid, 1 skinned, 2 skinned and morphed, 3 morphed.
function kindOf(at: int32): int32 {
	if (at > PAINTED_STAGE) { return at - PAINTED_STAGE - 1; }
	return at == 0 || at == PAINTED_STAGE ? 0 : at < SKIN_MORPH_STAGE ? 1 : at - 1;
}

function colourCubes(): void {
	if (stage < PAINTED_STAGE) { return; }
	for (let i = 0; i < CUBES; i++) {
		const own: MaterialId = stage == PAINTED_STAGE ? painted[i] : shared;
		if (!setMaterialOf(scene, rigid[i], own).ok) { unreachable; }
		if (stage == PAINTED_STAGE || control == 3) { continue; }
		for (const node of [rigid[i], skinned[i], skinMorphed[i], morphed[i]]) {
			setMeshColor(scene, node, colourOf(i));
		}
	}
}

function init(): void {
	gfxSetup();
	const mesh: MeshId = uploaded(cubeMesh(0.5, WHITE));
	const material: MaterialId = litMaterial(ProgramKey.of(Program.Lit));
	shared = material;
	for (let i = 0; i < CUBES; i++) { painted.push(litMaterial(ProgramKey.of(Program.Lit), colourOf(i))); }
	let posed: MeshData = cubeMesh(0.5, WHITE);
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
			addMeshNode(scene, scene.rootId(), gridPlace(i, 0.0), mesh, material);
		if (!added.ok) { unreachable; }
		rigid.push(added.value);
		addSkinnedCube(i, posedMesh, skinMaterial, slots, weights);
	}
	for (let i = 0; i < CUBES; i++) { addSkinMorphedCube(i, skinMaterial, slots, weights); }
	addMorphedCubes(material);
	const _sun = addSunToward(scene, vec3(-0.4, -1.0, -0.6).normalized(), 1.0);
	setAmbient(scene, vec3(0.2, 0.2, 0.2));
}

function viewOf(): CameraView {
	const camera: Camera3D = {
		position: EYE, yaw: 0.0, pitch: 0.785398, orientation: null,
		nearPlane: 0.1, farPlane: 30.0,
		projection: { kind: ProjectionKind.Perspective, fovY: 0.9 },
	};
	return accepted(camera.resolve(WIDTH, HEIGHT), "the camera");
}

function frame(): void {
	if (fbWidth() != WIDTH || fbHeight() != HEIGHT) { fail("the framebuffer size changed"); }
	const kind: int32 = kindOf(stage);
	if (stage == MOVED_STAGE) { setLocal(scene, joints[4], gridPlace(4, 0.7)); }
	if (stage == MOVED_STAGE + 1 && control != 1) { setLocal(scene, joints[4], gridPlace(4, 0.0)); }
	if (stage == SKIN_MORPH_STAGE && control != 2) {
		for (const morph of morphs) { if (!setMorphWeights(morph, [1.0]).ok) { fail("a morph refused its weight"); } }
	}
	for (let i = 0; i < CUBES; i++) {
		setVisible(scene, rigid[i], kind == 0);
		setVisible(scene, skinned[i], kind == 1);
		setVisible(scene, skinMorphed[i], kind == 2);
		setVisible(scene, morphed[i], kind == 3);
	}
	colourCubes();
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
	console.log(`skin joints: frame ${stage} ${SHOWN[stage]} draws ${draws}`);
	const readable: boolean = voidCaptureBackend() != 0;
	if (readable) {
		const kept: boolean = stage == 0 || stage == PAINTED_STAGE;
		if (voidCaptureGrab(kept ? 0 : 1) == 0) { fail("readback failed"); }
		if (kept && voidCaptureUniform(0) != 0) { fail(`the ${SHOWN[stage]} frame drew nothing`); }
		if (!kept) {
			const differ: int32 = voidCaptureSlotsDiffer();
			if (stage == MOVED_STAGE) {
				if (differ == 0) { fail("one moved joint left the picture as it was"); }
			} else if (differ != 0) {
				fail(`${differ} pixels differ from the ${stage < PAINTED_STAGE ? "rigid frame 0" : "painted frame 5"}`);
			}
		}
	}
	if (stage == 0) { rigidDraws = draws; }
	const batched: boolean = stage != PAINTED_STAGE && (kind == 0 ||
		kind == 1 && hasFeature(Feature.VertexStorage) || stage == MORPH_STAGE && storesMorphs());
	if (batched && draws != rigidDraws) {
		fail(`the ${SHOWN[stage]} cubes took ${draws} draws, not the rigid batch's ${rigidDraws}`);
	}
	stage = stage + 1;
	if (stage <= LAST_STAGE) { return; }
	if (failures > 0) { voidCaptureExit(1); }
	if (!readable) {
		console.log(`skin joints: ${stage} frames rendered, no readback backend to read them`);
		voidCaptureExit(3);
	}
	console.log("PASS skin joints: skinned cubes, and skinned and rigid cubes a morph restores, match the rigid cubes pixel for pixel, and a node's colour a material's");
	voidCaptureExit(0);
}

voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
