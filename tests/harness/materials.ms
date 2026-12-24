import { RenderState } from "../../src/gpu/state";
import { Material, Phase, pbrBlock } from "../../src/void3d/material";
import { TextureId } from "../../src/void3d/texture";
import { Program, ProgramKey } from "../../src/void3d/gpu3d";
import { DrawContext, MaterialId, addMaterial } from "../../src/void3d/draw";
import { accepted } from "./accepted";
import { materialBlock } from "./materialBlock";

export function litMaterial(context: DrawContext): MaterialId {
	return accepted(addMaterial(context, {
		...Material.plain(Program.Lit, RenderState.defaults(), Phase.Opaque),
		uniforms: materialBlock(context, [4.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0]),
	}), "a material");
}

export function pbrMaterial(
	context: DrawContext, metalness: float32, roughness: float32,
): MaterialId {
	const key: ProgramKey = ProgramKey.of(Program.Lit).withPbr();
	const values = accepted(
		pbrBlock(key, { metalness: metalness, roughness: roughness, occlusion: 1.0 }),
		"a material's values",
	);
	return accepted(addMaterial(context, {
		...Material.keyed(key, RenderState.defaults(), Phase.Opaque),
		uniforms: materialBlock(context, values),
	}), "a material");
}

export function unlitMaterial(
	context: DrawContext, texture: TextureId, grey: float32, alpha: float32, pass: RenderState,
	phase: Phase,
): MaterialId {
	return accepted(addMaterial(context, {
		...Material.plain(Program.UnlitTextured, pass, phase), texture: texture,
		uniforms: materialBlock(context, [0.0, 0.0, 0.0, 0.0, grey, grey, grey, alpha]),
	}), "a material");
}
