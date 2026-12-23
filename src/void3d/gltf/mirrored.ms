import { Vec3 } from "../../math/math3d";
import { GltfError } from "../gltfJson";
import { rebased } from "../morphGeometry";
import { MeshData, addTriangle, vertexCount, indexAt, indexCount, copy } from "../meshData";
import { DEFAULT_MATERIAL, GltfData } from "./data";

// The front of a triangle under a mirroring node is its back, so such a node draws a copy whose
// triangles run the other way (PlayCanvas e8346e7 flips the cull mode per node instead,
// src/scene/mesh-instance.js flipFacesFactor). What an animation or the app mirrors later is not
// turned, nor a skin whose joints mirror.
export function turnMirrored(ref data: GltfData): Result<void, GltfError> {
	let mirrors: Vec<boolean> = new Array(data.nodes.length as int32);
	let turned: Vec<int32> = [];
	for (const _mesh of data.meshes) { turned.push(-1); }
	let morphs: Vec<int32> = [];
	for (const _morph of data.morphs) { morphs.push(-1); }
	let done: Vec<boolean> = new Array(data.nodes.length as int32);
	let stack: Vec<int32> = [...data.sceneRoots];
	while (stack.length > 0) {
		const node: int32 = stack.pop() ?? -1;
		const scale: Vec3 = data.nodes[node].local.scale;
		if (scale.x * scale.y * scale.z < 0.0) { mirrors[node] = !mirrors[node]; }
		for (const child of data.nodes[node].children) {
			mirrors[child] = mirrors[node];
			stack.push(child);
		}
		if (!mirrors[node] || done[node]) { continue; }
		const morph = data.nodes[node].morph;
		if (morph !== null) {
			if (data.nodes[node].skin === null) { const _turned = try turnMorphNode(data, node, morph, morphs, done); }
			continue;
		}
		if (data.nodes[node].mesh >= 0) { data.nodes[node].mesh = try turnedMesh(data, turned, data.nodes[node].mesh); }
		for (let i = 0; i < data.nodes[node].variants.length; i++) {
			data.nodes[node].variants[i].mesh = try turnedMesh(data, turned, data.nodes[node].variants[i].mesh);
		}
	}
	return Result.ok(null);
}

function turnedMesh(ref data: GltfData, ref turned: Vec<int32>, mesh: int32): Result<int32, GltfError> {
	const material: int32 = data.meshMaterials[mesh];
	if (material != DEFAULT_MATERIAL && data.materials[material].lines) { return Result.ok(mesh); }
	if (mesh >= turned.length || turned[mesh] >= 0) { return Result.ok(mesh >= turned.length ? mesh : turned[mesh]); }
	turned[mesh] = data.meshes.length as int32;
	data.meshes.push(try turnedOver(data.meshes[mesh]));
	data.skinMeshes.push(null);
	data.meshMaterials.push(material);
	return Result.ok(turned[mesh]);
}

function turnedOver(mesh: Readonly<MeshData>): Result<MeshData, GltfError> {
	const corners: int32 = mesh.indexCount();
	let copy: MeshData = mesh.copy();
	copy.indices = [];
	copy.wideIndices = mesh.wideIndices !== null || mesh.vertexCount() > 65535 ? [] : null;
	for (let at = 0; at < (corners == 0 ? mesh.vertexCount() : corners); at += 3) {
		const a: int32 = corners == 0 ? at : mesh.indexAt(at) as int32;
		const b: int32 = corners == 0 ? at + 1 : mesh.indexAt(at + 1) as int32;
		const c: int32 = corners == 0 ? at + 2 : mesh.indexAt(at + 2) as int32;
		if (!addTriangle(copy, a, c, b).ok) { return Result.err(GltfError.MeshTooLarge); }
	}
	return Result.ok(move copy);
}

// The node's primitives are its own mesh or its children's (placePrimitives), and lie together.
function turnMorphNode(
	ref data: GltfData, node: int32, morph: int32, ref morphs: Vec<int32>, ref done: Vec<boolean>,
): Result<void, GltfError> {
	const first: int32 = data.morphs[morph].firstPrimitive;
	const count: int32 = data.morphs[morph].data.primitives.length as int32;
	if (morphs[morph] < 0) {
		const start: int32 = data.meshes.length as int32;
		let bases: Vec<MeshData> = [];
		for (let i = 0; i < count; i++) {
			bases.push(try turnedOver(data.meshes[first + i]));
			data.meshes.push(bases[i]);
			data.skinMeshes.push(null);
			data.meshMaterials.push(data.meshMaterials[first + i]);
		}
		const rebuilt = data.morphs[morph].data.rebased(bases);
		if (!rebuilt.ok) { return Result.err(GltfError.Unsupported); }
		morphs[morph] = data.morphs.length as int32;
		data.morphs.push({
			meshIndex: data.morphs[morph].meshIndex, firstPrimitive: start,
			targetCount: data.morphs[morph].targetCount, data: rebuilt.value,
			meshWeights: [...data.morphs[morph].meshWeights],
		});
	}
	const start: int32 = data.morphs[morphs[morph]].firstPrimitive;
	data.nodes[node].morph = morphs[morph] as (int32 | null);
	if (data.nodes[node].mesh >= 0) { data.nodes[node].mesh += start - first; }
	for (const child of data.nodes[node].children) {
		const mesh: int32 = data.nodes[child].mesh;
		if (data.nodes[child].morph !== null || mesh < first || mesh >= first + count) { continue; }
		data.nodes[child].mesh += start - first;
		done[child] = true;
	}
	return Result.ok(null);
}
