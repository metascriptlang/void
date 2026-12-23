import { CurveMode } from "../curve";
import { CompiledCurves } from "../compiled";
import {
	InheritVelocityMode, LimitVelocityOverLifetimeModule, NoiseModule,
	ParticleSystemAsset, Range, SimulationSpace,
} from "../asset";
import {
	DRAW_FORCE, DRAW_FRAME, DRAW_GRAVITY, DRAW_INHERIT, DRAW_LIFETIME, DRAW_LIFETIME_SPEED,
	DRAW_LIMIT, DRAW_NOISE, DRAW_ROTATION, DRAW_ROTATION_LIFE, DRAW_ROTATION_SPEED, DRAW_ROTATION_Y,
	DRAW_ROTATION_Z, DRAW_SIZE, DRAW_SIZE_LIFE, DRAW_SIZE_SPEED, DRAW_SIZE_Y, DRAW_SIZE_Z,
	DRAW_SPEED, DRAW_START_FRAME, DRAW_TURBULENCE, DRAW_VELOCITY,
} from "../simBlocks";
import { DRAW_COLLISION } from "../collisionBlock";
import {
	DRAW_LINEAR_ACCELERATION, DRAW_RADIAL_ACCELERATION, DRAW_TANGENTIAL_ACCELERATION,
} from "../fieldBlock";
import { Vec4f, vec4f } from "../../shader/std";
import { drawsVelocity, sheetRows, flag, crosses } from "./settings";
import {
	SIM_TABLE_ROWS, SimTables, AT_AGE, AT_FIELD, AT_SPEED, TableWriter, tableWriter, give, giveAxes,
	sealed, reserve, setRow, putMinMaxGradient,
} from "./writer";
import {
	V_INFLUENCE, V_FORCE, V_VELOCITY, V_ORBITAL, V_OFFSET, V_RADIAL, V_SPEED_SCALE, V_LIMIT, V_DRAG,
	V_NOISE_STRENGTH, V_NOISE_POSITION, V_NOISE_SPIN, V_NOISE_SIZE, V_SPIN, V_FRAME, V_START_FRAME,
	V_SIZE, V_REMAP, V_SPEED_SPIN, V_SPEED_SIZE, V_GRAVITY, V_INHERIT, V_EXTERNAL, V_ACCELERATION,
	V_BOUNCE, V_DAMPEN, V_LOSS, SIM_VALUES, V_LIFETIME, V_START_SPEED, V_START_SIZE,
	V_START_ROTATION, V_ARC_SPEED, V_RADIUS_SPEED, V_START_INHERIT, V_LIFETIME_BY_SPEED,
	START_VALUES,
} from "./values";

// The tables of a system's curves. `start`: z startColor's gradient, x and y unused, w 1 when a
// start rotation is drawn or -1. The rest is in `tables`, -1 when off: `looks` x sizeOverLifetime,
// w colorOverLifetime's gradient; `motion` x turbulence, y forceOverLifetime, z
// velocityOverLifetime and w limitVelocityOverLifetime; `speedLooks` x sizeBySpeed, y colorBySpeed,
// z 1 when the draw reads the MOVE columns or 0, w main.flipRotation; `modules` x noise, y
// rotationOverLifetime, z rotationBySpeed, w textureSheetAnimation. Where a module has settings
// beside its curves, its number is the row they start at:
//   force     (crosses, 0, 0, 0), crosses 1 when the module's space is not the simulation's
//   velocity  (crosses, 0, 0, 0)
//   limit     (1 per axis, 2 per axis of the other space or 0, drag by speed, by size, dampen)
//   sizeBySpeed, rotationBySpeed   (range min, range max, 0, 0)
//   colorBySpeed  (gradient, range min, range max, 0)
//   noise     noiseField's octaves, (damping, quality, 1 when remapped or 0, 0)
//   sheet     SheetRows' three rows
export struct SimCurves {
	startTables: SimTables;
	start: Vec4f;
	tables: SimTables;
	looks: Vec4f;
	motion: Vec4f;
	speedLooks: Vec4f;
	modules: Vec4f;
}

export const EACH_STEP: float32 = 3.0;

// The curves of `a`, which T0 compiled into `c`; an error names what overflows a table.
export function simCurves(
	a: Borrow<ParticleSystemAsset>, c: Borrow<CompiledCurves>,
): Result<SimCurves, string> {
	let s: TableWriter = tableWriter(START_VALUES);
	const start: Vec4f = giveStart(s, a, c);
	let w: TableWriter = tableWriter(SIM_VALUES);
	giveForces(w, a, c);
	const looks: Vec4f = giveLooks(w, a, c);
	const motion: Vec4f = giveMotion(w, a, c);
	const speedLooks: Vec4f = giveSpeedLooks(w, a, c);
	const modules: Vec4f = giveModules(w, a, c);
	const startTables = sealed(s);
	const tables = sealed(w);
	const used = s.used > w.used ? s.used : w.used;
	if (used > SIM_TABLE_ROWS) {
		return Result.err(
			`the curves the GPU runs need ${used} table rows, `
				+ `past the GPU table's ${SIM_TABLE_ROWS}`,
		);
	}
	return Result.ok({ startTables, start, tables, looks, motion, speedLooks, modules });
}

