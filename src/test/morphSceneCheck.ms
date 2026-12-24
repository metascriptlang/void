import {
	Scene3D, MorphNodeError, SceneSyncError, SceneMorph, NodeId3D, Transform3D, addMorphMeshNode,
	addMeshNode, bindSceneMorph, setMorphWeights, setMeshInstances, rootId, closeScene,
	refreshChecked, setPickable, remove, subtreeBounds, fromTranslation,
} from "../void3d/scene";
import {
	MorphData, MorphGeometry, MorphGeometryError, MorphPrimitiveInput,
} from "../void3d/morphGeometry";
import {
	GltfWeightCurve, GltfWeightTrack, GltfCurveMode, forWeightValues,
} from "../void3d/gltfCurve";
import {
	GltfMorphPose, GltfMorphPoseError, bindMorphPose, sampleMorphPose,
} from "../void3d/gltfScene";
import { MeshData, addVertex, addTriangle } from "../void3d/meshData";
import {
	DrawContext, DrawItem, MESH_INSTANCE_STRIDE, VertexStorage, MeshWriteError, addMaterial,
	addMeshData, addStreamMesh, liveMeshes, localBounds, releaseMesh, sameBatch, setMeshVertices,
	withUniformCapacity, writeItemRow,
} from "../void3d/draw";
import { Bounds3D } from "../void3d/bounds";
import { Material, Phase, plain as plainMaterial } from "../void3d/material";
import { MorphStore } from "../void3d/morphStore";
import { Program, VertexLayout } from "../void3d/gpu3d";
import { PickError, pickNearest } from "../void3d/pick";
import { vec3 } from "../math/math3d";
import { Face, RenderState } from "../gpu/state";
import { meshAt, materialAt } from "./drawHelpers";

function triangle(): MeshData {
	let mesh = MeshData.empty();
	for (const point of [vec3(0, 0, 0), vec3(1, 0, 0), vec3(0, 1, 0)]) {
		const added = addVertex(
			mesh, point, vec3(0, 0, 1), { red: 1, green: 1, blue: 1, alpha: 1 },
		);
		if (!added.ok) { unreachable; }
	}
	if (!addTriangle(mesh, 0, 1, 2).ok) { unreachable; }
	return move mesh;
}

// Two targets: target 0 moves every vertex by +10 in x, target 1 by +5 in y.
function primitive(): MorphPrimitiveInput {
	return {
		base: triangle(),
		sourceVertexCount: 3,
		sourceVertices: [0, 1, 2],
		targets: [
			{ positions: [10, 0, 0, 10, 0, 0, 10, 0, 0], normals: [], tangents: [] },
			{ positions: [0, 5, 0, 0, 5, 0, 0, 5, 0], normals: [], tangents: [] },
		],
	};
}

function morphData(primitives: int32 = 1): MorphData {
	let inputs: Vec<MorphPrimitiveInput> = [];
	for (let i = 0; i < primitives; i++) { inputs.push(primitive()); }
	const made = MorphData.create(inputs, 2);
	if (!made.ok) { unreachable; }
	return made.value;
}

function sceneMorph(data: Readonly<MorphData>, weights: Vec<float32>): SceneMorph {
	const made = bindSceneMorph(data, weights);
	if (!made.ok) { unreachable; }
	return made.value;
}

