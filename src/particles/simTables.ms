// The curves and gradients a GPU-target system's kernels read: the start values' in one uniform
// block for init, the lifetime modules' in another for update, each built once when the system
// opens from T0's compiled forms (curve.ms), so a kernel runs T0's own segments and keys
// (curveRows.ms).
//
// A MinMaxCurve at m: (mode, scalar, minScalar, minCurve's row or -1), its max curve from m + 1.
// A curve at c: (first, firstValue, last, lastValue), (segment count, 0, 0, 0), then each segment's
// rows A, B, C. A MinMaxGradient at m: (kind, maxGradient's row, minGradient's row, 0), minColor,
// maxColor. A gradient at g: (colour keys, alpha keys, mode, colour space), each colour key
// (r, g, b, time), each alpha key (alpha, time, 0, 0).

import { CompiledCurve, CompiledMinMaxCurve, CurveMode, Gradient, GradientKind, MinMaxGradient } from "./curve";
import { CompiledCurves } from "./compiled";
import {
	InheritVelocityMode, ParticleSystemAsset, RenderAlignment, RenderMode, RendererModule, SimulationSpace, TextureSheetAnimationModule, TextureSheetAnimationType,
	TextureSheetRowMode,
} from "./asset";
import {
	DRAW_BIRTH, DRAW_FORCE, DRAW_FRAME, DRAW_GRAVITY, DRAW_INHERIT, DRAW_LIFETIME, DRAW_LIFETIME_SPEED, DRAW_LIMIT, DRAW_NOISE, DRAW_ROTATION, DRAW_ROTATION_LIFE, DRAW_ROTATION_SPEED,
	DRAW_ROTATION_Y, DRAW_ROTATION_Z, DRAW_SIZE, DRAW_SIZE_LIFE, DRAW_SIZE_SPEED, DRAW_SIZE_Y, DRAW_SIZE_Z, DRAW_SPEED,
	DRAW_START_FRAME, DRAW_TURBULENCE, DRAW_VELOCITY, SheetRows,
} from "./simBlocks";
import { DRAW_COLLISION } from "./collisionBlock";
import { DRAW_LINEAR_ACCELERATION, DRAW_RADIAL_ACCELERATION, DRAW_TANGENTIAL_ACCELERATION } from "./fieldBlock";
import { Vec4f, vec4f } from "../shader/std";

export function drawsVelocity(r: Borrow<RendererModule>): boolean {
	return r.renderMode == RenderMode.Stretch || r.alignment == RenderAlignment.Velocity;
}

// 3 KB, as void3d's skin rows: three size axes of two 8-key curves and two 8-key gradients fit.
export const SIM_TABLE_ROWS: int32 = 192;

export struct SimTables {
	rows: Vec4f[SIM_TABLE_ROWS];
}

// The value a curve of a module gives a particle, by its place in the update kernel's value array.
// A constant is written there by the CPU; only a value that varies is asked for in a loop of the
// kernel, so a system pays for the curves it has and the kernel holds one copy of the evaluation.
export const V_INFLUENCE: int32 = 0;
export const V_FORCE: int32 = 1;
export const V_VELOCITY: int32 = 4;
export const V_ORBITAL: int32 = 7;
export const V_OFFSET: int32 = 10;
export const V_RADIAL: int32 = 13;
export const V_SPEED_SCALE: int32 = 14;
export const V_LIMIT: int32 = 15;
export const V_DRAG: int32 = 18;
export const V_NOISE_STRENGTH: int32 = 19;
export const V_NOISE_POSITION: int32 = 22;
export const V_NOISE_SPIN: int32 = 23;
export const V_NOISE_SIZE: int32 = 24;
export const V_SPIN: int32 = 25;
export const V_FRAME: int32 = 28;
export const V_START_FRAME: int32 = 29;
export const V_SIZE: int32 = 30;
export const V_REMAP: int32 = 33;
// The first of the rows whose constants hold it and V_SPEED_SIZE.
export const SPEED_VALUE_ROW: int32 = 9;
export const V_SPEED_SPIN: int32 = 36;
export const V_SPEED_SIZE: int32 = 39;
export const V_GRAVITY: int32 = 42;
export const V_INHERIT: int32 = 43;
export const V_EXTERNAL: int32 = 44;
export const V_ACCELERATION: int32 = 45;
export const V_BOUNCE: int32 = 48;
export const V_DAMPEN: int32 = 49;
export const V_LOSS: int32 = 50;
export const SIM_VALUES: int32 = 52;
export const SIM_VALUE_ROWS: int32 = 13;

