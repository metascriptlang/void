import { asString, at } from "std/serialize/json/accessors";
import { JsonKind, JsonValue } from "std/serialize/json/types";
import {
	vec3,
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
	countOf,
	fieldOf,
	hasField,
	intValue,
	isNull,
	numberAt,
	optionalIntField,
} from "../gltfJson";
import { GltfLight, LIGHTS, lightAt } from "../gltfLight";
import { GltfCurve, GltfCurvePath, GltfCurveMode, forValues } from "../gltfCurve";
import { GltfDiagnostic, gltfFailure, sourceName } from "./diagnostic";
import { NO_MESH, GltfTransform, GltfNode, identityTransform } from "./data";
import { weightsField } from "./morphs";

const MATRIX_ROUNDTRIP_TOLERANCE: float32 = 0.00001;

function matrixTransform(value: JsonValue): Result<GltfTransform, GltfError> {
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
	if (!parts.ok) { return Result.err(GltfError.Unsupported); }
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

export function loadNode(
	node: JsonValue, lights: Readonly<Span<GltfLight>>, ref cause: string,
): Result<GltfNode, GltfError> {
	if (node === null || node.kind != JsonKind.Object) {
		return Result.err(GltfError.Unsupported);
	}
	const nodeWeights = try weightsField(node);
	const hasMatrix: boolean = hasField(node, "matrix");
	if (hasMatrix && (hasField(node, "translation") || hasField(node, "rotation") ||
		hasField(node, "scale"))) {
		return Result.err(GltfError.Unsupported);
	}
	let local: GltfTransform = identityTransform();
	if (hasMatrix) { local = try matrixTransform(fieldOf(node, "matrix")); }
	const translation: JsonValue = fieldOf(node, "translation");
	if (!isNull(translation)) {
		if (translation.kind != JsonKind.Array || countOf(translation) != 3) {
			return Result.err(GltfError.Unsupported);
		}
		const x: float32 = try numberAt(translation, 0);
		const y: float32 = try numberAt(translation, 1);
		const z: float32 = try numberAt(translation, 2);
		local.position = vec3(x, y, z);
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
	const scale: JsonValue = fieldOf(node, "scale");
	if (!isNull(scale)) {
		if (scale.kind != JsonKind.Array || countOf(scale) != 3) {
			return Result.err(GltfError.Unsupported);
		}
		const x: float32 = try numberAt(scale, 0);
		const y: float32 = try numberAt(scale, 1);
		const z: float32 = try numberAt(scale, 2);
		const determinant: float32 = x * y * z;
		if (!Number.isFinite(determinant) || determinant == 0.0) {
			cause = `scale [${x}, ${y}, ${z}] has no inverse`;
			return Result.err(GltfError.BadNode);
		}
		local.scale = vec3(x, y, z);
	}
	let children: Vec<int32> = [];
	const childField: JsonValue = fieldOf(node, "children");
	if (!isNull(childField)) {
		if (childField.kind != JsonKind.Array) {
			return Result.err(GltfError.Unsupported);
		}
		const childCount: int32 = countOf(childField);
		for (let i = 0; i < childCount; i++) {
			const childIndex: int32 = intValue(at(childField, i));
			if (childIndex < 0) {
				return Result.err(GltfError.Unsupported);
			}
			children.push(childIndex);
		}
	}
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
		morph: null, weights: move nodeWeights,
		local: local,
		children: children,
	});
}

export function documentLights(root: JsonValue, source: string): Result<Vec<GltfLight>, GltfDiagnostic> {
	let lights: Vec<GltfLight> = [];
	const list: JsonValue = fieldOf(fieldOf(fieldOf(root, "extensions"), LIGHTS), "lights");
	for (let i = 0; i < countOf(list); i++) {
		let cause: string = "";
		const light = lightAt(list.at(i), i, cause);
		if (!light.ok) {
			return Result.err(gltfFailure(light.error, source, `$.extensions.${LIGHTS}.lights[${i}]`,
				sourceName(list.at(i)), cause));
		}
		lights.push(light.value);
	}
	return Result.ok(move lights);
}