when (voidDummy) {
	import { openTestDevice, closeTestDevice } from "./drawHelpers";
	import { limitVertexStorage } from "../webgpu/dummy/adapter";

	// `count` meshes that each hold the base triangle.
	function fixture(count: int32): Scene3D {
		const context = DrawContext.withUniformCapacity(256);
		for (let i = 0; i < count; i++) {
			if (!addMeshData(context, triangle()).ok) { unreachable; }
		}
		const plain = addMaterial(
			context, Material.plain(Program.Lit, RenderState.defaults(), Phase.Opaque));
		if (!plain.ok) { unreachable; }
		context.materials[0].pass.culling = Face.None;
		return Scene3D.create(context);
	}

	// Runs `check` with the vertex stage morphing, and again as on a device without vertex storage,
	// where the CPU deforms.
	function onBothPaths(check: (stored: boolean) => void): void {
		for (const stored of [true, false]) {
			limitVertexStorage(stored ? 8 : 0);
			openTestDevice();
			check(stored);
			limitVertexStorage(8);
			closeTestDevice();
		}
	}

	function owners(morph: SceneMorph | null): Vec<SceneMorph | null> {
		let list: Vec<SceneMorph | null> = [];
		list.push(morph);
		return move list;
	}

	function place(
		scene: Scene3D,
		morph: SceneMorph,
		mesh: int32,
		primitive: int32,
		at: Transform3D,
	): Result<NodeId3D, MorphNodeError> {
		return addMorphMeshNode(scene, scene.rootId(), at, scene.context.meshAt(mesh),
			scene.context.materialAt(0), morph, primitive);
	}

	test "two nodes of one morphed mesh move by their own weights, and every consumer agrees" {
		onBothPaths((stored) => {
			const scene = fixture(1);
			defer closeScene(scene);
			const context = scene.context;
			const data = morphData();
			const a = sceneMorph(data, [1, 0]);
			const b = sceneMorph(data, [0, 0]);
			const nodeA = place(scene, a, 0, 0, Transform3D.identity());
			const nodeB = place(scene, b, 0, 0, Transform3D.fromTranslation(vec3(0, 100, 0)));
			if (!nodeA.ok || !nodeB.ok) { unreachable; }
			setPickable(scene, nodeA.value, true);
			setPickable(scene, nodeB.value, true);
			let items: Vec<DrawItem> = [];
			assert refreshChecked(scene, items).ok && items.length == 2;
			const boxA: Bounds3D = items[0].localBounds(context.meshData);
			const boxB: Bounds3D = items[1].localBounds(context.meshData);
			assert boxA.min.x == 10 && boxA.max.x == 11 && boxB.min.x == 0 && boxB.max.x == 1;
			assert (items[0].morph !== null) == stored;
			assert (items[0].mesh == context.meshAt(0)) == stored;
			assert items[0].sameBatch(items[1]) == stored;
			if (!stored) {
				assert context.meshData[items[0].mesh.index].vertices[0] == 10;
				assert context.meshStorage[items[0].mesh.index] == VertexStorage.Pending;
			}
			assert context.meshData[0].vertices[0] == 0;
			const hit = pickNearest(
				scene, { origin: vec3(10.25, 0.25, 2), direction: vec3(0, 0, -1) });
			if (!hit.ok) { unreachable; }
			assert hit.value.point.x == 10.25 && hit.value.mesh.index == nodeA.value.index;
			assert hit.value.distance == 2;
			const none = pickNearest(
				scene, { origin: vec3(10.25, 100.25, 2), direction: vec3(0, 0, -1) });
			assert !none.ok && none.error == PickError.NothingHit;
			assert setMorphWeights(b, [0, 1]).ok;
			const raised = pickNearest(
				scene, { origin: vec3(0.25, 105.25, 2), direction: vec3(0, 0, -1) });
			assert raised.ok && raised.value.mesh.index == nodeB.value.index;
			assert refreshChecked(scene, items).ok;
			assert items[1].localBounds(context.meshData).min.y == 5;
			assert items[0].localBounds(context.meshData).min.y == 0;
			const under = scene.subtreeBounds(nodeB.value);
			assert under.ok && under.value.min.y == 105;
		});
	}

	test "a stored morph's row names its descriptor, whose weights follow the morph's" {
		openTestDevice();
		defer closeTestDevice();
		const scene = fixture(1);
		defer closeScene(scene);
		const morph = sceneMorph(morphData(), [1, 0]);
		const plain = addMeshNode(scene, scene.rootId(), Transform3D.identity(),
			scene.context.meshAt(0), scene.context.materialAt(0));
		assert plain.ok && place(scene, morph, 0, 0, Transform3D.identity()).ok;
		assert place(scene, morph, 0, 0, Transform3D.identity()).ok;
		let items: Vec<DrawItem> = [];
		assert refreshChecked(scene, items).ok && items.length == 3;
		assert !items[0].sameBatch(items[1]) && items[1].sameBatch(items[2]);
		let rows: Vec<float32> = new Array(3 * MESH_INSTANCE_STRIDE);
		for (let i = 0; i < 3; i++) { writeItemRow(rows, i, items[i]); }
		assert rows[12] == 1.0 && rows[MESH_INSTANCE_STRIDE + 12] == 0.0;
		assert rows[2 * MESH_INSTANCE_STRIDE + 12] == 1.0;
		const store: MorphStore = scene.context.morphs;
		assert store.weights.count == 2 && store.weights.values[0] == 1.0;
		assert store.descriptors.values[0] == store.descriptors.values[4];
		assert setMorphWeights(morph, [0.25, 0.5]).ok;
		assert refreshChecked(scene, items).ok;
		assert scene.context.morphs.weights.values[0] == 0.25;
		assert scene.context.morphs.weights.values[1] == 0.5;
	}

	test "a morph node whose rows an app writes is deformed on the CPU until it lets go of them" {
		openTestDevice();
		defer closeTestDevice();
		const scene = fixture(1);
		defer closeScene(scene);
		const context = scene.context;
		const morph = sceneMorph(morphData(), [1, 0]);
		const node = place(scene, morph, 0, 0, Transform3D.identity());
		const stream = addStreamMesh(context, 4, VertexLayout.MeshInstances);
		if (!node.ok || !stream.ok) { unreachable; }
		let items: Vec<DrawItem> = [];
		assert refreshChecked(scene, items).ok && items[0].morph !== null;
		assert setMeshInstances(scene, node.value, { stream: stream.value, first: 0, count: 0 }).ok;
		assert refreshChecked(scene, items).ok && items[0].morph === null;
		assert context.meshData[items[0].mesh.index].vertices[0] == 10;
		assert context.morphs.descriptors.count == 0 && context.morphs.weights.count == 0;
		assert setMeshInstances(scene, node.value, null).ok;
		assert refreshChecked(scene, items).ok && items[0].morph !== null;
		assert items[0].mesh == context.meshAt(0) && context.morphs.descriptors.count == 1;
		assert items[0].localBounds(context.meshData).min.x == 10;
	}

	test "a weights track publishes its node once and every primitive follows" {
		openTestDevice();
		defer closeTestDevice();
		const scene = fixture(2);
		defer closeScene(scene);
		const morph = sceneMorph(morphData(2), [0, 0]);
		assert place(scene, morph, 0, 0, Transform3D.identity()).ok;
		assert place(scene, morph, 1, 1, Transform3D.identity()).ok;
		const curve = GltfWeightCurve.forWeightValues(GltfCurveMode.Linear, 2, [0, 1], [0, 0, 1, 0.5]);
		assert curve.ok;
		if (!curve.ok) { return; }
		const tracks: Vec<GltfWeightTrack> = [{ sourceNode: 0, curve: curve.value }];
		const pose = GltfMorphPose.bindMorphPose(owners(morph), tracks);
		assert pose.ok;
		if (!pose.ok) { return; }
		const before: uint64 = morph.geometry.revision;
		const sampled = pose.value.sampleMorphPose(0.5);
		assert sampled.ok;
		if (sampled.ok) { assert sampled.value == 1; }
		assert morph.geometry.revision == before + 1;
		assert morph.geometry.weights[0] == 0.5 && morph.geometry.weights[1] == 0.25;
		let items: Vec<DrawItem> = [];
		assert refreshChecked(scene, items).ok;
		for (const item of items) {
			const box: Bounds3D = item.localBounds(scene.context.meshData);
			assert box.min.x == 5 && box.min.y == 1.25;
		}
		const other = GltfMorphPose.bindMorphPose(owners(null), tracks);
		assert !other.ok;
		if (!other.ok) { assert other.error == GltfMorphPoseError.Target; }
		const two: Vec<GltfWeightTrack> = [tracks[0], tracks[0]];
		const duplicate = GltfMorphPose.bindMorphPose(owners(morph), two);
		assert !duplicate.ok;
		if (!duplicate.ok) { assert duplicate.error == GltfMorphPoseError.DuplicateTrack; }
	}

	test "morph poses bound from one clip alias its weight curve storage" {
		openTestDevice();
		defer closeTestDevice();
		const scene = fixture(1);
		defer closeScene(scene);
		const morph = sceneMorph(morphData(1), [0, 0]);
		const curve = GltfWeightCurve.forWeightValues(GltfCurveMode.Linear, 2, [0, 1], [0, 0, 1, 0.5]);
		assert curve.ok;
		if (!curve.ok) { return; }
		const tracks: Vec<GltfWeightTrack> = [{ sourceNode: 0, curve: curve.value }];
		const a = GltfMorphPose.bindMorphPose(owners(morph), tracks);
		const b = GltfMorphPose.bindMorphPose(owners(morph), tracks);
		assert a.ok && b.ok;
		if (!a.ok || !b.ok) { return; }
		assert a.value.tracks[0].curve.times === b.value.tracks[0].curve.times;
		assert a.value.tracks[0].curve.values === curve.value.values;
		assert a.value.sampleMorphPose(0.5).ok;
		assert morph.geometry.weights[0] == 0.5 && morph.geometry.weights[1] == 0.25;
	}

	test "a failed publish is a named error and the scene never draws the previous shape as current" {
		openTestDevice();
		defer closeTestDevice();
		const scene = fixture(1);
		defer closeScene(scene);
		const morph = sceneMorph(morphData(), [1, 0]);
		const node = place(scene, morph, 0, 0, Transform3D.identity());
		assert node.ok;
		if (!node.ok) { return; }
		let items: Vec<DrawItem> = [];
		assert refreshChecked(scene, items).ok;
		const short = setMorphWeights(morph, [1]);
		assert !short.ok;
		if (!short.ok) { assert short.error == MorphGeometryError.Shape; }
		const stale = refreshChecked(scene, items);
		assert !stale.ok;
		if (!stale.ok) { assert stale.error == SceneSyncError.Morph; }
		const loose = setMorphWeights(morph, [1, NaN as float32]);
		assert !loose.ok;
		if (!loose.ok) { assert loose.error == MorphGeometryError.NonFinite; }
		assert !refreshChecked(scene, items).ok;
		morph.geometry.revision = 0xffffffffffffffff as uint64;
		const exhausted = setMorphWeights(morph, [1, 0]);
		assert !exhausted.ok;
		if (!exhausted.ok) { assert exhausted.error == MorphGeometryError.Revision; }
		morph.geometry.revision = 1;
		assert setMorphWeights(morph, [0, 1]).ok;
		assert refreshChecked(scene, items).ok;
		assert items[0].localBounds(scene.context.meshData).min.y == 5;
		setPickable(scene, node.value, true);
		const hit = pickNearest(scene, { origin: vec3(0.25, 5.25, 2), direction: vec3(0, 0, -1) });
		assert hit.ok;
	}

	test "a morph node refuses a skinned, unpublished or mismatched mesh" {
		openTestDevice();
		defer closeTestDevice();
		const scene = fixture(2);
		defer closeScene(scene);
		const context = scene.context;
		const morph = sceneMorph(morphData(), [0, 0]);
		context.meshData[1].vertices.pop();
		const shaped = place(scene, morph, 1, 0, Transform3D.identity());
		assert !shaped.ok && shaped.error == MorphNodeError.Mesh;
		const range = place(scene, morph, 0, 1, Transform3D.identity());
		assert !range.ok && range.error == MorphNodeError.Primitive;
		const bound = MorphGeometry.bind(morphData());
		if (!bound.ok) { unreachable; }
		const fresh: SceneMorph = { geometry: bound.value };
		const unpublished = place(scene, fresh, 0, 0, Transform3D.identity());
		assert !unpublished.ok && unpublished.error == MorphNodeError.Unpublished;
		context.meshData[0].hasSkin = true;
		const skinned = place(scene, morph, 0, 0, Transform3D.identity());
		assert !skinned.ok && skinned.error == MorphNodeError.Skin;
		assert scene.morphNodes == 0 && context.meshPins[0] == 0;
	}

	test "a morph node pins the mesh it was given and gives back what its path took" {
		onBothPaths((stored) => {
			const scene = fixture(1);
			defer closeScene(scene);
			const context = scene.context;
			const morph = sceneMorph(morphData(), [0, 0]);
			const node = place(scene, morph, 0, 0, Transform3D.identity());
			const second = place(scene, morph, 0, 0, Transform3D.identity());
			if (!node.ok || !second.ok) { unreachable; }
			assert scene.morphNodes == 2 && context.meshPins[0] == 2 && context.meshHolders[0] == 3;
			assert context.liveMeshes() == (stored ? 1 : 3);
			assert context.morphs.descriptors.count == (stored ? 2 : 0);
			assert context.morphs.weights.count == (stored ? 2 : 0);
			assert remove(scene, node.value) == 1 && remove(scene, second.value) == 1;
			assert scene.morphNodes == 0 && context.meshPins[0] == 0 && context.liveMeshes() == 1;
			assert context.morphs.descriptors.count == 0 && context.morphs.weights.count == 0;
			if (stored) { assert context.morphs.slabs[0].offsets.count == 6; }
			assert releaseMesh(context, context.meshAt(0)).ok;
			if (stored) { assert context.morphs.slabs[0].offsets.count == 0; }
		});
	}

	test "setMeshVertices writes only a dynamic mesh of the same shape" {
		openTestDevice();
		defer closeTestDevice();
		const scene = fixture(2);
		defer closeScene(scene);
		const context = scene.context;
		context.meshStorage[0] = VertexStorage.Dynamic;
		let moved = triangle();
		moved.vertices[0] = 7;
		const wrote = setMeshVertices(context, context.meshAt(0), moved);
		assert wrote.ok && context.meshData[0].vertices[0] == 7;
		const fixed = setMeshVertices(context, context.meshAt(1), moved);
		assert !fixed.ok;
		if (!fixed.ok) { assert fixed.error == MeshWriteError.NotDynamic; }
		moved.vertices.pop();
		const shaped = setMeshVertices(context, context.meshAt(0), moved);
		assert !shaped.ok;
		if (!shaped.ok) { assert shaped.error == MeshWriteError.Shape; }
	}
}
