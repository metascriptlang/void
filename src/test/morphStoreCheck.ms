import { vec3 } from "../math/math3d";
import { MeshData, addVertex, addTriangle } from "../void3d/meshData";
import {
	MorphData, MorphGeometry, MorphPrimitiveInput, publishMorphGeometry,
} from "../void3d/morphGeometry";
import {
	MORPH_DESCRIPTOR_WORDS, MORPH_OFFSET_FLOATS, MorphStore, StoredOffsets, freeOffsets,
	storeDescriptor, storeOffsets, writeWeights,
} from "../void3d/morphStore";
import { takeRun } from "../void3d/storedRows";
import { Program } from "../void3d/program";
import { ProgramKey, withSkin } from "../void3d/gpu3d";
import { PROGRAM_KEYS } from "../void3d/programTableData";
import {
	LitAttributes, LitKey, MorphDescriptor as ShaderDescriptor, MorphOffset, MorphWeight, MorphedVertex,
	TexturedAttributes, VertexBindings, litTexturedVs, litVs, morphVertex, unlitTexturedVs,
} from "../void3d/shader3d";
import {
	pixelArtLitTexturedVs, pixelArtLitVs, pixelArtUnlitTexturedVs,
} from "../void3d/pixelArt3d";
import { Mat4x4f, Vec3f, Vec4f, length, mat4x4f, vec2f, vec3f, vec4f } from "../shader/std";
import { NO_BUFFER } from "../gpu/handles";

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

function quad(values: Readonly<Span<float32>>, at: int32): Vec4f {
	return vec4f(values[at], values[at + 1], values[at + 2], values[at + 3]);
}

// The store's buffers as the vertex stage reads them, the offsets from one slab.
function boundTo(store: MorphStore, slab: int32): VertexBindings {
	let weights: MorphWeight[] = [];
	for (let i = 0; i < store.weights.count; i++) {
		weights.push({ weight: store.weights.values[i] });
	}
	let offsets: MorphOffset[] = [];
	for (let row = 0; row < store.slabs[slab].offsets.count; row++) {
		const at: int32 = row * MORPH_OFFSET_FLOATS;
		offsets.push({
			position: quad(store.slabs[slab].offsets.values, at),
			normal: quad(store.slabs[slab].offsets.values, at + 4),
			tangent: quad(store.slabs[slab].offsets.values, at + 8),
		});
	}
	let named: ShaderDescriptor[] = [];
	for (let row = 0; row < store.descriptors.count; row++) {
		const at: int32 = row * MORPH_DESCRIPTOR_WORDS;
		named.push({
			firstWeight: store.descriptors.values[at], firstOffset: store.descriptors.values[at + 1],
			vertexCount: store.descriptors.values[at + 2],
			targetCount: store.descriptors.values[at + 3],
		});
	}
	const none: Vec4f = vec4f(0.0);
	const identity: Mat4x4f = mat4x4f(none, none, none, none);
	return {
		keptRows: [], jointRows: [], morphWeights: weights, morphOffsets: offsets,
		morphDescriptors: named,
		vertexParams: { viewProj: identity, cameraRight: none, cameraUp: none, cameraPosition: none },
	};
}

function near(moved: Vec3f, drawn: Readonly<Span<float32>>, at: int32): boolean {
	return Math.abs(moved.x - drawn[at]) < 1e-4 && Math.abs(moved.y - drawn[at + 1]) < 1e-4 &&
		Math.abs(moved.z - drawn[at + 2]) < 1e-4;
}

