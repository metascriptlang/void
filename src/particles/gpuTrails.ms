// The Trails module on the GPU target (ledger ~/metascript/.wt/traces/void-particles/trails.md):
// trailRing.ms's ring of points per particle, recorded after each step, and trail.ms's chains
// written as the Program.ParticleVisual quads particleWriter.ms writeTrails makes, through the
// formulas of trailBlock.ms. PerParticle trails keep fixed rings, as Unity's strips own a fixed
// range of slots (VFXDataParticle.cs:316 @09e812d); Ribbon chains link the live particles.
//
// A particle owns the ring that holds its seed. When trails outlive their particles each slot has
// several rings and a newborn takes the next in turn, enough that the one it takes has drained.

import {
	Vec3f, Vec3u, Vec4f, access, atomicAdd, atomicLoad, atomicStore, binding, builtin, length, min, vec2i, vec2u,
	vec3f, vec4f,
} from "../shader/std";
import { shaderCompute } from "../shader/program";
import { Mat4, Vec3, identity, position } from "../math/math3d";
import { DOOR_BUFFER_INDIRECT, DOOR_BUFFER_STORAGE, doorDestroyBuffer, doorMakeBuffer, doorMakeBufferOf } from "../gpu/doorGpu.ms";
import {
	applyComputePipeline, applyComputeResources, applyComputeUniformsOf, beginComputePass, computeDispatch,
	computeDispatchIndirect, computePipelineFor, endComputePass,
} from "../gpu/doorCompute.ms";
import { ParticleSystemAsset, SimulationSpace } from "./asset";
import { CompiledCurves } from "./compiled";
import { unitDraw } from "./curve";
import { GRADIENT_FIXED, keyColorMix, segmentValue } from "./curveRows";
import {
	AGE, COLOR_A, COLOR_B, COLOR_G, COLOR_R, LIFETIME, NO_PARTICLE, PENDING, POS_X, POS_Y, POS_Z, RIBBON, SIZE_X, START_SIZE_X,
} from "./columns";
import { ALIVE_ARGS_OFFSET, COUNT_ALIVE, GpuSimState } from "./gpuExecutor";
import { Counter } from "./stepBindings";
import { Column, Word } from "./simBlocks";
import { SimTables, flag } from "./simTables";
import { axisRows } from "./spawnRun";
import {
	DRAW_TRAIL, DRAW_TRAIL_LIFETIME, DRAW_TRAIL_LOOK, TRAIL_POINT_FLOATS, TrailEnd, TrailQuad, pointExpired, pointSeconds,
	pointTravel, trailQuad, trailShare, trailU, trailWidth,
} from "./trailBlock";
import { TrailShape, trailGap, trailShape, trailTables } from "./trailTables";

const TRAIL_WORKGROUP: int32 = 64;
const QUAD_ROWS: uint32 = 9;
export const RING_WORDS: int32 = 16;
const LINK_WORDS: int32 = 12;
const FLOATS_PER_POINT: uint32 = 5;

const RING_EMPTY: uint32 = 0;
export const RING_LIVE: uint32 = 1;
export const RING_ORPHAN: uint32 = 2;

// Everything a trail kernel reads that is the same for every particle.
export struct TrailParams {
	// x column stride, y capacity, z rings a slot, w points a ring.
	counts: Vec4f;
	// x seconds of the step, y minVertexDistance, z ratio, w 1 when trails outlive their particles.
	step: Vec4f;
	// The share of the lifetime points live, xy between two draws, z 1 when the size scales it.
	seconds: Vec4f;
	// x TrailTextureMode's number, y textureScale.x, z sizeAffectsWidth, w inheritParticleColor.
	modes: Vec4f;
	// The table rows of widthOverTrail, colorOverLifetime and colorOverTrail; w unused.
	looks: Vec4f;
	// x the ribbons, 0 for trails of particles; y 1 when they attach to the emitter; z the counter
	// that holds the live particles; w unused.
	ribbon: Vec4f;
	emitter: Vec4f;
	// From the simulation's space to the world, then from the space the points are in; a record takes
	// the second from the simulation's space to the one the points are kept in.
	headX: Vec4f;
	headY: Vec4f;
	headZ: Vec4f;
	pointX: Vec4f;
	pointY: Vec4f;
	pointZ: Vec4f;
	// The axes of the camera's view plane.
	right: Vec4f;
	up: Vec4f;
	// The texture region: u, v, u2, v2.
	tile: Vec4f;
}

