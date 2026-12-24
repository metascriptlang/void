import { Mat4, Vec3, vec3 } from "../../math/math3d";
import { ParticleSortMode, SimulationSpace } from "../../particles/asset";
import { AGE, POS_X, POS_Y, POS_Z, ParticleSystem } from "../../particles/system";
import { sortKeyOf } from "../sortKey";
import { ParticleWriteError } from "./instance";

const RADIX_BITS: int32 = 11;
const RADIX_BUCKETS: int32 = 2048;

// Scratch for the sort and for a stream's instances, kept across frames so writing allocates only
// when the count grows.
export struct ParticleWriter3D {
	order: Vec<int32>;
	scratch: Vec<int32>;
	bits: Vec<uint32>;
	bitsScratch: Vec<uint32>;
	buckets: Vec<int32>;
	floats: Vec<float32>;
}

export function create(this typeof ParticleWriter3D): ParticleWriter3D {
	return { order: [], scratch: [], bits: [], bitsScratch: [], buckets: [], floats: [] };
}

// `w`'s instance floats, `count` of them at least, to be put back when they are written.
export function lentFloats(ref w: ParticleWriter3D, count: int32): Vec<float32> {
	let floats: Vec<float32> = move w.floats;
	if ((floats.length as int32) < count) { floats.length = count; }
	return floats;
}

function grow(ref w: ParticleWriter3D, count: int32): void {
	while ((w.order.length as int32) < count) {
		w.order.push(0);
		w.scratch.push(0);
		w.bits.push(0);
		w.bitsScratch.push(0);
	}
	while ((w.buckets.length as int32) < RADIX_BUCKETS) { w.buckets.push(0); }
}

// One radix pass: `fromKeys`/`fromSlots` scattered stably by the digit at `shift` into
// `toKeys`/`toSlots`.
function scatter(
	fromKeys: Span<uint32>, fromSlots: Span<int32>, toKeys: Span<uint32>, toSlots: Span<int32>,
	all: Span<int32>, count: int32, shift: uint32,
): void {
	const buckets = all[0..RADIX_BUCKETS];
	for (let d = 0; d < RADIX_BUCKETS; d++) { buckets[d] = 0; }
	for (let i = 0; i < count; i++) {
		const d: uint32 = (fromKeys[i] >> shift) & 2047;
		buckets[d] = buckets[d] + 1;
	}
	let start: int32 = 0;
	for (let d = 0; d < RADIX_BUCKETS; d++) {
		const n: int32 = buckets[d];
		buckets[d] = start;
		start = start + n;
	}
	for (let i = 0; i < count; i++) {
		const key: uint32 = fromKeys[i];
		const d: uint32 = (key >> shift) & 2047;
		const at: int32 = buckets[d];
		buckets[d] = at + 1;
		toKeys[at] = key;
		toSlots[at] = fromSlots[i];
	}
}

// Sorts the slots `order[0, count)`, keyed by `bits`, ascending and stable: an LSD radix sort in
// 11-bit digits (docs/PARTICLES-RUNTIME.md §3, sorting).
function sortOrder(ref w: ParticleWriter3D, count: int32): void {
	scatter(w.bits, w.order, w.bitsScratch, w.scratch, w.buckets, count, 0);
	scatter(w.bitsScratch, w.scratch, w.bits, w.order, w.buckets, count, RADIX_BITS as uint32);
	scatter(
		w.bits, w.order, w.bitsScratch, w.scratch, w.buckets, count, (2 * RADIX_BITS) as uint32,
	);
	for (let i = 0; i < count; i++) { w.order[i] = w.scratch[i]; }
}

// Puts `w.order[0, count)` in the order `sys`'s renderer draws its particles, seen from `eye`
// looking along `forward`, and refuses an `out` too short for `count` instances of `stride`.
export function drawOrder(
	ref w: ParticleWriter3D, sys: ParticleSystem, eye: Vec3, forward: Vec3, stride: int32,
	outLength: int32,
): Result<int32, ParticleWriteError> {
	const count: int32 = sys.count;
	if (count > 2147483647 / stride || outLength < count * stride) {
		return Result.err(ParticleWriteError.ShortInstances);
	}
	grow(w, count);
	const cap: int32 = sys.stride;
	for (let i = 0; i < count; i++) { w.order[i] = i; }
	const mode: ParticleSortMode = sys.asset.renderer.sortMode;
	if (mode == ParticleSortMode.None || count == 0) { return Result.ok(count); }
	// Keys sort ascending, so whatever is drawn first gets the smallest key.
	const sign: float32 = match (mode) {
		ParticleSortMode.Distance | ParticleSortMode.Depth |
			ParticleSortMode.YoungestInFront => -1.0,
		ParticleSortMode.None | ParticleSortMode.OldestInFront |
			ParticleSortMode.DistanceReverse | ParticleSortMode.DepthReverse => 1.0,
	};
	const bits = w.bits[0..count];
	if (mode == ParticleSortMode.OldestInFront || mode == ParticleSortMode.YoungestInFront) {
		const ages = sys.data[AGE * cap..AGE * cap + count];
		for (let i = 0; i < count; i++) { bits[i] = sortKeyOf(sign * ages[i]); }
	} else {
		const local: boolean = sys.asset.main.simulationSpace == SimulationSpace.Local;
		const byDepth: boolean = mode == ParticleSortMode.Depth ||
			mode == ParticleSortMode.DepthReverse;
		const world: Mat4 = sys.world;
		const xs = sys.data[POS_X * cap..POS_X * cap + count];
		const ys = sys.data[POS_Y * cap..POS_Y * cap + count];
		const zs = sys.data[POS_Z * cap..POS_Z * cap + count];
		for (let i = 0; i < count; i++) {
			const p: Vec3 = vec3(xs[i], ys[i], zs[i]);
			const from: Vec3 = (local ? p * world : p) - eye;
			bits[i] = sortKeyOf(sign * (byDepth ? from.dot(forward) : from.length()));
		}
	}
	sortOrder(w, count);
	return Result.ok(count);
}
