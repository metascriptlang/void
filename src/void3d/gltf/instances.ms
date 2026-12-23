import { at } from "std/serialize/json/accessors";
import { JsonValue } from "std/serialize/json/types";
import { vec3 } from "../../math/math3d";
import { GltfError, fieldOf, hasField, intField, isNull } from "../gltfJson";
import { GltfAccessorBuffer, GltfAccessorView } from "../gltfAccessor";
import { GltfDiagnostic, gltfFailure } from "./diagnostic";
import { NO_MESH, GltfTransform, GltfData, identityTransform } from "./data";
import { animationValues } from "./accessors";
import { isFiniteVec3 } from "./meshes";
import { restTurn } from "./nodes";

export const INSTANCING = "EXT_mesh_gpu_instancing";

// EXT_mesh_gpu_instancing: a node of its own per instance under the one that names them, which the
// renderer draws as the instances of one mesh (three.js 61de141 GLTFLoader.js:1801-1870 fills an
// InstancedMesh). A skinned or morphing mesh is drawn once, where its node stands.
export function placeInstances(
	ref data: GltfData, nodes: JsonValue, accessors: JsonValue,
	ref buffers: Vec<GltfAccessorBuffer>, ref accessorViews: Vec<GltfAccessorView>, source: string,
): Result<void, GltfDiagnostic> {
	const written: int32 = data.nodes.length as int32;
	for (let i = 0; i < written; i++) {
		const extension: JsonValue = fieldOf(fieldOf(nodes.at(i), "extensions"), INSTANCING);
		const mesh: int32 = data.nodes[i].mesh;
		if (isNull(extension) || mesh < 0 || data.nodes[i].skin !== null || data.nodes[i].morph !== null) { continue; }
		const location: string = `$.nodes[${i}].extensions.${INSTANCING}`;
		let cause: string = "";
		let placed = instancesOf(fieldOf(extension, "attributes"), accessors, buffers, accessorViews, cause);
		if (!placed.ok) { return Result.err(gltfFailure(placed.error, source, location, data.nodes[i].name, cause)); }
		if (placed.value.length == 0) { continue; }
		data.nodes[i].mesh = NO_MESH;
		for (const local of placed.value) {
			if (local.scale.x * local.scale.y * local.scale.z == 0.0) { continue; }
			data.nodes[i].children.push(data.nodes.length as int32);
			data.nodes.push({ name: data.nodes[i].name, mesh: mesh, local: local, children: [] });
		}
	}
	return Result.ok(null);
}

function instancesOf(
	attributes: JsonValue, accessors: JsonValue,
	ref buffers: Vec<GltfAccessorBuffer>, ref accessorViews: Vec<GltfAccessorView>, ref cause: string,
): Result<Vec<GltfTransform>, GltfError> {
	const moves: Vec<float32> = try instanceValues(attributes, "TRANSLATION", 3, accessors, buffers, accessorViews);
	const turns: Vec<float32> = try instanceValues(attributes, "ROTATION", 4, accessors, buffers, accessorViews);
	const scales: Vec<float32> = try instanceValues(attributes, "SCALE", 3, accessors, buffers, accessorViews);
	const count: int32 = Math.max(Math.max(moves.length / 3, turns.length / 4), scales.length / 3) as int32;
	if ((moves.length != 0 && moves.length != count * 3) || (turns.length != 0 && turns.length != count * 4) ||
		(scales.length != 0 && scales.length != count * 3)) {
		cause = "TRANSLATION, ROTATION and SCALE hold different counts";
		return Result.err(GltfError.CountMismatch);
	}
	let placed: Vec<GltfTransform> = [];
	for (let i = 0; i < count; i++) {
		let local: GltfTransform = identityTransform();
		if (moves.length > 0) { local.position = vec3(moves[i * 3], moves[i * 3 + 1], moves[i * 3 + 2]); }
		if (scales.length > 0) { local.scale = vec3(scales[i * 3], scales[i * 3 + 1], scales[i * 3 + 2]); }
		if (turns.length > 0) {
			const turn = restTurn(turns[i * 4..i * 4 + 4]);
			if (turn === null) { cause = `ROTATION ${i} is not a unit quaternion`; return Result.err(GltfError.BadNode); }
			local.rotation = turn;
		}
		if (!isFiniteVec3(local.position) || !isFiniteVec3(local.scale)) { return Result.err(GltfError.OutOfRange); }
		placed.push(local);
	}
	return Result.ok(move placed);
}

function instanceValues(
	attributes: JsonValue, name: string, components: int32, accessors: JsonValue,
	ref buffers: Vec<GltfAccessorBuffer>, ref accessorViews: Vec<GltfAccessorView>,
): Result<Vec<float32>, GltfError> {
	if (!hasField(attributes, name)) { return Result.ok([]); }
	return animationValues(accessors, intField(attributes, name, -1), components, buffers, accessorViews, true, true);
}
