import { registerStockRows } from "../stockRows";
import { RenderState, Face } from "../../gpu/state";
import { GltfMaterial, NO_TEXTURE_INDEX } from "../gltf";
import {
	DrawContext,
	MaterialId,
	MaterialError,
	addMaterial,
	releaseUniforms,
	reserveUniforms,
	writeUniforms,
} from "../draw";
import { MATERIAL_UNIFORM_SLOT, MATERIAL_DOUBLE_SIDED, ProgramKey, withSkin } from "../gpu3d";
import { Material, MaterialKind, UniformBlock, passFor, ofKind } from "../material";
import { TextureId, NO_TEXTURE } from "../texture";
import { UniformError } from "../uniformPool";
import { GltfSceneError } from "./error";
import { GltfAssets } from "./assets";
import { kindOf, gltfProgramOf } from "./programs";
import { GltfMaterialSetup, gltfBlockOf } from "./blocks";
import { physicalMaterial } from "./physical";

export struct GltfTextureRoles {
	texture: TextureId;
	emissive: TextureId;
	normal: TextureId;
	metalRough: TextureId;
	occlusion: TextureId;
}

export const NO_ROLES: GltfTextureRoles = {
	texture: NO_TEXTURE, emissive: NO_TEXTURE, normal: NO_TEXTURE,
	metalRough: NO_TEXTURE, occlusion: NO_TEXTURE,
};

function textureAt(textures: Readonly<Span<TextureId>>, index: int32): TextureId {
	return index == NO_TEXTURE_INDEX ? NO_TEXTURE : textures[index];
}

export function gltfTextureRoles(
	source: GltfMaterial,
	textures: Readonly<Span<TextureId>>,
): GltfTextureRoles {
	const maps = source.pbrMaps;
	return {
		texture: textureAt(textures, source.texture),
		emissive: textureAt(textures, source.emissiveTexture),
		normal: textureAt(textures, source.normalTexture),
		metalRough: maps === null ? NO_TEXTURE : textureAt(textures, maps.metalRough),
		occlusion: maps === null ? NO_TEXTURE : textureAt(textures, maps.occlusion),
	};
}

// `index` is the material's place in the document's, DEFAULT_MATERIAL for none.
export function madeMaterial(
	assets: GltfAssets,
	index: int32,
	setup: GltfMaterialSetup,
	source: GltfMaterial,
	roles: GltfTextureRoles,
	skinned: boolean = false,
): Result<MaterialId, GltfSceneError> {
	const context: DrawContext = assets.context;
	if (source.lines) { registerStockRows(["line"]); }
	let program: ProgramKey = gltfProgramOf(source, (setup.receiveShadows ?? true));
	if (skinned) { program = program.withSkin(); }
	const doubleSided: boolean = source.doubleSided;
	const values: Vec<float32> = gltfBlockOf(setup, source, program);
	const reserved: Result<UniformBlock, UniformError> =
		reserveUniforms(context, MATERIAL_UNIFORM_SLOT, values.length as int32);
	if (!reserved.ok) { return Result.err(GltfSceneError.UniformsFull); }
	const written: Result<int32, UniformError> = writeUniforms(context, reserved.value, values);
	if (!written.ok) { unreachable; }
	const sided: RenderState =
		doubleSided || source.lines ? { ...setup.pass, culling: Face.None } : setup.pass;
	const kind: MaterialKind = kindOf(source.alphaMode);
	const pass: RenderState = passFor(kind, sided);
	let material: Material = {
		...Material.ofKind(program.program, kind),
		program: program,
		pass: pass,
		texture: roles.texture,
		emissiveTexture: roles.emissive,
		normalTexture: roles.normal,
		metalRoughTexture: roles.metalRough,
		occlusionTexture: roles.occlusion,
		uniforms: reserved.value,
	};
	const physical = source.physical;
	if (physical !== null) {
		const shaded =
			physicalMaterial(assets, index, physical, material, values[MATERIAL_DOUBLE_SIDED]);
		if (!shaded.ok) {
			if (!releaseUniforms(context, reserved.value).ok) { unreachable; }
			return Result.err(shaded.error);
		}
		material = shaded.value;
	}
	const added: Result<MaterialId, MaterialError> = addMaterial(context, material);
	if (!added.ok) {
		const released: Result<int32, UniformError> = releaseUniforms(context, reserved.value);
		if (!released.ok) { unreachable; }
		return Result.err(GltfSceneError.MaterialRefused);
	}
	return Result.ok(added.value);
}
