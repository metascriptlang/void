import { identity, vec3 } from "../math/math3d";
import { Mat4x4f, Vec3f, Vec4f, mat4x4f, vec3f, vec4f } from "../shader/std";
import {
	Scene3D, Transform3D, NodeId3D, addGroup, addSkinMeshNode, closeScene, refreshChecked, remove,
} from "../void3d/scene";
import { SkinPose, bind as bindPose, syncSkinPose } from "../void3d/skinPose";
import { SkinJoints, allocateJoints, freeJoints } from "../void3d/skinJoints";
import { meshInputOfItem, viewWorkOf } from "../void3d/gpuWork";
import { CullWork, CullRun } from "../void3d/gpuCull";
import { SkinGeometry, bind as bindGeometry } from "../void3d/skinGeometry";
import { SkinPalette, SKIN_JOINT_FLOATS, create, paletteBlock, writePalette } from "../void3d/skinPalette";
import { MeshData, addVertex, addTriangle, addSkinAttributes } from "../void3d/meshData";
import { DrawContext, DrawItem, alone, sameBatch, writeItemRow, jointBase, MESH_INSTANCE_STRIDE } from "../void3d/draw";
import {
	Program, ProgramKey, Preset, VertexLayout, declares, drawnIn, castIn, withSkin, bits, jointsStoredOf, residentOf,
	withStoredJoints,
} from "../void3d/gpu3d";
import { JointRow, LitAttributes, LitKey, VertexBindings, litVs } from "../void3d/shader3d";
import { PROGRAM_KEYS } from "../void3d/programTableData";
import { Feature, hasFeature } from "../gpu/feature";
import { Face } from "../gpu/state";
import { contextOf, meshAt, materialAt } from "./drawHelpers";

function within(a: float32, b: float32): boolean {
	return Math.abs(a - b) <= 1e-4;
}

function near(a: Vec3f, b: Vec3f): boolean {
	return within(a.x, b.x) && within(a.y, b.y) && within(a.z, b.z);
}

function poseAt(scene: Scene3D, x: float32, scaleY: float32): SkinPose {
	const root: NodeId3D = addGroup(scene, scene.rootId(), {
		...Transform3D.identity(), position: vec3(x, 0, 0),
	});
	const tip: NodeId3D = addGroup(scene, root, {
		...Transform3D.identity(), position: vec3(0, 1, 0), scale: vec3(1, scaleY, 1),
	});
	const palette = SkinPalette.create([0, 1]);
	if (!palette.ok) { unreachable; }
	const pose = SkinPose.bindPose(scene, [0, 1], [root, tip], [identity(), identity()], [palette.value]);
	if (!pose.ok) { unreachable; }
	if (!pose.value.syncSkinPose().ok) { unreachable; }
	return pose.value;
}

test "each skin takes its own run of the joint buffer, and a sync fills it as the palette block" {
	const scene = Scene3D.create(contextOf(1, 1));
	defer closeScene(scene);
	const first = poseAt(scene, 3.0, 1.0);
	const second = poseAt(scene, 8.0, 2.0);
	const joints = scene.context.joints;
	assert first.jointBases[0] == 0 && second.jointBases[0] == 2 && joints.count == 4;
	for (const pose of [first, second]) {
		let block = paletteBlock();
		pose.palettes[0].writePalette(pose.jointMatrices, block);
		for (let f = 0; f < 2 * SKIN_JOINT_FLOATS; f++) {
			assert joints.floats[pose.jointBases[0] * SKIN_JOINT_FLOATS + f] == block[f];
		}
	}
	assert joints.floats[2 * SKIN_JOINT_FLOATS + 3] == 8.0 && joints.floats[3] == 3.0;
}

function identity4(): Mat4x4f {
	return mat4x4f(
		vec4f(1.0, 0.0, 0.0, 0.0), vec4f(0.0, 1.0, 0.0, 0.0),
		vec4f(0.0, 0.0, 1.0, 0.0), vec4f(0.0, 0.0, 0.0, 1.0),
	);
}

