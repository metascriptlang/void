// glTF's material and the KHR_materials extensions into a GltfPhysical, with the names, channels and
// defaults of the extensions' own texts, which three.js 61de141 GLTFLoader.js:820-1420 reads the same.

import { JsonKind, JsonValue } from "std/serialize/json/types";
import { Vec3, vec3 } from "../math/math3d";
import {
	GltfError, countOf, fieldOf, hasField, intField, intValue, isNull, numberAt, numberOf, rangedField, vec3Field,
} from "./gltfJson";
import {
	GltfPhysical, GltfTextureTransform, IDENTITY_TEXTURE_TRANSFORM, MapRole, NO_MAP, PHYSICAL_MAPS, PhysicalMap,
	defaultPhysical,
} from "./gltfPhysical";

const TRANSFORM = "KHR_texture_transform";
const UNBOUNDED: float32 = 3.4028234663852886e38;
// three.js draws a mirror at this roughness (lights_physical_fragment.glsl.js:12 @61de141).
export const MIN_ROUGHNESS: float32 = 0.045;

// What an animation moves of one material, by KHR_animation_pointer.
export struct MovedMaterial {
	moved: boolean;
	// The roles whose UV transform moves, so no other role may share their map.
	roles: Vec<int32>;
	transmission: boolean;
}

// The document's part in reading a material: how many textures it has, and what it requires.
export struct PhysicalSource {
	textureCount: int32;
	required: string[];
	moved: MovedMaterial;
}

// Every material extension a GltfPhysical holds, transmission first: it takes a texture slot for the
// scene behind, which the maps of the others then do not get.
export const PHYSICAL_EXTENSIONS: readonly string[] = [
	"KHR_materials_transmission", "KHR_materials_volume", "KHR_materials_ior", "KHR_materials_specular",
	"KHR_materials_clearcoat", "KHR_materials_sheen", "KHR_materials_iridescence", "KHR_materials_anisotropy",
	"KHR_materials_dispersion", "KHR_materials_diffuse_transmission", "KHR_materials_retroreflection",
];

// Those a stock material holds too.
const STOCK_EXTENSIONS: readonly string[] = ["KHR_materials_unlit", "KHR_materials_emissive_strength"];

export function textureTransformOf(info: JsonValue): Result<GltfTextureTransform, GltfError> {
	const extension: JsonValue = fieldOf(fieldOf(info, "extensions"), TRANSFORM);
	if (isNull(extension)) { return Result.ok(IDENTITY_TEXTURE_TRANSFORM); }
	if (extension.kind != JsonKind.Object) { return Result.err(GltfError.Unsupported); }
	let transform: GltfTextureTransform = IDENTITY_TEXTURE_TRANSFORM;
	const offset: JsonValue = fieldOf(extension, "offset");
	if (!isNull(offset)) {
		if (offset.kind != JsonKind.Array || countOf(offset) != 2) { return Result.err(GltfError.Unsupported); }
		transform.offsetU = try numberAt(offset, 0);
		transform.offsetV = try numberAt(offset, 1);
	}
	const rotation: JsonValue = fieldOf(extension, "rotation");
	if (!isNull(rotation)) { transform.rotation = try numberOf(rotation); }
	const scale: JsonValue = fieldOf(extension, "scale");
	if (!isNull(scale)) {
		if (scale.kind != JsonKind.Array || countOf(scale) != 2) { return Result.err(GltfError.Unsupported); }
		transform.scaleU = try numberAt(scale, 0);
		transform.scaleV = try numberAt(scale, 1);
	}
	return Result.ok(transform);
}

// The uv set a textureInfo reads, below 0 when it or its extension names no whole number from 0 up;
// KHR_texture_transform's texCoord overrides its own.
export function textureSetOf(info: JsonValue): int32 {
	const base: int32 = hasField(info, "texCoord") ? intValue(fieldOf(info, "texCoord")) : 0;
	const transform: JsonValue = fieldOf(fieldOf(info, "extensions"), TRANSFORM);
	return base >= 0 && hasField(transform, "texCoord") ? intValue(fieldOf(transform, "texCoord")) : base;
}

