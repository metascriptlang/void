import { stop } from "../stop";
import { familyOf, samplerCount, textureCount } from "../appMaterial";
import {
	Program,
	declares,
	textureSlotMask,
	MATERIAL_ALPHA_KILL,
	PBR_PARALLAX_STEPS,
} from "../gpu3d";
import { BlendMode, Compare, RenderState } from "../../gpu/state";
import { TextureId, TextureAlpha } from "../texture";
import {
	Material,
	UniformBlock,
	MATERIAL_TEXTURE_ROLES,
	isDecalPhase,
	viewSlotOf,
	samplerSlotOf,
	colorRole,
} from "../material";
import { UniformError, holds } from "../uniformPool";
import { DrawContext } from "./context";
import { issuedTexture, hasTexture } from "./handles";
import { NO_SAMPLER, NO_VIEW } from "../../gpu/handles";

export enum MaterialError {
	ReleasedUniforms,
	SharedUniforms,
	StaleTexture,
	TextureNamedTwice,
	TextureNotSampled,
	ForeignTexture,
	ForeignUniforms,
	PremultipliedTexture,
	StraightTexture,
	StraightBlend,
	NoAlphaKill,
	BadParallaxSteps,
	UndeclaredProgram,
	// A Decal-phase pass writes or tests depth; the decal pass has no depth attachment, the scene
	// depth being the texture it reads.
	DecalDepth,
	// The decal program outside the decal phases, the passes that bind the depth it reads.
	DecalPhase,
	// appTextures does not hold one texture per texture the family's segments add, or holds
	// fewer textures than they add samplers.
	AppTextureCount,
}

function stopOnOwnError(error: UniformError): MaterialError {
	stop(`addMaterial got ${error.toString()} from the uniform pool`);
}

export function uniformsError(error: UniformError): MaterialError {
	return match (error) {
		UniformError.Owned => MaterialError.SharedUniforms,
		UniformError.Foreign => MaterialError.ForeignUniforms,
		UniformError.Released => MaterialError.ReleasedUniforms,
		UniformError.PoolFull | UniformError.WrongLength => stopOnOwnError(error),
	};
}

// A block ownRange refuses is ownRange's to name.
function cutsAbove(this context: DrawContext, block: UniformBlock): boolean {
	if (block.length <= MATERIAL_ALPHA_KILL) { return false; }
	if (!context.uniforms.holds(block)) { return true; }
	return context.uniforms.values[block.offset + MATERIAL_ALPHA_KILL] > 0.0;
}

// A step count past 255, below 0 or between whole numbers is no count PbrMaterial can hold, and
// a large one stalls the GPU in the step loop.
function stepsFit(this context: DrawContext, block: UniformBlock): boolean {
	if (block.length <= PBR_PARALLAX_STEPS || !context.uniforms.holds(block)) { return true; }
	const steps: float32 = context.uniforms.values[block.offset + PBR_PARALLAX_STEPS];
	return steps >= 0.0 && steps <= 255.0 && Math.floor(steps) == steps;
}

const PREMULTIPLIED_OVER: RenderState = RenderState.defaults().withBlendMode(BlendMode.AlphaAdd);

function blendsPremultiplied(pass: RenderState): boolean {
	return pass.blendSource == PREMULTIPLIED_OVER.blendSource
		&& pass.blendDestination == PREMULTIPLIED_OVER.blendDestination
		&& pass.blendAlphaSource == PREMULTIPLIED_OVER.blendAlphaSource
		&& pass.blendAlphaDestination == PREMULTIPLIED_OVER.blendAlphaDestination
		&& pass.blendOperation == PREMULTIPLIED_OVER.blendOperation
		&& pass.blendAlphaOperation == PREMULTIPLIED_OVER.blendAlphaOperation;
}

export function slotBit(slot: int32): uint32 {
	return (1 as uint32) << (slot as uint32);
}

// A context texture the material names in `role`: not also a raw view or sampler at its slots,
// read there by the program, live in this context, and, for a colour role, of the program's
// alpha.
function textureFits(
	context: DrawContext,
	material: Material,
	role: int32,
): Result<void, MaterialError> {
	const texture: TextureId = material.textureOf(role);
	const view: int32 = viewSlotOf(role);
	const sampler: int32 = samplerSlotOf(role);
	if (material.rawView(view) != NO_VIEW ||
		(sampler >= 0 && material.rawSampler(sampler) != NO_SAMPLER)) {
		return Result.err(MaterialError.TextureNamedTwice);
	}
	if ((textureSlotMask(material.program) & slotBit(view)) == 0) {
		return Result.err(MaterialError.TextureNotSampled);
	}
	if (!context.hasTexture(texture)) {
		const issued: boolean = context.issuedTexture(texture);
		return Result.err(issued ? MaterialError.StaleTexture : MaterialError.ForeignTexture);
	}
	const premultiplied: boolean =
		context.textureAlphas[texture.index] == TextureAlpha.Premultiplied;
	if (colorRole(role) && premultiplied != material.program.premultiplied) {
		return Result.err(
			premultiplied ? MaterialError.PremultipliedTexture : MaterialError.StraightTexture,
		);
	}
	return Result.ok(null);
}

// One live context texture per texture the family's segments add, and one for each sampler they
// add to read with; none without a family.
function appTexturesFit(context: DrawContext, material: Material): Result<void, MaterialError> {
	const given: int32 = material.appTextures.length as int32;
	const added: int32 = material.appFamily == 0 ? 0 : familyOf(material.appFamily).textureCount();
	const samplers: int32 =
		material.appFamily == 0 ? 0 : familyOf(material.appFamily).samplerCount();
	if (given != added || samplers > given) { return Result.err(MaterialError.AppTextureCount); }
	for (const texture of material.appTextures) {
		if (!context.hasTexture(texture)) {
			const issued: boolean = context.issuedTexture(texture);
			return Result.err(issued ? MaterialError.StaleTexture : MaterialError.ForeignTexture);
		}
	}
	return Result.ok(null);
}

export function materialFits(
	context: DrawContext,
	material: Material,
): Result<void, MaterialError> {
	if (!declares(material.program)) { return Result.err(MaterialError.UndeclaredProgram); }
	for (let role = 0; role < MATERIAL_TEXTURE_ROLES; role++) {
		if (!material.textureOf(role).isTexture()) { continue; }
		const _texture = try textureFits(context, material, role);
	}
	const _appTextures = try appTexturesFit(context, material);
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
	return Result.ok(null);
}
