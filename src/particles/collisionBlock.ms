// What stops a particle on its path, as pure functions both simulation targets run: planes and
// analytic colliders, a signed distance field, and the camera's depth buffer. A shader function takes
// no texture, so a sweep through one is a state: it names the next texel to read, the caller reads it.

import {
	Vec2f, Vec2i, Vec3f, Vec4f, abs, clamp, cross, dot, floor, length, max, min, saturate, vec2f, vec2i, vec2u, vec3f, vec4f,
} from "../shader/std";
import { SdfRows, sdfPoint } from "./fieldBlock";
import { lengthSquared, scaled, unitOrZero } from "./shapeBlock";
import { SimParticle } from "./simBlocks";

export const DRAW_COLLISION: uint32 = 28;

export const SURFACE_PLANE: float32 = 0.0;
export const SURFACE_BALL: float32 = 1.0;
export const SURFACE_BOX: float32 = 2.0;

// Contact.surface when it names no plane or collider.
export const SURFACE_NONE: int32 = -1;
export const SURFACE_SDF: int32 = -2;
export const SURFACE_DEPTH: int32 = -3;

export const COLLIDER_TABLE_SURFACES: int32 = 32;
export const COLLIDER_TABLE_ROWS: int32 = 64;

// The planes and colliders of a step as the update kernel's uniform block, two rows a surface:
//   xyz a plane's point, a ball's or box's centre, a capsule's start; w 4 * its id + its kind
//   xyz the plane's normal, the box's half extents, the capsule's axis, 0 for a sphere; w radius
export struct ColliderTable {
	// x the surfaces a particle collides with, y the trigger's after them, z and w half of
	// collision.radiusScale and trigger.radiusScale.
	surfaceCounts: Vec4f;
	// x minKillSpeed, y maxKillSpeed, z 1 under space2D, w 0 without a distance field, 1 to stay out
	// of it, -1 to stay inside.
	surfaceResponse: Vec4f;
	// 1 where the trigger kills: x enter, y exit, z inside, w outside.
	triggerKill: Vec4f;
	surfaceRows: Vec4f[COLLIDER_TABLE_ROWS];
}

// The particle's step: where it starts, how far it goes, and its radius.
export struct SweepPath {
	start: Vec3f;
	displacement: Vec3f;
	radius: float32;
}

export struct Contact {
	normal: Vec3f;
	// Share of the displacement before contact.
	fraction: float32;
	// From the path at `fraction` to the surface, for a particle that began the step behind it.
	offset: Vec3f;
	// A place in the table until landed() names the plane or collider.
	surface: int32;
	// Whether the velocity responds: a particle on its way out only moves to the surface.
	meets: boolean;
}

export function noContact(): Contact {
	return {
		normal: vec3f(0.0, 1.0, 0.0), fraction: 1.0, offset: vec3f(0.0, 0.0, 0.0), surface: SURFACE_NONE,
		meets: false,
	};
}

function idOf(a: Vec4f): float32 { return floor(a.w * 0.25); }
function kindOf(a: Vec4f): float32 { return a.w - idOf(a) * 4.0; }

// Signed distance from `p` to a surface: negative inside, and behind a plane.
export function surfaceDistance(a: Vec4f, b: Vec4f, p: Vec3f): float32 {
	const kind: float32 = kindOf(a);
	const r: Vec3f = p - a.xyz;
	if (kind == SURFACE_PLANE) { return dot(r, b.xyz); }
	if (kind == SURFACE_BOX) {
		const q: Vec3f = abs(r) - b.xyz;
		return length(max(q, vec3f(0.0, 0.0, 0.0))) + min(max(q.x, max(q.y, q.z)), 0.0);
	}
	const squared: float32 = lengthSquared(b.xyz);
	const along: float32 = squared > 0.0 ? clamp(dot(r, b.xyz) / squared, 0.0, 1.0) : 0.0;
	return length(p - (a.xyz + scaled(b.xyz, along))) - b.w;
}

// Where along the path, 0 to 1, it comes nearest a surface's middle: a ball's centre, a box's, or the
// nearest point of a capsule's axis (Ericson, Real-Time Collision Detection 5.1.9).
function nearestShare(a: Vec4f, b: Vec4f, path: SweepPath): float32 {
	const d: Vec3f = path.displacement;
	const far: float32 = lengthSquared(d);
	if (!(far > 0.0)) { return 0.0; }
	const r: Vec3f = path.start - a.xyz;
	const along: float32 = dot(d, r);
	const axis: float32 = kindOf(a) == SURFACE_BALL ? lengthSquared(b.xyz) : 0.0;
	if (!(axis > 0.0)) { return clamp(-along / far, 0.0, 1.0); }
	const across: float32 = dot(d, b.xyz);
	const up: float32 = dot(b.xyz, r);
	const turn: float32 = far * axis - across * across;
	const share: float32 = turn > 0.0 ? clamp((across * up - along * axis) / turn, 0.0, 1.0) : 0.0;
	const end: float32 = across * share + up;
	if (end < 0.0) { return clamp(-along / far, 0.0, 1.0); }
	return end > axis ? clamp((across - along) / far, 0.0, 1.0) : share;
}

