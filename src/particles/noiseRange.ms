// A share of the noise a step reads: the field at the start positions of a range of particles,
// which is all of a step a thread can work out alone (noiseFanOut.cms).

import { AxesBatch, batchSize, readAxes, writeAxes } from "./columnBatch";
import { POS_X } from "./columns";
import { BATCH } from "./curve";
import { NoiseDrift, noiseDirections, noiseFields } from "./noise";
import { Vec4f } from "../shader/std";

// Turbulence's directions, from `strength` and `scale`, or the Noise module's field, from `octaves`
// and `quality`.
export struct NoiseRead {
	directions: boolean;
	strength: float32;
	scale: float32;
	octaves: Vec4f;
	quality: float32;
	drift: NoiseDrift;
}

export function noiseBatch(
	read: NoiseRead, at: Borrow<AxesBatch>, m: int32, ref out: AxesBatch,
): void {
	if (read.directions) {
		noiseDirections(
			at.x, at.y, at.z, m, read.strength, read.scale, read.drift, out.x, out.y, out.z,
		);
		return;
	}
	noiseFields(at.x, at.y, at.z, m, read.octaves, read.quality, read.drift, out.x, out.y, out.z);
}

// The positions of particles [start, end): every x, then every y, then every z.
export function noisePositions(
	columns: Borrow<Vec<float32>>, stride: int32, start: int32, end: int32,
): Vec<float32> {
	const n: int32 = end - start;
	let out: Vec<float32> = new Array(n * 3);
	for (let axis = 0; axis < 3; axis++) {
		const first: int32 = (POS_X + axis) * stride;
		const from = columns[first + start..first + end];
		let to = out[axis * n..(axis + 1) * n];
		for (let k = 0; k < n; k++) { to[k] = from[k]; }
	}
	return out;
}

// The noise at `positions`, in their order.
export function noiseRange(positions: Borrow<Vec<float32>>, read: NoiseRead): Vec<float32> {
	const n: int32 = (positions.length as int32) / 3;
	let out: Vec<float32> = new Array(n * 3);
	let p: AxesBatch = { x: [0.0], y: [0.0], z: [0.0] };
	let v: AxesBatch = { x: [0.0], y: [0.0], z: [0.0] };
	for (let at = 0; at < n; at += BATCH) {
		const m: int32 = batchSize(n, at);
		readAxes(positions, n, 0, at, m, p);
		noiseBatch(read, p, m, v);
		writeAxes(out, n, 0, at, m, v);
	}
	return out;
}
