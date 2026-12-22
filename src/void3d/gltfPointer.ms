// KHR_animation_pointer: a channel that names a property of the document instead of a node's own
// transform. three.js 61de141 reads none; the property names are the glTF object model's, as Babylon
// dafb8b0 maps them (packages/dev/loaders/src/glTF/2.0/Extensions/objectModelMapping.ts).

import { GltfWeightCurve } from "./gltfCurve";
import { MapRole, PhysicalField, TransformPart, width } from "./gltfPhysical";

export enum GltfPointerKind {
	Material,
	Map,
	Light,
	NodeVisible,
}

export enum GltfLightField {
	Color,
	Intensity,
	Range,
	InnerCone,
	OuterCone,
}

// `index` is the material, light or node; `field` a PhysicalField, a GltfLightField or a MapRole, the
// last with the `part` of its transform.
export struct GltfPointer {
	kind: GltfPointerKind;
	index: int32;
	field: int32;
	part: TransformPart;
}

export struct GltfPointerTrack {
	pointer: GltfPointer;
	curve: Readonly<GltfWeightCurve>;
}

struct NamedField { path: string; field: PhysicalField; }
struct NamedMap { path: string; role: MapRole; }

const FIELDS: readonly NamedField[] = [
	{ path: "pbrMetallicRoughness/baseColorFactor", field: PhysicalField.BaseColor },
	{ path: "pbrMetallicRoughness/metallicFactor", field: PhysicalField.Metallic },
	{ path: "pbrMetallicRoughness/roughnessFactor", field: PhysicalField.Roughness },
	{ path: "occlusionTexture/strength", field: PhysicalField.OcclusionStrength },
	{ path: "alphaCutoff", field: PhysicalField.AlphaCutoff },
	{ path: "emissiveFactor", field: PhysicalField.Emissive },
	{ path: "normalTexture/scale", field: PhysicalField.NormalScale },
	{ path: "extensions/KHR_materials_emissive_strength/emissiveStrength", field: PhysicalField.EmissiveStrength },
	{ path: "extensions/KHR_materials_ior/ior", field: PhysicalField.Ior },
	{ path: "extensions/KHR_materials_specular/specularFactor", field: PhysicalField.Specular },
	{ path: "extensions/KHR_materials_specular/specularColorFactor", field: PhysicalField.SpecularColor },
	{ path: "extensions/KHR_materials_clearcoat/clearcoatFactor", field: PhysicalField.Clearcoat },
	{ path: "extensions/KHR_materials_clearcoat/clearcoatRoughnessFactor", field: PhysicalField.ClearcoatRoughness },
	{
		path: "extensions/KHR_materials_clearcoat/clearcoatNormalTexture/scale",
		field: PhysicalField.ClearcoatNormalScale,
	},
	{ path: "extensions/KHR_materials_sheen/sheenColorFactor", field: PhysicalField.SheenColor },
	{ path: "extensions/KHR_materials_sheen/sheenRoughnessFactor", field: PhysicalField.SheenRoughness },
	{ path: "extensions/KHR_materials_iridescence/iridescenceFactor", field: PhysicalField.Iridescence },
	{ path: "extensions/KHR_materials_iridescence/iridescenceIor", field: PhysicalField.IridescenceIor },
	{
		path: "extensions/KHR_materials_iridescence/iridescenceThicknessMinimum",
		field: PhysicalField.IridescenceThinnest,
	},
	{
		path: "extensions/KHR_materials_iridescence/iridescenceThicknessMaximum",
		field: PhysicalField.IridescenceThickest,
	},
	{ path: "extensions/KHR_materials_anisotropy/anisotropyStrength", field: PhysicalField.Anisotropy },
	{ path: "extensions/KHR_materials_anisotropy/anisotropyRotation", field: PhysicalField.AnisotropyRotation },
	{ path: "extensions/KHR_materials_transmission/transmissionFactor", field: PhysicalField.Transmission },
	{ path: "extensions/KHR_materials_volume/thicknessFactor", field: PhysicalField.Thickness },
	{ path: "extensions/KHR_materials_volume/attenuationDistance", field: PhysicalField.AttenuationDistance },
	{ path: "extensions/KHR_materials_volume/attenuationColor", field: PhysicalField.AttenuationColor },
	{ path: "extensions/KHR_materials_dispersion/dispersion", field: PhysicalField.Dispersion },
	{
		path: "extensions/KHR_materials_diffuse_transmission/diffuseTransmissionFactor",
		field: PhysicalField.DiffuseTransmission,
	},
	{
		path: "extensions/KHR_materials_diffuse_transmission/diffuseTransmissionColorFactor",
		field: PhysicalField.DiffuseTransmissionColor,
	},
	{
		path: "extensions/KHR_materials_retroreflection/retroreflectionFactor",
		field: PhysicalField.Retroreflectivity,
	},
];

