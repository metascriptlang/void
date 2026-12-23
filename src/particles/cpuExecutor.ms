// The CPU target of the block executor: T0's packed columns (system.ms), live particles in slots
// 0..count-1, a dead one replaced by the last as Unity's CPU removal does, every particle run
// through the blocks of simBlocks.ms that the GPU target's kernels call.

import {
	DRAW_COLOR, DRAW_COLOR_LIFE, DRAW_COLOR_SPEED, DRAW_FORCE, DRAW_LIFETIME, DRAW_LIMIT, DRAW_SIZE,
	DRAW_SIZE_LIFE, DRAW_SIZE_SPEED, DRAW_SIZE_Y, DRAW_SIZE_Z, DRAW_SPEED, DRAW_TURBULENCE,
	DRAW_VELOCITY, DRAW_FRAME, DRAW_GRAVITY, DRAW_NOISE, DRAW_ROTATION, DRAW_ROTATION_LIFE,
	DRAW_ROTATION_SPEED, DRAW_ROTATION_Y, DRAW_ROTATION_Z, DRAW_START_FRAME, MoveValues, NoisePush,
	SheetRows, SimParams, SimParticle, SimStep, StartValues, ageParticle, dragBySize, initParticle,
	intoSimulation, isDead, moveParticle, noisePush, orbitVelocity, particleStep, rotationSign,
	sheetFrame, sheetTime, simParams, spawnSeed, turned, within,
} from "./simBlocks";
import { noiseField } from "./noise";
import { sheetRows } from "./simTables";
import {
	AGE, COLOR_A, COLOR_B, COLOR_G, COLOR_R, FRAME, LIFETIME, PARTICLE_COLUMNS, PENDING, POS_X,
	POS_Y, POS_Z, ROT_X, ROT_Y, ROT_Z, SIZE_X, SIZE_Y, SIZE_Z, START_A, START_B, START_G, START_R,
	START_SIZE_X, START_SIZE_Y, START_SIZE_Z, VEL_X, VEL_Y, VEL_Z, columnStride,
} from "./columns";
import { EmitterRows, SpawnInstant, runInstant } from "./spawnRun";
import { LimitVelocityOverLifetimeModule, ParticleSystemAsset, SimulationSpace } from "./asset";
import { CompiledCurves } from "./compiled";
import { CompiledMinMaxCurve, CurveMode, ParticleColor, mix, unitDraw } from "./curve";
import { Vec3f, max, saturate, sqrt, vec3f, vec4f } from "../shader/std";
import { lengthSquared } from "./shapeBlock";

export struct CpuSimState {
	columns: Vec<float32>;
	seeds: Vec<uint32>;
	count: int32;
	capacity: int32;
	stride: int32;
	spawned: uint32;
}

export function create(this typeof CpuSimState, capacity: int32): CpuSimState {
	const stride = columnStride(capacity);
	let columns: Vec<float32> = [];
	columns.length = PARTICLE_COLUMNS * stride;
	let seeds: Vec<uint32> = [];
	seeds.length = capacity;
	return { columns, seeds, count: 0, capacity, stride, spawned: 0 };
}

function cellOf(sim: CpuSimState, c: int32, i: int32): float32 {
	return sim.columns[c * sim.stride + i];
}

export function loadParticle(sim: CpuSimState, i: int32): SimParticle {
	return {
		position: vec3f(cellOf(sim, POS_X, i), cellOf(sim, POS_Y, i), cellOf(sim, POS_Z, i)),
		velocity: vec3f(cellOf(sim, VEL_X, i), cellOf(sim, VEL_Y, i), cellOf(sim, VEL_Z, i)),
		move: vec3f(0.0, 0.0, 0.0),
		age: cellOf(sim, AGE, i),
		lifetime: cellOf(sim, LIFETIME, i),
		pending: cellOf(sim, PENDING, i),
	};
}

