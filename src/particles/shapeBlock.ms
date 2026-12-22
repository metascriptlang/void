// Unity's Shape module (docs/PARTICLES-SIM.md §2) as vec4 rows and one sample in the shader
// vocabulary, so T0 (shape.ms) and the GPU target's init kernel place a spawn by one source. Every
// draw is keyed on the particle's seed: a sample is a pure function of the seed, its place in the
// burst and the emitter's arc and radius timers.

import { Vec3f, Vec4f, cos, floor, fract, pow, sin, sqrt, vec3f } from "../shader/std";
import { unitDraw } from "./curve";

// ShapeType as row numbers. SHAPE_POINT is a disabled module, or a source the app's geometry feeds.
export const SHAPE_POINT: float32 = 0.0;
export const SHAPE_SPHERE: float32 = 1.0;
export const SHAPE_HEMISPHERE: float32 = 2.0;
export const SHAPE_CIRCLE: float32 = 3.0;
export const SHAPE_CONE: float32 = 4.0;
export const SHAPE_CONE_VOLUME: float32 = 5.0;
export const SHAPE_BOX: float32 = 6.0;
export const SHAPE_BOX_SHELL: float32 = 7.0;
export const SHAPE_BOX_EDGE: float32 = 8.0;
export const SHAPE_RECTANGLE: float32 = 9.0;
export const SHAPE_EDGE: float32 = 10.0;
export const SHAPE_DONUT: float32 = 11.0;
export const SHAPE_GODOT_SPHERE: float32 = 12.0;
// The ones surfaceBlock.ms samples: y the normal offset and w the patches of a mesh, z the thickness of
// a field.
export const SHAPE_MESH: float32 = 13.0;
export const SHAPE_FIELD: float32 = 14.0;
export const SHAPE_SEEN: float32 = 15.0;

// ShapeMultiModeValue as row numbers.
export const MODE_RANDOM: float32 = 0.0;
export const MODE_LOOP: float32 = 1.0;
export const MODE_PING_PONG: float32 = 2.0;
export const MODE_BURST_SPREAD: float32 = 3.0;

export struct ShapeRows {
	// x a SHAPE_ number, y radius, z radiusThickness, w donutRadius.
	kind: Vec4f;
	// x the tangent of the cone's angle, y length, z arc in degrees, w 1 when the arc closes.
	cone: Vec4f;
	// x the arc's MODE_, y arcSpread, z the radius's MODE_, w radiusSpread.
	modes: Vec4f;
	// x sphericalDirectionAmount, y randomDirectionAmount, z randomPositionAmount, w unused.
	blend: Vec4f;
	// The shape's own matrix by output axis: xyz the row vector's factors, w the translation.
	toX: Vec4f;
	toY: Vec4f;
	toZ: Vec4f;
}

export struct ShapeSpot {
	position: Vec3f;
	direction: Vec3f;
}

const TWO_PI: float32 = 6.283185307179586;
const DEGREE: float32 = 0.017453292519943295;
const CUBE_ROOT: float32 = 0.333333343;
// Vec3.normalized's floor (math3d.ms), below which a direction is zero.
const EPSILON: float32 = 1e-10;

const DRAW_A: uint32 = 101;
const DRAW_B: uint32 = 102;
const DRAW_C: uint32 = 103;
const DRAW_ARC: uint32 = 104;
const DRAW_RADIUS: uint32 = 105;
const DRAW_FACE: uint32 = 106;
const DRAW_SIDE: uint32 = 107;
const DRAW_DIR_A: uint32 = 108;
const DRAW_DIR_B: uint32 = 109;
const DRAW_POS_X: uint32 = 110;
const DRAW_POS_Y: uint32 = 111;
const DRAW_POS_Z: uint32 = 112;
const DRAW_VOLUME: uint32 = 113;

// One multi-mode value in [0, 1], then quantized by `spread`. BurstSpread reaches both ends of an
// open range and stops one step short of closing a full circle (tests/unity/goldens
// shape_circle_arc180_burstspread4, _arc360_).
function modeValue(
	mode: float32, spread: float32, timer: float32, random: float32, index: float32, steps: float32,
): float32 {
	let u: float32 = random;
	if (mode == MODE_LOOP) { u = fract(timer); }
	if (mode == MODE_PING_PONG) {
		const x: float32 = fract(timer * 0.5) * 2.0;
		u = x > 1.0 ? 2.0 - x : x;
	}
	if (mode == MODE_BURST_SPREAD) { u = steps > 0.0 ? index / steps : 0.0; }
	// A share on a step belongs to it on both targets, whichever way the quotient rounds.
	if (spread > 0.0) { u = floor(u / spread + 0.00001) * spread; }
	return u;
}