const MAPS: readonly NamedMap[] = [
	{ path: "pbrMetallicRoughness/baseColorTexture", role: MapRole.Base },
	{ path: "pbrMetallicRoughness/metallicRoughnessTexture", role: MapRole.MetalRough },
	{ path: "normalTexture", role: MapRole.Normal },
	{ path: "occlusionTexture", role: MapRole.Occlusion },
	{ path: "emissiveTexture", role: MapRole.Emissive },
	{ path: "extensions/KHR_materials_clearcoat/clearcoatTexture", role: MapRole.Clearcoat },
	{ path: "extensions/KHR_materials_clearcoat/clearcoatRoughnessTexture", role: MapRole.ClearcoatRoughness },
	{ path: "extensions/KHR_materials_clearcoat/clearcoatNormalTexture", role: MapRole.ClearcoatNormal },
	{ path: "extensions/KHR_materials_sheen/sheenColorTexture", role: MapRole.SheenColor },
	{ path: "extensions/KHR_materials_sheen/sheenRoughnessTexture", role: MapRole.SheenRoughness },
	{ path: "extensions/KHR_materials_specular/specularTexture", role: MapRole.Specular },
	{ path: "extensions/KHR_materials_specular/specularColorTexture", role: MapRole.SpecularColor },
	{ path: "extensions/KHR_materials_transmission/transmissionTexture", role: MapRole.Transmission },
	{ path: "extensions/KHR_materials_volume/thicknessTexture", role: MapRole.Thickness },
	{ path: "extensions/KHR_materials_iridescence/iridescenceTexture", role: MapRole.Iridescence },
	{
		path: "extensions/KHR_materials_iridescence/iridescenceThicknessTexture",
		role: MapRole.IridescenceThickness,
	},
	{ path: "extensions/KHR_materials_anisotropy/anisotropyTexture", role: MapRole.Anisotropy },
	{
		path: "extensions/KHR_materials_diffuse_transmission/diffuseTransmissionTexture",
		role: MapRole.DiffuseTransmission,
	},
	{
		path: "extensions/KHR_materials_diffuse_transmission/diffuseTransmissionColorTexture",
		role: MapRole.DiffuseTransmissionColor,
	},
	{ path: "extensions/KHR_materials_retroreflection/retroreflectionTexture", role: MapRole.Retroreflection },
];

const TRANSFORM = "/extensions/KHR_texture_transform/";
const LIGHTS = "/extensions/KHR_lights_punctual/lights/";
const VISIBLE = "/extensions/KHR_node_visibility/visible";

struct Rest { index: int32; path: string; }

// "3/alphaCutoff" as index 3 and "alphaCutoff".
function indexed(text: string): Rest | null {
	const slash: int32 = text.indexOf("/") as int32;
	if (slash < 1 || slash > 9) { return null; }
	let index: int32 = 0;
	for (let i = 0; i < slash; i++) {
		const digit: int32 = (text.charCodeAt(i) as int32) - 48;
		if (digit < 0 || digit > 9) { return null; }
		index = index * 10 + digit;
	}
	return { index: index, path: text.substring(slash + 1) };
}

function materialPointer(at: Rest): GltfPointer | null {
	for (const named of FIELDS) {
		if (named.path != at.path) { continue; }
		return {
			kind: GltfPointerKind.Material, index: at.index, field: named.field as int32, part: TransformPart.Offset,
		};
	}
	const cut: int32 = at.path.indexOf(TRANSFORM) as int32;
	if (cut < 0) { return null; }
	const part: TransformPart | null = match (at.path.substring(cut + (TRANSFORM.length as int32))) {
		"offset" => TransformPart.Offset,
		"rotation" => TransformPart.Rotation,
		"scale" => TransformPart.Scale,
		_ => null,
	};
	if (part === null) { return null; }
	const texture: string = at.path.substring(0, cut);
	for (const named of MAPS) {
		if (named.path != texture) { continue; }
		return { kind: GltfPointerKind.Map, index: at.index, field: named.role as int32, part: part };
	}
	return null;
}

function lightPointer(at: Rest): GltfPointer | null {
	const field: GltfLightField | null = match (at.path) {
		"color" => GltfLightField.Color,
		"intensity" => GltfLightField.Intensity,
		"range" => GltfLightField.Range,
		"spot/innerConeAngle" => GltfLightField.InnerCone,
		"spot/outerConeAngle" => GltfLightField.OuterCone,
		_ => null,
	};
	if (field === null) { return null; }
	return { kind: GltfPointerKind.Light, index: at.index, field: field as int32, part: TransformPart.Offset };
}

// The property `pointer` names, or null for one Void does not move.
export function pointerOf(pointer: string): GltfPointer | null {
	if (pointer.startsWith("/materials/")) {
		const at = indexed(pointer.substring(11));
		return at === null ? null : materialPointer(at);
	}
	if (pointer.startsWith(LIGHTS)) {
		const at = indexed(pointer.substring(LIGHTS.length as int32));
		return at === null ? null : lightPointer(at);
	}
	if (pointer.startsWith("/nodes/") && pointer.endsWith(VISIBLE)) {
		const at = indexed(pointer.substring(7));
		if (at === null || "/" + at.path != VISIBLE) { return null; }
		return { kind: GltfPointerKind.NodeVisible, index: at.index, field: 0, part: TransformPart.Offset };
	}
	return null;
}

export struct NodePointer { node: int32; path: string; }

// "/nodes/2/rotation": the channel a node target would write, which the extension says is the same.
export function nodePointerOf(pointer: string): NodePointer | null {
	if (!pointer.startsWith("/nodes/")) { return null; }
	const at = indexed(pointer.substring(7));
	if (at === null) { return null; }
	const known: boolean = at.path == "translation" || at.path == "rotation" || at.path == "scale" || at.path == "weights";
	return known ? { node: at.index, path: at.path } : null;
}

export function componentsOf(this pointer: GltfPointer): int32 {
	return match (pointer.kind) {
		GltfPointerKind.Material => (pointer.field as PhysicalField).width(),
		GltfPointerKind.Map => pointer.part == TransformPart.Rotation ? 1 : 2,
		GltfPointerKind.Light => pointer.field == (GltfLightField.Color as int32) ? 3 : 1,
		GltfPointerKind.NodeVisible => 1,
	};
}