function storeParticle(ref sim: CpuSimState, i: int32, p: SimParticle): void {
	const s = sim.stride;
	sim.columns[POS_X * s + i] = p.position.x;
	sim.columns[POS_Y * s + i] = p.position.y;
	sim.columns[POS_Z * s + i] = p.position.z;
	sim.columns[VEL_X * s + i] = p.velocity.x;
	sim.columns[VEL_Y * s + i] = p.velocity.y;
	sim.columns[VEL_Z * s + i] = p.velocity.z;
	sim.columns[AGE * s + i] = p.age;
	sim.columns[LIFETIME * s + i] = p.lifetime;
	sim.columns[PENDING * s + i] = p.pending;
}

// T0's spawnAt draws of the start values.
function startValues(
	a: ParticleSystemAsset, c: CompiledCurves, seed: uint32, cycleN: float32,
): StartValues {
	const x = max(0.0, c.startSizeX.evaluate(cycleN, unitDraw(seed, DRAW_SIZE)));
	const separate = a.main.startSize3D;
	const color = a.main.startColor.evaluate(cycleN, unitDraw(seed, DRAW_COLOR));
	const sign = rotationSign(seed, a.main.flipRotation);
	const all = a.main.startRotation3D;
	return {
		lifetime: c.startLifetime.evaluate(cycleN, unitDraw(seed, DRAW_LIFETIME)),
		speed: c.startSpeed.evaluate(cycleN, unitDraw(seed, DRAW_SPEED)),
		size: vec3f(
			x, separate ? max(0.0, c.startSizeY.evaluate(cycleN, unitDraw(seed, DRAW_SIZE_Y))) : x,
			separate ? max(0.0, c.startSizeZ.evaluate(cycleN, unitDraw(seed, DRAW_SIZE_Z))) : x,
		),
		rotation: vec3f(
			all ? c.startRotationX.evaluate(cycleN, unitDraw(seed, DRAW_ROTATION)) * sign : 0.0,
			all ? c.startRotationY.evaluate(cycleN, unitDraw(seed, DRAW_ROTATION_Y)) * sign : 0.0,
			c.startRotationZ.evaluate(cycleN, unitDraw(seed, DRAW_ROTATION_Z)) * sign,
		),
		color: vec4f(color.r, color.g, color.b, color.a),
		arcSpeed: c.arcSpeed.evaluate(cycleN, 0.0),
		radiusSpeed: c.radiusSpeed.evaluate(cycleN, 0.0),
		inherit: 0.0,
	};
}

function storeStart(ref sim: CpuSimState, i: int32, start: StartValues): void {
	const st = sim.stride;
	sim.columns[START_SIZE_X * st + i] = start.size.x;
	sim.columns[START_SIZE_Y * st + i] = start.size.y;
	sim.columns[START_SIZE_Z * st + i] = start.size.z;
	sim.columns[ROT_X * st + i] = start.rotation.x;
	sim.columns[ROT_Y * st + i] = start.rotation.y;
	sim.columns[ROT_Z * st + i] = start.rotation.z;
	sim.columns[START_R * st + i] = start.color.x;
	sim.columns[START_G * st + i] = start.color.y;
	sim.columns[START_B * st + i] = start.color.z;
	sim.columns[START_A * st + i] = start.color.w;
}

function axes(
	x: CompiledMinMaxCurve, y: CompiledMinMaxCurve, z: CompiledMinMaxCurve, separate: boolean,
	t: float32, r: float32,
): Vec3f {
	const along = x.evaluate(t, r);
	return separate ? vec3f(along, y.evaluate(t, r), z.evaluate(t, r)) : vec3f(along, along, along);
}