class PhysicalReader {
	physical: GltfPhysical;
	source: Readonly<PhysicalSource>;
	cause: string = "";
	// The last map asked for found every slot taken.
	full: boolean = false;

	constructor(source: Readonly<PhysicalSource>) {
		this.physical = defaultPhysical();
		this.source = source;
	}

	map(owner: JsonValue, name: string, role: MapRole): Result<void, GltfError> {
		if (!hasField(owner, name)) { return Result.ok(null); }
		const info: JsonValue = fieldOf(owner, name);
		if (info.kind != JsonKind.Object) { return Result.err(GltfError.Unsupported); }
		const texture: int32 = intField(info, "index", -1);
		if (texture < 0 || texture >= this.source.textureCount) { return Result.err(GltfError.BadReference); }
		const uvSet: int32 = textureSetOf(info);
		if (uvSet < 0) {
			this.cause = `${name} names a texCoord that is no whole number from 0 up`;
			return Result.err(GltfError.Unsupported);
		}
		if (uvSet > 1) {
			this.cause = `${name} reads TEXCOORD_${uvSet}, and a mesh carries TEXCOORD_0 and TEXCOORD_1`;
			return Result.err(GltfError.UnsupportedMaterial);
		}
		const transform: GltfTextureTransform = try textureTransformOf(info);
		this.physical.roles[role as int32] = try this.place(
			{ texture: texture, uvSet: uvSet, transform: transform }, role as int32, name,
		);
		return Result.ok(null);
	}

	private place(map: PhysicalMap, role: int32, name: string): Result<int32, GltfError> {
		const own: boolean = this.source.moved.roles.includes(role);
		for (let i = 0; i < this.physical.maps.length; i++) {
			if (own || this.physical.maps[i] != map || this.movesWith(i)) { continue; }
			return Result.ok(i);
		}
		const room: int32 = this.physical.transmits ? PHYSICAL_MAPS - 1 : PHYSICAL_MAPS;
		if ((this.physical.maps.length as int32) >= room) {
			this.full = true;
			this.cause = `${name} is one map more than the ${room} a fragment stage has room for`;
			return Result.err(GltfError.UnsupportedMaterial);
		}
		this.physical.maps.push(map);
		return Result.ok((this.physical.maps.length as int32) - 1);
	}

	private movesWith(at: int32): boolean {
		for (const role of this.source.moved.roles) {
			if (this.physical.roles[role] == at) { return true; }
		}
		return false;
	}

	core(material: JsonValue): Result<void, GltfError> {
		const pbr: JsonValue = fieldOf(material, "pbrMetallicRoughness");
		if (hasField(material, "pbrMetallicRoughness") && pbr.kind != JsonKind.Object) {
			return Result.err(GltfError.Unsupported);
		}
		const factor: JsonValue = fieldOf(pbr, "baseColorFactor");
		if (hasField(pbr, "baseColorFactor")) {
			if (factor.kind != JsonKind.Array || countOf(factor) != 4) { return Result.err(GltfError.Unsupported); }
			this.physical.baseColor = {
				x: try numberAt(factor, 0), y: try numberAt(factor, 1),
				z: try numberAt(factor, 2), w: try numberAt(factor, 3),
			};
		}
		this.physical.metallic = try rangedField(pbr, "metallicFactor", 1.0, 0.0, 1.0);
		this.physical.roughness = try rangedField(pbr, "roughnessFactor", 1.0, 0.0, 1.0);
		const _base = try this.map(pbr, "baseColorTexture", MapRole.Base);
		const _packed = try this.map(pbr, "metallicRoughnessTexture", MapRole.MetalRough);
		const normal: JsonValue = fieldOf(material, "normalTexture");
		if (hasField(normal, "scale")) { this.physical.normalScale = try numberOf(fieldOf(normal, "scale")); }
		const _normal = try this.map(material, "normalTexture", MapRole.Normal);
		this.physical.occlusionStrength =
			try rangedField(fieldOf(material, "occlusionTexture"), "strength", 1.0, 0.0, 1.0);
		const _occlusion = try this.map(material, "occlusionTexture", MapRole.Occlusion);
		this.physical.emissive = try vec3Field(material, "emissiveFactor", vec3(0.0, 0.0, 0.0));
		const strength: JsonValue =
			fieldOf(fieldOf(material, "extensions"), "KHR_materials_emissive_strength");
		this.physical.emissiveStrength =
			try rangedField(strength, "emissiveStrength", 1.0, 0.0, UNBOUNDED);
		const lit: Vec3 = this.physical.emissive;
		if (this.source.moved.moved || lit.x + lit.y + lit.z > 0.0) {
			const _emissive = try this.map(material, "emissiveTexture", MapRole.Emissive);
		}
		return Result.ok(null);
	}

