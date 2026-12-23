import { JsonKind, JsonValue } from "std/serialize/json/types";
import { vec3, Vec3 } from "../../math/math3d";
import {
	GltfError,
	INVALID_INT,
	countOf,
	fieldOf,
	hasField,
	intField,
	numberOf,
	unitNumberAt,
} from "../gltfJson";
import { GltfTextureTransform } from "../gltfPhysical";
import { MIN_ROUGHNESS, textureSetOf, textureTransformOf } from "../gltfPhysicalRead";
import { NO_TEXTURE_INDEX, GltfPbr, GltfPbrMaps } from "./data";
import { MaterialRead } from "./materialRead";

// The uv set read: a texCoord inside a KHR_texture_transform goes with it when it is left out.
export function readSetOf(info: JsonValue, stillUvs: boolean): int32 {
	return stillUvs ? intField(info, "texCoord", 0) : textureSetOf(info);
}

// A textureInfo: the index of a texture sampled at one of the first `uvSets` UV sets. Bevy
// gives each role a channel (bevy_gltf loader/mod.rs:1369-1471, uv_channel); here only the
// occlusion texture reads TEXCOORD_1, and a set a role cannot read is refused rather than
// sampled at the wrong place.
export function textureInfoIndex(
	info: JsonValue,
	textureCount: int32,
	stillUvs: boolean,
	uvSets: int32 = 1,
): Result<int32, GltfError> {
	if (info.kind != JsonKind.Object) { return Result.err(GltfError.Unsupported); }
	if (textureSetOf(info) < 0) { return Result.err(GltfError.Unsupported); }
	if (readSetOf(info, stillUvs) >= uvSets) {
		return Result.err(GltfError.UnsupportedMaterial);
	}
	const index: int32 = intField(info, "index", INVALID_INT);
	if (index < 0 || index >= textureCount) { return Result.err(GltfError.BadReference); }
	return Result.ok(index);
}

// The material's textures share the one UV transform its program reads (Bevy takes the base
// colour's and warns on another, bevy_gltf loader/mod.rs:1301-1350); one that differs is refused.
export function shareTransform(info: JsonValue, ref read: MaterialRead): Result<void, GltfError> {
	if (read.stillUvs) { return Result.ok(null); }
	const transform: GltfTextureTransform = try textureTransformOf(info);
	if (!read.transformRead) {
		read.material.uvTransform = transform;
		read.transformRead = true;
		return Result.ok(null);
	}
	if (transform != read.material.uvTransform) {
		return Result.err(GltfError.UnsupportedMaterial);
	}
	return Result.ok(null);
}

// glTF 2.0 §3.9.2: emissiveFactor defaults to 0 and the emitted colour is factor times the map,
// so a factor of 0 emits nothing whatever the map is (three.js GLTFLoader.js:3774-3784 sets the
// same two terms). KHR_materials_emissive_strength scales it (GLTFLoader.js:878).
function emissiveStrengthOf(material: JsonValue): Result<float32, GltfError> {
	if (!hasField(material, "extensions")) { return Result.ok(1.0); }
	const extensions: JsonValue = fieldOf(material, "extensions");
	if (extensions.kind != JsonKind.Object) { return Result.err(GltfError.Unsupported); }
	if (!hasField(extensions, "KHR_materials_emissive_strength")) { return Result.ok(1.0); }
	const extension: JsonValue = fieldOf(extensions, "KHR_materials_emissive_strength");
	if (extension.kind != JsonKind.Object) { return Result.err(GltfError.Unsupported); }
	if (!hasField(extension, "emissiveStrength")) { return Result.ok(1.0); }
	const strength: JsonValue = fieldOf(extension, "emissiveStrength");
	const value: float32 = try numberOf(strength);
	if (value < 0.0) { return Result.err(GltfError.OutOfRange); }
	return Result.ok(value);
}

export function loadEmission(
	material: JsonValue,
	textureCount: int32,
	ref read: MaterialRead,
): Result<boolean, GltfError> {
	let factor: Vec3 = vec3(0.0, 0.0, 0.0);
	const field: JsonValue = fieldOf(material, "emissiveFactor");
	if (hasField(material, "emissiveFactor")) {
		if (field.kind != JsonKind.Array || countOf(field) != 3) {
			return Result.err(GltfError.Unsupported);
		}
		const red: float32 = try unitNumberAt(field, 0);
		const green: float32 = try unitNumberAt(field, 1);
		const blue: float32 = try unitNumberAt(field, 2);
		factor = vec3(red, green, blue);
	}
	const strength: float32 = try emissiveStrengthOf(material);
	let index: int32 = NO_TEXTURE_INDEX;
	const info: JsonValue = fieldOf(material, "emissiveTexture");
	if (hasField(material, "emissiveTexture")) { index = try textureInfoIndex(info, textureCount, read.stillUvs); }
	const lit: boolean = factor.x != 0.0 || factor.y != 0.0 || factor.z != 0.0;
	if (!lit || strength == 0.0) { return Result.ok(false); }
	read.material.emissive = factor;
	read.material.emissiveStrength = strength;
	read.material.emissiveTexture = index;
	read.emits = true;
	if (index != NO_TEXTURE_INDEX) {
		read.realUvs = true;
		const _shared = try shareTransform(info, read);
	}
	return Result.ok(true);
}

