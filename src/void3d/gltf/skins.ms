import { at } from "std/serialize/json/accessors";
import { JsonKind, JsonValue } from "std/serialize/json/types";
import { identity } from "../../math/math3d";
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
	GltfAccessorBuffer,
	GltfAccessorView,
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
import { GltfDiagnostic, gltfFailure, sourceName } from "./diagnostic";
import { COMPONENT_FLOAT, accessorSource } from "./accessors";
import { GltfSkin, GltfSkinMesh } from "./data";

export function loadSkins(
	root: JsonValue,
	accessors: JsonValue,
	nodeCount: int32,
	ref buffers: Vec<GltfAccessorBuffer>,
	ref accessorViews: Vec<GltfAccessorView>,
	source: string,
): Result<Vec<GltfSkin>, GltfDiagnostic> {
	const skins = arrayOf(root, "skins");
	let result: Vec<GltfSkin> = [];
	if (countOf(skins) == 0) { return Result.ok(move result); }
	let seen: Vec<int32> = [];
	for (let node = 0; node < nodeCount; node++) { seen.push(-1); }
	for (let index = 0; index < countOf(skins); index++) {
		const value = skins.at(index);
		const location: string = `$.skins[${index}]`;
		const name: string = sourceName(value);
		const joints = arrayOf(value, "joints");
		if (countOf(joints) < 1) {
			return Result.err(gltfFailure(GltfError.Unsupported, source, location + ".joints",
				name, "skin requires a nonempty joints array"));
		}
		const skeletonRead = optionalIntField(value, "skeleton");
		if (!skeletonRead.ok) {
			return Result.err(gltfFailure(skeletonRead.error, source, location + ".skeleton",
				name, "skeleton must be a node index"));
		}
		let skin: GltfSkin = {
			joints: [], inverseBindMatrices: [], skeleton: skeletonRead.value,
		};
		const skeleton = skin.skeleton;
		if (skeleton !== null && (skeleton < 0 || skeleton >= nodeCount)) {
			return Result.err(gltfFailure(GltfError.BadNode, source, location + ".skeleton",
				name, "skeleton references a missing node"));
		}
		for (let slot = 0; slot < countOf(joints); slot++) {
			const node: int32 = intValue(joints.at(slot));
			if (node < 0 || node >= nodeCount || seen[node] == index) {
				return Result.err(gltfFailure(GltfError.BadNode, source,
					location + `.joints[${slot}]`, name, "joint node is missing or duplicated"));
			}
			seen[node] = index;
			skin.joints.push(node);
		}
		if (!hasField(value, "inverseBindMatrices")) {
			for (let joint = 0; joint < skin.joints.length; joint++) {
				skin.inverseBindMatrices.push(identity());
			}
		} else {
			const matrixLocation: string = location + ".inverseBindMatrices";
			const indexRead = checkedIntField(value, "inverseBindMatrices", -1);
			if (!indexRead.ok) {
				return Result.err(gltfFailure(indexRead.error, source, matrixLocation, name));
			}
			const matrixRead = accessorSource(accessors, indexRead.value, GltfAccessorRole.Other);
			if (!matrixRead.ok) {
				return Result.err(gltfFailure(matrixRead.error, source, matrixLocation, name,
					"inverse bind matrices reference an invalid accessor"));
			}
			const matrices = matrixRead.value;
			if (matrices.shape != GltfAccessorShape.Mat4
				|| matrices.componentType != COMPONENT_FLOAT || matrices.normalized
				|| matrices.count < skin.joints.length) {
				return Result.err(gltfFailure(GltfError.Unsupported, source, matrixLocation, name,
					"inverse bind accessor must be float MAT4 with at least one row per joint"));
			}
			const decoded = GltfAccessorValues.decode(matrices, buffers, accessorViews);
			if (!decoded.ok) {
				return Result.err(gltfFailure(GltfError.Unsupported, source, matrixLocation,
					name, "inverse bind accessor: " + decoded.error.toString()));
			}
			const values = decoded.value.values;
			for (let joint = 0; joint < matrices.count; joint++) {
				const at: int32 = joint * 16;
				if (values[at + 3] != 0 || values[at + 7] != 0 || values[at + 11] != 0
					|| values[at + 15] != 1) {
					return Result.err(gltfFailure(GltfError.Unsupported, source, matrixLocation,
						name, `inverse bind matrix ${joint} must have affine row [0,0,0,1]`));
				}
				if (joint >= skin.joints.length) { continue; }
				skin.inverseBindMatrices.push({
					m11: values[at] as float32, m12: values[at + 1] as float32,
					m13: values[at + 2] as float32, m14: values[at + 3] as float32,
					m21: values[at + 4] as float32, m22: values[at + 5] as float32,
					m23: values[at + 6] as float32, m24: values[at + 7] as float32,
					m31: values[at + 8] as float32, m32: values[at + 9] as float32,
					m33: values[at + 10] as float32, m34: values[at + 11] as float32,
					m41: values[at + 12] as float32, m42: values[at + 13] as float32,
					m43: values[at + 14] as float32, m44: values[at + 15] as float32,
				});
			}
		}
		result.push(move skin);
	}
	return Result.ok(move result);
}

