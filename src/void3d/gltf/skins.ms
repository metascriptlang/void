import { at } from "std/serialize/json/accessors";
import { JsonKind, JsonValue } from "std/serialize/json/types";
import { Mat4, identity } from "../../math/math3d";
import {
	GltfError,
	arrayOf,
	checkedIntField,
	countOf,
	fieldOf,
	hasField,
	intValue,
	optionalIntField,
} from "../gltfJson";
import {
	GltfAccessorShape,
	GltfAccessorRole,
	GltfAccessorValues,
	decode,
} from "../gltfAccessor";
import { SkinInfluences, fromAccessor as readSkinInfluences } from "../skinInfluences";
import { SkinPartition, fromTriangles } from "../skinPartition";
import {
	MeshData,
	addTriangle,
	addSkinAttributes,
	vertexCount,
	indexAt,
	indexCount,
} from "../meshData";
import { GltfDiagnostic, GltfPlace, failure, sourceName } from "./diagnostic";
import { AccessorTable, COMPONENT_FLOAT, accessorSource } from "./accessors";
import { GltfSkin, GltfSkinMesh } from "./data";
import { PrimitiveMesh } from "./triangles";

export function loadSkins(
	root: JsonValue, nodeCount: int32, table: AccessorTable, source: string,
): Result<Vec<GltfSkin>, GltfDiagnostic> {
	const skins = arrayOf(root, "skins");
	let result: Vec<GltfSkin> = [];
	for (let i = 0; i < countOf(skins); i++) {
		const place: GltfPlace = {
			source: source, location: `$.skins[${i}]`, name: sourceName(skins.at(i)),
		};
		let skin: GltfSkin = try loadSkeleton(skins.at(i), nodeCount, place);
		if (hasField(skins.at(i), "inverseBindMatrices")) {
			skin.inverseBindMatrices =
				try loadInverseBinds(skins.at(i), skin.joints.length as int32, table, place);
		} else {
			for (const _joint of skin.joints) { skin.inverseBindMatrices.push(identity()); }
		}
		result.push(move skin);
	}
	return Result.ok(move result);
}

function loadSkeleton(
	value: JsonValue, nodeCount: int32, place: GltfPlace,
): Result<GltfSkin, GltfDiagnostic> {
	const joints = arrayOf(value, "joints");
	if (countOf(joints) < 1) {
		return Result.err(place.failure(GltfError.Unsupported, ".joints",
			"skin requires a nonempty joints array"));
	}
	const read = optionalIntField(value, "skeleton");
	if (!read.ok) {
		return Result.err(place.failure(read.error, ".skeleton", "skeleton must be a node index"));
	}
	const skeleton = read.value;
	if (skeleton !== null && (skeleton < 0 || skeleton >= nodeCount)) {
		return Result.err(place.failure(GltfError.BadNode, ".skeleton",
			"skeleton references a missing node"));
	}
	let skin: GltfSkin = { joints: [], inverseBindMatrices: [], skeleton: skeleton };
	let seen: Vec<boolean> = new Array(nodeCount);
	for (let slot = 0; slot < countOf(joints); slot++) {
		const node: int32 = intValue(joints.at(slot));
		if (node < 0 || node >= nodeCount || seen[node]) {
			return Result.err(place.failure(GltfError.BadNode, `.joints[${slot}]`,
				"joint node is missing or duplicated"));
		}
		seen[node] = true;
		skin.joints.push(node);
	}
	return Result.ok(move skin);
}

function loadInverseBinds(
	value: JsonValue, jointCount: int32, table: AccessorTable, place: GltfPlace,
): Result<Mat4[], GltfDiagnostic> {
	const field: string = ".inverseBindMatrices";
	const index = checkedIntField(value, "inverseBindMatrices", -1);
	if (!index.ok) { return Result.err(place.failure(index.error, field)); }
	const found = table.accessorSource(index.value, GltfAccessorRole.Other);
	if (!found.ok) {
		return Result.err(place.failure(found.error, field,
			"inverse bind matrices reference an invalid accessor"));
	}
	const source = found.value;
	if (source.shape != GltfAccessorShape.Mat4 || source.componentType != COMPONENT_FLOAT ||
		source.normalized || source.count < jointCount) {
		return Result.err(place.failure(GltfError.Unsupported, field,
			"inverse bind accessor must be float MAT4 with at least one row per joint"));
	}
	const decoded = GltfAccessorValues.decode(source, table.buffers, table.accessorViews);
	if (!decoded.ok) {
		return Result.err(place.failure(GltfError.Unsupported, field,
			"inverse bind accessor: " + decoded.error.toString()));
	}
	const matrices: Mat4[] = [];
	for (let i = 0; i < source.count; i++) {
		const matrix: Mat4 = matrixAt(decoded.value.values, i * 16);
		if (matrix.m14 != 0.0 || matrix.m24 != 0.0 || matrix.m34 != 0.0 || matrix.m44 != 1.0) {
			return Result.err(place.failure(GltfError.Unsupported, field,
				`inverse bind matrix ${i} must have affine row [0,0,0,1]`));
		}
		if (i < jointCount) { matrices.push(matrix); }
	}
	return Result.ok(matrices);
}

function matrixAt(values: Readonly<Span<float64>>, at: int32): Mat4 {
	return {
		m11: values[at] as float32, m12: values[at + 1] as float32,
		m13: values[at + 2] as float32, m14: values[at + 3] as float32,
		m21: values[at + 4] as float32, m22: values[at + 5] as float32,
		m23: values[at + 6] as float32, m24: values[at + 7] as float32,
		m31: values[at + 8] as float32, m32: values[at + 9] as float32,
		m33: values[at + 10] as float32, m34: values[at + 11] as float32,
		m41: values[at + 12] as float32, m42: values[at + 13] as float32,
		m43: values[at + 14] as float32, m44: values[at + 15] as float32,
	};
}

