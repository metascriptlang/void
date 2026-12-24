import { MeshData, MAX_MESH_VERTICES, copy, recomputeBounds } from "./meshData";
import { Bounds3D, addPoint } from "./bounds";
import { vec3 } from "../math/math3d";

export enum MorphGeometryError {
	Shape,
	Semantic,
	SourceVertex,
	NonFinite,
	Revision,
	Unpublished,
}

export struct MorphTarget {
	positions: Vec<float32>;
	normals: Vec<float32>;
	tangents: Vec<float32>;
}

export struct MorphPrimitiveInput {
	base: MeshData;
	sourceVertexCount: int32;
	sourceVertices: Vec<int32>;
	targets: Vec<MorphTarget>;
}

export struct MorphPrimitiveData {
	base: MeshData;
	targetVertexXyz: Vec<float32>;
}

export interface MorphData {
	readonly targetCount: int32;
	readonly primitives: Vec<MorphPrimitiveData>;
}

// `meshes` holds the primitives as the weights of `meshRevision` deform them, empty until deform or
// publishMorphGeometry first makes them.
export struct MorphGeometry {
	readonly data: Readonly<MorphData>;
	weights: Vec<float32>;
	pendingWeights: Vec<float32>;
	meshes: Vec<MeshData>;
	pending: Vec<MeshData>;
	ready: boolean;
	revision: uint64;
	meshRevision: uint64;
}

function allFinite(values: Readonly<Span<float32>>): boolean {
	for (const value of values) {
		if (!Number.isFinite(value)) { return false; }
	}
	return true;
}

function meshShape(this source: Readonly<MeshData>): boolean {
	if (source.hasTangents && !source.hasUvs) { return false; }
	const stride: int32 = source.stride();
	if (source.vertices.length < stride ||
		(source.vertices.length as int64) > (MAX_MESH_VERTICES as int64) * stride ||
		source.vertices.length % stride != 0 || !source.validIndexStorage()) {
		return false;
	}
	const count: int32 = source.vertexCount();
	const corners: int32 = source.indexCount();
	if (corners == 0) { return count % 3 == 0; }
	if (corners % 3 != 0) { return false; }
	for (let corner = 0; corner < corners; corner++) {
		if (source.indexAt(corner) >= (count as uint32)) { return false; }
	}
	return true;
}

export function copiedMesh(source: Readonly<MeshData>): MeshData {
	let mesh = source.copy();
	recomputeBounds(mesh);
	return move mesh;
}

function validateTarget(
	target: Readonly<MorphTarget>,
	sourceVertexCount: int32,
	hasTangents: boolean,
): Result<void, MorphGeometryError> {
	const width: int32 = sourceVertexCount * 3;
	if ((target.positions.length != 0 && target.positions.length != width) ||
		(target.normals.length != 0 && target.normals.length != width) ||
		(target.tangents.length != 0 && target.tangents.length != width) ||
		(target.positions.length == 0 && target.normals.length == 0 &&
			target.tangents.length == 0)) {
		return Result.err(MorphGeometryError.Shape);
	}
	if (!hasTangents && target.tangents.length != 0) {
		return Result.err(MorphGeometryError.Semantic);
	}
	if (!allFinite(target.positions) || !allFinite(target.normals) || !allFinite(target.tangents)) {
		return Result.err(MorphGeometryError.NonFinite);
	}
	return Result.ok(null);
}

