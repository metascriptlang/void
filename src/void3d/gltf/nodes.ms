import { asString, at } from "std/serialize/json/accessors";
import { JsonKind, JsonValue } from "std/serialize/json/types";
import {
	Vec3,
	Quat,
	Mat4,
	Transform,
	decomposed,
	toMatrix,
	writeTo,
} from "../../math/math3d";
import {
	GltfError,
	arrayOf,
	countOf,
	fieldOf,
	hasField,
	intValue,
	isNull,
	numberAt,
	optionalIntField,
	vec3Field,
} from "../gltfJson";
import { GltfLight, LIGHTS, lightAt } from "../gltfLight";
import { GltfCurve, GltfCurvePath, GltfCurveMode, forValues } from "../gltfCurve";
import { GltfDiagnostic, GltfPlace, failure, gltfFailure, sourceName } from "./diagnostic";
import { NO_MESH, GltfData, GltfTransform, GltfNode, identityTransform } from "./data";
import { weightsField } from "./morphs";

const MATRIX_ROUNDTRIP_TOLERANCE: float32 = 0.00001;

function matrixTransform(value: JsonValue, ref cause: string): Result<GltfTransform, GltfError> {
	if (value === null || value.kind != JsonKind.Array || countOf(value) != 16) {
		return Result.err(GltfError.Unsupported);
	}
	let values: Vec<float32> = [];
	for (let i = 0; i < 16; i++) { values.push(try numberAt(value, i)); }
	const matrix: Mat4 = {
		m11: values[0], m12: values[1], m13: values[2], m14: values[3],
		m21: values[4], m22: values[5], m23: values[6], m24: values[7],
		m31: values[8], m32: values[9], m33: values[10], m34: values[11],
		m41: values[12], m42: values[13], m43: values[14], m44: values[15],
	};
	const parts = matrix.decomposed();
	if (!parts.ok) {
		cause = `matrix does not split into translation, rotation and scale: ${parts.error.toString()}`;
		return Result.err(GltfError.Unsupported);
	}
	const local: Transform = parts.value;
	const scales: Vec3 = local.scale;
	let rebuilt: Vec<float32> = new Array(16);
	local.rotation.toMatrix().writeTo(rebuilt, 0);
	const axisScales: float32[] = [scales.x, scales.y, scales.z];
	for (let axis = 0; axis < 3; axis++) {
		const scale: float32 = axisScales[axis];
		for (let component = 0; component < 3; component++) {
			const at: int32 = axis * 4 + component;
			if (!Number.isFinite(rebuilt[at]) ||
				Math.abs(rebuilt[at] - values[at] / scale) > MATRIX_ROUNDTRIP_TOLERANCE) {
				cause = "matrix holds a shear, which no translation, rotation and scale make";
				return Result.err(GltfError.Unsupported);
			}
		}
	}
	return Result.ok({
		position: local.position, rotation: local.rotation, scale: scales,
	});
}

// A rotation under a key's rule, so a pose blends with the node's rest: one that rounding moved is
// normalised, and one further off is null.
export function restTurn(turn: Readonly<Span<float32>>): Quat | null {
	const curve = GltfCurve.forValues(GltfCurvePath.Rotation, GltfCurveMode.Step, [0.0], turn);
	if (!curve.ok) { return null; }
	const unitTurn: Readonly<Span<float32>> = curve.value.values;
	return { x: unitTurn[0], y: unitTurn[1], z: unitTurn[2], w: unitTurn[3] };
}

// KHR_node_visibility's flag, true when the node does not carry it.
function visibleOf(node: JsonValue): Result<boolean, GltfError> {
	const extension: JsonValue = fieldOf(fieldOf(node, "extensions"), "KHR_node_visibility");
	if (!hasField(extension, "visible")) { return Result.ok(true); }
	const visible: JsonValue = fieldOf(extension, "visible");
	if (visible.kind != JsonKind.Bool) { return Result.err(GltfError.Unsupported); }
	return Result.ok(visible.boolVal);
}

function lightOf(
	node: JsonValue, lights: Readonly<Span<GltfLight>>, ref cause: string,
): Result<GltfLight | null, GltfError> {
	const extension: JsonValue = fieldOf(fieldOf(node, "extensions"), LIGHTS);
	if (!hasField(extension, "light")) { return Result.ok(null); }
	const index: int32 = intValue(fieldOf(extension, "light"));
	if (index < 0 || index >= lights.length) {
		cause = `light ${index} is not one of the document's ${lights.length}`;
		return Result.err(GltfError.BadReference);
	}
	return Result.ok(lights[index] as (GltfLight | null));
}

