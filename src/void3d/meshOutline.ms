import { registerStockRows } from "./stockRows";
import { RenderState, Face } from "../gpu/state";
import { Program, ProgramKey, OUTLINE_UNIFORM_LENGTH } from "./gpu3d";
import { OutlineParams } from "./shader3d";
import { writeUniform } from "../shader/uniform";
import { Material, Phase } from "./material";
import { Rgba } from "./meshData";

export struct MeshOutline {
	size: float32;
	distance: float32;
	color: Rgba;
}

export enum MeshOutlineError {
	NonFinite,
}

export function outlineParams(outline: MeshOutline): Result<OutlineParams, MeshOutlineError> {
	const color: Rgba = outline.color;
	const finite: boolean = Number.isFinite(outline.size) &&
		Number.isFinite(outline.distance) && Number.isFinite(color.red) &&
		Number.isFinite(color.green) && Number.isFinite(color.blue) &&
		Number.isFinite(color.alpha);
	if (!finite) { return Result.err(MeshOutlineError.NonFinite); }
	return Result.ok({
		outlineShape: { x: outline.size, y: outline.distance, z: 0.0, w: 0.0 },
		outlineColor: { x: color.red, y: color.green, z: color.blue, w: color.alpha },
	});
}

export function outlineBlock(outline: MeshOutline): Result<Vec<float32>, MeshOutlineError> {
	const params: OutlineParams = try outlineParams(outline);
	let block: Vec<float32> = new Array(OUTLINE_UNIFORM_LENGTH);
	writeUniform<OutlineParams>(block, 0, params);
	return Result.ok(block);
}

export function outlineKey(skinned: boolean): ProgramKey {
	const key: ProgramKey = ProgramKey.of(Program.Outline);
	return skinned ? key.withSkin() : key;
}

export function outline(this typeof Material, skinned: boolean): Material {
	registerStockRows([
		"outline",
		"skinOutline",
		"skinOutlineJointStorage",
		"outlineMorphed",
		"skinOutlineJointStorageMorphed",
	]);
	const state: RenderState = RenderState.defaults().withCulling(Face.Front);
	return Material.keyed(outlineKey(skinned), state, Phase.Opaque);
}