// Puts a module's settings in a row of their own; answers the row.
function putSettings(ref w: TableWriter, row: Vec4f): float32 {
	const at = reserve(w, 1);
	setRow(w, at, row);
	return at as float32;
}

// The start values; answers SimCurves.start.
function giveStart(
	ref s: TableWriter, a: Borrow<ParticleSystemAsset>, c: Borrow<CompiledCurves>,
): Vec4f {
	give(s, AT_AGE, V_LIFETIME, c.startLifetime, 0, DRAW_LIFETIME);
	give(s, AT_AGE, V_START_SPEED, c.startSpeed, 0, DRAW_SPEED);
	give(s, AT_AGE, V_START_SIZE, c.startSizeX, 0, DRAW_SIZE, !a.main.startSize3D);
	if (a.main.startSize3D) {
		give(s, AT_AGE, V_START_SIZE + 1, c.startSizeY, 0, DRAW_SIZE_Y);
		give(s, AT_AGE, V_START_SIZE + 2, c.startSizeZ, 0, DRAW_SIZE_Z);
	}
	const turns = a.main.startRotation3D || a.main.startRotationZ.mode != CurveMode.Constant
		|| a.main.startRotationZ.scalar != 0.0;
	if (a.main.startRotation3D) {
		give(s, AT_AGE, V_START_ROTATION, c.startRotationX, 0, DRAW_ROTATION);
		give(s, AT_AGE, V_START_ROTATION + 1, c.startRotationY, 0, DRAW_ROTATION_Y);
	}
	if (turns) { give(s, AT_AGE, V_START_ROTATION + 2, c.startRotationZ, 0, DRAW_ROTATION_Z); }
	give(s, AT_AGE, V_ARC_SPEED, c.arcSpeed, 0, 0);
	give(s, AT_AGE, V_RADIUS_SPEED, c.radiusSpeed, 0, 0);
	if (inherits(a, InheritVelocityMode.Initial)) {
		give(s, AT_AGE, V_START_INHERIT, c.inheritVelocity, 0, DRAW_INHERIT);
	}
	s.constants[V_LIFETIME_BY_SPEED] = 1.0;
	if (a.lifetimeByEmitterSpeed.enabled) {
		give(s, AT_AGE, V_LIFETIME_BY_SPEED, c.lifetimeByEmitterSpeed, 1, DRAW_LIFETIME_SPEED);
	}
	return vec4f(
		0.0, 0.0, putMinMaxGradient(s, a.main.startColor) as float32,
		(turns ? 1.0 : -1.0) as float32,
	);
}

function inherits(a: Borrow<ParticleSystemAsset>, mode: InheritVelocityMode): boolean {
	return a.inheritVelocity.enabled && a.main.simulationSpace == SimulationSpace.World
		&& a.inheritVelocity.mode == mode;
}

// What the update reads of every system, and the modules that have no settings beside their curves.
function giveForces(
	ref w: TableWriter, a: Borrow<ParticleSystemAsset>, c: Borrow<CompiledCurves>,
): void {
	w.constants[V_SPEED_SCALE] = 1.0;
	w.constants[V_GRAVITY] = 1.0;
	if (a.main.gravityModifier.mode != CurveMode.Constant) {
		give(w, AT_AGE, V_GRAVITY, c.gravityModifier, 2, DRAW_GRAVITY);
	}
	for (let k = 0; k < 3; k++) {
		w.constants[V_SIZE + k] = 1.0;
		w.constants[V_SPEED_SIZE + k] = 1.0;
	}
	if (inherits(a, InheritVelocityMode.Current)) {
		give(w, AT_AGE, V_INHERIT, c.inheritVelocity, 0, DRAW_INHERIT);
	}
	if (a.externalForces.enabled) {
		give(w, AT_AGE, V_EXTERNAL, c.externalMultiplier, 0, DRAW_GRAVITY);
	}
	if (a.accelerations.enabled) {
		give(w, AT_AGE, V_ACCELERATION, c.linearAcceleration, 0, DRAW_LINEAR_ACCELERATION);
		give(w, AT_AGE, V_ACCELERATION + 1, c.radialAcceleration, 0, DRAW_RADIAL_ACCELERATION);
		give(
			w, AT_AGE, V_ACCELERATION + 2, c.tangentialAcceleration, 0,
			DRAW_TANGENTIAL_ACCELERATION,
		);
	}
	if (a.collision.enabled) {
		give(w, AT_AGE, V_BOUNCE, c.collisionBounce, 0, DRAW_COLLISION);
		give(w, AT_AGE, V_DAMPEN, c.collisionDampen, 0, DRAW_COLLISION);
		give(w, AT_AGE, V_LOSS, c.collisionLifetimeLoss, 0, DRAW_COLLISION);
	}
}

