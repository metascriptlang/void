// The attached environment drawn behind the scene along each pixel's view ray, turned and scaled
// as its light is: one fullscreen triangle at the far plane after the opaque list, depth-tested
// and not written, so only pixels nothing opaque covered show the sky.

import { Mat4 } from "../math/math3d";
import { Compare, Face, RenderState } from "../gpu/state";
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
	Mat4x4f,
	Sampler,
	TextureCube,
	Vec3f,
	Vec4f,
	binding,
	builtin,
	min,
	normalize,
	textureSampleLevel,
	vec3f,
	vec4f,
} from "../shader/std";
import { FullscreenAttributes } from "./post3d";
import { linearToSrgb, toneCurved } from "./shader3d";
import { Environment, specLevels } from "./environment";
import "../gpu/cubeTarget";
import { BufferId, ImageViewId, PipelineId } from "../gpu/handles";

// Env draws the source cube, Irrad the diffuse one; a flat colour behind the scene is the
// preset's background.
export enum SkyMode {
	Hide,
	Env,
	Irrad,
}

export struct SkyVaryings {
	ndc: Vec4f;
	@builtin(position) clip: Vec4f;
}

export struct SkyInput {
	ndc: Vec4f;
	@builtin(position) position: Vec4f;
}

// skyLook: x the light's power squared, y the mip read, z hdrMax. skyTurn: the cosine and sine of
// the environment's rotation, z the depth of the far plane. skyTone: the scene's frame vector
// (FRAME_TIME..FRAME_TONE_MODE), so the sky is exposed and encoded as every scene program's colour
// is.
export struct SkyParams {
	skyInverseViewProj: Mat4x4f;
	skyLook: Vec4f;
	skyTurn: Vec4f;
	skyTone: Vec4f;
}

export struct SkyBindings {
	@binding(0) skyCube: TextureCube;
	@binding(0) skySampler: Sampler;
	@binding(0) skyParams: SkyParams;
}

const SKY_PARAMS_FLOATS: int32 = 28;
const SKY_LOOK: int32 = 16;
const SKY_TURN: int32 = 20;
const SKY_TONE: int32 = 24;

export struct SkyVertexBindings {
	@binding(0) skyParams: SkyParams;
}

export function skyVs(input: FullscreenAttributes, b: SkyVertexBindings): SkyVaryings {
	return {
		ndc: vec4f(input.position, 0.0, 0.0),
		clip: vec4f(input.position, b.skyParams.skyTurn.z, 1.0),
	};
}

// The ray through this pixel: two points on it, at clip depths inside the volume under either depth
// convention, so neither a far plane at infinity nor the backend's near depth matters.
export function skyDirection(ndc: Vec4f, inverseViewProj: Mat4x4f): Vec3f {
	const near = inverseViewProj * vec4f(ndc.x, ndc.y, 0.0, 1.0);
	const far = inverseViewProj * vec4f(ndc.x, ndc.y, 0.5, 1.0);
	return normalize(far.xyz / far.w - near.xyz / near.w);
}

export function skyFs(input: SkyInput, b: SkyBindings): Vec4f {
	const d = skyDirection(input.ndc, b.skyParams.skyInverseViewProj);
	const turn = b.skyParams.skyTurn;
	const look = b.skyParams.skyLook;
	const tone = b.skyParams.skyTone;
	const turned = vec3f(d.x * turn.x - d.z * turn.y, d.y, d.x * turn.y + d.z * turn.x);
	const texel = textureSampleLevel(b.skyCube, b.skySampler, turned, look.y).rgb;
	const color = min(texel, vec3f(look.z)) * look.x;
	if (tone.z == 1.0) {
		return vec4f(color, 1.0);
	}
	return vec4f(linearToSrgb(toneCurved(color * tone.y, tone.w)), 1.0);
}

shaderProgram(skyProgram, skyVs, skyFs);

export interface SkyPass {
	mode: SkyMode;
	// 0 draws the source sharp, 1 the specular cube's roughest mip.
	blur: float32;
	pipelines: PipelineCache;
	params: Vec<float32>;
	bindings: Vec<uint32>;
	closed: boolean;
}

