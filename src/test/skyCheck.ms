import { Vec3, Vec4, vec3 } from "../math/math3d";
import { Wrap } from "../gpu/state";
import {
	Mat4x4f, Sampler, TextureCube, Vec3f, Vec4f, mat4x4f, vec3f, vec4f,
} from "../shader/std";
import { linearToSrgb } from "../void3d/shader3d";
import {
	Camera3D, CameraError, CameraView, ProjectionKind,
} from "../void3d/camera";
import { LIGHT_UNIFORM_LENGTH, VERTEX_UNIFORM_LENGTH } from "../void3d/gpu3d";
import {
	SkyBindings, SkyInput, SkyMode, skyDirection, skyFs, writeSkyCamera,
} from "../void3d/sky";
import {
	ForwardRenderer,
	ForwardError,
	FORWARD_UNIFORM_LENGTH,
	closeForward,
	prepareFrame,
	setSky,
} from "../void3d/forwardRenderer";
import { DrawContext, DrawItem, closeContext } from "../void3d/draw";

const CLEAR: Vec4 = { x: 0.0, y: 0.0, z: 0.0, w: 0.0 };
const NEAREST: Sampler = { nearest: true, wrap: Wrap.Clamp };
const WIDTH: int32 = 64;
const HEIGHT: int32 = 48;

function close(actual: float32, expected: float32): boolean {
	return Math.abs(actual - expected) < 0.0001;
}

function closeTo(actual: Vec3f, expected: Vec3): boolean {
	return close(actual.x, expected.x) && close(actual.y, expected.y) &&
		close(actual.z, expected.z);
}

function viewOf(yaw: float32, pitch: float32): CameraView {
	const camera: Camera3D = {
		position: vec3(3.0, -2.0, 5.0),
		yaw: yaw,
		pitch: pitch,
		orientation: null,
		nearPlane: 0.1,
		farPlane: 100.0,
		projection: { kind: ProjectionKind.Perspective, fovY: 1.0 },
		zoom: null,
		viewX: 0.0,
		viewY: 0.0,
	};
	const resolved: Result<CameraView, CameraError> = camera.resolve(WIDTH, HEIGHT);
	if (!resolved.ok) { unreachable; }
	return resolved.value;
}

function cameraBlock(yaw: float32, pitch: float32): Vec<float32> {
	let block: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
	viewOf(yaw, pitch).writeCameraBlock(block);
	return block;
}

// The uniform block as the GPU reads it: four floats a column.
function inverseOf(camera: Readonly<Span<float32>>): Mat4x4f {
	let params: Vec<float32> = new Array(16);
	writeSkyCamera(params, camera);
	return mat4x4f(
		vec4f(params[0], params[1], params[2], params[3]),
		vec4f(params[4], params[5], params[6], params[7]),
		vec4f(params[8], params[9], params[10], params[11]),
		vec4f(params[12], params[13], params[14], params[15]),
	);
}

// A cube of one texel a face, face i holding i + 1 in red.
function faceCube(): TextureCube {
	const texels: float32[] = [];
	for (let face = 0; face < 6; face++) {
		texels.push((face + 1) as float32);
		texels.push(0.0);
		texels.push(0.0);
		texels.push(1.0);
	}
	return { size: 1, texels };
}

function bindings(
	inverse: Mat4x4f, power: float32, hdrMax: float32, turn: float32, linear: boolean,
): SkyBindings {
	return {
		skyCube: faceCube(),
		skySampler: NEAREST,
		skyParams: {
			skyInverseViewProj: inverse,
			skyLook: vec4f(power * power, 0.0, hdrMax, 0.0),
			skyTurn: vec4f(Math.cos(turn) as float32, Math.sin(turn) as float32, 0.0, 0.0),
			skyTone: vec4f(0.0, 1.0, (linear ? 1.0 : 0.0) as float32, 0.0),
		},
	};
}

const CENTRE: Vec4f = vec4f(0.0, 0.0, 0.0, 0.0);
const AT_CENTRE: SkyInput = { ndc: CENTRE, position: CENTRE };

test "the sky's centre ray is the camera's forward axis, whatever way it looks" {
	for (const yaw of [0.0, 0.7, -2.1]) {
		for (const pitch of [0.0, 0.4, -1.2]) {
			const view = viewOf(yaw as float32, pitch as float32);
			const inverse = inverseOf(cameraBlock(yaw as float32, pitch as float32));
			assert closeTo(skyDirection(CENTRE, inverse), view.basis.forward);
		}
	}
}

test "a ray off centre leans toward the camera's right and up, not away" {
	const view = viewOf(0.3, 0.2);
	const inverse = inverseOf(cameraBlock(0.3, 0.2));
	const right = skyDirection(vec4f(0.9, 0.0, 0.0, 0.0), inverse);
	const up = skyDirection(vec4f(0.0, 0.9, 0.0, 0.0), inverse);
	const basisRight = view.basis.right;
	const basisUp = view.basis.up;
	assert right.x * basisRight.x + right.y * basisRight.y + right.z * basisRight.z > 0.3;
	assert up.x * basisUp.x + up.y * basisUp.y + up.z * basisUp.z > 0.3;
}

test "the sky reads the cube face the ray meets, turned and scaled as the light" {
	const inverse = inverseOf(cameraBlock(0.0, 0.0));
	const ahead = skyFs(AT_CENTRE, bindings(inverse, 1.0, 100.0, 0.0, true));
	assert ahead.x == 6.0 && ahead.w == 1.0;
	const turned = skyFs(AT_CENTRE, bindings(inverse, 1.0, 100.0, 1.5707963, true));
	assert turned.x == 1.0;
	const bright = skyFs(AT_CENTRE, bindings(inverse, 2.0, 100.0, 0.0, true));
	assert bright.x == 24.0;
}

test "the sky is clamped to hdrMax before its power, and encoded for an LDR target" {
	const inverse = inverseOf(cameraBlock(0.0, 0.0));
	const clamped = skyFs(AT_CENTRE, bindings(inverse, 1.0, 2.0, 0.0, true));
	assert clamped.x == 2.0;
	const dim = skyFs(AT_CENTRE, bindings(inverse, 0.1, 100.0, 0.0, false));
	assert close(dim.x, linearToSrgb(vec3f(0.06, 0.0, 0.0)).x);
	const saturated = skyFs(AT_CENTRE, bindings(inverse, 1.0, 100.0, 0.0, false));
	assert close(saturated.x, 1.0);
}

test "a frame showing a sky with no environment attached is refused before any GPU work" {
	const context: DrawContext = DrawContext.withUniformCapacity(FORWARD_UNIFORM_LENGTH);
	const made: Result<ForwardRenderer, ForwardError> = ForwardRenderer.create(context, CLEAR);
	if (!made.ok) { unreachable; }
	const renderer: ForwardRenderer = made.value;
	let items: Vec<DrawItem> = [];
	const camera: Vec<float32> = new Array(VERTEX_UNIFORM_LENGTH);
	const lights: Vec<float32> = new Array(LIGHT_UNIFORM_LENGTH);
	renderer.core.changed = false;
	setSky(renderer, SkyMode.Env, 0.5);
	assert renderer.core.changed && renderer.sky.blur == 0.5;
	const refused = prepareFrame(renderer, items, camera, lights, WIDTH, HEIGHT);
	assert !refused.ok && refused.error == ForwardError.SkyWithoutEnvironment;
	assert renderer.colorTarget.image == 0 && renderer.core.generation == 0;
	closeForward(renderer);
	closeContext(context);
}