function litKey(stored: boolean): LitKey {
	return { skinned: true, jointStorage: stored };
}

test "the joint-storage vertex stage poses a vertex as the palette block does, by the row's offset" {
	const scene = Scene3D.create(contextOf(1, 1));
	defer closeScene(scene);
	const first = poseAt(scene, 3.0, 1.0);
	const second = poseAt(scene, 8.0, 2.0);
	const joints = scene.context.joints;
	let rows: JointRow[] = [];
	for (let joint = 0; joint < joints.count; joint++) {
		const at: int32 = joint * SKIN_JOINT_FLOATS;
		const f = joints.floats;
		rows.push({
			row0: vec4f(f[at], f[at + 1], f[at + 2], f[at + 3]),
			row1: vec4f(f[at + 4], f[at + 5], f[at + 6], f[at + 7]),
			row2: vec4f(f[at + 8], f[at + 9], f[at + 10], f[at + 11]),
		});
	}
	let skinRows: Vec4f[192] = [vec4f(0.0)];
	let f = paletteBlock();
	second.palettes[0].writePalette(second.jointMatrices, f);
	for (let i = 0; i < 192; i++) {
		skinRows[i] = vec4f(f[i * 4], f[i * 4 + 1], f[i * 4 + 2], f[i * 4 + 3]);
	}
	const none = vec4f(0.0);
	const stored: VertexBindings = {
		keptRows: [], jointRows: rows,
		vertexParams: { viewProj: identity4(), cameraRight: none, cameraUp: none, cameraPosition: none },
	};
	const palette: VertexBindings = {
		keptRows: [], jointRows: [],
		vertexParams: { viewProj: identity4(), cameraRight: none, cameraUp: none, cameraPosition: none },
		skinParams: { skinRows: skinRows },
	};
	const attributes = (base: float32): LitAttributes => ({
		position: vec3f(0.5, 0.25, -1.0), normal: vec3f(0.0, 1.0, 0.0), color: vec4f(1.0),
		skinJoints: vec4f(0.0, 1.0, 0.0, 0.0), skinWeights: vec4f(0.25, 0.75, 0.0, 0.0),
		instanceRow0: vec4f(base, 0.0, 0.0, 0.0),
	});
	const expected = litVs(attributes(0.0), palette, litKey(false));
	const posed = litVs(attributes(second.jointBases[0] as float32), stored, litKey(true));
	assert near(posed.worldPosition, expected.worldPosition);
	assert near(posed.worldNormal, expected.worldNormal);
	const wrong = litVs(attributes(first.jointBases[0] as float32), stored, litKey(true));
	assert !near(wrong.worldPosition, expected.worldPosition);
}

interface SkinFixture {
	context: DrawContext;
	data: MeshData;
	joints: Vec<int32>;
	weights: Vec<float32>;
}

function skinFixture(): SkinFixture {
	const context = contextOf(1, 1);
	let data = MeshData.empty();
	let joints: Vec<int32> = [];
	let weights: Vec<float32> = [];
	for (let corner: int32 = 0; corner < 3; corner++) {
		const added = addVertex(data, vec3(corner == 1 ? 1 : 0, corner == 2 ? 1 : 0, 0), vec3(0, 0, 1),
			{ red: 1, green: 1, blue: 1, alpha: 1 });
		if (!added.ok) { unreachable; }
		for (let slot: int32 = 0; slot < 4; slot++) { joints.push(0); weights.push(slot == 0 ? 1.0 : 0.0); }
	}
	if (!addSkinAttributes(data, joints, weights).ok) { unreachable; }
	context.meshData[0] = { ...data };
	context.meshes[0].layout = VertexLayout.SkinLit;
	context.meshes[0].vertexCount = 3;
	context.materials[0].program = ProgramKey.of(Program.Lit).withSkin();
	context.materials[0].pass.culling = Face.None;
	return { context: context, data: data, joints: joints, weights: weights };
}

