import { Vec3, vec3 } from "../math/math3d";
import { Camera3D, CameraView, ProjectionKind } from "../void3d/camera";
import { Bounds3D } from "../void3d/bounds";
import { Frustum3D } from "../void3d/frustum";
import {
	DrawContext, DrawItem, GpuMesh, MeshId, MaterialId, InstanceRun, addMaterial, releaseMesh,
	validInstances,
} from "../void3d/draw";
import { Material, Phase } from "../void3d/material";
import { RenderState } from "../gpu/state";
import { Program, ProgramKey, VertexLayout } from "../void3d/gpu3d";
import {
	Scene3D, NodeId3D, InstanceError, Transform3D, addMeshNode, setMeshInstances, setMaterialOf,
	remove, closeScene, refresh, setPickable, subtreeBounds, setMeshOf, collectDrawList,
} from "../void3d/scene";
import { MeshData, Rgba, addBox } from "../void3d/meshData";
import { PickError, PickHit, pickNearest, pickedInstance } from "../void3d/pick";
import { Ray } from "../void3d/ray";
import { PassList, collectVisible } from "../void3d/passList";
import { added, contextOf, meshAt, materialAt, lastMaterial } from "./drawHelpers";
import { resolvedView } from "./cameraHelpers";
import { BufferId, NO_BUFFER } from "../gpu/handles";

function forestContext(): DrawContext {
	const context: DrawContext = contextOf(1, 1);
	context.meshData[0] = {
		...context.meshData[0],
		bounds: Bounds3D.fromPoints(vec3(-1.0, -1.0, -1.0), vec3(1.0, 1.0, 1.0)),
	};
	const _stream: MeshId = added(context, {
		...GpuMesh.streamMesh(8, 5 as BufferId, 1, VertexLayout.MeshInstances), instanceCount: 8,
	});
	const _particles: MeshId = added(context, {
		...GpuMesh.streamMesh(8, 6 as BufferId, 1, VertexLayout.ParticleVisual), instanceCount: 8,
	});
	return context;
}

function treeAt(scene: Scene3D, z: float32): NodeId3D {
	const node = addMeshNode(scene, scene.rootId(), Transform3D.fromTranslation(vec3(0.0, 0.0, z)),
		scene.context.meshAt(0), scene.context.materialAt(0));
	if (!node.ok) { unreachable; }
	return node.value;
}

function runOf(scene: Scene3D, first: int32, count: int32): InstanceRun {
	return { stream: scene.context.meshAt(1), first: first, count: count };
}

test "a mesh node bound to an instance run draws one item over the run's rows" {
	const scene = Scene3D.create(forestContext());
	const tree = treeAt(scene, -5.0);
	assert setMeshInstances(scene, tree, runOf(scene, 2, 6)).ok;
	let items: Vec<DrawItem> = [];
	assert refresh(scene, items) == 1;
	const run = items[0].instances;
	assert run !== null && run.first == 2 && run.count == 6 && run.stream.index == 1;
	assert items[0].validInstances(scene.context, ProgramKey.of(Program.Lit));
	assert setMeshInstances(scene, tree, runOf(scene, 0, 3)).ok;
	assert refresh(scene, items) == 1;
	const rewritten = items[0].instances;
	assert rewritten !== null && rewritten.first == 0 && rewritten.count == 3;
	assert setMeshInstances(scene, tree, null).ok;
	assert refresh(scene, items) == 1;
	assert items[0].instances === null;
}

test "an instanced node pins its stream until it lets go of the run, is removed or closed" {
	const scene = Scene3D.create(forestContext());
	const context: DrawContext = scene.context;
	const stream: MeshId = context.meshAt(1);
	const tree = treeAt(scene, -5.0);
	assert setMeshInstances(scene, tree, runOf(scene, 0, 8)).ok;
	assert context.meshPinned(stream) == 1;
	assert setMeshInstances(scene, tree, runOf(scene, 0, 4)).ok;
	assert context.meshPinned(stream) == 1;
	assert setMeshInstances(scene, tree, null).ok;
	assert context.meshPinned(stream) == 0;
	assert setMeshInstances(scene, tree, runOf(scene, 0, 8)).ok;
	assert remove(scene, tree) == 1;
	assert context.meshPinned(stream) == 0;
	const other = treeAt(scene, -5.0);
	assert setMeshInstances(scene, other, runOf(scene, 0, 8)).ok;
	assert releaseMesh(context, stream).ok;
	assert context.hasMesh(stream);
	closeScene(scene);
	assert !context.hasMesh(stream);
}

