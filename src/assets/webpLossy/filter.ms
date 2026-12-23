// RFC 6386 §15.
// Copyright 2010 Google Inc., under libwebp-COPYING.txt.

import { FrameDecoder } from "./decoder";
import { clip8 } from "./samples";

function clampSigned(v: int32): int32 {
	return v < -128 ? -128 : v > 127 ? 127 : v;
}

function clampSigned5(v: int32): int32 {
	return v < -16 ? -16 : v > 15 ? 15 : v;
}

function filter2(p: uint8[], at: int32, step: int32): void {
	const p1 = p[at - 2 * step] as int32;
	const p0 = p[at - step] as int32;
	const q0 = p[at] as int32;
	const q1 = p[at + step] as int32;
	const a = 3 * (q0 - p0) + clampSigned(p1 - q1);
	p[at - step] = clip8(p0 + clampSigned5((a + 3) >> 3)) as uint8;
	p[at] = clip8(q0 - clampSigned5((a + 4) >> 3)) as uint8;
}

function filter4(p: uint8[], at: int32, step: int32): void {
	const p1 = p[at - 2 * step] as int32;
	const p0 = p[at - step] as int32;
	const q0 = p[at] as int32;
	const q1 = p[at + step] as int32;
	const a = 3 * (q0 - p0);
	const a1 = clampSigned5((a + 4) >> 3);
	const a2 = clampSigned5((a + 3) >> 3);
	const a3 = (a1 + 1) >> 1;
	p[at - 2 * step] = clip8(p1 + a3) as uint8;
	p[at - step] = clip8(p0 + a2) as uint8;
	p[at] = clip8(q0 - a1) as uint8;
	p[at + step] = clip8(q1 - a3) as uint8;
}

function filter6(p: uint8[], at: int32, step: int32): void {
	const p2 = p[at - 3 * step] as int32;
	const p1 = p[at - 2 * step] as int32;
	const p0 = p[at - step] as int32;
	const q0 = p[at] as int32;
	const q1 = p[at + step] as int32;
	const q2 = p[at + 2 * step] as int32;
	const a = clampSigned(3 * (q0 - p0) + clampSigned(p1 - q1));
	const a1 = (27 * a + 63) >> 7;
	const a2 = (18 * a + 63) >> 7;
	const a3 = (9 * a + 63) >> 7;
	p[at - 3 * step] = clip8(p2 + a3) as uint8;
	p[at - 2 * step] = clip8(p1 + a2) as uint8;
	p[at - step] = clip8(p0 + a1) as uint8;
	p[at] = clip8(q0 - a1) as uint8;
	p[at + step] = clip8(q1 - a2) as uint8;
	p[at + 2 * step] = clip8(q2 - a3) as uint8;
}

function filterEdgeSimple(p: uint8[], start: int32, across: int32, along: int32, limit: int32): void {
	const edgeLimit = 2 * limit + 1;
	for (let i: int32 = 0; i < 16; i++) {
		const at = start + i * along;
		const p1 = p[at - 2 * across] as int32;
		const p0 = p[at - across] as int32;
		const q0 = p[at] as int32;
		const q1 = p[at + across] as int32;
		if (4 * Math.abs(p0 - q0) + Math.abs(p1 - q1) <= edgeLimit) { filter2(p, at, across); }
	}
}

// One edge of `size` samples. A macroblock edge changes three samples on each side, an inner edge
// two.
function filterEdge(
	p: uint8[], start: int32, across: int32, along: int32, size: int32,
	limit: int32, inner: int32, hev: int32, macroblockEdge: boolean,
): void {
	const edgeLimit = 2 * limit + 1;
	for (let i: int32 = 0; i < size; i++) {
		const at = start + i * along;
		const p1 = p[at - 2 * across] as int32;
		const p0 = p[at - across] as int32;
		const q0 = p[at] as int32;
		const q1 = p[at + across] as int32;
		if (4 * Math.abs(p0 - q0) + Math.abs(p1 - q1) > edgeLimit) { continue; }
		const dp = Math.abs(p1 - p0);
		const dq = Math.abs(q1 - q0);
		if (dp > inner || dq > inner) { continue; }
		const p2 = p[at - 3 * across] as int32;
		const q2 = p[at + 2 * across] as int32;
		if (Math.abs(p2 - p1) > inner || Math.abs(q2 - q1) > inner) { continue; }
		const p3 = p[at - 4 * across] as int32;
		const q3 = p[at + 3 * across] as int32;
		if (Math.abs(p3 - p2) > inner || Math.abs(q3 - q2) > inner) { continue; }
		if (dp > hev || dq > hev) {
			filter2(p, at, across);
		} else if (macroblockEdge) {
			filter6(p, at, across);
		} else {
			filter4(p, at, across);
		}
	}
}

export function filterSimple(this d: FrameDecoder, mbX: int32, mbY: int32): void {
	const limit = d.limit[mbX];
	const stride = d.strideY;
	const at = (mbY * stride + mbX) * 16;
	if (mbX > 0) { filterEdgeSimple(d.planeY, at, 1, stride, limit + 4); }
	if (d.filterInner[mbX]) {
		for (let k: int32 = 4; k < 16; k += 4) { filterEdgeSimple(d.planeY, at + k, 1, stride, limit); }
	}
	if (mbY > 0) { filterEdgeSimple(d.planeY, at, stride, 1, limit + 4); }
	if (d.filterInner[mbX]) {
		for (let k: int32 = 4; k < 16; k += 4) {
			filterEdgeSimple(d.planeY, at + k * stride, stride, 1, limit);
		}
	}
}

export function filterComplex(this d: FrameDecoder, mbX: int32, mbY: int32): void {
	const limit = d.limit[mbX];
	const edge = limit + 4;
	const inner = d.innerLimit[mbX];
	const hev = d.hevThreshold[mbX];
	const sy = d.strideY;
	const suv = d.strideUv;
	const y = (mbY * sy + mbX) * 16;
	const uv = (mbY * suv + mbX) * 8;
	if (mbX > 0) {
		filterEdge(d.planeY, y, 1, sy, 16, edge, inner, hev, true);
		filterEdge(d.planeU, uv, 1, suv, 8, edge, inner, hev, true);
		filterEdge(d.planeV, uv, 1, suv, 8, edge, inner, hev, true);
	}
	if (d.filterInner[mbX]) {
		for (let k: int32 = 4; k < 16; k += 4) {
			filterEdge(d.planeY, y + k, 1, sy, 16, limit, inner, hev, false);
		}
		filterEdge(d.planeU, uv + 4, 1, suv, 8, limit, inner, hev, false);
		filterEdge(d.planeV, uv + 4, 1, suv, 8, limit, inner, hev, false);
	}
	if (mbY > 0) {
		filterEdge(d.planeY, y, sy, 1, 16, edge, inner, hev, true);
		filterEdge(d.planeU, uv, suv, 1, 8, edge, inner, hev, true);
		filterEdge(d.planeV, uv, suv, 1, 8, edge, inner, hev, true);
	}
	if (d.filterInner[mbX]) {
		for (let k: int32 = 4; k < 16; k += 4) {
			filterEdge(d.planeY, y + k * sy, sy, 1, 16, limit, inner, hev, false);
		}
		filterEdge(d.planeU, uv + 4 * suv, suv, 1, 8, limit, inner, hev, false);
		filterEdge(d.planeV, uv + 4 * suv, suv, 1, 8, limit, inner, hev, false);
	}
}
