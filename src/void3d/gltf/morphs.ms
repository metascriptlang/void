import { at } from "std/serialize/json/accessors";
import { JsonKind, JsonValue } from "std/serialize/json/types";
import {
	GltfError,
	checkedIntField,
	countOf,
	fieldOf,
	hasField,
	isNull,
	numberAt,
} from "../gltfJson";
import { GltfAccessorBuffer, GltfAccessorView, GltfAccessorShape } from "../gltfAccessor";
import { MorphTarget } from "../morphGeometry";
import { MeshData } from "../meshData";
import { GltfDiagnostic, gltfFailure } from "./diagnostic";
import { GltfData } from "./data";
import { PrimitiveRun } from "./primitives";
import { accessorSource, geometryAttribute } from "./accessors";

export function loadMorphTargets(
	primitive: JsonValue,
	base: Readonly<MeshData>,
	original: int32,
	accessors: JsonValue,
	views: JsonValue,
	ref accessorBuffers: Vec<GltfAccessorBuffer>,
	ref accessorViews: Vec<GltfAccessorView>,
	generatesTangents: boolean,
	ref cause: string,
): Result<Vec<MorphTarget>, GltfError> {
	let result: Vec<MorphTarget> = [];
	const targets: JsonValue = fieldOf(primitive, "targets");
	if (isNull(targets)) { return Result.ok(move result); }
	if (targets.kind != JsonKind.Array || countOf(targets) < 1) {
		cause = "targets must be a nonempty array";
		return Result.err(GltfError.Unsupported);
	}
	const attributes: JsonValue = fieldOf(primitive, "attributes");
	if (generatesTangents && !hasField(attributes, "TANGENT")) {
		cause = "morph targets on a primitive whose tangents are generated need tangents " +
			"recomputed from each morphed position; supply a TANGENT attribute";
		return Result.err(GltfError.Unsupported);
	}
	for (let index = 0; index < countOf(targets); index++) {
		const target: JsonValue = targets.at(index);
		if (target === null || target.kind != JsonKind.Object || target.keys.length < 1) {
			cause = `morph target ${index} must be a nonempty object of accessors`;
			return Result.err(GltfError.Unsupported);
		}
		let morph: MorphTarget = { positions: [], normals: [], tangents: [] };
		for (const key of target.keys) {
			if (key != "POSITION" && key != "NORMAL" && key != "TANGENT") {
				cause = `morph target ${index} carries ${key}; only POSITION, NORMAL and TANGENT ` +
					"displacements are supported";
				return Result.err(GltfError.Unsupported);
			}
			if (!hasField(attributes, key)) {
				cause =
					`morph target ${index} displaces ${key}, which the primitive does not carry`;
				return Result.err(GltfError.BadReference);
			}
			const source = try accessorSource(accessors, try checkedIntField(target, key, -1));
			const decoded = try source.geometryAttribute(GltfAccessorShape.Vec3, original,
				views, accessorBuffers, accessorViews);
			let values: Vec<float32> = [];
			for (const value of decoded.values) { values.push(value as float32); }
			if (key == "POSITION") { morph.positions = move values; }
			else if (key == "NORMAL") { morph.normals = move values; }
			else if (base.hasTangents) { morph.tangents = move values; }
		}
		if (morph.positions.length == 0 && morph.normals.length == 0 &&
			morph.tangents.length == 0) {
			for (let at = 0; at < original * 3; at++) { morph.positions.push(0.0); }
		}
		result.push(move morph);
	}
	return Result.ok(move result);
}

export function resolveMorphNodes(
	ref data: GltfData, runs: Readonly<Span<PrimitiveRun>>, source: string,
): Result<void, GltfDiagnostic> {
	for (let i = 0; i < data.nodes.length; i++) {
		const mesh: int32 = data.nodes[i].mesh;
		const morph: int32 = mesh >= 0 && mesh < (runs.length as int32) ? runs[mesh].morph : -1;
		const location: string = `$.nodes[${i}].weights`;
		if (morph < 0) {
			if (data.nodes[i].weights.length > 0) {
				return Result.err(gltfFailure(GltfError.BadNode, source, location,
					data.nodes[i].name, "node weights need a mesh with morph targets"));
			}
			continue;
		}
		const count: int32 = data.morphs[morph].targetCount;
		if (data.nodes[i].weights.length == 0) {
			for (const weight of data.morphs[morph].meshWeights) {
				data.nodes[i].weights.push(weight);
			}
		} else if (data.nodes[i].weights.length != count) {
			return Result.err(gltfFailure(GltfError.CountMismatch, source, location,
				data.nodes[i].name, `node weights hold ${data.nodes[i].weights.length} values ` +
				`for ${count} morph targets`));
		}
		data.nodes[i].morph = morph as (int32 | null);
	}
	return Result.ok(null);
}

export function weightsField(owner: JsonValue): Result<Vec<float32>, GltfError> {
	let weights: Vec<float32> = [];
	const field: JsonValue = fieldOf(owner, "weights");
	if (isNull(field)) { return Result.ok(move weights); }
	if (field.kind != JsonKind.Array || countOf(field) < 1) {
		return Result.err(GltfError.Unsupported);
	}
	for (let i = 0; i < countOf(field); i++) { weights.push(try numberAt(field, i)); }
	return Result.ok(move weights);
}