export function loadSkinMesh(
	primitive: JsonValue,
	source: MeshData,
	vertexSources: Readonly<Span<int32>>,
	sourceCount: int32,
	accessors: JsonValue,
	ref buffers: Vec<GltfAccessorBuffer>,
	ref accessorViews: Vec<GltfAccessorView>,
): Result<GltfSkinMesh | null, GltfError> {
	const attributes = fieldOf(primitive, "attributes");
	if (attributes === null || attributes.kind != JsonKind.Object) {
		return Result.err(GltfError.Unsupported);
	}
	const hasJoints: boolean = hasField(attributes, "JOINTS_0");
	const hasWeights: boolean = hasField(attributes, "WEIGHTS_0");
	if (!hasJoints && !hasWeights) { return Result.ok(null); }
	if (!hasJoints || !hasWeights) { return Result.err(GltfError.Unsupported); }
	for (const name of attributes.keys) {
		if ((name.startsWith("JOINTS_") && name != "JOINTS_0")
			|| (name.startsWith("WEIGHTS_") && name != "WEIGHTS_0")) {
			return Result.err(GltfError.Unsupported);
		}
	}
	const joints = try accessorSource(accessors, try checkedIntField(attributes, "JOINTS_0", -1));
	const weights = try accessorSource(accessors, try checkedIntField(attributes, "WEIGHTS_0", -1));
	if (joints.count != sourceCount || weights.count != sourceCount) {
		return Result.err(GltfError.CountMismatch);
	}
	const read = SkinInfluences.readSkinInfluences(joints, weights, buffers, accessorViews, 65536);
	if (!read.ok) { return Result.err(GltfError.Unsupported); }
	let canonical: SkinInfluences = { joints: [], weights: [] };
	let sources: Vec<int32> = [];
	for (const vertex of vertexSources) {
		if (vertex < 0 || vertex >= sourceCount) { return Result.err(GltfError.OutOfRange); }
		sources.push(vertex);
		for (let slot = 0; slot < 4; slot++) {
			canonical.joints.push(read.value.joints[vertex * 4 + slot]);
			canonical.weights.push(read.value.weights[vertex * 4 + slot]);
		}
	}
	let jointCount: int32 = 1;
	for (const joint of canonical.joints) {
		if (joint >= jointCount) { jointCount = joint + 1; }
	}
	let topology: MeshData = source;
	if (topology.indexCount() == 0) {
		for (let corner = 0; corner < topology.vertexCount(); corner += 3) {
			const added = addTriangle(topology, corner, corner + 1, corner + 2);
			if (!added.ok) { return Result.err(GltfError.BadIndex); }
		}
	}
	const split = topology.wideIndices === null
		? SkinPartition.fromTriangles(canonical.joints, canonical.weights,
			topology.indices, jointCount)
		: SkinPartition.fromTriangles(canonical.joints, canonical.weights,
			topology.indices, jointCount, [], topology.wideIndices);
	if (!split.ok) { return Result.err(GltfError.Unsupported); }
	let mesh: MeshData = topology;
	mesh.indices = [];
	if (mesh.wideIndices !== null) { mesh.wideIndices = []; }
	for (const part of split.value.parts) {
		for (const triangle of part.triangles) {
			const corner: int32 = triangle * 3;
			const added = addTriangle(mesh, topology.indexAt(corner) as int32,
				topology.indexAt(corner + 1) as int32, topology.indexAt(corner + 2) as int32);
			if (!added.ok) { return Result.err(GltfError.BadIndex); }
		}
	}
	const added = addSkinAttributes(mesh, split.value.remappedJoints, canonical.weights);
	if (!added.ok) { return Result.err(GltfError.Unsupported); }
	const skin: GltfSkinMesh = {
		vertexSources: move sources,
		mesh: mesh, influences: canonical, partition: split.value,
	};
	return Result.ok(skin as (GltfSkinMesh | null));
}
