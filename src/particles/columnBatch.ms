// A batch of particles' values, read from the columns into arrays of a fixed size and written back:
// the loops over them vectorize, and what a step computes stays in the first cache. Each loop takes
// slices of `m` first, so that its indices are proven once.

import { BATCH } from "./curve";

export struct AxesBatch {
	x: float32[BATCH];
	y: float32[BATCH];
	z: float32[BATCH];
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
	let batch = to[0..m];
	for (let k = 0; k < m; k++) { batch[k] = from[k]; }
}

@inline export function writeColumn(
	ref columns: Vec<float32>, stride: int32, c: int32, at: int32, m: int32,
	from: Borrow<float32[BATCH]>,
): void {
	let to = columns[c * stride + at..c * stride + at + m];
	const batch = from[0..m];
	for (let k = 0; k < m; k++) { to[k] = batch[k]; }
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

@inline export function addBatch(
	ref to: float32[BATCH], more: Borrow<float32[BATCH]>, m: int32,
): void {
	let sums = to[0..m];
	const from = more[0..m];
	for (let k = 0; k < m; k++) { sums[k] = sums[k] + from[k]; }
}

@inline export function scaleBatch(
	ref to: float32[BATCH], by: Borrow<float32[BATCH]>, m: int32,
): void {
	let scaled = to[0..m];
	const from = by[0..m];
	for (let k = 0; k < m; k++) { scaled[k] = scaled[k] * from[k]; }
}
