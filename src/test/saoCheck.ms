// ScalableAoPass's CPU side: Heaps' SAO defaults, the uniform block ScalableAO.apply fills, and
// the noise texture, none of which needs a GPU.

import { approx } from "./helpers";
import { vec3, Vec3 } from "../math/math3d";
import { Camera3D, CameraView, CameraError, ProjectionKind } from "../void3d/camera";
import {
	SAO_EYE,
	SAO_FADE,
	SAO_INVERSE_VIEW_PROJ,
	SAO_NOISE,
	SAO_RADIUS,
	SAO_TAPS,
	SAO_UNIFORM_LENGTH,
	SAO_VIEW_DEPTH,
} from "../void3d/gpu3d";
import { SaoBindings, saoFaded, saoNormalAt } from "../void3d/post3d";
import { Vec2f, Vec3f, Vec4f, mat4x4f, vec2f, vec2i, vec4f } from "../shader/std";
import {
	ScalableAoSettings,
	SAO_NOISE_SIZE,
	saoNoisePixels,
	writeSaoBlock,
} from "../void3d/sao";

function perspective(): Camera3D {
	return {
		position: vec3(1.0, 2.0, 3.0),
		yaw: 0.5,
		pitch: -0.25,
		orientation: null,
		nearPlane: 1.0,
		farPlane: 11.0,
		projection: { kind: ProjectionKind.Perspective, fovY: 1.5707963267948966 },
	};
}

function resolvedView(camera: Camera3D): CameraView {
	const result: Result<CameraView, CameraError> = camera.resolve(320, 180);
	if (!result.ok) { unreachable; }
	return result.value;
}

function blockOf(settings: ScalableAoSettings, camera: Camera3D): Vec<float32> {
	let out: Vec<float32> = new Array(SAO_UNIFORM_LENGTH);
	writeSaoBlock(settings, resolvedView(camera), out);
	return out;
}

function accepts(settings: ScalableAoSettings): boolean {
	return settings.valid();
}

test "the settings start as SAO.new's and are refused past SAO's sample and turn bounds" {
	const settings: ScalableAoSettings = ScalableAoSettings.defaults();
	assert settings.numSamples == 20 && settings.numSpiralTurns == 7;
	assert settings.sampleRadius == 1.0 && settings.intensity == 1.0;
	assert approx(settings.bias, 0.01) && settings.noiseScaleX == 10.0;
	assert settings.noiseScaleY == 10.0 && !settings.scalableBias;
	assert settings.startFade === null && settings.fade === null && settings.valid();
	assert !accepts({ ...settings, numSamples: 0 }) && !accepts({ ...settings, numSamples: 128 });
	assert accepts({ ...settings, numSamples: 127 });
	assert !accepts({ ...settings, numSpiralTurns: 16 });
	assert !accepts({ ...settings, sampleRadius: 0.0 });
	assert !accepts({ ...settings, intensity: -1.0 });
	assert !accepts({ ...settings, fade: { start: 5.0, end: 5.0 } });
	assert accepts({ ...settings, startFade: { start: 1.0, end: 2.0 } });
}

test "the block carries the inverse viewProj, the view depth row and half the y scale as fovTan" {
	const camera: Camera3D = perspective();
	const view: CameraView = resolvedView(camera);
	const out: Vec<float32> = blockOf(ScalableAoSettings.defaults(), camera);
	let matrix: Vec<float32> = new Array(16);
	view.inverseViewProj.writeTo(matrix, 0);
	for (let i = 0; i < 16; i++) { assert out[SAO_INVERSE_VIEW_PROJ + i] == matrix[i]; }
	const forward: Vec3 = view.basis.forward;
	const ahead: Vec3 = vec3(1.0 + forward.x * 3.0, 2.0 + forward.y * 3.0, 3.0 + forward.z * 3.0);
	const depth: float32 = out[SAO_VIEW_DEPTH] * ahead.x + out[SAO_VIEW_DEPTH + 1] * ahead.y +
		out[SAO_VIEW_DEPTH + 2] * ahead.z + out[SAO_VIEW_DEPTH + 3];
	assert approx(depth, 3.0);
	assert out[SAO_RADIUS] == 1.0 && out[SAO_RADIUS + 1] == 1.0;
	assert approx(out[SAO_RADIUS + 2], 0.01) && approx(view.projectionY, 1.0);
	assert approx(out[SAO_RADIUS + 3], 0.5);
	assert out[SAO_TAPS] == 20.0 && out[SAO_TAPS + 1] == 7.0;
	assert out[SAO_TAPS + 2] == 0.0 && out[SAO_TAPS + 3] == 0.0;
	assert out[SAO_NOISE] == 10.0 && out[SAO_NOISE + 1] == 10.0;
	assert out[SAO_EYE] == 1.0 && out[SAO_EYE + 1] == 2.0 && out[SAO_EYE + 2] == 3.0;
}