export function lengthSquared(v: Vec3f): float32 {
	return v.x * v.x + v.y * v.y + v.z * v.z;
}

export function scaled(v: Vec3f, k: float32): Vec3f {
	return vec3f(v.x * k, v.y * k, v.z * k);
}

// `v` at length 1, zero when it has none (Vec3.normalized).
export function unitOrZero(v: Vec3f): Vec3f {
	const l: float32 = lengthSquared(v);
	if (l < EPSILON) { return vec3f(0.0, 0.0, 0.0); }
	return scaled(v, 1.0 / sqrt(l));
}

function onSphere(u: float32, turn: float32): Vec3f {
	const z: float32 = u * 2.0 - 1.0;
	const phi: float32 = turn * TWO_PI;
	const ring: float32 = sqrt(1.0 - z * z);
	return vec3f(ring * cos(phi), ring * sin(phi), z);
}

function blended(from: Vec3f, to: Vec3f, amount: float32): Vec3f {
	const mixed: Vec3f = vec3f(
		from.x + (to.x - from.x) * amount, from.y + (to.y - from.y) * amount, from.z + (to.z - from.z) * amount,
	);
	if (lengthSquared(mixed) > 0.0) { return unitOrZero(mixed); }
	return from;
}

function boxPoint(kind: float32, seed: uint32): Vec3f {
	const x: float32 = unitDraw(seed, DRAW_A) - 0.5;
	const y: float32 = unitDraw(seed, DRAW_B) - 0.5;
	const z: float32 = unitDraw(seed, DRAW_C) - 0.5;
	if (kind == SHAPE_BOX) { return vec3f(x, y, z); }
	const side: float32 = unitDraw(seed, DRAW_SIDE) < 0.5 ? -0.5 : 0.5;
	const pick: float32 = unitDraw(seed, DRAW_FACE) * 3.0;
	if (kind == SHAPE_BOX_SHELL) {
		if (pick < 1.0) { return vec3f(side, y, z); }
		if (pick < 2.0) { return vec3f(x, side, z); }
		return vec3f(x, y, side);
	}
	const other: float32 = unitDraw(seed, DRAW_VOLUME) < 0.5 ? -0.5 : 0.5;
	if (pick < 1.0) { return vec3f(x, side, other); }
	if (pick < 2.0) { return vec3f(side, y, other); }
	return vec3f(side, other, z);
}

