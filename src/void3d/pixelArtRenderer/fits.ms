import { Program, ProgramKey, Preset, ProgramError, drawnIn, BILLBOARD_LIGHT } from "../gpu3d";
import { Material, Phase, UniformBlock } from "../material";
import { DrawContext, DrawItem, MaterialId } from "../draw";
import { PixelArtError } from "./state";

// The preset's own uniform blocks, from the `binding=` blocks in pixelArt3d.glsl. A lit
// material's block (gpu3d.ms MATERIAL_UNIFORM_SLOT) holds the toon ramp's levels at
// RAMP_LEVELS. A billboard's (BILLBOARD_UNIFORM_SLOT) holds them at BILLBOARD_RAMP_LEVELS, and
// at BILLBOARD_LIGHT_HEIGHT how far above its instance's position, the point its anchor puts
// on the quad, it takes the point lights.
export const RAMP_LEVELS: int32 = 0;
export const BILLBOARD_RAMP_LEVELS: int32 = 4;
export const BILLBOARD_LIGHT_HEIGHT: int32 = 6;

function levelsAt(context: DrawContext, block: UniformBlock, at: int32): boolean {
	if (block.length <= at) { return true; }
	const levels = context.uniforms.values[block.offset + at];
	return Number.isFinite(levels) && levels >= 0.0;
}

function billboardLevels(context: DrawContext, block: UniformBlock): boolean {
	if (block.length <= BILLBOARD_LIGHT) { return true; }
	if (context.uniforms.values[block.offset + BILLBOARD_LIGHT] == 0.0) { return true; }
	return levelsAt(context, block, BILLBOARD_RAMP_LEVELS);
}

export function phasesFitTargets(
	context: DrawContext,
	items: Readonly<Span<DrawItem>>,
	depthTexture: boolean,
): Result<void, PixelArtError> {
	for (const item of items) {
		if (!context.hasMaterial(item.material)) { continue; }
		const index: int32 = item.material.index;
		if (context.materials[index].phase == Phase.Opaque) {
			if (context.materials[index].pass.blends()) {
				return Result.err(PixelArtError.BlendedOpaque);
			}
		} else if (depthTexture && context.materials[index].pass.depthWrite) {
			return Result.err(PixelArtError.TranslucentDepthWrite);
		}
	}
	return Result.ok(null);
}

export function rampsHaveLevels(
	preset: Preset,
	shadowed: boolean,
	context: DrawContext,
	items: Readonly<Span<DrawItem>>,
): boolean {
	for (const item of items) {
		if (!context.hasMaterial(item.material)) { continue; }
		const material: Borrow<Material> = context.materials[item.material.index];
		if (!context.keepsItsUniforms(item.material)) { continue; }
		const drawn: Result<ProgramKey, ProgramError> =
			drawnIn(material.program, preset, shadowed);
		if (!drawn.ok) { continue; }
		const held: boolean = match (drawn.value.program) {
			Program.Lit | Program.LitTextured | Program.LitResident =>
				levelsAt(context, material.uniforms, RAMP_LEVELS),
			Program.Billboard | Program.ParticleVisual =>
				billboardLevels(context, material.uniforms),
			Program.Particle | Program.UnlitTextured | Program.Decal | Program.Line => true,
			Program.Outline | Program.SoftParticle => true,
			Program.Copy | Program.Post | Program.Blit => true,
			Program.BloomDownsampleFirst | Program.BloomDownsample |
				Program.BloomUpsample => true,
			Program.OutlineMask | Program.OutlineMix | Program.OutlineWidth => true,
			Program.Sao | Program.Blur | Program.Fxaa | Program.ColorMatrix => true,
		};
		if (!held) { return false; }
	}
	return true;
}

export function screenMaterialError(context: DrawContext, material: MaterialId): PixelArtError | null {
	if (!context.hasMaterial(material)) {
		const issued: boolean = context.issuedMaterial(material);
		return issued ? PixelArtError.StaleMaterial : PixelArtError.ForeignMaterial;
	}
	if (!context.keepsItsTexture(material)) { return PixelArtError.TextureReplaced; }
	if (!context.keepsItsUniforms(material)) { return PixelArtError.UniformsReplaced; }
	return null;
}
