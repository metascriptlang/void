import { JsonValue } from "std/serialize/json/types";
import { Vec3, linearToSrgb } from "../../math/math3d";
import { GltfError, checkedIntField, fieldOf, hasField, intField } from "../gltfJson";
import { LineMeshError, LineMode, lineMesh } from "../gltfLines";
import {
	GltfAccessorBuffer,
	GltfAccessorView,
	GltfAccessorShape,
	GltfAccessorRole,
	GltfAccessorIndices,
	fromAccessor as readIndices,
} from "../gltfAccessor";
import { GltfLinearRgba } from "../gltfColour";
import { MeshData, Rgba } from "../meshData";
import { DEFAULT_MATERIAL, GltfAlphaMode, GltfData } from "./data";
import { MaterialRead, defaultRead } from "./materialRead";
import { vec3At, isFiniteVec3, loadColours } from "./meshes";
import { accessorSource, geometryAttribute, indexError } from "./accessors";

export function lineModeOf(primitive: JsonValue): LineMode | null {
	return match (intField(primitive, "mode", 4)) {
		0 => LineMode.Points,
		1 => LineMode.Lines,
		2 => LineMode.Loop,
		3 => LineMode.Strip,
		_ => null,
	};
}

export function loadLines(
	primitive: JsonValue,
	mode: LineMode,
	read: Readonly<MaterialRead>,
	accessors: JsonValue,
	views: JsonValue,
	ref accessorBuffers: Vec<GltfAccessorBuffer>,
	ref accessorViews: Vec<GltfAccessorView>,
	ref cause: string,
): Result<MeshData, GltfError> {
	const attributes: JsonValue = fieldOf(primitive, "attributes");
	if (hasField(primitive, "targets") || hasField(attributes, "JOINTS_0")) {
		cause = "a POINTS or LINES primitive is drawn without morph targets and without a skin";
		return Result.err(GltfError.Unsupported);
	}
	const source = try accessorSource(accessors, try checkedIntField(attributes, "POSITION", -1));
	const count: int32 = source.count;
	if (count < 1) { return Result.err(GltfError.OutOfRange); }
	const decoded = try source.geometryAttribute(GltfAccessorShape.Vec3, count, views, accessorBuffers, accessorViews);
	const colours: Vec<GltfLinearRgba> =
		try loadColours(attributes, count, accessors, views, accessorBuffers, accessorViews);
	let positions: Vec<Vec3> = [];
	let shown: Vec<Rgba> = [];
	for (let i = 0; i < count; i++) {
		positions.push(vec3At(decoded.values, i));
		if (!isFiniteVec3(positions[i])) { return Result.err(GltfError.OutOfRange); }
		const rgba: GltfLinearRgba = colours.length > 0
			? colours[i] : { red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0 };
		shown.push({
			red: linearToSrgb(rgba.red * read.factor.red), green: linearToSrgb(rgba.green * read.factor.green),
			blue: linearToSrgb(rgba.blue * read.factor.blue),
			alpha: read.material.alphaMode == GltfAlphaMode.Blend ? rgba.alpha * read.factor.alpha : 1.0,
		});
	}
	let order: Vec<int32> = [];
	if (hasField(primitive, "indices")) {
		const named = try accessorSource(accessors,
			try checkedIntField(primitive, "indices", -1), GltfAccessorRole.Indices);
		const indices = GltfAccessorIndices.readIndices(named, accessorBuffers, accessorViews, count as uint32);
		if (!indices.ok) { return Result.err(indexError(indices.error)); }
		for (const index of indices.value.values) { order.push(index as int32); }
	} else {
		for (let i = 0; i < count; i++) { order.push(i); }
	}
	const mesh = lineMesh(mode, order, positions, shown);
	if (!mesh.ok) {
		return Result.err(mesh.error == LineMeshError.Count ? GltfError.CountMismatch : GltfError.MeshTooLarge);
	}
	return Result.ok(mesh.value);
}

// The material a POINTS or LINES primitive of `material` is drawn with, made once.
export function lineMaterial(ref data: GltfData, ref reads: Vec<MaterialRead>, ref made: Map<int32, int32>, material: int32): int32 {
	const known = made.get(material);
	if (known !== null) { return known; }
	const own: MaterialRead = material == DEFAULT_MATERIAL ? defaultRead() : reads[material];
	let read: MaterialRead = defaultRead();
	read.factor = own.factor;
	read.material.name = own.material.name;
	read.material.alphaMode =
		own.material.alphaMode == GltfAlphaMode.Blend ? GltfAlphaMode.Blend : GltfAlphaMode.Opaque;
	read.material.unlit = true;
	read.material.lines = true;
	const at: int32 = reads.length as int32;
	made.set(material, at);
	data.materials.push(read.material);
	reads.push(read);
	return at;
}
