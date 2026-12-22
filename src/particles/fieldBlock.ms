// What pushes a particle beside gravity and forceOverLifetime, as pure functions both simulation
// targets run: Godot's accelerations, Unity's force fields, a vector field, and the pull onto a sphere
// or a distance field. Each takes a velocity and gives the velocity after it, except the accelerations.

import { mix, unitDraw } from "./curve";
import { Vec3f, Vec4f, abs, cross, dot, length, max, min, saturate, sign, sqrt, vec3f, vec4f } from "../shader/std";
import { lengthSquared, scaled, unitOrZero } from "./shapeBlock";

export const DRAW_LINEAR_ACCELERATION: uint32 = 45;
export const DRAW_RADIAL_ACCELERATION: uint32 = 46;
export const DRAW_TANGENTIAL_ACCELERATION: uint32 = 47;

export const FIELD_BALL: float32 = 0.0;
export const FIELD_HEMISPHERE: float32 = 1.0;
export const FIELD_CYLINDER: float32 = 2.0;
export const FIELD_BOX: float32 = 3.0;

export const FIELD_TABLE_FIELDS: int32 = 16;
export const FIELD_TABLE_ROWS: int32 = 64;

// The fields of a step as the update kernel's uniform block: VectorFieldRows' and SdfRows' fields,
// which a block holds flat, then four rows a force field (ForceFieldRows).
export struct FieldTable {
	// x the force fields, then 1 for each that is on: y the vector field, z the sphere, w the distance
	// field's pull.
	fieldCounts: Vec4f;
	intoFieldX: Vec4f;
	intoFieldY: Vec4f;
	intoFieldZ: Vec4f;
	outOfFieldX: Vec4f;
	outOfFieldY: Vec4f;
	outOfFieldZ: Vec4f;
	fieldDecode: Vec4f;
	// xyz the sphere's centre, w its radius; then its pull and the distance field's (conformed()).
	sphere: Vec4f;
	spherePull: Vec4f;
	sdfPull: Vec4f;
	sdfX: Vec4f;
	sdfY: Vec4f;
	sdfZ: Vec4f;
	sdfSize: Vec4f;
	sdfCenter: Vec4f;
	fieldRows: Vec4f[FIELD_TABLE_ROWS];
}

// One particle's draw for forceOverLifetime: its own for life, or a new one each step.
export function forceDraw(seed: uint32, step: uint32, randomized: boolean, salt: uint32): float32 {
	if (randomized) { return unitDraw(mix(seed, step), salt); }
	return unitDraw(seed, salt);
}

// `v` at length 1, zero only when it is zero.
function unitOf(v: Vec3f): Vec3f {
	const l: float32 = length(v);
	return scaled(v, l > 0.0 ? 1.0 / l : 0.0);
}

// Godot's linear, radial and tangential accelerations (`values`), read from the velocity before
// gravity; `out` is the particle's place from the emitter's. A zero velocity, offset or gravity adds
// nothing along its axis (particle_process_material.cpp:965-985 @f62fdbde).
export function accelerations(v: Vec3f, out: Vec3f, gravity: Vec3f, values: Vec3f, flat: boolean): Vec3f {
	const away: Vec3f = unitOf(out);
	const around: Vec3f = flat ? unitOf(vec3f(-out.y, out.x, 0.0)) : unitOf(cross(away, unitOf(gravity)));
	return scaled(unitOf(v), values.x) + scaled(away, values.y) + scaled(around, values.z);
}

export struct ForceFieldRows {
	// xyz its centre, w its shape.
	at: Vec4f;
	// xyz its direction, w its gravity.
	push: Vec4f;
	// startRange, endRange, half its length, and where its gravity turns around.
	range: Vec4f;
	// x its drag, y and z 1 when the particle's size and speed scale it.
	drag: Vec4f;
}