// The Noise module's push, as the GPU target's noiseValues reads it from its tables.
function noiseValues(
	s: SimParams, p: SimParticle, seed: uint32, a: ParticleSystemAsset, c: CompiledCurves,
): NoisePush {
	const n = a.noise;
	if (!n.enabled) { return { velocity: vec3f(0.0, 0.0, 0.0), spin: 0.0, size: 1.0 }; }
	const tN = saturate(p.age / p.lifetime);
	const r = unitDraw(seed, DRAW_NOISE);
	let field = noiseField(
		p.position, vec4f(n.frequency, n.octaveCount as float32, n.octaveMultiplier, n.octaveScale),
		(n.quality as int32) as float32, { cell: s.noiseCell, fraction: s.noiseFraction },
	);
	if (n.remapEnabled) {
		field = vec3f(
			c.noiseRemapX.evaluate((field.x + 1.0) * 0.5, r),
			c.noiseRemapY.evaluate((field.y + 1.0) * 0.5, r),
			c.noiseRemapZ.evaluate((field.z + 1.0) * 0.5, r),
		);
	}
	return noisePush(
		field, axes(c.noiseStrengthX, c.noiseStrengthY, c.noiseStrengthZ, n.separateAxes, tN, r),
		c.noisePosition.evaluate(tN, r) * (n.damping ? 1.0 / n.frequency : 1.0),
		c.noiseRotation.evaluate(tN, r), c.noiseSize.evaluate(tN, r),
	);
}

// 1 when a module's vector in `space` crosses into the simulation's.
function crosses(space: SimulationSpace, simulated: SimulationSpace): float32 {
	return space == simulated ? 0.0 : 1.0;
}

// The modules the step's motion names, as the GPU target's moveValues reads them from its tables.
function moveValues(
	s: SimParams, p: SimParticle, seed: uint32, width: float32, noise: Vec3f,
	a: ParticleSystemAsset, c: CompiledCurves,
): MoveValues {
	const tN = saturate(p.age / p.lifetime);
	const simulated: SimulationSpace = a.main.simulationSpace;
	const falls = a.main.gravityModifier.mode != CurveMode.Constant;
	let m: MoveValues = {
		gravity: falls
			? c.gravityModifier.evaluate(s.turbulence.w, unitDraw(seed, DRAW_GRAVITY)) : 1.0,
		influence: s.motion.x >= 0.0
			? saturate(c.turbulenceInfluence.evaluate(tN, unitDraw(seed, DRAW_TURBULENCE)))
			: saturate(s.turbulence.z),
		force: vec3f(0.0, 0.0, 0.0), animated: vec3f(0.0, 0.0, 0.0), speedScale: 1.0,
		drag: 0.0, dragBySpeed: 0.0, cap: vec4f(0.0, 0.0, 0.0, -1.0), dampen: 0.0,
	};
	if (s.motion.y >= 0.0) {
		const drawn = a.forceOverLifetime.randomized ? mix(seed, s.origin.w as uint32) : seed;
		const force = axes(c.forceX, c.forceY, c.forceZ, true, tN, unitDraw(drawn, DRAW_FORCE));
		m.force = intoSimulation(s, force, crosses(a.forceOverLifetime.space, simulated));
	}
	if (s.motion.z >= 0.0) {
		const r = unitDraw(seed, DRAW_VELOCITY);
		const from = p.position - (s.origin.xyz
			+ axes(c.orbitalOffsetX, c.orbitalOffsetY, c.orbitalOffsetZ, true, tN, r));
		const linear = axes(c.velocityX, c.velocityY, c.velocityZ, true, tN, r);
		const flow = intoSimulation(s, linear, crosses(a.velocityOverLifetime.space, simulated));
		m.animated = flow + orbitVelocity(
			from, axes(c.orbitalX, c.orbitalY, c.orbitalZ, true, tN, r), c.radial.evaluate(tN, r),
			particleStep(p, s),
		);
		m.speedScale = c.speedModifier.evaluate(tN, r);
	}
	m.animated = m.animated + noise;
	if (s.motion.w >= 0.0) {
		const limit: Borrow<LimitVelocityOverLifetimeModule> = a.limitVelocityOverLifetime;
		const r = unitDraw(seed, DRAW_LIMIT);
		const drag = c.drag.evaluate(tN, r);
		m.drag = limit.multiplyDragByParticleSize ? dragBySize(drag, width) : drag;
		m.dragBySpeed = limit.multiplyDragByParticleVelocity ? 1.0 : 0.0;
		m.cap = limit.separateAxes
			? vec4f(
				axes(c.limitX, c.limitY, c.limitZ, true, tN, r),
				1.0 + crosses(limit.space, simulated),
			)
			: vec4f(c.limit.evaluate(tN, r), 0.0, 0.0, 0.0);
		m.dampen = limit.dampen;
	}
	return m;
}

