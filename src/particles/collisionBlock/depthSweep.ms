import {
	Vec2f, Vec2i, Vec3f, Vec4f, clamp, cross, dot, max, min, saturate, vec2f, vec2i, vec3f, vec4f,
} from "../../shader/std";
import { lengthSquared, scaled, unitOrZero } from "../shapeBlock";
import { SURFACE_DEPTH, SweepPath, Contact, noContact } from "./contact";

// The camera a depth buffer was drawn from, in simulation space.
export struct DepthRows {
	// A point's texel times its w, by output: x, y, w.
	toPixelX: Vec4f;
	toPixelY: Vec4f;
	toPixelW: Vec4f;
	// The way back, by output, from the texel, the depth it stores and 1.
	toSimX: Vec4f;
	toSimY: Vec4f;
	toSimZ: Vec4f;
	toSimW: Vec4f;
	// xyz the eye, w 1 under an orthographic projection.
	viewEye: Vec4f;
	// xyz the way the camera looks, w the offset that makes the eye's depth 0.
	viewForward: Vec4f;
	// xy the buffer's size, z how thick a surface is or -1 for no far side, w the depth of the far
	// plane.
	viewScreen: Vec4f;
}

const NO_ROW: Vec4f = { x: 0.0, y: 0.0, z: 0.0, w: 0.0 };

// The rows of a step with no depth buffer to read: a screen of no texels.
export function noDepth(): DepthRows {
	return {
		toPixelX: NO_ROW, toPixelY: NO_ROW, toPixelW: NO_ROW,
		toSimX: NO_ROW, toSimY: NO_ROW, toSimZ: NO_ROW, toSimW: NO_ROW,
		viewEye: NO_ROW, viewForward: NO_ROW, viewScreen: NO_ROW,
	};
}

// The next read, at the contact, and two beside it for the normal.
export const DEPTH_READS: int32 = 5;

export struct DepthSweep {
	// The texel the next read takes.
	texel: Vec2i;
	// 0 the step's end, 1 its start, 2 the contact, 3 and 4 its neighbours, 5 nothing left to read.
	read: int32;
	hit: boolean;
	pixel: Vec2f;
	fraction: float32;
	point: Vec3f;
	// The step's end below the surface seen there.
	below: float32;
	surface: Vec3f;
	across: Vec3f;
	normal: Vec3f;
}

function eyeDepth(p: Vec3f, v: DepthRows): float32 {
	return dot(p, v.viewForward.xyz) + v.viewForward.w;
}

function pixelOf(p: Vec3f, v: DepthRows): Vec3f {
	const w: float32 = dot(p, v.toPixelW.xyz) + v.toPixelW.w;
	const k: float32 = w > 0.0 ? 1.0 / w : 0.0;
	return vec3f(
		(dot(p, v.toPixelX.xyz) + v.toPixelX.w) * k, (dot(p, v.toPixelY.xyz) + v.toPixelY.w) * k, w,
	);
}

function onScreen(pixel: Vec3f, v: DepthRows): boolean {
	return pixel.z > 0.0 && pixel.x >= 0.0 && pixel.y >= 0.0
		&& pixel.x < v.viewScreen.x && pixel.y < v.viewScreen.y;
}

// The normal's neighbour along an axis from `x`, on the other side where the buffer ends.
function beside(x: float32, size: float32, v: DepthRows): float32 {
	const step: float32 = v.viewEye.w == 1.0 ? 32.0 : 2.0;
	return x + step < size ? x + step : x - step;
}

function reading(q: DepthSweep, read: int32, pixel: Vec2f, v: DepthRows): DepthSweep {
	let n: DepthSweep = q;
	n.read = read;
	n.pixel = pixel;
	n.texel = vec2i(
		clamp(pixel.x, 0.0, v.viewScreen.x - 1.0) as int32,
		clamp(pixel.y, 0.0, v.viewScreen.y - 1.0) as int32,
	);
	return n;
}

export function depthSweep(path: SweepPath, v: DepthRows): DepthSweep {
	const end: Vec3f = path.start + path.displacement;
	const at: Vec3f = pixelOf(end, v);
	const zero: Vec3f = vec3f(0.0, 0.0, 0.0);
	const q: DepthSweep = {
		texel: vec2i(0, 0), read: 5, hit: false, pixel: vec2f(0.0, 0.0), fraction: 0.0,
		point: end, below: 0.0, surface: zero, across: zero, normal: zero,
	};
	if (!onScreen(at, v)) { return q; }
	return reading(q, 0, at.xy, v);
}

// CollisionDepth.cs:108-196 @09e812d: a particle behind the surface at the step's end meets it
// where the clearance, taken as linear, runs out; one already behind it is brought back along the
// eye's ray.
export function depthRead(
	q: DepthSweep, stored: float32, path: SweepPath, v: DepthRows,
): DepthSweep {
	const at: Vec4f = vec4f(q.pixel.x, q.pixel.y, stored, 1.0);
	const seen: Vec3f = scaled(
		vec3f(dot(at, v.toSimX), dot(at, v.toSimY), dot(at, v.toSimZ)), 1.0 / dot(at, v.toSimW),
	);
	const start: Vec3f = pixelOf(path.start, v);
	let n: DepthSweep = q;
	n.read = 5;
	if (q.read == 0) {
		n.below = eyeDepth(q.point, v) - eyeDepth(seen, v);
		if (!(n.below > -path.radius)
			|| (v.viewScreen.z >= 0.0 && !(n.below < path.radius + v.viewScreen.z))) {
			return n;
		}
		n.hit = true;
		if (onScreen(start, v)) { return reading(n, 1, start.xy, v); }
		return reading(n, 2, q.pixel, v);
	}
	if (q.read == 1) {
		const clear: float32 = eyeDepth(seen, v) - eyeDepth(path.start, v);
		n.fraction = clear > path.radius
			? saturate((clear - path.radius) / (clear + q.below))
			: 0.0;
		n.point = path.start + scaled(path.displacement, n.fraction);
		return reading(n, 2, pixelOf(n.point, v).xy, v);
	}
	if (q.read == 2) {
		n.surface = seen;
		return reading(
			n, 3, vec2f(beside(q.pixel.x, v.viewScreen.x, v), q.pixel.y), v,
		);
	}
	if (q.read == 3) {
		n.across = seen - q.surface;
		const from: Vec3f = pixelOf(q.point, v);
		return reading(n, 4, vec2f(from.x, beside(from.y, v.viewScreen.y, v)), v);
	}
	const toEye: Vec3f = v.viewEye.w == 1.0
		? scaled(v.viewForward.xyz, -1.0)
		: v.viewEye.xyz - q.surface;
	const normal: Vec3f = unitOrZero(cross(seen - q.surface, q.across));
	n.normal = dot(normal, toEye) < 0.0 ? scaled(normal, -1.0) : normal;
	const depth: float32 = eyeDepth(q.point, v);
	const held: float32 = min(eyeDepth(q.surface, v) - path.radius, depth);
	n.point = v.viewEye.w == 1.0
		? q.point + scaled(v.viewForward.xyz, (held - depth) / lengthSquared(v.viewForward.xyz))
		: v.viewEye.xyz + scaled(q.point - v.viewEye.xyz, max(held, 0.0) / depth);
	return n;
}

export function depthContact(q: DepthSweep, path: SweepPath): Contact {
	if (!q.hit) { return noContact(); }
	return {
		normal: q.normal, fraction: q.fraction,
		offset: q.point - (path.start + scaled(path.displacement, q.fraction)),
		surface: SURFACE_DEPTH, meets: dot(path.displacement, q.normal) < 0.0,
	};
}