test "an instance run is refused off a MeshInstances stream, past its capacity or on a rowless program" {
	const scene = Scene3D.create(forestContext());
	const tree = treeAt(scene, -5.0);
	const particles: InstanceRun = { stream: scene.context.meshAt(2), first: 0, count: 1 };
	const notRows = setMeshInstances(scene, tree, particles);
	assert !notRows.ok && notRows.error == InstanceError.NotAStream;
	const past = setMeshInstances(scene, tree, runOf(scene, 4, 5));
	assert !past.ok && past.error == InstanceError.PastCapacity;
	const negative = setMeshInstances(scene, tree, runOf(scene, -1, 1));
	assert !negative.ok && negative.error == InstanceError.PastCapacity;
	assert scene.context.meshPinned(scene.context.meshAt(1)) == 0;
	const made = addMaterial(scene.context,
		Material.plain(Program.Billboard, RenderState.defaults(), Phase.Opaque));
	assert made.ok;
	assert setMaterialOf(scene, tree, scene.context.lastMaterial()).ok;
	const rowless = setMeshInstances(scene, tree, runOf(scene, 0, 8));
	assert !rowless.ok && rowless.error == InstanceError.RowlessProgram;
}

function viewOf(camera: Camera3D): CameraView {
	return resolvedView(camera, 64, 64);
}

test "an instanced node is kept whole by the frustum, whose rows its own world does not bound" {
	const scene = Scene3D.create(forestContext());
	const plain = treeAt(scene, 50.0);
	const forest = treeAt(scene, 50.0);
	assert setMeshInstances(scene, forest, runOf(scene, 0, 8)).ok;
	let items: Vec<DrawItem> = [];
	assert refresh(scene, items) == 2;
	const camera: Camera3D = {
		position: vec3(0.0, 0.0, 0.0), yaw: 0.0, pitch: 0.0, nearPlane: 0.5, farPlane: 20.0,
		projection: { kind: ProjectionKind.Perspective, fovY: 1.2 },
	};
	const frustum = Frustum3D.fromMatrix(viewOf(camera).viewProj);
	let opaque = PassList.forPhase(Phase.Opaque);
	let alpha = PassList.forPhase(Phase.Alpha);
	let additive = PassList.forPhase(Phase.Additive);
	let decal = PassList.forPhase(Phase.Decal);
	let late = PassList.forPhase(Phase.DecalAfterToneMap);
	let before = PassList.forPhase(Phase.BeforeToneMap);
	let after = PassList.forPhase(Phase.AfterToneMap);
	let overlay = PassList.forPhase(Phase.Overlay);
	const excluded = collectVisible(opaque, alpha, additive, decal, late, before, after, overlay,
		items,
		scene.context.materials, scene.context.meshData, frustum);
	assert excluded == 1 && opaque.count == 1 && opaque.indices[0] == 1;
	assert plain.index != forest.index;
}

// A row per position, the identity moved there, as writeStream would have kept it.
function writeRows(context: DrawContext, positions: Vec3[]): void {
	let rows: Vec<float32> = [];
	for (const p of positions) {
		for (const v of [1.0, 0.0, 0.0, p.x, 0.0, 1.0, 0.0, p.y, 0.0, 0.0, 1.0, p.z,
			1.0, 1.0, 1.0, 1.0]) {
			rows.push(v as float32);
		}
	}
	context.streamRows[1] = move rows;
	context.streamRevisions[1] = context.streamRevisions[1] + 1;
}

function excludedBy(scene: Scene3D, items: Vec<DrawItem>): PassList {
	const camera: Camera3D = {
		position: vec3(0.0, 0.0, 0.0), yaw: 0.0, pitch: 0.0, nearPlane: 0.5, farPlane: 20.0,
		projection: { kind: ProjectionKind.Perspective, fovY: 1.2 },
	};
	const frustum = Frustum3D.fromMatrix(viewOf(camera).viewProj);
	let opaque = PassList.forPhase(Phase.Opaque);
	let alpha = PassList.forPhase(Phase.Alpha);
	let additive = PassList.forPhase(Phase.Additive);
	let decal = PassList.forPhase(Phase.Decal);
	let late = PassList.forPhase(Phase.DecalAfterToneMap);
	let before = PassList.forPhase(Phase.BeforeToneMap);
	let after = PassList.forPhase(Phase.AfterToneMap);
	let overlay = PassList.forPhase(Phase.Overlay);
	const _excluded = collectVisible(opaque, alpha, additive, decal, late, before, after, overlay,
		items, scene.context.materials, scene.context.meshData, frustum);
	return opaque;
}

