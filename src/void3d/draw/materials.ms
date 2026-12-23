import { Program, declares } from "../gpu3d";
import { Compare } from "../../gpu/state";
import { TextureId, NO_TEXTURE } from "../texture";
import { Material, isDecalPhase, NO_UNIFORMS, MATERIAL_TEXTURE_ROLES } from "../material";
import { UniformError, ownRange, disownRange } from "../uniformPool";
import { claim, vacate } from "../slots";
import {
	MaterialId,
	HandleError,
	issuedMaterial,
	hasMaterial,
	materialRefusal,
	hasTexture,
} from "./handles";
import { DrawContext, stopOnClosedContext } from "./context";
import {
	MaterialError,
	uniformsError,
	cutsAbove,
	stepsFit,
	blendsPremultiplied,
	textureFits,
	appTexturesFit,
} from "./materialFits";
import { letGoOfTexture } from "./textureSlots";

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
	if (context.closed) { stopOnClosedContext("addMaterial"); }
	if (!declares(material.program)) { return Result.err(MaterialError.UndeclaredProgram); }
	for (let role = 0; role < MATERIAL_TEXTURE_ROLES; role++) {
		if (!material.textureOf(role).isTexture()) { continue; }
		const fits: Result<int32, MaterialError> = textureFits(context, material, role);
		if (!fits.ok) { return Result.err(fits.error); }
	}
	const appTextures: Result<int32, MaterialError> = appTexturesFit(context, material);
	if (!appTextures.ok) { return Result.err(appTextures.error); }
	if (material.program.premultiplied && !blendsPremultiplied(material.pass)) {
		return Result.err(MaterialError.StraightBlend);
	}
	const fixedCut: boolean = material.program.program == Program.Billboard ||
		material.program.program == Program.Particle ||
		material.program.program == Program.ParticleVisual;
	if (material.program.cutout && !fixedCut && !context.cutsAbove(material.uniforms)) {
		return Result.err(MaterialError.NoAlphaKill);
	}
	if (material.program.parallax && !context.stepsFit(material.uniforms)) {
		return Result.err(MaterialError.BadParallaxSteps);
	}
	if (isDecalPhase(material.phase) &&
		(material.pass.depthWrite || material.pass.depthTest != Compare.Always)) {
		return Result.err(MaterialError.DecalDepth);
	}
	if (material.program.program == Program.Decal && !isDecalPhase(material.phase)) {
		return Result.err(MaterialError.DecalPhase);
	}
	const owned: Result<int32, UniformError> = ownRange(context.uniforms, material.uniforms);
	if (!owned.ok) {
		return Result.err(uniformsError(owned.error));
	}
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
	for (let role = 0; role < MATERIAL_TEXTURE_ROLES; role++) {
		if (!material.textureOf(role).isTexture()) { continue; }
		let texture: int32 = material.textureOf(role).index;
		context.texturePins[texture] = context.texturePins[texture] + 1;
		context.textureHolders[texture] = context.textureHolders[texture] + 1;
	}
	for (const held of material.appTextures) {
		context.texturePins[held.index] = context.texturePins[held.index] + 1;
		context.textureHolders[held.index] = context.textureHolders[held.index] + 1;
	}
	return Result.ok({
		store: context.serial,
		index: index,
		generation: context.materialSlots.generations[index],
	});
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
	if (context.closed) { stopOnClosedContext("retainMaterial"); }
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
		let held: TextureId = context.materialTextures[at];
		if (held.isTexture()) {
			if (!context.hasTexture(held)) { unreachable; }
			context.texturePins[held.index] = context.texturePins[held.index] - 1;
			let _left: int32 = letGoOfTexture(context, held.index);
		}
		context.materialTextures[at] = NO_TEXTURE;
	}
	for (const held of context.materialAppTextures[index]) {
		if (!context.hasTexture(held)) { unreachable; }
		context.texturePins[held.index] = context.texturePins[held.index] - 1;
		let _left: int32 = letGoOfTexture(context, held.index);
	}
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
	if (context.closed) { stopOnClosedContext("releaseMaterial"); }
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
	if (context.closed) { stopOnClosedContext("pinMaterial"); }
	if (!context.hasMaterial(id)) { return Result.err(context.materialRefusal(id)); }
	context.materialPins[id.index] = context.materialPins[id.index] + 1;
	context.materialHolders[id.index] = context.materialHolders[id.index] + 1;
	return Result.ok(context.materialHolders[id.index]);
}

export function unpinMaterial(
	context: DrawContext,
	id: MaterialId,
): Result<int32, HandleError> {
	if (context.closed) { stopOnClosedContext("unpinMaterial"); }
	if (!context.hasMaterial(id)) { return Result.err(context.materialRefusal(id)); }
	if (context.materialPins[id.index] == 0) { return Result.err(HandleError.NotPinned); }
	context.materialPins[id.index] = context.materialPins[id.index] - 1;
	return Result.ok(letGoOfMaterial(context, id.index));
}

export function tallyMaterialPin(context: DrawContext, id: MaterialId): boolean {
	if (context.closed) { stopOnClosedContext("tallyMaterialPin"); }
	if (!context.issuedMaterial(id)) {
		console.log("void3d: tallyMaterialPin through a context that did not issue the material");
		unreachable;
	}
	if (!context.hasMaterial(id)) { return true; }
	context.materialTally[id.index] = context.materialTally[id.index] + 1;
	return context.materialTally[id.index] <= context.materialPins[id.index];
}

export function clearMaterialTally(context: DrawContext, id: MaterialId): void {
	if (context.closed) { stopOnClosedContext("clearMaterialTally"); }
	if (context.hasMaterial(id)) { context.materialTally[id.index] = 0; }
}
