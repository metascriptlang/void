import { at } from "std/serialize/json/accessors";
import { JsonKind, JsonValue } from "std/serialize/json/types";
import {
	GltfError,
	INVALID_INT,
	arrayOf,
	countOf,
	fieldOf,
	hasField,
	intField,
	isNull,
	numberOf,
	unitNumberAt,
} from "../gltfJson";
import { GltfPhysical, PHYSICAL_CAUSE, readsUvSet } from "../gltfPhysical";
import {
	MIN_ROUGHNESS,
	MovedMaterial,
	PhysicalSource,
	fitsStock,
	readPhysical,
	undrawnOf,
} from "../gltfPhysicalRead";
import { TextureData } from "../texture";
import { movedMaterials } from "./animations";
import { GltfDiagnostic, gltfFailure, sourceName } from "./diagnostic";
import {
	DEFAULT_MATERIAL,
	GltfAlphaMode,
	GltfData,
	GLTF_DEFAULT_CUTOFF,
	GLTF_DEFAULT_PBR,
} from "./data";
import { GltfMaterialImport } from "./inputs";
import { MaterialRead, MaterialReads, defaultRead } from "./materialRead";
import {
	readSetOf,
	textureInfoIndex,
	shareTransform,
	loadEmission,
	loadNormalTexture,
	loadPbr,
	loadOcclusion,
} from "./materialMaps";

// The document's materials, read into `data.materials` in its order.
export function loadMaterials(
	ref data: GltfData, root: JsonValue, model: GltfMaterialImport, required: string[],
	source: string,
): Result<MaterialReads, GltfDiagnostic> {
	const materials: JsonValue = arrayOf(root, "materials");
	const count: int32 = countOf(materials);
	const moved: Vec<MovedMaterial> = movedMaterials(root, count);
	let reads: Vec<MaterialRead> = [];
	for (let i = 0; i < count; i++) {
		const from: PhysicalSource = {
			textureCount: data.textures.length as int32, required: required, moved: moved[i],
		};
		let cause: string = "";
		let read = loadMaterial(materials.at(i), data.textures, model, from, false, cause);
		if (!read.ok && read.error == GltfError.UnsupportedMaterial &&
			!required.includes(TEXTURE_TRANSFORM)) {
			const still = loadMaterial(materials.at(i), data.textures, model, from, true, cause);
			if (still.ok) { read = still; }
		}
		if (!read.ok) {
			const wide: boolean = read.error == GltfError.UnsupportedMaterial &&
				model == GltfMaterialImport.Pbr && cause == "";
			return Result.err(gltfFailure(read.error, source, `$.materials[${i}]`,
				sourceName(materials.at(i)), wide ? PHYSICAL_CAUSE : cause));
		}
		reads.push(read.value);
		data.materials.push(read.value.material);
	}
	return Result.ok({
		reads: move reads, model: model, named: count, unnamed: DEFAULT_MATERIAL,
		lines: new Map<int32, int32>(),
	});
}

// The material of a primitive that names `named`: a lit model makes one for those that name none.
export function drawnMaterial(
	ref data: GltfData, ref materials: MaterialReads, named: int32,
): int32 {
	if (named != DEFAULT_MATERIAL || materials.model == GltfMaterialImport.Legacy) {
		return named;
	}
	if (materials.unnamed == DEFAULT_MATERIAL) {
		let read: MaterialRead = defaultRead();
		read.material.pbr = GLTF_DEFAULT_PBR;
		materials.unnamed = materials.reads.length as int32;
		data.materials.push(read.material);
		materials.reads.push(read);
	}
	return materials.unnamed;
}

export function materialIndexOf(
	primitive: JsonValue, materialCount: int32,
): Result<int32, GltfError> {
	if (isNull(fieldOf(primitive, "material"))) { return Result.ok(DEFAULT_MATERIAL); }
	const index: int32 = intField(primitive, "material", INVALID_INT);
	if (index < 0 || index >= materialCount) { return Result.err(GltfError.BadReference); }
	return Result.ok(index);
}

function alphaModeOf(material: JsonValue): Result<GltfAlphaMode, GltfError> {
	if (!hasField(material, "alphaMode")) { return Result.ok(GltfAlphaMode.Opaque); }
	const mode: JsonValue = fieldOf(material, "alphaMode");
	if (mode.kind != JsonKind.String) { return Result.err(GltfError.Unsupported); }
	return match (mode.strVal) {
		"OPAQUE" => Result.ok(GltfAlphaMode.Opaque),
		"MASK" => Result.ok(GltfAlphaMode.Mask),
		"BLEND" => Result.ok(GltfAlphaMode.Blend),
		_ => Result.err(GltfError.Unsupported),
	};
}

function alphaCutoffOf(material: JsonValue): Result<float32, GltfError> {
	if (!hasField(material, "alphaCutoff")) { return Result.ok(GLTF_DEFAULT_CUTOFF); }
	const cutoff: JsonValue = fieldOf(material, "alphaCutoff");
	const value: float32 = try numberOf(cutoff);
	if (value < 0.0) { return Result.err(GltfError.OutOfRange); }
	return Result.ok(value);
}

// KHR_materials_unlit: the base colour and its texture only, every other property ignored, as
// three.js GLTFLoader.js:813-857 and :3772-3807 build a MeshBasicMaterial (f5438f1a).
function unlitOf(material: JsonValue): Result<boolean, GltfError> {
	if (!hasField(material, "extensions")) { return Result.ok(false); }
	const extensions: JsonValue = fieldOf(material, "extensions");
	if (extensions.kind != JsonKind.Object) { return Result.err(GltfError.Unsupported); }
	if (!hasField(extensions, "KHR_materials_unlit")) { return Result.ok(false); }
	if (fieldOf(extensions, "KHR_materials_unlit").kind != JsonKind.Object) {
		return Result.err(GltfError.Unsupported);
	}
	return Result.ok(true);
}

