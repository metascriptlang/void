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
import { ParticleSystemAsset, SimulationSpace } from "./asset";
import { Vec4f, vec4f } from "../shader/std";

// 3 KB, as void3d's skin rows: three size axes of two 8-key curves and two 8-key gradients fit.
export const SIM_TABLE_ROWS: int32 = 192;

export struct SimTables {
	rows: Vec4f[SIM_TABLE_ROWS];
}

// The tables of a system's curves and where each starts, -1 when off. `start`: startLifetime,
// startSpeed and startColor, w unused; `startSize`: x, y and z, y and z -1 when one size is all
// three, w unused; both in `startTables`. The rest is in `tables`. `looks`: sizeOverLifetime's
// x, y and z curves and colorOverLifetime's gradient; y and z are -1 when the axes are not
// separate, and x's value scales all three. `motion`: x turbulence.influence, -1 when it is a
// constant, which SimStep.turbulence carries; y forceOverLifetime, z velocityOverLifetime and w
// limitVelocityOverLifetime. `speedLooks`: x sizeBySpeed, y colorBySpeed, z and w unused.
//
// Those five modules start with rows that name their curves:
//   force     (x, y, z, crosses), crosses 1 when the module's space is not the simulation's
//   velocity  (x, y, z, crosses), (orbital x, y, z, radial), (offset x, y, z, speedModifier)
//   limit     (limit or x, y, z, 1 per axis or 0), (drag, by speed, by size, dampen)
//   sizeBySpeed   (x, y, z, 0) as looks' axes, (range min, range max, 0, 0)
//   colorBySpeed  (gradient, range min, range max, 0)
export struct SimCurves {
	startTables: SimTables;
	start: Vec4f;
	startSize: Vec4f;
	tables: SimTables;
	looks: Vec4f;
	motion: Vec4f;
	speedLooks: Vec4f;
}

struct TableWriter {
	tables: SimTables;
	used: int32;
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

function putMinMaxCurve(ref w: TableWriter, c: CompiledMinMaxCurve): int32 {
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

function putMinMaxGradient(ref w: TableWriter, g: MinMaxGradient): int32 {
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

// The rows of three curves, `w` beside them; y and z are -1 when `separate` is false.
function putAxes(
	ref w: TableWriter, x: CompiledMinMaxCurve, y: CompiledMinMaxCurve, z: CompiledMinMaxCurve, separate: boolean, last: float32,
): Vec4f {
	let row = vec4f(putMinMaxCurve(w, x) as float32, -1.0, -1.0, last);
	if (separate) {
		row.y = putMinMaxCurve(w, y) as float32;
		row.z = putMinMaxCurve(w, z) as float32;
	}
	return row;
}

function flag(on: boolean): float32 {
	return on ? 1.0 : 0.0;
}

function crosses(a: ParticleSystemAsset, space: SimulationSpace): float32 {
	return flag(space != a.main.simulationSpace);
}

// The curves of `a`, which T0 compiled into `c`; an error names what overflows a table.
export function simCurves(a: ParticleSystemAsset, c: CompiledCurves): Result<SimCurves, string> {
	let s: TableWriter = { tables: { rows: [] }, used: 0 };
	const start = vec4f(
		putMinMaxCurve(s, c.startLifetime) as float32, putMinMaxCurve(s, c.startSpeed) as float32,
		putMinMaxGradient(s, a.main.startColor) as float32, 0.0,
	);
	let startSize = vec4f(putMinMaxCurve(s, c.startSizeX) as float32, -1.0, -1.0, 0.0);
	if (a.main.startSize3D) {
		startSize.y = putMinMaxCurve(s, c.startSizeY) as float32;
		startSize.z = putMinMaxCurve(s, c.startSizeZ) as float32;
	}
	let w: TableWriter = { tables: { rows: [] }, used: 0 };
	let looks = vec4f(-1.0, -1.0, -1.0, -1.0);
	let motion = vec4f(-1.0, -1.0, -1.0, -1.0);
	if (a.sizeOverLifetime.enabled) {
		looks.x = putMinMaxCurve(w, c.sizeX) as float32;
		if (a.sizeOverLifetime.separateAxes) {
			looks.y = putMinMaxCurve(w, c.sizeY) as float32;
			looks.z = putMinMaxCurve(w, c.sizeZ) as float32;
		}
	}
	if (a.colorOverLifetime.enabled) { looks.w = putMinMaxGradient(w, a.colorOverLifetime.color) as float32; }
	if (a.turbulence.enabled && a.turbulence.influence.mode != CurveMode.Constant) {
		motion.x = putMinMaxCurve(w, c.turbulenceInfluence) as float32;
	}
	if (a.forceOverLifetime.enabled) {
		const at = reserve(w, 1);
		motion.y = at as float32;
		setRow(w, at, putAxes(w, c.forceX, c.forceY, c.forceZ, true, crosses(a, a.forceOverLifetime.space)));
	}
	if (a.velocityOverLifetime.enabled) {
		const at = reserve(w, 3);
		motion.z = at as float32;
		setRow(w, at, putAxes(w, c.velocityX, c.velocityY, c.velocityZ, true, crosses(a, a.velocityOverLifetime.space)));
		let orbital = putAxes(w, c.orbitalX, c.orbitalY, c.orbitalZ, true, 0.0);
		orbital.w = putMinMaxCurve(w, c.radial) as float32;
		setRow(w, at + 1, orbital);
		let offset = putAxes(w, c.orbitalOffsetX, c.orbitalOffsetY, c.orbitalOffsetZ, true, 0.0);
		offset.w = putMinMaxCurve(w, c.speedModifier) as float32;
		setRow(w, at + 2, offset);
	}
	const limit = a.limitVelocityOverLifetime;
	if (limit.enabled) {
		const at = reserve(w, 2);
		motion.w = at as float32;
		setRow(w, at, limit.separateAxes ? putAxes(w, c.limitX, c.limitY, c.limitZ, true, 1.0) :
			putAxes(w, c.limit, c.limit, c.limit, false, 0.0));
		setRow(w, at + 1, vec4f(
			putMinMaxCurve(w, c.drag) as float32, flag(limit.multiplyDragByParticleVelocity),
			flag(limit.multiplyDragByParticleSize), limit.dampen,
		));
	}
	let speedLooks = vec4f(-1.0, -1.0, 0.0, 0.0);
	if (a.sizeBySpeed.enabled) {
		const at = reserve(w, 2);
		speedLooks.x = at as float32;
		setRow(w, at, putAxes(w, c.sizeBySpeedX, c.sizeBySpeedY, c.sizeBySpeedZ, a.sizeBySpeed.separateAxes, 0.0));
		setRow(w, at + 1, vec4f(a.sizeBySpeed.range.min, a.sizeBySpeed.range.max, 0.0, 0.0));
	}
	if (a.colorBySpeed.enabled) {
		const at = reserve(w, 1);
		speedLooks.y = at as float32;
		setRow(w, at, vec4f(
			putMinMaxGradient(w, a.colorBySpeed.color) as float32, a.colorBySpeed.range.min, a.colorBySpeed.range.max, 0.0,
		));
	}
	const used = s.used > w.used ? s.used : w.used;
	if (used > SIM_TABLE_ROWS) {
		return Result.err(`the curves the GPU runs need ${used} table rows, past the GPU table's ${SIM_TABLE_ROWS}`);
	}
	return Result.ok({ startTables: s.tables, start, startSize, tables: w.tables, looks, motion, speedLooks });
}
