import {
	DOOR_BUFFER_VERTEX, DOOR_BUFFER_INDEX, PixelFormat, doorMakeTexture,
	doorMakeTextureView, doorMakeSampler,
} from "../../gpu/doorGpu.ms";
import { SAMPLER_COUNT } from "../commandFields";
import {
	DrawCommand,
	PROGRAMS_2D, BLEND_MODES, COVERED_SCREEN, DEEP_SCREEN, PIPELINE_SLOTS, PIPELINE_TARGETS,
	shaderPipelineSlot,
} from "../displayList";
import { Vec2f } from "../../shader/std";
import { SPRITE_CORNERS } from "../shader2d";
import { fail } from "./command";
import { makeStaticBuffer } from "./buffers";
import { ReplayPass } from "./input";
import {
	BufferId, ImageViewId, NO_BUFFER, NO_PIPELINE, NO_SAMPLER, NO_VIEW, PipelineId, SamplerId,
} from "../../gpu/handles";

export const RGBA8: int32 = PixelFormat.Rgba8 as int32;
const SAMPLER_NEAREST: int32 = 0;
const SAMPLER_LINEAR: int32 = 1;
const SAMPLER_CLAMP: int32 = 0;
const SAMPLER_REPEAT: int32 = 1;

function cornerFloats(corners: Readonly<Span<Vec2f>>): float32[] {
	const out: float32[] = [];
	for (const c of corners) {
		out.push(c.x);
		out.push(c.y);
	}
	return out;
}

// TL TR BR BL, drawn as two triangles by index, as Bevy draws a sprite (bevy_sprite
// render/mod.rs `draw_indexed(0..6, 0, range)`): four vertex invocations per instance, not six.
const UNIT_QUAD: float32[] = cornerFloats([
	SPRITE_CORNERS[0], SPRITE_CORNERS[1], SPRITE_CORNERS[2], SPRITE_CORNERS[5],
]);
const UNIT_QUAD_INDICES: uint16[] = [0, 1, 2, 0, 2, 3];
const FULLSCREEN_QUAD: float32[] = [
	-1.0, -1.0, 0.0, 0.0, 1.0, -1.0, 1.0, 0.0, 1.0, 1.0, 1.0, 1.0,
	-1.0, -1.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0, -1.0, 1.0, 0.0, 1.0,
];
const WHITE_TEXEL: uint8[] = [255, 255, 255, 255];

class DeviceResources {
	unitQuad: BufferId = NO_BUFFER;
	unitQuadIndices: BufferId = NO_BUFFER;
	fsQuad: BufferId = NO_BUFFER;
	whiteView: ImageViewId = NO_VIEW;
	samplers: SamplerId[] = new Array<SamplerId>(SAMPLER_COUNT);
	pipelines: PipelineId[] = new Array<PipelineId>(PIPELINE_SLOTS);
}

export const device: DeviceResources = new DeviceResources();

export function void2dWhiteView(): ImageViewId { return device.whiteView; }

export function void2dSetPipeline(slot: int32, pipeline: PipelineId): void {
	if (slot < 0) { fail(`void2d: no pipeline slot ${slot}`); }
	while ((device.pipelines.length as int32) <= slot) { device.pipelines.push(NO_PIPELINE); }
	device.pipelines[slot] = pipeline;
}

export function pipelineAt(shader: int32, program: int32, target: int32, blend: int32): PipelineId {
	const inRange: boolean = shader >= 0 && program >= 0 && program < PROGRAMS_2D &&
		target >= 0 && target < PIPELINE_TARGETS && blend >= 0 && blend < BLEND_MODES;
	const slot: int32 = inRange ? shaderPipelineSlot(shader, program, target, blend) : -1;
	const made: boolean = inRange && slot < (device.pipelines.length as int32);
	const id: PipelineId = made ? device.pipelines[slot] : NO_PIPELINE;
	if (id == NO_PIPELINE) {
		fail(
			`void2d: replay reached shader ${shader} program ${program}, ` +
			`${["screen", "offscreen", "deep screen", "covered screen"][target]} target, ` +
			`blend ${blend}, which was not prepared`,
		);
	}
	return id;
}

function passTarget(cmd: DrawCommand, pass: ReplayPass): int32 {
	if (pass.target || cmd.targetScale != 0.0) { return 1; }
	if (pass.deep) { return DEEP_SCREEN; }
	return pass.covered ? COVERED_SCREEN : 0;
}

export function commandPipeline(
	cmd: DrawCommand, program: int32, pass: ReplayPass,
): PipelineId {
	return pipelineAt(cmd.shader, program, passTarget(cmd, pass), cmd.blend as int32);
}

export function makeDeviceResources(): void {
	device.unitQuad = makeStaticBuffer(DOOR_BUFFER_VERTEX, UNIT_QUAD, "unit quad");
	device.unitQuadIndices = makeStaticBuffer(
		DOOR_BUFFER_INDEX, UNIT_QUAD_INDICES, "unit quad index",
	);
	device.fsQuad = makeStaticBuffer(DOOR_BUFFER_VERTEX, FULLSCREEN_QUAD, "fullscreen quad");
	device.whiteView = doorMakeTextureView(doorMakeTexture(1, 1, RGBA8, WHITE_TEXEL));
	for (let i: int32 = 0; i < SAMPLER_COUNT; i++) {
		const smooth: boolean = (i & 2) != 0;
		const wrap: boolean = (i & 1) != 0;
		device.samplers[i] = doorMakeSampler(
			smooth ? SAMPLER_LINEAR : SAMPLER_NEAREST, wrap ? SAMPLER_REPEAT : SAMPLER_CLAMP,
		);
	}
}

export function forgetPipelines(): void {
	for (let i: int32 = 0; i < (device.pipelines.length as int32); i++) { device.pipelines[i] = NO_PIPELINE; }
}

export function forgetDeviceResources(): void {
	device.unitQuad = NO_BUFFER;
	device.unitQuadIndices = NO_BUFFER;
	device.fsQuad = NO_BUFFER;
	device.whiteView = NO_VIEW;
	for (let i: int32 = 0; i < SAMPLER_COUNT; i++) { device.samplers[i] = NO_SAMPLER; }
}
