// Levels of detail for the models of a document that names none, each a mesh of fewer triangles made
// from the full one (meshSimplify.ms), drawn as the levels a file brings are (gltfLevelNode.ms).

import { DEFAULT_MATERIAL, GltfData, NO_MESH, addMesh, identityTransform } from "./gltf/data";
import { levelPlaces } from "./gltfLevelNode";
import { levelsFrom } from "./gltfLevels";
import { MeshData, MeshError, triangleCount } from "./meshData";
import { SimplifyLimits, simplified } from "./meshSimplify";

const EMPTY: int32 = -1;

// The nodes that draw node `index`'s own mesh, or none when it has to stay whole: a skin or a morph
// bends the full mesh, a variant swaps it, and a line has no surface to simplify.
function drawnBy(data: Readonly<GltfData>, index: int32): Vec<int32> {
	let drawn: Vec<int32> = [];
	if (data.nodes[index].skin !== null || data.nodes[index].morph !== null) { return move drawn; }
	if (data.nodes[index].mesh >= 0) { drawn.push(index); }
	for (let i = 0; i < data.nodes[index].primitives; i++) {
		drawn.push(data.nodes[index].children[i]);
	}
	for (const node of drawn) {
		const material: int32 = data.meshMaterials[data.nodes[node].mesh];
		if (data.nodes[node].variants.length > 0 ||
			(material != DEFAULT_MATERIAL && data.materials[material].lines)) {
			return [];
		}
	}
	return move drawn;
}

// By step, the mesh made of `mesh`: the step's before it when it is no smaller, EMPTY when nothing is
// left. Every step is made from the full mesh.
function lowerMeshes(
	ref data: GltfData, mesh: int32, steps: Readonly<Span<SimplifyLimits>>,
): Result<Vec<int32>, MeshError> {
	let made: Vec<int32> = [];
	let before: int32 = mesh;
	for (const step of steps) {
		let lower: MeshData = try data.meshes[mesh].simplified(step);
		const left: int32 = lower.triangleCount();
		if (left == 0) { made.push(EMPTY); continue; }
		if (left < data.meshes[before].triangleCount()) {
			before = addMesh(data, move lower, data.meshMaterials[mesh]);
		}
		made.push(before);
	}
	return Result.ok(move made);
}

function trianglesOf(data: Readonly<GltfData>, meshes: Readonly<Span<int32>>): int32 {
	let count: int32 = 0;
	for (const mesh of meshes) {
		if (mesh != EMPTY) { count += data.meshes[mesh].triangleCount(); }
	}
	return count;
}

// The node that draws the mesh and nothing else, so that what stands under `index` stays when the
// level changes.
function alone(ref data: GltfData, index: int32): int32 {
	const parts: int32 = data.nodes[index].primitives;
	if (data.nodes[index].children.length == parts) { return index; }
	const holder = data.nodes.length as int32;
	const children: Vec<int32> = data.nodes[index].children;
	data.nodes.push({
		name: data.nodes[index].name, mesh: data.nodes[index].mesh, local: identityTransform(),
		children: [...children[0..parts]], primitives: parts,
	});
	data.nodes[index].mesh = NO_MESH;
	data.nodes[index].primitives = 0;
	data.nodes[index].children = [holder, ...children[parts..children.length]];
	return holder;
}

function levelNode(
	ref data: GltfData, finest: int32, meshes: Readonly<Span<int32>>, whole: boolean,
): int32 {
	const name: string = data.nodes[finest].name;
	const node = data.nodes.length as int32;
	data.nodes.push({
		name: name, mesh: whole ? meshes[0] : NO_MESH, local: identityTransform(), children: [],
	});
	if (whole) { return node; }
	for (const mesh of meshes) {
		if (mesh == EMPTY) { continue; }
		data.nodes[node].children.push(data.nodes.length as int32);
		data.nodes.push({ name: name, mesh: mesh, local: identityTransform(), children: [] });
	}
	data.nodes[node].primitives = data.nodes[node].children.length as int32;
	return node;
}

// Gives every model that can change whole a level per step, `steps` from fine to coarse, and returns
// how many got one. A step that leaves nothing of a model, or takes nothing more off it, is no level
// of it. They give way at half the screen's height, then a quarter and on, and the last is never
// hidden, unless `data.nodes[..].levels` is told otherwise.
export function generateLevels(
	ref data: GltfData, steps: Readonly<Span<SimplifyLimits>>,
): Result<int32, MeshError> {
	const written: int32 = data.nodes.length as int32;
	const finest: Vec<int32> = levelPlaces(data).finest;
	let part: Vec<boolean> = new Array(written);
	for (let index = 0; index < written; index++) {
		for (let i = 0; i < data.nodes[index].primitives; i++) {
			part[data.nodes[index].children[i]] = true;
		}
	}
	let made: Map<int32, Vec<int32>> = new Map();
	let models: int32 = 0;
	for (let index = 0; index < written; index++) {
		if (part[index] || finest[index] >= 0) { continue; }
		let meshes: Vec<int32> = [];
		for (const node of drawnBy(data, index)) { meshes.push(data.nodes[node].mesh); }
		if (meshes.length == 0) { continue; }
		for (const mesh of meshes) {
			if (!made.has(mesh)) { made.set(mesh, try lowerMeshes(data, mesh, steps)); }
		}
		let before: int32 = trianglesOf(data, meshes);
		let levels: Vec<Vec<int32>> = [];
		for (let step = 0; step < steps.length; step++) {
			let level: Vec<int32> = [];
			for (const mesh of meshes) {
				const lower = made.get(mesh);
				if (lower !== null) { level.push(lower[step]); }
			}
			const left: int32 = trianglesOf(data, level);
			if (left == 0 || left >= before) { continue; }
			before = left;
			levels.push(move level);
		}
		if (levels.length == 0) { continue; }
		const whole: boolean = data.nodes[index].mesh >= 0;
		const holder: int32 = alone(data, index);
		let nodes: Vec<int32> = [];
		for (const level of levels) { nodes.push(levelNode(data, holder, level, whole)); }
		for (const node of nodes) { data.nodes[holder].children.push(node); }
		data.nodes[holder].levels = levelsFrom(move nodes, []);
		models++;
	}
	return Result.ok(models);
}
