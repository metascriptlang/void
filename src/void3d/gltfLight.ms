// KHR_lights_punctual: a light in candela (point, spot) or lux (directional) with a linear colour, as
// three.js 61de141 GLTFLoader.js:731-790 reads it.

import { JsonKind, JsonValue } from "std/serialize/json/types";
import { Vec3, vec3 } from "../math/math3d";
import { GltfError, fieldOf, hasField, rangedField, stringField, vec3Field } from "./gltfJson";

export const LIGHTS = "KHR_lights_punctual";

export enum GltfLightKind {
	Directional,
	Point,
	Spot,
}

export struct GltfLight {
	// Its place in the document's lights, which a pointer names.
	index: int32;
	name: string;
	kind: GltfLightKind;
	color: Vec3;
	intensity: float32;
	// 0 for a light that reaches any distance.
	range: float32;
	// Half angles from the axis, in radians.
	innerCone: float32;
	outerCone: float32;
}

const UNBOUNDED: float32 = 3.4028234663852886e38;
const QUARTER_TURN: float32 = 1.5707963267948966;
const DEFAULT_CONE: float32 = 0.7853981633974483;

export function lightAt(value: JsonValue, index: int32, ref cause: string): Result<GltfLight, GltfError> {
	if (value === null || value.kind != JsonKind.Object) { return Result.err(GltfError.Unsupported); }
	const named: string = stringField(value, "type");
	const kind: GltfLightKind | null = match (named) {
		"directional" => GltfLightKind.Directional,
		"point" => GltfLightKind.Point,
		"spot" => GltfLightKind.Spot,
		_ => null,
	};
	if (kind === null) { cause = `light type "${named}" is not known`; return Result.err(GltfError.Unsupported); }
	const spot: JsonValue = fieldOf(value, "spot");
	const outer: float32 = try rangedField(spot, "outerConeAngle", DEFAULT_CONE, 0.0, QUARTER_TURN);
	const inner: float32 = try rangedField(spot, "innerConeAngle", 0.0, 0.0, QUARTER_TURN);
	const range: float32 = try rangedField(value, "range", 0.0, 0.0, UNBOUNDED);
	if (hasField(value, "range") && range == 0.0) { cause = "light range is not above 0"; return Result.err(GltfError.OutOfRange); }
	return Result.ok({
		index: index, name: stringField(value, "name"), kind: kind,
		color: try vec3Field(value, "color", vec3(1.0, 1.0, 1.0)),
		intensity: try rangedField(value, "intensity", 1.0, 0.0, UNBOUNDED),
		range: range, innerCone: inner, outerCone: outer,
	});
}