// Unity's ParticleSystemForceField on one particle: its direction, gravity toward (or past the focus,
// away from) its centre, and drag, all fading linearly from startRange to endRange. The fade and
// focus forms are Unity's described intent (docs/PARTICLES-SIM.md §5.5, not yet captured).
export function throughForceField(
	v: Vec3f, p: Vec3f, size: float32, f: ForceFieldRows, multiplier: float32, dt: float32,
): Vec3f {
	const r: Vec3f = p - f.at.xyz;
	let d: float32 = length(r);
	if (f.at.w == FIELD_HEMISPHERE && r.y < 0.0) { return v; }
	if (f.at.w == FIELD_CYLINDER) {
		if (abs(r.y) > f.range.z) { return v; }
		d = length(vec3f(r.x, 0.0, r.z));
	}
	if (f.at.w == FIELD_BOX) { d = max(abs(r.x), max(abs(r.y), abs(r.z))); }
	if (d > f.range.y) { return v; }
	const span: float32 = f.range.y - f.range.x;
	const weight: float32 = d <= f.range.x || !(span > 0.0) ? 1.0 : 1.0 - (d - f.range.x) / span;
	const toward: Vec3f = scaled(unitOrZero(r), d >= f.range.w ? -1.0 : 1.0);
	const speed: float32 = length(v);
	const pushed: Vec3f = v + scaled(scaled(f.push.xyz + scaled(toward, f.push.w), weight), multiplier * dt);
	let drag: float32 = f.drag.x * weight;
	if (f.drag.y == 1.0) { drag = drag * size * size; }
	if (f.drag.z == 1.0) { drag = drag * speed * speed; }
	const now: float32 = length(pushed);
	if (!(drag > 0.0 && now > 0.0)) { return pushed; }
	return scaled(pushed, max(now - drag * multiplier * dt, 0.0) / now);
}

// ---- vector field ----

// A box a 3D texture fills: its coordinate, -0.5 to 0.5 across it, by axis, and the way back.
export struct VectorFieldRows {
	// xyz the coordinate's factors, w its offset.
	intoFieldX: Vec4f;
	intoFieldY: Vec4f;
	intoFieldZ: Vec4f;
	// xyz a field value's factors; w the intensity, the drag or -1 for an absolute force, and 1 to
	// keep a value's length whatever the box's scale.
	outOfFieldX: Vec4f;
	outOfFieldY: Vec4f;
	outOfFieldZ: Vec4f;
	// x the factor and y the offset from a texel to its value, z 1 when nothing is felt outside.
	decode: Vec4f;
}

// The texture coordinate of `p`, w 0 where the field is not felt.
export function vectorFieldPoint(p: Vec3f, f: VectorFieldRows): Vec4f {
	const x: float32 = dot(p, f.intoFieldX.xyz) + f.intoFieldX.w;
	const y: float32 = dot(p, f.intoFieldY.xyz) + f.intoFieldY.w;
	const z: float32 = dot(p, f.intoFieldZ.xyz) + f.intoFieldZ.w;
	const outside: boolean = max(abs(x), max(abs(y), abs(z))) > 0.5;
	const felt: float32 = outside && f.decode.z == 1.0 ? 0.0 : 1.0;
	return vec4f(x + 0.5, y + 0.5, z + 0.5, felt);
}

const VALUE_FLOOR: float32 = 0.00001;

// VectorFieldForce.cs:88-128 and ForceHelper.cs @09e812d for a particle of mass 1: the field's value
// is a force, or a velocity the drag draws the particle to.
export function throughVectorField(v: Vec3f, texel: Vec3f, f: VectorFieldRows, dt: float32): Vec3f {
	const value: Vec3f = scaled(texel, f.decode.x) + vec3f(f.decode.y, f.decode.y, f.decode.y);
	let push: Vec3f = vec3f(dot(value, f.outOfFieldX.xyz), dot(value, f.outOfFieldY.xyz), dot(value, f.outOfFieldZ.xyz));
	if (f.outOfFieldZ.w == 1.0) {
		push = scaled(push, sqrt(lengthSquared(value) / max(VALUE_FLOOR, lengthSquared(push))));
	}
	push = scaled(push, f.outOfFieldX.w);
	if (f.outOfFieldY.w < 0.0) { return v + scaled(push, dt); }
	return v + scaled(push - v, min(1.0, f.outOfFieldY.w * dt));
}

