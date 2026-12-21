// The curves and gradients a GPU-target system's update kernel reads, as the rows of one uniform
// block, built once when the system opens from T0's compiled forms (curve.ms), so the kernel runs
// T0's own segments and keys (curveRows.ms).
//
// A MinMaxCurve at m: (mode, scalar, minScalar, minCurve's row or -1), its max curve from m + 1.
// A curve at c: (first, firstValue, last, lastValue), (segment count, 0, 0, 0), then each segment's
// rows A, B, C. A MinMaxGradient at m: (kind, maxGradient's row, minGradient's row, 0), minColor,
// maxColor. A gradient at g: (colour keys, alpha keys, mode, colour space), each colour key
// (r, g, b, time), each alpha key (alpha, time, 0, 0).

import { CompiledCurve, CompiledMinMaxCurve, CurveMode, Gradient, GradientKind, MinMaxGradient } from "./curve";
import { CompiledCurves } from "./compiled";
import { ParticleSystemAsset } from "./asset";
import { Vec4f, vec4f } from "../shader/std";

// 3 KB, as void3d's skin rows: three size axes of two 8-key curves and two 8-key gradients fit.
export const SIM_TABLE_ROWS: int32 = 192;

export struct SimTables {
	rows: Vec4f[SIM_TABLE_ROWS];
}

// The tables of a system's curves and where each starts, -1 when off. `looks`: sizeOverLifetime's
// x, y and z curves and colorOverLifetime's gradient; y and z are -1 when the axes are not
// separate, and x's value scales all three. `motion`: x turbulence.influence, -1 when it is a
// constant, which SimStep.turbulence carries; y, z and w forceOverLifetime's x, y and z.
export struct SimCurves {
	tables: SimTables;
	looks: Vec4f;
	motion: Vec4f;
}

struct TableWriter {
	tables: SimTables;
	used: int32;
}

function put(ref w: TableWriter, row: Vec4f): void {
	if (w.used < SIM_TABLE_ROWS) { w.tables.rows[w.used] = row; }
	w.used = w.used + 1;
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

// The looks of `a`, whose curves T0 compiled into `c`; an error names what overflows the table.
export function simCurves(a: ParticleSystemAsset, c: CompiledCurves): Result<SimCurves, string> {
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
		motion.y = putMinMaxCurve(w, c.forceX) as float32;
		motion.z = putMinMaxCurve(w, c.forceY) as float32;
		motion.w = putMinMaxCurve(w, c.forceZ) as float32;
	}
	if (w.used > SIM_TABLE_ROWS) {
		return Result.err(`the curves the GPU runs need ${w.used} table rows, past the GPU table's ${SIM_TABLE_ROWS}`);
	}
	return Result.ok({ tables: w.tables, looks, motion });
}

// No curves: the start size and colour stay, and turbulence's influence is SimStep's constant.
export function noCurves(): SimCurves {
	return { tables: { rows: [] }, looks: vec4f(-1.0, -1.0, -1.0, -1.0), motion: vec4f(-1.0, -1.0, -1.0, -1.0) };
}
