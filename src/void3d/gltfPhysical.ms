// A material as physicalMaterial.ms draws it: every factor of glTF's material and of the KHR_materials
// extensions, and the maps its roles read. Data only, so it crosses from the pool with the document.

import { Vec3, Vec4, vec3, vec4 } from "../math/math3d";

// KHR_texture_transform's properties as the file states them; identity is the extension's defaults.
export struct GltfTextureTransform {
	offsetU: float32;
	offsetV: float32;
	rotation: float32;
	scaleU: float32;
	scaleV: float32;
}

export const IDENTITY_TEXTURE_TRANSFORM: GltfTextureTransform = {
	offsetU: 0.0, offsetV: 0.0, rotation: 0.0, scaleU: 1.0, scaleV: 1.0,
};

// In the order PhysicalParams' `rolesN` hold them, four to a vector.
export enum MapRole {
	Base,
	MetalRough,
	Normal,
	Occlusion,
	Emissive,
	Clearcoat,
	ClearcoatRoughness,
	ClearcoatNormal,
	SheenColor,
	SheenRoughness,
	Specular,
	SpecularColor,
	Transmission,
	Thickness,
	Iridescence,
	IridescenceThickness,
	Anisotropy,
	DiffuseTransmission,
	DiffuseTransmissionColor,
	Retroreflection,
}

export const MAP_ROLES: int32 = 20;

// A fragment stage has 16 textures, 9 of them the scene's: the maps get the other 7, and a material
// with transmission gives the last to the copy of the scene it looks through.
export const PHYSICAL_MAPS: int32 = 7;

export const NO_MAP: int32 = -1;

// A texture under one UV transform, read by every role that names both.
export struct PhysicalMap {
	texture: int32;
	uvSet: int32;
	transform: GltfTextureTransform;
}

export struct GltfPhysical {
	baseColor: Vec4;
	metallic: float32;
	roughness: float32;
	occlusionStrength: float32;
	alphaCutoff: float32;
	emissive: Vec3;
	emissiveStrength: float32;
	normalScale: float32;
	ior: float32;
	specular: float32;
	specularColor: Vec3;
	clearcoat: float32;
	clearcoatRoughness: float32;
	clearcoatNormalScale: float32;
	sheenColor: Vec3;
	sheenRoughness: float32;
	iridescence: float32;
	iridescenceIor: float32;
	iridescenceThinnest: float32;
	iridescenceThickest: float32;
	anisotropy: float32;
	anisotropyRotation: float32;
	transmission: float32;
	thickness: float32;
	// 0 for the infinite distance the extension defaults to.
	attenuationDistance: float32;
	attenuationColor: Vec3;
	dispersion: float32;
	diffuseTransmission: float32;
	diffuseTransmissionColor: Vec3;
	retroreflectivity: float32;
	// Whether it shows what lies behind it: its transmission is above 0, or a clip may raise it.
	transmits: boolean;
	// The document's 1x1 white texture, which a slot no map takes reads.
	white: int32;
	maps: Vec<PhysicalMap>;
	// By MapRole, the index into `maps`, or NO_MAP.
	roles: Vec<int32>;
}

// Every factor at the default the format gives it, and no map.
export function defaultPhysical(): GltfPhysical {
	let roles: Vec<int32> = [];
	for (let i = 0; i < MAP_ROLES; i++) { roles.push(NO_MAP); }
	return {
		baseColor: vec4(1.0, 1.0, 1.0, 1.0), metallic: 1.0, roughness: 1.0, occlusionStrength: 1.0,
		alphaCutoff: 0.0, emissive: vec3(0.0, 0.0, 0.0), emissiveStrength: 1.0, normalScale: 1.0, ior: 1.5,
		specular: 1.0, specularColor: vec3(1.0, 1.0, 1.0),
		clearcoat: 0.0, clearcoatRoughness: 0.0, clearcoatNormalScale: 1.0,
		sheenColor: vec3(0.0, 0.0, 0.0), sheenRoughness: 0.0,
		iridescence: 0.0, iridescenceIor: 1.3, iridescenceThinnest: 100.0, iridescenceThickest: 400.0,
		anisotropy: 0.0, anisotropyRotation: 0.0,
		transmission: 0.0, thickness: 0.0, attenuationDistance: 0.0, attenuationColor: vec3(1.0, 1.0, 1.0),
		dispersion: 0.0, diffuseTransmission: 0.0, diffuseTransmissionColor: vec3(1.0, 1.0, 1.0),
		retroreflectivity: 0.0, transmits: false, white: -1, maps: [], roles: move roles,
	};
}