// The document's nodes, read into `data.nodes` in its order.
export function loadNodes(
	ref data: GltfData, root: JsonValue, source: string,
): Result<void, GltfDiagnostic> {
	const lights: Vec<GltfLight> = try documentLights(root, source);
	const nodes: JsonValue = arrayOf(root, "nodes");
	const skinCount: int32 = countOf(arrayOf(root, "skins"));
	for (let i = 0; i < countOf(nodes); i++) {
		const place: GltfPlace = {
			source: source, location: `$.nodes[${i}]`, name: sourceName(nodes.at(i)),
		};
		let cause: string = "";
		const node = loadNode(nodes.at(i), lights, cause);
		if (!node.ok) { return Result.err(place.failure(node.error, "", cause)); }
		const skin = node.value.skin;
		if (skin !== null && (skin < 0 || skin >= skinCount || node.value.mesh < 0)) {
			return Result.err(place.failure(GltfError.BadNode, "",
				"skin node requires a mesh and a valid skin reference"));
		}
		data.nodes.push(node.value);
	}
	return Result.ok(null);
}

function loadNode(
	node: JsonValue, lights: Readonly<Span<GltfLight>>, ref cause: string,
): Result<GltfNode, GltfError> {
	if (node === null || node.kind != JsonKind.Object) {
		return Result.err(GltfError.Unsupported);
	}
	let weights: Vec<float32> = try weightsField(node);
	const local: GltfTransform = try localOf(node, cause);
	let children: Vec<int32> = try childrenOf(node);
	const nameField: JsonValue = fieldOf(node, "name");
	if (!isNull(nameField) && nameField.kind != JsonKind.String) {
		return Result.err(GltfError.Unsupported);
	}
	const meshField: JsonValue = fieldOf(node, "mesh");
	let mesh: int32 = NO_MESH;
	if (!isNull(meshField)) {
		mesh = intValue(meshField);
		if (mesh < 0) { return Result.err(GltfError.Unsupported); }
	}
	return Result.ok({
		name: isNull(nameField) ? "" : nameField.asString(),
		hidden: !(try visibleOf(node)), light: try lightOf(node, lights, cause), variants: [],
		mesh: mesh,
		skin: try optionalIntField(node, "skin"), skinMeshes: [],
		morph: null, weights: move weights,
		local: local,
		children: move children,
	});
}

// A field that is null counts as absent.
function localOf(node: JsonValue, ref cause: string): Result<GltfTransform, GltfError> {
	let local: GltfTransform = identityTransform();
	if (hasField(node, "matrix")) {
		if (hasField(node, "translation") || hasField(node, "rotation") ||
			hasField(node, "scale")) {
			cause = "matrix stands beside translation, rotation or scale; keep one of the two";
			return Result.err(GltfError.Unsupported);
		}
		local = try matrixTransform(fieldOf(node, "matrix"), cause);
	}
	if (!isNull(fieldOf(node, "translation"))) {
		local.position = try vec3Field(node, "translation", local.position);
	}
	const rotation: JsonValue = fieldOf(node, "rotation");
	if (!isNull(rotation)) {
		if (rotation.kind != JsonKind.Array || countOf(rotation) != 4) {
			return Result.err(GltfError.Unsupported);
		}
		const x: float32 = try numberAt(rotation, 0);
		const y: float32 = try numberAt(rotation, 1);
		const z: float32 = try numberAt(rotation, 2);
		const w: float32 = try numberAt(rotation, 3);
		const rest = restTurn([x, y, z, w]);
		if (rest === null) {
			cause = `rotation [${x}, ${y}, ${z}, ${w}] is not a unit quaternion`;
			return Result.err(GltfError.BadNode);
		}
		local.rotation = rest;
	}
	if (!isNull(fieldOf(node, "scale"))) {
		const scale: Vec3 = try vec3Field(node, "scale", local.scale);
		const determinant: float32 = scale.x * scale.y * scale.z;
		if (!Number.isFinite(determinant) || determinant == 0.0) {
			cause = `scale [${scale.x}, ${scale.y}, ${scale.z}] has no inverse`;
			return Result.err(GltfError.BadNode);
		}
		local.scale = scale;
	}
	return Result.ok(local);
}

function childrenOf(node: JsonValue): Result<Vec<int32>, GltfError> {
	let children: Vec<int32> = [];
	const field: JsonValue = fieldOf(node, "children");
	if (isNull(field)) { return Result.ok(move children); }
	if (field.kind != JsonKind.Array) { return Result.err(GltfError.Unsupported); }
	for (let i = 0; i < countOf(field); i++) {
		const child: int32 = intValue(field.at(i));
		if (child < 0) { return Result.err(GltfError.Unsupported); }
		children.push(child);
	}
	return Result.ok(move children);
}

function documentLights(
	root: JsonValue, source: string,
): Result<Vec<GltfLight>, GltfDiagnostic> {
	let lights: Vec<GltfLight> = [];
	const list: JsonValue = fieldOf(fieldOf(fieldOf(root, "extensions"), LIGHTS), "lights");
	for (let i = 0; i < countOf(list); i++) {
		let cause: string = "";
		const light = lightAt(list.at(i), i, cause);
		if (!light.ok) {
			return Result.err(gltfFailure(light.error, source,
				`$.extensions.${LIGHTS}.lights[${i}]`, sourceName(list.at(i)), cause));
		}
		lights.push(light.value);
	}
	return Result.ok(move lights);
}