// The step's two ends and, when it ends clear of a solid, where it comes nearest its middle, so a fast
// particle does not pass through; then 12 halvings: the distance is not linear along the path.
const SWEEP_READS: int32 = 15;

// `best` or the contact with surface `place` when it comes first. One behind the surface at the start
// passes through it, as Unity's one-sided planes let it.
export function sweepSurface(best: Contact, place: int32, a: Vec4f, b: Vec4f, path: SweepPath): Contact {
	let clear: float32 = 0.0;
	let low: float32 = 0.0;
	let high: float32 = 1.0;
	let through: boolean = false;
	for (let k = 0; k < SWEEP_READS; k++) {
		let t: float32 = (low + high) * 0.5;
		if (k == 0) { t = 0.0; }
		if (k == 1) { t = 1.0; }
		if (k == 2 && through) { t = nearestShare(a, b, path); }
		const s: float32 = surfaceDistance(a, b, path.start + scaled(path.displacement, t)) - path.radius;
		if (k == 0) {
			if (!(s >= 0.0)) { return best; }
			clear = s;
		} else if (k == 1) {
			if (kindOf(a) == SURFACE_PLANE) {
				if (!(s < 0.0)) { return best; }
				low = clear / (clear - s);
				break;
			}
			through = !(s < 0.0);
		} else if (k == 2 && through) {
			if (!(s < 0.0)) { return best; }
			high = t;
		} else if (s >= 0.0) {
			low = t;
		} else {
			high = t;
		}
	}
	if (best.surface != SURFACE_NONE && !(low < best.fraction)) { return best; }
	return { normal: best.normal, fraction: low, offset: best.offset, surface: place, meets: true };
}

const NORMAL_STEP: float32 = 0.0005;

// The axis and side the k-th of six central-difference reads takes: +x, -x, +y, -y, +z, -z.
function differenceAxis(k: int32): Vec3f {
	const side: float32 = k == 0 || k == 2 || k == 4 ? 1.0 : -1.0;
	return vec3f(k < 2 ? side : 0.0, k == 2 || k == 3 ? side : 0.0, k > 3 ? side : 0.0);
}

// A sweep's contact with its normal and the id of the surface whose rows are `a` and `b`.
export function landed(c: Contact, a: Vec4f, b: Vec4f, path: SweepPath): Contact {
	let normal: Vec3f = b.xyz;
	if (kindOf(a) != SURFACE_PLANE) {
		const at: Vec3f = path.start + scaled(path.displacement, c.fraction);
		let slope: Vec3f = vec3f(0.0, 0.0, 0.0);
		for (let k = 0; k < 6; k++) {
			const axis: Vec3f = differenceAxis(k);
			slope = slope + scaled(axis, surfaceDistance(a, b, at + scaled(axis, NORMAL_STEP)));
		}
		normal = unitOrZero(slope);
	}
	return { normal, fraction: c.fraction, offset: c.offset, surface: idOf(a) as int32, meets: true };
}

// The first of two contacts; one the velocity does not respond to gives way to one it does.
export function nearer(a: Contact, b: Contact): Contact {
	if (b.surface == SURFACE_NONE) { return a; }
	if (a.surface == SURFACE_NONE) { return b; }
	if (a.meets != b.meets) {
		if (b.meets) { return b; }
		return a;
	}
	if (b.fraction < a.fraction) { return b; }
	return a;
}

export function contactPoint(path: SweepPath, c: Contact): Vec3f {
	return path.start + scaled(path.displacement, c.fraction) + c.offset;
}

// Unity's response of the Shuriken Collision module: the normal part scaled by bounce, all of it by
// 1 - dampen, and the rest of the step spent at the new velocity
// (tests/unity/goldens/collision_plane_*). `values` is bounce, dampen and lifetimeLoss, `seconds` the
// step times speedModifier. A kill ends the lifetime: the particle leaves on the next update.
export function collided(
	moved: SimParticle, animated: Vec3f, path: SweepPath, c: Contact, seconds: float32, values: Vec3f, response: Vec4f,
): SimParticle {
	let velocity: Vec3f = moved.velocity;
	let age: float32 = moved.age;
	if (c.meets) {
		const speed: float32 = length(velocity);
		const across: Vec3f = scaled(c.normal, dot(velocity, c.normal));
		velocity = scaled((velocity - across) - scaled(across, values.x), 1.0 - values.y);
		if (response.z == 1.0) { velocity = vec3f(velocity.x, velocity.y, 0.0); }
		age = age + values.z * moved.lifetime;
		if (speed < response.x || speed > response.y || age > moved.lifetime) { age = moved.lifetime; }
	}
	const move: Vec3f = velocity + animated;
	return {
		position: contactPoint(path, c) + scaled(move, seconds * (1.0 - c.fraction)),
		velocity, move, age, lifetime: moved.lifetime, pending: moved.pending,
	};
}