// The angles of slot i after `dt`, as T0's integrateRotation.
function turn(
	ref sim: CpuSimState, i: int32, p: SimParticle, dt: float32, noiseSpin: float32,
	a: ParticleSystemAsset, c: CompiledCurves,
): void {
	const st = sim.stride;
	const seed = sim.seeds[i];
	const tN = saturate(p.age / p.lifetime);
	let spin = vec3f(0.0, 0.0, noiseSpin);
	if (a.rotationOverLifetime.enabled) {
		const r = unitDraw(seed, DRAW_ROTATION_LIFE);
		if (a.rotationOverLifetime.separateAxes) {
			spin.x = c.rotationX.evaluate(tN, r);
			spin.y = c.rotationY.evaluate(tN, r);
		}
		spin.z = spin.z + c.rotationZ.evaluate(tN, r);
	}
	if (a.rotationBySpeed.enabled) {
		const range = a.rotationBySpeed.range;
		const r = unitDraw(seed, DRAW_ROTATION_SPEED);
		const u = within(range.min, range.max, sqrt(lengthSquared(p.move)));
		if (a.rotationBySpeed.separateAxes) {
			spin.x = spin.x + c.rotationBySpeedX.evaluate(u, r);
			spin.y = spin.y + c.rotationBySpeedY.evaluate(u, r);
		}
		spin.z = spin.z + c.rotationBySpeedZ.evaluate(u, r);
	}
	const angles = turned(
		vec3f(
			sim.columns[ROT_X * st + i], sim.columns[ROT_Y * st + i], sim.columns[ROT_Z * st + i],
		),
		spin,
		rotationSign(seed, a.main.flipRotation), dt,
	);
	sim.columns[ROT_X * st + i] = angles.x;
	sim.columns[ROT_Y * st + i] = angles.y;
	sim.columns[ROT_Z * st + i] = angles.z;
}

// The size, colour and sheet frame of slot i at its age and speed, as T0's writeAppearance
// evaluates the modules of `a` from its compiled curves `c`.
function writeLooks(
	ref sim: CpuSimState, i: int32, p: SimParticle, noiseSize: float32, a: ParticleSystemAsset,
	c: CompiledCurves,
): void {
	const st = sim.stride;
	const seed = sim.seeds[i];
	const tN = saturate(p.age / p.lifetime);
	const speed = sqrt(lengthSquared(p.move));
	let sx = sim.columns[START_SIZE_X * st + i] * noiseSize;
	let sy = sim.columns[START_SIZE_Y * st + i] * noiseSize;
	let sz = sim.columns[START_SIZE_Z * st + i] * noiseSize;
	if (a.sizeOverLifetime.enabled) {
		const r = unitDraw(seed, DRAW_SIZE_LIFE);
		const x = c.sizeX.evaluate(tN, r);
		const separate = a.sizeOverLifetime.separateAxes;
		sx = sx * x;
		sy = sy * (separate ? c.sizeY.evaluate(tN, r) : x);
		sz = sz * (separate ? c.sizeZ.evaluate(tN, r) : x);
	}
	if (a.sizeBySpeed.enabled) {
		const k = axes(
			c.sizeBySpeedX, c.sizeBySpeedY, c.sizeBySpeedZ, a.sizeBySpeed.separateAxes,
			within(a.sizeBySpeed.range.min, a.sizeBySpeed.range.max, speed),
			unitDraw(seed, DRAW_SIZE_SPEED),
		);
		sx = sx * k.x;
		sy = sy * k.y;
		sz = sz * k.z;
	}
	sim.columns[SIZE_X * st + i] = sx;
	sim.columns[SIZE_Y * st + i] = sy;
	sim.columns[SIZE_Z * st + i] = sz;
	let color: ParticleColor = {
		r: sim.columns[START_R * st + i], g: sim.columns[START_G * st + i],
		b: sim.columns[START_B * st + i], a: sim.columns[START_A * st + i],
	};
	if (a.colorOverLifetime.enabled) {
		color = color.times(
			a.colorOverLifetime.color.evaluate(tN, unitDraw(seed, DRAW_COLOR_LIFE)),
		);
	}
	if (a.colorBySpeed.enabled) {
		const u = within(a.colorBySpeed.range.min, a.colorBySpeed.range.max, speed);
		color = color.times(a.colorBySpeed.color.evaluate(u, unitDraw(seed, DRAW_COLOR_SPEED)));
	}
	sim.columns[COLOR_R * st + i] = color.r;
	sim.columns[COLOR_G * st + i] = color.g;
	sim.columns[COLOR_B * st + i] = color.b;
	sim.columns[COLOR_A * st + i] = color.a;
	if (a.textureSheetAnimation.enabled) {
		const sheet: SheetRows = sheetRows(a.textureSheetAnimation);
		sim.columns[FRAME * st + i] = sheetFrame(
			sheet, seed,
			c.frameOverTime.evaluate(sheetTime(tN, sheet.mode.y), unitDraw(seed, DRAW_FRAME)),
			c.startFrame.evaluate(0.0, unitDraw(seed, DRAW_START_FRAME)), p.age, speed,
		);
	}
}