// Answers SimCurves.looks.
function giveLooks(
	ref w: TableWriter, a: Borrow<ParticleSystemAsset>, c: Borrow<CompiledCurves>,
): Vec4f {
	let looks = vec4f(-1.0, -1.0, -1.0, -1.0);
	if (a.sizeOverLifetime.enabled) {
		looks.x = 1.0;
		giveAxes(
			w, AT_AGE, V_SIZE, c.sizeX, c.sizeY, c.sizeZ, a.sizeOverLifetime.separateAxes, 0,
			DRAW_SIZE_LIFE,
		);
	}
	if (a.colorOverLifetime.enabled) {
		looks.w = putMinMaxGradient(w, a.colorOverLifetime.color) as float32;
	}
	return looks;
}

// Answers SimCurves.motion.
function giveMotion(
	ref w: TableWriter, a: Borrow<ParticleSystemAsset>, c: Borrow<CompiledCurves>,
): Vec4f {
	let motion = vec4f(-1.0, -1.0, -1.0, -1.0);
	if (a.turbulence.enabled) {
		motion.x = 1.0;
		give(w, AT_AGE, V_INFLUENCE, c.turbulenceInfluence, 0, DRAW_TURBULENCE);
	}
	if (a.forceOverLifetime.enabled) {
		motion.y = putSettings(
			w, vec4f(crosses(a, a.forceOverLifetime.space), 0.0, 0.0, 0.0),
		);
		const when: int32 = a.forceOverLifetime.randomized ? EACH_STEP as int32 : 0;
		giveAxes(w, AT_AGE, V_FORCE, c.forceX, c.forceY, c.forceZ, true, when, DRAW_FORCE);
	}
	if (a.velocityOverLifetime.enabled) { motion.z = giveVelocity(w, a, c); }
	if (a.limitVelocityOverLifetime.enabled) { motion.w = giveLimit(w, a, c); }
	return motion;
}

function giveVelocity(
	ref w: TableWriter, a: Borrow<ParticleSystemAsset>, c: Borrow<CompiledCurves>,
): float32 {
	const at = putSettings(w, vec4f(crosses(a, a.velocityOverLifetime.space), 0.0, 0.0, 0.0));
	giveAxes(
		w, AT_AGE, V_VELOCITY, c.velocityX, c.velocityY, c.velocityZ, true, 0, DRAW_VELOCITY,
	);
	giveAxes(w, AT_AGE, V_ORBITAL, c.orbitalX, c.orbitalY, c.orbitalZ, true, 0, DRAW_VELOCITY);
	giveAxes(
		w, AT_AGE, V_OFFSET, c.orbitalOffsetX, c.orbitalOffsetY, c.orbitalOffsetZ, true, 0,
		DRAW_VELOCITY,
	);
	give(w, AT_AGE, V_RADIAL, c.radial, 0, DRAW_VELOCITY);
	give(w, AT_AGE, V_SPEED_SCALE, c.speedModifier, 0, DRAW_VELOCITY);
	return at;
}

function limitSettings(
	a: Borrow<ParticleSystemAsset>, limit: Borrow<LimitVelocityOverLifetimeModule>,
): Vec4f {
	return vec4f(
		limit.separateAxes ? 1.0 + crosses(a, limit.space) : 0.0,
		flag(limit.multiplyDragByParticleVelocity), flag(limit.multiplyDragByParticleSize),
		limit.dampen,
	);
}

function giveLimit(
	ref w: TableWriter, a: Borrow<ParticleSystemAsset>, c: Borrow<CompiledCurves>,
): float32 {
	const separate: boolean = a.limitVelocityOverLifetime.separateAxes;
	const at = putSettings(w, limitSettings(a, a.limitVelocityOverLifetime));
	if (separate) {
		giveAxes(w, AT_AGE, V_LIMIT, c.limitX, c.limitY, c.limitZ, true, 0, DRAW_LIMIT);
	} else {
		give(w, AT_AGE, V_LIMIT, c.limit, 0, DRAW_LIMIT);
	}
	give(w, AT_AGE, V_DRAG, c.drag, 0, DRAW_LIMIT);
	return at;
}

