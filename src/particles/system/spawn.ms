import { Vec3, vec3, Mat4, identity, transformDirection, translation } from "../../math/math3d";
import {
	SimulationSpace, RingBufferMode, InheritVelocityMode, SubEmitterProperty, MainModule,
} from "../asset";
import {
	DRAW_COLOR, DRAW_LIFETIME, DRAW_SIZE, DRAW_SIZE_Y, DRAW_SIZE_Z, DRAW_SPEED, DRAW_BURST_COUNT,
	DRAW_LIFETIME_SPEED, DRAW_INHERIT, DRAW_ROTATION, DRAW_ROTATION_Y, DRAW_ROTATION_Z,
	rotationSign,
} from "../simBlocks";
import { ParticleColor, mix, unitDraw } from "../curve";
import { CompiledCurves } from "../compiled";
import {
	ShapeSample, ShapeSlot, inSimulation, onPlaced, sampleOf, sampleShape, shapeRows,
	spreadDirection,
} from "../shape";
import { SHAPE_MESH, ShapeRows, ShapeSpot, placedSpot } from "../shapeBlock";
import {
	FIELD_STEPS, FieldSpot, PATCH_ROWS, Patch, fieldStart, fieldStep, patchDrawn, patchKept,
	patchSpot,
} from "../surfaceBlock";
import { vec3f } from "../../shader/std";
import { sdfRows, sdfTexels } from "../collision";
import { SdfRows } from "../fieldBlock";
import {
	POS_X, POS_Y, POS_Z, VEL_X, VEL_Y, VEL_Z, MOVE_X, MOVE_Y, MOVE_Z, AGE, LIFETIME, START_SIZE_X,
	START_SIZE_Y, START_SIZE_Z, SIZE_X, ROT_X, ROT_Y, ROT_Z, START_R, START_G, START_B, START_A,
	COLOR_R, PENDING, BIRTH_CARRY, RIBBON,
} from "../columns";
import { clearSlot } from "../trailRing";
import { ParticleEvent, ParticleSystem, put, get } from "./state";
import { within } from "./values";
import { emitterAt } from "./clock";

// The slot a new particle takes: the next free one, or with a ring buffer the oldest; -1 drops it.
function claimSlot(ref sys: ParticleSystem): int32 {
	if (sys.count < sys.capacity) {
		sys.count = sys.count + 1;
		return sys.count - 1;
	}
	if (sys.asset.main.ringBufferMode == RingBufferMode.Disabled) { return -1; }
	const slot: int32 = sys.ringIndex;
	sys.ringIndex = (sys.ringIndex + 1) % sys.capacity;
	return slot;
}

// A particle born `age` seconds before the end of the step, at normalized cycle time `cycleN`.
export function spawnParticle(ref sys: ParticleSystem, shape: ShapeRows, age: float32, cycleN: float32, slot: ShapeSlot): void {
	sys.spawned = sys.spawned + 1;
	const local: boolean = sys.asset.main.simulationSpace == SimulationSpace.Local;
	const origin: Mat4 = local ? identity() : emitterAt(sys, age);
	const _slot = spawnAt(sys, shape, origin, sys.emitterVelocity, mix(sys.systemSeed, sys.spawned), age, cycleN, slot);
}

export function shapeOf(sys: ParticleSystem): ShapeRows {
	return shapeRows(sys.asset.shape, (sys.patches.length as int32) / PATCH_ROWS);
}

// A spawn on the mesh or the distance field the app placed (surfaceBlock.ms).
function spotOnPlaced(
	sys: Borrow<ParticleSystem>, shape: ShapeRows, seed: uint32,
): ShapeSpot {
	if (shape.kind.x == SHAPE_MESH) {
		if (sys.patches.length == 0) { unreachable("ShapeType.Mesh spawns on the mesh placeSpawnMesh gives, and the app gave none"); }
		let at: int32 = patchDrawn(seed, shape.kind.w) * PATCH_ROWS;
		if (!patchKept(seed, sys.patches[at].w)) { at = (sys.patches[at + 1].w as int32) * PATCH_ROWS; }
		const patch: Patch = {
			corner: sys.patches[at], across: sys.patches[at + 1], along: sys.patches[at + 2],
			normal: sys.patches[at + 3], normalAcross: sys.patches[at + 4], normalAlong: sys.patches[at + 5],
		};
		return placedSpot(shape, seed, patchSpot(patch, seed, shape.kind.y));
	}
	const f: SdfRows = sdfRows(true, sys.distanceField);
	let spot: FieldSpot = { at: fieldStart(seed, f), out: vec3f(0.0, 0.0, 0.0) };
	for (let k = 0; k < FIELD_STEPS; k++) {
		spot = fieldStep(spot.at, sdfTexels(spot.at, sys.distanceField.texture, f), f, shape.kind.z);
	}
	return placedSpot(shape, seed, { position: spot.at, direction: spot.out });
}

