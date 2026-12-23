// Port of h3d.pass.ScreenFx (and the Copy / Outline passes built on it): a fixed program drawn
// once over the whole target. Heaps draws a Plane2D with its own Pass; here a screen effect is
// an ordinary Material on the Fullscreen layout, drawn as one DrawItem over one triangle, so
// it goes through the same pipeline cache as the scene.

import { identity } from "../math/math3d";
import { Program, ProgramKey, makeVertexBuffer } from "./gpu3d";
import { RenderState, Face, Compare, BlendMode } from "../gpu/state";
import { TargetLayout } from "../gpu/target";
import { PipelineCache, devicePipelines, pipelineFor } from "../gpu/pipeline";
import { programLayout } from "../gpu/door";
import {
	BINDING_LENGTH,
	BINDING_SAMPLER,
	BINDING_VERTEX_BUFFER,
	BINDING_VIEW,
	applyBindings,
	applyPipeline,
	applyUniforms,
	draw,
} from "../gpu/draw";
import { shaderProgram } from "../shader/program";
import {
	Sampler,
	Texture2d,
	Vec4f,
	binding,
	textureSampleLevel,
} from "../shader/std";
import { PostInput, fullscreenVs } from "./post3d";
import { Material, Phase, TypedBlock, UniformBlock } from "./material";
import {
	GpuMesh,
	DrawItem,
	DrawContext,
	MeshId,
	MaterialId,
	MaterialError,
	HandleError,
	addMaterial,
	releaseMaterial,
	reserveBlock,
	reserveUniforms,
} from "./draw";
import { UniformError } from "./uniformPool";

// One triangle covering clip space; the rasterizer clips it to the target.
const FULLSCREEN_TRIANGLE: Vec<float32> = [
	-1.0, -1.0, 3.0, -1.0, -1.0, 3.0,
];

// ScreenFx's pass: no culling, no depth test or write.
export function screenState(): RenderState {
	return RenderState.defaults()
		.withCulling(Face.None)
		.withDepth(false, Compare.Always);
}

// The mesh every screen effect draws; `vertexBuffer` from makeScreenTriangle.
export function screenMesh(vertexBuffer: uint32): GpuMesh {
	return GpuMesh.fullscreen(vertexBuffer, 3);
}

export function makeScreenTriangle(): uint32 {
	return makeVertexBuffer(FULLSCREEN_TRIANGLE);
}

export function screenItem(mesh: MeshId, material: MaterialId): DrawItem {
	return { mesh: mesh, material: material, world: identity(), order: 0 };
}

export function reserveScreenBlock<T>(
	context: DrawContext,
	slot: int32,
	call: string,
): TypedBlock<T> {
	const reserved: Result<TypedBlock<T>, UniformError> = reserveBlock<T>(context, slot);
	if (reserved.ok) { return reserved.value; }
	stopOnNoRoom(call, reserved.error);
}

export function reserveScreenUniforms(
	context: DrawContext,
	slot: int32,
	length: int32,
	call: string,
): UniformBlock {
	const reserved: Result<UniformBlock, UniformError> = reserveUniforms(context, slot, length);
	if (reserved.ok) { return reserved.value; }
	stopOnNoRoom(call, reserved.error);
}

function stopOnNoRoom(call: string, error: UniformError): never {
	console.log(`void3d: ${call} found no room for a block it was checked to fit: ` +
		`${error.toString()}`);
	unreachable;
}

export function addScreenMaterial(
	context: DrawContext,
	program: Program,
	state: RenderState,
	block: UniformBlock,
	call: string,
): MaterialId {
	return addScreenProgram(context, ProgramKey.of(program), state, block, call);
}

export function addScreenProgram(
	context: DrawContext,
	program: ProgramKey,
	state: RenderState,
	block: UniformBlock,
	call: string,
): MaterialId {
	const added: Result<MaterialId, MaterialError> = addMaterial(context, {
		...Material.keyed(program, state, Phase.Opaque),
		uniforms: block,
	});
	if (added.ok) { return added.value; }
	console.log(`void3d: ${call} could not add its screen material: ${added.error.toString()}`);
	unreachable;
}

export function releaseScreenMaterial(
	context: DrawContext,
	material: MaterialId,
	call: string,
	name: string,
): void {
	const released: Result<int32, HandleError> = releaseMaterial(context, material);
	if (!released.ok) {
		console.log(`void3d: ${call} found ${name} ${released.error.toString()}`);
		unreachable;
	}
}

// scaledCopySize.xy: the pixel size of the pass the copy fills.
export struct ScaledCopyParams {
	scaledCopySize: Vec4f;
}

export struct ScaledCopyBindings {
	@binding(0) scaledSource: Texture2d;
	@binding(0) scaledSampler: Sampler;
	@binding(0) scaledCopyParams: ScaledCopyParams;
}

// The copy that stretches its source over the whole pass, by UV, so a target of any size fills it.
export function scaledCopyFs(input: PostInput, b: ScaledCopyBindings): Vec4f {
	const size = b.scaledCopyParams.scaledCopySize;
	return textureSampleLevel(b.scaledSource, b.scaledSampler, input.position.xy / size.xy, 0.0);
}

shaderProgram(scaledCopyProgram, fullscreenVs, scaledCopyFs);

export interface ScaledCopy {
	pipelines: PipelineCache;
	params: Vec<float32>;
	bindings: Vec<uint32>;
	closed: boolean;
}

export function empty(this typeof ScaledCopy): ScaledCopy {
	return {
		pipelines: devicePipelines(),
		params: new Array(4),
		bindings: new Array(BINDING_LENGTH),
		closed: false,
	};
}

// `source` stretched over the open pass of `width` x `height` pixels, read through `sampler`;
// `over` blends it premultiplied over what the pass holds, else it replaces it.
export function drawScaledCopy(
	copy: ScaledCopy,
	source: uint32,
	sampler: uint32,
	triangle: uint32,
	width: int32,
	height: int32,
	over: boolean,
	targets: TargetLayout,
): void {
	if (copy.closed) { stopOnClosedCopy("drawScaledCopy"); }
	if (width <= 0 || height <= 0) {
		console.log(`void3d: a scaled copy into a ${width}x${height} pass; ` +
			"both sides must be positive");
		unreachable;
	}
	const state: RenderState = over ?
		screenState().withBlendMode(BlendMode.AlphaAdd) : screenState();
	const pipeline: uint32 = pipelineFor(copy.pipelines, scaledCopyProgram,
		programLayout(scaledCopyProgram), false, state, targets);
	applyPipeline(pipeline);
	for (let i = 0; i < BINDING_LENGTH; i++) { copy.bindings[i] = 0; }
	copy.bindings[BINDING_VERTEX_BUFFER] = triangle;
	copy.bindings[BINDING_VIEW] = source;
	copy.bindings[BINDING_SAMPLER] = sampler;
	applyBindings(copy.bindings);
	copy.params[0] = width as float32;
	copy.params[1] = height as float32;
	copy.params[2] = 0.0;
	copy.params[3] = 0.0;
	applyUniforms(0, copy.params);
	draw(0, 3, 1);
}

export function closeScaledCopy(copy: ScaledCopy): void {
	if (copy.closed) { stopOnClosedCopy("closeScaledCopy"); }
	copy.closed = true;
}

function stopOnClosedCopy(call: string): void {
	console.log(`void3d: ${call} on a scaled copy that was closed`);
	unreachable;
}
