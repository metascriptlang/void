// What everything on the card table is made in: the draw context, sized to exactly the blocks the
// table reserves, the scene, and the calls that put a texture, a block, a material, a mesh or a
// node there or stop by name.

import { ProgramKey, Program, MATERIAL_UNIFORM_SLOT } from "../../void3d/gpu3d";
import { FilterMode, Wrap } from "../../gpu/state";
import { Material, UniformBlock } from "../../void3d/material";
import { MeshData } from "../../void3d/meshData";
import { TextureData, TextureId, TextureUploadError } from "../../void3d/texture";
import {
	DrawContext,
	MeshId,
	MaterialId,
	MaterialError,
	MeshUploadError,
	addMeshData,
	addMaterial,
	addTexture,
	reserveUniforms,
	writeUniforms,
} from "../../void3d/draw";
import { UniformError } from "../../void3d/uniformPool";
import { uniformFloatsFor } from "../../void3d/uniformBudget";
import { Scene3D, Transform3D, NodeId3D, SceneError, addMeshNode } from "../../void3d/scene";
import { labelKey } from "../../void3d/worldLabel";

export const HAND_SIZE: int32 = 5;

export const context: DrawContext = DrawContext.withUniformCapacity(
	uniformFloatsFor(2, 0, 1, poolKeys()),
);
export const scene: Scene3D = Scene3D.create(context);

// One key per material that reserves a block of its own, so the pool is exactly the presets,
// the shadow map and these: the board, the discard, the highlight, five cards, two poles, two
// bowls and the label. The dissolve key is spelled out: this runs before `dissolveKey` exists.
function poolKeys(): Vec<ProgramKey> {
	const lit: ProgramKey = ProgramKey.of(Program.LitTextured).withShadowed();
	const card: ProgramKey = ProgramKey.of(Program.UnlitTextured).withPremultiplied();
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

export function stop(message: string): void {
	console.log(`card table: ${message}`);
}

export function texture(
	pixels: uint32[],
	width: int32,
	height: int32,
	filter: FilterMode,
	wrap: Wrap,
): TextureId {
	let data: TextureData = {
		pixels: pixels, width: width, height: height, filter: filter, wrap: wrap,
	};
	const uploaded: Result<TextureId, TextureUploadError> = addTexture(context, data);
	if (uploaded.ok) { return uploaded.value; }
	stop(`a texture was refused: ${uploaded.error.toString()}`);
	unreachable;
}

export function solid(texel: uint32): TextureId {
	return texture([texel], 1, 1, FilterMode.Nearest, Wrap.Clamp);
}

export function block(values: Vec<float32>): UniformBlock {
	const reserved: Result<UniformBlock, UniformError> =
		reserveUniforms(context, MATERIAL_UNIFORM_SLOT, values.length as int32);
	if (!reserved.ok) {
		stop(`a uniform block was refused: ${reserved.error.toString()}`);
		unreachable;
	}
	if (!writeUniforms(context, reserved.value, values).ok) {
		stop("a uniform block was not written");
		unreachable;
	}
	return reserved.value;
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

export function material(made: Material): MaterialId {
	const added: Result<MaterialId, MaterialError> = addMaterial(context, made);
	if (added.ok) { return added.value; }
	stop(`a material was refused: ${added.error.toString()}`);
	unreachable;
}

export function mesh(data: MeshData): MeshId {
	const uploaded: Result<MeshId, MeshUploadError> = addMeshData(context, data);
	if (uploaded.ok) { return uploaded.value; }
	stop(`a mesh was refused: ${uploaded.error.toString()}`);
	unreachable;
}

export function place(parent: NodeId3D, at: Transform3D, shown: MeshId, made: MaterialId): NodeId3D {
	const placed: Result<NodeId3D, SceneError> = addMeshNode(scene, parent, at, shown, made);
	if (placed.ok) { return placed.value; }
	stop(`a node was refused: ${placed.error.toString()}`);
	unreachable;
}