export function readsUvSet(this physical: Readonly<GltfPhysical>, set: int32): boolean {
	for (const map of physical.maps) { if (map.uvSet == set) { return true; } }
	return false;
}

// Whether the role's texels are colour, stored gamma-encoded, rather than data.
export function holdsColour(role: MapRole): boolean {
	return role == MapRole.Base || role == MapRole.Emissive || role == MapRole.SheenColor ||
		role == MapRole.SpecularColor || role == MapRole.DiffuseTransmissionColor;
}

// What KHR_animation_pointer can move of a material.
export enum PhysicalField {
	BaseColor,
	Metallic,
	Roughness,
	OcclusionStrength,
	AlphaCutoff,
	Emissive,
	EmissiveStrength,
	NormalScale,
	Ior,
	Specular,
	SpecularColor,
	Clearcoat,
	ClearcoatRoughness,
	ClearcoatNormalScale,
	SheenColor,
	SheenRoughness,
	Iridescence,
	IridescenceIor,
	IridescenceThinnest,
	IridescenceThickest,
	Anisotropy,
	AnisotropyRotation,
	Transmission,
	Thickness,
	AttenuationDistance,
	AttenuationColor,
	Dispersion,
	DiffuseTransmission,
	DiffuseTransmissionColor,
	Retroreflectivity,
}

// How many numbers the field holds.
export function width(this field: PhysicalField): int32 {
	return match (field) {
		PhysicalField.BaseColor => 4,
		PhysicalField.Emissive | PhysicalField.SpecularColor | PhysicalField.SheenColor |
			PhysicalField.AttenuationColor | PhysicalField.DiffuseTransmissionColor => 3,
		_ => 1,
	};
}

// `values` holds the field's width.
export function setField(
	ref physical: GltfPhysical, field: PhysicalField, values: Readonly<Span<float32>>,
): void {
	const first: float32 = values[0];
	const color: Vec3 = field.width() < 3 ? vec3(0.0, 0.0, 0.0) : vec3(first, values[1], values[2]);
	match (field) {
		PhysicalField.BaseColor => { physical.baseColor = vec4(first, values[1], values[2], values[3]); },
		PhysicalField.Metallic => { physical.metallic = first; },
		PhysicalField.Roughness => { physical.roughness = first; },
		PhysicalField.OcclusionStrength => { physical.occlusionStrength = first; },
		PhysicalField.AlphaCutoff => { physical.alphaCutoff = first; },
		PhysicalField.Emissive => { physical.emissive = color; },
		PhysicalField.EmissiveStrength => { physical.emissiveStrength = first; },
		PhysicalField.NormalScale => { physical.normalScale = first; },
		PhysicalField.Ior => { physical.ior = first; },
		PhysicalField.Specular => { physical.specular = first; },
		PhysicalField.SpecularColor => { physical.specularColor = color; },
		PhysicalField.Clearcoat => { physical.clearcoat = first; },
		PhysicalField.ClearcoatRoughness => { physical.clearcoatRoughness = first; },
		PhysicalField.ClearcoatNormalScale => { physical.clearcoatNormalScale = first; },
		PhysicalField.SheenColor => { physical.sheenColor = color; },
		PhysicalField.SheenRoughness => { physical.sheenRoughness = first; },
		PhysicalField.Iridescence => { physical.iridescence = first; },
		PhysicalField.IridescenceIor => { physical.iridescenceIor = first; },
		PhysicalField.IridescenceThinnest => { physical.iridescenceThinnest = first; },
		PhysicalField.IridescenceThickest => { physical.iridescenceThickest = first; },
		PhysicalField.Anisotropy => { physical.anisotropy = first; },
		PhysicalField.AnisotropyRotation => { physical.anisotropyRotation = first; },
		PhysicalField.Transmission => { physical.transmission = first; },
		PhysicalField.Thickness => { physical.thickness = first; },
		PhysicalField.AttenuationDistance => { physical.attenuationDistance = Number.isFinite(first) ? first : 0.0; },
		PhysicalField.AttenuationColor => { physical.attenuationColor = color; },
		PhysicalField.Dispersion => { physical.dispersion = first; },
		PhysicalField.DiffuseTransmission => { physical.diffuseTransmission = first; },
		PhysicalField.DiffuseTransmissionColor => { physical.diffuseTransmissionColor = color; },
		PhysicalField.Retroreflectivity => { physical.retroreflectivity = first; },
	};
}

