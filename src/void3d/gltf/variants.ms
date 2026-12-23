import { at } from "std/serialize/json/accessors";
import { JsonValue } from "std/serialize/json/types";
import { GltfError, countOf, fieldOf, intField, intValue, stringField } from "../gltfJson";
import { GltfAccessorBuffer, GltfAccessorView } from "../gltfAccessor";
import { MeshData } from "../meshData";
import { GltfVariantMesh, GltfData } from "./data";
import { MaterialRead } from "./materialRead";
import { loadMesh } from "./meshes";

export const VARIANTS = "KHR_materials_variants";

// A mesh of `base`'s primitive for each other material a KHR_materials_variants variant gives it.
export function loadVariants(
	ref data: GltfData, reads: Readonly<Span<MaterialRead>>, primitive: JsonValue, base: int32,
	names: Readonly<Span<string>>, accessors: JsonValue, views: JsonValue,
	ref buffers: Vec<GltfAccessorBuffer>, ref accessorViews: Vec<GltfAccessorView>,
): Result<Vec<GltfVariantMesh>, GltfError> {
	let shown: Vec<GltfVariantMesh> = [];
	const mappings: JsonValue = fieldOf(fieldOf(fieldOf(primitive, "extensions"), VARIANTS), "mappings");
	for (let i = 0; i < countOf(mappings); i++) {
		const material: int32 = intField(mappings.at(i), "material", -1);
		const variants: JsonValue = fieldOf(mappings.at(i), "variants");
		if (material < 0 || material >= reads.length) { return Result.err(GltfError.BadReference); }
		if (material == data.meshMaterials[base]) { continue; }
		let sources: Vec<int32> = [];
		let count: int32 = 0;
		const mesh: MeshData =
			try loadMesh(primitive, reads[material], accessors, views, buffers, accessorViews, sources, count);
		const at: int32 = data.meshes.length as int32;
		data.meshes.push(mesh);
		data.skinMeshes.push(null);
		data.meshMaterials.push(material);
		for (let v = 0; v < countOf(variants); v++) {
			const variant: int32 = intValue(variants.at(v));
			if (variant < 0 || variant >= names.length) { return Result.err(GltfError.BadReference); }
			shown.push({ variant: names[variant], mesh: at });
		}
	}
	return Result.ok(move shown);
}

export function variantNames(root: JsonValue): string[] {
	const names: string[] = [];
	const list: JsonValue = fieldOf(fieldOf(fieldOf(root, "extensions"), VARIANTS), "variants");
	for (let i = 0; i < countOf(list); i++) { names.push(stringField(list.at(i), "name")); }
	return names;
}

// The variants a document's primitives take, each once, in the order they first name them.
export function gltfVariants(data: Readonly<GltfData>): string[] {
	const names: string[] = [];
	for (const node of data.nodes) {
		for (const shown of node.variants) { if (!names.includes(shown.variant)) { names.push(shown.variant); } }
	}
	return names;
}