// `overlapped` with the bit of trigger collider `place` when a sphere of `radius` at `p` overlaps it.
export function withOverlap(overlapped: uint32, place: int32, a: Vec4f, b: Vec4f, p: Vec3f, radius: float32): uint32 {
	if (!(surfaceDistance(a, b, p) < radius)) { return overlapped; }
	return overlapped | (1 << vec2u(vec2i(place, 0)).x);
}

// The colliders a trigger tells apart, one bit each: those just entered, just left, held and clear of.
export struct TriggerBits {
	enter: uint32;
	exit: uint32;
	inside: uint32;
	outside: uint32;
}

export function triggerBits(now: uint32, was: uint32, colliders: uint32): TriggerBits {
	return { enter: now & ~was, exit: was & ~now, inside: now, outside: colliders & ~now };
}

export function triggerKills(t: TriggerBits, kill: Vec4f): boolean {
	return (kill.x == 1.0 && t.enter != 0) || (kill.y == 1.0 && t.exit != 0)
		|| (kill.z == 1.0 && t.inside != 0) || (kill.w == 1.0 && t.outside != 0);
}

// ---- signed distance field ----

// The march and the projection of CollisionSDF.cs:88-215 @09e812d, over distances in simulation units.
const SDF_MARCHES: int32 = 8;
const SDF_PROJECTIONS: int32 = 4;
// A march of 9 reads, then the normal's 6; or 1, then 4 rounds of a normal and the distance after it.
export const SDF_READS: int32 = 29;
const SDF_NEAR: float32 = 0.00001;

export struct SdfSweep {
	// Where the next read is: sdfPoint(at).
	at: Vec3f;
	// -1 a distance along the path, 0 to 5 the normal's reads, 6 nothing left to read.
	read: int32;
	point: Vec3f;
	fraction: float32;
	slope: Vec3f;
	distance: float32;
	rounds: int32;
	behind: boolean;
	hit: boolean;
}

export function sdfSweep(path: SweepPath): SdfSweep {
	return {
		at: path.start, read: -1, point: path.start, fraction: 0.0, slope: vec3f(0.0, 0.0, 0.0), distance: 0.0,
		rounds: 0, behind: false, hit: false,
	};
}

// The sweep after the texel at `at` read `texel`. `side` is ColliderTable.surfaceResponse.w. Outside the box
// the field says only how near the surface can be, so a march there never steps over it.
export function sdfRead(q: SdfSweep, texel: float32, f: SdfRows, side: float32, path: SweepPath): SdfSweep {
	const inBox: float32 = texel * f.center.w;
	const outside: float32 = sdfPoint(q.at, f).w;
	const field: float32 = side < 0.0 ? -(inBox + outside)
		: (outside > 0.0 ? max(outside, inBox - outside) : inBox);
	let n: SdfSweep = q;
	if (q.read >= 0) {
		n.slope = q.slope + scaled(differenceAxis(q.read), field);
		n.read = q.read + 1;
		if (n.read < 6) {
			n.at = q.point + scaled(differenceAxis(n.read), f.size.w);
			return n;
		}
		if (q.behind) {
			n.point = q.point - scaled(unitOrZero(n.slope), q.distance);
			n.at = n.point;
			n.rounds = q.rounds + 1;
			n.read = -1;
		}
		return n;
	}
	const s: float32 = field - path.radius;
	const near: float32 = SDF_NEAR * f.center.w;
	n.distance = s;
	if (q.behind) {
		if (abs(s) < near || q.rounds == SDF_PROJECTIONS) {
			n.read = 6;
			return n;
		}
	} else if (s >= near) {
		const reach: float32 = length(path.displacement);
		n.rounds = q.rounds + 1;
		n.fraction = reach > 0.0 ? q.fraction + s / reach : 2.0;
		if (n.fraction > 1.0 || q.rounds == SDF_MARCHES) {
			n.read = 6;
			return n;
		}
		n.point = path.start + scaled(path.displacement, n.fraction);
		n.at = n.point;
		return n;
	} else {
		n.hit = true;
		n.behind = q.rounds == 0 && s < 0.0;
		n.rounds = 0;
	}
	n.slope = vec3f(0.0, 0.0, 0.0);
	n.read = 0;
	n.at = n.point + scaled(differenceAxis(0), f.size.w);
	return n;
}