function drawsAs(
	store: MorphStore, at: int32, data: MorphData, weights: Vec<float32>, slab: int32 = 0,
): boolean {
	const bound = MorphGeometry.bind(data);
	if (!bound.ok) { return false; }
	let geometry: MorphGeometry = bound.value;
	if (!publishMorphGeometry(geometry, weights).ok) { return false; }
	const b: VertexBindings = boundTo(store, slab);
	const stride: int32 = data.primitives[0].base.stride();
	const base: Readonly<Span<float32>> = data.primitives[0].base.vertices;
	const drawn: Readonly<Span<float32>> = geometry.meshes[0].vertices;
	for (let vertex = 0; vertex < data.primitives[0].base.vertexCount(); vertex++) {
		const field: int32 = vertex * stride;
		const moved: MorphedVertex = morphVertex(b, at as float32, vertex as uint32, {
			position: vec3f(base[field], base[field + 1], base[field + 2]),
			normal: vec3f(base[field + 3], base[field + 4], base[field + 5]),
			tangent: vec3f(0.0, 0.0, 0.0),
		});
		if (!near(moved.position, drawn, field) || !near(moved.normal, drawn, field + 3)) {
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

function stored(
	ref store: MorphStore, data: MorphData, slabRows: int32 = 1 << 20,
): StoredOffsets {
	const run = storeOffsets(store, data.primitives[0], slabRows);
	if (run === null) { unreachable; }
	return run;
}

test "a stored morph moves a vertex as the CPU morph does, each of one mesh by its own weights" {
	let store: MorphStore = MorphStore.empty();
	const small: MorphData = morphedStrip(6, 2, 3);
	const large: MorphData = morphedStrip(30, 5, 900);
	const smallFirst: int32 = stored(store, small).first;
	const largeFirst: int32 = stored(store, large).first;
	assert smallFirst == 0 && largeFirst == 12 && store.slabs[0].offsets.count == 12 + 150;
	const a = described(store, large, largeFirst, [0.25, 0.0, -1.0, 0.5, 2.0]);
	const b = described(store, small, smallFirst, [1.0, -0.5]);
	const c = described(store, large, largeFirst, [0.0, 0.75, 0.0, 0.0, 0.1]);
	assert drawsAs(store, a, large, [0.25, 0.0, -1.0, 0.5, 2.0]);
	assert drawsAs(store, b, small, [1.0, -0.5]);
	assert drawsAs(store, c, large, [0.0, 0.75, 0.0, 0.0, 0.1]);
	assert !drawsAs(store, c, large, [0.25, 0.0, -1.0, 0.5, 2.0]);
}

test "offsets past what one slab holds open another, and a primitive no slab holds stays on the CPU" {
	let store: MorphStore = MorphStore.empty();
	const small: MorphData = morphedStrip(6, 2, 3);
	const large: MorphData = morphedStrip(30, 5, 900);
	const first: StoredOffsets = stored(store, large, 160);
	const second: StoredOffsets = stored(store, small, 160);
	const third: StoredOffsets = stored(store, small, 160);
	assert first.slab == 0 && second.slab == 1 && third.slab == 1 && third.first == 12;
	const weights: Vec<float32> = [1.0, -0.5];
	const row = described(store, small, third.first, weights);
	assert drawsAs(store, row, small, weights, 1);
	assert storeOffsets(store, morphedStrip(33, 5, 1).primitives[0], 160) === null;
	assert store.slabs.length == 2;
	freeOffsets(store, first);
	assert stored(store, small, 160).slab == 0;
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
		const first: int32 = stored(store, data).first;
		const a = described(store, data, first, [0.25, 0.0, -1.0, 0.5, 2.0]);
		const b = described(store, data, first, [0.0, 0.75, 0.0, 0.0, 0.1]);
		assert uploadMorphs(store) == 150 * 48 + 10 * 4 + 2 * 16;
		commit();
		assert uploadMorphs(store) == 0;
		writeWeights(store, 5, [1.0, 1.0, 1.0, 1.0, 1.0]);
		assert uploadMorphs(store) == 5 * 4;
		assert a == 0 && b == 1;
	}

	test "a slab whose meshes are gone lets go of its buffer, and is filled again by the next one" {
		openTestDevice();
		defer closeTestDevice();
		let store: MorphStore = MorphStore.empty();
		const data: MorphData = morphedStrip(30, 5, 900);
		const run: StoredOffsets = stored(store, data);
		assert uploadMorphs(store) == 150 * 48 && store.slabs[0].offsets.buffer != NO_BUFFER;
		freeOffsets(store, run);
		commit();
		assert uploadMorphs(store) == 0 && store.slabs[0].offsets.buffer == NO_BUFFER;
		assert store.slabs[0].offsets.values.length == 0;
		assert stored(store, data).slab == 0 && uploadMorphs(store) == 150 * 48;
	}
}

test "every mesh program has its morphed twin, so no stored morph is drawn at rest" {
	const programOfBits: int32 = 31;
	const meshPrograms: Vec<int32> = [
		Program.Lit as int32, Program.LitTextured as int32, Program.UnlitTextured as int32,
		Program.Outline as int32,
	];
	const plain: ProgramKey = ProgramKey.of(Program.Lit);
	const storesJoints: ProgramKey = { ...plain, jointStorage: true };
	const morphs: ProgramKey = { ...plain, morphed: true };
	const skinned: int32 = plain.withSkin().bits() ^ plain.bits();
	const joints: int32 = storesJoints.bits() ^ plain.bits();
	const morphed: int32 = morphs.bits() ^ plain.bits();
	let declared: Set<int32> = new Set();
	for (const bits of PROGRAM_KEYS) { declared.add(bits); }
	let missing: Vec<int32> = [];
	let twins: int32 = 0;
	for (const bits of PROGRAM_KEYS) {
		const onPalette: boolean = (bits & skinned) != 0 && (bits & joints) == 0;
		if (onPalette || (bits & morphed) != 0 || !meshPrograms.includes(bits & programOfBits)) { continue; }
		if (declared.has(bits | morphed)) { twins += 1; } else { missing.push(bits); }
	}
	assert missing.length == 0 && twins > 0;
}

test "every mesh vertex stage of both looks morphs, in the instance's place, and keeps its own colour" {
	const data: MorphData = morphedStrip(6, 2, 3);
	let store: MorphStore = MorphStore.empty();
	const weights: Vec<float32> = [0.75, 0.5];
	const at: int32 = described(store, data, stored(store, data).first, weights);
	const b: VertexBindings = boundTo(store, 0);
	const row = vec4f(1.0, 0.0, 0.0, 5.0);
	const rows: Vec4f[] = [row, vec4f(0.0, 1.0, 0.0, 0.0), vec4f(0.0, 0.0, 1.0, 0.0)];
	const colour = vec4f(0.25, 0.5, 0.75, 1.0);
	const lit: LitAttributes = {
		position: vec3f(1.0, 2.0, 3.0), normal: vec3f(0.0, 0.0, 1.0), color: colour, vertexIndex: 2 as uint32,
		instanceRow0: rows[0], instanceRow1: rows[1], instanceRow2: rows[2],
		instanceColor: vec4f(at as float32, 0.0, 0.0, 0.0),
	};
	const textured: TexturedAttributes = { ...lit, uv: vec2f(0.5, 0.5) };
	const moved = morphVertex(b, at as float32, 2 as uint32,
		{ position: lit.position, normal: lit.normal, tangent: vec3f(0.0) });
	const placed = moved.position + vec3f(5.0, 0.0, 0.0);
	assert length(moved.position - lit.position) > 0.01;
	const still: LitKey = { pbr: false };
	const key: LitKey = { morphed: true };
	const stages = (k: LitKey): Vec3f[] => [
		litVs(lit, b, k).worldPosition, litTexturedVs(textured, b, k).worldPosition,
		unlitTexturedVs(textured, b, k).worldPosition, pixelArtLitVs(lit, b, k).worldPosition,
		pixelArtLitTexturedVs(textured, b, k).worldPosition, pixelArtUnlitTexturedVs(textured, b, k).worldPosition,
	];
	for (const position of stages(key)) { assert length(position - placed) < 1e-4; }
	for (const position of stages(still)) {
		assert length(position - (lit.position + vec3f(5.0, 0.0, 0.0))) < 1e-4;
	}
	const colours: Vec4f[] = [
		litVs(lit, b, key).baseColor, litTexturedVs(textured, b, key).baseColor,
		unlitTexturedVs(textured, b, key).baseColor, pixelArtLitVs(lit, b, key).baseColor,
		pixelArtLitTexturedVs(textured, b, key).baseColor, pixelArtUnlitTexturedVs(textured, b, key).baseColor,
	];
	for (const shown of colours) { assert shown.x == colour.x && shown.y == colour.y && shown.w == 1.0; }
}