export function create(
	this typeof MorphData,
	inputs: Readonly<Span<MorphPrimitiveInput>>,
	targetCount: int32,
): Result<MorphData, MorphGeometryError> {
	if (targetCount < 1 || inputs.length < 1 || inputs.length > 0x7fffffff) {
		return Result.err(MorphGeometryError.Shape);
	}
	let primitives: Vec<MorphPrimitiveData> = [];
	for (let primitive = 0; primitive < inputs.length; primitive++) {
		if (!inputs[primitive].base.meshShape() || inputs[primitive].sourceVertexCount < 1 ||
			inputs[primitive].sourceVertexCount > 0x7fffffff / 3) {
			return Result.err(MorphGeometryError.Shape);
		}
		const count: int32 = inputs[primitive].base.vertexCount();
		if ((targetCount as int64) * (count as int64) * 9 > 0x7fffffff ||
			inputs[primitive].sourceVertices.length != count ||
			(inputs[primitive].targets.length != 0 &&
				inputs[primitive].targets.length != targetCount)) {
			return Result.err(MorphGeometryError.Shape);
		}
		for (const source of inputs[primitive].sourceVertices) {
			if (source < 0 || source >= inputs[primitive].sourceVertexCount) {
				return Result.err(MorphGeometryError.SourceVertex);
			}
		}
		if (!allFinite(inputs[primitive].base.vertices)) {
			return Result.err(MorphGeometryError.NonFinite);
		}
		for (let target = 0; target < inputs[primitive].targets.length; target++) {
			const validated = try validateTarget(
				inputs[primitive].targets[target],
				inputs[primitive].sourceVertexCount,
				inputs[primitive].base.hasTangents,
			);
		}
		let offsets: Vec<float32> = [];
		for (let target = 0; target < targetCount; target++) {
			for (let vertex = 0; vertex < count; vertex++) {
				const at: int32 = inputs[primitive].sourceVertices[vertex] * 3;
				for (let semantic = 0; semantic < 3; semantic++) {
					for (let axis = 0; axis < 3; axis++) {
						let delta: float32 = 0;
						if (inputs[primitive].targets.length != 0) {
							const values: Readonly<Span<float32>> = match (semantic) {
								0 => inputs[primitive].targets[target].positions,
								1 => inputs[primitive].targets[target].normals,
								_ => inputs[primitive].targets[target].tangents,
							};
							if (values.length != 0) { delta = values[at + axis]; }
						}
						offsets.push(delta);
					}
				}
			}
		}
		primitives.push({
			base: copiedMesh(inputs[primitive].base), targetVertexXyz: move offsets,
		});
	}
	return Result.ok({ targetCount: targetCount, primitives: move primitives });
}

// The same offsets over other bases: one per primitive, the vertices of the primitive's base in
// the same order, so a skinned layout of the mesh deforms by the weights the plain one does.
export function rebased(
	this data: Readonly<MorphData>,
	bases: Readonly<Span<MeshData>>,
): Result<MorphData, MorphGeometryError> {
	if (bases.length != data.primitives.length) { return Result.err(MorphGeometryError.Shape); }
	let primitives: Vec<MorphPrimitiveData> = [];
	for (let primitive = 0; primitive < data.primitives.length; primitive++) {
		const from: Readonly<MeshData> = data.primitives[primitive].base;
		if (!bases[primitive].meshShape() || bases[primitive].vertexCount() != from.vertexCount() ||
			bases[primitive].hasUvs != from.hasUvs ||
			bases[primitive].hasTangents != from.hasTangents ||
			bases[primitive].hasUvB != from.hasUvB) {
			return Result.err(MorphGeometryError.Shape);
		}
		const fields: int32 = from.stride();
		const stride: int32 = bases[primitive].stride();
		for (let vertex = 0; vertex < from.vertexCount(); vertex++) {
			for (let field = 0; field < fields; field++) {
				if (bases[primitive].vertices[vertex * stride + field] !=
					from.vertices[vertex * fields + field]) {
					return Result.err(MorphGeometryError.Shape);
				}
			}
		}
		let offsets: Vec<float32> = [];
		for (const value of data.primitives[primitive].targetVertexXyz) { offsets.push(value); }
		primitives.push({ base: copiedMesh(bases[primitive]), targetVertexXyz: move offsets });
	}
	return Result.ok({ targetCount: data.targetCount, primitives: move primitives });
}

