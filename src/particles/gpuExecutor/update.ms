import { StepBindings } from "../stepBindings";
import {
	ModuleValues, modulesOf, movesOf, sheetFrameOf, speedValuesOf, tintOf,
} from "../moduleValues";
import {
	SimParams, SimParticle, ageParticle, isDead, moveParticle, particleStep, rotationSign,
	simCapacity, simStride, turned,
} from "../simBlocks";
import {
	AGE, COLOR_A, COLOR_B, COLOR_G, COLOR_R, FRAME, LIFETIME, MOVE_X, MOVE_Y, MOVE_Z, NO_PARTICLE,
	PENDING, POS_X, POS_Y, POS_Z, ROT_X, ROT_Y, ROT_Z, SIZE_X, SIZE_Y, SIZE_Z, START_A, START_B,
	START_G, START_R, START_SIZE_X, START_SIZE_Y, START_SIZE_Z, VEL_X, VEL_Y, VEL_Z,
} from "../columns";
import { Vec3f, atomicAdd, saturate, sqrt, vec2i, vec2u, vec3f, vec4f } from "../../shader/std";
import { SimInput, cell } from "./cells";
import {
	COUNT_ALIVE, COUNT_DEAD, COUNT_EVENTS, EVENT_BIRTH, EVENT_BORN, EVENT_COLLISION, EVENT_DEATH,
} from "./counters";

// What a particle met in the step, for the event it records.
export struct Struck {
	met: boolean;
	at: Vec3f;
	normal: Vec3f;
	// The seconds of the step left after it.
	left: float32;
}

// Whether the update passes `slot` by: it holds no particle, or lies past the last one.
export function vacant(b: StepBindings, s: SimParams, slot: uint32): boolean {
	if (slot >= simCapacity(s)) { return true; }
	return b.columns[cell(PENDING, simStride(s), slot)].v == NO_PARTICLE;
}

// Gives back the slot of a particle that died at `age`; answers the slot.
export function vacate(b: StepBindings, s: SimParams, slot: uint32, age: float32): uint32 {
	const stride = simStride(s);
	b.columns[cell(AGE, stride, slot)].v = age;
	b.columns[cell(PENDING, stride, slot)].v = NO_PARTICLE;
	const top = atomicAdd(b.counters[COUNT_DEAD].v, 1);
	b.dead[top].v = slot;
	return slot;
}

// Records the particle's events, then keeps it with its looks at its new age and speed, or gives its
// slot back when it is `dead`; answers the slot.
export function kept(
	b: StepBindings, s: SimParams, slot: uint32, seed: uint32, aged: SimParticle, p: SimParticle, values: ModuleValues,
	struck: Struck, dead: boolean, dt: float32,
): uint32 {
	const wants = vec2u(vec2i(s.start.x as int32, 0)).x;
	const stride = simStride(s);
	const tN = saturate(aged.age / aged.lifetime);
	const noise = values.noise;
	if (wants > 0) {
		for (let i = 0; i < 3; i++) {
			let kind: float32 = aged.pending >= 0.0 ? EVENT_BORN : EVENT_BIRTH;
			let recorded: boolean = wants % 2 == 1;
			if (i == 1) {
				kind = EVENT_COLLISION;
				recorded = wants / 2 % 2 == 1 && struck.met;
			}
			if (i == 2) {
				kind = EVENT_DEATH;
				recorded = dead;
			}
			if (recorded) {
				const before = atomicAdd(b.counters[COUNT_EVENTS].v, 1);
				const n = before * 7;
				let from: Vec3f = aged.position;
				let to: Vec3f = p.position;
				let left: float32 = dt;
				let aged01: float32 = tN;
				if (i == 1) {
					from = struck.at;
					to = struck.at;
					left = struck.left;
					aged01 = saturate(p.age / p.lifetime);
				}
				if (i == 2) {
					from = p.position;
					left = 0.0;
					aged01 = 1.0;
				}
				b.events[n].v = vec4f(from.x, from.y, from.z, left);
				b.events[n + 1].v = vec4f(to.x, to.y, to.z, aged01);
				b.events[n + 2].v = vec4f(p.velocity.x, p.velocity.y, p.velocity.z, kind);
				b.events[n + 3].v = vec4f(
					b.columns[cell(COLOR_R, stride, slot)].v, b.columns[cell(COLOR_G, stride, slot)].v,
					b.columns[cell(COLOR_B, stride, slot)].v, b.columns[cell(COLOR_A, stride, slot)].v,
				);
				b.events[n + 4].v = vec4f(
					b.columns[cell(SIZE_X, stride, slot)].v, b.columns[cell(SIZE_Y, stride, slot)].v,
					b.columns[cell(SIZE_Z, stride, slot)].v, slot as float32,
				);
				b.events[n + 5].v = vec4f(
					b.columns[cell(ROT_X, stride, slot)].v, b.columns[cell(ROT_Y, stride, slot)].v,
					b.columns[cell(ROT_Z, stride, slot)].v, (seed % 65536) as float32,
				);
				b.events[n + 6].v = vec4f(struck.normal.x, struck.normal.y, struck.normal.z, (seed / 65536) as float32);
			}
		}
	}
	if (dead) { return vacate(b, s, slot, aged.age); }
	b.columns[cell(POS_X, stride, slot)].v = p.position.x;
	b.columns[cell(POS_Y, stride, slot)].v = p.position.y;
	b.columns[cell(POS_Z, stride, slot)].v = p.position.z;
	b.columns[cell(VEL_X, stride, slot)].v = p.velocity.x;
	b.columns[cell(VEL_Y, stride, slot)].v = p.velocity.y;
	b.columns[cell(VEL_Z, stride, slot)].v = p.velocity.z;
	b.columns[cell(AGE, stride, slot)].v = p.age;
	b.columns[cell(PENDING, stride, slot)].v = p.pending;
	if (s.speedLooks.z == 1.0) {
		b.columns[cell(MOVE_X, stride, slot)].v = p.move.x;
		b.columns[cell(MOVE_Y, stride, slot)].v = p.move.y;
		b.columns[cell(MOVE_Z, stride, slot)].v = p.move.z;
	}
	const speed = sqrt(p.move.x * p.move.x + p.move.y * p.move.y + p.move.z * p.move.z);
	const fast = speedValuesOf(b, s, seed, speed);
	if (s.modules.x >= 0.0 || s.modules.y >= 0.0 || s.modules.z >= 0.0) {
		const from = vec3f(b.columns[cell(ROT_X, stride, slot)].v, b.columns[cell(ROT_Y, stride, slot)].v, b.columns[cell(ROT_Z, stride, slot)].v);
		const spin = vec3f(
			values.spin.x + fast.spin.x, values.spin.y + fast.spin.y,
			noise.spin + values.spin.z + fast.spin.z,
		);
		const angles = turned(from, spin, rotationSign(seed, s.speedLooks.w), dt);
		b.columns[cell(ROT_X, stride, slot)].v = angles.x;
		b.columns[cell(ROT_Y, stride, slot)].v = angles.y;
		b.columns[cell(ROT_Z, stride, slot)].v = angles.z;
	}
	if (s.modules.w >= 0.0) {
		b.columns[cell(FRAME, stride, slot)].v = sheetFrameOf(b, s, seed, values, p.age, speed);
	}
	if (s.looks.x >= 0.0 || s.speedLooks.x >= 0.0 || s.modules.x >= 0.0) {
		b.columns[cell(SIZE_X, stride, slot)].v =
			b.columns[cell(START_SIZE_X, stride, slot)].v * values.size.x * fast.size.x * noise.size;
		b.columns[cell(SIZE_Y, stride, slot)].v =
			b.columns[cell(START_SIZE_Y, stride, slot)].v * values.size.y * fast.size.y * noise.size;
		b.columns[cell(SIZE_Z, stride, slot)].v =
			b.columns[cell(START_SIZE_Z, stride, slot)].v * values.size.z * fast.size.z * noise.size;
	}
	if (s.looks.w >= 0.0 || s.speedLooks.y >= 0.0) {
		const c = tintOf(b, s, seed, tN, speed);
		b.columns[cell(COLOR_R, stride, slot)].v = b.columns[cell(START_R, stride, slot)].v * c.x;
		b.columns[cell(COLOR_G, stride, slot)].v = b.columns[cell(START_G, stride, slot)].v * c.y;
		b.columns[cell(COLOR_B, stride, slot)].v = b.columns[cell(START_B, stride, slot)].v * c.z;
		b.columns[cell(COLOR_A, stride, slot)].v = b.columns[cell(START_A, stride, slot)].v * c.w;
	}
	const listed = atomicAdd(b.counters[COUNT_ALIVE].v, 1);
	b.alive[listed].v = slot;
	return slot;
}