// What setField would write to change nothing, the infinite distance as Infinity.
export function readField(physical: Readonly<GltfPhysical>, field: PhysicalField): Vec4 {
	return match (field) {
		PhysicalField.BaseColor => physical.baseColor,
		PhysicalField.Metallic => single(physical.metallic),
		PhysicalField.Roughness => single(physical.roughness),
		PhysicalField.OcclusionStrength => single(physical.occlusionStrength),
		PhysicalField.AlphaCutoff => single(physical.alphaCutoff),
		PhysicalField.Emissive => triple(physical.emissive),
		PhysicalField.EmissiveStrength => single(physical.emissiveStrength),
		PhysicalField.NormalScale => single(physical.normalScale),
		PhysicalField.Ior => single(physical.ior),
		PhysicalField.Specular => single(physical.specular),
		PhysicalField.SpecularColor => triple(physical.specularColor),
		PhysicalField.Clearcoat => single(physical.clearcoat),
		PhysicalField.ClearcoatRoughness => single(physical.clearcoatRoughness),
		PhysicalField.ClearcoatNormalScale => single(physical.clearcoatNormalScale),
		PhysicalField.SheenColor => triple(physical.sheenColor),
		PhysicalField.SheenRoughness => single(physical.sheenRoughness),
		PhysicalField.Iridescence => single(physical.iridescence),
		PhysicalField.IridescenceIor => single(physical.iridescenceIor),
		PhysicalField.IridescenceThinnest => single(physical.iridescenceThinnest),
		PhysicalField.IridescenceThickest => single(physical.iridescenceThickest),
		PhysicalField.Anisotropy => single(physical.anisotropy),
		PhysicalField.AnisotropyRotation => single(physical.anisotropyRotation),
		PhysicalField.Transmission => single(physical.transmission),
		PhysicalField.Thickness => single(physical.thickness),
		PhysicalField.AttenuationDistance =>
			single(physical.attenuationDistance > 0.0 ? physical.attenuationDistance : (Infinity as float32)),
		PhysicalField.AttenuationColor => triple(physical.attenuationColor),
		PhysicalField.Dispersion => single(physical.dispersion),
		PhysicalField.DiffuseTransmission => single(physical.diffuseTransmission),
		PhysicalField.DiffuseTransmissionColor => triple(physical.diffuseTransmissionColor),
		PhysicalField.Retroreflectivity => single(physical.retroreflectivity),
	};
}

function single(value: float32): Vec4 { return vec4(value, 0.0, 0.0, 0.0); }

function triple(value: Vec3): Vec4 { return vec4(value.x, value.y, value.z, 0.0); }

// The transform the maps of `role` lie under, each number as KHR_texture_transform names it.
export enum TransformPart {
	Offset,
	Rotation,
	Scale,
}

export function setTransformPart(
	ref physical: GltfPhysical, role: int32, part: TransformPart, values: Readonly<Span<float32>>,
): void {
	const at: int32 = physical.roles[role];
	if (at == NO_MAP) { return; }
	match (part) {
		TransformPart.Offset => {
			physical.maps[at].transform.offsetU = values[0];
			physical.maps[at].transform.offsetV = values[1];
		},
		TransformPart.Rotation => { physical.maps[at].transform.rotation = values[0]; },
		TransformPart.Scale => {
			physical.maps[at].transform.scaleU = values[0];
			physical.maps[at].transform.scaleV = values[1];
		},
	};
}

export function readTransformPart(physical: Readonly<GltfPhysical>, role: int32, part: TransformPart): Vec4 {
	const at: int32 = physical.roles[role];
	if (at == NO_MAP) { return single(0.0); }
	const transform = physical.maps[at].transform;
	return match (part) {
		TransformPart.Offset => vec4(transform.offsetU, transform.offsetV, 0.0, 0.0),
		TransformPart.Rotation => single(transform.rotation),
		TransformPart.Scale => vec4(transform.scaleU, transform.scaleV, 0.0, 0.0),
	};
}

let physicalOn: boolean = false;

export function turnPhysical(on: boolean): void { physicalOn = on; }

export function readsPhysical(): boolean { return physicalOn; }

export const PHYSICAL_CAUSE = "call usePhysicalMaterials() from src/void3d/physicalMaterial before loading " +
	"this file, and load it with GltfMaterialImport.Pbr";