test "an orthographic camera and the scalable bias set their flags" {
	const ortho: Camera3D = {
		...perspective(),
		projection: { kind: ProjectionKind.Orthographic, worldPerTexel: 0.1, snap: false },
	};
	const settings: ScalableAoSettings = { ...ScalableAoSettings.defaults(), scalableBias: true };
	const out: Vec<float32> = blockOf(settings, ortho);
	assert out[SAO_TAPS + 2] == 1.0 && out[SAO_TAPS + 3] == 1.0;
	assert approx(out[SAO_RADIUS + 3], resolvedView(ortho).projectionY * 0.5);
}

test "a fade left off leaves the occlusion as it is, at any distance" {
	const out: Vec<float32> = blockOf(ScalableAoSettings.defaults(), perspective());
	const fade = (distance: float32): float32 => saoFaded(0.25, distance, out[SAO_FADE],
		out[SAO_FADE + 1], out[SAO_FADE + 2], out[SAO_FADE + 3]);
	assert fade(0.0) == 0.25 && fade(1.0) == 0.25 && fade(1000.0) == 0.25;
	assert fade(1000000.0) == 0.25;
	const faded: ScalableAoSettings = {
		...ScalableAoSettings.defaults(),
		startFade: { start: 1.0, end: 2.0 },
		fade: { start: 10.0, end: 20.0 },
	};
	const set: Vec<float32> = blockOf(faded, perspective());
	assert set[SAO_FADE] == 1.0 && set[SAO_FADE + 1] == 2.0;
	assert set[SAO_FADE + 2] == 10.0 && set[SAO_FADE + 3] == 20.0;
}

test "the noise is genNoise(128)'s grey opaque texels, the same on every run" {
	const pixels: Vec<uint32> = saoNoisePixels();
	assert pixels.length == SAO_NOISE_SIZE * SAO_NOISE_SIZE && SAO_NOISE_SIZE == 128;
	const again: Vec<uint32> = saoNoisePixels();
	let sum: float64 = 0.0;
	let distinct: boolean = false;
	for (let i = 0; i < pixels.length; i++) {
		const texel: uint32 = pixels[i];
		const n: uint32 = texel & 255;
		assert texel == again[i] && (texel >> 24) == 255;
		assert ((texel >> 8) & 255) == n && ((texel >> 16) & 255) == n;
		if (texel != pixels[0]) { distinct = true; }
		sum = sum + (n as float64);
	}
	const mean: float64 = sum / (pixels.length as float64);
	assert distinct && mean > 120.0 && mean < 135.0;
}

const DEPTH_WIDTH: int32 = 8;
const DEPTH_HEIGHT: int32 = 6;

// The depth of the nearer of two planes, each a point and a normal, over a small target.
function depthOf(view: CameraView, planes: Vec<Vec3>): SaoBindings {
	const texels: float32[] = [];
	for (let y = 0; y < DEPTH_HEIGHT; y++) {
		for (let x = 0; x < DEPTH_WIDTH; x++) {
			const ndc = ndcAt(x, y);
			const from = unprojected(view, ndc, 0.0);
			const to = unprojected(view, ndc, 1.0);
			let nearest: float32 = 1.0;
			for (let k = 0; k < (planes.length as int32); k += 2) {
				const slope = planes[k + 1].dot(to - from);
				const t = planes[k + 1].dot(planes[k] - from) / slope;
				const hit = from + (to - from).scaled(t);
				const m = view.viewProj;
				const depth = (hit.x * m.m13 + hit.y * m.m23 + hit.z * m.m33 + m.m43) /
					(hit.x * m.m14 + hit.y * m.m24 + hit.z * m.m34 + m.m44);
				if (depth > 0.0 && depth < nearest) { nearest = depth; }
			}
			for (const v of [nearest, 0.0 as float32, 0.0 as float32, 1.0 as float32]) { texels.push(v); }
		}
	}
	let out: Vec<float32> = new Array(SAO_UNIFORM_LENGTH);
	writeSaoBlock(ScalableAoSettings.defaults(), view, out);
	const column = (at: int32): Vec4f => vec4f(out[at], out[at + 1], out[at + 2], out[at + 3]);
	return {
		saoDepth: { width: DEPTH_WIDTH, height: DEPTH_HEIGHT, texels: texels },
		saoNoiseTexture: { width: 0, height: 0, texels: [] },
		saoNoiseSampler: { nearest: true },
		saoParams: { saoInverseViewProj: mat4x4f(column(0), column(4), column(8), column(12)) },
	};
}

