import { FilterMode, Wrap } from "../../src/gpu/state";
import { TextureId } from "../../src/void3d/texture";
import { DrawContext, addTexture } from "../../src/void3d/draw";
import { accepted } from "./accepted";

export function texelGrid(
	context: DrawContext, pixels: uint32[], width: int32, height: int32,
): TextureId {
	return accepted(addTexture(context, {
		pixels: pixels, width: width, height: height, filter: FilterMode.Nearest, wrap: Wrap.Clamp,
	}), "a texture");
}

export function texelRow(context: DrawContext, pixels: uint32[]): TextureId {
	return texelGrid(context, pixels, pixels.length as int32, 1);
}
