// A share of the noise a step reads: the field at the start positions of a range of particles, which is
// all of a step a thread can work out alone (noiseFanOut.cms).

import { POS_X, POS_Y, POS_Z } from "./columns";
import { BATCH } from "./curve";
import { NoiseDrift, noiseDirections, noiseFields } from "./noise";
import { Vec4f } from "../shader/std";

// Turbulence's directions, from `strength` and `scale`, or the Noise module's field, from `octaves` and `quality`.
export struct NoiseRead {
	directions: boolean;
	strength: float32;
	scale: float32;
	octaves: Vec4f;
	quality: float32;
	drift: NoiseDrift;
}

export function noiseBatch(
	read: NoiseRead, px: float32[BATCH], py: float32[BATCH], pz: float32[BATCH], m: int32,
	ref outX: float32[BATCH], ref outY: float32[BATCH], ref outZ: float32[BATCH],
): void {
	if (read.directions) {
		noiseDirections(px, py, pz, m, read.strength, read.scale, read.drift, outX, outY, outZ);
		return;
	}
	noiseFields(px, py, pz, m, read.octaves, read.quality, read.drift, outX, outY, outZ);
}

// The positions of particles [start, end): every x, then every y, then every z.
export function noisePositions(columns: Readonly<Vec<float32>>, stride: int32, start: int32, end: int32): Vec<float32> {
	const n: int32 = end - start;
	let out: Vec<float32> = new Array(n * 3);
	{ const xs = columns[POS_X * stride + start..POS_X * stride + end]; let to = out[0..n]; for (let k = 0; k < n; k++) { to[k] = xs[k]; } }
	{ const ys = columns[POS_Y * stride + start..POS_Y * stride + end]; let to = out[n..2 * n]; for (let k = 0; k < n; k++) { to[k] = ys[k]; } }
	{ const zs = columns[POS_Z * stride + start..POS_Z * stride + end]; let to = out[2 * n..3 * n]; for (let k = 0; k < n; k++) { to[k] = zs[k]; } }
	return out;
}

// The noise at `positions`, in their order.
export function noiseRange(positions: Readonly<Vec<float32>>, read: NoiseRead): Vec<float32> {
	const n: int32 = (positions.length as int32) / 3;
	let out: Vec<float32> = new Array(n * 3);
	let px: float32[BATCH] = [0.0]; let py: float32[BATCH] = [0.0]; let pz: float32[BATCH] = [0.0];
	let vx: float32[BATCH] = [0.0]; let vy: float32[BATCH] = [0.0]; let vz: float32[BATCH] = [0.0];
	for (let at = 0; at < n; at += BATCH) {
		const m: int32 = n - at < BATCH ? n - at : BATCH;
		{ const xs = positions[at..at + m]; for (let k = 0; k < m; k++) { px[k] = xs[k]; } }
		{ const ys = positions[n + at..n + at + m]; for (let k = 0; k < m; k++) { py[k] = ys[k]; } }
		{ const zs = positions[2 * n + at..2 * n + at + m]; for (let k = 0; k < m; k++) { pz[k] = zs[k]; } }
		noiseBatch(read, px, py, pz, m, vx, vy, vz);
		{ let to = out[at..at + m]; for (let k = 0; k < m; k++) { to[k] = vx[k]; } }
		{ let to = out[n + at..n + at + m]; for (let k = 0; k < m; k++) { to[k] = vy[k]; } }
		{ let to = out[2 * n + at..2 * n + at + m]; for (let k = 0; k < m; k++) { to[k] = vz[k]; } }
	}
	return out;
}
