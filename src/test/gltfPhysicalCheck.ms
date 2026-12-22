import {
	GltfData, GltfDiagnostic, GltfError, GltfMaterial, GltfMaterialImport, loadGltfDetailed,
} from "../void3d/gltf";
import { MAP_ROLES, MapRole, NO_MAP, PHYSICAL_MAPS } from "../void3d/gltfPhysical";
import { gltfProgramOf } from "../void3d/gltfScene";
import { castIn, declares } from "../void3d/gpu3d";
import { LIT_TEXTURED_VERTEX_STRIDE } from "../void3d/meshData";
import { GltfParts, QUAD_ATTRIBUTES, quadParts } from "./gltfPartsHelpers";
import { approx } from "./helpers";

const TEXTURES: int32 = 12;
// After a vertex's position and normal.
const UV_AT: int32 = 6;

function read(
	material: string, required: string = "", materials: GltfMaterialImport = GltfMaterialImport.Physical,
): Result<GltfData, GltfDiagnostic> {
	const parts: GltfParts = quadParts();
	const textures: string = parts.textures(TEXTURES);
	const needs: string = required == "" ? "" : `"extensionsRequired":["${required}"],`;
	const document: string = parts.document(needs + textures + `,"materials":[${material}],` +
		`"meshes":[{"primitives":[{${QUAD_ATTRIBUTES},"material":0}]}],"nodes":[{"mesh":0}],"scenes":[{"nodes":[0]}]`);
	return loadGltfDetailed(document, parts.bytes, "quad.gltf", materials);
}

test "a material a stock key draws whole stays a stock one under the Physical import" {
	for (const material of [
		"{}",
		'{"pbrMetallicRoughness":{"baseColorTexture":{"index":0},"roughnessFactor":0.5}}',
		'{"extensions":{"KHR_materials_clearcoat":{},"KHR_materials_sheen":{},"KHR_materials_ior":{"ior":1.5}}}',
		'{"extensions":{"KHR_materials_transmission":{"transmissionTexture":{"index":0}}}}',
	]) {
		const result = read(material);
		assert result.ok;
		if (!result.ok) { continue; }
		assert result.value.materials[0].physical === null;
		assert result.value.materials[0].undrawn.length == 0;
	}
}

test "every factor of the material extensions is read, with the extension's defaults for the rest" {
	const result = read('{"alphaMode":"MASK","alphaCutoff":0.25,"emissiveFactor":[1.0,0.5,0.0],"extensions":{' +
		'"KHR_materials_emissive_strength":{"emissiveStrength":4.0},"KHR_materials_ior":{"ior":1.75},' +
		'"KHR_materials_specular":{"specularFactor":0.5,"specularColorFactor":[1.0,2.0,0.5]},' +
		'"KHR_materials_clearcoat":{"clearcoatFactor":0.75,"clearcoatRoughnessFactor":0.1},' +
		'"KHR_materials_sheen":{"sheenColorFactor":[0.1,0.2,0.3],"sheenRoughnessFactor":0.4},' +
		'"KHR_materials_iridescence":{"iridescenceFactor":0.9},' +
		'"KHR_materials_anisotropy":{"anisotropyStrength":0.6,"anisotropyRotation":1.5},' +
		'"KHR_materials_transmission":{"transmissionFactor":0.8},' +
		'"KHR_materials_volume":{"thicknessFactor":2.0,"attenuationDistance":0.5,"attenuationColor":[0.5,1.0,1.0]},' +
		'"KHR_materials_dispersion":{"dispersion":0.3},' +
		'"KHR_materials_diffuse_transmission":{"diffuseTransmissionFactor":0.2}}}');
	assert result.ok;
	if (!result.ok) { return; }
	const material: GltfMaterial = result.value.materials[0];
	const p = material.physical;
	assert p !== null && material.undrawn.length == 0;
	if (p === null) { return; }
	assert approx(p.alphaCutoff, 0.25) && approx(p.emissive.y, 0.5) && approx(p.emissiveStrength, 4.0);
	assert approx(p.ior, 1.75) && approx(p.specular, 0.5) && approx(p.specularColor.y, 2.0);
	assert approx(p.clearcoat, 0.75) && approx(p.clearcoatRoughness, 0.1) && approx(p.clearcoatNormalScale, 1.0);
	assert approx(p.sheenColor.z, 0.3) && approx(p.sheenRoughness, 0.4);
	assert approx(p.iridescence, 0.9) && approx(p.iridescenceIor, 1.3);
	assert approx(p.iridescenceThinnest, 100.0) && approx(p.iridescenceThickest, 400.0);
	assert approx(p.anisotropy, 0.6) && approx(p.anisotropyRotation, 1.5);
	assert p.transmits && approx(p.transmission, 0.8);
	assert approx(p.thickness, 2.0) && approx(p.attenuationDistance, 0.5) && approx(p.attenuationColor.x, 0.5);
	assert approx(p.dispersion, 0.3) && approx(p.diffuseTransmission, 0.2) && p.maps.length == 0;
	const mesh = result.value.meshes[0];
	assert mesh.hasUvs && mesh.hasTangents && mesh.hasUvB;
	const key = gltfProgramOf(material);
	assert key.cutout && key.pbrMaps && key.normalMap && key.occlusionUvB && declares(key) && castIn(key).ok;
}

const MOVED = ',"extensions":{"KHR_texture_transform":{"offset":[0.25,0.5],"rotation":1.0,"scale":[2.0,3.0]}}';

