// What a decoded model draws, worked out on the CPU by glTF 2.0's own rules, for the checks that hold
// OBJ and FBX files to it.

import { composeTransform, Mat4, multiplyAffine, Vec3, vec3 } from "../math/math3d";
import { indexAt, indexCount, MeshData, stride } from "../void3d/meshData";
import { GltfData } from "../void3d/gltf";
import { GltfCurvePath, sample, sampleWeights } from "../void3d/gltfCurve";
import { SkinInfluences } from "../void3d/skinInfluences";

const NO_CLIP: int32 = -1;

function localOf(data: GltfData, node: int32, clip: int32, seconds: float64): Mat4 {
	let local = data.nodes[node].local;
	if (clip != NO_CLIP) {
		for (const track of data.animations[clip].tracks) {
			if (track.sourceNode != node) { continue; }
			const at = track.curve.sample(seconds);
			if (!at.ok) { unreachable; }
			const value = at.value;
			if (track.curve.path == GltfCurvePath.Translation) { local.position = vec3(value.x, value.y, value.z); }
			else if (track.curve.path == GltfCurvePath.Scale) { local.scale = vec3(value.x, value.y, value.z); }
			else { local.rotation = { x: value.x, y: value.y, z: value.z, w: value.w }; }
		}
	}
	return composeTransform(local.position, local.rotation, local.scale);
}

function placeNodes(data: GltfData, node: int32, parent: Mat4, clip: int32, seconds: float64, ref worlds: Vec<Mat4>): void {
	worlds[node] = localOf(data, node, clip, seconds).multiplyAffine(parent);
	for (const child of data.nodes[node].children) { placeNodes(data, child, worlds[node], clip, seconds, worlds); }
}

function weightsOf(data: GltfData, node: int32, clip: int32, seconds: float64): Vec<float32> {
	if (clip != NO_CLIP) {
		for (const track of data.animations[clip].weightTracks) {
			if (track.sourceNode != node) { continue; }
			const at = track.curve.sampleWeights(seconds);
			if (at.ok) { return at.value; }
		}
	}
	return data.nodes[node].weights;
}

function pointAt(mesh: MeshData, vertex: int32): Vec3 {
	const at = vertex * mesh.stride();
	return vec3(mesh.vertices[at], mesh.vertices[at + 1], mesh.vertices[at + 2]);
}

function sumOf(a: Vec3, b: Vec3, share: float32): Vec3 { return vec3(a.x + b.x * share, a.y + b.y * share, a.z + b.z * share); }

function morphed(data: GltfData, node: int32, mesh: int32, vertex: int32, weights: Readonly<Span<float32>>): Vec3 {
	let point = pointAt(data.meshes[mesh], vertex);
	const index = data.nodes[node].morph;
	if (index === null) { return point; }
	const morph = data.morphs[index];
	const deltas = morph.data.primitives[mesh - morph.meshIndex].targetVertexXyz;
	const count = (data.meshes[mesh].vertices.length as int32) / data.meshes[mesh].stride();
	for (let target = 0; target < morph.targetCount; target++) {
		const at = (target * count + vertex) * 9;
		point = sumOf(point, vec3(deltas[at], deltas[at + 1], deltas[at + 2]), weights[target]);
	}
	return point;
}

function skinned(data: GltfData, skin: int32, influences: SkinInfluences, vertex: int32, point: Vec3, worlds: Readonly<Span<Mat4>>): Vec3 {
	let sum = vec3(0.0, 0.0, 0.0);
	for (let i = vertex * 4; i < vertex * 4 + 4; i++) {
		if (influences.weights[i] == 0.0) { continue; }
		const joint = influences.joints[i];
		const moved = point * data.skins[skin].inverseBindMatrices[joint] * worlds[data.skins[skin].joints[joint]];
		sum = sumOf(sum, moved, influences.weights[i]);
	}
	return sum;
}

// The corners of every triangle in the scene's space, three to a triangle; `clip` -1 for the rest pose.
export function drawnCorners(data: GltfData, clip: int32 = NO_CLIP, seconds: float64 = 0.0): Vec<Vec3> {
	let worlds: Vec<Mat4> = new Array(data.nodes.length as int32);
	const upright = composeTransform(vec3(0.0, 0.0, 0.0), { x: 0.0, y: 0.0, z: 0.0, w: 1.0 }, vec3(1.0, 1.0, 1.0));
	for (const root of data.sceneRoots) { placeNodes(data, root, upright, clip, seconds, worlds); }
	let corners: Vec<Vec3> = [];
	for (let node = 0; node < (data.nodes.length as int32); node++) {
		const skin = data.nodes[node].skin;
		if (skin !== null) {
			for (const index of data.nodes[node].skinMeshes) {
				const part = data.skinMeshes[index];
				if (part === null) { unreachable; }
				for (let i = 0; i < part.mesh.indexCount(); i++) {
					const vertex = part.mesh.indexAt(i) as int32;
					corners.push(skinned(data, skin, part.influences, vertex, pointAt(part.mesh, vertex), worlds));
				}
			}
			continue;
		}
		const mesh = data.nodes[node].mesh;
		if (mesh < 0) { continue; }
		const weights = weightsOf(data, node, clip, seconds);
		for (let i = 0; i < data.meshes[mesh].indexCount(); i++) {
			corners.push(morphed(data, node, mesh, data.meshes[mesh].indexAt(i) as int32, weights) * worlds[node]);
		}
	}
	return corners;
}

// What closed surfaces enclose, positive when their triangles run counter-clockwise from outside.
export function volumeOf(corners: Readonly<Span<Vec3>>): float64 {
	let sum: float64 = 0.0;
	for (let i = 0; i + 2 < (corners.length as int32); i += 3) {
		const a = corners[i];
		const b = corners[i + 1];
		const c = corners[i + 2];
		sum += (a.x * (b.y * c.z - b.z * c.y) + a.y * (b.z * c.x - b.x * c.z) + a.z * (b.x * c.y - b.y * c.x)) as float64;
	}
	return sum / 6.0;
}

function nearest(point: Vec3, among: Readonly<Span<Vec3>>): float64 {
	let least: float64 = 1000000000.0;
	for (const other of among) {
		const x = (point.x - other.x) as float64;
		const y = (point.y - other.y) as float64;
		const z = (point.z - other.z) as float64;
		least = Math.min(least, x * x + y * y + z * z);
	}
	return Math.sqrt(least);
}

// How far a point of either set lies from the other set, at worst.
export function apart(a: Readonly<Span<Vec3>>, b: Readonly<Span<Vec3>>): float64 {
	let most: float64 = a.length == 0 || b.length == 0 ? 1000000000.0 : 0.0;
	for (const point of a) { most = Math.max(most, nearest(point, b)); }
	for (const point of b) { most = Math.max(most, nearest(point, a)); }
	return most;
}
