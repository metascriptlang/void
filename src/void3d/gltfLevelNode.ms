// The mesh nodes of a document's levels of detail. Each level's meshes are LOD nodes whose range is
// empty at every level but their own, and all of a model pick by the one sphere around its finest
// level, so they change together and a level may have materials and a vertex format of its own.

import { Mat4, Vec3, composeTransform, identity, inverseAffine } from "../math/math3d";
import { Bounds3D, addBounds, boundingSphereRadius, center, transformed } from "./bounds";
import { MaterialId, MeshId, elementCount } from "./draw";
import { GltfData, GltfTransform } from "./gltf";
import { MeshLod, MeshLodRangeSource, MeshLodRanges } from "./meshLod";
import {
	NodeId3D, Scene3D, SceneError, Transform3D, addLodMeshNode, setLodSphere,
} from "./scene";

// By node: the finest level's node of the model it belongs to (-1 for none), which level it is, and
// its matrix to that node. `bounds` are the finest level's, by the finest node.
export struct GltfLevelPlaces {
	finest: Vec<int32>;
	level: Vec<int32>;
	toFinest: Vec<Mat4>;
	bounds: Vec<Bounds3D>;
}

function matrixOf(local: GltfTransform): Mat4 {
	return composeTransform(local.position, local.rotation, local.scale);
}

// Of a document whose graph is valid.
export function levelPlaces(data: Readonly<GltfData>): GltfLevelPlaces {
	let places: GltfLevelPlaces = { finest: [], level: [], toFinest: [], bounds: [] };
	for (const _node of data.nodes) {
		places.finest.push(-1);
		places.level.push(0);
		places.toFinest.push(identity());
		places.bounds.push(Bounds3D.empty());
	}
	let stack: Vec<int32> = [...data.sceneRoots];
	while (stack.length > 0) {
		const node: int32 = stack.pop() ?? -1;
		const levels = data.nodes[node].levels;
		if (levels !== null) {
			places.finest[node] = node;
			places.level[node] = 0;
			places.toFinest[node] = identity();
		}
		const finest: int32 = places.finest[node];
		const mesh: int32 = data.nodes[node].mesh;
		if (finest >= 0 && places.level[node] == 0 && mesh >= 0) {
			addBounds(places.bounds[finest],
				data.meshes[mesh].bounds.transformed(places.toFinest[node]));
		}
		for (const child of data.nodes[node].children) {
			places.finest[child] = finest;
			places.level[child] = places.level[node];
			if (finest >= 0) {
				places.toFinest[child] = matrixOf(data.nodes[child].local) * places.toFinest[node];
			}
			stack.push(child);
		}
		if (levels === null) { continue; }
		for (let i = 0; i < levels.nodes.length; i++) { places.level[levels.nodes[i]] = i + 1; }
	}
	return places;
}

function largestScale(matrix: Mat4): float64 {
	const x: float64 = Math.hypot(matrix.m11, matrix.m12, matrix.m13);
	const y: float64 = Math.hypot(matrix.m21, matrix.m22, matrix.m23);
	const z: float64 = Math.hypot(matrix.m31, matrix.m32, matrix.m33);
	return Math.max(x, Math.max(y, z));
}

export function addLevelNode(
	scene: Scene3D, under: NodeId3D, local: Transform3D, mesh: MeshId, material: MaterialId,
	data: Readonly<GltfData>, places: Readonly<GltfLevelPlaces>, node: int32,
): Result<NodeId3D, SceneError> {
	const finest: int32 = places.finest[node];
	const levels = data.nodes[finest].levels;
	if (levels === null) { return Result.err(SceneError.MeshLod); }
	const count: int32 = (levels.nodes.length as int32) + 1;
	const elements: int32 = scene.context.meshes[mesh.index].elementCount();
	let ranges: Vec<MeshLodRangeSource> = [];
	for (let level = 0; level < count; level++) {
		ranges.push({ base: 0, count: level == places.level[node] ? elements : 0 });
	}
	const config = MeshLod.create(count, levels.thresholds, levels.hiddenBelow);
	const table = MeshLodRanges.fromElementRanges(count, 1, elements, ranges);
	if (!config.ok || !table.ok) { return Result.err(SceneError.MeshLod); }
	const added: NodeId3D = try addLodMeshNode(
		scene, under, local, mesh, material, config.value, table.value, 0);
	const bounds: Bounds3D = places.bounds[finest];
	const scale: float64 = largestScale(places.toFinest[node]);
	if (bounds.isEmpty() || scale == 0.0) { return Result.ok(added); }
	const middle: Vec3 = bounds.center() * places.toFinest[node].inverseAffine();
	const _shared = try setLodSphere(
		scene, added, middle, (bounds.boundingSphereRadius() as float64) / scale);
	return Result.ok(added);
}
