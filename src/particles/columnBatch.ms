// A batch of particles' values, read from the columns into arrays of a fixed size and written back:
// the loops over them vectorize, and what a step computes stays in the first cache.

import { BATCH } from "./curve";

export struct AxesBatch {
	x: float32[BATCH];
	y: float32[BATCH];
	z: float32[BATCH];
}

export function axesBatch(): AxesBatch {
	return { x: [0.0], y: [0.0], z: [0.0] };
}

@inline export function batchSize(live: int32, at: int32): int32 {
	return live - at < BATCH ? live - at : BATCH;
}

// Particles [at, at + m) of column `c`, where a column holds `stride`.
@inline export function readColumn(
	columns: Borrow<Vec<float32>>, stride: int32, c: int32, at: int32, m: int32,
	ref to: float32[BATCH],
): void {
	const from = columns[c * stride + at..c * stride + at + m];
	for (let k = 0; k < m; k++) { to[k] = from[k]; }
}

@inline export function writeColumn(
	ref columns: Vec<float32>, stride: int32, c: int32, at: int32, m: int32,
	from: Borrow<float32[BATCH]>,
): void {
	let to = columns[c * stride + at..c * stride + at + m];
	for (let k = 0; k < m; k++) { to[k] = from[k]; }
}

// The three columns from `c` on, one an axis.
@inline export function readAxes(
	columns: Borrow<Vec<float32>>, stride: int32, c: int32, at: int32, m: int32, ref to: AxesBatch,
): void {
	readColumn(columns, stride, c, at, m, to.x);
	readColumn(columns, stride, c + 1, at, m, to.y);
	readColumn(columns, stride, c + 2, at, m, to.z);
}

@inline export function writeAxes(
	ref columns: Vec<float32>, stride: int32, c: int32, at: int32, m: int32,
	from: Borrow<AxesBatch>,
): void {
	writeColumn(columns, stride, c, at, m, from.x);
	writeColumn(columns, stride, c + 1, at, m, from.y);
	writeColumn(columns, stride, c + 2, at, m, from.z);
}