// The same for init's start values.
export const V_LIFETIME: int32 = 0;
export const V_START_SPEED: int32 = 1;
export const V_START_SIZE: int32 = 2;
export const V_START_ROTATION: int32 = 5;
export const V_ARC_SPEED: int32 = 8;
export const V_RADIUS_SPEED: int32 = 9;
export const V_START_INHERIT: int32 = 10;
export const V_LIFETIME_BY_SPEED: int32 = 11;
export const START_VALUES: int32 = 12;
export const START_VALUE_ROWS: int32 = 3;

// Both tables open with ASK_HEADER, (the first ask, then where the asks of the particle's age, of the
// remapped noise and of its speed end), then the values' constants, four a row. An ask is (the curve's
// row, the value it gives, the time it is read at, twice its draw's salt plus 1 when it gives all
// three axes). The first loop's times are (the particle's age, the sheet's, the emitter's) and
// EACH_STEP, the age with a draw made anew each step; salt 0 draws 0, for a curve of the emitter.
export const ASK_HEADER: int32 = 0;
export const ASK_CONSTANTS: int32 = 1;

// The tables of a system's curves. `start`: z startColor's gradient, x and y unused, w 1 when a start
// rotation is drawn or -1. The rest is in `tables`, -1 when off: `looks` x sizeOverLifetime,
// w colorOverLifetime's gradient; `motion` x turbulence, y forceOverLifetime, z velocityOverLifetime
// and w limitVelocityOverLifetime; `speedLooks` x sizeBySpeed, y colorBySpeed, z 1 when the draw reads
// the MOVE columns or 0, w main.flipRotation; `modules` x noise, y rotationOverLifetime,
// z rotationBySpeed, w textureSheetAnimation. Where a module has settings beside its curves, its
// number is the row they start at:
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

// Which loop of the kernel asks: at the particle's age, for the noise field's remap, at its speed.
const AT_AGE: int32 = 0;
const AT_FIELD: int32 = 1;
const AT_SPEED: int32 = 2;

export struct TableWriter {
	tables: SimTables;
	used: int32;
	constants: Vec<float32>;
	// Each ask's row, and beside it the loop that asks.
	asks: Vec<Vec4f>;
	loops: Vec<int32>;
}

export function tableWriter(values: int32): TableWriter {
	let constants: Vec<float32> = [];
	constants.length = values;
	return { tables: { rows: [] }, used: ASK_CONSTANTS + values / 4, constants, asks: [], loops: [] };
}

// The value `to` from `c`: its constant, or an ask of loop `when` at that loop's time `time`.
function give(
	ref w: TableWriter, when: int32, to: int32, c: CompiledMinMaxCurve, time: int32, salt: uint32, all: boolean = false,
): void {
	if (c.mode == CurveMode.Constant) {
		w.constants[to] = c.scalar;
		if (all) {
			w.constants[to + 1] = c.scalar;
			w.constants[to + 2] = c.scalar;
		}
		return;
	}
	const row = putMinMaxCurve(w, c);
	w.loops.push(when);
	w.asks.push(vec4f(row as float32, to as float32, time as float32, (salt * 2 + ((all ? 1 : 0) as uint32)) as float32));
}

// Three axes' values, `x`'s for all three when `separate` is false.
function giveAxes(
	ref w: TableWriter, when: int32, to: int32, x: CompiledMinMaxCurve, y: CompiledMinMaxCurve, z: CompiledMinMaxCurve,
	separate: boolean, time: int32, salt: uint32,
): void {
	give(w, when, to, x, time, salt, !separate);
	if (separate) {
		give(w, when, to + 1, y, time, salt);
		give(w, when, to + 2, z, time, salt);
	}
}

// Lays the asks after the curves and the constants before them.
function sealed(ref w: TableWriter): SimTables {
	for (let i = 0; i < (w.constants.length as int32); i += 4) {
		setRow(w, ASK_CONSTANTS + i / 4, vec4f(w.constants[i], w.constants[i + 1], w.constants[i + 2], w.constants[i + 3]));
	}
	let header = vec4f(w.used as float32, 0.0, 0.0, 0.0);
	putAsks(w, AT_AGE);
	header.y = w.used as float32;
	putAsks(w, AT_FIELD);
	header.z = w.used as float32;
	putAsks(w, AT_SPEED);
	header.w = w.used as float32;
	setRow(w, ASK_HEADER, header);
	return w.tables;
}