export struct TrailRing {
	// xyz the particle at its last step.
	head: Vec4f;
	color: Vec4f;
	// x age, y lifetime, z size, w the seconds its points live from here on.
	life: Vec4f;
	seed: uint32;
	first: uint32;
	count: uint32;
	state: uint32;
}

// The segment that ends at one live particle of a ribbon, by the particle's place in the order.
export struct RibbonLink {
	// The next newer vertex, then the particle: xyz in the world, w the distance from the newest.
	newer: Vec4f;
	own: Vec4f;
	// x the newer vertex's slot, y the particle's place in its chain; at 0 no segment ends here.
	ids: Vec4f;
}

export struct RibbonTotal {
	total: float32;
	count: uint32;
}

export struct QuadRow {
	v: Vec4f;
}

export struct TrailInput {
	@builtin(globalInvocationId) id: Vec3u;
}

// What the trail kernels bind; a program declares only what its kernel reads, at most seven.
export struct TrailBindings {
	@binding(0) params: TrailParams;
	@binding(1) tables: SimTables;
	@binding(0) @access(read) columns: Column[];
	@binding(1) @access(read) seeds: Word[];
	@binding(2) @access(read_write) counters: Counter[];
	@binding(3) @access(read_write) rings: TrailRing[];
	@binding(4) @access(read_write) points: Column[];
	@binding(5) @access(read_write) turns: Word[];
	@binding(6) @access(read_write) instances: QuadRow[];
	@binding(7) @access(read_write) record: Counter[];
	@binding(8) @access(read) order: Word[];
	@binding(9) @access(read_write) links: RibbonLink[];
	@binding(10) @access(read_write) totals: RibbonTotal[];
}

const SLOT_COLUMNS: int32 = 0;
const SLOT_SEEDS: int32 = 1;
const SLOT_COUNTERS: int32 = 2;
const SLOT_RINGS: int32 = 3;
const SLOT_POINTS: int32 = 4;
const SLOT_TURNS: int32 = 5;
const SLOT_INSTANCES: int32 = 6;
const SLOT_RECORD: int32 = 7;
const SLOT_ORDER: int32 = 8;
const SLOT_LINKS: int32 = 9;
const SLOT_TOTALS: int32 = 10;
const SLOTS: int32 = 11;

function whole(v: float32): uint32 {
	return vec2u(vec2i(v as int32, 0)).x;
}

function columnAt(b: TrailBindings, column: int32, slot: uint32): float32 {
	return b.columns[whole(column as float32) * whole(b.params.counts.x) + slot].v;
}

// Where the floats of point `k` of `ring` start, `k` counted from the ring's first cell.
function pointCell(b: TrailBindings, ring: uint32, k: uint32): uint32 {
	const each = whole(b.params.counts.w);
	return (ring * each + k % each) * FLOATS_PER_POINT;
}

function pointAt(b: TrailBindings, cell: uint32): Vec3f {
	return vec3f(b.points[cell].v, b.points[cell + 1].v, b.points[cell + 2].v);
}

function through(p: Vec3f, x: Vec4f, y: Vec4f, z: Vec4f): Vec3f {
	return vec3f(
		p.x * x.x + p.y * x.y + p.z * x.z + x.w, p.x * y.x + p.y * y.y + p.z * y.z + y.w,
		p.x * z.x + p.y * z.y + p.z * z.z + z.w,
	);
}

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
		seconds = pointSeconds(share, lifetime, columnAt(b, START_SIZE_X, slot), b.params.seconds.z);
	}
	const own = vec3f(columnAt(b, POS_X, slot), columnAt(b, POS_Y, slot), columnAt(b, POS_Z, slot));
	const p = through(own, b.params.pointX, b.params.pointY, b.params.pointZ);
	const dropped = expiredPoints(b, ring, age, seconds);
	let first = (b.rings[ring].first + dropped) % pointsEach;
	let count = b.rings[ring].count - dropped;
	let travelled: float32 = 0.0;
	if (count > 0) {
		const newest = pointCell(b, ring, first + count - 1);
		travelled = pointTravel(b.points[newest + 4].v, length(p - pointAt(b, newest)), b.params.step.y);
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
		columnAt(b, COLOR_R, slot), columnAt(b, COLOR_G, slot), columnAt(b, COLOR_B, slot), columnAt(b, COLOR_A, slot),
	);
	b.rings[ring].life = vec4f(age, lifetime, size, pointSeconds(share, lifetime, size, b.params.seconds.z));
}

