import { atomicLoad, length, vec3f, vec4f } from "../../shader/std";
import {
	AGE, COLOR_A, COLOR_B, COLOR_G, COLOR_R, LIFETIME, POS_X, POS_Y, POS_Z, RIBBON, SIZE_X,
} from "../columns";
import { TrailEnd, trailQuad } from "../trailBlock";
import { TrailBindings, TrailInput, columnAt, through, whole } from "./bindings";
import { endOf } from "./look";
import { QUAD_ROWS, quadRow } from "./segments";

// Ribbon `id` through the live particles, youngest first in `order`: each particle's link to the
// next newer of its ribbon, and the ribbon's length and vertices (trail.ms buildRibbons).
export function ribbonWalkCs(input: TrailInput, b: TrailBindings): void {
	const chain = input.id.x;
	if (chain >= whole(b.params.ribbon.x)) { return; }
	const alive = atomicLoad(b.counters[whole(b.params.ribbon.z)].v);
	const attached = b.params.ribbon.y == 1.0;
	let n: uint32 = attached ? 1 : 0;
	let total: float32 = 0.0;
	let newer = b.params.emitter;
	let newerSlot: float32 = 0.0;
	for (let i: uint32 = 0; i < alive; i++) {
		const slot = b.order[i].v;
		if (columnAt(b, RIBBON, slot) == (chain as float32)) {
			const p = through(
				vec3f(columnAt(b, POS_X, slot), columnAt(b, POS_Y, slot), columnAt(b, POS_Z, slot)),
				b.params.headX, b.params.headY, b.params.headZ,
			);
			// The emitter's end of a ribbon has the width and colour of its newest particle.
			if (attached && n == 1) { newerSlot = slot as float32; }
			if (n > 0) { total = total + length(p - newer.xyz); }
			const own = vec4f(p.x, p.y, p.z, total);
			b.links[i].newer = newer;
			b.links[i].own = own;
			b.links[i].ids = vec4f(newerSlot, n as float32, 0.0, 0.0);
			newer = own;
			newerSlot = slot as float32;
			n = n + 1;
		}
	}
	b.totals[chain].total = total;
	b.totals[chain].count = n;
}

// The segment that ends at each live particle, written at the particle's place in the order.
export function ribbonWriteCs(input: TrailInput, b: TrailBindings): void {
	const i = input.id.x;
	const alive = atomicLoad(b.counters[whole(b.params.ribbon.z)].v);
	if (i >= alive) { return; }
	const slot = b.order[i].v;
	const newer = b.links[i].newer;
	const own = b.links[i].own;
	const ids = b.links[i].ids;
	const none = vec4f(0.0, 0.0, 0.0, 0.0);
	if (ids.y == 0.0) {
		for (let r: uint32 = 0; r < QUAD_ROWS; r++) { b.instances[i * QUAD_ROWS + r].v = none; }
		return;
	}
	const chain = whole(columnAt(b, RIBBON, slot));
	const total = b.totals[chain].total;
	const vertices = b.totals[chain].count as float32;
	let first: TrailEnd = { place: newer.xyz, width: 0.0, color: none, u: 0.0 };
	let second: TrailEnd = { place: own.xyz, width: 0.0, color: none, u: 0.0 };
	for (let e: int32 = 0; e < 2; e++) {
		let at = own;
		let from = slot;
		let place = ids.y;
		if (e == 0) {
			at = newer;
			from = whole(ids.x);
			place = ids.y - 1.0;
		}
		const color = vec4f(
			columnAt(b, COLOR_R, from), columnAt(b, COLOR_G, from), columnAt(b, COLOR_B, from),
			columnAt(b, COLOR_A, from),
		);
		const end = endOf(
			b, at.xyz, columnAt(b, SIZE_X, from), color,
			columnAt(b, AGE, from) / columnAt(b, LIFETIME, from), chain + 1,
			at.w, total, place, vertices, 0.0,
		);
		if (e == 0) { first = end; } else { second = end; }
	}
	const q = trailQuad(first, second, b.params.right.xyz, b.params.up.xyz, b.params.tile);
	for (let r: uint32 = 0; r < QUAD_ROWS; r++) {
		b.instances[i * QUAD_ROWS + r].v = quadRow(q, r);
	}
}
