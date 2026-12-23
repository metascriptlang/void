import { Vec3, vec3 } from "../math/math3d";
import { Bounds3D } from "../void3d/bounds";
import { MeshData, addVertex, addTriangle } from "../void3d/meshData";
import {
	MorphData, MorphGeometry, MorphPrimitiveInput, MorphTarget, publishMorphGeometry,
} from "../void3d/morphGeometry";
import { morphedCover, offsetBoxes } from "../void3d/morphCover";

const VERTICES: int32 = 30;
const SLACK: float32 = 1e-4;

function wave(seed: int32): float32 { return Math.sin((seed as float64) * 1.7) as float32; }

function dataOf(sink targets: Vec<MorphTarget>): MorphData {
	let base = MeshData.empty();
	for (let i = 0; i < VERTICES; i++) {
		const at: Vec3 = vec3(wave(i) * 2.0, wave(i + 40), wave(i + 80));
		const added = addVertex(
			base, at, vec3(0.0, 0.0, 1.0), { red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0 });
		if (!added.ok) { unreachable; }
	}
	for (let i = 0; i < VERTICES; i += 3) {
		if (!addTriangle(base, i, i + 1, i + 2).ok) { unreachable; }
	}
	const count: int32 = targets.length as int32;
	let input: MorphPrimitiveInput = {
		base: move base, sourceVertexCount: VERTICES, sourceVertices: [], targets: move targets,
	};
	for (let i = 0; i < VERTICES; i++) { input.sourceVertices.push(i); }
	const made = MorphData.create([input], count);
	if (!made.ok) { unreachable; }
	return made.value;
}

function drawnBounds(data: MorphData, weights: Vec<float32>): Bounds3D {
	const bound = MorphGeometry.bind(data);
	if (!bound.ok) { unreachable; }
	let geometry: MorphGeometry = bound.value;
	if (!publishMorphGeometry(geometry, weights).ok) { unreachable; }
	return geometry.meshes[0].bounds;
}

function coverOf(data: MorphData, weights: Vec<float32>): Bounds3D {
	return morphedCover(
		drawnBounds(data, [0.0, 0.0, 0.0]), offsetBoxes(data.primitives[0], data.targetCount), weights);
}

function holds(outer: Bounds3D, inner: Bounds3D, slack: float32): boolean {
	return outer.min.x <= inner.min.x + slack && outer.min.y <= inner.min.y + slack &&
		outer.min.z <= inner.min.z + slack && outer.max.x >= inner.max.x - slack &&
		outer.max.y >= inner.max.y - slack && outer.max.z >= inner.max.z - slack;
}

test "the cover holds every vertex the weights move, negative and past one alike" {
	let targets: Vec<MorphTarget> = [];
	for (let target = 0; target < 3; target++) {
		let positions: Vec<float32> = [];
		for (let i = 0; i < VERTICES * 3; i++) { positions.push(wave(300 * target + i) * 3.0); }
		targets.push({ positions: move positions, normals: [], tangents: [] });
	}
	const data: MorphData = dataOf(targets);
	const base: Bounds3D = drawnBounds(data, [0.0, 0.0, 0.0]);
	let escaped: int32 = 0;
	for (let round = 0; round < 40; round++) {
		const weights: Vec<float32> =
			[wave(round) * 2.0, wave(round + 60) * 2.0, wave(round + 90) * 2.0];
		const drawn: Bounds3D = drawnBounds(data, weights);
		assert holds(coverOf(data, weights), drawn, SLACK);
		if (!holds(base, drawn, SLACK)) { escaped += 1; }
	}
	assert escaped > 30;
}

test "the cover of a target that moves every vertex alike is the drawn box itself" {
	let positions: Vec<float32> = [];
	for (let i = 0; i < VERTICES; i++) {
		positions.push(4.0);
		positions.push(-2.0);
		positions.push(1.0);
	}
	const still: MorphTarget = {
		positions: [], normals: new Array(VERTICES * 3), tangents: [],
	};
	const data: MorphData =
		dataOf([{ positions: move positions, normals: [], tangents: [] }, still, still]);
	for (const weight of [1.0, -1.5]) {
		const weights: Vec<float32> = [weight as float32, 0.7, -0.7];
		const drawn: Bounds3D = drawnBounds(data, weights);
		assert holds(coverOf(data, weights), drawn, SLACK) && holds(drawn, coverOf(data, weights), SLACK);
	}
}
