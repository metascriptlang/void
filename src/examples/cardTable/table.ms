// What everything on the card table is made in: the draw context, sized to exactly the blocks the
// table reserves, the scene, and the calls that put a texture, a block, a material, a mesh or a
// node there or stop by name.

import { ProgramKey, Program, MATERIAL_UNIFORM_SLOT } from "../../void3d/gpu3d";
import { FilterMode, Wrap } from "../../gpu/state";
import { Material, UniformBlock } from "../../void3d/material";
import { MeshData } from "../../void3d/meshData";
import { TextureId } from "../../void3d/texture";
import {
	DrawContext,
	MeshId,
	MaterialId,
	addMeshData,
	addMaterial,
	addTexture,
	reserveUniforms,
	writeUniforms,
} from "../../void3d/draw";
import { uniformFloatsFor } from "../../void3d/uniformBudget";
import { Scene3D, Transform3D, NodeId3D, addMeshNode } from "../../void3d/scene";
import { labelKey } from "../../void3d/worldLabel";

export const HAND_SIZE: int32 = 5;

export const context = DrawContext.withUniformCapacity(
	uniformFloatsFor(2, 0, 1, poolKeys()),
);
export const scene = Scene3D.create(context);

// One key per material that reserves a block of its own, so the pool is exactly the presets,
// the shadow map and these: the board, the discard, the highlight, five cards, two poles, two
// bowls and the label. The dissolve key is spelled out: this runs before `dissolveKey` exists.
function poolKeys(): Vec<ProgramKey> {
	const lit = ProgramKey.of(Program.LitTextured).withShadowed();
	const card = ProgramKey.of(Program.UnlitTextured).withPremultiplied();
	let keys: Vec<ProgramKey> = [
		ProgramKey.of(Program.LitTextured).withNormalMap().withShadowed(),
		ProgramKey.of(Program.UnlitTextured).withDissolve().withPremultiplied(),
		ProgramKey.of(Program.UnlitTextured), labelKey(), lit, lit,
		ProgramKey.of(Program.LitTextured).withEmissive().withShadowed(),
		ProgramKey.of(Program.LitTextured).withEmissive().withShadowed(),
	];
	for (let i = 0; i < HAND_SIZE; i++) { keys.push(card.withCutout()); }
	return keys;
}

export function stop(message: string): never {
	console.log(`card table: ${message}`);
	unreachable;
}

export function made<T, E>(result: Result<T, E>, what: string): T {
	if (!result.ok) { stop(`${what} was refused: ${result.error.toString()}`); }
	return result.value;
}

export function texture(
	pixels: uint32[],
	width: int32,
	height: int32,
	filter: FilterMode,
	wrap: Wrap,
): TextureId {
	return made(addTexture(context, { pixels, width, height, filter, wrap }), "a texture");
}

export function solid(texel: uint32): TextureId {
	return texture([texel], 1, 1, FilterMode.Nearest, Wrap.Clamp);
}

export function block(values: Readonly<Span<float32>>): UniformBlock {
	const length = values.length as int32;
	const reserved = made(
		reserveUniforms(context, MATERIAL_UNIFORM_SLOT, length), "a uniform block",
	);
	if (!writeUniforms(context, reserved, values).ok) { stop("a uniform block was not written"); }
	return reserved;
}

export function litBlock(): UniformBlock {
	return block([4.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0]);
}

// A card cuts at half alpha in colour and in shadow, so a rounded corner casts a rounded
// shadow; the threshold is the block's alpha-kill float.
export function cardBlock(): UniformBlock {
	return block([0.0, 0.0, 0.0, 0.5, 1.0, 1.0, 1.0, 1.0]);
}

export function unlitBlock(): UniformBlock {
	return block([0.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0]);
}

export function material(value: Material): MaterialId {
	return made(addMaterial(context, value), "a material");
}

export function mesh(data: MeshData): MeshId {
	return made(addMeshData(context, data), "a mesh");
}

export function place(at: Transform3D, shown: MeshId, shownIn: MaterialId): NodeId3D {
	return made(addMeshNode(scene, scene.rootId(), at, shown, shownIn), "a node");
}