export const TEXTURE_TRANSFORM = "KHR_texture_transform";

function loadSurface(material: JsonValue, ref read: MaterialRead): Result<void, GltfError> {
	read.material.alphaMode = try alphaModeOf(material);
	if (read.material.alphaMode == GltfAlphaMode.Mask) {
		read.material.alphaKill = try alphaCutoffOf(material);
		if (read.material.alphaKill == 0.0) { read.material.alphaMode = GltfAlphaMode.Opaque; }
	}
	const doubleSided: JsonValue = fieldOf(material, "doubleSided");
	if (hasField(material, "doubleSided")) {
		if (doubleSided.kind != JsonKind.Bool) { return Result.err(GltfError.Unsupported); }
		read.material.doubleSided = doubleSided.boolVal;
	}
	return Result.ok(null);
}

// The stock key reads every map of a material but occlusion through the base texture's sampler.
function sharesSampling(
	textures: Readonly<Span<TextureData>>, physical: Readonly<GltfPhysical>,
): boolean {
	for (let i = 1; i < physical.maps.length; i++) {
		const first: int32 = physical.maps[0].texture;
		const other: int32 = physical.maps[i].texture;
		if (textures[first].filter != textures[other].filter ||
			textures[first].minFilter != textures[other].minFilter ||
			textures[first].wrap != textures[other].wrap ||
			textures[first].wrapV != textures[other].wrapV) {
			return false;
		}
	}
	return true;
}

function physicalMaterial(
	material: JsonValue, whole: GltfPhysical, stock: MaterialRead,
): Result<MaterialRead, GltfError> {
	let read: MaterialRead = stock;
	const _surface = try loadSurface(material, read);
	let physical: GltfPhysical = whole;
	physical.alphaCutoff = read.material.alphaKill;
	read.material.pbr = {
		metallic: physical.metallic, roughness: Math.max(physical.roughness, MIN_ROUGHNESS),
	};
	read.material.emissive = physical.emissive;
	read.material.emissiveStrength = physical.emissiveStrength;
	read.factor = {
		red: physical.baseColor.x, green: physical.baseColor.y, blue: physical.baseColor.z,
		alpha: physical.baseColor.w,
	};
	read.realUvs = physical.readsUvSet(0);
	read.material.physical = physical;
	return Result.ok(read);
}

function loadMaterial(
	material: JsonValue,
	textures: Readonly<Span<TextureData>>,
	materials: GltfMaterialImport,
	source: Readonly<PhysicalSource>,
	stillUvs: boolean,
	ref cause: string,
): Result<MaterialRead, GltfError> {
	if (material === null || material.kind != JsonKind.Object) {
		return Result.err(GltfError.Unsupported);
	}
	const textureCount: int32 = source.textureCount;
	const unlit: boolean = try unlitOf(material);
	const lit: boolean = materials != GltfMaterialImport.Legacy;
	if (!unlit && hasField(material, "occlusionTexture") && !lit) {
		return Result.err(GltfError.UnsupportedMaterial);
	}
	let read: MaterialRead = defaultRead();
	read.stillUvs = stillUvs;
	read.material.name = sourceName(material);
	read.material.unlit = unlit;
	if (materials == GltfMaterialImport.Physical && !unlit) {
		const wide = try readPhysical(material, source, cause);
		read.material.undrawn = wide.undrawn;
		if (source.moved.moved || !fitsStock(wide.physical) ||
			!sharesSampling(textures, wide.physical)) {
			return physicalMaterial(material, wide.physical, read);
		}
	} else {
		read.material.undrawn = undrawnOf(material, false);
		if (stillUvs) { read.material.undrawn.push(TEXTURE_TRANSFORM); }
	}
	if (!unlit) {
		if (lit) { read.material.pbr = GLTF_DEFAULT_PBR; }
		const _emission = try loadEmission(material, textureCount, read);
		const _normals = try loadNormalTexture(material, textureCount, read);
		const _occlusion = try loadOcclusion(material, textureCount, read, cause);
	}
	const _surface = try loadSurface(material, read);
	const pbr: JsonValue = fieldOf(material, "pbrMetallicRoughness");
	if (!hasField(material, "pbrMetallicRoughness")) { return Result.ok(read); }
	if (pbr.kind != JsonKind.Object) { return Result.err(GltfError.Unsupported); }
	if (lit && !unlit) {
		read.material.pbr = try loadPbr(pbr, textureCount, read, cause);
	}
	const _colour = try loadBaseColour(pbr, textureCount, read);
	return Result.ok(read);
}

function loadBaseColour(
	pbr: JsonValue, textureCount: int32, ref read: MaterialRead,
): Result<void, GltfError> {
	const factor: JsonValue = fieldOf(pbr, "baseColorFactor");
	if (hasField(pbr, "baseColorFactor")) {
		if (factor.kind != JsonKind.Array || countOf(factor) != 4) {
			return Result.err(GltfError.Unsupported);
		}
		read.factor = {
			red: try unitNumberAt(factor, 0),
			green: try unitNumberAt(factor, 1),
			blue: try unitNumberAt(factor, 2),
			alpha: try unitNumberAt(factor, 3),
		};
	}
	if (!hasField(pbr, "baseColorTexture")) { return Result.ok(null); }
	const info: JsonValue = fieldOf(pbr, "baseColorTexture");
	const uvSets: int32 = read.material.unlit ? 2 : 1;
	read.material.texture = try textureInfoIndex(info, textureCount, read.stillUvs, uvSets);
	read.realUvs = true;
	read.uvSet = readSetOf(info, read.stillUvs);
	return shareTransform(info, read);
}
