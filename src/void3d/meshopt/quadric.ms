// meshoptimizer 67a14bf, src/simplifier.cpp (../meshSimplify.ms): the summed squared distance to
// planes and points, as a quadratic form.
// Copyright (c) 2016-2026 Arseny Kapoulkine, MIT licence: meshoptimizer-LICENSE.md.

import { Vec3 } from "../../math/math3d";

// a00 x² + a11 y² + a22 z² + 2 (a10 xy + a20 xz + a21 yz + b0 x + b1 y + b2 z) + c, of weight w.
export struct Quadric {
	a00: float32;
	a11: float32;
	a22: float32;
	a10: float32;
	a20: float32;
	a21: float32;
	b0: float32;
	b1: float32;
	b2: float32;
	c: float32;
	w: float32;
}

export function zero(this typeof Quadric): Quadric {
	return {
		a00: 0.0, a11: 0.0, a22: 0.0, a10: 0.0, a20: 0.0, a21: 0.0,
		b0: 0.0, b1: 0.0, b2: 0.0, c: 0.0, w: 0.0,
	};
}

export function addQuadric(ref into: Quadric, of: Quadric): void {
	into.a00 += of.a00;
	into.a11 += of.a11;
	into.a22 += of.a22;
	into.a10 += of.a10;
	into.a20 += of.a20;
	into.a21 += of.a21;
	into.b0 += of.b0;
	into.b1 += of.b1;
	into.b2 += of.b2;
	into.c += of.c;
	into.w += of.w;
}

export function errorAt(this q: Quadric, p: Vec3): float32 {
	const twice: float32 = 2.0;
	const x: float32 = (q.b0 + q.a10 * p.y) * twice + q.a00 * p.x;
	const y: float32 = (q.b1 + q.a21 * p.z) * twice + q.a11 * p.y;
	const z: float32 = (q.b2 + q.a20 * p.x) * twice + q.a22 * p.z;
	const sum: float32 = q.c + x * p.x + y * p.y + z * p.z;
	const one: float32 = 1.0;
	const share: float32 = q.w == 0.0 ? 0.0 : one / q.w;
	return (sum < 0.0 ? -sum : sum) * share;
}

function ofPlane(normal: Vec3, d: float32, w: float32): Quadric {
	const aw: float32 = normal.x * w;
	const bw: float32 = normal.y * w;
	const cw: float32 = normal.z * w;
	const dw: float32 = d * w;
	return {
		a00: normal.x * aw, a11: normal.y * bw, a22: normal.z * cw,
		a10: normal.x * bw, a20: normal.x * cw, a21: normal.y * cw,
		b0: normal.x * dw, b1: normal.y * dw, b2: normal.z * dw,
		c: d * dw, w: w,
	};
}

export function ofPoint(this typeof Quadric, p: Vec3, w: float32): Quadric {
	return {
		a00: w, a11: w, a22: w, a10: 0.0, a20: 0.0, a21: 0.0,
		b0: -p.x * w, b1: -p.y * w, b2: -p.z * w,
		c: (p.x * p.x + p.y * p.y + p.z * p.z) * w, w: w,
	};
}

function lengthOf(v: Vec3): float32 {
	return Math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z) as float32;
}

function through(p: Vec3, across: Vec3, length: float32, w: float32): Quadric {
	const n: Vec3 = length > 0.0 ?
		{ x: across.x / length, y: across.y / length, z: across.z / length } : across;
	return ofPlane(n, -(n.x * p.x + n.y * p.y + n.z * p.z), w);
}

// The plane of a triangle, weighted by the root of its area, for silhouettes to hold.
export function ofTriangle(
	this typeof Quadric, a: Vec3, b: Vec3, c: Vec3, weight: float32,
): Quadric {
	const u: Vec3 = b - a;
	const v: Vec3 = c - a;
	const normal: Vec3 = {
		x: u.y * v.z - u.z * v.y, y: u.z * v.x - u.x * v.z, z: u.x * v.y - u.y * v.x,
	};
	const area: float32 = lengthOf(normal);
	return through(a, normal, area, (Math.sqrt(area) as float32) * weight);
}

// The plane through the edge a-b that stands across the triangle, weighted by the edge's length.
export function ofTriangleEdge(
	this typeof Quadric, a: Vec3, b: Vec3, c: Vec3, weight: float32,
): Quadric {
	const edge: Vec3 = b - a;
	const square: float32 = edge.x * edge.x + edge.y * edge.y + edge.z * edge.z;
	const side: Vec3 = c - a;
	const along: float32 = side.x * edge.x + side.y * edge.y + side.z * edge.z;
	const across: Vec3 = {
		x: side.x * square - edge.x * along,
		y: side.y * square - edge.y * along,
		z: side.z * square - edge.z * along,
	};
	return through(a, across, lengthOf(across), (Math.sqrt(square) as float32) * weight);
}