// glTF 2.0 §3.9.3 normalTexture: `scale` multiplies the map's xy (three.js GLTFLoader.js:3747-3756
// sets normalScale from it). The normal-map key has no scale, so one other than 1 is refused here and
// drawn under the Physical import.
export function loadNormalTexture(
	material: JsonValue,
	textureCount: int32,
	ref read: MaterialRead,
): Result<boolean, GltfError> {
	const info: JsonValue = fieldOf(material, "normalTexture");
	if (!hasField(material, "normalTexture")) { return Result.ok(false); }
	const index: int32 = try textureInfoIndex(info, textureCount, read.stillUvs);
	const scale: JsonValue = fieldOf(info, "scale");
	if (hasField(info, "scale")) {
		const value: float32 = try numberOf(scale);
		if (value != 1.0) { return Result.err(GltfError.UnsupportedMaterial); }
	}
	read.material.normalTexture = index;
	read.realUvs = true;
	const _shared = try shareTransform(info, read);
	return Result.ok(true);
}

function pbrFactor(
	pbr: JsonValue,
	name: string,
	ref cause: string,
): Result<float32, GltfError> {
	if (!hasField(pbr, name)) { return Result.ok(1.0); }
	const value: float32 = try numberOf(fieldOf(pbr, name));
	if (value < 0.0 || value > 1.0) {
		cause = `${name} ${value} is outside 0..1`;
		return Result.err(GltfError.OutOfRange);
	}
	return Result.ok(value);
}

export function heldPbrMaps(this read: MaterialRead): GltfPbrMaps {
	const held = read.material.pbrMaps;
	if (held === null) {
		return {
			metalRough: NO_TEXTURE_INDEX, occlusion: NO_TEXTURE_INDEX, occlusionStrength: 1.0,
			occlusionUvB: false,
		};
	}
	return held;
}

export function loadPbr(
	pbr: JsonValue,
	textureCount: int32,
	ref read: MaterialRead,
	ref cause: string,
): Result<GltfPbr, GltfError> {
	if (pbr.kind != JsonKind.Object) { return Result.err(GltfError.Unsupported); }
	if (hasField(pbr, "metallicRoughnessTexture")) {
		const info: JsonValue = fieldOf(pbr, "metallicRoughnessTexture");
		let maps: GltfPbrMaps = read.heldPbrMaps();
		maps.metalRough = try textureInfoIndex(info, textureCount, read.stillUvs);
		read.material.pbrMaps = maps;
		read.realUvs = true;
		const _shared = try shareTransform(info, read);
	}
	const metallic: float32 = try pbrFactor(pbr, "metallicFactor", cause);
	const roughness: float32 = try pbrFactor(pbr, "roughnessFactor", cause);
	return Result.ok({ metallic: metallic, roughness: Math.max(roughness, MIN_ROUGHNESS) });
}

export function loadOcclusion(
	material: JsonValue,
	textureCount: int32,
	ref read: MaterialRead,
	ref cause: string,
): Result<boolean, GltfError> {
	if (!hasField(material, "occlusionTexture")) { return Result.ok(false); }
	const info: JsonValue = fieldOf(material, "occlusionTexture");
	let maps: GltfPbrMaps = read.heldPbrMaps();
	maps.occlusion = try textureInfoIndex(info, textureCount, read.stillUvs, 2);
	maps.occlusionUvB = readSetOf(info, read.stillUvs) == 1;
	if (hasField(info, "strength")) {
		const strength: float32 = try numberOf(fieldOf(info, "strength"));
		if (strength < 0.0 || strength > 1.0) {
			cause = `occlusionTexture strength ${strength} is outside 0..1`;
			return Result.err(GltfError.OutOfRange);
		}
		maps.occlusionStrength = strength;
	}
	read.material.pbrMaps = maps;
	read.realUvs = true;
	const _shared = try shareTransform(info, read);
	return Result.ok(true);
}