// Answers SimCurves.speedLooks.
function giveSpeedLooks(
	ref w: TableWriter, a: Borrow<ParticleSystemAsset>, c: Borrow<CompiledCurves>,
): Vec4f {
	let speedLooks = vec4f(-1.0, -1.0, flag(drawsVelocity(a.renderer)), a.main.flipRotation);
	if (a.sizeBySpeed.enabled) {
		const range: Range = a.sizeBySpeed.range;
		speedLooks.x = putSettings(w, vec4f(range.min, range.max, 0.0, 0.0));
		giveAxes(
			w, AT_SPEED, V_SPEED_SIZE, c.sizeBySpeedX, c.sizeBySpeedY, c.sizeBySpeedZ,
			a.sizeBySpeed.separateAxes, 1, DRAW_SIZE_SPEED,
		);
	}
	if (a.colorBySpeed.enabled) {
		const range: Range = a.colorBySpeed.range;
		const at = reserve(w, 1);
		speedLooks.y = at as float32;
		const gradient = putMinMaxGradient(w, a.colorBySpeed.color) as float32;
		setRow(w, at, vec4f(gradient, range.min, range.max, 0.0));
	}
	return speedLooks;
}

// Answers SimCurves.modules.
function giveModules(
	ref w: TableWriter, a: Borrow<ParticleSystemAsset>, c: Borrow<CompiledCurves>,
): Vec4f {
	let modules = vec4f(-1.0, -1.0, -1.0, -1.0);
	if (a.noise.enabled) { modules.x = giveNoise(w, a.noise, c); }
	if (a.rotationOverLifetime.enabled) {
		modules.y = 1.0;
		if (a.rotationOverLifetime.separateAxes) {
			give(w, AT_AGE, V_SPIN, c.rotationX, 0, DRAW_ROTATION_LIFE);
			give(w, AT_AGE, V_SPIN + 1, c.rotationY, 0, DRAW_ROTATION_LIFE);
		}
		give(w, AT_AGE, V_SPIN + 2, c.rotationZ, 0, DRAW_ROTATION_LIFE);
	}
	if (a.rotationBySpeed.enabled) {
		const range: Range = a.rotationBySpeed.range;
		modules.z = putSettings(w, vec4f(range.min, range.max, 0.0, 0.0));
		if (a.rotationBySpeed.separateAxes) {
			give(w, AT_SPEED, V_SPEED_SPIN, c.rotationBySpeedX, 0, DRAW_ROTATION_SPEED);
			give(w, AT_SPEED, V_SPEED_SPIN + 1, c.rotationBySpeedY, 0, DRAW_ROTATION_SPEED);
		}
		give(w, AT_SPEED, V_SPEED_SPIN + 2, c.rotationBySpeedZ, 0, DRAW_ROTATION_SPEED);
	}
	if (a.textureSheetAnimation.enabled) {
		const sheet = sheetRows(a.textureSheetAnimation);
		modules.w = putSettings(w, sheet.mode);
		const _tiles = putSettings(w, sheet.tiles);
		const _speeds = putSettings(w, sheet.speeds);
		give(w, AT_AGE, V_FRAME, c.frameOverTime, 1, DRAW_FRAME);
		give(w, AT_AGE, V_START_FRAME, c.startFrame, 2, DRAW_START_FRAME);
	}
	return modules;
}

function giveNoise(
	ref w: TableWriter, n: Borrow<NoiseModule>, c: Borrow<CompiledCurves>,
): float32 {
	const at = putSettings(
		w, vec4f(n.frequency, n.octaveCount as float32, n.octaveMultiplier, n.octaveScale),
	);
	const _response = putSettings(w, vec4f(
		n.damping ? 1.0 / n.frequency : 1.0, (n.quality as int32) as float32,
		flag(n.remapEnabled), 0.0,
	));
	giveAxes(
		w, AT_AGE, V_NOISE_STRENGTH, c.noiseStrengthX, c.noiseStrengthY, c.noiseStrengthZ,
		n.separateAxes, 0, DRAW_NOISE,
	);
	give(w, AT_AGE, V_NOISE_POSITION, c.noisePosition, 0, DRAW_NOISE);
	give(w, AT_AGE, V_NOISE_SPIN, c.noiseRotation, 0, DRAW_NOISE);
	give(w, AT_AGE, V_NOISE_SIZE, c.noiseSize, 0, DRAW_NOISE);
	if (n.remapEnabled) {
		give(w, AT_FIELD, V_REMAP, c.noiseRemapX, 0, DRAW_NOISE);
		give(w, AT_FIELD, V_REMAP + 1, c.noiseRemapY, 1, DRAW_NOISE);
		give(w, AT_FIELD, V_REMAP + 2, c.noiseRemapZ, 2, DRAW_NOISE);
	}
	return at;
}
