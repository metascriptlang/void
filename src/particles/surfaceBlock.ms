// A spawn on what the app placed, in the shader vocabulary both targets sample: a mesh's vertices, edges
// or triangles, the surface or the inside of a distance field, or what a camera last drew. The mesh is
// Unity's Shape module's, held to its captures (tests/unity/goldens shape_mesh_*); the other two are
// VFX Graph's Set Position blocks (PositionSDF.cs, PositionDepth.cs @09e812d).

import { DepthRows } from "./collisionBlock";
import { unitDraw } from "./curve";
import { SdfRows } from "./fieldBlock";
import { ShapeSpot, lengthSquared, scaled, unitOrZero } from "./shapeBlock";
import { Vec2i, Vec3f, Vec4f, abs, cos, cross, dot, max, min, pow, sin, sqrt, vec2i, vec3f, vec4f } from "../shader/std";

const TWO_PI: float32 = 6.283185307179586;
const CUBE_ROOT: float32 = 0.333333343;

const DRAW_PATCH: uint32 = 116;
const DRAW_PATCH_KEEP: uint32 = 117;
const DRAW_PATCH_U: uint32 = 118;
const DRAW_PATCH_V: uint32 = 119;
const DRAW_FIELD_Z: uint32 = 120;
const DRAW_FIELD_TURN: uint32 = 121;
const DRAW_FIELD_DEPTH: uint32 = 122;
const DRAW_TEXEL_X: uint32 = 123;
const DRAW_TEXEL_Y: uint32 = 124;

// ---- a mesh ----

export const PATCH_ROWS: int32 = 6;

// A vertex, an edge or a triangle: a corner, the ways to the other two, and the same of the normals.
export struct Patch {
	// w the share of its draws this patch keeps, `across.w` the patch that takes the rest: Vose's alias
	// method, which draws by any weights with one read.
	corner: Vec4f;
	across: Vec4f;
	// w 1 for a triangle, whose square of draws folds onto it.
	along: Vec4f;
	normal: Vec4f;
	normalAcross: Vec4f;
	normalAlong: Vec4f;
}

export function patchDrawn(seed: uint32, count: float32): int32 {
	return min(unitDraw(seed, DRAW_PATCH) * count, count - 1.0) as int32;
}

export function patchKept(seed: uint32, share: float32): boolean {
	return unitDraw(seed, DRAW_PATCH_KEEP) < share;
}

// The spawn on `p`, `offset` along its normal as the corners' normals mix, before the shape's matrix.
export function patchSpot(p: Patch, seed: uint32, offset: float32): ShapeSpot {
	let u: float32 = unitDraw(seed, DRAW_PATCH_U);
	let v: float32 = unitDraw(seed, DRAW_PATCH_V);
	if (p.along.w == 1.0 && u + v > 1.0) {
		u = 1.0 - u;
		v = 1.0 - v;
	}
	const normal: Vec3f = p.normal.xyz + scaled(p.normalAcross.xyz, u) + scaled(p.normalAlong.xyz, v);
	const at: Vec3f = p.corner.xyz + scaled(p.across.xyz, u) + scaled(p.along.xyz, v);
	return { position: at + scaled(normal, offset), direction: unitOrZero(normal) };
}

// ---- a distance field ----

// How often a start is moved by the distance it reads: VFX Graph's projectionSteps (PositionShape.cs:240 @09e812d).
export const FIELD_STEPS: int32 = 2;

// The simulation's way across the field's box along the axis whose row is `to`.
function boxWay(to: Vec4f): Vec3f {
	return scaled(to.xyz, 1.0 / dot(to.xyz, to.xyz));
}

// A start inside the box, away from its faces by what a read and its taps reach.
export function fieldStart(seed: uint32, f: SdfRows): Vec3f {
	const z: float32 = unitDraw(seed, DRAW_FIELD_Z) * 2.0 - 1.0;
	const turn: float32 = unitDraw(seed, DRAW_FIELD_TURN) * TWO_PI;
	const ring: float32 = sqrt(1.0 - z * z) * 0.8660254;
	const way: Vec3f = vec3f(ring * cos(turn), ring * sin(turn), z * 0.8660254);
	const longest: float32 = max(0.5, max(abs(way.x), max(abs(way.y), abs(way.z))));
	const reach: float32 = pow(unitDraw(seed, DRAW_FIELD_DEPTH), CUBE_ROOT) / longest;
	const texel: float32 = f.size.w * 0.5;
	return f.center.xyz + scaled(boxWay(f.toX), way.x * reach * max(0.489 - texel / f.size.x, 0.0))
		+ scaled(boxWay(f.toY), way.y * reach * max(0.489 - texel / f.size.y, 0.0))
		+ scaled(boxWay(f.toZ), way.z * reach * max(0.489 - texel / f.size.z, 0.0));
}

// A place in the field and the way out of its surface there.
export struct FieldSpot {
	at: Vec3f;
	out: Vec3f;
}

// `at` moved by the four texels conformToSdf reads there: onto the surface from outside, and from inside
// until it is no deeper than `thickness` of half the box's longest side.
export function fieldStep(at: Vec3f, texels: Vec4f, f: SdfRows, thickness: float32): FieldSpot {
	const out: Vec3f = unitOrZero(
		scaled(f.toX.xyz, texels.y - texels.x) + scaled(f.toY.xyz, texels.z - texels.x) + scaled(f.toZ.xyz, texels.w - texels.x),
	);
	const distance: float32 = texels.x * f.center.w;
	const inward: float32 = distance > 0.0 ? distance : min(distance + thickness * f.center.w * 0.5, 0.0);
	return { at: at - scaled(out, inward), out };
}

// ---- what a camera sees ----

// The texel a spawn takes, and beside it the two that give the surface's normal.
export function seenTexel(seed: uint32, k: int32, v: DepthRows): Vec2i {
	const x: float32 = min(unitDraw(seed, DRAW_TEXEL_X) * v.viewScreen.x, v.viewScreen.x - 1.0);
	const y: float32 = min(unitDraw(seed, DRAW_TEXEL_Y) * v.viewScreen.y, v.viewScreen.y - 1.0);
	const right: float32 = x + 1.0 < v.viewScreen.x ? 1.0 : -1.0;
	const down: float32 = y + 1.0 < v.viewScreen.y ? 1.0 : -1.0;
	return vec2i((x as int32) + (k == 1 ? right as int32 : 0), (y as int32) + (k == 2 ? down as int32 : 0));
}

export function seenPoint(texel: Vec2i, stored: float32, v: DepthRows): Vec3f {
	const at: Vec4f = vec4f((texel.x as float32) + 0.5, (texel.y as float32) + 0.5, stored, 1.0);
	return scaled(vec3f(dot(at, v.toSimX), dot(at, v.toSimY), dot(at, v.toSimZ)), 1.0 / dot(at, v.toSimW));
}

// The spawn on the surface through three seen points, leaving it toward the eye.
export function seenSpot(at: Vec3f, right: Vec3f, down: Vec3f, v: DepthRows): ShapeSpot {
	const toEye: Vec3f = v.viewEye.w == 1.0 ? scaled(v.viewForward.xyz, -1.0) : v.viewEye.xyz - at;
	const normal: Vec3f = unitOrZero(cross(right - at, down - at));
	if (lengthSquared(normal) == 0.0) { return { position: at, direction: unitOrZero(toEye) }; }
	return { position: at, direction: dot(normal, toEye) < 0.0 ? scaled(normal, -1.0) : normal };
}