function geometryAt(fixture: SkinFixture, scene: Scene3D, x: float32): SkinGeometry {
	const geometry = SkinGeometry.bind(
		fixture.data, { joints: fixture.joints, weights: fixture.weights }, poseAt(scene, x, 1.0),
	);
	if (!geometry.ok) { unreachable; }
	return geometry.value;
}

function nodeOf(fixture: SkinFixture, scene: Scene3D, geometry: SkinGeometry): NodeId3D {
	const node = addSkinMeshNode(scene, scene.rootId(), Transform3D.identity(),
		fixture.context.meshAt(0), fixture.context.materialAt(0), geometry, 0, null);
	if (!node.ok) { unreachable; }
	return node.value;
}

test "a skin's run is given back with its last node and the next skin reuses it" {
	const fixture = skinFixture();
	const scene = Scene3D.create(fixture.context);
	defer closeScene(scene);
	const joints = scene.context.joints;
	const keep = geometryAt(fixture, scene, 3.0);
	const keptNode = nodeOf(fixture, scene, keep);
	const second = geometryAt(fixture, scene, 8.0);
	const first = nodeOf(fixture, scene, second);
	assert second.pose.jointBases[0] == 2 && joints.count == 4;
	const staged: int32 = joints.floats.length as int32;
	assert remove(scene, first) == 1;
	assert second.pose.jointBases[0] < 0 && joints.count == 2;
	for (let cycle = 0; cycle < 50; cycle++) {
		const again = geometryAt(fixture, scene, (cycle + 10) as float32);
		const node = nodeOf(fixture, scene, again);
		assert again.pose.jointBases[0] == 2 && joints.count == 4;
		assert remove(scene, node) == 1;
		assert joints.count == 2;
	}
	assert joints.floats.length as int32 == staged && keep.pose.jointBases[0] == 0;
	const reused = nodeOf(fixture, scene, second);
	assert second.pose.jointBases[0] == 2 && joints.count == 4;
	assert joints.floats[2 * SKIN_JOINT_FLOATS + 3] == second.pose.jointMatrices[0].m41;
}

test "a pose drawn by two nodes keeps its run until both are removed" {
	const fixture = skinFixture();
	const scene = Scene3D.create(fixture.context);
	defer closeScene(scene);
	const geometry = geometryAt(fixture, scene, 3.0);
	const a = nodeOf(fixture, scene, geometry);
	const b = nodeOf(fixture, scene, geometry);
	assert remove(scene, a) == 1;
	assert geometry.pose.jointBases[0] == 0 && scene.context.joints.count == 2;
	assert remove(scene, b) == 1;
	assert geometry.pose.jointBases[0] < 0 && scene.context.joints.count == 0;
}

test "freed runs are reused first-fit and merge with their neighbours" {
	let joints = SkinJoints.empty();
	const a = allocateJoints(joints, 4);
	const b = allocateJoints(joints, 3);
	const c = allocateJoints(joints, 5);
	const d = allocateJoints(joints, 2);
	assert a == 0 && b == 4 && c == 7 && d == 12 && joints.count == 14;
	freeJoints(joints, b, 3);
	freeJoints(joints, a, 4);
	assert joints.free.length == 1 && joints.free[0].first == 0 && joints.free[0].count == 7;
	assert allocateJoints(joints, 5) == 0 && allocateJoints(joints, 2) == 5;
	assert joints.free.length == 0 && joints.count == 14;
	freeJoints(joints, c, 5);
	freeJoints(joints, d, 2);
	assert joints.free.length == 0 && joints.count == 7;
}

test "every skinned program has its joint-storage twin, so no skin falls back to a palette a draw" {
	let missing: Vec<int32> = [];
	const plain: ProgramKey = ProgramKey.of(Program.Lit);
	const storedKey: ProgramKey = { ...plain, jointStorage: true };
	const skinned: int32 = plain.withSkin().bits() ^ plain.bits();
	const stored: int32 = storedKey.bits() ^ plain.bits();
	let twins: int32 = 0;
	for (const bits of PROGRAM_KEYS) {
		if ((bits & skinned) == 0 || (bits & stored) != 0) { continue; }
		let found: boolean = false;
		for (const other of PROGRAM_KEYS) { found = found || other == (bits | stored); }
		if (found) { twins += 1; } else { missing.push(bits); }
	}
	assert missing.length == 0 && twins > 0;
}