// A particle from the shape placed by `origin`, which carries simulation space; `emitterVelocity`
// feeds Inherit Velocity. Returns its slot, or -1 when the system is full.
function spawnAt(
	ref sys: ParticleSystem, shape: ShapeRows, origin: Mat4, emitterVelocity: Vec3, seed: uint32, age: float32,
	cycleN: float32, slot: ShapeSlot,
): int32 {
	const i: int32 = claimSlot(sys);
	if (i < 0) { return -1; }
	// PENDING3D: particle-random-per-life
	sys.seeds[i] = seed;
	sys.inside[i] = 0;
	const m: Borrow<MainModule> = sys.asset.main;
	const c: Borrow<CompiledCurves> = sys.curves;
	const world: Mat4 = inSimulation(shape) ? identity() : origin;
	const timers: ShapeSlot = {
		...slot,
		arcTimer: (sys.arcPhase as float32) - c.arcSpeed.evaluate(cycleN, 0.0) * age,
		radiusTimer: (sys.radiusPhase as float32) - c.radiusSpeed.evaluate(cycleN, 0.0) * age,
	};
	const sample: ShapeSample = onPlaced(sys.asset.shape) ? sampleOf(spotOnPlaced(sys, shape, seed)) : sampleShape(shape, seed, timers);
	let lifetime: float32 = c.startLifetime.evaluate(cycleN, unitDraw(seed, DRAW_LIFETIME));
	if (sys.asset.lifetimeByEmitterSpeed.enabled) {
		const u: float32 = within(sys.asset.lifetimeByEmitterSpeed.range, sys.emitterVelocity.length());
		lifetime = lifetime * c.lifetimeByEmitterSpeed.evaluate(u, unitDraw(seed, DRAW_LIFETIME_SPEED));
	}
	const speed: float32 = c.startSpeed.evaluate(cycleN, unitDraw(seed, DRAW_SPEED));
	let pos: Vec3 = sample.position;
	const direction: Vec3 = sys.asset.spread.enabled
		? spreadDirection(sys.asset.spread, seed, sys.asset.space2D) : sample.direction;
	let vel: Vec3 = direction.scaled(speed);
	pos = pos * world;
	vel = vel.transformDirection(world);
	if (sys.asset.inheritVelocity.enabled && sys.asset.inheritVelocity.mode == InheritVelocityMode.Initial
		&& m.simulationSpace == SimulationSpace.World) {
		const k: float32 = c.inheritVelocity.evaluate(cycleN, unitDraw(seed, DRAW_INHERIT));
		vel = vel + emitterVelocity.scaled(k);
	}
	if (sys.asset.space2D) {
		pos = vec3(pos.x, pos.y, 0.0);
		vel = vec3(vel.x, vel.y, 0.0);
	}
	// Unity floors a start size at 0 (measured on x by m3d_negsize_x, assumed for y and z).
	const sx: float32 = Math.max(0.0, c.startSizeX.evaluate(cycleN, unitDraw(seed, DRAW_SIZE)));
	const sy: float32 = m.startSize3D ?
		Math.max(0.0, c.startSizeY.evaluate(cycleN, unitDraw(seed, DRAW_SIZE_Y))) : sx;
	const sz: float32 = m.startSize3D ?
		Math.max(0.0, c.startSizeZ.evaluate(cycleN, unitDraw(seed, DRAW_SIZE_Z))) : sx;
	const flip: float32 = rotationSign(seed, m.flipRotation);
	const rz: float32 = c.startRotationZ.evaluate(cycleN, unitDraw(seed, DRAW_ROTATION_Z)) * flip;
	const rx: float32 = m.startRotation3D ? c.startRotationX.evaluate(cycleN, unitDraw(seed, DRAW_ROTATION)) * flip : 0.0;
	const ry: float32 = m.startRotation3D ? c.startRotationY.evaluate(cycleN, unitDraw(seed, DRAW_ROTATION_Y)) * flip : 0.0;
	const color: ParticleColor = m.startColor.evaluate(cycleN, unitDraw(seed, DRAW_COLOR));
	put(sys, POS_X, i, pos.x);
	put(sys, POS_Y, i, pos.y);
	put(sys, POS_Z, i, pos.z);
	put(sys, VEL_X, i, vel.x);
	put(sys, VEL_Y, i, vel.y);
	put(sys, VEL_Z, i, vel.z);
	put(sys, MOVE_X, i, vel.x);
	put(sys, MOVE_Y, i, vel.y);
	put(sys, MOVE_Z, i, vel.z);
	put(sys, AGE, i, 0.0);
	put(sys, PENDING, i, age);
	put(sys, LIFETIME, i, lifetime);
	put(sys, START_SIZE_X, i, sx);
	put(sys, START_SIZE_Y, i, sy);
	put(sys, START_SIZE_Z, i, sz);
	put(sys, ROT_X, i, rx);
	put(sys, ROT_Y, i, ry);
	put(sys, ROT_Z, i, rz);
	put(sys, START_R, i, color.r);
	put(sys, START_G, i, color.g);
	put(sys, START_B, i, color.b);
	put(sys, START_A, i, color.a);
	startAppearance(sys, i);
	put(sys, BIRTH_CARRY, i, 0.0);
	put(sys, BIRTH_CARRY + 1, i, 0.0);
	const ribbons: uint32 = sys.asset.trails.ribbonCount > 1 ? sys.asset.trails.ribbonCount as uint32 : 1;
	put(sys, RIBBON, i, (sys.spawned % ribbons) as float32);
	if (sys.trails.perSlot > 0) { sys.trails.clearSlot(i); }
	return i;
}

