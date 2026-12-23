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
import { GltfAccessorShape } from "../gltfAccessor";
import { MorphData, MorphGeometryError, MorphPrimitiveInput, MorphTarget } from "../morphGeometry";
import { GltfDiagnostic, GltfPlace, failure, gltfFailure } from "./diagnostic";
import { GltfData } from "./data";
import { PrimitiveRun } from "./primitives";
import { AccessorTable, accessorSource, geometryAttribute } from "./accessors";
import { PrimitiveMesh } from "./triangles";

// What the primitives of one mesh give for the morph its nodes weigh, when any of them has targets.
export struct MorphRead {
	wanted: boolean;
	targetCount: int32;
	primitives: Vec<MorphPrimitiveInput>;
}

export function hasMorphTargets(primitives: JsonValue): boolean {
	for (let p = 0; p < countOf(primitives); p++) {
		if (!isNull(fieldOf(primitives.at(p), "targets"))) { return true; }
	}
	return false;
}

// `physical`: its material is drawn by the physical program, which needs no tangents.
export function addMorphPrimitive(
	ref morph: MorphRead, primitive: JsonValue, drawn: PrimitiveMesh, physical: boolean,
	table: AccessorTable, place: GltfPlace,
): Result<void, GltfDiagnostic> {
	let cause: string = "";
	let targets = loadMorphTargets(primitive, drawn, physical, table, cause);
	if (!targets.ok) { return Result.err(place.failure(targets.error, ".targets", cause)); }
	const count: int32 = targets.value.length as int32;
	if (count == 0) {
		return Result.err(place.failure(GltfError.CountMismatch, ".targets",
			"primitive has no morph targets while its siblings have them"));
	}
	if (morph.targetCount > 0 && count != morph.targetCount) {
		return Result.err(place.failure(GltfError.CountMismatch, ".targets",
			`primitive has ${count} morph targets, its siblings ${morph.targetCount}`));
	}
	morph.targetCount = count;
	morph.primitives.push({
		base: drawn.mesh, sourceVertexCount: drawn.sourceCount,
		sourceVertices: [...drawn.vertexSources], targets: move targets.value,
	});
	return Result.ok(null);
}

// The index of the morph that mesh `index`, drawn from `first` on, gives its nodes; -1 for none.
export function addMorph(
	ref data: GltfData, mesh: JsonValue, index: int32, first: int32, morph: MorphRead,
	place: GltfPlace,
): Result<int32, GltfDiagnostic> {
	const weights = weightsField(mesh);
	if (!weights.ok) { return Result.err(place.failure(weights.error, ".weights")); }
	const given: int32 = weights.value.length as int32;
	if (!morph.wanted) {
		if (given == 0) { return Result.ok(-1); }
		return Result.err(place.failure(GltfError.CountMismatch, ".weights",
			"mesh weights need morph targets"));
	}
	if (given > 0 && given != morph.targetCount) {
		return Result.err(place.failure(GltfError.CountMismatch, ".weights",
			`mesh weights hold ${given} values for ${morph.targetCount} morph targets`));
	}
	let defaults: Vec<float32> = [];
	for (let target = 0; target < morph.targetCount; target++) {
		defaults.push(given > 0 ? weights.value[target] : 0.0);
	}
	const created = MorphData.create(morph.primitives, morph.targetCount);
	if (!created.ok) {
		return Result.err(place.failure(match (created.error) {
			MorphGeometryError.Shape | MorphGeometryError.SourceVertex => GltfError.CountMismatch,
			MorphGeometryError.NonFinite => GltfError.OutOfRange,
			_ => GltfError.Unsupported,
		}, "", "morph data: " + created.error.toString()));
	}
	data.morphs.push({
		meshIndex: index, firstPrimitive: first, targetCount: morph.targetCount,
		data: created.value, meshWeights: move defaults,
	});
	return Result.ok((data.morphs.length as int32) - 1);
}

function loadMorphTargets(
	primitive: JsonValue, drawn: PrimitiveMesh, physical: boolean, table: AccessorTable,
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
	if (drawn.mesh.hasTangents && !physical && !hasField(attributes, "TANGENT")) {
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
			const source = try table.accessorSource(try checkedIntField(target, key, -1));
			const decoded =
				try table.geometryAttribute(source, GltfAccessorShape.Vec3, drawn.sourceCount);
			let values: Vec<float32> = [];
			for (const value of decoded.values) { values.push(value as float32); }
			if (key == "POSITION") { morph.positions = move values; }
			else if (key == "NORMAL") { morph.normals = move values; }
			else if (drawn.mesh.hasTangents) { morph.tangents = move values; }
		}
		if (morph.positions.length == 0 && morph.normals.length == 0 &&
			morph.tangents.length == 0) {
			for (let at = 0; at < drawn.sourceCount * 3; at++) { morph.positions.push(0.0); }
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