function putAsks(ref w: TableWriter, when: int32): void {
	for (let i = 0; i < (w.asks.length as int32); i++) {
		if (w.loops[i] == when) { put(w, w.asks[i]); }
	}
}

function put(ref w: TableWriter, row: Vec4f): void {
	if (w.used < SIM_TABLE_ROWS) { w.tables.rows[w.used] = row; }
	w.used = w.used + 1;
}

function reserve(ref w: TableWriter, rows: int32): int32 {
	const at = w.used;
	for (let i = 0; i < rows; i++) { put(w, vec4f(0.0, 0.0, 0.0, 0.0)); }
	return at;
}

function setRow(ref w: TableWriter, at: int32, row: Vec4f): void {
	if (at < SIM_TABLE_ROWS) { w.tables.rows[at] = row; }
}

function putCurve(ref w: TableWriter, c: CompiledCurve): void {
	put(w, vec4f(c.first, c.firstValue, c.last, c.lastValue));
	put(w, vec4f(c.empty ? 0.0 : c.segments.length as float32, 0.0, 0.0, 0.0));
	if (c.empty) { return; }
	for (const s of c.segments) {
		put(w, s.a);
		put(w, s.b);
		put(w, s.c);
	}
}

export function putMinMaxCurve(ref w: TableWriter, c: CompiledMinMaxCurve): int32 {
	const at = w.used;
	put(w, vec4f(0.0, 0.0, 0.0, 0.0));
	const usesMax = c.mode == CurveMode.Curve || c.mode == CurveMode.TwoCurves;
	if (usesMax) { putCurve(w, c.maxCurve); }
	const minAt = c.mode == CurveMode.TwoCurves ? w.used : -1;
	if (minAt >= 0) { putCurve(w, c.minCurve); }
	if (at < SIM_TABLE_ROWS) {
		w.tables.rows[at] = vec4f((c.mode as int32) as float32, c.scalar, c.minScalar, minAt as float32);
	}
	return at;
}

function putGradient(ref w: TableWriter, g: Gradient): void {
	put(w, vec4f(
		g.colorKeys.length as float32, g.alphaKeys.length as float32,
		(g.mode as int32) as float32, (g.colorSpace as int32) as float32,
	));
	for (const k of g.colorKeys) { put(w, vec4f(k.color.r, k.color.g, k.color.b, k.time)); }
	for (const k of g.alphaKeys) { put(w, vec4f(k.alpha, k.time, 0.0, 0.0)); }
}

export function putMinMaxGradient(ref w: TableWriter, g: MinMaxGradient): int32 {
	const at = w.used;
	put(w, vec4f(0.0, 0.0, 0.0, 0.0));
	put(w, vec4f(g.minColor.r, g.minColor.g, g.minColor.b, g.minColor.a));
	put(w, vec4f(g.maxColor.r, g.maxColor.g, g.maxColor.b, g.maxColor.a));
	const usesMax = g.mode == GradientKind.Gradient || g.mode == GradientKind.TwoGradients ||
		g.mode == GradientKind.RandomColor;
	const maxAt = usesMax ? w.used : -1;
	if (usesMax) { putGradient(w, g.maxGradient); }
	const minAt = g.mode == GradientKind.TwoGradients ? w.used : -1;
	if (minAt >= 0) { putGradient(w, g.minGradient); }
	if (at < SIM_TABLE_ROWS) {
		w.tables.rows[at] = vec4f((g.mode as int32) as float32, maxAt as float32, minAt as float32, 0.0);
	}
	return at;
}

export function sheetRows(sheet: Borrow<TextureSheetAnimationModule>): SheetRows {
	return {
		mode: vec4f(
			(sheet.timeMode as int32) as float32, sheet.cycleCount > 0 ? sheet.cycleCount as float32 : 1.0, sheet.fps,
			flag(sheet.animation == TextureSheetAnimationType.SingleRow),
		),
		tiles: vec4f(
			sheet.numTilesX as float32, sheet.numTilesY as float32,
			(sheet.rowMode == TextureSheetRowMode.Random ? -1 : sheet.rowIndex) as float32, 0.0,
		),
		speeds: vec4f(sheet.speedRange.min, sheet.speedRange.max, 0.0, 0.0),
	};
}

export function flag(on: boolean): float32 {
	return on ? 1.0 : 0.0;
}