export function hidden(this typeof SkyPass): SkyPass {
	return {
		mode: SkyMode.Hide,
		blur: 0.0,
		pipelines: devicePipelines(),
		params: new Array(SKY_PARAMS_FLOATS),
		bindings: new Array(BINDING_LENGTH),
		closed: false,
	};
}

export function shows(this sky: SkyPass): boolean {
	return sky.mode != SkyMode.Hide;
}

// The sky's pass: no culling, tested against the scene's depth at the far plane, never written.
export function skyState(): RenderState {
	return RenderState.defaults()
		.withCulling(Face.None)
		.withDepth(false, Compare.LessEqual);
}

// The cube `sky` reads from `environment`, and its mip.
function cubeOf(sky: SkyPass, environment: Environment): ImageViewId {
	if (sky.mode == SkyMode.Irrad) { return environment.diffuse.asTexture(); }
	if (sky.blur > 0.0) { return environment.specular.asTexture(); }
	return environment.env.asTexture();
}

function lodOf(sky: SkyPass, environment: Environment): float32 {
	if (sky.mode == SkyMode.Irrad) { return 0.0; }
	return sky.blur * (environment.specLevels() as float32);
}

// skyInverseViewProj, from the view-projection at the head of the scene's camera block.
export function writeSkyCamera(params: Span<float32>, camera: Readonly<Span<float32>>): void {
	const viewProj: Mat4 = {
		m11: camera[0], m12: camera[1], m13: camera[2], m14: camera[3],
		m21: camera[4], m22: camera[5], m23: camera[6], m24: camera[7],
		m31: camera[8], m32: camera[9], m33: camera[10], m34: camera[11],
		m41: camera[12], m42: camera[13], m43: camera[14], m44: camera[15],
	};
	viewProj.inverse().writeTo(params, 0);
}

// The parameters skyFs reads, from the scene's camera block and its frame block values.
export function writeSkyParams(
	sky: SkyPass,
	environment: Environment,
	camera: Readonly<Span<float32>>,
	frame: Readonly<Span<float32>>,
	reversedDepth: boolean = false,
): void {
	writeSkyCamera(sky.params, camera);
	sky.params[SKY_LOOK] = environment.power * environment.power;
	sky.params[SKY_LOOK + 1] = lodOf(sky, environment);
	// PENDING3D: sky-clamps-at-hdr-max
	sky.params[SKY_LOOK + 2] = environment.hdrMax;
	sky.params[SKY_LOOK + 3] = 0.0;
	sky.params[SKY_TURN] = Math.cos(environment.rotation as float64) as float32;
	sky.params[SKY_TURN + 1] = Math.sin(environment.rotation as float64) as float32;
	sky.params[SKY_TURN + 2] = reversedDepth ? 0.0 : 1.0;
	sky.params[SKY_TURN + 3] = 0.0;
	for (let i = 0; i < 4; i++) { sky.params[SKY_TONE + i] = frame[i]; }
}

// Into the scene pass that is open, after its opaque list: `triangle` is the core's screen
// triangle, `targets` the pass's layout.
export function drawSky(
	sky: SkyPass,
	environment: Environment,
	triangle: BufferId,
	targets: TargetLayout,
): void {
	if (sky.closed) { stopOnClosedSky("drawSky"); }
	const pipeline: PipelineId = pipelineFor(sky.pipelines, skyProgram, programLayout(skyProgram),
		false, skyState(), targets);
	applyPipeline(pipeline);
	for (let i = 0; i < BINDING_LENGTH; i++) { sky.bindings[i] = 0; }
	sky.bindings[BINDING_VERTEX_BUFFER] = triangle;
	sky.bindings[BINDING_VIEW] = cubeOf(sky, environment);
	sky.bindings[BINDING_SAMPLER] = environment.sampler;
	applyBindings(sky.bindings);
	applyUniforms(0, sky.params);
	draw(0, 3, 1);
}

export function closeSky(sky: SkyPass): void {
	if (sky.closed) { stopOnClosedSky("closeSky"); }
	sky.closed = true;
}

function stopOnClosedSky(call: string): void {
	console.log(`void3d sky: ${call} on a sky that was closed`);
	unreachable;
}