	extension(name: string, e: JsonValue): Result<void, GltfError> {
		if (e.kind != JsonKind.Object) { return Result.err(GltfError.Unsupported); }
		return match (name) {
			"KHR_materials_transmission" => this.transmission(e),
			"KHR_materials_volume" => this.volume(e),
			"KHR_materials_ior" => this.ior(e),
			"KHR_materials_specular" => this.specular(e),
			"KHR_materials_clearcoat" => this.clearcoat(e),
			"KHR_materials_sheen" => this.sheen(e),
			"KHR_materials_iridescence" => this.iridescence(e),
			"KHR_materials_anisotropy" => this.anisotropy(e),
			"KHR_materials_dispersion" => this.dispersion(e),
			"KHR_materials_diffuse_transmission" => this.diffuseTransmission(e),
			_ => this.retroreflection(e),
		};
	}

	// An extension whose factor is 0 changes nothing and takes no map, unless a clip may raise it.
	private idle(factor: float32): boolean { return factor == 0.0 && !this.source.moved.moved; }

	private transmission(e: JsonValue): Result<void, GltfError> {
		this.physical.transmission = try rangedField(e, "transmissionFactor", 0.0, 0.0, 1.0);
		if (this.physical.transmission == 0.0 && !this.source.moved.transmission) { return Result.ok(null); }
		this.physical.transmits = true;
		if ((this.physical.maps.length as int32) >= PHYSICAL_MAPS) {
			this.full = true;
			this.cause = "the scene behind the material is one texture more than a fragment stage has room for";
			return Result.err(GltfError.UnsupportedMaterial);
		}
		return this.map(e, "transmissionTexture", MapRole.Transmission);
	}

	private volume(e: JsonValue): Result<void, GltfError> {
		this.physical.thickness = try rangedField(e, "thicknessFactor", 0.0, 0.0, UNBOUNDED);
		this.physical.attenuationDistance = try rangedField(e, "attenuationDistance", 0.0, 0.0, UNBOUNDED);
		if (hasField(e, "attenuationDistance") && this.physical.attenuationDistance == 0.0) {
			this.cause = "attenuationDistance is not above 0";
			return Result.err(GltfError.OutOfRange);
		}
		this.physical.attenuationColor = try vec3Field(e, "attenuationColor", vec3(1.0, 1.0, 1.0));
		if (this.idle(this.physical.thickness)) { return Result.ok(null); }
		return this.map(e, "thicknessTexture", MapRole.Thickness);
	}

	private ior(e: JsonValue): Result<void, GltfError> {
		const ior: float32 = try rangedField(e, "ior", 1.5, 0.0, UNBOUNDED);
		if (ior > 0.0 && ior < 1.0) {
			this.cause = `ior ${ior} is neither 0 nor 1 and up`;
			return Result.err(GltfError.OutOfRange);
		}
		this.physical.ior = ior;
		return Result.ok(null);
	}

	private specular(e: JsonValue): Result<void, GltfError> {
		this.physical.specular = try rangedField(e, "specularFactor", 1.0, 0.0, 1.0);
		this.physical.specularColor = try vec3Field(e, "specularColorFactor", vec3(1.0, 1.0, 1.0));
		const _strength = try this.map(e, "specularTexture", MapRole.Specular);
		return this.map(e, "specularColorTexture", MapRole.SpecularColor);
	}