export function bind(
	this typeof MorphGeometry,
	data: Readonly<MorphData>,
): Result<MorphGeometry, MorphGeometryError> {
	if (data.targetCount < 1 || data.primitives.length < 1 || data.primitives.length > 0x7fffffff) {
		return Result.err(MorphGeometryError.Shape);
	}
	let geometry: MorphGeometry = {
		data: data, weights: [], pendingWeights: [], meshes: [], pending: [],
		ready: false, revision: 0, meshRevision: 0,
	};
	for (let primitive = 0; primitive < data.primitives.length; primitive++) {
		if (!data.primitives[primitive].base.meshShape()) {
			return Result.err(MorphGeometryError.Shape);
		}
		const width: int64 = (data.targetCount as int64) *
			(data.primitives[primitive].base.vertexCount() as int64) * 9;
		if (width > 0x7fffffff || data.primitives[primitive].targetVertexXyz.length != width) {
			return Result.err(MorphGeometryError.Shape);
		}
		if (!allFinite(data.primitives[primitive].base.vertices)) {
			return Result.err(MorphGeometryError.NonFinite);
		}
		for (let at = 0; at < data.primitives[primitive].targetVertexXyz.length; at++) {
			const value: float32 = data.primitives[primitive].targetVertexXyz[at];
			if (!Number.isFinite(value)) { return Result.err(MorphGeometryError.NonFinite); }
			if (!data.primitives[primitive].base.hasTangents && at % 9 >= 6 && value != 0) {
				return Result.err(MorphGeometryError.Semantic);
			}
		}
	}
	for (let target = 0; target < data.targetCount; target++) {
		geometry.weights.push(0);
		geometry.pendingWeights.push(0);
	}
	return Result.ok(move geometry);
}

function stagePrimitive(
	primitive: Readonly<MorphPrimitiveData>,
	weights: Readonly<Span<float32>>,
	ref pending: MeshData,
): Result<void, MorphGeometryError> {
	const count: int32 = primitive.base.vertexCount();
	const stride: int32 = primitive.base.stride();
	if (pending.vertices.length != primitive.base.vertices.length ||
		pending.indexCount() != primitive.base.indexCount() ||
		(pending.wideIndices === null) != (primitive.base.wideIndices === null) ||
		pending.hasUvs != primitive.base.hasUvs ||
		pending.hasTangents != primitive.base.hasTangents ||
		pending.hasUvB != primitive.base.hasUvB ||
		pending.hasSkin != primitive.base.hasSkin) {
		return Result.err(MorphGeometryError.Shape);
	}
	let bounds = Bounds3D.empty();
	for (let vertex = 0; vertex < count; vertex++) {
		const at: int32 = vertex * stride;
		for (let field = 0; field < stride; field++) {
			pending.vertices[at + field] = primitive.base.vertices[at + field];
		}
		const semanticCount: int32 = primitive.base.hasTangents ? 3 : 2;
		for (let semantic = 0; semantic < semanticCount; semantic++) {
			const field: int32 = semantic == 2 ? 12 : semantic * 3;
			for (let axis = 0; axis < 3; axis++) {
				let value: float64 = primitive.base.vertices[at + field + axis] as float64;
				for (let target = 0; target < weights.length; target++) {
					const offset: int32 = (target * count + vertex) * 9 + semantic * 3 + axis;
					value += (primitive.targetVertexXyz[offset] as float64) *
						(weights[target] as float64);
				}
				const narrowed: float32 = value as float32;
				if (!Number.isFinite(narrowed)) { return Result.err(MorphGeometryError.NonFinite); }
				pending.vertices[at + field + axis] = narrowed;
			}
		}
		const point = vec3(
			pending.vertices[at], pending.vertices[at + 1], pending.vertices[at + 2],
		);
		if (vertex == 0) { bounds = { min: point, max: point }; }
		else { addPoint(bounds, point); }
	}
	for (let index = 0; index < primitive.base.indices.length; index++) {
		pending.indices[index] = primitive.base.indices[index];
	}
	if (primitive.base.wideIndices !== null && pending.wideIndices !== null) {
		for (let index = 0; index < primitive.base.wideIndices.length; index++) {
			pending.wideIndices[index] = primitive.base.wideIndices[index];
		}
	}
	pending.bounds = bounds;
	return Result.ok(null);
}