function ndcAt(x: int32, y: int32): Vec2f {
	return vec2f(((x as float32) + 0.5) / (DEPTH_WIDTH as float32) * 2.0 - 1.0,
		1.0 - ((y as float32) + 0.5) / (DEPTH_HEIGHT as float32) * 2.0);
}

function unprojected(view: CameraView, ndc: Vec2f, depth: float32): Vec3 {
	const m = view.inverseViewProj;
	const w = ndc.x * m.m14 + ndc.y * m.m24 + depth * m.m34 + m.m44;
	return vec3((ndc.x * m.m11 + ndc.y * m.m21 + depth * m.m31 + m.m41) / w,
		(ndc.x * m.m12 + ndc.y * m.m22 + depth * m.m32 + m.m42) / w,
		(ndc.x * m.m13 + ndc.y * m.m23 + depth * m.m33 + m.m43) / w);
}

function normalAt(b: SaoBindings, x: int32, y: int32): Vec3f {
	return saoNormalAt(b, vec2i(x, y), ndcAt(x, y), vec2f(2.0 / (DEPTH_WIDTH as float32), 0.0),
		vec2f(0.0, -2.0 / (DEPTH_HEIGHT as float32)));
}

function faces(n: Vec3f, expected: Vec3): boolean {
	return Math.abs(n.x - expected.x) < 0.01 && Math.abs(n.y - expected.y) < 0.01 && Math.abs(n.z - expected.z) < 0.01;
}

test "the normal is the drawn surface's, toward the camera, on every pixel to the screen's edge" {
	const cameras: Vec<Camera3D> = [perspective(), {
		...perspective(), projection: { kind: ProjectionKind.Orthographic, worldPerTexel: 0.5, snap: false },
	}];
	for (const camera of cameras) {
		const view: Result<CameraView, CameraError> = camera.resolve(DEPTH_WIDTH, DEPTH_HEIGHT);
		assert view.ok;
		if (!view.ok) { return; }
		const back: Vec3 = view.value.basis.forward.scaled(-1.0);
		const tilted: Vec3 = (back + view.value.basis.up.scaled(0.4) + view.value.basis.right.scaled(0.2)).normalized();
		const b = depthOf(view.value, [view.value.eye - back.scaled(4.0), tilted]);
		for (let y = 0; y < DEPTH_HEIGHT; y++) {
			for (let x = 0; x < DEPTH_WIDTH; x++) { assert faces(normalAt(b, x, y), tilted); }
		}
	}
}

test "beside a step in depth the normal is still the surface's own" {
	const view: Result<CameraView, CameraError> = perspective().resolve(DEPTH_WIDTH, DEPTH_HEIGHT);
	assert view.ok;
	if (!view.ok) { return; }
	const back: Vec3 = view.value.basis.forward.scaled(-1.0);
	const b = depthOf(view.value, [view.value.eye - back.scaled(6.0), back]);
	const nearer = depthOf(view.value, [view.value.eye - back.scaled(3.0), back]);
	for (let y = 0; y < DEPTH_HEIGHT; y++) {
		for (let x = 0; x < DEPTH_WIDTH / 2; x++) {
			const at: int32 = (y * DEPTH_WIDTH + x) * 4;
			b.saoDepth.texels[at] = nearer.saoDepth.texels[at];
		}
	}
	for (let x = 0; x < DEPTH_WIDTH; x++) { assert faces(normalAt(b, x, 3), back); }
}
