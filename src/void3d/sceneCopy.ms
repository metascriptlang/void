// The scene behind a material with transmission: three.js copies the opaque colour and its mips before
// it draws a transmissive object (WebGLRenderer.js renderTransmissionPass @61de141), once a frame. A
// renderer asks through sceneCopyHook.ms, so an app without usePhysicalMaterials has no such pass.

import { FilterMode, Wrap } from "../gpu/state";
import { PixelFormat } from "../gpu/door";
import { PipelineCache, devicePipelines } from "../gpu/pipeline";
import { RenderTarget, asTexture, close, resize, unallocated } from "../gpu/target";
import { mipSide } from "../gpu/doorGpu.ms";
import { shaderProgram } from "../shader/program";
import { Vec4f, textureSampleLevel } from "../shader/std";
import { DrawContext, addTargetTexture, hasTexture, retainTexture } from "./draw";
import { LevelViews } from "./levelViews";
import { MipBindings, drawOver, reduceLevel } from "./mipGeneration";
import { PostInput, fullscreenVs } from "./post3d";
import { copyScenesWith } from "./sceneCopyHook";
import { TextureAlpha, TextureId } from "./texture";
import { TextureMipFilter } from "./textureMip";
import { BufferId, ImageViewId } from "../gpu/handles";

// One texel to one, so a sampler between texels still reads the texel itself.
export function sceneCopyFs(input: PostInput, b: MipBindings): Vec4f {
	return textureSampleLevel(b.mipSource, b.mipSampler, input.position.xy / b.mipParams.mipSize.xy, 0.0);
}

shaderProgram(sceneCopyProgram, fullscreenVs, sceneCopyFs);

interface SceneCopy {
	context: DrawContext;
	target: RenderTarget;
	texture: TextureId;
	levels: LevelViews;
}

let copies: Vec<SceneCopy> = [];

function copyIn(context: DrawContext): SceneCopy | null {
	dropUnheld();
	for (const copy of copies) { if (copy.context.serial == context.serial) { return copy; } }
	return null;
}

// A copy whose last holder released its texture, or whose context was closed.
function dropUnheld(): void {
	if (copies.every((copy) => copy.context.hasTexture(copy.texture))) { return; }
	let kept: Vec<SceneCopy> = [];
	for (const copy of copies) {
		if (copy.context.hasTexture(copy.texture)) { kept.push(copy); continue; }
		copy.levels.drop();
		copy.target.close();
	}
	copies = move kept;
}

// The texture the materials of `context` look through, one a context. Each call takes one hold, which
// its caller ends with releaseTexture.
export function holdSceneCopy(context: DrawContext): TextureId | null {
	const known = copyIn(context);
	if (known !== null) { return retainTexture(context, known.texture).ok ? known.texture : null; }
	const target: RenderTarget = RenderTarget.unallocated(PixelFormat.Rgba8, true, true);
	target.resize(1, 1);
	const added = addTargetTexture(
		context, target, FilterMode.Linear, Wrap.Clamp, TextureAlpha.Straight, TextureMipFilter.Nearest,
	);
	if (!added.ok) { return null; }
	copies.push({ context: context, target: target, texture: added.value, levels: LevelViews.none() });
	return added.value;
}

// Between two passes over `scene`. An Rgba8 scene is stored encoded and is averaged decoded.
function takeScene(context: DrawContext, scene: RenderTarget, triangle: BufferId): void {
	const copy = copyIn(context);
	if (copy === null) { return; }
	const target: RenderTarget = copy.target;
	target.resize(scene.width, scene.height, scene.format);
	copy.levels.follow(target);
	const views: Vec<ImageViewId> = copy.levels.views;
	const pipelines: PipelineCache = devicePipelines();
	drawOver(context, pipelines, sceneCopyProgram, scene.asTexture(), views[0], target.format,
		target.width, target.height, false, triangle);
	for (let level = 1; level < views.length; level++) {
		reduceLevel(context, pipelines, views[level - 1], views[level], target.format,
			mipSide(target.width, level), mipSide(target.height, level),
			target.format == PixelFormat.Rgba8, triangle);
	}
}

export function copyScenes(): void {
	copyScenesWith({
		texture: (context: DrawContext): TextureId | null => {
			const copy = copyIn(context);
			return copy === null ? null : copy.texture;
		},
		take: takeScene,
	});
}