function mixed(a: Vec4f, c: Vec4f, u: float32): Vec4f {
	return vec4f(a.x + (c.x - a.x) * u, a.y + (c.y - a.y) * u, a.z + (c.z - a.z) * u, a.w + (c.w - a.w) * u);
}

function curveAt(b: TrailBindings, at: int32, t: float32): float32 {
	const head = b.tables.rows[at];
	if (!(t > head.x)) { return head.y; }
	if (!(t < head.z)) { return head.w; }
	const n = b.tables.rows[at + 1].x as int32;
	let i: int32 = 0;
	while (i + 1 < n && b.tables.rows[at + 5 + i * 3].x <= t) { i = i + 1; }
	const k = at + 2 + i * 3;
	return segmentValue(b.tables.rows[k], b.tables.rows[k + 1], b.tables.rows[k + 2], t);
}

// A MinMaxCurve of simTables.ms, its two curves read by one loop so the kernel holds curveAt once.
function widthAt(b: TrailBindings, at: int32, t: float32, r: float32): float32 {
	const head = b.tables.rows[at];
	if (head.x == 0.0) { return head.y; }
	if (head.x == 3.0) { return head.z + (head.y - head.z) * r; }
	let high: float32 = 0.0;
	let low: float32 = 0.0;
	const curves: int32 = head.x == 1.0 ? 1 : 2;
	for (let i: int32 = 0; i < curves; i++) {
		const v = curveAt(b, i == 0 ? at + 1 : head.w as int32, t);
		if (i == 0) { high = v; } else { low = v; }
	}
	if (head.x == 1.0) { return high * head.y; }
	return (low + (high - low) * r) * head.y;
}

function gradientAt(b: TrailBindings, at: int32, t: float32): Vec4f {
	const head = b.tables.rows[at];
	const colors = head.x as int32;
	let rgb = vec3f(1.0, 1.0, 1.0);
	if (colors > 0) {
		rgb = b.tables.rows[at + 1].xyz;
		if (t > b.tables.rows[at + 1].w) {
			rgb = b.tables.rows[at + colors].xyz;
			for (let i: int32 = 1; i < colors; i++) {
				const right = b.tables.rows[at + 1 + i];
				if (t <= right.w) {
					const left = b.tables.rows[at + i];
					const span: float32 = right.w - left.w;
					const u: float32 = span > 0.0 ? (t - left.w) / span : 1.0;
					if (head.z == GRADIENT_FIXED) { rgb = right.xyz; } else { rgb = keyColorMix(left.xyz, right.xyz, u, head.z, head.w); }
					break;
				}
			}
		}
	}
	const alphas = head.y as int32;
	const base = at + 1 + colors;
	let alpha: float32 = 1.0;
	if (alphas > 0) {
		alpha = b.tables.rows[base].x;
		if (t > b.tables.rows[base].y) {
			alpha = b.tables.rows[base + alphas - 1].x;
			for (let i: int32 = 1; i < alphas; i++) {
				const right = b.tables.rows[base + i];
				if (t <= right.y) {
					const left = b.tables.rows[base + i - 1];
					const span: float32 = right.y - left.y;
					const u: float32 = span > 0.0 ? (t - left.y) / span : 1.0;
					alpha = head.z == GRADIENT_FIXED ? right.x : left.x + (right.x - left.x) * u;
					break;
				}
			}
		}
	}
	return vec4f(rgb.x, rgb.y, rgb.z, alpha);
}

// A MinMaxGradient of simTables.ms, its two gradients read by one loop.
function colorAt(b: TrailBindings, at: int32, t: float32, r: float32): Vec4f {
	const head = b.tables.rows[at];
	if (head.x == 0.0) { return b.tables.rows[at + 2]; }
	if (head.x == 2.0) { return mixed(b.tables.rows[at + 1], b.tables.rows[at + 2], r); }
	const when: float32 = head.x == 4.0 ? r : t;
	const gradients: int32 = head.x == 3.0 ? 2 : 1;
	let color = vec4f(0.0, 0.0, 0.0, 0.0);
	for (let i: int32 = 0; i < gradients; i++) {
		const c = gradientAt(b, i == 0 ? head.y as int32 : head.z as int32, when);
		if (i == 0) { color = c; } else { color = mixed(c, color, r); }
	}
	return color;
}

