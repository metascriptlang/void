import {
	Vec3f, Vec3u, Vec4f, access, binding, builtin, vec2i, vec2u, vec3f,
} from "../../shader/std";
import { Counter } from "../stepBindings";
import { Column, Word } from "../simBlocks";
import { SimTables } from "../simTables";

const FLOATS_PER_POINT: uint32 = 5;

export const RING_EMPTY: uint32 = 0;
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

export function whole(v: float32): uint32 {
	return vec2u(vec2i(v as int32, 0)).x;
}

export function columnAt(b: TrailBindings, column: int32, slot: uint32): float32 {
	return b.columns[whole(column as float32) * whole(b.params.counts.x) + slot].v;
}

// Where the floats of point `k` of `ring` start, `k` counted from the ring's first cell.
export function pointCell(b: TrailBindings, ring: uint32, k: uint32): uint32 {
	const each = whole(b.params.counts.w);
	return (ring * each + k % each) * FLOATS_PER_POINT;
}

export function pointAt(b: TrailBindings, cell: uint32): Vec3f {
	return vec3f(b.points[cell].v, b.points[cell + 1].v, b.points[cell + 2].v);
}

export function through(p: Vec3f, x: Vec4f, y: Vec4f, z: Vec4f): Vec3f {
	return vec3f(
		p.x * x.x + p.y * x.y + p.z * x.z + x.w, p.x * y.x + p.y * y.y + p.z * y.z + y.w,
		p.x * z.x + p.y * z.y + p.z * z.z + z.w,
	);
}
