import { Vec3, vec3, Mat4, identity, transformDirection, translation } from "../../math/math3d";
import {
	ParticleSystemAsset, SimulationSpace, RingBufferMode, InheritVelocityMode, SubEmitterProperty,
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
import { Vec4f, vec3f } from "../../shader/std";
import { sdfRows, sdfTexels } from "../collision";
import { SdfRows } from "../fieldBlock";
import {
	POS_X, VEL_X, MOVE_X, AGE, LIFETIME, START_SIZE_X, SIZE_X, ROT_X, START_R, START_G, START_B,
	START_A, COLOR_R, PENDING, BIRTH_CARRY, RIBBON,
} from "../columns";
import { clearSlot } from "../trailRing";
import { ParticleEvent, ParticleSystem, get, getAxes, put, putAxes } from "./state";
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
export function spawnParticle(
	ref sys: ParticleSystem, shape: ShapeRows, age: float32, cycleN: float32, slot: ShapeSlot,
): void {
	sys.spawned = sys.spawned + 1;
	const local: boolean = sys.asset.main.simulationSpace == SimulationSpace.Local;
	const origin: Mat4 = local ? identity() : emitterAt(sys, age);
	const _slot = spawnAt(
		sys, shape, origin, sys.emitterVelocity, mix(sys.systemSeed, sys.spawned), age, cycleN,
		slot,
	);
}

export function shapeOf(sys: ParticleSystem): ShapeRows {
	return shapeRows(sys.asset.shape, (sys.patches.length as int32) / PATCH_ROWS);
}

// A spawn on the mesh or the distance field the app placed (surfaceBlock.ms).
function spotOnPlaced(
	sys: Borrow<ParticleSystem>, shape: ShapeRows, seed: uint32,
): ShapeSpot {
	if (shape.kind.x == SHAPE_MESH) {
		if (sys.patches.length == 0) {
			unreachable(
				"ShapeType.Mesh spawns on the mesh placeSpawnMesh gives, and the app gave none"
			);
		}
		let at: int32 = patchDrawn(seed, shape.kind.w) * PATCH_ROWS;
		if (!patchKept(seed, sys.patches[at].w)) {
			at = (sys.patches[at + 1].w as int32) * PATCH_ROWS;
		}
		const patch: Patch = {
			corner: sys.patches[at], across: sys.patches[at + 1], along: sys.patches[at + 2],
			normal: sys.patches[at + 3], normalAcross: sys.patches[at + 4],
			normalAlong: sys.patches[at + 5],
		};
		return placedSpot(shape, seed, patchSpot(patch, seed, shape.kind.y));
	}
	const f: SdfRows = sdfRows(true, sys.distanceField);
	let spot: FieldSpot = { at: fieldStart(seed, f), out: vec3f(0.0, 0.0, 0.0) };
	for (let k = 0; k < FIELD_STEPS; k++) {
		const texels: Vec4f = sdfTexels(spot.at, sys.distanceField.texture, f);
		spot = fieldStep(spot.at, texels, f, shape.kind.z);
	}
	return placedSpot(shape, seed, { position: spot.at, direction: spot.out });
}

// A particle from the shape placed by `origin`, which carries simulation space; `emitterVelocity`
// feeds Inherit Velocity. Returns its slot, or -1 when the system is full.
function spawnAt(
	ref sys: ParticleSystem, shape: ShapeRows, origin: Mat4, emitterVelocity: Vec3, seed: uint32,
	age: float32, cycleN: float32, slot: ShapeSlot,
): int32 {
	const i: int32 = claimSlot(sys);
	if (i < 0) { return -1; }
	// PENDING3D: particle-random-per-life
	sys.seeds[i] = seed;
	sys.inside[i] = 0;
	const motion: StartMotion = startMotion(
		sys, startPlace(sys, shape, seed, age, cycleN, slot),
		inSimulation(shape) ? identity() : origin, emitterVelocity, seed, cycleN,
	);
	const color: ParticleColor = sys.asset.main.startColor.evaluate(
		cycleN, unitDraw(seed, DRAW_COLOR),
	);
	putAxes(sys, POS_X, i, motion.pos);
	putAxes(sys, VEL_X, i, motion.vel);
	putAxes(sys, MOVE_X, i, motion.vel);
	put(sys, AGE, i, 0.0);
	put(sys, PENDING, i, age);
	put(sys, LIFETIME, i, startLifetime(sys, seed, cycleN));
	putAxes(sys, START_SIZE_X, i, startSize(sys, seed, cycleN));
	putAxes(sys, ROT_X, i, startRotation(sys, seed, cycleN));
	put(sys, START_R, i, color.r);
	put(sys, START_G, i, color.g);
	put(sys, START_B, i, color.b);
	put(sys, START_A, i, color.a);
	startAppearance(sys, i);
	put(sys, BIRTH_CARRY, i, 0.0);
	put(sys, BIRTH_CARRY + 1, i, 0.0);
	const ribbons: uint32 = sys.asset.trails.ribbonCount > 1
		? sys.asset.trails.ribbonCount as uint32 : 1;
	put(sys, RIBBON, i, (sys.spawned % ribbons) as float32);
	if (sys.trails.perSlot > 0) { sys.trails.clearSlot(i); }
	return i;
}

// Where in its shape a particle born `age` seconds before the end of the step starts, and the way
// it goes.
function startPlace(
	sys: Borrow<ParticleSystem>, shape: ShapeRows, seed: uint32, age: float32, cycleN: float32,
	slot: ShapeSlot,
): ShapeSample {
	if (onPlaced(sys.asset.shape)) { return sampleOf(spotOnPlaced(sys, shape, seed)); }
	const c: Borrow<CompiledCurves> = sys.curves;
	return sampleShape(shape, seed, {
		...slot,
		arcTimer: (sys.arcPhase as float32) - c.arcSpeed.evaluate(cycleN, 0.0) * age,
		radiusTimer: (sys.radiusPhase as float32) - c.radiusSpeed.evaluate(cycleN, 0.0) * age,
	});
}

struct StartMotion {
	pos: Vec3;
	vel: Vec3;
}

function startMotion(
	sys: Borrow<ParticleSystem>, sample: ShapeSample, world: Mat4, emitterVelocity: Vec3,
	seed: uint32, cycleN: float32,
): StartMotion {
	const asset: Borrow<ParticleSystemAsset> = sys.asset;
	const speed: float32 = sys.curves.startSpeed.evaluate(cycleN, unitDraw(seed, DRAW_SPEED));
	const direction: Vec3 = asset.spread.enabled
		? spreadDirection(asset.spread, seed, asset.space2D) : sample.direction;
	const pos: Vec3 = sample.position * world;
	let vel: Vec3 = direction.scaled(speed).transformDirection(world);
	if (asset.inheritVelocity.enabled && asset.inheritVelocity.mode == InheritVelocityMode.Initial
		&& asset.main.simulationSpace == SimulationSpace.World) {
		const k: float32 = sys.curves.inheritVelocity.evaluate(
			cycleN, unitDraw(seed, DRAW_INHERIT),
		);
		vel = vel + emitterVelocity.scaled(k);
	}
	if (!asset.space2D) { return { pos, vel }; }
	return { pos: vec3(pos.x, pos.y, 0.0), vel: vec3(vel.x, vel.y, 0.0) };
}

function startLifetime(sys: Borrow<ParticleSystem>, seed: uint32, cycleN: float32): float32 {
	const c: Borrow<CompiledCurves> = sys.curves;
	const lifetime: float32 = c.startLifetime.evaluate(cycleN, unitDraw(seed, DRAW_LIFETIME));
	if (!sys.asset.lifetimeByEmitterSpeed.enabled) { return lifetime; }
	const u: float32 = within(
		sys.asset.lifetimeByEmitterSpeed.range, sys.emitterVelocity.length(),
	);
	return lifetime
		* c.lifetimeByEmitterSpeed.evaluate(u, unitDraw(seed, DRAW_LIFETIME_SPEED));
}

// Unity floors a start size at 0 (measured on x by m3d_negsize_x, assumed for y and z).
function startSize(sys: Borrow<ParticleSystem>, seed: uint32, cycleN: float32): Vec3 {
	const c: Borrow<CompiledCurves> = sys.curves;
	const x: float32 = Math.max(0.0, c.startSizeX.evaluate(cycleN, unitDraw(seed, DRAW_SIZE)));
	if (!sys.asset.main.startSize3D) { return vec3(x, x, x); }
	return vec3(
		x, Math.max(0.0, c.startSizeY.evaluate(cycleN, unitDraw(seed, DRAW_SIZE_Y))),
		Math.max(0.0, c.startSizeZ.evaluate(cycleN, unitDraw(seed, DRAW_SIZE_Z))),
	);
}

function startRotation(sys: Borrow<ParticleSystem>, seed: uint32, cycleN: float32): Vec3 {
	const c: Borrow<CompiledCurves> = sys.curves;
	const flip: float32 = rotationSign(seed, sys.asset.main.flipRotation);
	const z: float32 = c.startRotationZ.evaluate(cycleN, unitDraw(seed, DRAW_ROTATION_Z)) * flip;
	if (!sys.asset.main.startRotation3D) { return vec3(0.0, 0.0, z); }
	return vec3(
		c.startRotationX.evaluate(cycleN, unitDraw(seed, DRAW_ROTATION)) * flip,
		c.startRotationY.evaluate(cycleN, unitDraw(seed, DRAW_ROTATION_Y)) * flip, z,
	);
}

// A newborn shows its start colour and size until its first update, so a Birth event and the
// collision radius of its first step read real values.
function startAppearance(ref sys: ParticleSystem, i: int32): void {
	putAxes(sys, SIZE_X, i, getAxes(sys, START_SIZE_X, i));
	for (let k = 0; k < 4; k++) { put(sys, COLOR_R + k, i, get(sys, START_R + k, i)); }
}

// Spawns a sub-emitter's children for one event of its parent, with the parent's properties the
// entry inherits: colour and size multiply, rotation adds, lifetime shrinks with the parent's age.
export function spawnFromEvent(
	ref sys: ParticleSystem, event: ParticleEvent, properties: BitSet<SubEmitterProperty>,
	key: uint32,
): void {
	const local: boolean = sys.asset.main.simulationSpace == SimulationSpace.Local;
	const n: int32 = event.count < 0 ? burstChildren(sys, key) : event.count;
	const shape: ShapeRows = shapeOf(sys);
	for (let k = 0; k < n; k++) {
		// Rate children spread along the parent's path over the step, oldest first.
		const along: float32 = event.count < 0 ? 1.0 : ((k + 1) as float32) / (n as float32);
		const p: Vec3 = event.from.lerp(event.position, along);
		const age: float32 = event.count < 0 ? event.before : event.before * (1.0 - along);
		const origin: Mat4 = local
			? translation(p.x, p.y, p.z) : { ...sys.world, m41: p.x, m42: p.y, m43: p.z };
		sys.spawned = sys.spawned + 1;
		const i: int32 = spawnAt(
			sys, shape, origin, event.velocity, mix(key, k as uint32), age, 0.0,
			{ index: k, count: n, arcTimer: 0.0, radiusTimer: 0.0 },
		);
		if (i < 0) { return; }
		inheritFrom(sys, i, event, properties);
	}
}

// How many children the system's own bursts give an event.
function burstChildren(sys: Borrow<ParticleSystem>, key: uint32): int32 {
	let n: int32 = 0;
	for (let b = 0; b < (sys.asset.emission.bursts.length as int32); b++) {
		const value: float32 = sys.curves.burstCounts[b].evaluate(
			0.0, unitDraw(mix(key, b as uint32), DRAW_BURST_COUNT),
		);
		n = n + (Math.round(value) as int32);
	}
	return n;
}

function inheritFrom(
	ref sys: ParticleSystem, i: int32, event: Borrow<ParticleEvent>,
	properties: BitSet<SubEmitterProperty>,
): void {
	if (properties.has(SubEmitterProperty.InheritColor)) {
		put(sys, START_R, i, get(sys, START_R, i) * event.color.r);
		put(sys, START_G, i, get(sys, START_G, i) * event.color.g);
		put(sys, START_B, i, get(sys, START_B, i) * event.color.b);
		put(sys, START_A, i, get(sys, START_A, i) * event.color.a);
	}
	if (properties.has(SubEmitterProperty.InheritSize)) {
		const size: Vec3 = getAxes(sys, START_SIZE_X, i);
		putAxes(sys, START_SIZE_X, i, vec3(
			size.x * event.size.x, size.y * event.size.y, size.z * event.size.z,
		));
	}
	startAppearance(sys, i);
	if (properties.has(SubEmitterProperty.InheritRotation)) {
		putAxes(sys, ROT_X, i, getAxes(sys, ROT_X, i) + event.rotation);
	}
	if (properties.has(SubEmitterProperty.InheritLifetime)) {
		put(sys, LIFETIME, i, get(sys, LIFETIME, i) * (1.0 - event.ageFraction));
	}
}