export function simUpdateCs(input: SimInput, b: StepBindings): void {
	const s: SimParams = {
		gravity: b.params.gravity, turbulence: b.params.turbulence,
		driftCell: b.params.driftCell, driftFraction: b.params.driftFraction,
		noiseCell: b.params.noiseCell, noiseFraction: b.params.noiseFraction,
		counts: b.params.counts,
		words: b.params.words,
		start: b.params.start, looks: b.params.looks,
		motion: b.params.motion,
		speedLooks: b.params.speedLooks, modules: b.params.modules, origin: b.params.origin,
		emitter: b.params.emitter,
		acrossX: b.params.acrossX, acrossY: b.params.acrossY, acrossZ: b.params.acrossZ,
		backX: b.params.backX, backY: b.params.backY, backZ: b.params.backZ,
	};
	const slot = input.id.x;
	if (vacant(b, s, slot)) { return; }
	const stride = simStride(s);
	const loaded: SimParticle = {
		position: vec3f(b.columns[cell(POS_X, stride, slot)].v, b.columns[cell(POS_Y, stride, slot)].v, b.columns[cell(POS_Z, stride, slot)].v),
		velocity: vec3f(b.columns[cell(VEL_X, stride, slot)].v, b.columns[cell(VEL_Y, stride, slot)].v, b.columns[cell(VEL_Z, stride, slot)].v),
		move: vec3f(0.0, 0.0, 0.0),
		age: b.columns[cell(AGE, stride, slot)].v,
		lifetime: b.columns[cell(LIFETIME, stride, slot)].v,
		pending: b.columns[cell(PENDING, stride, slot)].v,
	};
	const aged = ageParticle(loaded, s);
	const wants = vec2u(vec2i(s.start.x as int32, 0)).x;
	const dead = isDead(aged);
	if (dead && wants < 4) {
		const _slot = vacate(b, s, slot, aged.age);
		return;
	}
	const seed = b.seeds[slot].v;
	const dt = particleStep(aged, s);
	const values = modulesOf(b, s, seed, aged, saturate(aged.age / aged.lifetime));
	let width: float32 = 0.0;
	if (s.motion.w >= 0.0) { width = b.columns[cell(SIZE_X, stride, slot)].v; }
	const p = moveParticle(aged, s, movesOf(b, s, aged, values, width, dt));
	const struck: Struck = { met: false, at: p.position, normal: vec3f(0.0, 1.0, 0.0), left: 0.0 };
	const _slot = kept(b, s, slot, seed, aged, p, values, struck, dead, dt);
}