test "an instanced node is culled by its mesh bounds at each row, recounted when its stream is written" {
	const scene = Scene3D.create(forestContext());
	const _plain = treeAt(scene, 50.0);
	const forest = treeAt(scene, 50.0);
	writeRows(scene.context, [vec3(0.0, 0.0, 50.0), vec3(3.0, 0.0, 60.0)]);
	assert setMeshInstances(scene, forest, runOf(scene, 0, 2)).ok;
	let items: Vec<DrawItem> = [];
	assert refresh(scene, items) == 2;
	assert excludedBy(scene, items).count == 0;
	writeRows(scene.context, [vec3(0.0, 0.0, -5.0), vec3(0.0, 0.0, 5.0)]);
	assert refresh(scene, items) == 2;
	const shown = excludedBy(scene, items);
	assert shown.count == 1 && shown.indices[0] == 1;
	const bounds = subtreeBounds(scene, forest);
	assert bounds.ok && bounds.value.min.z == -6.0 && bounds.value.max.z == 6.0 &&
		bounds.value.min.x == -1.0 && bounds.value.max.x == 1.0;
}

test "an instanced node is recounted when its mesh or the mesh's bounds change, on every refresh" {
	const context: DrawContext = forestContext();
	const wide: MeshId = added(context, GpuMesh.fullscreen(NO_BUFFER, 3));
	context.meshData[wide.index] = {
		...context.meshData[wide.index],
		bounds: Bounds3D.fromPoints(vec3(-30.0, -1.0, -30.0), vec3(30.0, 1.0, 30.0)),
	};
	const scene = Scene3D.create(context);
	const _plain = treeAt(scene, 50.0);
	const forest = treeAt(scene, 50.0);
	writeRows(scene.context, [vec3(0.0, 0.0, -40.0)]);
	assert setMeshInstances(scene, forest, runOf(scene, 0, 1)).ok;
	let items: Vec<DrawItem> = [];
	assert refresh(scene, items) == 2;
	assert excludedBy(scene, items).count == 0;
	assert setMeshOf(scene, forest, wide).ok;
	assert refresh(scene, items) == 2;
	assert excludedBy(scene, items).count == 1;
	assert setMeshOf(scene, forest, context.meshAt(0)).ok;
	assert refresh(scene, items) == 2;
	assert excludedBy(scene, items).count == 0;
	context.meshData[0] = {
		...context.meshData[0],
		bounds: Bounds3D.fromPoints(vec3(-30.0, -1.0, -30.0), vec3(30.0, 1.0, 30.0)),
	};
	assert collectDrawList(scene, items) == 2;
	assert excludedBy(scene, items).count == 1;
}

const WHITE: Rgba = { red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0 };

test "pick hits an instanced node at a row and pickedInstance names that row" {
	const context = forestContext();
	let box: MeshData = MeshData.empty();
	const _box: int32 = try addBox(box, {
		base: vec3(0.0, 0.0, 0.0), size: vec3(1.0, 1.0, 1.0), yaw: 0.0, tilt: 0.0, color: WHITE,
	}) catch -1;
	context.meshData[0] = box;
	const scene = Scene3D.create(context);
	const forest = treeAt(scene, 0.0);
	setPickable(scene, forest, true);
	writeRows(context, [vec3(0.0, 0.0, 0.0), vec3(3.0, 0.0, 0.0), vec3(6.0, 0.0, 0.0)]);
	assert setMeshInstances(scene, forest, runOf(scene, 0, 3)).ok;
	for (const row of [0, 1, 2]) {
		const ray: Ray = { origin: vec3((row * 3) as float32, 10.0, 0.0), direction: vec3(0.0, -1.0, 0.0) };
		const hit: Result<PickHit, PickError> = pickNearest(scene, ray);
		assert hit.ok && hit.value.mesh.index == forest.index && hit.value.point.y == 1.0;
		if (hit.ok) { assert pickedInstance(scene, ray, hit.value) == row; }
	}
	const between: Ray = { origin: vec3(1.5, 10.0, 0.0), direction: vec3(0.0, -1.0, 0.0) };
	const missed = pickNearest(scene, between);
	assert !missed.ok && missed.error == PickError.NothingHit;
}
