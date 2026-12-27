// many_cubes.rs's scene, shared by benchCubes (the windowed frame) and flowCubes (its CPU flows
// one by one), so both time the same cubes from the same camera.

import { Mat4, Quat, Vec3, vec3, identity, quatOfRotation } from "../../src/math/math3d";
import { Camera3D, CameraView, CameraError, ProjectionKind } from "../../src/void3d/camera";
import { Transform3D } from "../../src/void3d/scene";
import { MeshData, MeshError, Rgba, addQuad } from "../../src/void3d/meshData";

// WIDTH and HEIGHT of many_cubes.rs, which size the sphere and the cube layout.
export const LAYOUT_WIDTH: float64 = 200.0;
export const LAYOUT_HEIGHT: float64 = 200.0;
// Layout::Sphere's radius; the inverted box around the sphere has side SPHERE_RADIUS * 2.2.
export const SPHERE_RADIUS: float64 = LAYOUT_WIDTH * 2.5;

// Transform::looking_at(target, Vec3::Y): -Z faces the target, +X is up crossed with +Z.
export function lookingAt(eye: Vec3, target: Vec3): Mat4 {
	const back: Vec3 = (eye - target).normalized();
	const across: Vec3 = vec3(0.0, 1.0, 0.0).cross(back);
	if (across.lengthSquared() == 0.0) {
		return { ...identity(), m41: eye.x, m42: eye.y, m43: eye.z };
	}
	const right: Vec3 = across.normalized();
	const up: Vec3 = back.cross(right);
	return {
		m11: right.x, m12: right.y, m13: right.z, m14: 0.0,
		m21: up.x, m22: up.y, m23: up.z, m24: 0.0,
		m31: back.x, m32: back.y, m33: back.z, m34: 0.0,
		m41: eye.x, m42: eye.y, m43: eye.z, m44: 1.0,
	};
}

export function placed(position: Vec3, rotation: Quat, scale: float32): Transform3D {
	return { position: position, rotation: rotation, scale: vec3(scale, scale, scale) };
}

// Layout::Sphere's cube i of `count`: a Fibonacci spiral on the sphere, each cube looking at the
// centre.
export function spherePlacement(i: int32, count: int32): Transform3D {
	const golden: float64 = 0.5 * (1.0 + Math.sqrt(5.0));
	const epsilon: float64 = 0.36;
	const at: float64 = i as float64;
	const theta: float64 = Math.PI * 2.0 * (at / golden);
	const phi: float64 = Math.acos(
		1.0 - 2.0 * (at + epsilon) / ((count as float64) - 1.0 + 2.0 * epsilon),
	);
	const p: Vec3 = vec3(
		(SPHERE_RADIUS * Math.cos(theta) * Math.sin(phi)) as float32,
		(SPHERE_RADIUS * Math.sin(theta) * Math.sin(phi)) as float32,
		(SPHERE_RADIUS * Math.cos(phi)) as float32,
	);
	return placed(p, quatOfRotation(lookingAt(p, vec3(0.0, 0.0, 0.0))), 1.0);
}

// many_cubes.rs's camera at `position`, turned by `rotation`, over a width x height framebuffer.
export function cubesCamera(
	rotation: Mat4,
	position: Vec3,
	width: int32,
	height: int32,
): CameraView {
	const world: Mat4 = { ...rotation, m41: position.x, m42: position.y, m43: position.z };
	const request: Camera3D = {
		position: position, yaw: 0.0, pitch: 0.0, orientation: null,
		nearPlane: 0.1, farPlane: 1000.0,
		projection: { kind: ProjectionKind.Perspective, fovY: (Math.PI / 4.0) as float32 },
	};
	const camera: Result<Camera3D, CameraError> = Camera3D.fromWorld(world, request);
	if (!camera.ok) { unreachable; }
	const view: Result<CameraView, CameraError> = camera.value.resolve(width, height);
	if (view.ok) { return view.value; }
	unreachable;
}

export const WHITE: Rgba = { red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0 };

// Bevy's Cuboid: six faces of four vertices, each with its own normal, 24 vertices, 36 indices. Each
// face is cut into `split` by `split` quads, which draws the same picture from more triangles.
export function cuboidData(half: Vec3, color: Rgba, split: int32 = 1): MeshData {
	let data: MeshData = MeshData.empty();
	const faces: Vec<Vec3> = [
		vec3(1.0, 0.0, 0.0), vec3(0.0, 0.0, -1.0), vec3(0.0, 1.0, 0.0),
		vec3(-1.0, 0.0, 0.0), vec3(0.0, 0.0, 1.0), vec3(0.0, 1.0, 0.0),
		vec3(0.0, 1.0, 0.0), vec3(1.0, 0.0, 0.0), vec3(0.0, 0.0, -1.0),
		vec3(0.0, -1.0, 0.0), vec3(1.0, 0.0, 0.0), vec3(0.0, 0.0, 1.0),
		vec3(0.0, 0.0, 1.0), vec3(1.0, 0.0, 0.0), vec3(0.0, 1.0, 0.0),
		vec3(0.0, 0.0, -1.0), vec3(-1.0, 0.0, 0.0), vec3(0.0, 1.0, 0.0),
	];
	for (let f = 0; f < 6; f++) {
		const n: Vec3 = faces[f * 3];
		const u: Vec3 = faces[f * 3 + 1];
		const v: Vec3 = faces[f * 3 + 2];
		const c: Vec3 = vec3(n.x * half.x, n.y * half.y, n.z * half.z);
		const du: Vec3 = vec3(u.x * half.x, u.y * half.y, u.z * half.z);
		const dv: Vec3 = vec3(v.x * half.x, v.y * half.y, v.z * half.z);
		const step: float32 = 2.0 / (split as float32);
		for (let at = 0; at < split * split; at++) {
			const left: float32 = step * ((at % split) as float32) - 1.0;
			const low: float32 = step * ((at / split) as float32) - 1.0;
			const near: Vec3 = c + du.scaled(left);
			const far: Vec3 = c + du.scaled(left + step);
			const built: Result<int32, MeshError> = addQuad(
				data, near + dv.scaled(low), far + dv.scaled(low), far + dv.scaled(low + step),
				near + dv.scaled(low + step), n, color,
			);
			if (!built.ok) { unreachable; }
		}
	}
	return move data;
}
