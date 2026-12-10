// The host's side of materialDescription.ms: a guest's description made into a material on a
// draw context, and its block rewritten in place.

import { MaterialDescription } from "./materialDescription";
import { Material, UniformBlock, NO_UNIFORMS } from "./material";
import { TextureId } from "./texture";
import { ProgramKey, MATERIAL_UNIFORM_SLOT, BILLBOARD_UNIFORM_SLOT, uniformBlockLength } from "./gpu3d";
import {
	DrawContext,
	MaterialId,
	addMaterial,
	releaseMaterial,
	releaseUniforms,
	reserveUniforms,
	writeUniforms,
} from "./draw";

export struct DescribedMaterial {
	material: MaterialId;
	uniforms: UniformBlock;
}

// The slot of `key`'s own block, as uniformBudget.ms materialUniformFloats counts it.
function blockSlot(key: ProgramKey): int32 {
	const material: int32 = uniformBlockLength(key, MATERIAL_UNIFORM_SLOT);
	const billboard: int32 = uniformBlockLength(key, BILLBOARD_UNIFORM_SLOT);
	if (material > 0 && billboard > 0) { unreachable; }
	return material > 0 ? MATERIAL_UNIFORM_SLOT : billboard > 0 ? BILLBOARD_UNIFORM_SLOT : -1;
}

// `texture` is what the host loaded for description.texture (NO_TEXTURE for none); the material
// holds it, so the caller may let go of its own hold.
export function addDescribedMaterial(
	context: DrawContext,
	description: MaterialDescription,
	texture: TextureId,
): Result<DescribedMaterial, string> {
	const key: ProgramKey = Material.described(description, texture, NO_UNIFORMS).program;
	let block: UniformBlock = NO_UNIFORMS;
	if (description.uniforms.length > 0) {
		const slot: int32 = blockSlot(key);
		const name: string = description.program.toString();
		if (slot < 0) { return Result.err(`${name} has no material block, so it takes no uniforms`); }
		const length: int32 = uniformBlockLength(key, slot);
		if (description.uniforms.length != length) {
			return Result.err(`${name}'s material block holds ${length} floats, not ${description.uniforms.length}`);
		}
		const reserved = reserveUniforms(context, slot, length);
		if (!reserved.ok) { return Result.err(`${name}: reserveUniforms: ${reserved.error.toString()}`); }
		block = reserved.value;
		const written = writeUniforms(context, block, description.uniforms);
		if (!written.ok) {
			const _released = releaseUniforms(context, block);
			return Result.err(`${name}: writeUniforms: ${written.error.toString()}`);
		}
	}
	const added = addMaterial(context, Material.described(description, texture, block));
	if (!added.ok) {
		if (block.length > 0) { const _released = releaseUniforms(context, block); }
		return Result.err(`${description.program.toString()}: addMaterial: ${added.error.toString()}`);
	}
	return Result.ok({ material: added.value, uniforms: block });
}

// For a `next` that onlyUniformsDiffer from the description `described` was made from.
export function writeDescribedUniforms(
	context: DrawContext,
	described: DescribedMaterial,
	next: MaterialDescription,
): Result<int32, string> {
	if (next.uniforms.length == 0) { return Result.ok(0); }
	const written = writeUniforms(context, described.uniforms, next.uniforms);
	if (!written.ok) { return Result.err(`writeUniforms: ${written.error.toString()}`); }
	return Result.ok(written.value);
}

// The material owns its block (draw.ms letGoOfMaterial frees it with the material).
export function releaseDescribedMaterial(context: DrawContext, described: DescribedMaterial): Result<int32, string> {
	const released = releaseMaterial(context, described.material);
	if (!released.ok) { return Result.err(`releaseMaterial: ${released.error.toString()}`); }
	return Result.ok(released.value);
}