	private clearcoat(e: JsonValue): Result<void, GltfError> {
		this.physical.clearcoat = try rangedField(e, "clearcoatFactor", 0.0, 0.0, 1.0);
		this.physical.clearcoatRoughness = try rangedField(e, "clearcoatRoughnessFactor", 0.0, 0.0, 1.0);
		if (this.idle(this.physical.clearcoat)) { return Result.ok(null); }
		const _coat = try this.map(e, "clearcoatTexture", MapRole.Clearcoat);
		const _rough = try this.map(e, "clearcoatRoughnessTexture", MapRole.ClearcoatRoughness);
		const normal: JsonValue = fieldOf(e, "clearcoatNormalTexture");
		if (hasField(normal, "scale")) {
			this.physical.clearcoatNormalScale = try numberOf(fieldOf(normal, "scale"));
		}
		return this.map(e, "clearcoatNormalTexture", MapRole.ClearcoatNormal);
	}

	private sheen(e: JsonValue): Result<void, GltfError> {
		const color: Vec3 = try vec3Field(e, "sheenColorFactor", vec3(0.0, 0.0, 0.0));
		this.physical.sheenColor = color;
		this.physical.sheenRoughness = try rangedField(e, "sheenRoughnessFactor", 0.0, 0.0, 1.0);
		if (this.idle(color.x + color.y + color.z)) { return Result.ok(null); }
		const _color = try this.map(e, "sheenColorTexture", MapRole.SheenColor);
		return this.map(e, "sheenRoughnessTexture", MapRole.SheenRoughness);
	}

	private iridescence(e: JsonValue): Result<void, GltfError> {
		this.physical.iridescence = try rangedField(e, "iridescenceFactor", 0.0, 0.0, 1.0);
		this.physical.iridescenceIor = try rangedField(e, "iridescenceIor", 1.3, 1.0, UNBOUNDED);
		this.physical.iridescenceThinnest =
			try rangedField(e, "iridescenceThicknessMinimum", 100.0, 0.0, UNBOUNDED);
		this.physical.iridescenceThickest =
			try rangedField(e, "iridescenceThicknessMaximum", 400.0, 0.0, UNBOUNDED);
		if (this.idle(this.physical.iridescence)) { return Result.ok(null); }
		const _factor = try this.map(e, "iridescenceTexture", MapRole.Iridescence);
		return this.map(e, "iridescenceThicknessTexture", MapRole.IridescenceThickness);
	}

	private anisotropy(e: JsonValue): Result<void, GltfError> {
		this.physical.anisotropy = try rangedField(e, "anisotropyStrength", 0.0, 0.0, 1.0);
		this.physical.anisotropyRotation = try rangedField(e, "anisotropyRotation", 0.0, -UNBOUNDED, UNBOUNDED);
		if (this.idle(this.physical.anisotropy)) { return Result.ok(null); }
		return this.map(e, "anisotropyTexture", MapRole.Anisotropy);
	}

	private dispersion(e: JsonValue): Result<void, GltfError> {
		this.physical.dispersion = try rangedField(e, "dispersion", 0.0, 0.0, UNBOUNDED);
		return Result.ok(null);
	}

	private diffuseTransmission(e: JsonValue): Result<void, GltfError> {
		this.physical.diffuseTransmission = try rangedField(e, "diffuseTransmissionFactor", 0.0, 0.0, 1.0);
		this.physical.diffuseTransmissionColor =
			try vec3Field(e, "diffuseTransmissionColorFactor", vec3(1.0, 1.0, 1.0));
		if (this.idle(this.physical.diffuseTransmission)) { return Result.ok(null); }
		const _factor = try this.map(e, "diffuseTransmissionTexture", MapRole.DiffuseTransmission);
		return this.map(e, "diffuseTransmissionColorTexture", MapRole.DiffuseTransmissionColor);
	}

	private retroreflection(e: JsonValue): Result<void, GltfError> {
		this.physical.retroreflectivity = try rangedField(e, "retroreflectionFactor", 0.0, 0.0, 1.0);
		if (this.idle(this.physical.retroreflectivity)) { return Result.ok(null); }
		return this.map(e, "retroreflectionTexture", MapRole.Retroreflection);
	}
}