test "each map keeps its own transform and uv set, and two roles of one map share a slot" {
	const result = read('{"normalTexture":{"index":2,"scale":0.5},"occlusionTexture":{"index":1,"texCoord":1},' +
		'"pbrMetallicRoughness":{"baseColorTexture":{"index":0' + MOVED + '},' +
		'"metallicRoughnessTexture":{"index":1,"texCoord":1}}}');
	assert result.ok;
	if (!result.ok) { return; }
	const p = result.value.materials[0].physical;
	assert p !== null && p.maps.length == 3 && approx(p.normalScale, 0.5);
	if (p === null) { return; }
	const base = p.maps[p.roles[MapRole.Base as int32]];
	assert base.texture == 0 && base.uvSet == 0 && p.roles[MapRole.Base as int32] == 0;
	assert approx(base.transform.offsetV, 0.5) && approx(base.transform.rotation, 1.0) && approx(base.transform.scaleV, 3.0);
	assert p.roles[MapRole.MetalRough as int32] == p.roles[MapRole.Occlusion as int32];
	assert p.maps[p.roles[MapRole.Occlusion as int32]].uvSet == 1;
	assert p.roles[MapRole.Emissive as int32] == NO_MAP && p.roles.length == MAP_ROLES;
}

function clearcoatAnd(more: string): string {
	return '{"normalTexture":{"index":0},"occlusionTexture":{"index":1},"emissiveFactor":[1,1,1],' +
		'"emissiveTexture":{"index":2},"pbrMetallicRoughness":{"baseColorTexture":{"index":3},' +
		'"metallicRoughnessTexture":{"index":4}},"extensions":{"KHR_materials_sheen":{"sheenColorFactor":[1,1,1],' +
		'"sheenColorTexture":{"index":5},"sheenRoughnessTexture":{"index":6}}' + more + "}}";
}

test "an extension whose maps find no slot is left out whole and named, or refused when required" {
	const film = ',"KHR_materials_iridescence":{"iridescenceFactor":1.0,"iridescenceTexture":{"index":7}}';
	const full = read(clearcoatAnd(""));
	assert full.ok && full.value.materials[0].undrawn.length == 0;
	const over = read(clearcoatAnd(film));
	assert over.ok;
	if (!over.ok) { return; }
	const p = over.value.materials[0].physical;
	assert p !== null && p.maps.length == PHYSICAL_MAPS && p.iridescence == 0.0;
	assert over.value.materials[0].undrawn.join(",") == "KHR_materials_iridescence";
	const required = read(clearcoatAnd(film), "KHR_materials_iridescence");
	assert !required.ok && required.error.code == GltfError.UnsupportedMaterial;
	assert !required.ok && required.error.describe().includes("iridescenceTexture");
}

test "the Pbr import draws without an optional extension and names it, and says what a required one needs" {
	const glass = '{"extensions":{"KHR_materials_transmission":{"transmissionFactor":1.0}}}';
	const optional = read(glass, "", GltfMaterialImport.Pbr);
	assert optional.ok;
	if (optional.ok) {
		assert optional.value.materials[0].physical === null;
		assert optional.value.materials[0].undrawn.join(",") == "KHR_materials_transmission";
	}
	const required = read(glass, "KHR_materials_transmission", GltfMaterialImport.Pbr);
	assert !required.ok && required.error.describe().includes("usePhysicalMaterials()");
	const scaled = read('{"normalTexture":{"index":0,"scale":0.5}}', "", GltfMaterialImport.Pbr);
	assert !scaled.ok && scaled.error.describe().includes("usePhysicalMaterials()");
	assert read('{"normalTexture":{"index":0,"scale":0.5}}').ok;
}

test "an unlit image is drawn at the uv set it names, under every import" {
	for (const materials of [GltfMaterialImport.Pbr, GltfMaterialImport.Physical]) {
		const at = (set: int32): Result<GltfData, GltfDiagnostic> => read(
			`{"extensions":{"KHR_materials_unlit":{}},"pbrMetallicRoughness":{"baseColorTexture":{"index":0,"texCoord":${set}}}}`,
			"", materials);
		const first = at(0);
		const second = at(1);
		assert first.ok && second.ok && !at(2).ok;
		if (!first.ok || !second.ok) { return; }
		const mesh = second.value.meshes[0];
		assert !mesh.hasUvB && mesh.stride() == LIT_TEXTURED_VERTEX_STRIDE;
		for (let v = 0; v < 4; v++) {
			for (const uv of [UV_AT, UV_AT + 1]) {
				const i = v * LIT_TEXTURED_VERTEX_STRIDE + uv;
				assert mesh.vertices[i] == first.value.meshes[0].vertices[i] * 0.5;
			}
		}
	}
}

test "a factor out of its extension's range is refused, and so is a texture the file does not have" {
	for (const material of [
		'{"extensions":{"KHR_materials_transmission":{"transmissionFactor":1.5}}}',
		'{"extensions":{"KHR_materials_ior":{"ior":0.5}}}',
		'{"extensions":{"KHR_materials_volume":{"thicknessFactor":1.0,"attenuationDistance":0.0}}}',
		'{"extensions":{"KHR_materials_clearcoat":{"clearcoatFactor":"1"}}}',
		'{"extensions":{"KHR_materials_clearcoat":{"clearcoatFactor":1.0,"clearcoatTexture":{"index":12}}}}',
		'{"extensions":{"KHR_materials_clearcoat":{"clearcoatFactor":1.0,"clearcoatTexture":{"index":0,"texCoord":2}}}}',
		'{"normalTexture":{"index":0,"scale":0.5,"extensions":{"KHR_texture_transform":{"texCoord":-1}}}}',
	]) { assert !read(material).ok; }
}
