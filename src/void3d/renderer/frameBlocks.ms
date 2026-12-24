import {
	LIGHT_UNIFORM_LENGTH,
	LIGHT_COOKIE_MATRIX,
	FRAME_UNIFORM_LENGTH,
	FRAME_TIME,
	FRAME_EXPOSURE,
	FRAME_LINEAR,
	FRAME_TONE_MODE,
	FRAME_CAMERA_POSITION,
	FRAME_OCCLUDED,
	FRAME_ENV_POWER,
	FRAME_ENV_LEVELS,
	FRAME_ENV_COS,
	FRAME_ENV_SIN,
} from "../gpu3d";
import { NO_TEXTURE } from "../texture";
import { Vec3, writeTo } from "../../math/math3d";
import { Environment, specLevels } from "../environment";
import { DrawContext, writeUniforms } from "../draw";
import { writeFog } from "../fog";
import { ToneMode, Renderer } from "./state";
import { CookieMap } from "./lightChecks";

export function frameTime(time: float64, wrap: float64): float32 {
	if (wrap <= 0.0) { return time as float32; }
	return (time - Math.floor(time / wrap) * wrap) as float32;
}

// h3d.shader.pbr.ToneMapping.set_exposure: exposureExp = Math.exp(exposure).
export function exposureMultiplier(stops: float32): float32 {
	return Math.exp(stops) as float32;
}

function writeEnvironment(renderer: Renderer): void {
	const environment: Environment | null = renderer.environment;
	if (environment === null) {
		renderer.frameValues[FRAME_ENV_POWER] = 0.0;
		renderer.frameValues[FRAME_ENV_LEVELS] = 0.0;
		renderer.frameValues[FRAME_ENV_COS] = 1.0;
		renderer.frameValues[FRAME_ENV_SIN] = 0.0;
		return;
	}
	renderer.frameValues[FRAME_ENV_POWER] = environment.power * environment.power;
	renderer.frameValues[FRAME_ENV_LEVELS] = environment.specLevels() as float32;
	renderer.frameValues[FRAME_ENV_COS] = Math.cos(environment.rotation as float64) as float32;
	renderer.frameValues[FRAME_ENV_SIN] = Math.sin(environment.rotation as float64) as float32;
}

export function writeLightValues(
	renderer: Renderer,
	lights: Readonly<Span<float32>>,
	cookie: CookieMap | null,
): void {
	for (let i = 0; i < LIGHT_UNIFORM_LENGTH; i++) { renderer.lightValues[i] = lights[i]; }
	const matrixPart: Span<float32> =
		renderer.lightValues[LIGHT_COOKIE_MATRIX..LIGHT_COOKIE_MATRIX + 16];
	if (cookie !== null) {
		cookie.matrix.writeTo(matrixPart, 0);
	} else {
		for (let i = 0; i < 16; i++) { matrixPart[i] = 0.0; }
	}
	renderer.cookie = cookie === null ? NO_TEXTURE : cookie.texture;
}

function writeLateFrameBlock(renderer: Renderer): void {
	const context: DrawContext = renderer.context;
	for (let i = 0; i < FRAME_UNIFORM_LENGTH; i++) {
		renderer.lateFrameValues[i] = renderer.frameValues[i];
	}
	writeFog(renderer.lateFrameValues, null, 1.0);
	renderer.lateFrameValues[FRAME_OCCLUDED] = 0.0;
	renderer.lateFrameValues[FRAME_EXPOSURE] = 1.0;
	renderer.lateFrameValues[FRAME_LINEAR] = 0.0;
	renderer.lateFrameValues[FRAME_TONE_MODE] = ToneMode.Linear as float32;
	if (!writeUniforms(context, renderer.lateFrameBlock, renderer.lateFrameValues).ok) {
		unreachable;
	}
}

export function writeFrameBlocks(renderer: Renderer): void {
	const context: DrawContext = renderer.context;
	renderer.time = renderer.time + renderer.elapsedTime;
	renderer.frameValues[FRAME_TIME] = frameTime(renderer.time, renderer.timeWrap);
	renderer.frameValues[FRAME_EXPOSURE] = exposureMultiplier(renderer.exposure);
	renderer.frameValues[FRAME_LINEAR] = renderer.linearOutput ? 1.0 : 0.0;
	renderer.frameValues[FRAME_TONE_MODE] = renderer.toneMode as float32;
	renderer.frameValues[FRAME_OCCLUDED] = renderer.occluded ? 1.0 : 0.0;
	const eye: Vec3 | null = renderer.cameraPosition;
	if (eye !== null) {
		renderer.frameValues[FRAME_CAMERA_POSITION] = eye.x;
		renderer.frameValues[FRAME_CAMERA_POSITION + 1] = eye.y;
		renderer.frameValues[FRAME_CAMERA_POSITION + 2] = eye.z;
	}
	writeEnvironment(renderer);
	writeFog(renderer.frameValues, renderer.fog, exposureMultiplier(renderer.exposure));
	if (!writeUniforms(context, renderer.frameBlock, renderer.frameValues).ok) { unreachable; }
	writeLateFrameBlock(renderer);
}