function makeMeshes(ref geometry: MorphGeometry): void {
	if (geometry.meshes.length != 0) { return; }
	for (let primitive = 0; primitive < geometry.data.primitives.length; primitive++) {
		geometry.meshes.push(copiedMesh(geometry.data.primitives[primitive].base));
		geometry.pending.push(copiedMesh(geometry.data.primitives[primitive].base));
	}
}

function stageWeights(
	ref geometry: MorphGeometry, weights: Readonly<Span<float32>>,
): Result<void, MorphGeometryError> {
	geometry.ready = false;
	if (geometry.revision == 0xffffffffffffffff as uint64) {
		return Result.err(MorphGeometryError.Revision);
	}
	if (weights.length != geometry.data.targetCount || geometry.weights.length != weights.length ||
		geometry.pendingWeights.length != weights.length) {
		return Result.err(MorphGeometryError.Shape);
	}
	for (const weight of weights) {
		if (!Number.isFinite(weight)) { return Result.err(MorphGeometryError.NonFinite); }
	}
	for (let target = 0; target < weights.length; target++) {
		geometry.pendingWeights[target] = weights[target];
	}
	return Result.ok(null);
}

function takeStagedWeights(ref geometry: MorphGeometry): void {
	const previousWeights = move geometry.weights;
	geometry.weights = move geometry.pendingWeights;
	geometry.pendingWeights = move previousWeights;
	geometry.revision++;
	geometry.ready = true;
}

function stagePrimitives(
	ref geometry: MorphGeometry, weights: Readonly<Span<float32>>,
): Result<void, MorphGeometryError> {
	makeMeshes(geometry);
	if (geometry.pending.length != geometry.data.primitives.length ||
		geometry.meshes.length != geometry.pending.length) {
		return Result.err(MorphGeometryError.Shape);
	}
	for (let primitive = 0; primitive < geometry.data.primitives.length; primitive++) {
		const staged = try stagePrimitive(
			geometry.data.primitives[primitive], weights, geometry.pending[primitive]);
	}
	return Result.ok(null);
}

function takeStagedMeshes(ref geometry: MorphGeometry): void {
	const previousMeshes = move geometry.meshes;
	geometry.meshes = move geometry.pending;
	geometry.pending = move previousMeshes;
	geometry.meshRevision = geometry.revision;
}

// A new revision of the weights alone; `meshes` follow at the next deform.
export function setWeights(
	ref geometry: MorphGeometry, weights: Readonly<Span<float32>>,
): Result<int32, MorphGeometryError> {
	const staged = try stageWeights(geometry, weights);
	takeStagedWeights(geometry);
	return Result.ok(geometry.data.primitives.length as int32);
}

// Brings `meshes` up to the weights set, and answers how many were deformed.
export function deform(ref geometry: MorphGeometry): Result<int32, MorphGeometryError> {
	if (!geometry.ready) { return Result.err(MorphGeometryError.Unpublished); }
	if (geometry.meshRevision == geometry.revision) { return Result.ok(0); }
	const staged = stagePrimitives(geometry, geometry.weights);
	if (!staged.ok) {
		geometry.ready = false;
		return Result.err(staged.error);
	}
	takeStagedMeshes(geometry);
	return Result.ok(geometry.meshes.length as int32);
}

// setWeights and deform as one: weights that cannot be deformed by leave the last ones in place.
export function publishMorphGeometry(
	ref geometry: MorphGeometry,
	weights: Readonly<Span<float32>>,
): Result<int32, MorphGeometryError> {
	const weighed = try stageWeights(geometry, weights);
	const staged = try stagePrimitives(geometry, geometry.pendingWeights);
	takeStagedWeights(geometry);
	takeStagedMeshes(geometry);
	return Result.ok(geometry.meshes.length as int32);
}