when (voidDummy || (macos && !voidVulkan && !voidGlCore) || (windows && !voidVulkan && !voidGlCore)) {
	import { openTestDevice, closeTestDevice } from "./drawHelpers";

	test "a skinned key draws the joint-storage program where the device has vertex storage" {
		openTestDevice();
		defer closeTestDevice();
		const key: ProgramKey = ProgramKey.of(Program.LitTextured).withSkin();
		const stored: ProgramKey = { ...key, jointStorage: true };
		assert declares(stored);
		const drawn = drawnIn(key, Preset.Core, false);
		const cast = castIn(key);
		assert drawn.ok && cast.ok;
		if (!drawn.ok || !cast.ok) { return; }
		for (const made of [drawn.value, cast.value]) {
			assert !made.jointStorage;
			assert made.withStoredJoints(0).jointStorage == hasFeature(Feature.VertexStorage);
			assert !made.withStoredJoints(1).jointStorage;
		}
		const rigid = drawnIn(ProgramKey.of(Program.LitTextured), Preset.Core, false);
		assert rigid.ok;
		if (rigid.ok) { assert !rigid.value.withStoredJoints(0).jointStorage; }
	}

	test "skinned instances of one mesh and material batch when joints are stored, each row naming its run" {
		openTestDevice();
		defer closeTestDevice();
		const fixture = skinFixture();
		const scene = Scene3D.create(fixture.context);
		defer closeScene(scene);
		let items: Vec<DrawItem> = [];
		for (const x of [3.0, 8.0]) {
			const node = nodeOf(fixture, scene, geometryAt(fixture, scene, x as float32));
		}
		assert refreshChecked(scene, items).ok && items.length == 2;
		assert items[0].jointBase() == 0 && items[1].jointBase() == 2;
		assert alone(items[0]) == hasFeature(Feature.VertexStorage);
		assert items[0].sameBatch(items[1]) == hasFeature(Feature.VertexStorage);
		fixture.context.materials[0].appFamily = 1;
		assert !alone(items[0]) && !items[0].sameBatch(items[1]);
		fixture.context.materials[0].appFamily = 0;
		let rows: Vec<float32> = [];
		for (let i = 0; i < 2 * MESH_INSTANCE_STRIDE; i++) { rows.push(0.0); }
		writeItemRow(rows, 0, items[0]);
		writeItemRow(rows, 1, items[1]);
		assert rows[0] == 0.0 && rows[MESH_INSTANCE_STRIDE] == 2.0;
	}

	test "the GPU work list runs the stored skins as one batch, culled by each skin's own bounds" {
		openTestDevice();
		defer closeTestDevice();
		const fixture = skinFixture();
		const scene = Scene3D.create(fixture.context);
		defer closeScene(scene);
		let items: Vec<DrawItem> = [];
		for (const x of [3.0, 8.0]) {
			const node = nodeOf(fixture, scene, geometryAt(fixture, scene, x as float32));
		}
		assert refreshChecked(scene, items).ok && items.length == 2;
		let work: Vec<CullWork> = [];
		let runs: Vec<CullRun> = [];
		viewWorkOf([0, 1], items, work, runs);
		assert work.length == 2 && runs.length == (hasFeature(Feature.VertexStorage) ? 1 : 2);
		let indexed: MeshData = { ...fixture.data };
		assert addTriangle(indexed, 0, 1, 2).ok;
		const meshes: Vec<MeshData> = [indexed];
		const input = meshInputOfItem(items[1], meshes);
		assert input.axisX.x == 1.0 && input.axisX.w == 0.0;
		const stored = ProgramKey.of(Program.Lit).withSkin().jointsStoredOf();
		assert stored === null || stored.residentOf() === null;
	}
}
