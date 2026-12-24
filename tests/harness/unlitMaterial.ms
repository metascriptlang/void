import { RenderState } from "../../src/gpu/state";
import { Material, Phase } from "../../src/void3d/material";
import { TextureId } from "../../src/void3d/texture";
import { Program } from "../../src/void3d/gpu3d";
import { DrawContext, MaterialId, addMaterial } from "../../src/void3d/draw";
import { accepted } from "./accepted";
import { materialBlock } from "./materialBlock";

export function unlitMaterial(
	context: DrawContext, texture: TextureId, grey: float32, alpha: float32, pass: RenderState,
	phase: Phase,
): MaterialId {
	return accepted(addMaterial(context, {
		...Material.plain(Program.UnlitTextured, pass, phase), texture: texture,
		uniforms: materialBlock(context, [0.0, 0.0, 0.0, 0.0, grey, grey, grey, alpha]),
	}), "a material");
}
