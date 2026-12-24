import { stop } from "../stop";
import { TextureId, NO_TEXTURE } from "../texture";
import { Material, NO_UNIFORMS, MATERIAL_TEXTURE_ROLES } from "../material";
import { UniformError, ownRange, disownRange } from "../uniformPool";
import { claim, vacate } from "../slots";
import { MaterialId, HandleError, issuedMaterial, hasMaterial, materialRefusal } from "./handles";
import { DrawContext, requireOpen } from "./context";
import { MaterialError, materialFits, uniformsError } from "./materialFits";
import { pinTexture, unpinTexture } from "./textureSlots";

export function materialPinned(this context: DrawContext, id: MaterialId): int32 {
	return context.hasMaterial(id) ? context.materialPins[id.index] : 0;
}

// The material takes its uniform range with it: the range returns to the pool when the material
// is freed, so one range under two materials is refused. It pins its textures until it is
// freed, as a Bevy material holds its images' strong handles.
export function addMaterial(
	context: DrawContext,
	material: Material,
): Result<MaterialId, MaterialError> {
	context.requireOpen("addMaterial");
	const _fits = try materialFits(context, material);
	const owned: Result<int32, UniformError> = ownRange(context.uniforms, material.uniforms);
	if (!owned.ok) {
		return Result.err(uniformsError(owned.error));
	}
	const index: int32 = claimMaterial(context, material);
	for (let role = 0; role < MATERIAL_TEXTURE_ROLES; role++) {
		const texture: TextureId = material.textureOf(role);
		if (texture.isTexture()) { pinTexture(context, texture.index); }
	}
	for (const texture of material.appTextures) { pinTexture(context, texture.index); }
	return Result.ok({
		store: context.serial,
		index: index,
		generation: context.materialSlots.generations[index],
	});
}

function claimMaterial(context: DrawContext, material: Material): int32 {
	const index: int32 = claim(context.materialSlots);
	if (index == (context.materials.length as int32)) {
		context.materials.push(material);
		context.materialHolders.push(1);
		context.materialPins.push(0);
		context.materialTally.push(0);
		context.materialBlocks.push(material.uniforms);
		for (let role = 0; role < MATERIAL_TEXTURE_ROLES; role++) {
			context.materialTextures.push(material.textureOf(role));
		}
		context.materialAppTextures.push(material.appTextures);
	} else {
		context.materials[index] = material;
		context.materialHolders[index] = 1;
		context.materialPins[index] = 0;
		context.materialTally[index] = 0;
		context.materialBlocks[index] = material.uniforms;
		for (let role = 0; role < MATERIAL_TEXTURE_ROLES; role++) {
			context.materialTextures[index * MATERIAL_TEXTURE_ROLES + role] =
				material.textureOf(role);
		}
		context.materialAppTextures[index] = material.appTextures;
	}
	return index;
}

// Whether `id`'s `uniforms` still names the range it was added with; beginFrame refuses a
// material that does not.
export function keepsItsUniforms(this context: DrawContext, id: MaterialId): boolean {
	return context.materials[id.index].uniforms == context.materialBlocks[id.index];
}

export function keepsItsTexture(this context: DrawContext, id: MaterialId): boolean {
	const material: Borrow<Material> = context.materials[id.index];
	for (let role = 0; role < MATERIAL_TEXTURE_ROLES; role++) {
		const held: TextureId = context.materialTextures[id.index * MATERIAL_TEXTURE_ROLES + role];
		if (material.textureOf(role) != held) { return false; }
	}
	return material.appTextures == context.materialAppTextures[id.index];
}

export function retainMaterial(
	context: DrawContext,
	id: MaterialId,
): Result<int32, HandleError> {
	context.requireOpen("retainMaterial");
	if (!context.hasMaterial(id)) { return Result.err(context.materialRefusal(id)); }
	context.materialHolders[id.index] = context.materialHolders[id.index] + 1;
	return Result.ok(context.materialHolders[id.index]);
}

function letGoOfMaterial(context: DrawContext, index: int32): int32 {
	const left: int32 = context.materialHolders[index] - 1;
	if (left > 0) {
		context.materialHolders[index] = left;
		return left;
	}
	const disowned: Result<int32, UniformError> =
		disownRange(context.uniforms, context.materialBlocks[index]);
	if (!disowned.ok) { unreachable; }
	for (let role = 0; role < MATERIAL_TEXTURE_ROLES; role++) {
		const at: int32 = index * MATERIAL_TEXTURE_ROLES + role;
		const held: TextureId = context.materialTextures[at];
		if (held.isTexture()) { unpinTexture(context, held); }
		context.materialTextures[at] = NO_TEXTURE;
	}
	for (const held of context.materialAppTextures[index]) { unpinTexture(context, held); }
	context.materialAppTextures[index] = [];
	context.materials[index].appTextures = [];
	context.materials[index].uniforms = NO_UNIFORMS;
	context.materials[index].texture = NO_TEXTURE;
	context.materials[index].backTexture = NO_TEXTURE;
	context.materials[index].dissolveTexture = NO_TEXTURE;
	context.materials[index].emissiveTexture = NO_TEXTURE;
	context.materials[index].normalTexture = NO_TEXTURE;
	context.materials[index].metalRoughTexture = NO_TEXTURE;
	context.materials[index].occlusionTexture = NO_TEXTURE;
	context.materialBlocks[index] = NO_UNIFORMS;
	context.materialHolders[index] = 0;
	vacate(context.materialSlots, index);
	return 0;
}

export function releaseMaterial(
	context: DrawContext,
	id: MaterialId,
): Result<int32, HandleError> {
	context.requireOpen("releaseMaterial");
	if (!context.hasMaterial(id)) { return Result.err(context.materialRefusal(id)); }
	if (context.materialHolders[id.index] == context.materialPins[id.index]) {
		return Result.err(HandleError.OnlyPinned);
	}
	return Result.ok(letGoOfMaterial(context, id.index));
}

export function pinMaterial(
	context: DrawContext,
	id: MaterialId,
): Result<int32, HandleError> {
	context.requireOpen("pinMaterial");
	if (!context.hasMaterial(id)) { return Result.err(context.materialRefusal(id)); }
	context.materialPins[id.index] = context.materialPins[id.index] + 1;
	context.materialHolders[id.index] = context.materialHolders[id.index] + 1;
	return Result.ok(context.materialHolders[id.index]);
}

export function unpinMaterial(
	context: DrawContext,
	id: MaterialId,
): Result<int32, HandleError> {
	context.requireOpen("unpinMaterial");
	if (!context.hasMaterial(id)) { return Result.err(context.materialRefusal(id)); }
	if (context.materialPins[id.index] == 0) { return Result.err(HandleError.NotPinned); }
	context.materialPins[id.index] = context.materialPins[id.index] - 1;
	return Result.ok(letGoOfMaterial(context, id.index));
}

export function tallyMaterialPin(context: DrawContext, id: MaterialId): boolean {
	context.requireOpen("tallyMaterialPin");
	if (!context.issuedMaterial(id)) {
		stop("tallyMaterialPin through a context that did not issue the material");
	}
	if (!context.hasMaterial(id)) { return true; }
	context.materialTally[id.index] = context.materialTally[id.index] + 1;
	return context.materialTally[id.index] <= context.materialPins[id.index];
}

export function clearMaterialTally(context: DrawContext, id: MaterialId): void {
	context.requireOpen("clearMaterialTally");
	if (context.hasMaterial(id)) { context.materialTally[id.index] = 0; }
}
