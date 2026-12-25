import { vec3 } from "../math/math3d";
import { MeshLod, MeshLodRanges } from "../void3d/meshLod";
import { DrawContext, DrawItem, GpuMesh, MeshId } from "../void3d/draw";
import {
	Scene3D, NodeId3D, SceneError, Transform3D, addMeshNode, addLodMeshNode, setMeshRange,
	setMeshOf, refresh,
} from "../void3d/scene";
import { added, contextOf, meshAt, materialAt } from "./drawHelpers";
import { NO_BUFFER } from "../gpu/handles";

function nineAndThree(): DrawContext {
	const context: DrawContext = contextOf(0, 1);
	const _nine: MeshId = added(context, GpuMesh.fullscreen(NO_BUFFER, 9));
	const _three: MeshId = added(context, GpuMesh.fullscreen(NO_BUFFER, 3));
	return context;
}

function plainNode(scene: Scene3D): NodeId3D {
	const node = addMeshNode(scene, scene.rootId(), Transform3D.identity(),
		scene.context.meshAt(0), scene.context.materialAt(0));
	if (!node.ok) { unreachable; }
	return node.value;
}

test "a plain mesh node's range is set, seen by refresh, and cleared" {
	const scene = Scene3D.create(nineAndThree());
	const node = plainNode(scene);
	let items: Vec<DrawItem> = [];
	assert refresh(scene, items) == 1 && items[0].range === null;
	assert setMeshRange(scene, node, { base: 6, count: 3 }).ok;
	assert refresh(scene, items) == 1;
	const range = items[0].range;
	assert range !== null && range.base == 6 && range.count == 3;
	assert setMeshRange(scene, node, null).ok;
	assert refresh(scene, items) == 1 && items[0].range === null;
}

test "a range past the mesh, or on a node whose LOD owns it, is refused" {
	const scene = Scene3D.create(nineAndThree());
	const node = plainNode(scene);
	const past = setMeshRange(scene, node, { base: 6, count: 4 });
	assert !past.ok && past.error == SceneError.DrawRange;
	const negative = setMeshRange(scene, node, { base: -3, count: 3 });
	assert !negative.ok && negative.error == SceneError.DrawRange;
	assert setMeshRange(scene, node, { base: 6, count: 3 }).ok;
	const shorter = setMeshOf(scene, node, scene.context.meshAt(1));
	assert !shorter.ok && shorter.error == SceneError.DrawRange;
	assert setMeshRange(scene, node, { base: 0, count: 3 }).ok;
	assert setMeshOf(scene, node, scene.context.meshAt(1)).ok;
	const levels = MeshLod.create(2, [0.5], 0.1);
	const ranges = MeshLodRanges.fromElementRanges(2, 1, 9,
		[{ base: 0, count: 6 }, { base: 6, count: 3 }]);
	if (!levels.ok || !ranges.ok) { unreachable; }
	const lod = addLodMeshNode(scene, scene.rootId(), Transform3D.fromTranslation(
		vec3(0.0, 0.0, -3.0)), scene.context.meshAt(0), scene.context.materialAt(0),
		levels.value, ranges.value, 0);
	assert lod.ok;
	const owned = setMeshRange(scene, lod.value, { base: 0, count: 3 });
	assert !owned.ok && owned.error == SceneError.MeshLod;
}
