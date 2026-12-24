import { shaderProgram } from "../shader/program";
import {
	Texture2d, Texture2dArray, Vec4f, binding, builtin, sampleType, textureLoad, vec2i,
} from "../shader/std";
import { PipelineCache, devicePipelines, pipelineFor } from "../gpu/pipeline";
import { contextGeneration, programLayout } from "../gpu/door";
import { Compare, Face, RenderState } from "../gpu/state";
import { TargetLayout } from "../gpu/target";
import {
	BINDING_LENGTH,
	BINDING_VERTEX_BUFFER,
	BINDING_VIEW,
	applyBindings,
	applyPipeline,
	applyUniforms,
	destroyBuffer,
	draw,
} from "../gpu/draw";
import { PostInput, fullscreenVs } from "./post3d";
import { makeScreenTriangle } from "./screenFx";

export struct DepthCopyParams {
	copiedLayer: Vec4f;
}

export struct DepthCopyBindings {
	@binding(0) @sampleType(unfilterable_float) copiedDepth: Texture2dArray;
	@binding(0) depthCopyParams: DepthCopyParams;
}

export struct DepthCopyOutput {
	@builtin(fragDepth) depth: float32;
}

export function depthCopyFs(input: PostInput, b: DepthCopyBindings): DepthCopyOutput {
	return { depth: textureLoad(b.copiedDepth, vec2i(input.position.xy),
		(b.depthCopyParams.copiedLayer.x + 0.5) as int32, 0).x };
}

shaderProgram(depthCopyProgram, fullscreenVs, depthCopyFs);

export struct SceneDepthCopyBindings {
	@binding(0) @sampleType(unfilterable_float) copiedDepth: Texture2d;
}

export function sceneDepthCopyFs(input: PostInput, b: SceneDepthCopyBindings): DepthCopyOutput {
	return { depth: textureLoad(b.copiedDepth, vec2i(input.position.xy), 0).x };
}

shaderProgram(sceneDepthCopyProgram, fullscreenVs, sceneDepthCopyFs);

// A layer of a depth array, or a scene's depth, into the open depth-only pass of the same size,
// texel for texel, written whatever the pass holds.
export interface DepthCopy {
	pipelines: PipelineCache;
	bindings: Vec<uint32>;
	triangle: uint32;
	generation: int32;
	closed: boolean;
}

export function empty(this typeof DepthCopy): DepthCopy {
	return {
		pipelines: devicePipelines(),
		bindings: new Array(BINDING_LENGTH),
		triangle: 0,
		generation: 0,
		closed: false,
	};
}

export function copyState(): RenderState {
	return RenderState.defaults().withCulling(Face.None).withDepth(true, Compare.Always);
}

export function drawDepthCopy(
	copy: DepthCopy, source: uint32, layer: int32, targets: TargetLayout,
): void {
	if (copy.closed) { stopOnClosedCopy("drawDepthCopy"); }
	bindCopy(copy, depthCopyProgram, source, targets);
	const params: Vec<float32> = [layer as float32, 0.0, 0.0, 0.0];
	applyUniforms(0, params);
	draw(0, 3, 1);
}

export function drawSceneDepthCopy(copy: DepthCopy, source: uint32, targets: TargetLayout): void {
	if (copy.closed) { stopOnClosedCopy("drawSceneDepthCopy"); }
	bindCopy(copy, sceneDepthCopyProgram, source, targets);
	draw(0, 3, 1);
}

function bindCopy(
	copy: DepthCopy, program: int32, source: uint32, targets: TargetLayout,
): void {
	if (copy.triangle == 0 || copy.generation != contextGeneration()) {
		copy.triangle = makeScreenTriangle();
		copy.generation = contextGeneration();
	}
	const pipeline: uint32 = pipelineFor(copy.pipelines, program, programLayout(program), false,
		copyState(), targets);
	applyPipeline(pipeline);
	for (let i = 0; i < BINDING_LENGTH; i++) { copy.bindings[i] = 0; }
	copy.bindings[BINDING_VERTEX_BUFFER] = copy.triangle;
	copy.bindings[BINDING_VIEW] = source;
	applyBindings(copy.bindings);
}

export function closeDepthCopy(copy: DepthCopy): void {
	if (copy.closed) { stopOnClosedCopy("closeDepthCopy"); }
	if (copy.triangle != 0 && copy.generation == contextGeneration()) {
		destroyBuffer(copy.triangle);
	}
	copy.triangle = 0;
	copy.closed = true;
}

function stopOnClosedCopy(call: string): void {
	console.log(`void3d: ${call} on a depth copy that was closed`);
	unreachable;
}
