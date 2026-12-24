import { at } from "std/serialize/json/accessors";
import { JsonValue } from "std/serialize/json/types";
import {
	GltfError,
	arrayOf,
	countOf,
	fieldOf,
	hasField,
	intField,
	intValue,
	stringField,
} from "../gltfJson";
import { GltfDiagnostic, gltfFailure, sourceName } from "./diagnostic";
import { AccessorTable } from "./accessors";
import { GltfVariantMesh, GltfData, addMesh } from "./data";
import { lineModeOf } from "./lines";
import { MaterialRead } from "./materialRead";
import { PrimitiveRun } from "./primitives";
import { PrimitiveMesh, loadTriangles } from "./triangles";

export const VARIANTS = "KHR_materials_variants";

// By mesh of `data`, those that KHR_materials_variants shows in its place. A variant of a skinned
// or morphing primitive is not made: its node draws a mesh of its own.
export function loadVariants(
	ref data: GltfData, root: JsonValue, runs: Readonly<Span<PrimitiveRun>>,
	reads: Readonly<Span<MaterialRead>>, table: AccessorTable, source: string,
): Result<Vec<Vec<GltfVariantMesh>>, GltfDiagnostic> {
	const names: string[] = variantNames(root);
	const meshes: JsonValue = arrayOf(root, "meshes");
	let shownAs: Vec<Vec<GltfVariantMesh>> = [];
	for (let i = 0; i < countOf(meshes); i++) {
		const primitives: JsonValue = arrayOf(meshes.at(i), "primitives");
		for (let p = 0; p < countOf(primitives); p++) {
			const primitive: JsonValue = primitives.at(p);
			const whole: boolean = names.length > 0 && runs[i].morph < 0 &&
				lineModeOf(primitive) === null &&
				!hasField(fieldOf(primitive, "attributes"), "JOINTS_0");
			if (!whole) { shownAs.push([]); continue; }
			let cause: string = "";
			let shown = primitiveVariants(
				data, primitive, runs[i].first + p, names, reads, table, cause,
			);
			if (!shown.ok) {
				return Result.err(gltfFailure(shown.error, source,
					`$.meshes[${i}].primitives[${p}].extensions.${VARIANTS}`,
					sourceName(meshes.at(i)), cause));
			}
			shownAs.push(move shown.value);
		}
	}
	return Result.ok(move shownAs);
}

// A mesh of `base`'s primitive for each other material a variant gives it.
function primitiveVariants(
	ref data: GltfData, primitive: JsonValue, base: int32, names: Readonly<Span<string>>,
	reads: Readonly<Span<MaterialRead>>, table: AccessorTable, ref cause: string,
): Result<Vec<GltfVariantMesh>, GltfError> {
	let shown: Vec<GltfVariantMesh> = [];
	const extension: JsonValue = fieldOf(fieldOf(primitive, "extensions"), VARIANTS);
	const mappings: JsonValue = fieldOf(extension, "mappings");
	for (let i = 0; i < countOf(mappings); i++) {
		const material: int32 = intField(mappings.at(i), "material", -1);
		const variants: JsonValue = fieldOf(mappings.at(i), "variants");
		if (material < 0 || material >= reads.length) {
			return Result.err(GltfError.BadReference);
		}
		if (material == data.meshMaterials[base]) { continue; }
		let drawn: PrimitiveMesh = try loadTriangles(primitive, reads[material], table, cause);
		const mesh: int32 = addMesh(data, move drawn.mesh, material);
		for (let v = 0; v < countOf(variants); v++) {
			const variant: int32 = intValue(variants.at(v));
			if (variant < 0 || variant >= names.length) {
				return Result.err(GltfError.BadReference);
			}
			shown.push({ variant: names[variant], mesh: mesh });
		}
	}
	return Result.ok(move shown);
}

function variantNames(root: JsonValue): string[] {
	const names: string[] = [];
	const list: JsonValue = fieldOf(fieldOf(fieldOf(root, "extensions"), VARIANTS), "variants");
	for (let i = 0; i < countOf(list); i++) { names.push(stringField(list.at(i), "name")); }
	return names;
}

// The variants a document's primitives take, each once, in the order they first name them.
export function gltfVariants(data: Readonly<GltfData>): string[] {
	const names: string[] = [];
	for (const node of data.nodes) {
		for (const shown of node.variants) {
			if (!names.includes(shown.variant)) { names.push(shown.variant); }
		}
	}
	return names;
}