function moveLooks(ref sim: CpuSimState, to: int32, from: int32): void {
	for (const col of [
		SIZE_X, SIZE_Y, SIZE_Z, COLOR_R, COLOR_G, COLOR_B, COLOR_A,
		START_SIZE_X, START_SIZE_Y, START_SIZE_Z, START_R, START_G, START_B, START_A, ROT_X, ROT_Y,
		ROT_Z, FRAME,
	]) {
		sim.columns[col * sim.stride + to] = sim.columns[col * sim.stride + from];
	}
}

// One step: the spawns that fit, then every live particle aged, killed or moved, its modules over
// the curves T0 compiled into `c`.
export function stepCpu(
	ref sim: CpuSimState, step: SimStep, a: ParticleSystemAsset, c: CompiledCurves,
): void {
	const s: SimParams = simParams(
		step, sim.stride as uint32, sim.capacity as uint32, sim.spawned, 0,
	);
	let spawned: uint32 = 0;
	for (const run of step.spawns.runs) {
		for (let k = 0; k < (run.cycle.x as int32); k++) {
			if (sim.count < sim.capacity) {
				const seed = spawnSeed(s, spawned);
				sim.seeds[sim.count] = seed;
				const born: SpawnInstant = runInstant(run, k as float32);
				const start: StartValues = startValues(a, c, seed, born.cycleN);
				const timers = step.spawns.emitter.timers;
				const emitter: EmitterRows = {
					...step.spawns.emitter,
					timers: vec4f(timers.x, start.arcSpeed, timers.z, start.radiusSpeed),
				};
				storeParticle(sim, sim.count, initParticle(
					emitter, step.spawns.shape, run, born, start, seed, k as float32,
				));
				storeStart(sim, sim.count, start);
				sim.count = sim.count + 1;
			}
			spawned = spawned + 1;
		}
	}
	sim.spawned = sim.spawned + spawned;
	let i: int32 = 0;
	while (i < sim.count) {
		const aged = ageParticle(loadParticle(sim, i), s);
		if (isDead(aged)) {
			sim.count = sim.count - 1;
			storeParticle(sim, i, loadParticle(sim, sim.count));
			moveLooks(sim, i, sim.count);
			sim.seeds[i] = sim.seeds[sim.count];
			continue;
		}
		const noise = noiseValues(s, aged, sim.seeds[i], a, c);
		const moved = moveParticle(
			aged, s,
			moveValues(
				s, aged, sim.seeds[i], sim.columns[SIZE_X * sim.stride + i], noise.velocity, a, c,
			),
		);
		storeParticle(sim, i, moved);
		turn(sim, i, moved, particleStep(aged, s), noise.spin, a, c);
		writeLooks(sim, i, moved, noise.size, a, c);
		i = i + 1;
	}
}
