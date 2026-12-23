import { JsonValue } from "std/serialize/json/types";
import { Vec3 } from "../../math/math3d";
import { GltfError, checkedIntField, fieldOf, hasField, intField } from "../gltfJson";
import { LineMeshError, LineMode, lineMesh } from "../gltfLines";
import { GltfAccessorShape, GltfAccessorRole } from "../gltfAccessor";
import { GltfLinearRgba } from "../gltfColour";
import { finiteVec } from "../colliderMath";
import { MeshData, Rgba } from "../meshData";
import { AccessorTable, accessorSource, geometryAttribute, indexValues } from "./accessors";
import { DEFAULT_MATERIAL, GltfAlphaMode, GltfData } from "./data";
import { MaterialRead, MaterialReads, defaultRead } from "./materialRead";
import { vec3At, loadColours, vertexColour } from "./vertices";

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
	primitive: JsonValue, read: Readonly<MaterialRead>, table: AccessorTable, ref cause: string,
): Result<MeshData, GltfError> {
	const mode = lineModeOf(primitive);
	if (mode === null) { return Result.err(GltfError.Unsupported); }
	const attributes: JsonValue = fieldOf(primitive, "attributes");
	if (hasField(primitive, "targets") || hasField(attributes, "JOINTS_0")) {
		cause = "a POINTS or LINES primitive is drawn without morph targets and without a skin";
		return Result.err(GltfError.Unsupported);
	}
	const source = try table.accessorSource(try checkedIntField(attributes, "POSITION", -1));
	const count: int32 = source.count;
	if (count < 1) { return Result.err(GltfError.OutOfRange); }
	const decoded = try table.geometryAttribute(source, GltfAccessorShape.Vec3, count);
	const colours: Vec<GltfLinearRgba> = try table.loadColours(attributes, count);
	let positions: Vec<Vec3> = [];
	let shown: Vec<Rgba> = [];
	for (let i = 0; i < count; i++) {
		positions.push(vec3At(decoded.values, i));
		if (!finiteVec(positions[i])) { return Result.err(GltfError.OutOfRange); }
		shown.push(vertexColour(colours, i, read.factor, read.material.alphaMode));
	}
	let order: Vec<int32> = [];
	if (hasField(primitive, "indices")) {
		const named = try table.accessorSource(
			try checkedIntField(primitive, "indices", -1), GltfAccessorRole.Indices,
		);
		const indices: Vec<uint32> = try table.indexValues(named, count);
		for (const index of indices) { order.push(index as int32); }
	} else {
		for (let i = 0; i < count; i++) { order.push(i); }
	}
	const mesh = lineMesh(mode, order, positions, shown);
	if (!mesh.ok) {
		return Result.err(mesh.error == LineMeshError.Count
			? GltfError.CountMismatch : GltfError.MeshTooLarge);
	}
	return Result.ok(mesh.value);
}

// The material a POINTS or LINES primitive of `material` is drawn with, made once.
export function lineMaterial(
	ref data: GltfData, ref materials: MaterialReads, material: int32,
): int32 {
	const known = materials.lines.get(material);
	if (known !== null) { return known; }
	const own: MaterialRead =
		material == DEFAULT_MATERIAL ? defaultRead() : materials.reads[material];
	let read: MaterialRead = defaultRead();
	read.factor = own.factor;
	read.material.name = own.material.name;
	read.material.alphaMode =
		own.material.alphaMode == GltfAlphaMode.Blend ? GltfAlphaMode.Blend : GltfAlphaMode.Opaque;
	read.material.unlit = true;
	read.material.lines = true;
	const index: int32 = materials.reads.length as int32;
	materials.lines.set(material, index);
	data.materials.push(read.material);
	materials.reads.push(read);
	return index;
}
