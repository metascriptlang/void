import { vec3 } from "../math/math3d";
import { Camera3D, CameraView, CameraError, ProjectionKind } from "../void3d/camera";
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
	remove, closeScene, refresh,
} from "../void3d/scene";
import { PassList, collectVisible } from "../void3d/passList";
import { added, contextOf, meshAt, materialAt, lastMaterial } from "./drawHelpers";

function forestContext(): DrawContext {
	const context: DrawContext = contextOf(1, 1);
	context.meshData[0] = {
		...context.meshData[0],
		bounds: Bounds3D.fromPoints(vec3(-1.0, -1.0, -1.0), vec3(1.0, 1.0, 1.0)),
	};
	const _stream: MeshId = added(context, {
		...GpuMesh.streamMesh(8, 5, 1, VertexLayout.MeshInstances), instanceCount: 8,
	});
	const _particles: MeshId = added(context, {
		...GpuMesh.streamMesh(8, 6, 1, VertexLayout.ParticleVisual), instanceCount: 8,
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
	const view: Result<CameraView, CameraError> = camera.resolve(64, 64);
	if (!view.ok) { unreachable; }
	return view.value;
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
