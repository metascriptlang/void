import { RingBufferMode, MainModule } from "../asset";
import { BATCH } from "../curve";
import { batchSize, readColumn } from "../columnBatch";
import { AGE, LIFETIME, PENDING, PARTICLE_COLUMNS } from "../columns";
import { moveSlot } from "../trailRing";
import { ParticleSystem, put, get } from "./state";
import { fract } from "./values";
import { KEPT_COLUMNS } from "./kept";
import { endTrail } from "./trails";

// A step takes the dead out by looking over this many ages at once.
const DEATH_SCAN: int32 = 16;

// Ages every particle by the step, a newborn by the part of it since its birth, and frees the slots
// of the dead, unless visitParticles must: their events are wanted, or a trigger kills in the same
// pass. Returns the live count. As in Unity, the last particle takes a dead one's slot.
export function ageParticles(ref sys: ParticleSystem, h: float32): int32 {
	const stride: int32 = sys.stride;
	let live: int32 = sys.count;
	let pending: float32[BATCH] = [0.0];
	for (let at = 0; at < live; at += BATCH) {
		const m: int32 = batchSize(live, at);
		readColumn(sys.data, stride, PENDING, at, m, pending);
		let age = sys.data[AGE * stride + at..AGE * stride + at + m];
		for (let k = 0; k < m; k++) { age[k] = age[k] + (pending[k] >= 0.0 ? pending[k] : h); }
	}
	const ring: RingBufferMode = sys.asset.main.ringBufferMode;
	if (ring != RingBufferMode.Disabled) {
		for (let i = 0; i < live; i++) {
			put(sys, AGE, i, ringAge(sys, get(sys, AGE, i), get(sys, LIFETIME, i)));
		}
	}
	if (sys.wantDeath || sys.asset.trigger.enabled) { return live; }
	let i: int32 = 0;
	while (i < live) {
		if (i % DEATH_SCAN == 0 && live - i >= DEATH_SCAN) {
			const ages = sys.data[AGE * stride + i..AGE * stride + i + DEATH_SCAN];
			const lives = sys.data[LIFETIME * stride + i..LIFETIME * stride + i + DEATH_SCAN];
			let dead: int32 = 0;
			for (let k = 0; k < DEATH_SCAN; k++) { dead = dead | (ages[k] > lives[k] ? 1 : 0); }
			if (dead == 0) { i = i + DEATH_SCAN; continue; }
		}
		const age: float32 = get(sys, AGE, i);
		if (!(age > get(sys, LIFETIME, i))) { i = i + 1; continue; }
		endTrail(sys, i, age);
		live = live - 1;
		refillSlot(sys, live, i);
	}
	return live;
}

// Where a ring buffer holds the age of a particle past its end.
function ringAge(sys: ParticleSystem, age: float32, lifetime: float32): float32 {
	const main: Borrow<MainModule> = sys.asset.main;
	if (main.ringBufferMode == RingBufferMode.PauseUntilReplaced) {
		return age >= lifetime ? lifetime * 0.99999 : age;
	}
	if (!(age >= lifetime * main.ringBufferLoopRange.max)) { return age; }
	const lo: float32 = lifetime * main.ringBufferLoopRange.min;
	const span: float32 = lifetime * main.ringBufferLoopRange.max - lo;
	return span > 0.0 ? lo + fract((age - lo) / span) * span : lo;
}

// Gives the slot `to` the particle at `from`.
export function refillSlot(ref sys: ParticleSystem, from: int32, to: int32): void {
	const stride: int32 = sys.stride;
	let column = sys.data[0..PARTICLE_COLUMNS * stride];
	let base: int32 = 0;
	for (let col = 0; col < PARTICLE_COLUMNS; col++) {
		column[base + to] = column[base + from];
		base += stride;
	}
	for (let col = 0; col < KEPT_COLUMNS && sys.kept.length > 0; col++) {
		sys.kept[col * sys.stride + to] = sys.kept[col * sys.stride + from];
	}
	sys.seeds[to] = sys.seeds[from];
	sys.inside[to] = sys.inside[from];
	if (sys.trails.perSlot > 0) { sys.trails.moveSlot(from, to); }
}
