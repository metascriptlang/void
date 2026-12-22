// The mips of a texture uploaded with its first level only, each drawn from the one before, as
// three 61de141 WebGPUTexturePassUtils.generateMipmaps does for an image the browser decoded.

import { Vec4 } from "../math/math3d";
import {
	LoadAction, PixelFormat, contextGeneration, endPass, makeLevelView, programLayout,
} from "../gpu/door";
import {
	BINDING_LENGTH, BINDING_SAMPLER, BINDING_VERTEX_BUFFER, BINDING_VIEW, applyBindings,
	applyPipeline, applyUniforms, draw,
} from "../gpu/draw";
import { mipSide } from "../gpu/doorGpu.ms";
import { PipelineCache, devicePipelines, pipelineFor } from "../gpu/pipeline";
import { ColorAttachment, NO_DEPTH, beginPass, layoutOf } from "../gpu/target";
import { Texture, mipLevelCount } from "../gpu/texture";
import { shaderProgram } from "../shader/program";
import { Sampler, Texture2d, Vec2f, Vec4f, binding, textureSampleLevel, vec2f, vec4f } from "../shader/std";
import { DrawContext, doom, linearClampSampler } from "./draw";
import { PostInput, fullscreenVs } from "./post3d";
import { makeScreenTriangle, screenState } from "./screenFx";
import { linearToSrgb, srgbToLinear } from "./shader3d";
import { TextureMipFilter } from "./textureMip";

// mipSize.xy: the drawn level's size; z: 1 for colour texels, averaged decoded.
export struct MipParams {
	mipSize: Vec4f;
}

export struct MipBindings {
	@binding(0) mipSource: Texture2d;
	@binding(0) mipSampler: Sampler;
	@binding(0) mipParams: MipParams;
}

function mipTap(b: MipBindings, at: Vec2f): Vec4f {
	const texel = textureSampleLevel(b.mipSource, b.mipSampler, at / b.mipParams.mipSize.xy, 0.0);
	return b.mipParams.mipSize.z > 0.5 ? vec4f(srgbToLinear(texel.rgb), texel.a) : texel;
}

// The four texels under the drawn one, a quarter of its width from its centre.
export function mipReduceFs(input: PostInput, b: MipBindings): Vec4f {
	const at = input.position.xy;
	const sum = mipTap(b, at + vec2f(-0.25, -0.25)) + mipTap(b, at + vec2f(0.25, -0.25)) +
		mipTap(b, at + vec2f(-0.25, 0.25)) + mipTap(b, at + vec2f(0.25, 0.25));
	const mean = sum * 0.25;
	return b.mipParams.mipSize.z > 0.5 ? vec4f(linearToSrgb(mean.rgb), mean.a) : mean;
}

shaderProgram(mipReduceProgram, fullscreenVs, mipReduceFs);

const CLEAR: Vec4 = { x: 0.0, y: 0.0, z: 0.0, w: 0.0 };

function drawLevel(
	context: DrawContext,
	pipelines: PipelineCache,
	texture: Texture,
	level: int32,
	dataTexels: boolean,
	triangle: uint32,
): void {
	const generation: int32 = contextGeneration();
	const source: uint32 = makeLevelView(texture.image, level - 1);
	const target: uint32 = makeLevelView(texture.image, level);
	const colors: ColorAttachment[] = [{
		view: target, format: PixelFormat.Rgba8, load: LoadAction.DontCare, clear: CLEAR,
		generation: generation,
	}];
	beginPass(colors, NO_DEPTH);
	applyPipeline(pipelineFor(pipelines, mipReduceProgram, programLayout(mipReduceProgram), false,
		screenState(), layoutOf(colors, NO_DEPTH)));
	let bindings: Vec<uint32> = new Array(BINDING_LENGTH);
	bindings[BINDING_VERTEX_BUFFER] = triangle;
	bindings[BINDING_VIEW] = source;
	bindings[BINDING_SAMPLER] = context.linearClampSampler();
	applyBindings(bindings);
	const params: Vec<float32> = [
		mipSide(texture.width, level) as float32, mipSide(texture.height, level) as float32,
		dataTexels ? 0.0 : 1.0, 0.0,
	];
	applyUniforms(0, params);
	draw(0, 3, 1);
	endPass();
	for (const view of [source, target]) {
		context.doomedTextures.push({ image: 0, view: view, generation: generation });
	}
}

// Draws the levels of every texture uploaded since the last call; outside any pass, before the
// frame's draws.
export function drawPendingMips(context: DrawContext): void {
	if (context.undrawnMips.length == 0) { return; }
	const generation: int32 = contextGeneration();
	const pipelines: PipelineCache = devicePipelines();
	const triangle: uint32 = makeScreenTriangle();
	for (const index of context.undrawnMips) {
		const texture: Texture | null = context.textures[index].texture;
		if (context.textureData[index].mipFilter == TextureMipFilter.None) { continue; }
		if (texture === null || !texture.levelsUndrawn || texture.generation != generation) { continue; }
		texture.levelsUndrawn = false;
		const levels: int32 = mipLevelCount(texture.width, texture.height);
		for (let level = 1; level < levels; level++) {
			drawLevel(context, pipelines, texture, level, context.textureData[index].dataTexels, triangle);
		}
	}
	context.undrawnMips = [];
	doom(context, triangle, generation);
}