// Vertex `k` of a chain of `n`, newest first, `s` along its `total`: trail.ms trailTint and
// finishChain for a particle of size `size` and colour `color` at `tN` of its lifetime.
function endOf(
	b: TrailBindings, place: Vec3f, size: float32, color: Vec4f, tN: float32, seed: uint32, s: float32, total: float32,
	k: float32, n: float32, travelled: float32,
): TrailEnd {
	const share = trailShare(s, total);
	const r = unitDraw(seed, DRAW_TRAIL_LOOK);
	let look = vec4f(1.0, 1.0, 1.0, 1.0);
	if (b.params.modes.w == 1.0) { look = color; }
	for (let g: int32 = 0; g < 2; g++) {
		const row: float32 = g == 0 ? b.params.looks.y : b.params.looks.z;
		look = look * colorAt(b, row as int32, g == 0 ? tN : share, g == 0 ? 0.0 : r);
	}
	return {
		place,
		width: trailWidth(widthAt(b, b.params.looks.x as int32, share, r), size, b.params.modes.z),
		color: look,
		u: trailU(b.params.modes.x, b.params.modes.y, share, s, k, n, travelled),
	};
}

// Row `r` of the instance that shows `q`.
function quadRow(q: TrailQuad, r: uint32): Vec4f {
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

// One ring as a chain: a live particle, then its points back to the oldest, the newest left out when
// the particle sits on it; a dead one's points alone. Two walks: the length, then the segments, in a
// run of instances the ring takes with one add, as Unity's outputs append (VFXParticleCommon.template:380).
export function trailWriteCs(input: TrailInput, b: TrailBindings): void {
	const ring = input.id.x;
	if (ring >= whole(b.params.counts.y) * whole(b.params.counts.z)) { return; }
	const state = b.rings[ring].state;
	const count = b.rings[ring].count;
	if (state == RING_EMPTY || count == 0) { return; }
	const first = b.rings[ring].first;
	const newest = pointCell(b, ring, first + count - 1);
	const newestPlace = through(pointAt(b, newest), b.params.pointX, b.params.pointY, b.params.pointZ);
	const live = state == RING_LIVE;
	let head = newestPlace;
	if (live) { head = through(b.rings[ring].head.xyz, b.params.headX, b.params.headY, b.params.headZ); }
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
			pointAt(b, pointCell(b, ring, first + shown + lead - 1 - v)), b.params.pointX, b.params.pointY, b.params.pointZ,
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
				pointAt(b, pointCell(b, ring, first + shown + lead - 1 - v)), b.params.pointX, b.params.pointY, b.params.pointZ,
			);
			s = s + length(p - from);
		}
		const end = endOf(b, p, life.z, color, tN, seed, s, total, v as float32, vertices as float32, travelled);
		if (v > 0) {
			const q = trailQuad(newer, end, b.params.right.xyz, b.params.up.xyz, b.params.tile);
			for (let r: uint32 = 0; r < QUAD_ROWS; r++) { b.instances[(base + v - 1) * QUAD_ROWS + r].v = quadRow(q, r); }
		}
		newer = end;
		from = p;
	}
}

// Ribbon `id` through the live particles, youngest first in `order`: each particle's link to the next
// newer of its ribbon, and the ribbon's length and vertices (trail.ms buildRibbons).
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
			columnAt(b, COLOR_R, from), columnAt(b, COLOR_G, from), columnAt(b, COLOR_B, from), columnAt(b, COLOR_A, from),
		);
		const end = endOf(
			b, at.xyz, columnAt(b, SIZE_X, from), color, columnAt(b, AGE, from) / columnAt(b, LIFETIME, from), chain + 1,
			at.w, total, place, vertices, 0.0,
		);
		if (e == 0) { first = end; } else { second = end; }
	}
	const q = trailQuad(first, second, b.params.right.xyz, b.params.up.xyz, b.params.tile);
	for (let r: uint32 = 0; r < QUAD_ROWS; r++) { b.instances[i * QUAD_ROWS + r].v = quadRow(q, r); }
}

shaderCompute(trailRecordProgram, trailRecordCs, [64, 1, 1]);
shaderCompute(trailBeginProgram, trailBeginCs, [1, 1, 1]);
shaderCompute(trailWriteProgram, trailWriteCs, [64, 1, 1]);
shaderCompute(ribbonWalkProgram, ribbonWalkCs, [1, 1, 1]);
shaderCompute(ribbonWriteProgram, ribbonWriteCs, [64, 1, 1]);

