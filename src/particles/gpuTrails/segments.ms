import { Vec4f, atomicAdd, atomicLoad, atomicStore, length, min, vec4f } from "../../shader/std";
import { TrailEnd, TrailQuad, trailQuad } from "../trailBlock";
import {
	RING_EMPTY, RING_LIVE, TrailBindings, TrailInput, pointAt, pointCell, through, whole,
} from "./bindings";
import { endOf } from "./look";

export const QUAD_ROWS: uint32 = 9;

// Row `r` of the instance that shows `q`.
export function quadRow(q: TrailQuad, r: uint32): Vec4f {
	if (r == 0) { return vec4f(q.middle.x, q.middle.y, q.middle.z, q.length); }
	if (r == 1) { return vec4f(q.width, 0.0, 0.0, q.turn); }
	if (r == 2) { return q.uv; }
	if (r == 3) { return q.color; }
	return vec4f(0.0, 0.0, 0.0, 0.0);
}

// The draw record before the segments are written: no trail yet, or one instance per live particle
// of a ribbon, whose newest shows none.
export function trailBeginCs(input: TrailInput, b: TrailBindings): void {
	if (input.id.x != 0) { return; }
	const alive = atomicLoad(b.counters[whole(b.params.ribbon.z)].v);
	let instances: uint32 = 0;
	if (b.params.ribbon.x > 0.0) { instances = alive; }
	atomicStore(b.record[0].v, 6);
	atomicStore(b.record[1].v, instances);
	atomicStore(b.record[2].v, 0);
	atomicStore(b.record[3].v, 0);
}

// One ring as a chain: a live particle, then its points back to the oldest, the newest left out
// when the particle sits on it; a dead one's points alone. Two walks: the length, then the
// segments, in a run of instances the ring takes with one add, as Unity's outputs append
// (VFXParticleCommon.template:380).
export function trailWriteCs(input: TrailInput, b: TrailBindings): void {
	const ring = input.id.x;
	if (ring >= whole(b.params.counts.y) * whole(b.params.counts.z)) { return; }
	const state = b.rings[ring].state;
	const count = b.rings[ring].count;
	if (state == RING_EMPTY || count == 0) { return; }
	const first = b.rings[ring].first;
	const newest = pointCell(b, ring, first + count - 1);
	const newestPlace = through(
		pointAt(b, newest), b.params.pointX, b.params.pointY, b.params.pointZ,
	);
	const live = state == RING_LIVE;
	let head = newestPlace;
	if (live) {
		head = through(b.rings[ring].head.xyz, b.params.headX, b.params.headY, b.params.headZ);
	}
	const gap = length(head - newestPlace);
	// Points shown: all, but one the particle still sits on.
	const shown: uint32 = live && !(gap > 0.0) ? count - 1 : count;
	const vertices: uint32 = live ? shown + 1 : shown;
	if (vertices < 2) { return; }
	const lead: uint32 = live ? 1 : 0;
	let total: float32 = 0.0;
	let from = head;
	for (let v: uint32 = 1; v < vertices; v++) {
		const p = through(
			pointAt(b, pointCell(b, ring, first + shown + lead - 1 - v)), b.params.pointX,
			b.params.pointY, b.params.pointZ,
		);
		total = total + length(p - from);
		from = p;
	}
	const base = atomicAdd(b.record[1].v, vertices - 1);
	const life = b.rings[ring].life;
	const color = b.rings[ring].color;
	const seed = b.rings[ring].seed;
	const tN: float32 = life.y > 0.0 ? min(life.x / life.y, 1.0) : 1.0;
	const travelled: float32 = b.points[newest + 4].v + gap;
	let s: float32 = 0.0;
	from = head;
	let newer: TrailEnd = { place: head, width: 0.0, color, u: 0.0 };
	for (let v: uint32 = 0; v < vertices; v++) {
		let p = head;
		if (v > 0) {
			p = through(
				pointAt(b, pointCell(b, ring, first + shown + lead - 1 - v)), b.params.pointX,
				b.params.pointY, b.params.pointZ,
			);
			s = s + length(p - from);
		}
		const end = endOf(
			b, p, life.z, color, tN, seed, s, total, v as float32, vertices as float32, travelled,
		);
		if (v > 0) {
			const q = trailQuad(newer, end, b.params.right.xyz, b.params.up.xyz, b.params.tile);
			for (let r: uint32 = 0; r < QUAD_ROWS; r++) {
				b.instances[(base + v - 1) * QUAD_ROWS + r].v = quadRow(q, r);
			}
		}
		newer = end;
		from = p;
	}
}