// ---- signed distance field and conform ----

// Where a distance field sits. Its texels hold the distance to the surface over the longest side of
// its box, negative inside, as Unity's SDF baker writes them (VFXCommon.hlsl:277-292 @09e812d).
export struct SdfRows {
	// The field's coordinate, -0.5 to 0.5 across the box, by axis: xyz the factors, w the offset.
	toX: Vec4f;
	toY: Vec4f;
	toZ: Vec4f;
	// xyz the box's sides, w one texel along the longest.
	size: Vec4f;
	// xyz the box's centre, w its longest side.
	center: Vec4f;
}

// The texture coordinate of `p` held inside the box, and in w how far outside it `p` is.
export function sdfPoint(p: Vec3f, f: SdfRows): Vec4f {
	const at: Vec3f = vec3f(dot(p, f.toX.xyz) + f.toX.w, dot(p, f.toY.xyz) + f.toY.w, dot(p, f.toZ.xyz) + f.toZ.w)
		+ vec3f(0.5, 0.5, 0.5);
	const held: Vec3f = saturate(at);
	return vec4f(held.x, held.y, held.z, length((at - held) * f.size.xyz));
}

// ConformToSphere.cs and ConformToSDF.cs:86-93 @09e812d: the speed along the unit `toward` is driven
// to `pull.x`, by at most `pull.y` a second far from the surface and `pull.w` within `pull.z` of it.
function conformed(v: Vec3f, toward: Vec3f, distance: float32, pull: Vec4f, dt: float32): Vec3f {
	const near: float32 = pull.z * 2.0;
	const t: float32 = near > 0.0 ? saturate(abs(distance) / near) : 1.0;
	const ratio: float32 = t * t * (3.0 - 2.0 * t);
	const change: float32 = sign(distance) * pull.x * ratio - dot(toward, v);
	const most: float32 = dt * (pull.w + (pull.y - pull.w) * ratio);
	return v + scaled(toward, sign(change) * min(abs(change), most));
}

export function conformToSphere(v: Vec3f, p: Vec3f, sphere: Vec4f, pull: Vec4f, dt: float32): Vec3f {
	const inward: Vec3f = sphere.xyz - p;
	return conformed(v, unitOf(inward), length(inward) - sphere.w, pull, dt);
}

const SDF_TAP: float32 = 0.01;

// The k-th of the four coordinates conformToSdf reads, from sdfPoint's.
export function sdfTap(at: Vec4f, k: int32): Vec3f {
	return at.xyz + vec3f(k == 1 ? SDF_TAP : 0.0, k == 2 ? SDF_TAP : 0.0, k == 3 ? SDF_TAP : 0.0);
}

// ConformToSDF.cs:62-93 @09e812d. Outside the box a particle heads for its centre.
export function conformToSdf(v: Vec3f, p: Vec3f, texels: Vec4f, f: SdfRows, pull: Vec4f, dt: float32): Vec3f {
	const x: float32 = dot(p, f.toX.xyz) + f.toX.w;
	const y: float32 = dot(p, f.toY.xyz) + f.toY.w;
	const z: float32 = dot(p, f.toZ.xyz) + f.toZ.w;
	const outside: float32 = max(max(abs(x), max(abs(y), abs(z))) - 0.5, 0.0);
	const slope: Vec3f = scaled(f.toX.xyz, texels.y - texels.x) + scaled(f.toY.xyz, texels.z - texels.x)
		+ scaled(f.toZ.xyz, texels.w - texels.x);
	const toward: Vec3f = outside > 0.0 ? f.center.xyz - p : scaled(slope, texels.x > 0.0 ? -1.0 : 1.0);
	return conformed(v, unitOf(toward), abs(texels.x + outside) * f.center.w, pull, dt);
}