// The contact of a finished sweep.
export function sdfContact(q: SdfSweep, path: SweepPath): Contact {
	if (!q.hit) { return noContact(); }
	const normal: Vec3f = unitOrZero(q.slope);
	return {
		normal, fraction: q.fraction, offset: q.point - (path.start + scaled(path.displacement, q.fraction)),
		surface: SURFACE_SDF, meets: dot(path.displacement, normal) < 0.0,
	};
}

// ---- depth buffer ----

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
	// xy the buffer's size, z how thick a surface is or -1 for no far side, w texels to the normal's
	// neighbours.
	viewScreen: Vec4f;
}

const NO_ROW: Vec4f = { x: 0.0, y: 0.0, z: 0.0, w: 0.0 };

// The rows of a step with no depth buffer to read: a screen of no texels.
export function noDepth(): DepthRows {
	return {
		toPixelX: NO_ROW, toPixelY: NO_ROW, toPixelW: NO_ROW, toSimX: NO_ROW, toSimY: NO_ROW, toSimZ: NO_ROW, toSimW: NO_ROW,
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
	return vec3f((dot(p, v.toPixelX.xyz) + v.toPixelX.w) * k, (dot(p, v.toPixelY.xyz) + v.toPixelY.w) * k, w);
}

function onScreen(pixel: Vec3f, v: DepthRows): boolean {
	return pixel.z > 0.0 && pixel.x >= 0.0 && pixel.y >= 0.0 && pixel.x < v.viewScreen.x && pixel.y < v.viewScreen.y;
}

// `step` texels along an axis from `x`, turned back where the buffer ends.
function beside(x: float32, step: float32, size: float32): float32 {
	return x + step < size ? x + step : x - step;
}

function reading(q: DepthSweep, read: int32, pixel: Vec2f, v: DepthRows): DepthSweep {
	let n: DepthSweep = q;
	n.read = read;
	n.pixel = pixel;
	n.texel = vec2i(
		clamp(pixel.x, 0.0, v.viewScreen.x - 1.0) as int32, clamp(pixel.y, 0.0, v.viewScreen.y - 1.0) as int32,
	);
	return n;
}

export function depthSweep(path: SweepPath, v: DepthRows): DepthSweep {
	const end: Vec3f = path.start + path.displacement;
	const at: Vec3f = pixelOf(end, v);
	const zero: Vec3f = vec3f(0.0, 0.0, 0.0);
	const q: DepthSweep = {
		texel: vec2i(0, 0), read: 5, hit: false, pixel: vec2f(0.0, 0.0), fraction: 0.0, point: end, below: 0.0,
		surface: zero, across: zero, normal: zero,
	};
	if (!onScreen(at, v)) { return q; }
	return reading(q, 0, at.xy, v);
}

// CollisionDepth.cs:108-196 @09e812d: a particle behind the surface at the step's end meets it where
// the clearance, taken as linear, runs out; one already behind it is brought back along the eye's ray.
export function depthRead(q: DepthSweep, stored: float32, path: SweepPath, v: DepthRows): DepthSweep {
	const at: Vec4f = vec4f(q.pixel.x, q.pixel.y, stored, 1.0);
	const seen: Vec3f = scaled(
		vec3f(dot(at, v.toSimX), dot(at, v.toSimY), dot(at, v.toSimZ)), 1.0 / dot(at, v.toSimW),
	);
	const start: Vec3f = pixelOf(path.start, v);
	let n: DepthSweep = q;
	n.read = 5;
	if (q.read == 0) {
		n.below = eyeDepth(q.point, v) - eyeDepth(seen, v);
		if (!(n.below > -path.radius) || (v.viewScreen.z >= 0.0 && !(n.below < path.radius + v.viewScreen.z))) { return n; }
		n.hit = true;
		if (onScreen(start, v)) { return reading(n, 1, start.xy, v); }
		return reading(n, 2, q.pixel, v);
	}
	if (q.read == 1) {
		const clear: float32 = eyeDepth(seen, v) - eyeDepth(path.start, v);
		n.fraction = clear > path.radius ? saturate((clear - path.radius) / (clear + q.below)) : 0.0;
		n.point = path.start + scaled(path.displacement, n.fraction);
		return reading(n, 2, pixelOf(n.point, v).xy, v);
	}
	if (q.read == 2) {
		n.surface = seen;
		return reading(n, 3, vec2f(beside(q.pixel.x, v.viewScreen.w, v.viewScreen.x), q.pixel.y), v);
	}
	if (q.read == 3) {
		n.across = seen - q.surface;
		const from: Vec3f = pixelOf(q.point, v);
		return reading(n, 4, vec2f(from.x, beside(from.y, v.viewScreen.w, v.viewScreen.y)), v);
	}
	const toEye: Vec3f = v.viewEye.w == 1.0 ? scaled(v.viewForward.xyz, -1.0) : v.viewEye.xyz - q.surface;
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