export struct GpuTrails {
	buffers: uint32[SLOTS];
	shape: TrailShape;
	capacity: int32;
	tables: SimTables;
	// The rows no step or view changes.
	params: TrailParams;
	particlesInWorld: boolean;
	pointsInWorld: boolean;
}

function trailBuffers(shape: TrailShape, capacity: int32): uint32[SLOTS] {
	let buffers: uint32[SLOTS] = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0];
	buffers[SLOT_RECORD] = doorMakeBufferOf(DOOR_BUFFER_STORAGE | DOOR_BUFFER_INDIRECT, ([6, 0, 0, 0] as uint32[4])[0..4]);
	if (shape.ribbons > 0) {
		buffers[SLOT_LINKS] = doorMakeBuffer(DOOR_BUFFER_STORAGE, [], (capacity as int64) * LINK_WORDS * 4);
		buffers[SLOT_TOTALS] = doorMakeBuffer(DOOR_BUFFER_STORAGE, [], (shape.ribbons as int64) * 8);
	} else {
		const rings: int32 = capacity * shape.ringsEach;
		let zeros: Vec<uint32> = [];
		zeros.length = rings * RING_WORDS;
		buffers[SLOT_RINGS] = doorMakeBufferOf(DOOR_BUFFER_STORAGE, zeros[0..zeros.length]);
		buffers[SLOT_TURNS] = doorMakeBufferOf(DOOR_BUFFER_STORAGE, zeros[0..capacity]);
		buffers[SLOT_POINTS] = doorMakeBuffer(
			DOOR_BUFFER_STORAGE, [], (rings as int64) * shape.pointsEach * TRAIL_POINT_FLOATS * 4,
		);
	}
	return buffers;
}

// The trails with none recorded, in buffers of the running context: a context loss took the others.
export function remade(this trails: GpuTrails): GpuTrails {
	return { ...trails, buffers: trailBuffers(trails.shape, trails.capacity) };
}

// The rings and rows of the asset's trails for a system of `capacity`; trailGap said they fit.
export function create(
	this typeof GpuTrails, a: ParticleSystemAsset, c: CompiledCurves, capacity: int32, step: float64,
): GpuTrails {
	const gap = trailGap(a, c, capacity, step);
	const made = trailTables(a, c);
	if (gap != "" || !made.ok) {
		console.log(`particles: the GPU target was given ${gap}`);
		unreachable;
	}
	const shape = trailShape(a, c, step);
	const none = vec4f(0.0, 0.0, 0.0, 0.0);
	const t = a.trails;
	const inWorld: boolean = a.main.simulationSpace == SimulationSpace.World;
	return {
		buffers: trailBuffers(shape, capacity), shape, capacity, tables: made.value.tables,
		params: {
			counts: vec4f(0.0, capacity as float32, shape.ringsEach as float32, shape.pointsEach as float32),
			step: vec4f(0.0, t.minVertexDistance, t.ratio, flag(!t.dieWithParticles)),
			seconds: vec4f(
				c.trailLifetime.evaluate(0.0, 0.0), c.trailLifetime.evaluate(0.0, 1.0), flag(t.sizeAffectsLifetime), 0.0,
			),
			modes: vec4f(
				(t.textureMode as int32) as float32, t.textureScale.x, flag(t.sizeAffectsWidth), flag(t.inheritParticleColor),
			),
			looks: made.value.looks,
			ribbon: vec4f(shape.ribbons as float32, flag(t.attachRibbonsToTransform), 0.0, 0.0),
			emitter: none, headX: none, headY: none, headZ: none, pointX: none, pointY: none, pointZ: none,
			right: none, up: none, tile: none,
		},
		particlesInWorld: inWorld,
		pointsInWorld: inWorld || t.worldSpace,
	};
}

export function destroy(this trails: GpuTrails): void {
	for (let i = 0; i < SLOTS; i++) {
		if (trails.buffers[i] != 0) { doorDestroyBuffer(trails.buffers[i]); }
	}
}

export function isRibbon(this trails: GpuTrails): boolean { return trails.shape.ribbons > 0; }

// The Program.ParticleVisual instances writeTrailsGpu may fill: the stream's capacity.
export function segmentCapacity(this trails: GpuTrails): int32 {
	return trails.shape.ribbons > 0 ? trails.capacity : trails.capacity * trails.shape.ringsEach * trails.shape.pointsEach;
}

// The indirect draw of what writeTrailsGpu wrote: vertex count, instance count, first vertex and first
// instance, from byte 0.
export function drawRecord(this trails: GpuTrails): uint32 { return trails.buffers[SLOT_RECORD]; }

