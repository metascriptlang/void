import {
	Vec3f, Vec4f, abs, clamp, dot, floor, length, max, min, vec2i, vec2u, vec3f,
} from "../../shader/std";
import { lengthSquared, scaled, unitOrZero } from "../shapeBlock";
import { SURFACE_NONE, SweepPath, Contact, differenceAxis } from "./contact";

export const SURFACE_PLANE: float32 = 0.0;
export const SURFACE_BALL: float32 = 1.0;
export const SURFACE_BOX: float32 = 2.0;

export const COLLIDER_TABLE_SURFACES: int32 = 32;
export const COLLIDER_TABLE_ROWS: int32 = 64;

// The planes and colliders of a step as the update kernel's uniform block, two rows a surface:
//   xyz a plane's point, a ball's or box's centre, a capsule's start; w 4 * its id + its kind
//   xyz the plane's normal, the box's half extents, the capsule's axis, 0 for a sphere; w radius
export struct ColliderTable {
	// x the surfaces a particle collides with, y the trigger's after them, z and w half of
	// collision.radiusScale and trigger.radiusScale.
	surfaceCounts: Vec4f;
	// x minKillSpeed, y maxKillSpeed, z 1 under space2D, w 0 without a distance field, 1 to stay
	// out of it, -1 to stay inside.
	surfaceResponse: Vec4f;
	// 1 where the trigger kills: x enter, y exit, z inside, w outside.
	triggerKill: Vec4f;
	surfaceRows: Vec4f[COLLIDER_TABLE_ROWS];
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

// Where along the path, 0 to 1, it comes nearest a surface's middle: a ball's centre, a box's, or
// the nearest point of a capsule's axis (Ericson, Real-Time Collision Detection 5.1.9).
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

// The step's two ends and, when it ends clear of a solid, where it comes nearest its middle, so a
// fast particle does not pass through; then 12 halvings: the distance is not linear along the path.
const SWEEP_READS: int32 = 15;

// `best` or the contact with surface `place` when it comes first. One behind the surface at the
// start passes through it, as Unity's one-sided planes let it.
export function sweepSurface(
	best: Contact, place: int32, a: Vec4f, b: Vec4f, path: SweepPath,
): Contact {
	let clear: float32 = 0.0;
	let low: float32 = 0.0;
	let high: float32 = 1.0;
	let through: boolean = false;
	for (let k = 0; k < SWEEP_READS; k++) {
		let t: float32 = (low + high) * 0.5;
		if (k == 0) { t = 0.0; }
		if (k == 1) { t = 1.0; }
		if (k == 2 && through) { t = nearestShare(a, b, path); }
		const s: float32 =
			surfaceDistance(a, b, path.start + scaled(path.displacement, t)) - path.radius;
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
	return {
		normal, fraction: c.fraction, offset: c.offset, surface: idOf(a) as int32, meets: true,
	};
}

// `overlapped` with the bit of trigger collider `place` when a sphere of `radius` at `p` overlaps
// it.
export function withOverlap(
	overlapped: uint32, place: int32, a: Vec4f, b: Vec4f, p: Vec3f, radius: float32,
): uint32 {
	if (!(surfaceDistance(a, b, p) < radius)) { return overlapped; }
	return overlapped | (1 << vec2u(vec2i(place, 0)).x);
}

// The colliders a trigger tells apart, one bit each: those just entered, just left, held and clear
// of.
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