export struct PhysicalRead {
	physical: GltfPhysical;
	// The extensions the material names and is not drawn with.
	undrawn: Vec<string>;
}

// An extension whose maps find no slot left is left out whole and named, or refused when the file
// requires it.
export function readPhysical(
	material: JsonValue, source: Readonly<PhysicalSource>, ref cause: string,
): Result<PhysicalRead, GltfError> {
	const reader = new PhysicalReader(source);
	let undrawn: Vec<string> = [];
	const core = reader.core(material);
	if (!core.ok) { cause = reader.cause; return Result.err(core.error); }
	const extensions: JsonValue = fieldOf(material, "extensions");
	for (const name of PHYSICAL_EXTENSIONS) {
		if (!hasField(extensions, name)) { continue; }
		const before: GltfPhysical = reader.physical;
		reader.full = false;
		const read = reader.extension(name, fieldOf(extensions, name));
		if (read.ok) { continue; }
		if (!reader.full || source.required.includes(name)) { cause = reader.cause; return Result.err(read.error); }
		reader.physical = before;
		undrawn.push(name);
	}
	for (const name of undrawnOf(material, true)) { undrawn.push(name); }
	return Result.ok({ physical: reader.physical, undrawn: move undrawn });
}

const CORE_MAPS: readonly string[] = ["normalTexture", "occlusionTexture", "emissiveTexture"];
const PBR_MAPS: readonly string[] = ["baseColorTexture", "metallicRoughnessTexture"];

// The extensions of `material` and of its core maps neither a stock material nor, with `physical`, a
// GltfPhysical holds.
export function undrawnOf(material: JsonValue, physical: boolean): Vec<string> {
	let names: Vec<string> = [];
	for (const name of extensionNames(material)) {
		if (STOCK_EXTENSIONS.includes(name) || (physical && PHYSICAL_EXTENSIONS.includes(name))) { continue; }
		names.push(name);
	}
	const pbr: JsonValue = fieldOf(material, "pbrMetallicRoughness");
	for (const map of CORE_MAPS) { addUndrawnOfMap(fieldOf(material, map), names); }
	for (const map of PBR_MAPS) { addUndrawnOfMap(fieldOf(pbr, map), names); }
	return names;
}

function addUndrawnOfMap(info: JsonValue, ref names: Vec<string>): void {
	for (const name of extensionNames(info)) {
		if (name != TRANSFORM && !names.includes(name)) { names.push(name); }
	}
}

function extensionNames(owner: JsonValue): string[] {
	const extensions: JsonValue = fieldOf(owner, "extensions");
	return extensions === null || extensions.kind != JsonKind.Object ? [] : extensions.keys;
}

// Whether the stock pbr key draws the material whole: no extension moves it off its defaults, the
// normal map is unscaled, and its maps share one transform and read TEXCOORD_0, occlusion either set.
export function fitsStock(physical: Readonly<GltfPhysical>): boolean {
	const tint: Vec3 = physical.specularColor;
	const sheen: Vec3 = physical.sheenColor;
	if (physical.transmits || physical.diffuseTransmission > 0.0 || physical.clearcoat > 0.0 ||
		physical.iridescence > 0.0 || physical.anisotropy > 0.0 || physical.retroreflectivity > 0.0 ||
		sheen.x + sheen.y + sheen.z > 0.0 || physical.ior != 1.5 || physical.specular != 1.0 ||
		tint.x != 1.0 || tint.y != 1.0 || tint.z != 1.0 || physical.normalScale != 1.0) {
		return false;
	}
	for (let role = 0; role < physical.roles.length; role++) {
		const at: int32 = physical.roles[role];
		if (at == NO_MAP) { continue; }
		if (role > (MapRole.Emissive as int32)) { return false; }
		if (physical.maps[at].uvSet != 0 && role != (MapRole.Occlusion as int32)) { return false; }
		if (physical.maps[at].transform != physical.maps[0].transform) { return false; }
	}
	return true;
}