export function loadSkinMesh(
	primitive: JsonValue, drawn: PrimitiveMesh, table: AccessorTable, ref cause: string,
): Result<GltfSkinMesh | null, GltfError> {
	const attributes = fieldOf(primitive, "attributes");
	if (attributes === null || attributes.kind != JsonKind.Object) {
		return Result.err(GltfError.Unsupported);
	}
	const hasJoints: boolean = hasField(attributes, "JOINTS_0");
	const hasWeights: boolean = hasField(attributes, "WEIGHTS_0");
	if (!hasJoints && !hasWeights) { return Result.ok(null); }
	if (!hasJoints || !hasWeights) {
		cause = hasJoints
			? "a skinned primitive has JOINTS_0 and no WEIGHTS_0"
			: "a skinned primitive has WEIGHTS_0 and no JOINTS_0";
		return Result.err(GltfError.Unsupported);
	}
	for (const name of attributes.keys) {
		if ((name.startsWith("JOINTS_") && name != "JOINTS_0") ||
			(name.startsWith("WEIGHTS_") && name != "WEIGHTS_0")) {
			cause = `${name} is a second set of joints; export four joints a vertex at most`;
			return Result.err(GltfError.Unsupported);
		}
	}
	const influences: SkinInfluences = try loadInfluences(attributes, drawn, table, cause);
	const topology: MeshData = try indexed(drawn.mesh);
	const partition: SkinPartition = try partitionOf(topology, influences, cause);
	let mesh: MeshData = try inPartOrder(topology, partition);
	if (!addSkinAttributes(mesh, partition.remappedJoints, influences.weights).ok) {
		return Result.err(GltfError.Unsupported);
	}
	const skin: GltfSkinMesh = {
		vertexSources: [...drawn.vertexSources],
		mesh: mesh, influences: influences, partition: partition,
	};
	return Result.ok(skin as (GltfSkinMesh | null));
}

// The joints and weights of each drawn vertex, from those of the file's vertex behind it.
function loadInfluences(
	attributes: JsonValue, drawn: PrimitiveMesh, table: AccessorTable, ref cause: string,
): Result<SkinInfluences, GltfError> {
	const joints = try table.accessorSource(try checkedIntField(attributes, "JOINTS_0", -1));
	const weights = try table.accessorSource(try checkedIntField(attributes, "WEIGHTS_0", -1));
	if (joints.count != drawn.sourceCount || weights.count != drawn.sourceCount) {
		return Result.err(GltfError.CountMismatch);
	}
	const read = SkinInfluences.readSkinInfluences(
		joints, weights, table.buffers, table.accessorViews, 65536,
	);
	if (!read.ok) {
		cause = `JOINTS_0 and WEIGHTS_0 are refused: ${read.error.toString()}`;
		return Result.err(GltfError.Unsupported);
	}
	let influences: SkinInfluences = { joints: [], weights: [] };
	for (const vertex of drawn.vertexSources) {
		if (vertex < 0 || vertex >= drawn.sourceCount) { return Result.err(GltfError.OutOfRange); }
		for (let slot = 0; slot < 4; slot++) {
			influences.joints.push(read.value.joints[vertex * 4 + slot]);
			influences.weights.push(read.value.weights[vertex * 4 + slot]);
		}
	}
	return Result.ok(move influences);
}

function indexed(source: MeshData): Result<MeshData, GltfError> {
	let mesh: MeshData = source;
	if (mesh.indexCount() == 0) {
		for (let corner = 0; corner < mesh.vertexCount(); corner += 3) {
			const added = addTriangle(mesh, corner, corner + 1, corner + 2);
			if (!added.ok) { return Result.err(GltfError.BadIndex); }
		}
	}
	return Result.ok(move mesh);
}

function partitionOf(
	mesh: MeshData, influences: SkinInfluences, ref cause: string,
): Result<SkinPartition, GltfError> {
	let jointCount: int32 = 1;
	for (const joint of influences.joints) {
		if (joint >= jointCount) { jointCount = joint + 1; }
	}
	let split = mesh.wideIndices === null
		? SkinPartition.fromTriangles(influences.joints, influences.weights,
			mesh.indices, jointCount)
		: SkinPartition.fromTriangles(influences.joints, influences.weights,
			mesh.indices, jointCount, [], mesh.wideIndices);
	if (!split.ok) {
		cause = `the joints cannot be shared out among draws: ${split.error.toString()}`;
		return Result.err(GltfError.Unsupported);
	}
	return Result.ok(move split.value);
}

// `source` with its triangles in the order of `partition`'s parts.
function inPartOrder(
	source: MeshData, partition: SkinPartition,
): Result<MeshData, GltfError> {
	let mesh: MeshData = source;
	mesh.indices = [];
	if (mesh.wideIndices !== null) { mesh.wideIndices = []; }
	for (const part of partition.parts) {
		for (const triangle of part.triangles) {
			const corner: int32 = triangle * 3;
			const added = addTriangle(mesh, source.indexAt(corner) as int32,
				source.indexAt(corner + 1) as int32, source.indexAt(corner + 2) as int32);
			if (!added.ok) { return Result.err(GltfError.BadIndex); }
		}
	}
	return Result.ok(move mesh);
}
