import { length, vec3f, vec4f } from "../../shader/std";
import { unitDraw } from "../curve";
import {
	AGE, COLOR_A, COLOR_B, COLOR_G, COLOR_R, LIFETIME, NO_PARTICLE, PENDING, POS_X, POS_Y, POS_Z,
	SIZE_X, START_SIZE_X,
} from "../columns";
import {
	DRAW_TRAIL, DRAW_TRAIL_LIFETIME, pointExpired, pointSeconds, pointTravel,
} from "../trailBlock";
import {
	RING_EMPTY, RING_LIVE, RING_ORPHAN, TrailBindings, TrailInput, columnAt, pointAt, pointCell,
	through, whole,
} from "./bindings";

// Whether the ring's oldest `gone` points are the ones older than it keeps them at age `age`.
function expiredPoints(b: TrailBindings, ring: uint32, age: float32, seconds: float32): uint32 {
	const first = b.rings[ring].first;
	const count = b.rings[ring].count;
	let gone: uint32 = 0;
	for (let k: uint32 = 0; k < count; k++) {
		if (!pointExpired(age, b.points[pointCell(b, ring, first + k) + 3].v, seconds)) { break; }
		gone = k + 1;
	}
	return gone;
}

// trailRing.ms after one step of the particles: the trails of the dead age and drain, a trail whose
// particle died this step drains from here on or goes with it, and a live particle records a point.
export function trailRecordCs(input: TrailInput, b: TrailBindings): void {
	const slot = input.id.x;
	if (slot >= whole(b.params.counts.y)) { return; }
	const each = whole(b.params.counts.z);
	const pointsEach = whole(b.params.counts.w);
	const age = columnAt(b, AGE, slot);
	const lifetime = columnAt(b, LIFETIME, slot);
	const seed = b.seeds[slot].v;
	const alive = columnAt(b, PENDING, slot) != NO_PARTICLE;
	let turn = b.turns[slot].v;
	let ring = slot * each + turn;
	const owned = b.rings[ring].state == RING_LIVE;
	for (let q: uint32 = 0; q < each; q++) {
		const o = slot * each + q;
		if (b.rings[o].state == RING_ORPHAN) {
			const older: float32 = b.rings[o].life.x + b.params.step.x;
			const gone = expiredPoints(b, o, older, b.rings[o].life.w);
			b.rings[o].life.x = older;
			b.rings[o].first = (b.rings[o].first + gone) % pointsEach;
			b.rings[o].count = b.rings[o].count - gone;
			if (b.rings[o].count == 0) { b.rings[o].state = RING_EMPTY; }
		}
	}
	if (!alive) {
		if (owned) {
			if (b.params.step.w == 1.0 && b.rings[ring].count > 0) {
				b.rings[ring].state = RING_ORPHAN;
				b.rings[ring].life.x = age;
			} else {
				b.rings[ring].state = RING_EMPTY;
				b.rings[ring].count = 0;
			}
		}
		return;
	}
	if (!(unitDraw(seed, DRAW_TRAIL) < b.params.step.z)) { return; }
	const share: float32 = b.params.seconds.x +
		(b.params.seconds.y - b.params.seconds.x) * unitDraw(seed, DRAW_TRAIL_LIFETIME);
	let seconds: float32 = b.rings[ring].life.w;
	if (!owned || b.rings[ring].seed != seed) {
		if (owned) { b.rings[ring].state = RING_ORPHAN; }
		turn = (turn + 1) % each;
		ring = slot * each + turn;
		b.turns[slot].v = turn;
		b.rings[ring].seed = seed;
		b.rings[ring].first = 0;
		b.rings[ring].count = 0;
		b.rings[ring].state = RING_LIVE;
		seconds = pointSeconds(
			share, lifetime, columnAt(b, START_SIZE_X, slot), b.params.seconds.z,
		);
	}
	const own = vec3f(columnAt(b, POS_X, slot), columnAt(b, POS_Y, slot), columnAt(b, POS_Z, slot));
	const p = through(own, b.params.pointX, b.params.pointY, b.params.pointZ);
	const dropped = expiredPoints(b, ring, age, seconds);
	let first = (b.rings[ring].first + dropped) % pointsEach;
	let count = b.rings[ring].count - dropped;
	let travelled: float32 = 0.0;
	if (count > 0) {
		const newest = pointCell(b, ring, first + count - 1);
		travelled = pointTravel(
			b.points[newest + 4].v, length(p - pointAt(b, newest)), b.params.step.y,
		);
	}
	if (travelled >= 0.0) {
		if (count == pointsEach) {
			first = (first + 1) % pointsEach;
			count = count - 1;
		}
		const at = pointCell(b, ring, first + count);
		b.points[at].v = p.x;
		b.points[at + 1].v = p.y;
		b.points[at + 2].v = p.z;
		b.points[at + 3].v = age;
		b.points[at + 4].v = travelled;
		count = count + 1;
	}
	const size = columnAt(b, SIZE_X, slot);
	b.rings[ring].first = first;
	b.rings[ring].count = count;
	b.rings[ring].head = vec4f(own.x, own.y, own.z, 0.0);
	b.rings[ring].color = vec4f(
		columnAt(b, COLOR_R, slot), columnAt(b, COLOR_G, slot), columnAt(b, COLOR_B, slot),
		columnAt(b, COLOR_A, slot),
	);
	b.rings[ring].life = vec4f(
		age, lifetime, size, pointSeconds(share, lifetime, size, b.params.seconds.z),
	);
}