function crosses(a: ParticleSystemAsset, space: SimulationSpace): float32 {
	return flag(space != a.main.simulationSpace);
}

// The table of a Birth sub-emitter's rates, over time then over distance, read at the parent's age.
export const V_RATE: int32 = 0;
export const V_RATE_BY_DISTANCE: int32 = 1;
export const RATE_VALUES: int32 = 4;

export function rateTables(rate: CompiledMinMaxCurve, byDistance: CompiledMinMaxCurve): Result<SimTables, string> {
	let w: TableWriter = tableWriter(RATE_VALUES);
	give(w, AT_AGE, V_RATE, rate, 0, DRAW_BIRTH);
	give(w, AT_AGE, V_RATE_BY_DISTANCE, byDistance, 0, DRAW_BIRTH);
	const tables = sealed(w);
	if (w.used > SIM_TABLE_ROWS) {
		return Result.err(`a sub-emitter's rates need ${w.used} table rows, past the GPU table's ${SIM_TABLE_ROWS}`);
	}
	return Result.ok(tables);
}

// The curves of `a`, which T0 compiled into `c`; an error names what overflows a table.
export function simCurves(a: ParticleSystemAsset, c: CompiledCurves): Result<SimCurves, string> {
	let s: TableWriter = tableWriter(START_VALUES);
	const main = a.main;
	give(s, AT_AGE, V_LIFETIME, c.startLifetime, 0, DRAW_LIFETIME);
	give(s, AT_AGE, V_START_SPEED, c.startSpeed, 0, DRAW_SPEED);
	give(s, AT_AGE, V_START_SIZE, c.startSizeX, 0, DRAW_SIZE, !main.startSize3D);
	if (main.startSize3D) {
		give(s, AT_AGE, V_START_SIZE + 1, c.startSizeY, 0, DRAW_SIZE_Y);
		give(s, AT_AGE, V_START_SIZE + 2, c.startSizeZ, 0, DRAW_SIZE_Z);
	}
	const turn = main.startRotationZ;
	const turns = main.startRotation3D || turn.mode != CurveMode.Constant || turn.scalar != 0.0;
	if (main.startRotation3D) {
		give(s, AT_AGE, V_START_ROTATION, c.startRotationX, 0, DRAW_ROTATION);
		give(s, AT_AGE, V_START_ROTATION + 1, c.startRotationY, 0, DRAW_ROTATION_Y);
	}
	if (turns) { give(s, AT_AGE, V_START_ROTATION + 2, c.startRotationZ, 0, DRAW_ROTATION_Z); }
	give(s, AT_AGE, V_ARC_SPEED, c.arcSpeed, 0, 0);
	give(s, AT_AGE, V_RADIUS_SPEED, c.radiusSpeed, 0, 0);
	const inherits = a.inheritVelocity.enabled && main.simulationSpace == SimulationSpace.World;
	const atBirth = a.inheritVelocity.mode == InheritVelocityMode.Initial;
	if (inherits && atBirth) { give(s, AT_AGE, V_START_INHERIT, c.inheritVelocity, 0, DRAW_INHERIT); }
	s.constants[V_LIFETIME_BY_SPEED] = 1.0;
	if (a.lifetimeByEmitterSpeed.enabled) {
		give(s, AT_AGE, V_LIFETIME_BY_SPEED, c.lifetimeByEmitterSpeed, 1, DRAW_LIFETIME_SPEED);
	}
	const start = vec4f(0.0, 0.0, putMinMaxGradient(s, main.startColor) as float32, (turns ? 1.0 : -1.0) as float32);

	let w: TableWriter = tableWriter(SIM_VALUES);
	w.constants[V_SPEED_SCALE] = 1.0;
	w.constants[V_GRAVITY] = 1.0;
	if (main.gravityModifier.mode != CurveMode.Constant) { give(w, AT_AGE, V_GRAVITY, c.gravityModifier, 2, DRAW_GRAVITY); }
	for (let k = 0; k < 3; k++) {
		w.constants[V_SIZE + k] = 1.0;
		w.constants[V_SPEED_SIZE + k] = 1.0;
	}
	if (inherits && !atBirth) { give(w, AT_AGE, V_INHERIT, c.inheritVelocity, 0, DRAW_INHERIT); }
	if (a.externalForces.enabled) { give(w, AT_AGE, V_EXTERNAL, c.externalMultiplier, 0, DRAW_GRAVITY); }
	if (a.accelerations.enabled) {
		give(w, AT_AGE, V_ACCELERATION, c.linearAcceleration, 0, DRAW_LINEAR_ACCELERATION);
		give(w, AT_AGE, V_ACCELERATION + 1, c.radialAcceleration, 0, DRAW_RADIAL_ACCELERATION);
		give(w, AT_AGE, V_ACCELERATION + 2, c.tangentialAcceleration, 0, DRAW_TANGENTIAL_ACCELERATION);
	}
	if (a.collision.enabled) {
		give(w, AT_AGE, V_BOUNCE, c.collisionBounce, 0, DRAW_COLLISION);
		give(w, AT_AGE, V_DAMPEN, c.collisionDampen, 0, DRAW_COLLISION);
		give(w, AT_AGE, V_LOSS, c.collisionLifetimeLoss, 0, DRAW_COLLISION);
	}
	let looks = vec4f(-1.0, -1.0, -1.0, -1.0);
	if (a.sizeOverLifetime.enabled) {
		looks.x = 1.0;
		giveAxes(w, AT_AGE, V_SIZE, c.sizeX, c.sizeY, c.sizeZ, a.sizeOverLifetime.separateAxes, 0, DRAW_SIZE_LIFE);
	}
	if (a.colorOverLifetime.enabled) { looks.w = putMinMaxGradient(w, a.colorOverLifetime.color) as float32; }
	let motion = vec4f(-1.0, -1.0, -1.0, -1.0);
	if (a.turbulence.enabled) {
		motion.x = 1.0;
		give(w, AT_AGE, V_INFLUENCE, c.turbulenceInfluence, 0, DRAW_TURBULENCE);
	}
	if (a.forceOverLifetime.enabled) {
		motion.y = reserve(w, 1) as float32;
		setRow(w, motion.y as int32, vec4f(crosses(a, a.forceOverLifetime.space), 0.0, 0.0, 0.0));
		const when: int32 = a.forceOverLifetime.randomized ? EACH_STEP as int32 : 0;
		giveAxes(w, AT_AGE, V_FORCE, c.forceX, c.forceY, c.forceZ, true, when, DRAW_FORCE);
	}
	if (a.velocityOverLifetime.enabled) {
		motion.z = reserve(w, 1) as float32;
		setRow(w, motion.z as int32, vec4f(crosses(a, a.velocityOverLifetime.space), 0.0, 0.0, 0.0));
		giveAxes(w, AT_AGE, V_VELOCITY, c.velocityX, c.velocityY, c.velocityZ, true, 0, DRAW_VELOCITY);
		giveAxes(w, AT_AGE, V_ORBITAL, c.orbitalX, c.orbitalY, c.orbitalZ, true, 0, DRAW_VELOCITY);
		giveAxes(w, AT_AGE, V_OFFSET, c.orbitalOffsetX, c.orbitalOffsetY, c.orbitalOffsetZ, true, 0, DRAW_VELOCITY);
		give(w, AT_AGE, V_RADIAL, c.radial, 0, DRAW_VELOCITY);
		give(w, AT_AGE, V_SPEED_SCALE, c.speedModifier, 0, DRAW_VELOCITY);
	}
	if (a.limitVelocityOverLifetime.enabled) {
		const limit = a.limitVelocityOverLifetime;
		motion.w = reserve(w, 1) as float32;
		setRow(w, motion.w as int32, vec4f(
			limit.separateAxes ? 1.0 + crosses(a, limit.space) : 0.0, flag(limit.multiplyDragByParticleVelocity), flag(limit.multiplyDragByParticleSize),
			limit.dampen,
		));
		if (limit.separateAxes) {
			giveAxes(w, AT_AGE, V_LIMIT, c.limitX, c.limitY, c.limitZ, true, 0, DRAW_LIMIT);
		} else {
			give(w, AT_AGE, V_LIMIT, c.limit, 0, DRAW_LIMIT);
		}
		give(w, AT_AGE, V_DRAG, c.drag, 0, DRAW_LIMIT);
	}
	let speedLooks = vec4f(-1.0, -1.0, flag(drawsVelocity(a.renderer)), main.flipRotation);
	if (a.sizeBySpeed.enabled) {
		speedLooks.x = reserve(w, 1) as float32;
		setRow(w, speedLooks.x as int32, vec4f(a.sizeBySpeed.range.min, a.sizeBySpeed.range.max, 0.0, 0.0));
		giveAxes(
			w, AT_SPEED, V_SPEED_SIZE, c.sizeBySpeedX, c.sizeBySpeedY, c.sizeBySpeedZ, a.sizeBySpeed.separateAxes, 1,
			DRAW_SIZE_SPEED,
		);
	}
	if (a.colorBySpeed.enabled) {
		speedLooks.y = reserve(w, 1) as float32;
		setRow(w, speedLooks.y as int32, vec4f(
			putMinMaxGradient(w, a.colorBySpeed.color) as float32, a.colorBySpeed.range.min, a.colorBySpeed.range.max, 0.0,
		));
	}
	let modules = vec4f(-1.0, -1.0, -1.0, -1.0);
	const noise = a.noise;
	if (noise.enabled) {
		modules.x = reserve(w, 2) as float32;
		const at = modules.x as int32;
		setRow(w, at, vec4f(noise.frequency, noise.octaveCount as float32, noise.octaveMultiplier, noise.octaveScale));
		setRow(w, at + 1, vec4f(
			noise.damping ? 1.0 / noise.frequency : 1.0, (noise.quality as int32) as float32, flag(noise.remapEnabled), 0.0,
		));
		giveAxes(
			w, AT_AGE, V_NOISE_STRENGTH, c.noiseStrengthX, c.noiseStrengthY, c.noiseStrengthZ, noise.separateAxes, 0, DRAW_NOISE,
		);
		give(w, AT_AGE, V_NOISE_POSITION, c.noisePosition, 0, DRAW_NOISE);
		give(w, AT_AGE, V_NOISE_SPIN, c.noiseRotation, 0, DRAW_NOISE);
		give(w, AT_AGE, V_NOISE_SIZE, c.noiseSize, 0, DRAW_NOISE);
		if (noise.remapEnabled) {
			give(w, AT_FIELD, V_REMAP, c.noiseRemapX, 0, DRAW_NOISE);
			give(w, AT_FIELD, V_REMAP + 1, c.noiseRemapY, 1, DRAW_NOISE);
			give(w, AT_FIELD, V_REMAP + 2, c.noiseRemapZ, 2, DRAW_NOISE);
		}
	}
	if (a.rotationOverLifetime.enabled) {
		modules.y = 1.0;
		if (a.rotationOverLifetime.separateAxes) {
			give(w, AT_AGE, V_SPIN, c.rotationX, 0, DRAW_ROTATION_LIFE);
			give(w, AT_AGE, V_SPIN + 1, c.rotationY, 0, DRAW_ROTATION_LIFE);
		}
		give(w, AT_AGE, V_SPIN + 2, c.rotationZ, 0, DRAW_ROTATION_LIFE);
	}
	if (a.rotationBySpeed.enabled) {
		modules.z = reserve(w, 1) as float32;
		setRow(w, modules.z as int32, vec4f(a.rotationBySpeed.range.min, a.rotationBySpeed.range.max, 0.0, 0.0));
		if (a.rotationBySpeed.separateAxes) {
			give(w, AT_SPEED, V_SPEED_SPIN, c.rotationBySpeedX, 0, DRAW_ROTATION_SPEED);
			give(w, AT_SPEED, V_SPEED_SPIN + 1, c.rotationBySpeedY, 0, DRAW_ROTATION_SPEED);
		}
		give(w, AT_SPEED, V_SPEED_SPIN + 2, c.rotationBySpeedZ, 0, DRAW_ROTATION_SPEED);
	}
	if (a.textureSheetAnimation.enabled) {
		modules.w = reserve(w, 3) as float32;
		const at = modules.w as int32;
		const sheet = sheetRows(a.textureSheetAnimation);
		setRow(w, at, sheet.mode);
		setRow(w, at + 1, sheet.tiles);
		setRow(w, at + 2, sheet.speeds);
		give(w, AT_AGE, V_FRAME, c.frameOverTime, 1, DRAW_FRAME);
		give(w, AT_AGE, V_START_FRAME, c.startFrame, 2, DRAW_START_FRAME);
	}
	const startTables = sealed(s);
	const tables = sealed(w);
	const used = s.used > w.used ? s.used : w.used;
	if (used > SIM_TABLE_ROWS) {
		return Result.err(`the curves the GPU runs need ${used} table rows, past the GPU table's ${SIM_TABLE_ROWS}`);
	}
	return Result.ok({ startTables, start, tables, looks, motion, speedLooks, modules });
}