// A newborn shows its start colour and size until its first update, so a Birth event and the
// collision radius of its first step read real values.
function startAppearance(ref sys: ParticleSystem, i: int32): void {
	for (let k = 0; k < 3; k++) { put(sys, SIZE_X + k, i, get(sys, START_SIZE_X + k, i)); }
	for (let k = 0; k < 4; k++) { put(sys, COLOR_R + k, i, get(sys, START_R + k, i)); }
}

// Spawns a sub-emitter's children for one event of its parent, with the parent's properties the
// entry inherits: colour and size multiply, rotation adds, lifetime shrinks with the parent's age.
export function spawnFromEvent(
	ref sys: ParticleSystem, event: ParticleEvent, properties: BitSet<SubEmitterProperty>, key: uint32,
): void {
	const local: boolean = sys.asset.main.simulationSpace == SimulationSpace.Local;
	let n: int32 = event.count;
	if (n < 0) {
		n = 0;
		for (let b = 0; b < (sys.asset.emission.bursts.length as int32); b++) {
			const value: float32 = sys.curves.burstCounts[b].evaluate(0.0, unitDraw(mix(key, b as uint32), DRAW_BURST_COUNT));
			n = n + (Math.round(value) as int32);
		}
	}
	const shape: ShapeRows = shapeOf(sys);
	for (let k = 0; k < n; k++) {
		// Rate children spread along the parent's path over the step, oldest first.
		const along: float32 = event.count < 0 ? 1.0 : ((k + 1) as float32) / (n as float32);
		const p: Vec3 = event.from.lerp(event.position, along);
		const age: float32 = event.count < 0 ? event.before : event.before * (1.0 - along);
		const origin: Mat4 = local ? translation(p.x, p.y, p.z) : { ...sys.world, m41: p.x, m42: p.y, m43: p.z };
		sys.spawned = sys.spawned + 1;
		const i: int32 = spawnAt(sys, shape, origin, event.velocity, mix(key, k as uint32), age, 0.0,
			{ index: k, count: n, arcTimer: 0.0, radiusTimer: 0.0 });
		if (i < 0) { return; }
		if (properties.has(SubEmitterProperty.InheritColor)) {
			put(sys, START_R, i, get(sys, START_R, i) * event.color.r);
			put(sys, START_G, i, get(sys, START_G, i) * event.color.g);
			put(sys, START_B, i, get(sys, START_B, i) * event.color.b);
			put(sys, START_A, i, get(sys, START_A, i) * event.color.a);
		}
		if (properties.has(SubEmitterProperty.InheritSize)) {
			put(sys, START_SIZE_X, i, get(sys, START_SIZE_X, i) * event.size.x);
			put(sys, START_SIZE_Y, i, get(sys, START_SIZE_Y, i) * event.size.y);
			put(sys, START_SIZE_Z, i, get(sys, START_SIZE_Z, i) * event.size.z);
		}
		startAppearance(sys, i);
		if (properties.has(SubEmitterProperty.InheritRotation)) {
			put(sys, ROT_X, i, get(sys, ROT_X, i) + event.rotation.x);
			put(sys, ROT_Y, i, get(sys, ROT_Y, i) + event.rotation.y);
			put(sys, ROT_Z, i, get(sys, ROT_Z, i) + event.rotation.z);
		}
		if (properties.has(SubEmitterProperty.InheritLifetime)) {
			put(sys, LIFETIME, i, get(sys, LIFETIME, i) * (1.0 - event.ageFraction));
		}
	}
}
