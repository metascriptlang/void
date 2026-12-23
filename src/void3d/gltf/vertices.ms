import { JsonValue } from "std/serialize/json/types";
import { vec3, Vec3, linearToSrgb } from "../../math/math3d";
import { GltfError, checkedIntField, countOf, hasField } from "../gltfJson";
import { GltfColour, GltfColourError, GltfLinearRgba, fromAccessor } from "../gltfColour";
import { Rgba } from "../meshData";
import { AccessorTable, accessorSource } from "./accessors";
import { GltfAlphaMode } from "./data";

@inline export function vec3At(values: Readonly<Span<float64>>, i: int32): Vec3 {
	const at: int32 = i * 3;
	return vec3(values[at] as float32, values[at + 1] as float32, values[at + 2] as float32);
}

// COLOR_0, or none.
export function loadColours(
	this table: AccessorTable, attributes: JsonValue, count: int32,
): Result<Vec<GltfLinearRgba>, GltfError> {
	if (!hasField(attributes, "COLOR_0")) { return Result.ok([]); }
	const source = try table.accessorSource(try checkedIntField(attributes, "COLOR_0", -1));
	if (source.count < 1) { return Result.err(GltfError.OutOfRange); }
	const denseView = source.bufferView;
	if (denseView !== null && (denseView < 0 || denseView >= countOf(table.views))) {
		return Result.err(GltfError.Unsupported);
	}
	const decoded = GltfColour.fromAccessor(source, table.buffers, table.accessorViews, count);
	if (!decoded.ok) {
		return Result.err(match (decoded.error) {
			GltfColourError.Count => GltfError.CountMismatch,
			GltfColourError.Bounds | GltfColourError.NonFinite => GltfError.OutOfRange,
			_ => GltfError.Unsupported,
		});
	}
	return Result.ok(decoded.value.values);
}

// glTF's COLOR_0 and baseColorFactor are linear; the API's colours are gamma-encoded.
@inline export function vertexColour(
	colours: Readonly<Span<GltfLinearRgba>>, i: int32, factor: Rgba, mode: GltfAlphaMode,
): Rgba {
	const rgba: GltfLinearRgba =
		colours.length > 0 ? colours[i] : { red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0 };
	return {
		red: linearToSrgb(rgba.red * factor.red),
		green: linearToSrgb(rgba.green * factor.green),
		blue: linearToSrgb(rgba.blue * factor.blue),
		alpha: mode == GltfAlphaMode.Opaque ? 1.0 : rgba.alpha * factor.alpha,
	};
}
