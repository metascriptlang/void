import { Mat4, Vec3, Vec4, vec3 } from "../../math/math3d";
import { LowResView, ViewPoint } from "../blit";
import { Ray } from "../ray";
import { finitePoint } from "./basis";
import { CameraView } from "./view";

// h3d.Camera.project: a world point to the framebuffer pixel the blit puts it on, with the depth
// the pipeline sees in z. The path is the scene's viewProj, then the low-res texel grid, then
// the blit's own mapping (blit.ms `framebufferAt`), which makes it the inverse of
// `rayFromScreen` down to the shader's floor. Continuous, not rounded: Heaps' `snapToPixel` is
// the caller's business.
export function project(
	this view: CameraView,
	point: Vec3,
	blit: LowResView,
	originTopLeft: boolean,
): Vec3 {
	const clip: Vec4 = pointAt(point) * view.viewProj;
	const inverseW: float32 = 1.0 / clip.w;
	const ndc: ViewPoint = { x: clip.x * inverseW, y: clip.y * inverseW };
	const texel: ViewPoint = texelOf(ndc, view.texelWidth, view.texelHeight, originTopLeft);
	const pixel: ViewPoint = blit.framebufferAt(texel.x, texel.y);
	return vec3(pixel.x, pixel.y, clip.z * inverseW);
}

// h3d.Camera.rayFromScreen: the ray through a framebuffer pixel, from the near plane to the far
// one. Going back through the blit is what makes the argument a framebuffer pixel and not a
// low-res texel — the same `texel = (fragment + offset) / scale` the blit shader runs, minus its
// floor (blit.ms `texelAt`).
export function rayFromScreen(
	this view: CameraView,
	framebufferX: float32,
	framebufferY: float32,
	blit: LowResView,
	originTopLeft: boolean,
): Ray {
	const texel: ViewPoint = blit.texelAt(framebufferX, framebufferY);
	const ndc: ViewPoint = ndcOf(texel, view.texelWidth, view.texelHeight, originTopLeft);
	const atNear: Vec3 = unproject(ndc, 0.0, view.inverseViewProj);
	const atFar: Vec3 = unproject(ndc, 1.0, view.inverseViewProj);
	return Ray.fromPoints(atNear, atFar);
}

// h3d.Camera.getFrustumCorners: the world corners of the view between depths `zMin` and `zMax`,
// each plane top-left, top-right, bottom-right, bottom-left, the near plane first.
export function frustumCorners(this view: CameraView, zMax: float32, zMin: float32): Vec3[] {
	const corners: Vec3[] = [];
	for (const depth of [zMin, zMax]) {
		corners.push(unproject({ x: -1.0, y: 1.0 }, depth, view.inverseViewProj));
		corners.push(unproject({ x: 1.0, y: 1.0 }, depth, view.inverseViewProj));
		corners.push(unproject({ x: 1.0, y: -1.0 }, depth, view.inverseViewProj));
		corners.push(unproject({ x: -1.0, y: -1.0 }, depth, view.inverseViewProj));
	}
	return corners;
}

export function supportsScreenRays(this inverseViewProj: Mat4): boolean {
	for (let sample = 0; sample < 5; sample++) {
		const x: float32 = sample == 4 ? 0.0 : (sample & 1) == 0 ? -1.0 : 1.0;
		const y: float32 = sample == 4 ? 0.0 : (sample & 2) == 0 ? -1.0 : 1.0;
		const ndc: ViewPoint = { x: x, y: y };
		const atNear: Vec3 = unproject(ndc, 0.0, inverseViewProj);
		const atFar: Vec3 = unproject(ndc, 1.0, inverseViewProj);
		if (!atNear.finitePoint() || !atFar.finitePoint()) { return false; }
		const ray: Ray = Ray.fromPoints(atNear, atFar);
		if (!ray.direction.finitePoint() || ray.direction.lengthSquared() <= 0.0) { return false; }
	}
	return true;
}

// Normalized device coordinates of a continuous low-res texel coordinate, and back. The texel
// coordinate is in the target's row order, which is the framebuffer's: row 0 is the top on D3D11
// and Metal and the bottom on GL (gpu3d `originTopLeft`), so this is the flag the blit already
// takes.
function ndcOf(texel: ViewPoint, width: int32, height: int32, originTopLeft: boolean): ViewPoint {
	const across: float32 = texel.x * 2.0 / (width as float32) - 1.0;
	const down: float32 = texel.y * 2.0 / (height as float32);
	const up: float32 = originTopLeft ? 1.0 - down : down - 1.0;
	return { x: across, y: up };
}

function texelOf(ndc: ViewPoint, width: int32, height: int32, originTopLeft: boolean): ViewPoint {
	const across: float32 = (ndc.x + 1.0) * 0.5 * (width as float32);
	const down: float32 = originTopLeft ? 1.0 - ndc.y : ndc.y + 1.0;
	const row: float32 = down * 0.5 * (height as float32);
	return { x: across, y: row };
}

function pointAt(p: Vec3): Vec4 {
	return { x: p.x, y: p.y, z: p.z, w: 1.0 };
}

// h3d.Camera.unproject: a point of the [-1, 1] x [-1, 1] x [0, 1] view volume back to the world.
function unproject(ndc: ViewPoint, depth: float32, inverseViewProj: Mat4): Vec3 {
	const volume: Vec4 = { x: ndc.x, y: ndc.y, z: depth, w: 1.0 };
	const clip: Vec4 = volume * inverseViewProj;
	const inverseW: float32 = 1.0 / clip.w;
	return vec3(clip.x * inverseW, clip.y * inverseW, clip.z * inverseW);
}
