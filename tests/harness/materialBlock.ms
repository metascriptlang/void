import { UniformBlock } from "../../src/void3d/material";
import { MATERIAL_UNIFORM_SLOT } from "../../src/void3d/gpu3d";
import { DrawContext, reserveUniforms, writeUniforms } from "../../src/void3d/draw";
import { accepted } from "./accepted";

export function materialBlock(
	context: DrawContext, values: Readonly<Span<float32>>,
): UniformBlock {
	const block = accepted(
		reserveUniforms(context, MATERIAL_UNIFORM_SLOT, values.length as int32),
		"a material's block",
	);
	const _written = accepted(writeUniforms(context, block, values), "a material's values");
	return block;
}
