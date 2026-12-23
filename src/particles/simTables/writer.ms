// A MinMaxCurve at m: (mode, scalar, minScalar, minCurve's row or -1), its max curve from m + 1.
// A curve at c: (first, firstValue, last, lastValue), (segment count, 0, 0, 0), then each segment's
// rows A, B, C. A MinMaxGradient at m: (kind, maxGradient's row, minGradient's row, 0), minColor,
// maxColor. A gradient at g: (colour keys, alpha keys, mode, colour space), each colour key
// (r, g, b, time), each alpha key (alpha, time, 0, 0).

import {
	CompiledCurve, CompiledMinMaxCurve, CurveMode, Gradient, GradientKind, MinMaxGradient,
} from "../curve";
import { Vec4f, vec4f } from "../../shader/std";

// 3 KB, as void3d's skin rows: three size axes of two 8-key curves and two 8-key gradients fit.
export const SIM_TABLE_ROWS: int32 = 192;

export struct SimTables {
	rows: Vec4f[SIM_TABLE_ROWS];
}

// Both tables open with ASK_HEADER, (the first ask, then where the asks of the particle's age, of
// the remapped noise and of its speed end), then the values' constants, four a row. An ask is (the
// curve's row, the value it gives, the time it is read at, twice its draw's salt plus 1 when it
// gives all three axes). The first loop's times are (the particle's age, the sheet's, the
// emitter's) and EACH_STEP, the age with a draw made anew each step; salt 0 draws 0, for a curve of
// the emitter.
export const ASK_HEADER: int32 = 0;
export const ASK_CONSTANTS: int32 = 1;

// Which loop of the kernel asks: at the particle's age, for the noise field's remap, at its speed.
export const AT_AGE: int32 = 0;
export const AT_FIELD: int32 = 1;
export const AT_SPEED: int32 = 2;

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
	return {
		tables: { rows: [] }, used: ASK_CONSTANTS + values / 4, constants, asks: [], loops: [],
	};
}

// The value `to` from `c`: its constant, or an ask of loop `when` at that loop's time `time`.
export function give(
	ref w: TableWriter, when: int32, to: int32, c: Borrow<CompiledMinMaxCurve>, time: int32,
	salt: uint32, all: boolean = false,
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
	const draw: uint32 = salt * 2 + ((all ? 1 : 0) as uint32);
	w.asks.push(vec4f(row as float32, to as float32, time as float32, draw as float32));
}

// Three axes' values, `x`'s for all three when `separate` is false.
export function giveAxes(
	ref w: TableWriter, when: int32, to: int32, x: Borrow<CompiledMinMaxCurve>,
	y: Borrow<CompiledMinMaxCurve>, z: Borrow<CompiledMinMaxCurve>, separate: boolean, time: int32,
	salt: uint32,
): void {
	give(w, when, to, x, time, salt, !separate);
	if (separate) {
		give(w, when, to + 1, y, time, salt);
		give(w, when, to + 2, z, time, salt);
	}
}

// Lays the asks after the curves and the constants before them.
export function sealed(ref w: TableWriter): SimTables {
	for (let i = 0; i < (w.constants.length as int32); i += 4) {
		setRow(w, ASK_CONSTANTS + i / 4, vec4f(
			w.constants[i], w.constants[i + 1], w.constants[i + 2], w.constants[i + 3],
		));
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

export function reserve(ref w: TableWriter, rows: int32): int32 {
	const at = w.used;
	for (let i = 0; i < rows; i++) { put(w, vec4f(0.0, 0.0, 0.0, 0.0)); }
	return at;
}

export function setRow(ref w: TableWriter, at: int32, row: Vec4f): void {
	if (at < SIM_TABLE_ROWS) { w.tables.rows[at] = row; }
}

function putCurve(ref w: TableWriter, c: Borrow<CompiledCurve>): void {
	put(w, vec4f(c.first, c.firstValue, c.last, c.lastValue));
	put(w, vec4f(c.empty ? 0.0 : c.segments.length as float32, 0.0, 0.0, 0.0));
	if (c.empty) { return; }
	for (const s of c.segments) {
		put(w, s.a);
		put(w, s.b);
		put(w, s.c);
	}
}

export function putMinMaxCurve(ref w: TableWriter, c: Borrow<CompiledMinMaxCurve>): int32 {
	const at = w.used;
	put(w, vec4f(0.0, 0.0, 0.0, 0.0));
	const usesMax = c.mode == CurveMode.Curve || c.mode == CurveMode.TwoCurves;
	if (usesMax) { putCurve(w, c.maxCurve); }
	const minAt = c.mode == CurveMode.TwoCurves ? w.used : -1;
	if (minAt >= 0) { putCurve(w, c.minCurve); }
	if (at < SIM_TABLE_ROWS) {
		w.tables.rows[at] = vec4f(
			(c.mode as int32) as float32, c.scalar, c.minScalar, minAt as float32,
		);
	}
	return at;
}

function putGradient(ref w: TableWriter, g: Borrow<Gradient>): void {
	put(w, vec4f(
		g.colorKeys.length as float32, g.alphaKeys.length as float32,
		(g.mode as int32) as float32, (g.colorSpace as int32) as float32,
	));
	for (const k of g.colorKeys) { put(w, vec4f(k.color.r, k.color.g, k.color.b, k.time)); }
	for (const k of g.alphaKeys) { put(w, vec4f(k.alpha, k.time, 0.0, 0.0)); }
}

export function putMinMaxGradient(ref w: TableWriter, g: Borrow<MinMaxGradient>): int32 {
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
		w.tables.rows[at] = vec4f(
			(g.mode as int32) as float32, maxAt as float32, minAt as float32, 0.0,
		);
	}
	return at;
}