// The rings and their points, for a check that reads them back.
export function ringsBuffer(this trails: GpuTrails): uint32 { return trails.buffers[SLOT_RINGS]; }
export function pointsBuffer(this trails: GpuTrails): uint32 { return trails.buffers[SLOT_POINTS]; }

function apply(program: int32, params: TrailParams, resources: Readonly<Span<uint32>>): void {
	applyComputePipeline(computePipelineFor(program) as uint32);
	applyComputeResources(resources, [], [], []);
	applyComputeUniformsOf(0, [params][0..1]);
}

// The buffers every trail kernel may read of `sim`, beside the trails' own.
function bound(trails: GpuTrails, sim: GpuSimState): uint32[SLOTS] {
	let resources = trails.buffers;
	resources[SLOT_COLUMNS] = sim.columnsBuffer();
	resources[SLOT_SEEDS] = sim.seedsBuffer();
	resources[SLOT_COUNTERS] = sim.countersBuffer();
	return resources;
}

// Records the points of the step stepGpu just ran over `dt` seconds, moved by `place` into the space
// they are kept in, in a compute pass of its own; call it after every step. Ribbons keep no points.
export function recordTrailsGpu(trails: GpuTrails, sim: GpuSimState, dt: float32, place: Mat4): void {
	if (trails.shape.ribbons > 0) { return; }
	let params = trails.params;
	params.counts.x = sim.stride as float32;
	params.step.x = dt;
	const kept = axisRows(place);
	params.pointX = kept.x;
	params.pointY = kept.y;
	params.pointZ = kept.z;
	const resources = bound(trails, sim);
	beginComputePass();
	apply(trailRecordProgram, params, resources[0..SLOTS]);
	computeDispatch((trails.capacity + TRAIL_WORKGROUP - 1) / TRAIL_WORKGROUP, 1, 1);
	endComputePass();
}

// The camera's view plane and the texture region a frame's trails are drawn with.
export struct TrailView {
	world: Mat4;
	right: Vec3;
	up: Vec3;
	tile: Vec4f;
}

function row(v: Vec3): Vec4f {
	return vec4f(v.x, v.y, v.z, 0.0);
}

// Writes the segments of every trail into `instances`, segmentCapacity() of them, and the first four
// words of their draw into `record`, or drawRecord() when it is 0, in a compute pass of its own.
// `order` holds the live slots, youngest first, and is read by ribbons only.
export function writeTrailsGpu(
	trails: GpuTrails, sim: GpuSimState, view: TrailView, instances: uint32, order: uint32 = 0,
	record: uint32 = 0,
): void {
	const placed = axisRows(view.world);
	const same = axisRows(identity());
	const head = trails.particlesInWorld ? same : placed;
	const point = trails.pointsInWorld ? same : placed;
	let params = trails.params;
	params.counts.x = sim.stride as float32;
	params.ribbon.z = COUNT_ALIVE as float32;
	params.emitter = row(view.world.position());
	params.headX = head.x;
	params.headY = head.y;
	params.headZ = head.z;
	params.pointX = point.x;
	params.pointY = point.y;
	params.pointZ = point.z;
	params.right = row(view.right);
	params.up = row(view.up);
	params.tile = view.tile;
	let resources = bound(trails, sim);
	resources[SLOT_INSTANCES] = instances;
	resources[SLOT_ORDER] = order;
	if (record != 0) { resources[SLOT_RECORD] = record; }
	beginComputePass();
	apply(trailBeginProgram, params, resources[0..SLOTS]);
	computeDispatch(1, 1, 1);
	if (trails.shape.ribbons > 0) {
		apply(ribbonWalkProgram, params, resources[0..SLOTS]);
		computeDispatch(trails.shape.ribbons, 1, 1);
		apply(ribbonWriteProgram, params, resources[0..SLOTS]);
		applyComputeUniformsOf(1, [trails.tables][0..1]);
		computeDispatchIndirect(sim.aliveArgs(), ALIVE_ARGS_OFFSET);
	} else {
		apply(trailWriteProgram, params, resources[0..SLOTS]);
		applyComputeUniformsOf(1, [trails.tables][0..1]);
		computeDispatch((trails.capacity * trails.shape.ringsEach + TRAIL_WORKGROUP - 1) / TRAIL_WORKGROUP, 1, 1);
	}
	endComputePass();
}
