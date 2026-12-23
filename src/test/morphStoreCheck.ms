import { Vec3, vec3, scaled } from "../math/math3d";
import { MeshData, addVertex, addTriangle } from "../void3d/meshData";
import {
	MorphData, MorphGeometry, MorphPrimitiveInput, publishMorphGeometry,
} from "../void3d/morphGeometry";
import {
	MORPH_DESCRIPTOR_WORDS, MORPH_OFFSET_FLOATS, MorphStore, storeDescriptor, storeOffsets,
	writeWeights,
} from "../void3d/morphStore";
import { takeRun } from "../void3d/storedRows";

function wave(seed: int32): float32 { return Math.sin((seed as float64) * 1.7) as float32; }

function morphedStrip(vertices: int32, targets: int32, seed: int32): MorphData {
	let base = MeshData.empty();
	for (let i = 0; i < vertices; i++) {
		const added = addVertex(base, vec3(i as float32, wave(i), 0.0), vec3(0.0, 0.0, 1.0),
			{ red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0 });
		if (!added.ok) { unreachable; }
	}
	for (let i = 0; i + 2 < vertices; i += 3) {
		if (!addTriangle(base, i, i + 1, i + 2).ok) { unreachable; }
	}
	let input: MorphPrimitiveInput = {
		base: move base, sourceVertexCount: vertices, sourceVertices: [], targets: [],
	};
	for (let i = 0; i < vertices; i++) { input.sourceVertices.push(i); }
	for (let target = 0; target < targets; target++) {
		let positions: Vec<float32> = [];
		let normals: Vec<float32> = [];
		for (let i = 0; i < vertices * 3; i++) {
			positions.push(wave(seed + target * 100 + i));
			normals.push(wave(seed + target * 100 + i + 50) * 0.2);
		}
		input.targets.push({ positions: move positions, normals: move normals, tangents: [] });
	}
	const made = MorphData.create([input], targets);
	if (!made.ok) { unreachable; }
	return made.value;
}

// What the vertex stage adds to a vertex's position (0) or normal (1) for an instance's descriptor.
function movedBy(store: MorphStore, row: int32, vertex: int32, vector: int32): Vec3 {
	const at: int32 = row * MORPH_DESCRIPTOR_WORDS;
	const named: Readonly<Span<uint32>> = store.descriptors.values;
	let sum: Vec3 = vec3(0.0, 0.0, 0.0);
	for (let target = 0; target < (named[at + 3] as int32); target++) {
		const offset: int32 = (named[at + 1] as int32) + target * (named[at + 2] as int32) + vertex;
		const from: int32 = offset * MORPH_OFFSET_FLOATS + vector * 4;
		const values: Readonly<Span<float32>> = store.offsets.values;
		sum = sum + vec3(values[from], values[from + 1], values[from + 2])
			.scaled(store.weights.values[(named[at] as int32) + target]);
	}
	return sum;
}

function near(a: float32, b: float32): boolean { return Math.abs(a - b) < 1e-4; }

function drawsAs(store: MorphStore, at: int32, data: MorphData, weights: Vec<float32>): boolean {
	const bound = MorphGeometry.bind(data);
	if (!bound.ok) { return false; }
	let geometry: MorphGeometry = bound.value;
	if (!publishMorphGeometry(geometry, weights).ok) { return false; }
	const stride: int32 = data.primitives[0].base.stride();
	for (let vertex = 0; vertex < data.primitives[0].base.vertexCount(); vertex++) {
		const field: int32 = vertex * stride;
		const base: Readonly<Span<float32>> = data.primitives[0].base.vertices;
		const drawn: Readonly<Span<float32>> = geometry.meshes[0].vertices;
		const position: Vec3 = movedBy(store, at, vertex, 0);
		const normal: Vec3 = movedBy(store, at, vertex, 1);
		if (!near(base[field] + position.x, drawn[field]) ||
			!near(base[field + 1] + position.y, drawn[field + 1]) ||
			!near(base[field + 2] + position.z, drawn[field + 2]) ||
			!near(base[field + 3] + normal.x, drawn[field + 3]) ||
			!near(base[field + 4] + normal.y, drawn[field + 4]) ||
			!near(base[field + 5] + normal.z, drawn[field + 5])) {
			return false;
		}
	}
	return true;
}

function described(
	ref store: MorphStore, data: MorphData, first: int32, weights: Vec<float32>,
): int32 {
	const run: int32 = store.weights.takeRun(weights.length as int32);
	writeWeights(store, run, weights);
	return storeDescriptor(store, {
		firstWeight: run, firstOffset: first,
		vertexCount: data.primitives[0].base.vertexCount(), targetCount: data.targetCount,
	});
}

test "a stored morph moves a vertex as the CPU morph does, each of one mesh by its own weights" {
	let store: MorphStore = MorphStore.empty();
	const small: MorphData = morphedStrip(6, 2, 3);
	const large: MorphData = morphedStrip(30, 5, 900);
	const smallFirst: int32 = storeOffsets(store, small.primitives[0]);
	const largeFirst: int32 = storeOffsets(store, large.primitives[0]);
	assert smallFirst == 0 && largeFirst == 12 && store.offsets.count == 12 + 150;
	const a = described(store, large, largeFirst, [0.25, 0.0, -1.0, 0.5, 2.0]);
	const b = described(store, small, smallFirst, [1.0, -0.5]);
	const c = described(store, large, largeFirst, [0.0, 0.75, 0.0, 0.0, 0.1]);
	assert drawsAs(store, a, large, [0.25, 0.0, -1.0, 0.5, 2.0]);
	assert drawsAs(store, b, small, [1.0, -0.5]);
	assert drawsAs(store, c, large, [0.0, 0.75, 0.0, 0.0, 0.1]);
	assert !drawsAs(store, c, large, [0.25, 0.0, -1.0, 0.5, 2.0]);
}

when (voidDummy) {
	import { openTestDevice, closeTestDevice } from "./drawHelpers";
	import { uploadMorphs } from "../void3d/morphStore";
	import { commit } from "../gpu/door";

	test "a frame uploads a mesh's offsets once and then only the weights that changed" {
		openTestDevice();
		defer closeTestDevice();
		let store: MorphStore = MorphStore.empty();
		const data: MorphData = morphedStrip(30, 5, 900);
		const first: int32 = storeOffsets(store, data.primitives[0]);
		const a = described(store, data, first, [0.25, 0.0, -1.0, 0.5, 2.0]);
		const b = described(store, data, first, [0.0, 0.75, 0.0, 0.0, 0.1]);
		assert uploadMorphs(store) == 150 * 48 + 10 * 4 + 2 * 16;
		commit();
		assert uploadMorphs(store) == 0;
		writeWeights(store, 5, [1.0, 1.0, 1.0, 1.0, 1.0]);
		assert uploadMorphs(store) == 5 * 4;
		assert a == 0 && b == 1;
	}
}
