import { readFile } from "std/fs";
import { JsonValue } from "std/serialize/json/types";
import { Mat4, Vec3, vec3 } from "../math/math3d";
import { RenderAlignment } from "../particles/asset";
import { Camera3D, CameraBasis, CameraView, ProjectionKind } from "../void3d/camera";
import { resolvedView } from "./cameraHelpers";

// The captures of tests/unity/goldens: Unity is left-handed and Void right-handed, so every point
// and vector crosses with z negated.

const GOLDEN_DIR: string = "tests/unity/goldens/";
export const TEXEL_WIDTH: int32 = 300;
export const TEXEL_HEIGHT: int32 = 200;

export function golden(name: string): JsonValue {
	const text = readFile(`${GOLDEN_DIR}${name}.json`);
	if (!text.ok) { unreachable; }
	const parsed = JSON.parseValue(text.value);
	if (!parsed.ok) { unreachable; }
	return parsed.value;
}

export function numberAt(v: JsonValue, k: int32): float32 {
	return v.at(k).asNumber() as float32;
}

export function flipped(v: JsonValue): Vec3 {
	return vec3(numberAt(v, 0), numberAt(v, 1), -numberAt(v, 2));
}

export function alignmentOf(name: string, replay: string): RenderAlignment {
	if (name == "View") { return RenderAlignment.View; }
	if (name == "World") { return RenderAlignment.World; }
	if (name == "Local") { return RenderAlignment.Local; }
	if (name == "Facing") { return RenderAlignment.Facing; }
	if (name == "Velocity") { return RenderAlignment.Velocity; }
	console.log(`unity parity: alignment ${name} has no ${replay} case`);
	unreachable;
}

// The emitter's transform in Void's frame: its axes are the rows, its local +z is the negated
// mirror of Unity's forward.
export function emitterWorld(e: JsonValue): Mat4 {
	const right: Vec3 = flipped(e.getDynamicField("right"));
	const up: Vec3 = flipped(e.getDynamicField("up"));
	const forward: Vec3 = flipped(e.getDynamicField("forward"));
	const at: Vec3 = flipped(e.getDynamicField("pos"));
	return {
		m11: right.x, m12: right.y, m13: right.z, m14: 0.0,
		m21: up.x, m22: up.y, m23: up.z, m24: 0.0,
		m31: -forward.x, m32: -forward.y, m33: -forward.z, m34: 0.0,
		m41: at.x, m42: at.y, m43: at.z, m44: 1.0,
	};
}

export function unityView(cam: JsonValue): CameraView {
	const orientation: CameraBasis = {
		right: flipped(cam.getDynamicField("right")),
		up: flipped(cam.getDynamicField("up")),
		forward: flipped(cam.getDynamicField("forward")),
	};
	let camera: Camera3D = {
		position: flipped(cam.getDynamicField("pos")), yaw: 0.0, pitch: 0.0,
		orientation: orientation, nearPlane: 0.1, farPlane: 200.0,
		projection: { kind: ProjectionKind.Perspective, fovY: 1.0 },
	};
	if (cam.getDynamicField("orthographic").asBoolean()) {
		const half: float32 = cam.getDynamicField("orthographicSize").asNumber() as float32;
		const height: float32 = 2.0 * half;
		camera.projection = {
			kind: ProjectionKind.Orthographic, worldPerTexel: height / (TEXEL_HEIGHT as float32),
			snap: false,
		};
	} else {
		camera.projection = {
			kind: ProjectionKind.Perspective,
			fovY: (cam.getDynamicField("fov").asNumber() * 0.017453292519943295) as float32,
		};
	}
	return resolvedView(camera, TEXEL_WIDTH, TEXEL_HEIGHT);
}