// The sample before the direction options; cone, circle, rectangle and box emit along +Z as
// Unity's do. `place`: x the spawn's index in its burst, y the burst's count, z and w the
// emitter's arc and radius timers at the spawn instant.
function rawSpot(s: ShapeRows, seed: uint32, place: Vec4f): ShapeSpot {
	const kind: float32 = s.kind.x;
	const radius: float32 = s.kind.y;
	const up: Vec3f = vec3f(0.0, 0.0, 1.0);
	if (kind == SHAPE_POINT) { return { position: vec3f(0.0, 0.0, 0.0), direction: up }; }
	if (kind == SHAPE_BOX || kind == SHAPE_BOX_SHELL || kind == SHAPE_BOX_EDGE) {
		return { position: boxPoint(kind, seed), direction: up };
	}
	if (kind == SHAPE_RECTANGLE) {
		return { position: vec3f(unitDraw(seed, DRAW_A) - 0.5, unitDraw(seed, DRAW_B) - 0.5, 0.0), direction: up };
	}
	if (kind == SHAPE_GODOT_SPHERE) {
		const surface: Vec3f = scaled(onSphere(unitDraw(seed, DRAW_A), unitDraw(seed, DRAW_B)), radius);
		const at: Vec3f = scaled(surface, unitDraw(seed, DRAW_C));
		if (lengthSquared(surface) > 0.0) { return { position: at, direction: unitOrZero(surface) }; }
		return { position: at, direction: up };
	}
	const along: float32 = modeValue(
		s.modes.z, s.modes.w, place.w, unitDraw(seed, DRAW_RADIUS), place.x, place.y - 1.0,
	);
	if (kind == SHAPE_EDGE) {
		return { position: vec3f((along * 2.0 - 1.0) * radius, 0.0, 0.0), direction: vec3f(0.0, 1.0, 0.0) };
	}
	// The fraction of the radius that fills a shell of the thickness uniformly, in 3 dimensions or 2.
	const inner: float32 = 1.0 - s.kind.z;
	if (kind == SHAPE_SPHERE || kind == SHAPE_HEMISPHERE) {
		const cube: float32 = inner * inner * inner;
		let dir: Vec3f = onSphere(unitDraw(seed, DRAW_A), unitDraw(seed, DRAW_B));
		if (kind == SHAPE_HEMISPHERE && dir.z < 0.0) { dir = vec3f(dir.x, dir.y, -dir.z); }
		return { position: scaled(dir, radius * pow(cube + (1.0 - cube) * along, CUBE_ROOT)), direction: dir };
	}
	const square: float32 = inner * inner;
	const fraction: float32 = sqrt(square + (1.0 - square) * along);
	const turn: float32 = modeValue(
		s.modes.x, s.modes.y, place.z, unitDraw(seed, DRAW_ARC), place.x, place.y - 1.0 + s.cone.w,
	);
	const theta: float32 = turn * s.cone.z * DEGREE;
	const radial: Vec3f = vec3f(cos(theta), sin(theta), 0.0);
	if (kind == SHAPE_CIRCLE) { return { position: scaled(radial, radius * fraction), direction: radial }; }
	if (kind == SHAPE_DONUT) {
		const phi: float32 = unitDraw(seed, DRAW_C) * TWO_PI;
		const tube: Vec3f = vec3f(radial.x * cos(phi), radial.y * cos(phi), sin(phi));
		const wide: float32 = s.kind.w * fraction;
		return {
			position: vec3f(radial.x * radius + tube.x * wide, radial.y * radius + tube.y * wide, tube.z * wide),
			direction: tube,
		};
	}
	const lean: float32 = fraction * s.cone.x;
	const dir: Vec3f = unitOrZero(vec3f(radial.x * lean, radial.y * lean, 1.0));
	const base: Vec3f = scaled(radial, radius * fraction);
	if (kind == SHAPE_CONE) { return { position: base, direction: dir }; }
	const reach: float32 = s.cone.y * unitDraw(seed, DRAW_VOLUME) / dir.z;
	return { position: vec3f(base.x + dir.x * reach, base.y + dir.y * reach, base.z + dir.z * reach), direction: dir };
}

// A spawn in the emitter's space: the sample with Unity's direction and position options (SIM
// §2.3: spherize, then randomize, then the random offset), through the shape's own matrix.
export function shapeSpot(s: ShapeRows, seed: uint32, place: Vec4f): ShapeSpot {
	return placedSpot(s, seed, rawSpot(s, seed, place));
}

export function placedSpot(s: ShapeRows, seed: uint32, raw: ShapeSpot): ShapeSpot {
	let d: Vec3f = raw.direction;
	let p: Vec3f = raw.position;
	if (s.blend.x > 0.0 && lengthSquared(p) > 0.0) { d = blended(d, unitOrZero(p), s.blend.x); }
	if (s.blend.y > 0.0) {
		d = blended(d, onSphere(unitDraw(seed, DRAW_DIR_A), unitDraw(seed, DRAW_DIR_B)), s.blend.y);
	}
	if (s.blend.z > 0.0) {
		p = vec3f(
			p.x + (unitDraw(seed, DRAW_POS_X) * 2.0 - 1.0) * s.blend.z,
			p.y + (unitDraw(seed, DRAW_POS_Y) * 2.0 - 1.0) * s.blend.z,
			p.z + (unitDraw(seed, DRAW_POS_Z) * 2.0 - 1.0) * s.blend.z,
		);
	}
	return {
		position: vec3f(
			p.x * s.toX.x + p.y * s.toX.y + p.z * s.toX.z + s.toX.w,
			p.x * s.toY.x + p.y * s.toY.y + p.z * s.toY.z + s.toY.w,
			p.x * s.toZ.x + p.y * s.toZ.y + p.z * s.toZ.z + s.toZ.w,
		),
		direction: unitOrZero(vec3f(
			d.x * s.toX.x + d.y * s.toX.y + d.z * s.toX.z,
			d.x * s.toY.x + d.y * s.toY.y + d.z * s.toY.z,
			d.x * s.toZ.x + d.y * s.toZ.y + d.z * s.toZ.z,
		)),
	};
}
